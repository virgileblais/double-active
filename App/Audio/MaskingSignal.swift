import AVFoundation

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
