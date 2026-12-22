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

        let a = try MaskingSignal(sampleRate: 48000)
        let b = try MaskingSignal(sampleRate: 48000)
        let first = try AudioOutput(signal: a)
        let second = try AudioOutput(signal: b)
        try await Task.sleep(for: .milliseconds(700))
        precondition(a.outputFrames > 0 && b.outputFrames > 0)
        precondition(a.inputFrames == 0 && b.inputFrames == 0)
        first.stop()
        let count = b.outputFrames
        try await Task.sleep(for: .milliseconds(400))
        second.stop()
        precondition(b.outputFrames > count)
        precondition(AudioRoute.current() == selected)
        print("PASS: concurrent silent streams, unchanged system route, no microphone frames")
    }
}
