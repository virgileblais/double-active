import AVFoundation

// Run the real output path with silence. Never open a microphone or change
// the system volume, sample rate or default devices.
@main
struct OutputTests {
    @MainActor
    static func main() async throws {
        let route = RouteObserver()
        let selected = AudioRoute.current()
        guard let output = selected.output else { throw AudioError.noOutput }
        if let mic = selected.input, output.bluetooth {
            let address = output.uid.dropLast(":output".count)
            if output.uid.hasSuffix(":output"), mic.uid == address + ":input" {
                precondition(mic.microphone()?.uniqueID == mic.uid)
                print("PASS: active Bluetooth output matches its capture device by UID")
            }
        }
        route.observe {}
        defer { route.stop() }

        let a = try MaskingSignal()
        let b = try MaskingSignal()
        let first = try AudioOutput(signal: a, calibrated: true)
        let second = try AudioOutput(signal: b, calibrated: false)
        try await Task.sleep(for: .milliseconds(700))
        precondition(a.outputFrames > 0 && b.outputFrames > 0)
        precondition(a.inputFrames == 0 && b.inputFrames == 0)
        // There is no capture input, so the signal remains zero even with
        // an open mixer. Check the real metaparameter, including a cut made
        // while an upward fade is still running.
        precondition(first.currentGain == 0 && second.currentGain == 0)
        first.apply(SoundLimit())
        try await Task.sleep(for: .milliseconds(1500))
        precondition(abs(first.currentGain - SoundLimit().attenuation) < 1e-5)
        first.apply(SoundLimit(decibels: 70))
        try await Task.sleep(for: .milliseconds(250))
        let lowered = SoundLimit(decibels: 45)
        first.apply(lowered)
        try await Task.sleep(for: .milliseconds(650))
        precondition(abs(first.currentGain - lowered.attenuation) < 1e-5)
        first.mute()
        try await Task.sleep(for: .milliseconds(250))
        precondition(first.currentGain == 0)
        print("PASS: initially muted, calibrated gain, lower limit during fade and mute")
        first.stop()
        let count = b.outputFrames
        try await Task.sleep(for: .milliseconds(400))
        second.stop()
        precondition(b.outputFrames > count)
        precondition(AudioRoute.current() == selected)
        print("PASS: concurrent silent streams, unchanged system route, no microphone frames")
    }
}
