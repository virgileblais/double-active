import CoreAudio
import Foundation

struct LoudAudio: Equatable, Sendable {
    static let range = 50...100
    static let standard = 75
    static let references = 85...145

    // Design estimate for unknown outputs, not an Apple headphone calibration.
    // A flat 12.55 Pa/V transducer and unity RMS = 1 V yield about 116 dBA.
    // A measured reference can replace this assumption for each output UID.
    static let assumedReference = 116

    var enabled = true
    var decibels = standard
    var references: [String: Int] = [:]

    func reference(for uid: String) -> Int {
        guard let level = references[uid], Self.references.contains(level) else { return Self.assumedReference }
        return level
    }

    func adjustedReference(for uid: String, measured: Int, estimate: Int) -> Int? {
        guard (20...135).contains(measured), (1...199).contains(estimate) else { return nil }
        let adjusted = reference(for: uid) + measured - estimate
        return Self.references.contains(adjusted) ? adjusted : nil
    }
}

struct ReductionRequest: Equatable, Sendable {
    let output: AudioEndpoint
    let target: Int
    let reference: Int
    let retry: Int

    init(output: AudioEndpoint, settings: LoudAudio, retry: Int = 0) {
        self.output = output
        self.target = LoudAudio.range.contains(settings.decibels) ? settings.decibels : LoudAudio.standard
        self.reference = settings.reference(for: output.uid)
        self.retry = retry
    }
}

enum ReductionStatus: Equatable, Sendable {
    case off, setup, waitingForDevice, requestingAccess, unavailable
    case active(level: Int?, reduction: Int)

    static func reading(reference: Float, power: Float, gain: Float) -> Self {
        let value = reference + 10 * log10(power)
        let level = value.isFinite && value > 0 && value < 200 ? Int(value.rounded()) : nil
        let cut = gain.isFinite ? -20 * log10(min(1, max(1e-8, gain))) : 0
        return .active(level: level, reduction: Int(cut.rounded()))
    }
}

enum DeviceGain {
    // Core Audio reports gain, not an ear-level measurement. Prefer the
    // hardware's dB curve. Use the louder channel on devices without a master.
    static func read(_ device: AudioDeviceID, channels: UInt32) -> Float {
        func read<T>(_ selector: AudioObjectPropertySelector, _ channel: UInt32, _ initial: T) -> T? {
            var key = PropertyAddress(selector, scope: kAudioObjectPropertyScopeOutput, element: channel)
            var value = initial
            var size = UInt32(MemoryLayout<T>.size)
            guard AudioObjectHasProperty(device, &key) else { return nil }
            let status = withUnsafeMutablePointer(to: &value) {
                AudioObjectGetPropertyData(device, &key, 0, nil, &size, $0)
            }
            return status == noErr && size == MemoryLayout<T>.size ? value : nil
        }

        func decibels(_ channel: UInt32) -> Float? {
            let value: Float
            if let db = read(kAudioDevicePropertyVolumeDecibels, channel, Float(0)), db.isFinite {
                value = db
            } else {
                // A slider fraction is not necessarily linear gain. Ask
                // the device to convert it using its own volume curve.
                guard let scalar = read(kAudioDevicePropertyVolumeScalar, channel, Float(0)),
                      (0...1).contains(scalar),
                      let db = read(kAudioDevicePropertyVolumeScalarToDecibels, channel, scalar),
                      db.isFinite else { return nil }
                value = db
            }
            let range = read(kAudioDevicePropertyVolumeRangeDecibels, channel, AudioValueRange())
            let maximum = Float(range?.mMaximum ?? 0)
            return max(-120, min(0, value - (maximum.isFinite ? maximum : 0)))
        }

        if let main = decibels(kAudioObjectPropertyElementMain) { return main }
        guard (1...32).contains(channels) else { return 0 }
        // Never deduct an assumed attenuation on hardware with no gain data.
        return (1...channels).map { decibels($0) ?? 0 }.max() ?? 0
    }
}
