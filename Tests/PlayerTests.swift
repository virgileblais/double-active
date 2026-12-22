import AVFoundation

private actor TestAudio: AudioBackend {
    var starts = 0
    var stops = 0
    var running = false

    func start(inputID: String?, outputUID: String) throws -> AudioFeed {
        precondition(!running)
        starts += 1
        // Simulate synchronous device setup on the audio actor.
        Thread.sleep(forTimeInterval: 0.03)
        if outputUID == "missing" { throw AudioError.noOutput }
        if inputID == "unavailable" { throw AudioError.noInput }
        running = true
        return AudioFeed(signal: try MaskingSignal(sampleRate: 48000), microphone: inputID, outputID: 1)
    }

    func stop() {
        precondition(running)
        stops += 1
        running = false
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
        // A legacy selection must not bypass the microphone requirement.
        defaults.set("Steady", forKey: "mode")
        defaults.set(0, forKey: "level")
        let denied = Player(defaults: defaults, audio: audio, authorization: { .denied })
        precondition(denied.needsSetup && denied.preferences.mix == Mix())
        denied.toggle()
        precondition(!denied.requested)
        var permission = AVAuthorizationStatus.authorized
        let player = Player(defaults: defaults, audio: audio, authorization: { permission })
        precondition(!player.needsSetup)
        player.toggle()
        while player.phase != .starting { await Task.yield() }
        player.preferences.inputID = "new"
        await player.waitForTransition()
        precondition(player.feed?.microphone == "new" && player.phase == .playing)
        player.preferences.mix = Mix(protection: false, peak: -24)
        precondition(Preferences(defaults: defaults) == player.preferences)
        permission = .denied
        player.refreshPermission()
        await player.waitForTransition()
        precondition(player.needsSetup && !player.requested && player.feed == nil)
        permission = .authorized
        player.refreshPermission()
        player.preferences.inputID = "unavailable"
        player.toggle()
        await player.waitForTransition()
        precondition(player.message != nil && player.phase == .idle && !player.requested)

        player.preferences.inputID = ""
        player.toggle()
        while player.phase != .starting { await Task.yield() }
        player.pause()
        await player.waitForTransition()
        precondition(player.phase == .idle && player.feed == nil)
        player.toggle()
        await player.waitForTransition()
        try await Task.sleep(for: .milliseconds(3350))
        await player.waitForTransition()
        precondition(player.message == AudioError.inputStopped.localizedDescription && !player.requested)
        player.toggle()
        await player.waitForTransition()
        player.preferences.outputUID = "missing"
        await player.waitForTransition()
        precondition(!player.requested && player.feed == nil)
        player.toggle()
        await player.waitForTransition()
        precondition(player.suggestOutput && player.message != nil && player.phase == .idle)
        player.preferences.outputUID = "speaker"
        await player.waitForTransition()
        precondition(player.message == nil && !player.suggestOutput && !player.requested)
        player.preferences.mix = Mix()
        let starts = await audio.starts
        let stops = await audio.stops
        precondition(stops == starts - 2) // One failed input and one failed output.
        defaults.set(12.0, forKey: "peak")
        defaults.set(Double.nan, forKey: "level")
        let sanitized = Preferences(defaults: defaults)
        precondition(sanitized.mix.peak == -18 && sanitized.mix.level == 0.45)
        print("PASS: setup, session races, permission revocation, microphone loss, failure recovery and preferences")
    }
}
