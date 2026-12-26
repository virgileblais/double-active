import SwiftUI

@main
struct DoubleActiveApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate

    var body: some Scene {
        MenuBarScene(menuBar: AppDelegate.menuBar)
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    static let menuBar = MenuBarController(player: .shared)
    private let routeObserver = RouteObserver()
    private var registration: Task<Void, Never>?
    private var resume: Task<Void, Never>?

    static func toggleFromSystem() async {
        let player = Player.shared
        if !player.requested && player.needsMicrophoneSetup {
            await player.refreshPermission()
        }
        player.toggle()
        await player.waitForTransition()
        if player.needsSetup || player.message != nil { menuBar.showPlayer() }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        Self.menuBar.install()
        let player = Player.shared
        player.observeOutput()
        Task { await player.refreshPermission() }
        registration = Task { [routeObserver] in
            await routeObserver.observe(outputChanged: { player.refreshReduction() }) {
                await player.refreshRoute(invalidate: true)
            }
            guard !Task.isCancelled else { return }
            // Read after subscribing so no device switch is missed.
            await player.refreshRoute(invalidate: true)
        }
        GlobalShortcut.shared.install { Task { await AppDelegate.toggleFromSystem() } }
        NSWorkspace.shared.notificationCenter.addObserver(
            self, selector: #selector(sleep), name: NSWorkspace.willSleepNotification, object: nil
        )
        NSWorkspace.shared.notificationCenter.addObserver(
            self, selector: #selector(wake), name: NSWorkspace.didWakeNotification, object: nil
        )
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        Self.menuBar.showPlayer()
        return false
    }

    func applicationDidBecomeActive(_ notification: Notification) {
        Task { await Player.shared.refreshPermission() }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        let player = Player.shared
        registration?.cancel()
        resume?.cancel()
        Task { [routeObserver] in
            async let stopped: Void = routeObserver.stop()
            await player.suspend()
            await stopped
            sender.reply(toApplicationShouldTerminate: true)
        }
        return .terminateLater
    }

    @objc private func sleep() {
        resume?.cancel()
        Task { await Player.shared.suspend() }
    }

    @objc private func wake() {
        resume?.cancel()
        resume = Task {
            await Player.shared.refreshRoute(invalidate: true)
            guard !Task.isCancelled else { return }
            Player.shared.observeOutput()
        }
    }
}
