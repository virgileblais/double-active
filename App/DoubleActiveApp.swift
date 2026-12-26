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

    static func toggleFromSystem() async {
        let player = Player.shared
        player.toggle()
        await player.waitForTransition()
        if player.needsSetup || player.message != nil { menuBar.showPlayer() }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        Self.menuBar.install()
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

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        Self.menuBar.showPlayer()
        return false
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
