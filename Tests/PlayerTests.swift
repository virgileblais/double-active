import AVFoundation

private actor TestAudio: AudioBackend {
    private(set) var starts = 0
    private(set) var stops = 0
    private(set) var running: AudioRoute?
    private(set) var attempts = 0
    private var faults = 0

    func failNext(_ count: Int) { faults = count }

    func start(route: AudioRoute) throws -> MaskingSignal {
        precondition(running == nil && route.input != nil && route.output != nil)
        attempts += 1
        // Synchronous device setup can finish even when canceled.
        Thread.sleep(forTimeInterval: 0.035)
        if faults > 0 {
            faults -= 1
            throw AudioError.outputUnavailable
        }
        starts += 1
        running = route
        return try MaskingSignal(sampleRate: 48000)
    }

    func stop() {
        precondition(running != nil)
        stops += 1
        running = nil
    }
}

@main
struct PlayerTests {
    @MainActor
    static func main() async throws {
        let suite = "PlayerTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let audio = TestAudio()
        let local = AudioEndpoint(id: 1, uid: "speaker", name: "Speakers", transport: 0)
        let headset = AudioEndpoint(id: 2, uid: "USB", name: "Headset", transport: 0)
        let a = AudioRoute(output: local, input: local)
        let b = AudioRoute(output: headset, input: headset)
        var selected = a
        var permission = AVAuthorizationStatus.denied
        // Legacy selections must not bypass permission or override the system route.
        defaults.set("Steady", forKey: "mode")
        defaults.set(0, forKey: "level")
        defaults.set("old", forKey: "outputUID")
        let player = Player(
            defaults: defaults, audio: audio, currentRoute: { selected },
            authorization: { permission }
        )
        precondition(player.needsSetup && player.preferences.mix == Mix())
        player.toggle()
        precondition(!player.requested)
        permission = .authorized
        player.toggle()
        await player.waitForTransition()
        precondition(player.phase == .playing && player.route == a)
        player.preferences.mix = Mix(protection: false, peak: -24)
        precondition(Preferences(defaults: defaults) == player.preferences)
        player.refreshRoute()
        let started = await audio.starts
        precondition(started == 1)

        selected = b
        player.refreshRoute()
        await player.waitForTransition()
        let actual = await audio.running
        precondition(player.phase == .playing && actual == b && player.message == nil)
        selected = AudioRoute(output: nil, input: nil)
        player.refreshRoute()
        await player.waitForTransition()
        let waiting = await audio.running
        precondition(player.requested && player.phase == .waiting && waiting == nil)
        selected = a
        player.refreshRoute()
        await player.waitForTransition()
        precondition(player.phase == .playing && player.route == a)
        selected = b
        player.refreshRoute()
        player.pause()
        await player.waitForTransition()
        precondition(player.phase == .idle && !player.requested && player.signal == nil)

        player.toggle()
        while player.phase != .starting { await Task.yield() }
        try await Task.sleep(for: .milliseconds(10))
        selected = a
        player.refreshRoute()
        await player.waitForTransition()
        let afterSwitch = await audio.running
        precondition(afterSwitch == a && player.requested && player.phase == .playing)
        permission = .denied
        player.refreshPermission()
        await player.waitForTransition()
        precondition(player.needsSetup && !player.requested && player.signal == nil)
        permission = .authorized
        player.toggle()
        while player.phase != .starting { await Task.yield() }
        player.pause()
        await player.waitForTransition()
        precondition(player.phase == .idle && player.signal == nil)

        await audio.failNext(1)
        player.toggle()
        await player.waitForTransition()
        precondition(player.phase == .playing && player.message == nil)
        let beforeStall = await audio.attempts
        // A stalled stream is reopened without requiring another Play.
        try await Task.sleep(for: .milliseconds(3100))
        await player.waitForTransition()
        let afterStall = await audio.attempts
        precondition(afterStall > beforeStall && player.requested)
        player.pause()
        await player.waitForTransition()

        await audio.failNext(4)
        player.toggle()
        await player.waitForTransition()
        precondition(player.message != nil && player.phase == .idle && !player.requested)
        let starts = await audio.starts
        let stops = await audio.stops
        precondition(stops == starts)
        print("PASS: permission, route races, reconnect, device loss, pause, revocation and retry bounds")
    }
}
