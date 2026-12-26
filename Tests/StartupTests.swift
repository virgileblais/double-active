import AVFoundation
import SwiftUI
import Synchronization

private actor StartupAudio: AudioBackend {
    private(set) var starts: [AudioRoute] = []
    private(set) var outputs: [AudioEndpoint] = []

    func start(route: AudioRoute) throws -> MaskingSignal {
        starts.append(route)
        return try MaskingSignal()
    }

    func reduceLoudAudio(_ request: ReductionRequest?) -> ReductionStatus {
        guard let request else { return .off }
        outputs.append(request.output)
        return .active(level: nil, reduction: 0)
    }

    func play() {}
    func stop() {}
}

@main
struct StartupTests {
    @MainActor
    static func main() async throws {
        let app = NSApplication.shared
        app.setActivationPolicy(.prohibited)
        let suite = "StartupTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let original = AudioEndpoint(id: 1, uid: "old", name: "Speakers", transport: 0)
        let headset = AudioEndpoint(id: 2, uid: "new", name: "Headphones", transport: 0)
        let old = AudioRoute(output: original, input: original)
        let new = AudioRoute(output: headset, input: headset)
        let backend = StartupAudio()
        let release = DispatchSemaphore(value: 0)
        let reads = Mutex(0)
        let access = Mutex(0)

        defaults.set(true, forKey: "reduceLoudAudio")
        let start = ContinuousClock.now
        let player = Player(defaults: defaults, audio: backend, currentRoute: {
            precondition(!Thread.isMainThread)
            let count = reads.withLock { $0 += 1; return $0 }
            if count == 1 {
                precondition(release.wait(timeout: .now() + 10) == .success)
                return old
            }
            return new
        }, authorization: {
            precondition(!Thread.isMainThread)
            access.withLock { $0 += 1 }
            return .authorized
        })
        let bar = MenuBarController(player: player)
        let construction = start.duration(to: .now)
        precondition(reads.withLock { $0 == 0 } && access.withLock { $0 == 0 })
        precondition(!player.hasResolvedRoute && player.permission == nil && !player.requested)

        // Simulate a cold driver while the interface is already interactive.
        player.observeOutput()
        let scan = Task { await player.refreshRoute() }
        await player.refreshPermission()
        try await wait { reads.withLock { $0 == 1 } }
        precondition(!player.hasResolvedRoute && !player.needsSetup)
        let panel = PlayerPanel(player: player, playback: PlayerView(player: player), openSettings: {})
        let host = NSHostingController(rootView: panel.environment(\.scenePhase, .active))
        precondition(host.view.fittingSize == PlayerSize.panel)
        let menu = bar.quickMenu()
        let toggle = menu.indexOfItem(withTitle: "Masking")
        precondition(toggle >= 0 && menu.item(at: toggle)?.view != nil)
        menu.performActionForItem(at: toggle)
        precondition(player.requested)
        try await wait { access.withLock { $0 >= 2 } }
        precondition(reads.withLock { $0 == 1 }, "Play duplicated an in-flight device scan")
        menu.performActionForItem(at: toggle)
        precondition(!player.requested && !player.hasResolvedRoute)
        let responsive = start.duration(to: .now)

        // A different output is selected before the old snapshot returns.
        // Invalidate first, then release the worker on the next main turn.
        Task { @MainActor in release.signal() }
        await player.refreshRoute(invalidate: true)
        await scan.value
        await player.waitForTransition()
        precondition(player.route == new && reads.withLock { $0 == 2 })
        try await wait { player.reduction == .active(level: nil, reduction: 0) }
        let reduced = await backend.outputs
        let opened = await backend.starts
        precondition(reduced == [headset] && opened.isEmpty)
        await player.suspend()

        // A shortcut or Control Center invocation can arrive before the
        // initial permission and route snapshots. It must play exactly once.
        defaults.set(false, forKey: "reduceLoudAudio")
        let cold = Player(defaults: defaults, audio: backend, currentRoute: { new }, authorization: { .authorized })
        cold.toggle()
        await cold.waitForTransition()
        let played = await backend.starts
        precondition(played == [new] && cold.phase == .playing)
        await cold.suspend()

        let denied = Player(defaults: defaults, audio: backend, currentRoute: { new }, authorization: { .denied })
        denied.toggle()
        await denied.waitForTransition()
        let afterDenial = await backend.starts
        precondition(denied.needsMicrophoneSetup && !denied.requested && afterDenial == played)
        precondition(bar.item == nil && app.windows.allSatisfy { !$0.isVisible })
        print("PASS: player + menu model \(construction), offscreen controls \(responsive) before driver returned, cancellation, stale route, cold play and denial")
    }

    @MainActor
    private static func wait(until ready: () -> Bool) async throws {
        for _ in 0..<500 where !ready() {
            try await Task.sleep(for: .milliseconds(5))
        }
        precondition(ready(), "Startup did not make progress")
    }
}
