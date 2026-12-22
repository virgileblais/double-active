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

    func analyze(_ sampleBuffer: CMSampleBuffer) {
        guard let format = sampleBuffer.formatDescription?.audioStreamBasicDescription,
            format.mFormatID == kAudioFormatLinearPCM,
            format.mFormatFlags & kAudioFormatFlagIsFloat != 0,
            format.mBitsPerChannel == 32
        else { return }
        try? sampleBuffer.withAudioBufferList { buffers, _ in
            guard let first = buffers.first, let bytes = first.mData,
                first.mNumberChannels > 0
            else { return }
            let available = first.mDataByteSize / 4 / first.mNumberChannels
            let frames = min(available, UInt32(clamping: sampleBuffer.numSamples))
            DAAnalyze(
                state, bytes.assumingMemoryBound(to: Float.self), frames,
                first.mNumberChannels, format.mSampleRate
            )
        }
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
