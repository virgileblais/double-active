import AVFoundation
import SwiftUI

// Run the real status button and Settings scene in a separate agent app.
// Events stay in its AppKit queue. No microphone, output tap or global shortcut.
@main
struct MenuBarTests: App {
    @NSApplicationDelegateAdaptor(InteractionCheck.self) private var check

    var body: some Scene { MenuBarScene(menuBar: check.bar) }
}

private actor SilentAudio: AudioBackend {
    func start(route: AudioRoute) throws -> MaskingSignal { try MaskingSignal() }
    func play() {}
    func stop() {}
    func reduceLoudAudio(_ request: ReductionRequest?) -> ReductionStatus { .off }
}

@MainActor
private final class InteractionCheck: NSObject, NSApplicationDelegate {
    let bar: MenuBarController
    private var opens = 0
    private var menu: NSMenu?

    override init() {
        let endpoint = AudioEndpoint(id: 1, uid: "test", name: "Headphones", transport: 0)
        let route = AudioRoute(output: endpoint, input: endpoint)
        let defaults = UserDefaults.standard
        defaults.set(false, forKey: "menuBar")  // Upgrade from a hidden menu bar item.
        defaults.removeObject(forKey: "reduceLoudAudio")
        let player = Player(defaults: defaults, audio: SilentAudio(), currentRoute: { route }, authorization: { .authorized })
        bar = MenuBarController(player: player)
        super.init()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        alarm(30) // Bound AppKit's nested menu tracking loop as well as the async checks.
        let center = NotificationCenter.default
        center.addObserver(self, selector: #selector(opened), name: NSPopover.didShowNotification, object: bar.popover)
        center.addObserver(self, selector: #selector(tracking), name: NSMenu.didBeginTrackingNotification, object: nil)
        center.addObserver(self, selector: #selector(tracking), name: NSMenu.didEndTrackingNotification, object: nil)
        bar.install()
        Task {
            await exercise()
            print("PASS: menu bar launch, clicks, anchored setup and player, keyboard, meter lifecycle, icons and Settings")
            NSApp.terminate(nil)
        }
    }

    @objc private func opened(_ notification: Notification) { opens += 1 }

    @objc private func tracking(_ notification: Notification) {
        guard let menu = notification.object as? NSMenu, menu.title == "Double Active" else { return }
        if notification.name == NSMenu.didBeginTrackingNotification {
            menu.perform(#selector(NSMenu.cancelTrackingWithoutAnimation), with: nil,
                         afterDelay: 0.03, inModes: [.eventTracking, .default])
        } else {
            self.menu = menu
        }
    }

    private func exercise() async {
        await expect("Status item missing") {
            // AppKit initially registers a zero-height window, then places it in the menu bar.
            guard let button = bar.item?.button, let window = button.window, let screen = window.screen else { return false }
            return NSRunningApplication.current.isFinishedLaunching && window.isVisible
                && !button.bounds.isEmpty && !window.frame.isEmpty && window.frame.maxY > screen.frame.maxY - 5
        }
        let button = bar.item!.button!
        let player = bar.player
        let popover = bar.popover
        let paused = NSImage(resource: .statusPaused).tiffRepresentation
        let active = NSImage(resource: .statusActive).tiffRepresentation
        precondition(active != nil && paused != nil && active != paused)
        precondition(button.image?.tiffRepresentation == paused && bar.item?.menu == nil)
        precondition(!popover.isShown && player.needsSetup && NSApp.activationPolicy() == .accessory)

        click(right: true)
        await expect("Menu unavailable during setup") { menu != nil }
        precondition(menu?.item(withTitle: "Play Masking") == nil && !popover.isShown)
        click()
        await expect("Left click did not open setup") { opens == 1 && popover.contentSize.height == PlayerSize.setupHeight }
        let setup = panelFrame()
        let anchor = button.window!.convertToScreen(button.convert(button.bounds, to: nil))
        precondition(setup.minX <= anchor.midX && setup.maxX >= anchor.midX)
        precondition(abs(setup.maxY - anchor.minY) < 40, "Setup must appear just below the button")
        player.setReductionEnabled(false)
        await expect("Setup did not resize into the player") {
            abs(panelFrame().maxY - setup.maxY) < 2 && panelFrame().size == NSSize(width: PlayerSize.width, height: PlayerSize.height)
        }
        click()
        await expect("Second click did not close the player") { !popover.isShown && popover.contentViewController == nil }
        click(control: true)
        await expect("Control-click did not open the menu") { menu != nil }
        precondition(!popover.isShown && menu?.items.filter({ !$0.isSeparatorItem }).map(\.title) ==
            ["Play Masking", "Open Double Active", "Settings…", "Quit Double Active"])

        click()
        await expect("Left click after the menu did not reopen") { opens == 2 }
        click(right: true)
        await expect("Right click on the open player did not open the menu") { menu != nil }
        choose("Open Double Active")
        await expect("Open was lost during dismissal") { opens == 3 && popover.isShown }
        await key(" ", code: 49)
        await expect("Space did not start playback or update the icon") {
            player.phase == .playing && button.image?.tiffRepresentation == active
        }
        let signal = player.signal!
        await expect("No live waveform in the popover") { metering(signal) }
        await key("\u{1b}", code: 53)
        await expect("Escape did not release the waveform") { !popover.isShown && !metering(signal) }
        precondition(player.requested && player.signal === signal)

        click(right: true)
        await expect("Right click failed while playing") { menu != nil }
        choose("Pause Masking")
        await expect("Pause did not update the hidden player") {
            player.phase == .idle && button.image?.tiffRepresentation == paused && !popover.isShown
        }
        click()
        await expect("Player did not reopen after Pause") { opens == 4 }
        await key(",", code: 43, modifiers: .command)
        await expect("Command-comma did not open Settings") { !popover.isShown && NSApp.keyWindow?.isVisible == true }
        let settings = NSApp.keyWindow!
        settings.performClose(nil)
        await expect("Settings did not close") { !settings.isVisible }
        click(right: true)
        await expect("Menu unavailable after closing Settings") { menu != nil }
        choose("Settings…")
        await expect("Menu failed to open Settings") { NSApp.keyWindow?.isVisible == true && !popover.isShown }
        precondition(NSApp.activationPolicy() == .accessory && bar.item?.button === button)
    }

    private func panelFrame() -> NSRect {
        let view = bar.popover.contentViewController!.view
        return view.window!.convertToScreen(view.convert(view.bounds, to: nil))
    }

    private func choose(_ title: String) {
        guard let menu, menu.item(withTitle: title) != nil else { fatalError("Missing \(title)") }
        menu.performActionForItem(at: menu.indexOfItem(withTitle: title))
    }

    private func click(right: Bool = false, control: Bool = false) {
        menu = nil
        let button = bar.item!.button!
        let location = button.convert(NSPoint(x: button.bounds.midX, y: button.bounds.midY), to: nil)
        let types: [NSEvent.EventType] = right ? [.rightMouseDown, .rightMouseUp] : [.leftMouseDown, .leftMouseUp]
        for type in types.reversed() {
            let event = NSEvent.mouseEvent(
                with: type, location: location, modifierFlags: control ? .control : [],
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: button.window!.windowNumber,
                context: nil, eventNumber: 1, clickCount: 1, pressure: 1
            )!
            NSApp.postEvent(event, atStart: true)
        }
    }

    private func key(_ text: String, code: UInt16, modifiers: NSEvent.ModifierFlags = []) async {
        let window = bar.popover.contentViewController!.view.window!
        await expect("The player did not gain keyboard focus") { window.isKeyWindow && NSApp.isActive }
        for type in [NSEvent.EventType.keyDown, .keyUp] {
            NSApp.sendEvent(NSEvent.keyEvent(
                with: type, location: .zero, modifierFlags: modifiers, timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: window.windowNumber, context: nil, characters: text, charactersIgnoringModifiers: text,
                isARepeat: false, keyCode: code
            )!)
        }
    }

    private func metering(_ signal: MaskingSignal) -> Bool {
        let format = AVAudioFormat(standardFormatWithSampleRate: MaskingSignal.rate, channels: 2)!
        let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 4800)!
        buffer.frameLength = buffer.frameCapacity
        var silent = ObjCBool(false)
        let samples = [Float](repeating: 0.05, count: 4800)
        signal.analyze(samples, frames: 4800, sampleRate: MaskingSignal.rate)
        _ = signal.render(frames: 4800, output: buffer.mutableAudioBufferList, silent: &silent)
        return signal.snapshot.maskingPower > 0
    }

    private func expect(_ message: String, _ condition: () -> Bool) async {
        for _ in 0..<150 {
            if condition() { return }
            try? await Task.sleep(for: .milliseconds(20))
        }
        print("FAIL: \(message). Panel opened \(opens) times. Playback requested: \(bar.player.requested).")
        exit(1)
    }
}
