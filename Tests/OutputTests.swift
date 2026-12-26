import CoreAudio
import Foundation

// Exercise the real HAL path with silence. The tap configuration is validated
// BEFORE registering its IOProc, which can prompt for system audio access.
@main
struct OutputTests {
    @MainActor
    static func main() async throws {
        let observer = RouteObserver()
        let selected = AudioRoute.current()
        guard let output = selected.output else { throw AudioError.noOutput }
        if let mic = selected.input, output.bluetooth {
            let address = output.uid.dropLast(":output".count)
            if output.uid.hasSuffix(":output"), mic.uid == address + ":input" {
                precondition(mic.microphone()?.uniqueID == mic.uid)
                print("PASS: active Bluetooth output matches its capture device by UID")
            }
        }
        await observer.observe {}

        let format = try OutputFormat(output)
        let gain = DeviceGain.read(output.id, channels: format.count)
        precondition(gain.isFinite && (-120...0).contains(gain))
        let test = LoudAudio()
        precondition(test.enabled && test.decibels == 75)
        precondition(ReductionStatus.reading(reference: 95, power: 0.01, gain: 0.5)
            == .active(level: 75, reduction: 6))

        let hal = AudioHardwareSystem.shared
        let original = try Set(hal.taps.map(\.id))
        let check = try OutputPath(format: format, mode: .reducing)
        precondition(!check.verified && check.callbacks == 0)
        let created = try Set(hal.taps.map(\.id)).subtracting(original)
        precondition(created.count == format.channels.count)
        for id in created {
            let tap = try AudioHardwareTap(id: id).description
            let own = try hal.process(for: getpid())!
            precondition(tap.isPrivate && tap.isExclusive && tap.processes.contains(own.id))
            precondition(tap.deviceUID == output.uid && tap.muteBehavior == .mutedWhenTapped)
        }
        check.close()
        for _ in 0..<20 {
            if try Set(hal.taps.map(\.id)).isDisjoint(with: created) { break }
            try await Task.sleep(for: .milliseconds(100))
        }
        let remaining = try Set(hal.taps.map(\.id))
        precondition(remaining.isDisjoint(with: created))
        print("PASS: private unstarted tap scoped to current device, host excluded, no capture, complete cleanup")

        let first = try OutputPath(format: format, mode: .direct)
        let second = SystemOutput()
        let a = try MaskingSignal()
        let b = try MaskingSignal()
        try first.start()
        first.setSource(a)
        try await second.attach(b, to: output)
        try await Task.sleep(for: .milliseconds(550))
        precondition(a.outputFrames > 0 && b.outputFrames > 0 && first.maskGain == 0)
        first.setPlaying(true)
        await second.setPlaying(true)
        for _ in 0..<50 {
            try await Task.sleep(for: .milliseconds(50))
            if first.maskGain == 1 && !first.invalid { break }
        }
        precondition(first.maskGain == 1 && !first.invalid, "ramp \(first.maskGain), invalid \(first.invalid), callbacks \(first.callbacks), frames \(a.outputFrames)")
        first.setPlaying(false)
        try await Task.sleep(for: .milliseconds(250))
        precondition(first.maskGain == 0)
        first.close()
        let count = b.outputFrames
        try await Task.sleep(for: .milliseconds(250))
        await second.detach()
        precondition(b.outputFrames > count)
        precondition(a.inputFrames == 0 && b.inputFrames == 0)
        precondition(AudioRoute.current() == selected)
        await observer.stop()
        print("PASS: concurrent silent output, independent pause, unchanged route and no microphone frames")
    }
}
