import AppKit
import Carbon.HIToolbox
import Observation

struct KeyCombination: Codable, Equatable {
    let keyCode: UInt32
    let modifiers: UInt32
    let display: String

    init?(event: NSEvent) {
        let flags = event.modifierFlags
        guard !flags.intersection([.command, .control, .option]).isEmpty,
              !event.isARepeat
        else { return nil }

        let label: String
        switch Int(event.keyCode) {
        case kVK_Space: label = "Space"
        case kVK_LeftArrow: label = "←"
        case kVK_RightArrow: label = "→"
        case kVK_DownArrow: label = "↓"
        case kVK_UpArrow: label = "↑"
        case kVK_Return: label = "↩"
        case kVK_Tab, kVK_Escape, kVK_Delete, kVK_ForwardDelete: return nil
        default:
            guard let key = event.characters(byApplyingModifiers: [])?.uppercased(),
                  key.count == 1, key.rangeOfCharacter(from: .controlCharacters) == nil
            else { return nil }
            label = key
        }
        var combination: UInt32 = 0
        var symbols = ""
        for (flag, value, symbol) in [
            (NSEvent.ModifierFlags.control, controlKey, "⌃"),
            (.option, optionKey, "⌥"), (.shift, shiftKey, "⇧"), (.command, cmdKey, "⌘"),
        ] where flags.contains(flag) {
            combination |= UInt32(value)
            symbols += symbol
        }
        if combination == UInt32(cmdKey) && ["Q", "W", "H", "M", ",", "C", "V", "X", "Z", "A"].contains(label) {
            return nil
        }
        keyCode = UInt32(event.keyCode)
        modifiers = combination
        display = symbols + label
    }
}

@MainActor @Observable
final class GlobalShortcut {
    static let shared = GlobalShortcut()
    private static let key = "playbackShortcut"

    private(set) var shortcut: KeyCombination?
    private(set) var recording = false
    private(set) var issue: String?
    @ObservationIgnored private var monitor: Any?
    @ObservationIgnored private var registered: EventHotKeyRef?
    @ObservationIgnored private var handler: EventHandlerRef?
    @ObservationIgnored private var action: (() -> Void)?

    func install(action: @escaping () -> Void) {
        self.action = action
        guard handler == nil else { return }
        var type = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        let result = InstallEventHandler(GetApplicationEventTarget(), { _, event, _ in
            var id = EventHotKeyID()
            guard let event,
                GetEventParameter(
                    event, UInt32(kEventParamDirectObject), UInt32(typeEventHotKeyID),
                    nil, MemoryLayout<EventHotKeyID>.size, nil, &id
                ) == noErr, id.signature == 0x44414354, id.id == 1
            else { return OSStatus(eventNotHandledErr) }
            Task { @MainActor in
                let shortcut = GlobalShortcut.shared
                if shortcut.recording { shortcut.cancelRecording() }
                else { shortcut.action?() }
            }
            return noErr
        }, 1, &type, nil, &handler)
        guard result == noErr else {
            issue = "Couldn’t set up keyboard shortcuts."
            return
        }
        if let data = UserDefaults.standard.data(forKey: Self.key),
            let key = try? JSONDecoder().decode(KeyCombination.self, from: data) {
            assign(key)
        }
    }

    func startRecording() {
        guard !recording, handler != nil else { return }
        issue = nil
        recording = true
        // Local only, and only while the user is choosing the shortcut. The
        // global registration receives just this one combination.
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, self.recording else { return event }
            if event.keyCode == kVK_Escape {
                self.cancelRecording()
            } else if let key = KeyCombination(event: event) {
                self.cancelRecording()
                self.assign(key)
            } else if !event.isARepeat {
                self.issue = "Include ⌃, ⌥ or ⌘ with a key. Avoid common app shortcuts."
            }
            return nil
        }
    }

    func cancelRecording() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        recording = false
        issue = nil
    }

    func clear() {
        cancelRecording()
        if let registered { UnregisterEventHotKey(registered) }
        registered = nil
        shortcut = nil
        UserDefaults.standard.removeObject(forKey: Self.key)
    }

    private func assign(_ key: KeyCombination) {
        guard key != shortcut else { return }
        var next: EventHotKeyRef?
        let result = RegisterEventHotKey(
            key.keyCode, key.modifiers, EventHotKeyID(signature: 0x44414354, id: 1),
            GetApplicationEventTarget(), UInt32(kEventHotKeyExclusive), &next
        )
        guard result == noErr, let next else {
            issue = "\(key.display) is unavailable. Choose another shortcut."
            return
        }
        if let registered { UnregisterEventHotKey(registered) }
        registered = next
        shortcut = key
        UserDefaults.standard.set(try? JSONEncoder().encode(key), forKey: Self.key)
    }
}
