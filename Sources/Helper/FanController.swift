import Foundation

/// The fans, as the controller needs them. SMC is the real one; the tests use a fake.
protocol FanHardware: AnyObject {
    func fans() -> [SMC.Fan]
    func requestControl()
    func setTarget(rpm: Double) -> Bool
    func releaseControl()
}

extension SMC: FanHardware {}

struct Readings {
    var temperature: Double?
    var onAC: Bool
    var idleSeconds: Double
}

/// Evens out the chip temperature, which jumps by 10°C and back within a second or two. Follows
/// a rise quickly and a fall slowly, so the fans answer real heat and ignore spikes.
struct TemperatureFilter {
    static let riseSeconds: Double = 4
    static let fallSeconds: Double = 15
    /// From here up the raw reading is used: heat matters more than a steady sound.
    static let bypass: Double = 85

    private(set) var value: Double?

    mutating func add(_ raw: Double, elapsed: Double) -> Double {
        guard let previous = value, raw < Self.bypass else {
            value = raw
            return raw
        }
        let constant = raw > previous ? Self.riseSeconds : Self.fallSeconds
        let next = previous + (raw - previous) * (1 - exp(-max(elapsed, 0) / constant))
        value = next
        return next
    }
}

/// Decides what the fans should do and does it, one short step at a time.
///
/// Nothing here waits. Taking the fans from macOS needs several seconds, so it is a phase that
/// later steps move along, and `step()` says how soon it wants to run again. Not thread safe:
/// the helper only calls it on its control queue.
final class FanController {
    /// At this temperature the fans go to the hardware maximum whatever the settings say, and
    /// stay there until the chip is back under `safetyClear`.
    static let safetyTemp: Double = 95
    static let safetyClear: Double = 88
    /// How fast a boost winds down, in rpm per second. Rising is not limited.
    static let maxDropPerSecond: Double = 100
    /// Changes smaller than this are not worth a write, or audible.
    static let deadband: Double = 50
    static let takeoverTimeout: TimeInterval = 20
    static let retryDelay: TimeInterval = 10
    /// Missed temperature readings tolerated before macOS gets the fans back.
    static let maxMissedReadings = 3

    static let normalInterval: TimeInterval = 2
    static let takeoverInterval: TimeInterval = 0.25

    private enum Hold: Equatable {
        case released
        case takingOver(since: TimeInterval)
        case holding(rpm: Double)
        case refused(until: TimeInterval)
    }

    private let hardware: FanHardware
    private let read: () -> Readings
    private let now: () -> TimeInterval
    private let log: (String) -> Void
    private let version: String

    private(set) var config: FanConfig
    private(set) var status: FanStatus
    private var hold: Hold = .released
    private var filter = TemperatureFilter()
    private var missedReadings = 0
    private var tooHot = false
    private var lastStep: TimeInterval?
    private var lastState: FanState?
    private var pausedUntil: TimeInterval = 0

    init(hardware: FanHardware, config: FanConfig, version: String,
         read: @escaping () -> Readings, now: @escaping () -> TimeInterval, log: @escaping (String) -> Void) {
        self.hardware = hardware
        self.config = config
        self.version = version
        self.read = read
        self.now = now
        self.log = log
        status = FanStatus(helperVersion: version, state: .off, config: config, targetRPM: 0,
                           chipTemp: 0, onAC: false, idleSeconds: 0, fans: [])
        // Fans still in manual mode were left that way by a helper that crashed.
        if hardware.fans().contains(where: \.manual) { release("left over from an earlier run") }
    }

    /// Takes new settings, clamped to what the hardware can do, and returns what was kept.
    func apply(_ newConfig: FanConfig) -> FanConfig {
        let limits = Self.limits(of: hardware.fans())
        config = newConfig.sanitized(hardwareMin: limits.min, hardwareMax: limits.max)
        // A change of settings is a good reason not to sit out the rest of a retry delay.
        if case .refused = hold { hold = .released }
        return config
    }

    /// Hands the fans back and leaves them alone for a moment. Used when the Mac goes to sleep.
    func pause(for seconds: TimeInterval, reason: String) {
        pausedUntil = now() + seconds
        if hold != .released { release(reason) }
    }

    func release(_ reason: String) {
        hardware.releaseControl()
        hold = .released
        log("released fans to macOS (\(reason))")
    }

    /// One pass of the control loop. Returns the seconds until the next one is due.
    @discardableResult
    func step() -> TimeInterval {
        let time = now()
        let elapsed = lastStep.map { time - $0 } ?? 0
        lastStep = time

        let readings = read()
        let fans = hardware.fans()
        let limits = Self.limits(of: fans)
        let config = self.config.sanitized(hardwareMin: limits.min, hardwareMax: limits.max)
        let temperature = smoothed(readings.temperature, elapsed: elapsed)

        var (state, want) = decide(config, readings, temperature: temperature, hasFans: !fans.isEmpty)
        if want != nil, time < pausedUntil { (state, want) = (.takingOver, nil) }

        if var target = want {
            tooHot = (readings.temperature ?? 0) >= (tooHot ? Self.safetyClear : Self.safetyTemp)
            if tooHot {
                target = limits.max
                state = .safety
            }
            state = drive(to: target, state: state, fans: fans, time: time, elapsed: elapsed)
        } else {
            tooHot = false
            if case .refused = hold { hold = .released }
            if hold != .released || fans.contains(where: \.manual) { release(state.rawValue) }
        }

        publish(state, readings, temperature: readings.temperature ?? temperature ?? 0)
        if case .takingOver = hold { return Self.takeoverInterval }
        return Self.normalInterval
    }

    // MARK: Deciding

    private func smoothed(_ raw: Double?, elapsed: Double) -> Double? {
        guard let raw else {
            missedReadings += 1
            return missedReadings < Self.maxMissedReadings ? filter.value : nil
        }
        // After a gap the old value says nothing about now.
        if missedReadings >= Self.maxMissedReadings { filter = TemperatureFilter() }
        missedReadings = 0
        return filter.add(raw, elapsed: elapsed)
    }

    /// The state to report and the speed to hold, or nil to leave the fans to macOS.
    private func decide(_ config: FanConfig, _ readings: Readings, temperature: Double?,
                        hasFans: Bool) -> (FanState, Double?) {
        guard hasFans else { return (.noFans, nil) }
        if config.mode == .off { return (.off, nil) }
        if config.mode == .smart {
            if config.requireCharging && !readings.onAC { return (.waitingForCharger, nil) }
            if config.requireActive && readings.idleSeconds > config.idleMinutes * 60 { return (.idle, nil) }
        }
        // Holding the fans without knowing the temperature could cook the chip.
        guard let temperature else { return (.noReading, nil) }
        return config.mode == .max ? (.max, config.holdRPM) : (.boosting, config.curveRPM(at: temperature))
    }

    private static func limits(of fans: [SMC.Fan]) -> (min: Double, max: Double) {
        (fans.map(\.min).max() ?? 0, fans.map(\.max).min() ?? 0)
    }

    // MARK: Driving

    /// Moves the fans towards `target` and returns the state that describes the result.
    private func drive(to target: Double, state: FanState, fans: [SMC.Fan],
                       time: TimeInterval, elapsed: Double) -> FanState {
        // macOS can take the fans back at any time, so ask the hardware, not only our own flag.
        let inControl = fans.allSatisfy(\.manual)

        switch hold {
        case .refused(let until) where time < until:
            return .smcRefused

        case .holding(let current) where inControl:
            var next = target
            if next < current { next = max(next, current - Self.maxDropPerSecond * elapsed) }
            next = next.rounded()
            guard abs(next - current) >= Self.deadband else { return state }
            return set(next, state: state, time: time)

        case .takingOver(let since):
            if inControl {
                let result = set(target.rounded(), state: state, time: time)
                if case .holding(let rpm) = hold {
                    log(String(format: "holding fans at %.0f rpm (%@), macOS let go after %.1f s", rpm, state.rawValue, time - since))
                }
                return result
            }
            if time - since > Self.takeoverTimeout { return refuse("macOS did not let go of the fans", time: time) }
            hardware.requestControl()
            return .takingOver

        case .released, .refused, .holding:
            hold = .takingOver(since: time)
            hardware.requestControl()
            return .takingOver
        }
    }

    private func set(_ rpm: Double, state: FanState, time: TimeInterval) -> FanState {
        guard hardware.setTarget(rpm: rpm) else { return refuse("the fans refused a new speed", time: time) }
        hold = .holding(rpm: rpm)
        return state
    }

    private func refuse(_ reason: String, time: TimeInterval) -> FanState {
        release(reason)
        hold = .refused(until: time + Self.retryDelay)
        return .smcRefused
    }

    // MARK: Reporting

    private func publish(_ state: FanState, _ readings: Readings, temperature: Double) {
        if state != lastState {
            log("state \(state.rawValue), \(Int(temperature)) C, \(readings.onAC ? "AC" : "battery"), idle \(Int(readings.idleSeconds)) s")
            lastState = state
        }
        var target: Double = 0
        if case .holding(let rpm) = hold { target = rpm }
        status = FanStatus(helperVersion: version, state: state, config: config, targetRPM: target,
                           chipTemp: temperature, onAC: readings.onAC, idleSeconds: readings.idleSeconds,
                           fans: hardware.fans())
    }
}
