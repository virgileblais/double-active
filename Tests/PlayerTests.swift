import AVFoundation
import Synchronization

private actor TestAudio: AudioBackend {
    private(set) var starts = 0
    private(set) var stops = 0
    private(set) var running: AudioRoute?
    private(set) var attempts = 0
    private var faults = 0
    private var permitted = true
    func allowSystemAudio(_ allowed: Bool) { permitted = allowed }
    private(set) var reductions = [ReductionRequest?]()

    func failNext(_ count: Int) { faults = count }

    func start(route: AudioRoute) throws -> MaskingSignal {
        precondition(running == nil && !route.muted && route.input != nil && route.output != nil)
        attempts += 1
        // Synchronous device setup can finish even when canceled.
        Thread.sleep(forTimeInterval: 0.035)
        if faults > 0 {
            faults -= 1
            throw AudioError.outputUnavailable
        }
        starts += 1
        running = route
        return try MaskingSignal()
    }

    func play() { precondition(running != nil) }

    func reduceLoudAudio(_ request: ReductionRequest?) -> ReductionStatus {
        reductions.append(request)
        guard request != nil else { return .off }
        return permitted ? .active(level: 68, reduction: 2) : .unavailable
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
        let now = ContinuousClock.now
        var retry = OutputRecovery()
        precondition(retry.pending(at: now) == nil)
        retry.recordFailure(at: now)
        precondition(retry.pending(at: now) == .requestingAccess)
        precondition(retry.pending(at: now.advanced(by: .milliseconds(350))) == nil)
        retry.recordFailure(at: now)
        precondition(retry.pending(at: now.advanced(by: .seconds(1))) == .requestingAccess)
        precondition(retry.pending(at: now.advanced(by: .seconds(2))) == nil)
        retry.recordFailure(at: now)
        precondition(retry.pending(at: now.advanced(by: .seconds(60))) == .unavailable)

        var denied = OutputRecovery()
        denied.stop()
        precondition(denied.pending(at: now.advanced(by: .seconds(60))) == .unavailable)
        let suite = "PlayerTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let audio = TestAudio()
        let local = AudioEndpoint(id: 1, uid: "speaker", name: "Speakers", transport: 0)
        let headset = AudioEndpoint(id: 2, uid: "USB", name: "Headset", transport: 0)
        let a = AudioRoute(output: local, input: local)
        let b = AudioRoute(output: headset, input: headset)
        var calibrated = LoudAudio()
        calibrated.references[local.uid] = 112
        precondition(calibrated.adjustedReference(for: local.uid, measured: 70, estimate: 65) == 117)
        precondition(calibrated.adjustedReference(for: local.uid, measured: 65, estimate: 70) == 107)
        precondition(calibrated.adjustedReference(for: local.uid, measured: 100, estimate: 10) == nil)
        precondition(calibrated.adjustedReference(for: local.uid, measured: 0, estimate: 55) == nil)
        precondition(calibrated.reference(for: headset.uid) == LoudAudio.assumedReference)
        let selected = Mutex(a)
        let permission = Mutex(AVAuthorizationStatus.denied)
        // Legacy selections must not bypass permission or override the system route.
        defaults.set("Steady", forKey: "mode")
        defaults.set(0, forKey: "level")
        defaults.set("old", forKey: "outputUID")
        let player = Player(
            defaults: defaults, audio: audio, currentRoute: { selected.withLock { $0 } },
            authorization: { permission.withLock { $0 } }
        )
        await player.refreshDevices()
        func waitForRequest(_ expected: ReductionRequest?) async throws {
            for _ in 0..<200 {
                if let last = await audio.reductions.last, last == expected { return }
                try await Task.sleep(for: .milliseconds(5))
            }
            preconditionFailure("Incorrect reduction state")
        }
        precondition(player.needsSetup && player.needsAudioSetup && player.preferences.loudAudio == LoudAudio())
        player.observeOutput()
        try await waitForRequest(nil)
        player.toggle()
        precondition(!player.requested)
        // Setup must wait for a verified stream. Denial, Retry and the
        // explicit skip action must all leave the microphone untouched.
        await audio.allowSystemAudio(false)
        player.beginAudioSetup()
        precondition(player.needsAudioSetup && player.reduction == .requestingAccess)
        for _ in 0..<100 where player.reduction != .unavailable {
            try await Task.sleep(for: .milliseconds(5))
        }
        precondition(player.reduction == .unavailable && player.needsAudioSetup)
        player.toggle()
        precondition(!player.requested)
        await audio.allowSystemAudio(true)
        player.retryReduction()
        for _ in 0..<100 where player.needsAudioSetup {
            try await Task.sleep(for: .milliseconds(5))
        }
        precondition(player.reduction == .active(level: 68, reduction: 2) && !player.needsAudioSetup)
        player.setReductionEnabled(false)
        precondition(player.reduction == .off && !player.needsAudioSetup)
        try await waitForRequest(nil)
        // System audio access and microphone authorization are independent.
        player.setReductionEnabled(true)
        try await waitForRequest(ReductionRequest(output: local, settings: LoudAudio(), retry: 1))
        precondition(!player.requested && player.needsSetup)
        permission.withLock { $0 = .authorized }
        await player.refreshPermission()
        player.toggle()
        await player.waitForTransition()
        precondition(player.phase == .playing && player.route == a)
        player.preferences.loudAudio.decibels = 71
        player.preferences.loudAudio.references[local.uid] = 108
        try await waitForRequest(ReductionRequest(output: local, settings: player.preferences.loudAudio, retry: 1))
        precondition(Preferences(defaults: defaults) == player.preferences)
        await player.refreshRoute()
        player.setReductionEnabled(false)
        try await waitForRequest(nil)
        player.setReductionEnabled(true)
        try await waitForRequest(ReductionRequest(output: local, settings: player.preferences.loudAudio, retry: 1))
        let started = await audio.starts
        precondition(started == 1 && player.phase == .playing)

        selected.withLock { $0 = b }
        await player.refreshRoute()
        await player.waitForTransition()
        let actual = await audio.running
        let restored = ReductionRequest(output: headset, settings: player.preferences.loudAudio, retry: 1)
        try await waitForRequest(restored)
        precondition(restored.reference == LoudAudio.assumedReference && restored.target == 71)
        precondition(player.phase == .playing && actual == b && player.message == nil)
        selected.withLock { $0.muted = true }
        await player.refreshRoute()
        await player.waitForTransition()
        let muted = await audio.running
        precondition(player.phase == .waiting && player.requested && muted == nil)
        selected.withLock { $0.muted = false }
        await player.refreshRoute()
        await player.waitForTransition()
        precondition(player.phase == .playing)
        selected.withLock { $0 = AudioRoute(output: nil, input: nil) }
        await player.refreshRoute()
        await player.waitForTransition()
        let waiting = await audio.running
        precondition(player.requested && player.phase == .waiting && waiting == nil)
        selected.withLock { $0 = a }
        await player.refreshRoute()
        await player.waitForTransition()
        precondition(player.phase == .playing && player.route == a)
        selected.withLock { $0 = b }
        await player.refreshRoute()
        player.pause()
        await player.waitForTransition()
        precondition(player.phase == .idle && !player.requested && player.signal == nil)

        player.toggle()
        while player.phase != .starting { await Task.yield() }
        try await Task.sleep(for: .milliseconds(10))
        selected.withLock { $0 = a }
        await player.refreshRoute()
        await player.waitForTransition()
        let afterSwitch = await audio.running
        precondition(afterSwitch == a && player.requested && player.phase == .playing)
        permission.withLock { $0 = .denied }
        await player.refreshPermission()
        await player.waitForTransition()
        precondition(player.needsSetup && !player.requested && player.signal == nil)
        permission.withLock { $0 = .authorized }
        await player.refreshPermission()
        player.toggle()
        while player.phase != .starting { await Task.yield() }
        player.pause()
        await player.waitForTransition()
        precondition(player.phase == .idle && player.signal == nil)

        selected.withLock { $0.muted = true }
        player.toggle()
        await player.waitForTransition()
        precondition(player.phase == .waiting && player.signal == nil)
        player.pause()
        selected.withLock { $0.muted = false }
        await player.refreshRoute()
        await player.waitForTransition()
        precondition(!player.requested && player.phase == .idle)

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
        player.preferences.loudAudio.decibels = 65
        try await waitForRequest(ReductionRequest(output: local, settings: player.preferences.loudAudio, retry: 1))
        precondition(!player.requested)
        await player.suspend()
        try await waitForRequest(nil)
        defaults.set(110, forKey: "reductionDBA")
        precondition(Preferences(defaults: defaults).loudAudio.decibels == LoudAudio.standard)
        defaults.removeObject(forKey: "reduceLoudAudio")
        defaults.set(55, forKey: "targetSPL")
        defaults.set(true, forKey: "limitEnabled")
        precondition(!Preferences(defaults: defaults).choseSystemAudio)
        defaults.set(false, forKey: "limitEnabled")
        precondition(!Preferences(defaults: defaults).loudAudio.enabled)
        let starts = await audio.starts
        let stops = await audio.stops
        precondition(stops == starts)
        print("PASS: independent reduction, output references, opt-in, permission, route races, mute, reconnect, device loss, pause, revocation and retry bounds")
    }
}
