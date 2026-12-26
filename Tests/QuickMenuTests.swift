import SwiftUI

// Exercise the actual menu row without installing a status item, showing
// a window, posting input events or connecting to any audio devices.
@main
struct QuickMenuTests {
    @MainActor
    static func main() async throws {
        let app = NSApplication.shared
        app.setActivationPolicy(.prohibited)
        let suite = "QuickMenuTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let player = Player(defaults: defaults, currentRoute: { AudioRoute(output: nil, input: nil) },
                            authorization: { .authorized })
        let controller = MenuBarController(player: player)
        await player.refreshDevices()
        precondition(controller.quickMenu().item(withTitle: "Masking") == nil)
        player.setReductionEnabled(false)

        let menu = controller.quickMenu()
        menu.update()
        precondition(menu.items.filter { !$0.isSeparatorItem }.map(\.title) ==
                     ["Masking", "Open Double Active", "Settings…", "Quit"])
        let quit = menu.item(withTitle: "Quit")!
        precondition(quit.action == #selector(NSApplication.terminate(_:)))
        precondition(quit.keyEquivalent == "q" && quit.keyEquivalentModifierMask == .command)

        let row = menu.item(withTitle: "Masking")!.view!
        let window = NSWindow(contentRect: row.frame, styleMask: .borderless, backing: .buffered, defer: false)
        window.contentView = row
        window.display()
        row.layoutSubtreeIfNeeded()
        let control = findSwitch(in: row)!
        precondition(control.isEnabled && control.state == .off)

        control.state = .on
        precondition(control.sendAction(control.action, to: control.target))
        await player.waitForTransition()
        precondition(player.requested && player.phase == .waiting)
        menu.performActionForItem(at: menu.indexOfItem(withTitle: "Masking"))
        await player.waitForTransition()
        precondition(!player.requested && player.phase == .idle)
        try await expect(control, .off)

        // Other playback controls can change the same state while the menu is open.
        player.toggle()
        try await expect(control, .on)
        control.state = .off
        precondition(control.sendAction(control.action, to: control.target))
        await player.waitForTransition()
        precondition(!player.requested && !window.isVisible && controller.item == nil)
        print("PASS: native masking switch, setup gate, pending playback, external changes, menu action and Quit shortcut")
    }

    @MainActor
    private static func findSwitch(in view: NSView) -> NSSwitch? {
        if let control = view as? NSSwitch { return control }
        for child in view.subviews {
            if let control = findSwitch(in: child) { return control }
        }
        return nil
    }

    @MainActor
    private static func expect(_ control: NSSwitch, _ state: NSControl.StateValue) async throws {
        for _ in 0..<50 where control.state != state {
            try await Task.sleep(for: .milliseconds(20))
            control.window?.displayIfNeeded()
        }
        precondition(control.state == state, "The switch did not follow playback")
    }
}
