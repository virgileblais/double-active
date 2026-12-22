import AVFoundation
import ServiceManagement
import SwiftUI

struct SettingsView: View {
    @Bindable var player: Player
    @State private var tab = 0

    var body: some View {
        TabView(selection: $tab) {
            Tab("General", systemImage: "gearshape", value: 0) {
                GeneralSettings(player: player)
            }
            Tab("Sound", systemImage: "waveform", value: 1) {
                SoundSettings(player: player)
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
                Toggle("Show in menu bar", isOn: $player.preferences.menuBar)
            } footer: {
                Text("Double Active opens paused. Your microphone stays off until you play in Adaptive mode.")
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
    @State private var inputs: [Microphone] = []

    var body: some View {
        Form {
            Section {
                if player.permission == .authorized {
                    Picker("Microphone", selection: $player.preferences.inputID) {
                        Text("Automatic").tag("")
                        ForEach(inputs) { input in
                            Text(input.name).tag(input.id)
                        }
                        if !player.preferences.inputID.isEmpty,
                            !inputs.contains(where: { $0.id == player.preferences.inputID }) {
                            Text("Disconnected").tag(player.preferences.inputID)
                        }
                    }
                } else if player.permission == .notDetermined {
                    Button("Allow Microphone Access…") { Task { await player.requestMicrophone() } }
                        .disabled(player.requestingAccess)
                } else {
                    Button("Open Microphone Settings…") { PermissionGuide.shared.show(for: player) }
                }
                HStack {
                    Text("Matching strength")
                    Spacer()
                    Slider(value: $player.preferences.mix.match, in: 0.1...1)
                        .labelsHidden()
                        .accessibilityLabel("Matching strength")
                        .frame(maxWidth: 160)
                    Text(player.preferences.mix.match, format: .percent.precision(.fractionLength(0)))
                        .monospacedDigit()
                        .frame(width: 42, alignment: .trailing)
                }
            } header: {
                Text("Adaptive Masking")
            } footer: {
                Text("Automatic prefers the built-in microphone to keep Bluetooth headphone playback clear. Other apps can still use the microphone.")
            }
            Section("Output") {
                OutputPicker(player: player)
                LimitControls(player: player)
                    .padding(.vertical, 5)
            }
        }
        .formStyle(.grouped)
        .onAppear {
            refreshInputs()
            player.refreshOutputs()
        }
        .onChange(of: player.permission) { refreshInputs() }
        .onReceive(NotificationCenter.default.publisher(for: AVCaptureDevice.wasConnectedNotification)) { _ in
            refreshInputs()
        }
        .onReceive(NotificationCenter.default.publisher(for: AVCaptureDevice.wasDisconnectedNotification)) { _ in
            refreshInputs()
        }
    }

    private func refreshInputs() {
        guard player.permission == .authorized else { inputs = []; return }
        inputs = Microphone.devices().map { Microphone(id: $0.uniqueID, name: $0.localizedName) }
    }
}


struct OutputPicker: View {
    @Bindable var player: Player

    var body: some View {
        Picker("Play through", selection: $player.preferences.outputUID) {
            Text("System Default").tag("")
            ForEach(player.outputs) { device in
                Text(device.name).tag(device.id)
            }
            let selected = player.preferences.outputUID
            if !selected.isEmpty && !player.outputs.contains(where: { $0.id == selected }) {
                Text("Disconnected").tag(selected)
            }
        }
    }
}
