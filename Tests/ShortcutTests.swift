import AppKit
import Carbon.HIToolbox

@main
struct ShortcutTests {
    @MainActor
    static func main() {
        let app = NSApplication.shared
        app.setActivationPolicy(.prohibited)

        func event(_ key: Int, _ name: String, _ flags: NSEvent.ModifierFlags) -> NSEvent {
            NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0,
                windowNumber: 0, context: nil, characters: name,
                charactersIgnoringModifiers: name, isARepeat: false, keyCode: UInt16(key)
            )!
        }
        let shortcut = GlobalShortcut.shared
        shortcut.install { fatalError("Unexpected playback during shortcut setup") }
        defer { shortcut.clear() }
        precondition(shortcut.issue == nil)
        shortcut.startRecording()
        app.sendEvent(event(kVK_ANSI_X, "x", .shift))
        precondition(shortcut.recording && shortcut.issue != nil)
        app.sendEvent(event(kVK_Escape, "\u{1b}", []))
        precondition(!shortcut.recording && shortcut.shortcut == nil)

        let all: NSEvent.ModifierFlags = [.control, .option, .shift, .command]
        let testEvent = event(kVK_ANSI_9, "9", all)
        let key = KeyCombination(event: testEvent)!
        precondition(key.display.hasPrefix("⌃⌥⇧⌘"))
        let conflict = event(kVK_ANSI_8, "8", all)
        var other: EventHotKeyRef?
        let status = RegisterEventHotKey(
            UInt32(kVK_ANSI_8), key.modifiers, EventHotKeyID(signature: 0x54455354, id: 2),
            GetApplicationEventTarget(), UInt32(kEventHotKeyExclusive), &other
        )
        defer { if status == noErr, let other { UnregisterEventHotKey(other) } }

        shortcut.startRecording()
        app.sendEvent(testEvent)
        precondition(shortcut.shortcut == key && !shortcut.recording)
        shortcut.startRecording()
        app.sendEvent(conflict)
        precondition(shortcut.shortcut == key && shortcut.issue != nil)
        shortcut.clear()
        precondition(shortcut.shortcut == nil && shortcut.issue == nil)
        print("PASS: local shortcut capture, cancellation, system registration, conflict and removal")
    }
}
