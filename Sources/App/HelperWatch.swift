import Foundation

/// Where the helper stands, which decides what the app offers.
enum HelperPhase: Equatable {
    /// This Mac has no fans (MacBook Air), so there is nothing to control.
    case unsupported
    case notInstalled
    case needsApproval
    case starting
    case notResponding
    case ready
}

/// Looks after the helper, so the user does not have to. Fed the outcome of every refresh, it
/// says what to show and what, if anything, to do about it.
///
/// Two rules keep it from doing harm. Silence alone is never a reason to act quickly: launchd
/// already restarts a helper that crashes, and the helper restarts itself if it hangs. And a
/// missing helper is registered again for as long as it takes, because macOS refuses a
/// registration that comes too soon after the last one was removed.
struct HelperWatch {
    enum Registration { case missing, needsApproval, enabled }
    enum Action: Equatable { case none, register, reconnect, reregister }

    /// Silence shorter than this goes unmentioned.
    static let quietGrace: TimeInterval = 10
    static let reportAfter: TimeInterval = 30
    static let reconnectEvery: TimeInterval = 10
    static let reregisterAfter: TimeInterval = 90
    static let reregisterEvery: TimeInterval = 900
    private static let registerDelays: [TimeInterval] = [0, 2, 5, 10, 30]

    private var everAnswered = false
    private var silentSince: TimeInterval?
    private var lastReconnect: TimeInterval = 0
    private var lastReregister: TimeInterval?
    private var registerAttempts = 0
    private var nextRegister: TimeInterval = 0

    mutating func update(answered: Bool, registration: Registration, removedByUser: Bool,
                         now: TimeInterval) -> (HelperPhase, Action) {
        if answered {
            everAnswered = true
            silentSince = nil
            registerAttempts = 0
            nextRegister = 0
            return (.ready, .none)
        }

        switch registration {
        case .needsApproval:
            silentSince = nil
            return (.needsApproval, .none)

        case .missing:
            silentSince = nil
            if removedByUser { return (.notInstalled, .none) }
            // The first tries are quiet. After that the button is offered too.
            let phase: HelperPhase = registerAttempts < Self.registerDelays.count ? .starting : .notInstalled
            guard now >= nextRegister else { return (phase, .none) }
            registerAttempts += 1
            nextRegister = now + (registerAttempts < Self.registerDelays.count ? Self.registerDelays[registerAttempts] : 60)
            return (phase, .register)

        case .enabled:
            registerAttempts = 0
            nextRegister = 0
            let since = silentSince ?? now
            if silentSince == nil {
                silentSince = now
                lastReconnect = now
            }
            let silence = now - since
            let phase: HelperPhase = silence < Self.quietGrace && everAnswered ? .ready
                : (silence < Self.reportAfter ? .starting : .notResponding)
            if silence >= Self.reregisterAfter, lastReregister.map({ now - $0 >= Self.reregisterEvery }) ?? true {
                lastReregister = now
                return (phase, .reregister)
            }
            if now - lastReconnect >= Self.reconnectEvery {
                lastReconnect = now
                return (phase, .reconnect)
            }
            return (phase, .none)
        }
    }
}
