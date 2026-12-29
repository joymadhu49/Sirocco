import SwiftUI

/// The fan curve, and the control that shapes it: drag the left point to set where the fans
/// start to rise and from what speed, the right one for where they top out. The dot is the Mac
/// right now, chip temperature across and real fan speed up, trailing the last ten minutes. It
/// sits on the curve while Sirocco drives the fans and below it while macOS does. At Max there is
/// one flat line to move up and down, and with Sirocco off there is only the dot.
struct CurveEditor: View {
    @EnvironmentObject var model: AppModel
    @EnvironmentObject var prefs: Preferences
    @State private var dragging: Point?
    @State private var hovering: Point?

    private enum Point { case start, full, hold }
    private static let space = "curve"

    var body: some View {
        GeometryReader { geometry in
            let plot = CGRect(x: 8, y: 20, width: geometry.size.width - 54, height: geometry.size.height - 44)
            let config = model.config
            let start = position(config.startTemp, config.minRPM, in: plot)
            let full = position(config.fullTemp, config.maxRPM, in: plot)
            let hold = position(35, config.holdRPM, in: plot)
            ZStack(alignment: .topLeading) {
                grid(in: plot)
                switch config.mode {
                case .smart:
                    line([start, full], in: plot)
                    trail(in: plot)
                    now(in: plot)
                    handle(.start, at: start, in: plot)
                    handle(.full, at: full, in: plot)
                case .max:
                    line([hold], in: plot)
                    trail(in: plot)
                    now(in: plot)
                    handle(.hold, at: hold, in: plot)
                case .off:
                    trail(in: plot)
                    now(in: plot)
                }
            }
            .coordinateSpace(name: Self.space)
        }
        .accessibilityRepresentation { sliders }
    }

    // MARK: Drawing

    private func grid(in plot: CGRect) -> some View {
        ZStack(alignment: .topLeading) {
            ForEach([0.0, 0.25, 0.5, 0.75, 1.0], id: \.self) { fraction in
                let y = plot.maxY - plot.height * fraction
                rule(from: CGPoint(x: 0, y: y), to: CGPoint(x: plot.maxX + 8, y: y))
                if fraction != 0.25, fraction != 0.75 {
                    Text(Preferences.shortRPM(model.hardwareMin + (model.hardwareMax - model.hardwareMin) * fraction))
                        .frame(width: 40, alignment: .leading)
                        .position(x: plot.maxX + 36, y: y)
                }
            }
            ForEach([40.0, 60, 80, 100], id: \.self) { temp in
                let x = position(temp, 0, in: plot).x
                rule(from: CGPoint(x: x, y: plot.minY), to: CGPoint(x: x, y: plot.maxY))
                Text(prefs.temperature(temp, unit: false)).position(x: x, y: plot.maxY + 14)
            }
        }
        .font(.system(size: 10)).monospacedDigit().foregroundStyle(.secondary)
    }

    private func rule(from: CGPoint, to: CGPoint) -> some View {
        Path { path in
            path.move(to: from)
            path.addLine(to: to)
        }
        .stroke(Theme.line, lineWidth: 1)
    }

    /// The line through `points`, level on either side of them, with a wash under it.
    private func line(_ points: [CGPoint], in plot: CGRect) -> some View {
        let all = [CGPoint(x: 0, y: points[0].y)] + points + [CGPoint(x: plot.maxX + 8, y: points.last!.y)]
        return ZStack {
            Path { path in
                path.addLines(all)
                path.addLine(to: CGPoint(x: plot.maxX + 8, y: plot.maxY))
                path.addLine(to: CGPoint(x: 0, y: plot.maxY))
                path.closeSubpath()
            }
            .fill(LinearGradient(colors: [Theme.teal.opacity(0.24), Theme.teal.opacity(0.04)], startPoint: .top, endPoint: .bottom))
            Path { $0.addLines(all) }
                .stroke(Theme.teal, style: StrokeStyle(lineWidth: 2.5, lineCap: .round, lineJoin: .round))
        }
    }

    /// Where the Mac has been lately. Older is fainter.
    private func trail(in plot: CGRect) -> some View {
        let samples = model.history
        return Canvas { context, _ in
            for (i, sample) in samples.enumerated() {
                let at = position(sample.chipTemp, sample.rpm, in: plot)
                let age = Double(i + 1) / Double(max(samples.count, 1))
                context.fill(Path(ellipseIn: CGRect(x: at.x - 2, y: at.y - 2, width: 4, height: 4)),
                             with: .color(Theme.orange.opacity(0.05 + 0.40 * age * age)))
            }
        }
        .allowsHitTesting(false)
    }

    @ViewBuilder
    private func now(in plot: CGRect) -> some View {
        if let temp = model.chipTemp {
            let point = position(temp, model.averageRPM, in: plot)
            Path { path in
                path.move(to: CGPoint(x: point.x, y: plot.minY))
                path.addLine(to: CGPoint(x: point.x, y: plot.maxY))
            }
            .stroke(Theme.orange.opacity(0.55), style: StrokeStyle(lineWidth: 1, dash: [3, 3]))
            Circle()
                .fill(Theme.orange)
                .overlay(Circle().strokeBorder(Theme.card, lineWidth: 2))
                .frame(width: 14, height: 14)
                .position(point)
        }
    }

    private func handle(_ point: Point, at position: CGPoint, in plot: CGRect) -> some View {
        let active = dragging == point || (dragging == nil && hovering == point)
        let config = model.config
        let label = switch point {
        case .start: "\(prefs.temperature(config.startTemp, unit: false))  \(Preferences.rpm(config.minRPM))"
        case .full: "\(prefs.temperature(config.fullTemp, unit: false))  \(Preferences.rpm(config.maxRPM))"
        case .hold: Preferences.rpm(config.holdRPM)
        }
        // The start label ends at its point, clear of the curve climbing away to the right.
        let halfLabel: CGFloat = 46
        let labelX = point == .start ? position.x - halfLabel + 8 : position.x
        return ZStack {
            Text(label)
                .font(.system(size: 11, weight: .semibold)).monospacedDigit()
                .foregroundStyle(.primary)
                .fixedSize()
                .position(x: min(max(labelX, plot.minX + halfLabel), plot.maxX - halfLabel), y: position.y - 18)
                .allowsHitTesting(false)
            Circle()
                .fill(Theme.card)
                .overlay(Circle().strokeBorder(Theme.teal, lineWidth: 3))
                .frame(width: active ? 18 : 15, height: active ? 18 : 15)
                .frame(width: 32, height: 32)
                .contentShape(Rectangle())
                .onHover { inside in
                    hovering = inside ? point : (hovering == point ? nil : hovering)
                    (inside ? NSCursor.openHand : NSCursor.arrow).set()
                }
                .gesture(
                    DragGesture(minimumDistance: 0, coordinateSpace: .named(Self.space))
                        .onChanged { move(point, to: $0.location, in: plot) }
                        .onEnded { _ in dragging = nil }
                )
                .position(position)
                .animation(.easeOut(duration: 0.12), value: active)
        }
    }

    // MARK: Moving

    private func move(_ point: Point, to location: CGPoint, in plot: CGRect) {
        dragging = point
        let range = AppModel.temperatureRange
        let temp = range.lowerBound + (location.x - plot.minX) / plot.width * (range.upperBound - range.lowerBound)
        let rpm = model.hardwareMin + (plot.maxY - location.y) / plot.height * (model.hardwareMax - model.hardwareMin)
        switch point {
        case .start: model.setStart(temp: temp, rpm: rpm)
        case .full: model.setFull(temp: temp, rpm: rpm)
        case .hold: model.setHold(rpm: rpm)
        }
    }

    private func position(_ temp: Double, _ rpm: Double, in plot: CGRect) -> CGPoint {
        let range = AppModel.temperatureRange
        let x = (temp - range.lowerBound) / (range.upperBound - range.lowerBound)
        let y = (rpm - model.hardwareMin) / max(model.hardwareMax - model.hardwareMin, 1)
        return CGPoint(x: plot.minX + plot.width * min(max(x, 0), 1), y: plot.maxY - plot.height * min(max(y, 0), 1))
    }

    // MARK: Accessibility

    /// VoiceOver and keyboard control get plain sliders in place of the drawing.
    private var sliders: some View {
        let config = model.config
        let rpm = model.hardwareMin...model.hardwareMax
        return VStack {
            Slider(value: Binding(get: { config.startTemp }, set: { model.setStart(temp: $0, rpm: config.minRPM) }), in: 30...90, step: 1) {
                Text("Start rising at, degrees Celsius")
            }
            Slider(value: Binding(get: { config.minRPM }, set: { model.setStart(temp: config.startTemp, rpm: $0) }), in: rpm) {
                Text("Minimum speed, rpm")
            }
            Slider(value: Binding(get: { config.fullTemp }, set: { model.setFull(temp: $0, rpm: config.maxRPM) }), in: 35...100, step: 1) {
                Text("Full speed at, degrees Celsius")
            }
            Slider(value: Binding(get: { config.maxRPM }, set: { model.setFull(temp: config.fullTemp, rpm: $0) }), in: rpm) {
                Text("Maximum speed, rpm")
            }
            Slider(value: Binding(get: { config.holdRPM }, set: { model.setHold(rpm: $0) }), in: rpm) {
                Text("Speed at Max, rpm")
            }
        }
    }
}
