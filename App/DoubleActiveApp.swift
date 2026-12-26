import SwiftUI

@main
struct DoubleActiveApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @State private var player = Player.shared

    // MenuBarExtra uses the native image's scale representations and accessibility description.
    private var statusIcon: NSImage {
        let active = player.requested
        let icon = NSImage(resource: active ? .statusActive : .statusPaused)
        icon.accessibilityDescription = active
            ? String(localized: "Double Active, masking on")
            : String(localized: "Double Active, masking paused")
        return icon
    }

    var body: some Scene {
        @Bindable var player = player
        Window("Double Active", id: "main") {
            MainView(player: player)
                .containerBackground(.thinMaterial, for: .window)
                .toolbarBackgroundVisibility(.hidden, for: .windowToolbar)
        }
        .windowStyle(.hiddenTitleBar)
        .windowResizability(.contentSize)
        .windowToolbarStyle(.unifiedCompact)
        .defaultPosition(.center)
        .commands {
            CommandMenu("Sound") {
                Button(player.requested ? "Pause Masking" : "Play Masking") { player.toggle() }
                    .disabled(player.needsSetup)
                    .keyboardShortcut("p", modifiers: [.command, .shift])
            }
        }

        MenuBarExtra(isInserted: $player.preferences.menuBar) {
            QuickMenu(player: player)
        } label: {
            Image(nsImage: statusIcon)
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
            if player.needsMicrophoneSetup {
                SetupView(player: player)
            } else if player.needsAudioSetup {
                SystemAudioSetup(player: player)
            } else {
                PlayerView(player: player)
            }
        }
        .frame(width: PlayerSize.width, height: player.needsSetup ? PlayerSize.setupHeight : PlayerSize.height)
        .onAppear { AppDelegate.openMain = { openWindow(id: "main") } }
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                if player.reduction == .unavailable {
                    SettingsLink {
                        Label("Reduce Loud Audio unavailable", systemImage: "speaker.badge.exclamationmark")
                    }
                    .help("Reduce Loud Audio is unavailable. Open Sound settings to retry.")
                } else {
                    SettingsLink { Label("Settings", systemImage: "gearshape") }
                        .help("Settings (⌘,)")
                }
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
    private let routeObserver = RouteObserver()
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
        routeObserver.outputChanged = { Player.shared.refreshReduction() }
        routeObserver.observe { Player.shared.refreshRoute() }
        Player.shared.observeOutput()
        GlobalShortcut.shared.install { Task { await AppDelegate.toggleFromSystem() } }
        NSWorkspace.shared.notificationCenter.addObserver(
            self, selector: #selector(sleep), name: NSWorkspace.willSleepNotification, object: nil
        )
        NSWorkspace.shared.notificationCenter.addObserver(
            self, selector: #selector(wake), name: NSWorkspace.didWakeNotification, object: nil
        )
    }

    func applicationDidBecomeActive(_ notification: Notification) {
        Player.shared.refreshPermission()
        Player.shared.refreshRoute()
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        let player = Player.shared
        routeObserver.stop()
        Task {
            await player.suspend()
            sender.reply(toApplicationShouldTerminate: true)
        }
        return .terminateLater
    }

    func applicationWillTerminate(_ notification: Notification) {
        routeObserver.stop()
    }

    @objc private func sleep() {
        Task { await Player.shared.suspend() }
    }

    @objc private func wake() {
        Player.shared.refreshRoute()
        Player.shared.observeOutput()
    }
}
