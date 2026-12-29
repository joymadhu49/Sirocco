import Foundation

extension AppModel {
    /// What is going on, in a few words, and who has the fans and why.
    var headline: (title: String, detail: String) {
        switch phase {
        case .unsupported: return ("No fans", "This Mac cools itself without them.")
        case .notInstalled, .needsApproval: return ("Cooling is off", "macOS runs the fans.")
        case .starting: return ("Connecting", "macOS runs the fans until Sirocco is ready.")
        case .notResponding: return ("Not connected", "macOS runs the fans for now.")
        case .ready: break
        }
        switch status?.state {
        case .boosting: return ("Keeping it cool", "Following your \(level.title) curve.")
        case .max: return (config.holdRPM > hardwareMax - 200 ? "Full blast" : "Holding steady", "Holding \(Preferences.rpm(status?.targetRPM ?? 0)) until you change it.")
        case .safety: return ("Running hot", "Fans at full speed until the chip cools down.")
        case .takingOver: return ("Taking over the fans", "macOS needs a moment to let go.")
        case .waitingForCharger: return ("On battery", "macOS runs the fans until you plug in.")
        case .idle: return ("You're away", "macOS runs the fans until you're back.")
        case .off: return ("Cooling is off", "macOS runs the fans.")
        case .smcRefused: return ("macOS kept the fans", "Sirocco tries again in a few seconds.")
        case .noReading: return ("No temperature reading", "macOS runs the fans until the sensors answer.")
        case .noFans: return ("No fans", "This Mac cools itself without them.")
        case nil: return ("Connecting", "macOS runs the fans until Sirocco is ready.")
        }
    }
}
