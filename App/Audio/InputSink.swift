import AVFoundation

// All conversion state belongs to the serial capture queue. AVCapture can
// supply native integer or float PCM, planar or interleaved. Normalize the
// layout at the original sample rate without reconfiguring the input device.
final class InputSink: NSObject, AVCaptureAudioDataOutputSampleBufferDelegate {
    private let signal: MaskingSignal
    private var previous: CMFormatDescription?
    private var converter: AudioConverterRef?

    init(signal: MaskingSignal) { self.signal = signal }

    deinit {
        if let converter { AudioConverterDispose(converter) }
    }

    func captureOutput(
        _ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer,
        from connection: AVCaptureConnection
    ) {
        analyze(sampleBuffer)
    }

    func analyze(_ buffer: CMSampleBuffer) {
        guard let description = buffer.formatDescription,
              var input = description.audioStreamBasicDescription,
              input.mFormatID == kAudioFormatLinearPCM,
              input.mBytesPerFrame > 0, input.mChannelsPerFrame > 0,
              (8000...384000).contains(input.mSampleRate)
        else { return }

        if previous != description || converter == nil {
            if let converter { AudioConverterDispose(converter) }
            converter = nil
            guard let mono = AVAudioFormat(standardFormatWithSampleRate: input.mSampleRate, channels: 1)
            else { return }
            var output = mono.streamDescription.pointee
            guard AudioConverterNew(&input, &output, &converter) == noErr else { return }
            previous = description
        }

        let count = buffer.numSamples
        guard let converter, count > 0, count <= 384000 else { return }
        try? buffer.withAudioBufferList { buffers, _ in
            guard !buffers.isEmpty,
                  buffers.allSatisfy({ $0.mData != nil && $0.mDataByteSize / input.mBytesPerFrame >= count })
            else { return }
            withUnsafeTemporaryAllocation(of: Float.self, capacity: count) { mono in
                guard let samples = mono.baseAddress else { return }
                var output = AudioBufferList(
                    mNumberBuffers: 1,
                    mBuffers: AudioBuffer(
                        mNumberChannels: 1, mDataByteSize: UInt32(count * MemoryLayout<Float>.size),
                        mData: samples
                    )
                )
                let status = AudioConverterConvertComplexBuffer(
                    converter, UInt32(count), buffers.unsafePointer, &output
                )
                guard status == noErr, output.mBuffers.mDataByteSize == count * MemoryLayout<Float>.size
                else { return }
                signal.analyze(samples, frames: UInt32(count), sampleRate: input.mSampleRate)
            }
        }
    }
}
