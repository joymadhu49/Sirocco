import Foundation
import IOKit
import IOKit.pwr_mgt

/// Calls back just before the Mac sleeps, and holds sleep until the callback returns.
final class SleepWatcher {
    // IOMessage.h defines these with a macro Swift does not import.
    private static let canSleep: UInt32 = 0xE000_0270
    private static let willSleep: UInt32 = 0xE000_0280

    private let onSleep: () -> Void
    private var rootPort: io_connect_t = 0
    private var notifier: io_object_t = 0
    private var port: IONotificationPortRef?

    init(queue: DispatchQueue, onSleep: @escaping () -> Void) {
        self.onSleep = onSleep
        let context = Unmanaged.passUnretained(self).toOpaque()
        rootPort = IORegisterForSystemPower(context, &port, { context, _, message, argument in
            guard let context else { return }
            Unmanaged<SleepWatcher>.fromOpaque(context).takeUnretainedValue().handle(message, argument)
        }, &notifier)
        if let port { IONotificationPortSetDispatchQueue(port, queue) }
    }

    private func handle(_ message: UInt32, _ argument: UnsafeMutableRawPointer?) {
        guard message == Self.canSleep || message == Self.willSleep else { return }
        if message == Self.willSleep { onSleep() }
        IOAllowPowerChange(rootPort, Int(bitPattern: argument))
    }
}
