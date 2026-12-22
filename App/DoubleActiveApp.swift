import SwiftUI

@main
struct DoubleActiveApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @State private var player = Player.shared

    var body: some Scene {
        @Bindable var player = player
        Window("Double Active", id: "main") {
            MainView(player: player)
                .toolbarBackgroundVisibility(.hidden, for: .windowToolbar)
        }
        .windowResizability(.contentSize)
        .windowToolbarStyle(.unifiedCompact)
        .defaultPosition(.center)
        .commands {
            CommandMenu("Sound") {
                Button(player.requested ? "Pause Masking" : "Play Masking") { player.toggle() }
                    .disabled(player.needsSetup)
                    .keyboardShortcut("p", modifiers: [.command, .shift])
                Divider()
                ForEach(MaskingMode.allCases) { mode in
                    Button(mode.rawValue) { player.choose(mode) }
                }
            }
        }

        MenuBarExtra(isInserted: $player.preferences.menuBar) {
            QuickMenu(player: player)
        } label: {
            Label("Double Active", systemImage: player.requested ? "waveform.circle.fill" : "waveform.circle")
        }

        Settings {
            SettingsView(player: player)
        }
    }
}

struct MainView: View {
    let player: Player
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        ZStack {
            Soundscape()
            if player.needsSetup {
                SetupView(player: player)
            } else {
                PlayerView(player: player)
            }
        }
        .frame(width: 484, height: 448)
        .preferredColorScheme(.dark)
        .onAppear { AppDelegate.openMain = { openWindow(id: "main") } }
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                SettingsLink { Label("Settings", systemImage: "gearshape") }
                    .help("Settings (⌘,)")
            }
        }
    }
}

private struct QuickMenu: View {
    let player: Player
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        if !player.needsSetup {
            Button(player.requested ? "Pause Masking" : "Play Masking",
                   systemImage: player.requested ? "pause.fill" : "play.fill") {
                player.toggle()
            }
            if let date = player.stopDate {
                Button("Cancel Timer (\(date.formatted(date: .omitted, time: .shortened)))") {
                    player.scheduleStop(after: nil)
                }
            }
            Divider()
        }
        Button("Open Double Active") {
            openWindow(id: "main")
            NSApp.activate(ignoringOtherApps: true)
        }
        SettingsLink { Text("Settings…") }
        Divider()
        Button("Quit Double Active") { NSApp.terminate(nil) }
            .keyboardShortcut("q")
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private let outputRoute = OutputRoute()
    static var openMain: (() -> Void)?

    static func toggleFromSystem() async {
        let player = Player.shared
        player.toggle()
        await player.waitForTransition()
        if player.needsSetup || player.message != nil {
            openMain?()
            NSApp.activate(ignoringOtherApps: true)
        }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        outputRoute.observe { Player.shared.refreshOutputs() }
        GlobalShortcut.shared.install { Task { await AppDelegate.toggleFromSystem() } }
        NSWorkspace.shared.notificationCenter.addObserver(
            self, selector: #selector(sleep), name: NSWorkspace.willSleepNotification, object: nil
        )
    }

    func applicationDidBecomeActive(_ notification: Notification) {
        Player.shared.refreshPermission()
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        let player = Player.shared
        guard player.phase == .playing || player.phase == .stopping else { return .terminateNow }
        player.pause()
        Task {
            await player.waitForTransition()
            sender.reply(toApplicationShouldTerminate: true)
        }
        return .terminateLater
    }

    func applicationWillTerminate(_ notification: Notification) {
        outputRoute.stop()
    }

    @objc private func sleep() {
        if Player.shared.requested { Player.shared.pause() }
    }
}
