import AppKit
import ServiceManagement
import SwiftUI

// Sirocco is an AppKit app (NSStatusItem, so the icon can spin) with SwiftUI content.
//
// Three command line modes exist for support and QA, and exit without showing any UI:
//
//   Sirocco.app/Contents/MacOS/Sirocco --helper status|register|unregister|restart
//   Sirocco.app/Contents/MacOS/Sirocco --mode smart|max|off
//   Sirocco.app/Contents/MacOS/Sirocco --snapshot out.png [light|dark] [popover|cooling|temperature|processor|power|menuBar|general] [state]
//
// A snapshot shows live data, or made-up readings when it names a state: any FanState, or
// needsApproval, notInstalled, notResponding, starting, unsupported.
let arguments = CommandLine.arguments

MainActor.assumeIsolated {
    if let i = arguments.firstIndex(of: "--helper") {
        HelperCommand.run(arguments.count > i + 1 ? arguments[i + 1] : "status")
    }
    if let i = arguments.firstIndex(of: "--mode"), arguments.count > i + 1 {
        HelperCommand.setMode(arguments[i + 1])
    }
    if let i = arguments.firstIndex(of: "--snapshot"), arguments.count > i + 1 {
        Snapshot.render(to: arguments[i + 1], options: Array(arguments.dropFirst(i + 2)))
    }

    let app = NSApplication.shared
    let delegate = AppDelegate()
    app.delegate = delegate
    app.setActivationPolicy(.accessory)
    app.run()
}

@MainActor
enum HelperCommand {
    static func run(_ command: String) -> Never {
        let service = SMAppService.daemon(plistName: Identity.helperPlistName)
        switch command {
        case "register":
            do { try service.register() } catch { print("register: \(error.localizedDescription)") }
        case "unregister":
            var done = false
            service.unregister { error in
                if let error { print("unregister: \(error.localizedDescription)") }
                done = true
            }
            while !done { RunLoop.main.run(until: Date().addingTimeInterval(0.1)) }
        case "restart":
            print(wait { await HelperConnection().restart() } ? "restarting" : "restart: the helper did not answer")
            exit(0)
        default:
            break
        }
        print("helper: \(describe(service.status))")
        if service.status == .enabled { printStatus(wait { await HelperConnection().fetchStatus() }) }
        exit(0)
    }

    static func setMode(_ name: String) -> Never {
        guard let mode = FanMode(rawValue: name) else {
            print("mode: smart, max or off")
            exit(1)
        }
        let done = wait {
            let helper = HelperConnection()
            guard var config = await helper.fetchStatus()?.config else { return false }
            config.mode = mode
            return await helper.apply(config)
        }
        print(done ? "mode: \(name)" : "mode: the helper did not answer")
        exit(done ? 0 : 1)
    }

    private static func printStatus(_ status: FanStatus?) {
        guard let status else { return print("no answer") }
        let speeds = status.fans.map { "\(Int($0.actual))\($0.manual ? " held" : "")" }.joined(separator: ", ")
        print("version \(status.helperVersion), \(status.state.rawValue), mode \(status.config.mode.rawValue), "
            + "\(Int(status.chipTemp)) C, target \(Int(status.targetRPM)), fans \(speeds)")
    }

    private static func wait<T>(_ work: @escaping @MainActor () async -> T) -> T {
        var result: T?
        Task { @MainActor in result = await work() }
        while result == nil { RunLoop.main.run(until: Date().addingTimeInterval(0.02)) }
        return result!
    }

    static func describe(_ status: SMAppService.Status) -> String {
        switch status {
        case .notRegistered: "not registered"
        case .enabled: "enabled"
        case .requiresApproval: "requires approval in System Settings > General > Login Items"
        case .notFound: "not registered yet (run --helper register)"
        @unknown default: "unknown"
        }
    }
}

/// Renders the popover or a page of the main window to a PNG, for README screenshots and visual checks.
@MainActor
enum Snapshot {
    private static let phases: [String: HelperPhase] = [
        "needsApproval": .needsApproval, "notInstalled": .notInstalled, "notResponding": .notResponding,
        "starting": .starting, "unsupported": .unsupported
    ]

    static func render(to path: String, options: [String]) -> Never {
        NSApplication.shared.setActivationPolicy(.prohibited)
        let model = AppModel.shared
        if let state = options.compactMap(FanState.init(rawValue:)).first {
            model.showExample(state)
        } else if let phase = options.compactMap({ phases[$0] }).first {
            model.showExample(nil, phase: phase)
        } else {
            var finished = false
            Task {
                await model.refresh()
                finished = true
            }
            while !finished { RunLoop.main.run(until: Date().addingTimeInterval(0.05)) }
        }

        let pane = options.compactMap(Page.init(rawValue:)).first
        if let pane { model.page = pane }
        let host = NSHostingView(rootView: pane == nil ? AnyView(PopoverRoot().background(Theme.page)) : AnyView(MainRoot()))
        host.appearance = NSAppearance(named: options.contains("light") ? .aqua : .darkAqua)
        let size = pane == nil ? host.fittingSize : NSSize(width: 900, height: pane == .cooling ? 1000 : 700)
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: [.borderless],
                              backing: .buffered, defer: false)
        window.isOpaque = pane != nil
        window.backgroundColor = pane == nil ? .clear : .windowBackgroundColor
        window.appearance = host.appearance
        window.contentView = host
        host.frame = NSRect(origin: .zero, size: size)
        host.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.4))

        guard let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { exit(1) }
        host.cacheDisplay(in: host.bounds, to: rep)
        do {
            try rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path))
            print("wrote \(path) (\(Int(size.width))x\(Int(size.height)))")
            exit(0)
        } catch {
            print("snapshot: \(error.localizedDescription)")
            exit(1)
        }
    }
}
