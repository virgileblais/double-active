import AVFoundation

struct SpectrumSnapshot {
    let ambient: [Double]
    let masking: [Double]

    let ambientPower: Double
    let maskingPower: Double
    let outputFrames: UInt64

    // Keep the total energy as well as each band's share. A whisper and a
    // loud tone at the same frequency should have different visual weight.
    init(ambient: [Double], masking: [Double], outputFrames: UInt64) {
        precondition(ambient.count == Int(DABandCount) && ambient.count == masking.count)
        func distribution(_ powers: [Double], floor: Double) -> ([Double], Double) {
            let values = powers.map { $0.isFinite ? max(0, $0 - floor) : 0 }
            let total = values.reduce(0, +)
            return (total > 0 ? values.map { $0 / total } : values, total)
        }
        (self.ambient, ambientPower) = distribution(ambient, floor: 6.3e-8)
        (self.masking, maskingPower) = distribution(masking, floor: 0)
        self.outputFrames = outputFrames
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
    var snapshot: SpectrumSnapshot {
        let bands = 0..<Int32(DABandCount)
        return SpectrumSnapshot(
            ambient: bands.map { Double(DAInputPower(state, $0)) },
            masking: bands.map { Double(DAOutputPower(state, $0)) },
            outputFrames: outputFrames
        )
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
