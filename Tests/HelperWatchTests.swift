import XCTest

final class HelperWatchTests: XCTestCase {
    private var watch = HelperWatch()
    private var now: TimeInterval = 1000

    /// Runs a refresh every two seconds and returns the last phase and every action.
    private func run(_ seconds: TimeInterval, answered: Bool = false, _ registration: HelperWatch.Registration,
                     removed: Bool = false) -> (HelperPhase, [HelperWatch.Action]) {
        var phase = HelperPhase.starting
        var actions: [HelperWatch.Action] = []
        let end = now + seconds
        while now < end {
            let (p, a) = watch.update(answered: answered, registration: registration, removedByUser: removed, now: now)
            phase = p
            if a != .none { actions.append(a) }
            now += 2
        }
        return (phase, actions)
    }

    /// The 1.0 bug: a helper busy for ten seconds was unregistered and stayed off.
    func testAShortSilenceIsIgnored() {
        _ = run(10, answered: true, .enabled)
        let (phase, actions) = run(10, .enabled)
        XCTAssertEqual(phase, .ready)
        XCTAssertEqual(actions, [])
    }

    func testAMissingHelperIsRegisteredUntilItWorks() {
        let (early, first) = run(10, .missing)
        XCTAssertEqual(early, .starting)
        XCTAssertGreaterThanOrEqual(first.count, 3)
        let (late, more) = run(600, .missing)
        XCTAssertEqual(late, .notInstalled)
        XCTAssertGreaterThanOrEqual(more.count, 9)
        XCTAssertTrue(more.allSatisfy { $0 == .register })
        XCTAssertEqual(run(4, answered: true, .enabled).0, .ready)
    }

    func testARemovedHelperStaysRemoved() {
        let (phase, actions) = run(300, .missing, removed: true)
        XCTAssertEqual(phase, .notInstalled)
        XCTAssertEqual(actions, [])
    }

    func testWaitingForApprovalDoesNothing() {
        let (phase, actions) = run(300, .needsApproval)
        XCTAssertEqual(phase, .needsApproval)
        XCTAssertEqual(actions, [])
    }

    func testALongSilenceReregistersOnce() {
        _ = run(4, answered: true, .enabled)
        let (phase, actions) = run(300, .enabled)
        XCTAssertEqual(phase, .notResponding)
        XCTAssertEqual(actions.filter { $0 == .reregister }.count, 1)
        XCTAssertGreaterThan(actions.filter { $0 == .reconnect }.count, 5)
    }
}
