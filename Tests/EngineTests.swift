import AVFoundation

@main
struct EngineTests {
    static func main() throws {
        let inputFormat = AVAudioFormat(standardFormatWithSampleRate: 44100, channels: 1)!
        let input = AVAudioPCMBuffer(pcmFormat: inputFormat, frameCapacity: 441)!
        input.frameLength = input.frameCapacity
        for i in 0..<441 {
            input.floatChannelData![0][i] = 0.2 * sin(Float(i) * .pi * 2 * 2000 / 44100)
        }
        var sample: CMSampleBuffer?
        var timing = CMSampleTimingInfo(
            duration: CMTime(value: 1, timescale: 44100),
            presentationTimeStamp: .zero, decodeTimeStamp: .invalid
        )
        let creation = CMSampleBufferCreate(
            allocator: nil, dataBuffer: nil, dataReady: false, makeDataReadyCallback: nil,
            refcon: nil, formatDescription: inputFormat.formatDescription,
            sampleCount: 441, sampleTimingEntryCount: 1, sampleTimingArray: &timing,
            sampleSizeEntryCount: 0, sampleSizeArray: nil, sampleBufferOut: &sample
        )
        precondition(creation == noErr)
        let setData = CMSampleBufferSetDataBufferFromAudioBufferList(
            sample!, blockBufferAllocator: nil, blockBufferMemoryAllocator: nil,
            flags: 0, bufferList: input.audioBufferList
        )
        precondition(setData == noErr)
        CMSampleBufferSetDataReady(sample!)

        let signal = try MaskingSignal(sampleRate: 48000)
        let format = AVAudioFormat(standardFormatWithSampleRate: 48000, channels: 2)!
        let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 480)!
        let engine = AVAudioEngine()
        try engine.enableManualRenderingMode(.offline, format: format, maximumFrameCount: 480)
        try signal.attach(to: engine, format: format)
        try engine.start()
        defer { engine.stop() }

        signal.configure(Mix(level: 1))
        var peak: Float = 0
        for _ in 0..<300 {
            signal.analyze(sample!)
            let result = try engine.renderOffline(480, to: buffer)
            precondition(result == .success && buffer.frameLength == 480)
            for channel in 0..<2 {
                for i in 0..<480 {
                    let x = buffer.floatChannelData![channel][i]
                    precondition(x.isFinite)
                    peak = max(peak, abs(x))
                }
            }
        }
        precondition(peak > 0.05 && peak <= pow(10, -18.0 / 20))
        precondition(signal.inputFrames == 441 * 300)
        precondition(signal.outputFrames == 480 * 300)
        precondition(signal.spectrum.max() == signal.spectrum[10])
        print("PASS: CMSampleBuffer (44.1 kHz) → 2 kHz match → AVAudioEngine (48 kHz stereo), peak \(peak)")
    }
}
