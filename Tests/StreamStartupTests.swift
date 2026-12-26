import CoreAudio
import Foundation
import Synchronization

// Feed real input/output counters in memory. No Core Audio device, session
// or microphone is opened, even on a Mac with a connected Bluetooth headset.
@main
struct StreamStartupTests {
    static func input(_ signal: MaskingSignal) {
        var sample: Float = 0
        signal.analyze(&sample, frames: 1, sampleRate: 24_000)
    }

    static func render(_ signal: MaskingSignal) {
        var left: Float = 0
        var right: Float = 0
        _ = DARender(signal.state, &left, &right, 1)
    }

    static func main() async throws {
        let headset = AudioEndpoint(id: 1, uid: "test", name: "Headset", transport: kAudioDeviceTransportTypeBluetooth)
        let speaker = AudioEndpoint(id: 2, uid: "other", name: "Speakers", transport: 0)
        let route = AudioRoute(output: headset, input: headset)
        let other = AudioRoute(output: speaker, input: speaker)
        let attempts = Mutex<[Bool]>([])

        let ready = try MaskingSignal()
        try await StreamStartup.connect(ready, route: route, currentRoute: { route }) { reopening in
            precondition(!reopening)
            input(ready)
            render(ready)
        }

        // The headset delivers input, but the original stereo path never
        // receives a buffer. A fresh output must use the same input stream.
        let switched = try MaskingSignal()
        input(switched)
        let began = ContinuousClock.now
        try await StreamStartup.connect(switched, route: route, currentRoute: { route }) { reopening in
            attempts.withLock { $0.append(reopening) }
            if reopening { render(switched) }
        }
        let recovery = began.duration(to: .now)
        precondition(recovery < .seconds(1) && attempts.withLock { $0 == [false, true] })
        precondition(switched.inputFrames == 1 && switched.outputFrames == 1)

        let rejected = try MaskingSignal()
        try await StreamStartup.connect(rejected, route: route, currentRoute: { route }) { reopening in
            guard reopening else { throw AudioError.routeChanged }
            input(rejected)
            render(rejected)
        }

        let selection = Mutex(route)
        do {
            try await StreamStartup.connect(try MaskingSignal(), route: route, currentRoute: { selection.withLock { $0 } }) {
                precondition(!$0)
                selection.withLock { $0 = other }
                throw AudioError.routeChanged
            }
            preconditionFailure("Retried against a disconnected headset")
        } catch AudioError.routeChanged {}

        do {
            try await StreamStartup.connect(try MaskingSignal(), route: other, currentRoute: { other }) {
                precondition(!$0)
                throw AudioError.outputUnavailable
            }
            preconditionFailure("Unexpected success on a failed non-Bluetooth device")
        } catch AudioError.outputUnavailable {}

        // Until both streams deliver, cancellation must win over recovery.
        let silent = try MaskingSignal()
        let waiting = Task {
            try await StreamStartup.connect(silent, route: route, currentRoute: { route }) {
                precondition(!$0)
                render(silent)
            }
        }
        while silent.outputFrames == 0 { await Task.yield() }
        waiting.cancel()
        do {
            try await waiting.value
            preconditionFailure("Started playback without any microphone buffers")
        } catch is CancellationError {}
        print("PASS: healthy start, Bluetooth output recovery in \(recovery), format error, unplug, wired failure and cancellation")
    }
}
