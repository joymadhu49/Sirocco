import SwiftUI

/// The quick view: how fast, how hot, and how hard to cool.
struct PopoverView: View {
    @EnvironmentObject var model: AppModel
    @EnvironmentObject var prefs: Preferences

    private var tint: Color {
        if model.state == .safety { return Theme.orange }
        return model.isBoosting ? model.level.color : Theme.blue
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 2) {
                Text(model.headline.title).font(.system(size: 15, weight: .semibold))
                Text(model.headline.detail).font(.system(size: 12)).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack(alignment: .top, spacing: 20) {
                if model.phase != .unsupported {
                    reading("Fans", "fan", Theme.teal, model.averageRPM > 0 ? Preferences.plainRPM(model.averageRPM) : "0", "rpm",
                            value: { $0.rpm }, span: 1500, format: Preferences.rpm)
                }
                reading("Chip", "thermometer.medium", Theme.orange, model.chipTemp.map { prefs.temperature($0, unit: false) } ?? "–",
                        "", value: { $0.chipTemp }, span: 20, format: { prefs.temperature($0) })
            }
            Callout()
            if model.phase != .unsupported { LevelPicker() }
            HStack {
                Button("Open Sirocco") { MainWindowController.shared.show() }
                Spacer()
                Button("Quit") { NSApp.terminate(nil) }
                    .help("Closes the menu bar icon. Cooling keeps running with your settings.")
            }
            .controlSize(.regular)
        }
        .padding(16)
        .frame(width: 352)
        .background(alignment: .top) {
            LinearGradient(colors: [tint.opacity(0.34), tint.opacity(0.10), .clear], startPoint: .top, endPoint: .bottom)
                .frame(height: 170)
                .ignoresSafeArea()
                .animation(.easeOut(duration: 0.4), value: model.level)
        }
    }

    private func reading(_ title: String, _ symbol: String, _ color: Color, _ number: String, _ unit: String,
                         value: @escaping (AppModel.Sample) -> Double?, span: Double,
                         format: @escaping (Double) -> String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 5) {
                Image(systemName: symbol).font(.system(size: 13, weight: .semibold)).foregroundStyle(color)
                Text(title).font(.system(size: 12, weight: .medium)).foregroundStyle(.secondary)
            }
            HStack(alignment: .firstTextBaseline, spacing: 3) {
                Text(number).font(.system(size: 30, weight: .semibold, design: .rounded)).foregroundStyle(color)
                Text(unit).font(.system(size: 12, weight: .medium)).foregroundStyle(.secondary)
            }
            .monospacedDigit().lineLimit(1)
            MetricChart(samples: model.history, value: value, color: color, minimumSpan: span, format: format)
                .frame(height: 40)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// The one thing the user could do about the current state, when there is one.
struct Callout: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        switch model.phase {
        case .notInstalled:
            card("Changing fan speeds needs your permission. macOS asks once.") {
                Button("Turn On Cooling") { model.enableHelper() }.buttonStyle(.borderedProminent)
            }
        case .needsApproval:
            card("Switch on Sirocco under Login Items & Extensions. This updates on its own.") {
                Button("Open System Settings") { model.openApprovalSettings() }.buttonStyle(.borderedProminent)
            }
        case .notResponding:
            card("Sirocco keeps trying to reach its helper. A restart may be quicker.") {
                Button(model.busy ? "Restarting…" : "Restart Helper") { model.restartHelper() }.disabled(model.busy)
            }
        case .ready where model.state == .waitingForCharger:
            card(nil) {
                Button("Cool on Battery Too") { model.config.requireCharging = false }
            }
        default:
            EmptyView()
        }
    }

    @ViewBuilder
    private func card<Action: View>(_ text: String?, @ViewBuilder action: () -> Action) -> some View {
        if let text {
            VStack(alignment: .leading, spacing: 10) {
                Text(text).font(.system(size: 12)).fixedSize(horizontal: false, vertical: true)
                action()
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(12)
            .background(Theme.fill, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        } else {
            action()
        }
    }
}
