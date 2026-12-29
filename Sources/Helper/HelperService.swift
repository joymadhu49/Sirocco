import Foundation

/// The latest status, already encoded. The control loop writes it and XPC reads it, so the app
/// always gets an answer at once, whatever the control loop is doing.
final class StatusBox: @unchecked Sendable {
    private let lock = NSLock()
    private var data: Data?
    private var updated = uptime()

    func store(_ status: FanStatus) {
        let encoded = try? JSONEncoder().encode(status)
        lock.lock()
        data = encoded
        updated = uptime()
        lock.unlock()
    }

    var latest: Data? {
        lock.lock()
        defer { lock.unlock() }
        return data
    }

    /// Seconds since the control loop last finished a step.
    var age: TimeInterval {
        lock.lock()
        defer { lock.unlock() }
        return uptime() - updated
    }
}

/// Seconds the Mac has been awake. Unlike the clock, it stands still during sleep.
func uptime() -> TimeInterval { Double(clock_gettime_nsec_np(CLOCK_UPTIME_RAW)) / 1_000_000_000 }

enum ConfigStore {
    private static let url = URL(fileURLWithPath: "/Library/Application Support/Sirocco/config.json")

    static func load() -> FanConfig {
        guard let data = try? Data(contentsOf: url),
              let config = try? JSONDecoder().decode(FanConfig.self, from: data)
        else { return FanConfig() }
        return config
    }

    static func save(_ config: FanConfig) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(config).write(to: url, options: .atomic)
    }
}

final class HelperService: NSObject, SiroccoHelperProtocol, NSXPCListenerDelegate {
    private let status: StatusBox
    private let onApply: (FanConfig) -> Void
    private let onRestart: () -> Void

    init(status: StatusBox, onApply: @escaping (FanConfig) -> Void, onRestart: @escaping () -> Void) {
        self.status = status
        self.onApply = onApply
        self.onRestart = onRestart
    }

    func listener(_ listener: NSXPCListener, shouldAcceptNewConnection connection: NSXPCConnection) -> Bool {
        connection.exportedInterface = NSXPCInterface(with: SiroccoHelperProtocol.self)
        connection.exportedObject = self
        connection.resume()
        return true
    }

    func fetchStatus(withReply reply: @escaping (Data?) -> Void) { reply(status.latest) }

    func applyConfig(_ data: Data, withReply reply: @escaping (Bool) -> Void) {
        guard data.count < 64 * 1024, let config = try? JSONDecoder().decode(FanConfig.self, from: data) else {
            reply(false)
            return
        }
        onApply(config)
        reply(true)
    }

    func restart(withReply reply: @escaping (Bool) -> Void) {
        reply(true)
        onRestart()
    }
}
