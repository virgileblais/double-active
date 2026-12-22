import AVFoundation

struct SpectrumSnapshot {
    let ambient: [Double]
    let masking: [Double]

    // Each trace describes the distribution of power across its own bands.
    // A quiet input must not turn tiny converter errors into a visible peak.
    fileprivate init(state: OpaquePointer) {
        func shares(_ read: (OpaquePointer?, Int32) -> Float, floor: Double) -> [Double] {
            let powers = (0..<Int32(DABandCount)).map { max(0, Double(read(state, $0)) - floor) }
            let total = powers.reduce(0, +)
            return total > 0 ? powers.map { $0 / total } : powers
        }
        ambient = shares(DAInputPower, floor: 6.3e-8)
        masking = shares(DAOutputPower, floor: 0)
    }
}

// The render handler and capture delegate each hold a strong reference for
// their lifetime. Shared mutable state consists entirely of C++ atomics.
final class MaskingSignal: @unchecked Sendable {
    static let rate = 48_000.0
    private let state: OpaquePointer

    init() throws {
        guard let state = DACreate(Self.rate, .random(in: 1...UInt32.max)) else {
            throw AudioError.unsupportedFormat
        }
        self.state = state
    }

    deinit { DADestroy(state) }

    var inputFrames: UInt64 { DAInputFrames(state) }
    var outputFrames: UInt64 { DAOutputFrames(state) }

    func setMetering(_ enabled: Bool) { DASetMetering(state, enabled) }
    var snapshot: SpectrumSnapshot { SpectrumSnapshot(state: state) }

    var spectrum: [Double] {
        (0..<Int32(DABandCount)).map { Double(DABandGain(state, $0)) }
    }

    func analyze(_ mono: UnsafePointer<Float>, frames: UInt32, sampleRate: Double) {
        DAAnalyze(state, mono, frames, 1, sampleRate)
    }

    func render(
        frames: AVAudioFrameCount, output: UnsafeMutablePointer<AudioBufferList>,
        silent: UnsafeMutablePointer<ObjCBool>
    ) -> OSStatus {
        let buffers = UnsafeMutableAudioBufferListPointer(output)
        guard buffers.count == 2,
              let left = buffers[0].mData, let right = buffers[1].mData,
              buffers[0].mDataByteSize / 4 >= frames, buffers[1].mDataByteSize / 4 >= frames
        else { return kAudio_ParamError }
        let audible = DARender(
            state, left.assumingMemoryBound(to: Float.self),
            right.assumingMemoryBound(to: Float.self), frames
        )
        silent.pointee = ObjCBool(!audible)
        return noErr
    }
}
