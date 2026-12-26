import SwiftUI

@MainActor @Observable
final class MenuBarController: NSObject, NSPopoverDelegate {
    let player: Player
    private(set) var item: NSStatusItem?
    @ObservationIgnored private(set) lazy var popover: NSPopover = {
        let popover = NSPopover()
        popover.behavior = .transient
        popover.delegate = self
        return popover
    }()
    var settingsRequested = false

    // A transient popover starts closing on mouse-down, but isShown stays
    // true during the animation. Keep an explicit Open command in that gap.
    private enum Dismissal { case idle, closing, reopen }
    private var dismissal = Dismissal.idle

    init(player: Player) {
        self.player = player
    }

    func install() {
        guard item == nil else { return }
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        self.item = item
        item.autosaveName = "Double Active"
        item.isVisible = true
        if let button = item.button {
            button.target = self
            button.action = #selector(pressed)
            // Finish button tracking before the menu begins its own tracking loop.
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
            button.setAccessibilityHelp("Click for the player. Control-click for quick actions.")
        }
        updateIcon()
    }

    func updateIcon() {
        guard let button = item?.button else { return }
        let active = player.requested
        button.image = NSImage(resource: active ? .statusActive : .statusPaused)
        button.setAccessibilityLabel(active ? "Double Active, masking on" : "Double Active, masking paused")
    }

    @objc private func pressed() {
        let event = NSApp.currentEvent
        if event?.type == .rightMouseUp ||
            (event?.type == .leftMouseUp && event?.modifierFlags.contains(.control) == true) {
            showMenu()
        } else if popover.isShown {
            popover.performClose(nil)
        } else {
            showPlayer()
        }
    }

    @objc func showPlayer() {
        if dismissal != .idle {
            dismissal = .reopen
            return
        }
        guard let button = item?.button, !popover.isShown else { return }
        Task { await player.refreshPermission() }
        let panel = PlayerPanel(player: player, playback: PlayerView(player: player)) { [weak self] in
            self?.showSettings()
        }
        // This AppKit host has no SwiftUI window scene. Its lifetime is the
        // visible popover, so the live waveform can subscribe until it closes.
        let host = NSHostingController(rootView: panel.environment(\.scenePhase, .active))
        host.sizingOptions = [.preferredContentSize]
        popover.contentViewController = host
        popover.animates = !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        NSApp.activate()
        popover.show(relativeTo: button.bounds, of: button, preferredEdge: button.isFlipped ? .maxY : .minY)
        host.view.window?.makeKey()
        button.highlight(true)
    }

    func popoverWillClose(_ notification: Notification) {
        dismissal = .closing
        item?.button?.highlight(false)
    }

    func popoverDidClose(_ notification: Notification) {
        // Release the view's meter subscription without stopping playback.
        popover.contentViewController = nil
        let reopen = dismissal == .reopen
        dismissal = .idle
        if reopen { showPlayer() }
    }

    private func showMenu() {
        guard let button = item?.button else { return }
        popover.close()
        Task { await player.refreshPermission() }
        let menu = quickMenu()
        let bottom = button.isFlipped ? button.bounds.maxY : button.bounds.minY
        button.highlight(true)
        menu.popUp(positioning: nil, at: NSPoint(x: button.bounds.minX, y: bottom), in: button)
        button.highlight(popover.isShown && dismissal == .idle)
    }

    func quickMenu() -> NSMenu {
        let menu = NSMenu(title: "Double Active")
        @discardableResult
        func add(_ title: String, _ action: Selector, key: String = "") -> NSMenuItem {
            let entry = menu.addItem(withTitle: title, action: action, keyEquivalent: key)
            entry.target = self
            return entry
        }
        if !player.needsSetup {
            // Keep the menu action for keyboard selection. Hosting the toggle in
            // its own view preserves the switch style during menu tracking.
            let item = add(MaskingMenuSwitch.title, #selector(togglePlayback))
            let row = NSHostingView(rootView: MaskingMenuSwitch(player: player))
            row.autoresizingMask = [.width]
            row.setFrameSize(row.fittingSize)
            item.view = row
            menu.addItem(.separator())
        }
        add("Open Double Active", #selector(showPlayer))
        add("Settings…", #selector(showSettings), key: ",")
        menu.addItem(.separator())
        menu.addItem(withTitle: "Quit", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        return menu
    }

    @objc private func togglePlayback() {
        player.toggle()
    }

    @objc private func showSettings() {
        popover.close()
        NSApp.activate()
        settingsRequested = true
    }
}

private struct MaskingMenuSwitch: View {
    static let title = String(localized: "Masking")
    let player: Player

    private var isOn: Binding<Bool> {
        Binding(
            get: { player.requested },
            set: { if $0 != player.requested { player.toggle() } }
        )
    }

    var body: some View {
        Toggle(isOn: isOn) {
            Text(Self.title)
                .font(.body)
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
        }
        .toggleStyle(.switch)
        .controlSize(.small)
        .disabled(player.needsSetup)
        .padding(.horizontal, 14)
        .frame(minWidth: 184, minHeight: 32)
    }
}
