import AppKit
import SwiftUI

/// Owns the popover under the menu bar icon.
@MainActor
final class PopoverController: NSObject, NSPopoverDelegate {
    static let shared = PopoverController()

    private var popover: NSPopover?
    /// When the popover last closed. A click on the icon while it is open closes it before the
    /// click arrives, which would open it straight away again.
    private var closedAt = Date.distantPast

    private override init() { super.init() }

    func toggle(from button: NSStatusBarButton) {
        if popover != nil {
            hide()
        } else if Date().timeIntervalSince(closedAt) > 0.25 {
            show(from: button)
        }
    }

    private func show(from button: NSStatusBarButton) {
        let popover = NSPopover()
        popover.behavior = .transient
        popover.delegate = self
        // The menu bar has an appearance of its own, which follows the wallpaper.
        popover.appearance = NSApp.effectiveAppearance
        // Lets the colour at the top run on into the arrow.
        if #available(macOS 14.0, *) { popover.hasFullSizeContent = true }
        let content = NSHostingController(rootView: PopoverRoot())
        content.sizingOptions = [.preferredContentSize]
        popover.contentViewController = content
        self.popover = popover

        AppModel.shared.setViewing("popover", true)
        NSApp.activate(ignoringOtherApps: true)
        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        content.view.window?.makeKey()
    }

    func hide() { popover?.performClose(nil) }

    /// The content goes with the popover: a hidden SwiftUI view still redraws on every reading.
    func popoverDidClose(_ notification: Notification) {
        closedAt = Date()
        AppModel.shared.setViewing("popover", false)
        popover?.contentViewController = nil
        popover = nil
    }
}

struct PopoverRoot: View {
    var body: some View {
        PopoverView()
            .environmentObject(AppModel.shared)
            .environmentObject(Preferences.shared)
    }
}

struct VisualEffectBackground: NSViewRepresentable {
    var material: NSVisualEffectView.Material = .sidebar

    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = material
        view.blendingMode = .behindWindow
        view.state = .followsWindowActiveState
        return view
    }

    func updateNSView(_ nsView: NSVisualEffectView, context: Context) {}
}
