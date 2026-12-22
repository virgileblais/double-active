import AVFoundation

struct Mix: Equatable, Sendable {
    var level = 0.45
    var match = 0.85
    var protection = true
    var peak = -18
}

// The C++ engine owns its memory. The render block and the capture delegate
// each hold a strong reference for their entire lifetime. Their only shared
// mutable state is lock-free atomic data inside DAMasker.
final class MaskingSignal: @unchecked Sendable {
    private let state: OpaquePointer

    init(sampleRate: Double) throws {
        guard let state = DACreate(sampleRate, .random(in: 1...UInt32.max)) else {
            throw AudioError.unsupportedFormat
        }
        self.state = state
    }

    deinit { DADestroy(state) }

    func configure(_ mix: Mix) {
        DAConfigure(state, Float(mix.level), Float(mix.match), mix.protection ? Float(mix.peak) : 0)
    }

    var inputFrames: UInt64 { DAInputFrames(state) }
    var outputFrames: UInt64 { DAOutputFrames(state) }

    var spectrum: [Double] {
        (0..<Int32(DABandCount)).map { Double(DABandGain(state, $0)) }
    }

    func analyze(_ mono: UnsafePointer<Float>, frames: UInt32, sampleRate: Double) {
        DAAnalyze(state, mono, frames, 1, sampleRate)
    }

    func attach(to engine: AVAudioEngine, format: AVAudioFormat) throws {
        let node = AVAudioSourceNode(format: format) { [self] _, _, frames, output in
            let buffers = UnsafeMutableAudioBufferListPointer(output)
            guard buffers.count == 2,
                let left = buffers[0].mData, let right = buffers[1].mData,
                buffers[0].mDataByteSize >= frames * 4, buffers[1].mDataByteSize >= frames * 4
            else { return kAudio_ParamError }
            DARender(
                state, left.assumingMemoryBound(to: Float.self),
                right.assumingMemoryBound(to: Float.self), frames
            )
            return noErr
        }
        engine.attach(node)
        #if compiler(>=6.4)
        if #available(macOS 27, *) {
            try engine.connectNode(node, to: engine.mainMixerNode, format: format)
            return
        }
        #endif
        engine.connect(node, to: engine.mainMixerNode, format: format)
    }
}
