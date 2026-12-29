import SwiftUI

/// One reading over the last ten minutes, or for as long as Sirocco has been open if that is
/// less. Point at it to read a moment.
struct MetricChart: View {
    let samples: [AppModel.Sample]
    let value: (AppModel.Sample) -> Double?
    let color: Color
    /// The smallest span the chart shows, so that small wobbles do not look like swings.
    let minimumSpan: Double
    let format: (Double) -> String
    /// The full version has a scale and times. The small one is a line under a number.
    var detailed = false
    @State private var hover: CGFloat?

    private struct Dot {
        var time: Date
        var value: Double
    }

    var body: some View {
        let dots = samples.compactMap { s in value(s).map { Dot(time: s.time, value: $0) } }
        let range = span(dots)
        VStack(spacing: 6) {
            GeometryReader { geometry in
                let plot = CGRect(x: 0, y: detailed ? 6 : 3, width: geometry.size.width - (detailed ? 56 : 0),
                                  height: geometry.size.height - (detailed ? 12 : 5))
                let points = dots.map { point($0, dots, range, plot) }
                ZStack(alignment: .topLeading) {
                    if detailed { scale(range, plot) }
                    if points.count > 1 {
                        area(points, plot).fill(LinearGradient(colors: [color.opacity(0.26), color.opacity(0.02)],
                                                               startPoint: .top, endPoint: .bottom))
                        smooth(points)
                            .stroke(color, style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
                    }
                    if let hover, let picked = nearest(hover, dots, plot) { marker(picked, dots, range, plot) }
                    else if detailed, let last = points.last { Circle().fill(color).frame(width: 8, height: 8).position(last) }
                }
                .contentShape(Rectangle())
                .onContinuousHover { phase in
                    if case .active(let location) = phase { hover = location.x } else { hover = nil }
                }
            }
            if detailed {
                HStack {
                    Text(ago(length(dots)))
                    Spacer()
                    Text("Now")
                }
                .font(.system(size: 10)).foregroundStyle(.secondary)
                .padding(.trailing, 56)
            }
        }
        .accessibilityElement()
        .accessibilityLabel("Last ten minutes")
        .accessibilityValue(dots.last.map { "Now \(format($0.value))" } ?? "No readings")
    }

    private func span(_ dots: [Dot]) -> ClosedRange<Double> {
        let low = dots.map(\.value).min() ?? 0, high = dots.map(\.value).max() ?? 1
        let width = max((high - low) * 1.15, minimumSpan)
        let bottom = max((low + high) / 2 - width / 2, 0)
        return bottom ... (bottom + width)
    }

    private func point(_ dot: Dot, _ dots: [Dot], _ range: ClosedRange<Double>, _ plot: CGRect) -> CGPoint {
        let end = dots.last?.time ?? dot.time
        let x = 1 - end.timeIntervalSince(dot.time) / length(dots)
        let y = (dot.value - range.lowerBound) / (range.upperBound - range.lowerBound)
        return CGPoint(x: plot.minX + plot.width * x, y: plot.maxY - plot.height * y)
    }

    /// A curve through every point that never swings past them, so it shows no value that was
    /// not there.
    private func smooth(_ points: [CGPoint]) -> Path {
        Path { path in
            guard let first = points.first else { return }
            path.move(to: first)
            for (a, b) in zip(points, points.dropFirst()) {
                let middle = (a.x + b.x) / 2
                path.addCurve(to: b, control1: CGPoint(x: middle, y: a.y), control2: CGPoint(x: middle, y: b.y))
            }
        }
    }

    private func length(_ dots: [Dot]) -> TimeInterval {
        guard let first = dots.first, let last = dots.last else { return AppModel.historyLength }
        return min(max(last.time.timeIntervalSince(first.time), 30), AppModel.historyLength)
    }

    private func ago(_ seconds: TimeInterval) -> String {
        seconds < 90 ? "\(Int(seconds)) sec ago" : "\(Int((seconds / 60).rounded())) min ago"
    }

    private func area(_ points: [CGPoint], _ plot: CGRect) -> Path {
        Path { path in
            path.addPath(smooth(points))
            path.addLine(to: CGPoint(x: points.last!.x, y: plot.maxY))
            path.addLine(to: CGPoint(x: points.first!.x, y: plot.maxY))
            path.closeSubpath()
        }
    }

    private func scale(_ range: ClosedRange<Double>, _ plot: CGRect) -> some View {
        ForEach([0.0, 0.5, 1.0], id: \.self) { fraction in
            let y = plot.maxY - plot.height * fraction
            Path { path in
                path.move(to: CGPoint(x: plot.minX, y: y))
                path.addLine(to: CGPoint(x: plot.maxX, y: y))
            }
            .stroke(Theme.line, lineWidth: 1)
            Text(format(range.lowerBound + (range.upperBound - range.lowerBound) * fraction))
                .font(.system(size: 10)).monospacedDigit().foregroundStyle(.secondary)
                .frame(width: 50, alignment: .leading)
                .position(x: plot.maxX + 33, y: y)
        }
    }

    private func nearest(_ x: CGFloat, _ dots: [Dot], _ plot: CGRect) -> Dot? {
        dots.min { abs(point($0, dots, 0 ... 1, plot).x - x) < abs(point($1, dots, 0 ... 1, plot).x - x) }
    }

    private func marker(_ dot: Dot, _ dots: [Dot], _ range: ClosedRange<Double>, _ plot: CGRect) -> some View {
        let at = point(dot, dots, range, plot)
        return ZStack {
            Path { path in
                path.move(to: CGPoint(x: at.x, y: plot.minY))
                path.addLine(to: CGPoint(x: at.x, y: plot.maxY))
            }
            .stroke(Color.primary.opacity(0.25), lineWidth: 1)
            Circle().fill(color).overlay(Circle().strokeBorder(Theme.card, lineWidth: 2))
                .frame(width: 11, height: 11).position(at)
            Text("\(format(dot.value))  \(dot.time.formatted(date: .omitted, time: .shortened))")
                .font(.system(size: 10, weight: .medium)).monospacedDigit().fixedSize()
                .padding(.horizontal, 6).padding(.vertical, 3)
                .background(Theme.card, in: RoundedRectangle(cornerRadius: 5))
                .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(Theme.line))
                .position(x: min(max(at.x, plot.minX + 58), plot.maxX - 58), y: at.y > plot.midY ? plot.minY + 8 : plot.maxY - 10)
        }
    }
}

/// A fan: how fast it is going as a share of what it can do, around the fan itself, turning.
struct FanGauge: View {
    let fan: SMC.Fan
    let title: String
    var side: CGFloat = 92

    var body: some View {
        let share = fan.max > 0 ? min(max(fan.actual / fan.max, 0), 1) : 0
        VStack(spacing: 10) {
            ZStack {
                Circle().stroke(Theme.teal.opacity(0.18), lineWidth: 9)
                Circle().trim(from: 0, to: share)
                    .stroke(Theme.teal, style: StrokeStyle(lineWidth: 9, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                SpinningFan(rpm: fan.actual, side: side * 0.48)
                    .frame(width: side * 0.48, height: side * 0.48)
            }
            .padding(4.5)
            .frame(width: side, height: side)
            VStack(spacing: 1) {
                Text(fan.actual > 0 ? Preferences.rpm(fan.actual) : "Stopped")
                    .font(.system(size: 13, weight: .semibold)).monospacedDigit()
                Text(title).font(.system(size: 11)).foregroundStyle(.secondary)
            }
        }
        .accessibilityElement(children: .combine)
    }
}

/// The fan symbol, turning in step with a real fan. Core Animation does the turning.
struct SpinningFan: NSViewRepresentable {
    let rpm: Double
    let side: CGFloat
    @Environment(\.colorScheme) private var scheme

    func makeNSView(context: Context) -> FanLayerView {
        let view = FanLayerView(side: side)
        view.setFilled(true)
        return view
    }

    func updateNSView(_ view: FanLayerView, context: Context) {
        let dark = scheme == .dark
        view.setTint(dark ? NSColor(srgbRed: 0.36, green: 0.80, blue: 0.87, alpha: 1) : NSColor(srgbRed: 0.04, green: 0.56, blue: 0.64, alpha: 1))
        view.spin(degreesPerSecond: rpm > 0 && !context.environment.accessibilityReduceMotion ? FanLayerView.speed(rpm: rpm) : 0)
    }
}
