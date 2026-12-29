import XCTest

/// Two fans whose owner lets go some seconds after being asked, like the real ones.
private final class FakeFans: FanHardware {
    var manual = false
    var target: Double = 2300
    var letsGoAfter: TimeInterval? = 3
    var acceptsTarget = true
    var count = 2
    var requests = 0
    var releases = 0
    private var askedAt: TimeInterval?
    let clock: Clock

    init(_ clock: Clock) { self.clock = clock }

    func fans() -> [SMC.Fan] {
        if let askedAt, let letsGoAfter, clock.time - askedAt >= letsGoAfter { manual = true }
        return Array(repeating: SMC.Fan(actual: target, target: target, min: 2300, max: 7800, manual: manual), count: count)
    }
    func requestControl() { requests += 1; askedAt = askedAt ?? clock.time }
    func setTarget(rpm: Double) -> Bool {
        guard manual, acceptsTarget else { return false }
        target = rpm
        return true
    }
    func releaseControl() { releases += 1; manual = false; askedAt = nil; target = 2300 }
}

private final class Clock { var time: TimeInterval = 1000 }

final class FanControllerTests: XCTestCase {
    private var clock: Clock!
    private var fans: FakeFans!
    private var readings: Readings!
    private var controller: FanController!

    override func setUp() {
        clock = Clock()
        fans = FakeFans(clock)
        readings = Readings(temperature: 50, onAC: true, idleSeconds: 0)
        make()
    }

    private func make() {
        controller = FanController(hardware: fans, config: FanConfig(), version: "test",
                                   read: { [unowned self] in self.readings }, now: { [unowned self] in self.clock.time }, log: { _ in })
    }

    private func run(_ seconds: TimeInterval) {
        let end = clock.time + seconds
        while clock.time < end { clock.time += controller.step() }
    }

    private var state: FanState { controller.status.state }

    func testTakeoverIsReportedAndNeverWaits() {
        let started = Date()
        XCTAssertEqual(controller.step(), FanController.takeoverInterval)
        XCTAssertEqual(state, .takingOver)
        run(5)
        XCTAssertEqual(state, .boosting)
        XCTAssertEqual(fans.target, 3500)
        XCTAssertLessThan(Date().timeIntervalSince(started), 0.5)
    }

    func testGivesUpThenRetriesWhenMacOSKeepsTheFans() {
        fans.letsGoAfter = nil
        run(FanController.takeoverTimeout + 2)
        XCTAssertEqual(state, .smcRefused)
        XCTAssertGreaterThan(fans.releases, 0)
        fans.letsGoAfter = 1
        run(FanController.retryDelay + 5)
        XCTAssertEqual(state, .boosting)
    }

    func testReleasesOnBatteryAndWhenAway() {
        run(5)
        readings.onAC = false
        controller.step()
        XCTAssertEqual(state, .waitingForCharger)
        XCTAssertFalse(fans.manual)
        readings.onAC = true
        run(5)
        XCTAssertEqual(state, .boosting)
        readings.idleSeconds = 301
        controller.step()
        XCTAssertEqual(state, .idle)
        XCTAssertFalse(fans.manual)
    }

    func testUnplugDuringTakeoverReleases() {
        controller.step()
        readings.onAC = false
        controller.step()
        XCTAssertEqual(state, .waitingForCharger)
        XCTAssertEqual(fans.releases, 1)
    }

    func testSafetyOverridesALowMaximumAndHoldsUntilCool() {
        var config = FanConfig()
        config.mode = .max
        config.holdRPM = 4000
        _ = controller.apply(config)
        run(5)
        XCTAssertEqual(fans.target, 4000)
        readings.temperature = 96
        controller.step()
        XCTAssertEqual(state, .safety)
        XCTAssertEqual(fans.target, 7800)
        readings.temperature = 90
        run(4)
        XCTAssertEqual(state, .safety)
        readings.temperature = 80
        run(4)
        XCTAssertEqual(state, .max)
    }

    func testLosingTheSensorsHandsTheFansBack() {
        run(5)
        readings.temperature = nil
        controller.step()
        XCTAssertEqual(state, .boosting, "one missed reading is tolerated")
        run(8)
        XCTAssertEqual(state, .noReading)
        XCTAssertFalse(fans.manual)
        readings.temperature = 50
        run(6)
        XCTAssertEqual(state, .boosting)
    }

    func testTakesTheFansAgainWhenMacOSTookThem() {
        run(5)
        fans.releaseControl()
        controller.step()
        XCTAssertEqual(state, .takingOver)
        run(5)
        XCTAssertEqual(state, .boosting)
    }

    func testFreesFansLeftOverFromACrash() {
        fans.manual = true
        make()
        XCTAssertEqual(fans.releases, 1)
        XCTAssertFalse(fans.manual)
    }

    func testSleepReleasesAndResumes() {
        run(5)
        controller.pause(for: 5, reason: "sleep")
        XCTAssertFalse(fans.manual)
        controller.step()
        XCTAssertFalse(fans.manual)
        run(12)
        XCTAssertEqual(state, .boosting)
    }

    func testWindsDownGradually() {
        readings.temperature = 84
        run(6)
        XCTAssertEqual(fans.target, 6500)
        readings.temperature = 40
        clock.time += 0
        controller.step()
        XCTAssertGreaterThanOrEqual(fans.target, 6300)
        run(90)
        XCTAssertEqual(fans.target, 3500, accuracy: FanController.deadband)
    }

    func testBadSettingsAreClamped() {
        var config = FanConfig()
        config.minRPM = .nan
        config.maxRPM = 90_000
        config.startTemp = -5
        let kept = controller.apply(config)
        XCTAssertEqual(kept.minRPM, 2300)
        XCTAssertEqual(kept.maxRPM, 7800)
        XCTAssertEqual(kept.startTemp, 30)
    }

    func testNoFans() {
        fans.count = 0
        controller.step()
        XCTAssertEqual(state, .noFans)
        XCTAssertEqual(fans.requests, 0)
    }

    func testFilterIgnoresSpikesButNotRealHeat() {
        var filter = TemperatureFilter()
        _ = filter.add(50, elapsed: 0)
        XCTAssertLessThan(filter.add(65, elapsed: 1), 55)
        XCTAssertEqual(filter.add(90, elapsed: 1), 90)
    }

    /// A night with the lid shut: sleep, brief dark wakes, then someone opens it. macOS is slow
    /// to let go just after a wake, which is what used to finish the helper off.
    func testANightOfSleep() {
        run(5)
        for _ in 0 ..< 20 {
            controller.pause(for: 5, reason: "sleep")
            XCTAssertFalse(fans.manual, "the fans are macOS's during sleep")
            readings.idleSeconds += 900
            run(8)
            XCTAssertFalse(fans.manual, "nobody is there during a dark wake")
        }
        fans.letsGoAfter = 12
        readings.idleSeconds = 0
        run(16)
        XCTAssertEqual(state, .boosting)
    }

    func testSettingsFromAnEarlierVersionStillLoad() throws {
        let old = #"{"mode":"max","minRPM":3500,"maxRPM":6500,"startTemp":55,"fullTemp":80}"#
        let config = try JSONDecoder().decode(FanConfig.self, from: Data(old.utf8))
        XCTAssertEqual(config.mode, .max)
        XCTAssertNil(config.profile)
        XCTAssertEqual(config.sanitized(hardwareMin: 2300, hardwareMax: 7800).holdRPM, 7800)
    }

    func testLevelsSurviveTheTripThroughTheHelper() throws {
        for preset in FanPreset.allCases {
            let config = preset.apply(to: FanConfig(), hardwareMin: 2317, hardwareMax: 7826)
            let kept = try JSONDecoder().decode(FanConfig.self, from: JSONEncoder().encode(controller.apply(config)))
            XCTAssertEqual(kept.profile, preset)
        }
    }
}
