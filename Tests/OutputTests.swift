import AVFoundation

// Exercises actual audio units with a zero gain. Never requests the mic and
// never changes the computer's volume, sample rate or default device.
@main
struct OutputTests {
    @MainActor
    static func main() async {
        do {
            try await checkDevices()
        } catch {
            print("Audio test failed. Ensure the Mac is awake with an available output. \(error.localizedDescription)")
            exit(1)
        }
    }

    @MainActor
    static func checkDevices() async throws {
        let route = RouteObserver()
        guard let original = OutputDevice.resolve("") else { throw AudioError.noOutput }
        let selected = AudioRoute.current()
        precondition(selected.output?.id == original)
        if let output = selected.output, let mic = selected.input, output.bluetooth {
            let address = output.uid.dropLast(":output".count)
            if output.uid.hasSuffix(":output"), mic.uid == address + ":input" {
                precondition(mic.microphone()?.uniqueID == mic.uid)
                print("PASS: active Bluetooth output matches its capture device by UID")
            }
        }
        route.observe {}
        defer { route.stop() }

        let builtIn = OutputDevice.available().first(where: \.isBuiltIn)
        precondition(OutputDevice.resolve("missing-output-device") == nil)
        let uid = builtIn?.id ?? ""
        let first = AudioService()
        let second = AudioService()
        let a = try await first.start(inputID: nil, outputUID: uid)
        let b = try await second.start(inputID: nil, outputUID: uid)
        try await Task.sleep(for: .milliseconds(600))
        precondition(a.outputID == OutputDevice.resolve(uid))
        precondition(a.signal.outputFrames > 0 && b.signal.outputFrames > 0)
        precondition(a.signal.inputFrames == 0 && b.signal.inputFrames == 0)
        await first.stop()
        let count = b.signal.outputFrames
        try await Task.sleep(for: .milliseconds(400))
        await second.stop()
        precondition(b.signal.outputFrames > count)
        precondition(OutputDevice.resolve("") == original)
        print("PASS: concurrent silent output sessions on the selected device, no microphone frames")

        let standard = try await first.start(inputID: nil, outputUID: "")
        precondition(standard.outputID == original && standard.signal.outputFrames > 0)
        await first.stop()
        print("PASS: system default output")
    }
}
