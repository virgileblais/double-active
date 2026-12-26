import AVFoundation
import ServiceManagement
import SwiftUI

// Settings is the only window scene. Playback and setup live in the status popover.
struct MenuBarScene: Scene {
    let menuBar: MenuBarController
    @Environment(\.openSettings) private var openSettings

    var body: some Scene {
        let player = menuBar.player
        Settings {
            SettingsView(player: player)
        }
        .restorationBehavior(.disabled)
        .onChange(of: menuBar.settingsRequested) {
            guard menuBar.settingsRequested else { return }
            menuBar.settingsRequested = false
            openSettings()
        }
        .onChange(of: player.requested) { menuBar.updateIcon() }
        .commands {
            CommandMenu("Sound") {
                Button(player.requested ? "Pause Masking" : "Play Masking") { player.toggle() }
                    .disabled(player.needsSetup)
                    .keyboardShortcut("p", modifiers: [.command, .shift])
            }
        }
    }
}

struct SettingsView: View {
    @Bindable var player: Player
    @State private var tab = 0

    var body: some View {
        TabView(selection: $tab) {
            Tab("Sound", systemImage: "waveform", value: 0) {
                SoundSettings(player: player)
            }
            Tab("General", systemImage: "gearshape", value: 1) {
                GeneralSettings(player: player)
            }
        }
        .frame(width: 470, height: 440)
    }
}

struct GeneralSettings: View {
    @Bindable var player: Player
    @State private var loginStatus = SMAppService.mainApp.status
    @State private var loginIssue: String?
    @State private var changingLogin = false
    private let shortcut = GlobalShortcut.shared

    var body: some View {
        Form {
            Section {
                Toggle("Open at login", isOn: Binding(
                    get: { loginStatus == .enabled || loginStatus == .requiresApproval },
                    set: changeLogin
                ))
                .disabled(changingLogin)
                if loginStatus == .requiresApproval {
                    Button("Approve in Login Items…") { SMAppService.openSystemSettingsLoginItems() }
                }
                if let loginIssue {
                    Text(loginIssue).foregroundStyle(.orange)
                }
            } footer: {
                Text("Double Active opens paused. Your microphone stays off until you press Play.")
            }
            Section {
                LabeledContent("Play or pause") {
                    if shortcut.recording {
                        Text("Press keys…").foregroundStyle(.secondary)
                        Button("Cancel") { shortcut.cancelRecording() }
                    } else {
                        Button(shortcut.shortcut?.display ?? "Record Shortcut") {
                            shortcut.startRecording()
                        }
                        if shortcut.shortcut != nil {
                            Button { shortcut.clear() } label: {
                                Image(systemName: "xmark.circle.fill")
                                    .symbolRenderingMode(.hierarchical)
                            }
                            .buttonStyle(.plain)
                            .help("Remove shortcut")
                            .accessibilityLabel("Remove shortcut")
                        }
                    }
                }
                if let issue = shortcut.issue {
                    Text(issue).foregroundStyle(.orange)
                }
            } header: {
                Text("Keyboard Shortcut")
            } footer: {
                Text("Works across apps while Double Active is open. Include Control, Option or Command.")
            }
            Section("Control Center") {
                Label {
                    Text("Open Control Center, click Edit Controls, then drag Double Active into Control Center or the menu bar.")
                        .fixedSize(horizontal: false, vertical: true)
                } icon: {
                    Image(systemName: "switch.2")
                }
            }
        }
        .formStyle(.grouped)
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            loginStatus = SMAppService.mainApp.status
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didResignActiveNotification)) { _ in
            if shortcut.recording { shortcut.cancelRecording() }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didResignKeyNotification)) { _ in
            if shortcut.recording { shortcut.cancelRecording() }
        }
        .onDisappear { if shortcut.recording { shortcut.cancelRecording() } }
    }

    private func changeLogin(_ enable: Bool) {
        changingLogin = true
        loginIssue = nil
        Task {
            do {
                if enable {
                    try SMAppService.mainApp.register()
                } else {
                    try await SMAppService.mainApp.unregister()
                }
            } catch {
                loginIssue = "Couldn’t update Login Items. \(error.localizedDescription)"
            }
            loginStatus = SMAppService.mainApp.status
            changingLogin = false
        }
    }
}

struct SoundSettings: View {
    @Bindable var player: Player
    var body: some View {
        Form {
            LimitControls(player: player)
            Section {
                let fallback = player.hasResolvedRoute ? "Unavailable" : "…"
                LabeledContent("Output", value: player.route.output?.name ?? fallback)
                LabeledContent("Microphone", value: player.route.input?.name ?? fallback)
                if player.permission == .notDetermined {
                    Button("Allow Microphone Access…") { Task { await player.requestMicrophone() } }
                        .disabled(player.requestingAccess)
                } else if player.permission == .denied {
                    Button("Open Microphone Settings…") { PermissionGuide.shared.show(for: player) }
                }
            } header: {
                Text("System Devices")
            } footer: {
                Text("Double Active follows your Mac’s output and uses its microphone when available. Bluetooth audio quality may change while the microphone is in use.")
            }
        }
        .formStyle(.grouped)
    }
}
