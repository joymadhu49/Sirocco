import SwiftUI

struct MainRoot: View {
    var body: some View {
        MainView()
            .environmentObject(AppModel.shared)
            .environmentObject(Preferences.shared)
            .environmentObject(UpdateController.shared)
    }
}

/// The pages of the main window.
enum Page: String, CaseIterable, Identifiable {
    case cooling, temperature, processor, power, menuBar, general

    static let readings: [Page] = [.cooling, .temperature, .processor, .power]
    static let settings: [Page] = [.menuBar, .general]

    var id: String { rawValue }

    var title: String {
        switch self {
        case .cooling: "Cooling"
        case .temperature: "Temperature"
        case .processor: "Processor"
        case .power: "Power"
        case .menuBar: "Menu Bar"
        case .general: "General"
        }
    }

    var symbol: String {
        switch self {
        case .cooling: "fan"
        case .temperature: "thermometer.medium"
        case .processor: "cpu"
        case .power: "bolt"
        case .menuBar: "menubar.rectangle"
        case .general: "gearshape"
        }
    }

    var color: Color {
        switch self {
        case .cooling: Theme.teal
        case .temperature: Theme.orange
        case .processor: Theme.blue
        case .power: Theme.green
        case .menuBar: Theme.purple
        case .general: Theme.gray
        }
    }
}

struct MainView: View {
    @EnvironmentObject var model: AppModel
    @EnvironmentObject var prefs: Preferences

    var body: some View {
        HStack(spacing: 0) {
            sidebar
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Text(model.page.title).font(.system(size: 22, weight: .bold))
                    page
                }
                .frame(maxWidth: 720, alignment: .leading)
                .padding(.horizontal, 28)
                .padding(.top, 36)
                .padding(.bottom, 28)
                .frame(maxWidth: .infinity)
            }
            .background(Theme.page)
        }
        .ignoresSafeArea(.container, edges: .top)
        .frame(minWidth: 760, minHeight: 520)
    }

    @ViewBuilder
    private var page: some View {
        switch model.page {
        case .cooling: CoolingPage()
        case .temperature: TemperaturePage()
        case .processor: ProcessorPage()
        case .power: PowerPage()
        case .menuBar: MenuBarPage()
        case .general: GeneralPage()
        }
    }

    // MARK: Sidebar

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 2) {
            group("Your Mac")
            ForEach(Page.readings) { row($0) }
            group("Settings").padding(.top, 16)
            ForEach(Page.settings) { row($0) }
            Spacer()
        }
        .padding(.horizontal, 10)
        .padding(.top, 52)
        .frame(width: 212)
        .background(Theme.page.opacity(0.45))
        .background(VisualEffectBackground())
    }

    private func group(_ title: String) -> some View {
        Text(title).font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary)
            .padding(.horizontal, 8).padding(.bottom, 4)
    }

    private func row(_ item: Page) -> some View {
        let selected = model.page == item
        return Button { model.page = item } label: {
            HStack(spacing: 8) {
                Image(systemName: item.symbol)
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(item.color)
                    .frame(width: 20)
                Text(item.title).font(.system(size: 13, weight: selected ? .semibold : .regular))
                Spacer()
                Text(value(item)).font(.system(size: 12, weight: .medium)).monospacedDigit().foregroundStyle(.secondary)
            }
            .padding(.horizontal, 8)
            .frame(height: 30)
            .background(selected ? Color.primary.opacity(0.10) : .clear, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func value(_ item: Page) -> String {
        switch item {
        case .cooling: model.averageRPM > 0 ? Preferences.shortRPM(model.averageRPM) : ""
        case .temperature: model.chipTemp.map { prefs.temperature($0, unit: false) } ?? ""
        case .processor: model.load.map { "\(Int(($0 * 100).rounded()))%" } ?? ""
        case .power: model.watts.map { "\(Int($0.rounded())) W" } ?? ""
        case .menuBar, .general: ""
        }
    }
}

// MARK: Cooling

private struct CoolingPage: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        Card {
            HStack(alignment: .center, spacing: 28) {
                ForEach(Array(model.fans.enumerated()), id: \.offset) { index, fan in
                    FanGauge(fan: fan, title: model.fans.count > 1 ? "Fan \(index + 1)" : "Fan")
                }
                VStack(alignment: .leading, spacing: 4) {
                    Text(model.headline.title).font(.system(size: 17, weight: .semibold))
                        .foregroundStyle(model.state == .safety ? Theme.orange : .primary)
                    Text(model.headline.detail).font(.system(size: 13)).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    Callout().padding(.top, 8)
                }
                Spacer(minLength: 0)
            }
            .padding(4)
        }

        if model.phase != .unsupported {
            Card("Level") {
                LevelPicker()
                Text(model.level.note).font(.system(size: 12)).foregroundStyle(.secondary)
            }

            Card(curveTitle) {
                if model.curveIsCustom {
                    Button("Reset") { model.resetCurve() }.controlSize(.small)
                }
            } content: {
                CurveEditor().frame(height: 230).disabled(!model.controlsEnabled)
                Text(curveNote).font(.system(size: 12)).foregroundStyle(.secondary)
            }

            if model.config.mode == .smart {
                Card("When to cool") {
                    ToggleRow(title: "Only when plugged in", detail: "On battery, macOS runs the fans to save power.",
                              isOn: $model.config.requireCharging)
                    Divider()
                    ToggleRow(title: "Only while I'm using the Mac", isOn: $model.config.requireActive)
                    if model.config.requireActive {
                        Row(title: "Away after") {
                            Picker("Away after", selection: $model.config.idleMinutes) {
                                ForEach([2.0, 5, 10, 15, 30], id: \.self) { Text("\(Int($0)) minutes").tag($0) }
                            }
                            .labelsHidden().fixedSize()
                        }
                    }
                }
                .disabled(!model.controlsEnabled)
            }
        }
    }

    private var curveTitle: String {
        switch model.config.mode {
        case .smart: "\(model.level.title) curve"
        case .max: "Speed"
        case .off: "Right now"
        }
    }

    private var curveNote: String {
        switch model.config.mode {
        case .smart: "Drag the two points to shape this level. The orange dot is your Mac, with its last ten minutes behind it."
        case .max: "Drag the point up or down to choose the speed."
        case .off: "The orange dot is your Mac, with its last ten minutes behind it."
        }
    }
}

// MARK: Readings

/// A big number and its last ten minutes.
private struct Hero: View {
    @EnvironmentObject var model: AppModel
    let number: String
    let unit: String
    let caption: String
    let color: Color
    let value: (AppModel.Sample) -> Double?
    let span: Double
    let format: (Double) -> String

    var body: some View {
        Card {
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text(number).font(.system(size: 40, weight: .semibold, design: .rounded)).foregroundStyle(color)
                Text(unit).font(.system(size: 16, weight: .medium)).foregroundStyle(.secondary)
                Spacer()
                Text(caption).font(.system(size: 12)).foregroundStyle(.secondary)
            }
            .monospacedDigit()
            MetricChart(samples: model.history, value: value, color: color, minimumSpan: span, format: format, detailed: true)
                .frame(height: 170)
        }
    }
}

/// A named value with a bar showing how much of its range it fills.
private struct Meter: View {
    let title: String
    let value: String
    let share: Double
    let color: Color

    var body: some View {
        HStack(spacing: 12) {
            Text(title).font(.system(size: 13)).frame(width: 130, alignment: .leading)
            GeometryReader { geometry in
                ZStack(alignment: .leading) {
                    Capsule().fill(color.opacity(0.16))
                    Capsule().fill(color).frame(width: max(geometry.size.width * min(max(share, 0), 1), 6))
                }
            }
            .frame(height: 6)
            Text(value).font(.system(size: 13, weight: .medium)).monospacedDigit().frame(width: 60, alignment: .trailing)
        }
        .frame(height: 24)
        .accessibilityElement(children: .combine)
    }
}

private struct TemperaturePage: View {
    @EnvironmentObject var model: AppModel
    @EnvironmentObject var prefs: Preferences

    var body: some View {
        Hero(number: model.chipTemp.map { prefs.temperature($0, unit: false) } ?? "–", unit: prefs.fahrenheit ? "F" : "C",
             caption: "Hottest part of the chip", color: Theme.orange,
             value: { $0.chipTemp }, span: 20, format: { prefs.temperature($0, unit: false) })
        if !parts.isEmpty {
            Card("Around the Mac") {
                VStack(spacing: 6) {
                    ForEach(parts, id: \.0) { name, celsius in
                        Meter(title: name, value: prefs.temperature(celsius), share: (celsius - 20) / 80, color: Theme.orange)
                    }
                }
            }
        }
    }

    private var parts: [(String, Double)] {
        let dies = model.temperatures.filter { $0.key.hasPrefix("PMU tdie") }.map(\.value)
        var result: [(String, Double)] = []
        if let hottest = dies.max() {
            result.append(("Chip, hottest", hottest))
            result.append(("Chip, average", dies.reduce(0, +) / Double(dies.count)))
        }
        if let ssd = model.temperatures.first(where: { $0.key.hasPrefix("NAND") })?.value { result.append(("SSD", ssd)) }
        if let battery = model.temperatures["gas gauge battery"] { result.append(("Battery", battery)) }
        return result
    }
}

private struct ProcessorPage: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        Hero(number: model.load.map { "\(Int(($0 * 100).rounded()))" } ?? "–", unit: "%", caption: "Across \(model.cores.count) cores",
             color: Theme.blue, value: { $0.load.map { $0 * 100 } }, span: 30, format: { "\(Int($0.rounded()))%" })
        Card("Cores") {
            HStack(alignment: .bottom, spacing: 8) {
                ForEach(Array(model.cores.enumerated()), id: \.offset) { index, load in
                    VStack(spacing: 6) {
                        ZStack(alignment: .bottom) {
                            RoundedRectangle(cornerRadius: 4).fill(Theme.blue.opacity(0.14))
                            RoundedRectangle(cornerRadius: 4).fill(Theme.blue).frame(height: max(64 * load, 3))
                        }
                        .frame(height: 64)
                        Text("\(index + 1)").font(.system(size: 10)).monospacedDigit().foregroundStyle(.secondary)
                    }
                    .help("Core \(index + 1): \(Int((load * 100).rounded()))%")
                    .accessibilityElement()
                    .accessibilityLabel("Core \(index + 1), \(Int((load * 100).rounded())) percent")
                }
            }
        }
        if !model.busyApps.isEmpty {
            Card("What's keeping it warm") {
                VStack(spacing: 8) {
                    ForEach(model.busyApps) { app in
                        HStack(spacing: 10) {
                            Image(nsImage: app.icon).resizable().frame(width: 22, height: 22)
                            Text(app.name).font(.system(size: 13)).lineLimit(1)
                            Spacer()
                            Text("\(Int(app.load.rounded()))%").font(.system(size: 13, weight: .medium)).monospacedDigit()
                                .foregroundStyle(.secondary)
                        }
                    }
                }
                Text("100% is one core working flat out.").font(.system(size: 11)).foregroundStyle(.secondary)
            }
        }
    }
}

private struct PowerPage: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        if model.watts != nil {
            Hero(number: model.watts.map { String(format: "%.1f", $0) } ?? "–", unit: "W", caption: "Used by the whole Mac",
                 color: Theme.green, value: { $0.watts }, span: 15, format: { "\(Int($0.rounded())) W" })
        }
        Card("Source") {
            Row(title: "Running on") { Text(model.onAC ? "Power adapter" : "Battery").foregroundStyle(.secondary) }
            if let battery = model.battery {
                Divider()
                Meter(title: battery.charging ? "Battery, charging" : "Battery", value: "\(battery.percent)%",
                      share: Double(battery.percent) / 100, color: battery.percent <= 20 && !model.onAC ? Theme.red : Theme.green)
            }
        }
    }
}

// MARK: Settings

private struct MenuBarPage: View {
    @EnvironmentObject var prefs: Preferences

    var body: some View {
        Card {
            Row(title: "Next to the icon") {
                Picker("Next to the icon", selection: $prefs.menuBarText) {
                    ForEach(Preferences.MenuBarText.allCases) { Text($0.title).tag($0) }
                }
                .labelsHidden().fixedSize()
            }
            Divider()
            ToggleRow(title: "Spin the icon with the fans", isOn: $prefs.spinIcon)
            Divider()
            Row(title: "Temperature in") {
                Picker("Temperature in", selection: $prefs.fahrenheit) {
                    Text("Celsius").tag(false)
                    Text("Fahrenheit").tag(true)
                }
                .labelsHidden().fixedSize()
            }
        }
        Text("Right click the icon to change the level without opening anything.")
            .font(.system(size: 12)).foregroundStyle(.secondary)
    }
}

private struct GeneralPage: View {
    @EnvironmentObject var model: AppModel
    @EnvironmentObject var updates: UpdateController

    var body: some View {
        Card {
            ToggleRow(title: "Open at login", isOn: Binding(get: { model.launchAtLogin }, set: model.setLaunchAtLogin))
        }
        Card("Updates") {
            ToggleRow(title: "Check automatically", isOn: $updates.automaticallyChecks)
            Divider()
            Row(title: "Sirocco \(model.appVersion)") {
                Button("Check for Updates…") { updates.checkForUpdates() }.disabled(!updates.canCheckForUpdates)
            }
        }
        if model.phase != .unsupported {
            Card("Helper") {
                Row(title: helperStatus, detail: "Changing fan speeds needs root, so a small helper does it. It keeps cooling after you quit Sirocco.") {
                    Button(model.busy ? "Restarting…" : "Restart") { model.restartHelper() }
                        .disabled(model.busy || model.phase == .notInstalled || model.phase == .needsApproval)
                }
                Divider()
                Row(title: "Remove the helper", detail: "Do this before you delete Sirocco. macOS gets the fans back.") {
                    Button("Remove") { model.removeHelper() }.disabled(model.busy || model.phase == .notInstalled)
                }
            }
        }
        if let error = model.lastError {
            Text(error).font(.system(size: 12)).foregroundStyle(Theme.red)
        }
    }

    private var helperStatus: String {
        switch model.phase {
        case .ready: "Running"
        case .starting: "Starting"
        case .needsApproval: "Waiting for your approval"
        case .notInstalled: "Off"
        case .notResponding: "Not answering"
        case .unsupported: "Not needed"
        }
    }
}
