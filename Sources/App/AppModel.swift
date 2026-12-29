import Foundation
import ServiceManagement
import SwiftUI

@MainActor
final class AppModel: ObservableObject {
    static let shared = AppModel()

    @Published var config = FanConfig() {
        didSet {
            guard config != oldValue, !adoptingRemote else { return }
            hasLocalEdits = true
            schedulePush()
        }
    }
    @Published private(set) var phase: HelperPhase = .starting
    /// Readings from the last ten minutes, oldest first.
    private(set) var history: [Sample] = []
    // The readings. Not @Published: a refresh changes all of them, and views should redraw once
    // for that, not ten times. refresh() announces them together.
    private(set) var status: FanStatus?
    private(set) var fans: [SMC.Fan] = []
    private(set) var chipTemp: Double?
    private(set) var onAC = false
    private(set) var battery: (percent: Int, charging: Bool)?
    /// How busy each core is, 0 to 1.
    private(set) var cores: [Double] = []
    /// What the whole Mac is drawing, in watts.
    private(set) var watts: Double?
    /// Filled in only while the page that shows them is open.
    private(set) var busyApps: [BusyApp] = []
    private(set) var temperatures: [String: Double] = [:]
    /// The page the main window shows.
    @Published var page: Page = .cooling { didSet { if page != oldValue { refreshNow() } } }
    @Published private(set) var busy = false
    @Published private(set) var lastError: String?
    @Published var launchAtLogin = SMAppService.mainApp.status == .enabled

    struct Sample: Equatable {
        var time: Date
        var chipTemp: Double
        var rpm: Double
        var load: Double?
        var watts: Double?
    }
    static let historyLength: TimeInterval = 600

    private(set) var hardwareMin: Double = 2300
    private(set) var hardwareMax: Double = 7800
    private(set) var fanCount = 0

    private let helper = HelperConnection()
    private let smc = SMC()
    private var loop: Task<Void, Never>?
    private var watch = HelperWatch()
    private var processor = ProcessorLoad()
    /// Windows showing live readings. The app refreshes less often while there are none.
    private var viewers: Set<String> = []
    private var pushWork: DispatchWorkItem?
    private var adoptingRemote = false
    private var hasLocalEdits = false

    /// Set when the user removes the helper themselves, so Sirocco does not put it straight back.
    private var helperRemovedByUser: Bool {
        get { UserDefaults.standard.bool(forKey: "helperRemovedByUser") }
        set { UserDefaults.standard.set(newValue, forKey: "helperRemovedByUser") }
    }

    /// The curves the user has shaped, by level. A level that is not here has its default one.
    private var curves: [String: Curve] = [:] {
        didSet { UserDefaults.standard.set(try? JSONEncoder().encode(curves), forKey: "curves") }
    }

    private struct Curve: Codable, Equatable {
        var minRPM, maxRPM, startTemp, fullTemp: Double

        init(_ c: FanConfig) { (minRPM, maxRPM, startTemp, fullTemp) = (c.minRPM, c.maxRPM, c.startTemp, c.fullTemp) }

        func apply(to config: FanConfig) -> FanConfig {
            var c = config
            (c.minRPM, c.maxRPM, c.startTemp, c.fullTemp) = (minRPM, maxRPM, startTemp, fullTemp)
            return c
        }
    }

    private init() {
        if let data = UserDefaults.standard.data(forKey: "curves"),
           let saved = try? JSONDecoder().decode([String: Curve].self, from: data) { curves = saved }
        if let smc {
            fanCount = smc.fanCount
            let fans = smc.fans()
            if !fans.isEmpty {
                hardwareMin = (fans.map(\.min).max() ?? hardwareMin).rounded()
                hardwareMax = (fans.map(\.max).min() ?? hardwareMax).rounded()
            }
        }
        if let data = UserDefaults.standard.data(forKey: "lastConfig"),
           let saved = try? JSONDecoder().decode(FanConfig.self, from: data) {
            adopt(saved)
        }
    }

    func start() {
        guard loop == nil else { return }
        loop = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                await self.refresh()
                try? await Task.sleep(nanoseconds: UInt64(self.refreshInterval * 1_000_000_000))
            }
        }
    }

    private var refreshInterval: Double {
        if phase == .unsupported { return 10 }
        if status?.state == .takingOver { return 1 }
        return viewers.isEmpty && phase == .ready ? 5 : 2
    }

    /// Starts a fresh round now instead of waiting for the next one.
    func refreshNow() {
        guard loop != nil else { return }
        loop?.cancel()
        loop = nil
        start()
    }

    /// Called by a window as it appears and disappears.
    func setViewing(_ viewer: String, _ visible: Bool) {
        if visible {
            viewers.insert(viewer)
            refreshNow()
        } else {
            viewers.remove(viewer)
        }
    }

    // MARK: Derived

    var state: FanState? { phase == .ready ? status?.state : nil }
    var isBoosting: Bool { state?.isBoosting ?? false }
    var controlsEnabled: Bool { phase == .ready }

    var averageRPM: Double {
        guard !fans.isEmpty else { return 0 }
        return fans.map(\.actual).reduce(0, +) / Double(fans.count)
    }

    var level: CoolingLevel {
        switch config.mode {
        case .off: .off
        case .max: .max
        case .smart: CoolingLevel(profile)
        }
    }

    private var profile: FanPreset { config.profile ?? .balanced }

    /// Whether the current level's curve is one the user shaped.
    var curveIsCustom: Bool { config.mode == .smart && Curve(config) != Curve(defaultCurve(profile)) }

    private func defaultCurve(_ preset: FanPreset) -> FanConfig {
        preset.apply(to: config, hardwareMin: hardwareMin, hardwareMax: hardwareMax)
    }

    var appVersion: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?"
    }

    // MARK: Refresh

    func refresh() async {
        defer { objectWillChange.send() }
        battery = Sensors.battery()
        let load = processor.sample()
        if !load.isEmpty { cores = load }
        watts = smc?.float("PSTR").flatMap { $0 > 0 && $0 < 1000 ? $0 : nil }
        await readPage()
        guard fanCount > 0 else {
            phase = .unsupported
            readLocally()
            record()
            return
        }
        guard !busy else { return }

        // Ask the helper first. Checking its registration wakes two system daemons, so that is
        // left for when it does not answer.
        let fresh = await helper.fetchStatus()
        guard !busy else { return }
        if let fresh {
            status = fresh
            fans = fresh.fans
            chipTemp = fresh.chipTemp > 0 ? fresh.chipTemp : nil
            onAC = fresh.onAC
            syncConfig(from: fresh.config)
        } else {
            status = nil
            readLocally()
        }
        record()

        let (next, action) = watch.update(answered: fresh != nil, registration: fresh != nil ? .enabled : registration,
                                          removedByUser: helperRemovedByUser, now: ProcessInfo.processInfo.systemUptime)
        if phase != next { phase = next }
        switch action {
        case .none: break
        case .register: try? helper.register()
        case .reconnect: helper.reset()
        case .reregister:
            // Registering straight after unregistering is refused by macOS, so it is left to the
            // next rounds, which find the helper missing and register it.
            helper.reset()
            try? await helper.unregister()
        }
    }

    var load: Double? { cores.isEmpty ? nil : cores.reduce(0, +) / Double(cores.count) }

    /// The slower readings, for the page that is open.
    private func readPage() async {
        guard viewers.contains("window") else { return }
        switch page {
        case .processor: busyApps = await Task.detached { BusyApp.busiest(6) }.value
        case .temperature: temperatures = await Task.detached { Sensors.allTemperatures() }.value
        default: break
        }
    }

    private var registration: HelperWatch.Registration {
        switch helper.registration {
        case .enabled: .enabled
        case .requiresApproval: .needsApproval
        default: .missing
        }
    }

    private func record() {
        guard let chipTemp else { return }
        let now = Date()
        history.removeAll { now.timeIntervalSince($0.time) > Self.historyLength }
        history.append(Sample(time: now, chipTemp: chipTemp, rpm: averageRPM, load: load, watts: watts))
    }

    /// No helper to ask: the SMC and sensors are readable without privileges.
    private func readLocally() {
        fans = smc?.fans() ?? []
        chipTemp = Sensors.chipTemperature()
        onAC = Sensors.onACPower()
    }

    /// The helper's saved config wins, unless there is a change here it has not taken yet, in
    /// which case that change is sent instead.
    private func syncConfig(from remote: FanConfig) {
        if hasLocalEdits {
            if pushWork == nil { schedulePush() }
            return
        }
        adopt(remote)
        remember(config)
    }

    /// Takes settings from the helper, or from last time, without sending them back.
    private func adopt(_ incoming: FanConfig) {
        var c = incoming
        // Saved before there were levels: that curve becomes the user's Balanced.
        if c.profile == nil { c.profile = .balanced }
        guard c != config else { return }
        adoptingRemote = true
        config = c
        adoptingRemote = false
        keepCurve()
    }

    private func keepCurve() {
        let kept = curveIsCustom ? Curve(config) : nil
        if config.mode == .smart, curves[profile.rawValue] != kept { curves[profile.rawValue] = kept }
    }

    // MARK: Settings

    static let temperatureRange: ClosedRange<Double> = 30...100
    /// The curve needs some room to climb in.
    static let minimumRamp: Double = 5

    /// Moves the point where the curve leaves Minimum. The other point gives way if it has to.
    func setStart(temp: Double, rpm: Double) {
        var c = config
        c.startTemp = min(max(temp.rounded(), Self.temperatureRange.lowerBound), 90)
        c.minRPM = snapped(rpm)
        c.fullTemp = max(c.fullTemp, c.startTemp + Self.minimumRamp)
        c.maxRPM = max(c.maxRPM, c.minRPM)
        config = c
        keepCurve()
    }

    /// Moves the point where the curve reaches Maximum.
    func setFull(temp: Double, rpm: Double) {
        var c = config
        c.fullTemp = min(max(temp.rounded(), Self.temperatureRange.lowerBound + Self.minimumRamp), Self.temperatureRange.upperBound)
        c.maxRPM = snapped(rpm)
        c.startTemp = min(c.startTemp, c.fullTemp - Self.minimumRamp)
        c.minRPM = min(c.minRPM, c.maxRPM)
        config = c
        keepCurve()
    }

    func setHold(rpm: Double) { config.holdRPM = snapped(rpm) }

    private func snapped(_ rpm: Double) -> Double {
        min(max((rpm / 100).rounded() * 100, hardwareMin), hardwareMax)
    }

    func select(_ level: CoolingLevel) {
        guard level != self.level else { return }
        var c = config
        switch level {
        case .off: c.mode = .off
        case .max: c.mode = .max
        case .quiet, .balanced, .cool:
            guard let preset = level.preset else { return }
            c.mode = .smart
            c = preset.apply(to: c, hardwareMin: hardwareMin, hardwareMax: hardwareMax)
            if let shaped = curves[preset.rawValue] { c = shaped.apply(to: c) }
        }
        config = c
    }

    func resetCurve() {
        config = defaultCurve(profile)
        keepCurve()
    }

    private func schedulePush() {
        pushWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            Task { @MainActor in await self?.push() }
        }
        pushWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3, execute: work)
    }

    private func push() async {
        pushWork = nil
        let sent = config
        remember(sent)
        // Not reached: the edit stays marked, and is sent once the helper answers again.
        if await helper.apply(sent), sent == config { hasLocalEdits = false }
    }

    private func remember(_ config: FanConfig) {
        if let data = try? JSONEncoder().encode(config) {
            UserDefaults.standard.set(data, forKey: "lastConfig")
        }
    }

    // MARK: Helper lifecycle

    func enableHelper() {
        lastError = nil
        helperRemovedByUser = false
        watch = HelperWatch()
        do {
            try helper.register()
        } catch {
            // Registering a daemon throws "Operation not permitted" when it still needs the
            // user's approval, which is the normal first-run path, not a failure.
            if helper.registration != .requiresApproval {
                lastError = error.localizedDescription
            }
        }
        if helper.registration == .requiresApproval { helper.openApprovalSettings() }
        Task { await refresh() }
    }

    func openApprovalSettings() { helper.openApprovalSettings() }

    /// The helper restarts itself: it hands the fans back and exits, and launchd starts it again.
    /// One that cannot be reached is registered afresh.
    func restartHelper() {
        guard !busy else { return }
        busy = true
        lastError = nil
        Task {
            if await !helper.restart() { try? await helper.unregister() }
            helper.reset()
            watch = HelperWatch()
            phase = .starting
            try? await Task.sleep(nanoseconds: 1_500_000_000)
            busy = false
            await refresh()
        }
    }

    /// Unregistering stops the helper; it hands the fans back to macOS on the way out.
    func removeHelper() {
        guard !busy else { return }
        busy = true
        helperRemovedByUser = true
        Task {
            try? await helper.unregister()
            helper.reset()
            watch = HelperWatch()
            busy = false
            await refresh()
        }
    }

    func setLaunchAtLogin(_ on: Bool) {
        do {
            if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
        } catch {
            lastError = error.localizedDescription
        }
        launchAtLogin = SMAppService.mainApp.status == .enabled
    }

    /// Opt in to opening at login once, on first launch. The toggle undoes it.
    func applyFirstLaunchDefaults() {
        guard !UserDefaults.standard.bool(forKey: "didSetLoginDefault") else { return }
        UserDefaults.standard.set(true, forKey: "didSetLoginDefault")
        try? SMAppService.mainApp.register()
        launchAtLogin = SMAppService.mainApp.status == .enabled
    }

    /// Fills in made-up readings, for `--snapshot` to draw states that are hard to reach.
    func showExample(_ state: FanState?, phase: HelperPhase = .ready) {
        // Never sent to the helper: this is a picture, not a setting.
        adoptingRemote = true
        defer { adoptingRemote = false }
        self.phase = phase
        config = defaultCurve(.balanced)
        config.holdRPM = hardwareMax
        config.mode = state == .max ? .max : (state == .off ? .off : .smart)
        let boosting = state?.isBoosting ?? false
        let temp: Double = state == .safety ? 96 : (boosting ? 66 : 47)
        let rpm = state == .safety || state == .max ? hardwareMax : (boosting ? config.curveRPM(at: temp) : 2400)
        chipTemp = temp
        onAC = state != .waitingForCharger
        fans = [0, 38].map { SMC.Fan(actual: rpm - $0, target: rpm, min: hardwareMin, max: hardwareMax, manual: boosting) }
        status = state.map { FanStatus(helperVersion: appVersion, state: $0, config: config, targetRPM: boosting ? rpm : 0,
                                       chipTemp: temp, onAC: onAC, idleSeconds: 0, fans: fans) }
        history = (0...120).map { i in
            let wave = sin(Double(i) / 9) * 4 + sin(Double(i) / 3.3) * 1.5
            let t = temp - 12 + Double(i) / 10 + wave * (1 - Double(i) / 120)
            return Sample(time: Date().addingTimeInterval(Double(i - 120) * 5), chipTemp: t,
                          rpm: boosting ? config.curveRPM(at: t) : rpm, load: 0.16 + wave / 60 + Double(i) / 900,
                          watts: 21 + wave * 1.4 + Double(i) / 18)
        }
        cores = [0.42, 0.31, 0.28, 0.22, 0.64, 0.51, 0.18, 0.12, 0.09, 0.05, 0.04, 0.02]
        watts = 28.6
        battery = (86, onAC)
        temperatures = ["PMU tdie1": temp, "PMU tdie2": temp - 4, "gas gauge battery": 33.4, "NAND CH0 temp": 39]
        busyApps = [("/System/Applications/Utilities/Terminal.app", 212.0), ("/System/Applications/Music.app", 38), ("/System/Applications/Mail.app", 12)]
            .map { BusyApp(name: (($0.0 as NSString).lastPathComponent as NSString).deletingPathExtension, path: $0.0, load: $0.1) }
    }
}
