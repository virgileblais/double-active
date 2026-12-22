import AVFoundation
import PHASE

@main
struct EngineTests {
    static func sample(format: AVAudioFormat, frequency: Float) -> CMSampleBuffer {
        let frames = Int(format.sampleRate / 100)
        let input = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: UInt32(frames))!
        input.frameLength = input.frameCapacity
        for i in 0..<frames {
            let value = 0.2 * sin(Float(i) * .pi * 2 * frequency / Float(format.sampleRate))
            for channel in 0..<Int(format.channelCount) {
                let index = format.isInterleaved ? 0 : channel
                let offset = format.isInterleaved ? i * input.stride + channel : i
                switch format.commonFormat {
                case .pcmFormatFloat32: input.floatChannelData![index][offset] = value
                case .pcmFormatInt16: input.int16ChannelData![index][offset] = Int16(value * 32767)
                case .pcmFormatInt32: input.int32ChannelData![index][offset] = Int32(Double(value) * Double(Int32.max))
                default: fatalError("Unexpected test format")
                }
            }
        }
        var sample: CMSampleBuffer?
        var timing = CMSampleTimingInfo(
            duration: CMTime(value: 1, timescale: Int32(format.sampleRate)),
            presentationTimeStamp: .zero, decodeTimeStamp: .invalid
        )
        let creation = CMSampleBufferCreate(
            allocator: nil, dataBuffer: nil, dataReady: false, makeDataReadyCallback: nil,
            refcon: nil, formatDescription: format.formatDescription,
            sampleCount: frames, sampleTimingEntryCount: 1, sampleTimingArray: &timing,
            sampleSizeEntryCount: 0, sampleSizeArray: nil, sampleBufferOut: &sample
        )
        precondition(creation == noErr)
        let setData = CMSampleBufferSetDataBufferFromAudioBufferList(
            sample!, blockBufferAllocator: nil, blockBufferMemoryAllocator: nil,
            flags: 0, bufferList: input.audioBufferList
        )
        precondition(setData == noErr)
        CMSampleBufferSetDataReady(sample!)
        return sample!
    }

    static func main() throws {
        let destination = AudioService.analysisOutput()
        precondition(destination.audioSettings[AVFormatIDKey] as? UInt32 == kAudioFormatLinearPCM)
        let signal = try MaskingSignal()
        let sink = InputSink(signal: signal)
        signal.setMetering(true)
        precondition(signal.snapshot.ambient.allSatisfy { $0 == 0 })
        let format = AVAudioFormat(standardFormatWithSampleRate: 48000, channels: 2)!
        let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 480)!
        let source = try AudioOutput.definition(calibrated: true)
        precondition(source.normalize && source.calibrationMode == .absoluteSpl)
        let raw = try AudioOutput.definition(calibrated: false)
        precondition(!raw.normalize && raw.calibrationMode == .none)
        for target in SoundLimit.range {
            let gain = SoundLimit(decibels: target).attenuation
            precondition(gain > 0 && gain <= 1)
            precondition(abs(source.level + 20 * log10(gain) - Double(target)) < 1e-8)
        }
        precondition(SoundLimit(enabled: false).attenuation == 1)
        var silent = ObjCBool(false)
        buffer.frameLength = buffer.frameCapacity
        func pull() {
            let result = signal.render(frames: 480, output: buffer.mutableAudioBufferList, silent: &silent)
            precondition(result == noErr)
        }
        pull()
        precondition(silent.boolValue)
        var peak: Float = 0
        var expected: UInt64 = 0
        let blocks = 2400
        let cases: [(AVAudioCommonFormat, Double, AVAudioChannelCount, Bool, Int)] = [
            (.pcmFormatFloat32, 44100, 1, false, 10),
            (.pcmFormatInt16, 48000, 2, true, 6),
            (.pcmFormatInt32, 96000, 2, false, 12),
            (.pcmFormatFloat32, 48000, 2, true, 8),
            (.pcmFormatInt16, 16000, 1, true, 6),
            (.pcmFormatFloat32, 24000, 1, false, 10),
        ]
        for (type, rate, channels, interleaved, band) in cases {
            let input = AVAudioFormat(
                commonFormat: type, sampleRate: rate, channels: channels, interleaved: interleaved
            )!
            let tone = sample(format: input, frequency: DABandHz(Int32(band)))
            for _ in 0..<blocks {
                sink.analyze(tone)
                pull()
                precondition(!silent.boolValue)
                for channel in 0..<2 {
                    for i in 0..<480 {
                        let x = buffer.floatChannelData![channel][i]
                        precondition(x.isFinite)
                        peak = max(peak, abs(x))
                    }
                }
            }
            expected += UInt64(rate * Double(blocks) / 100)
            precondition(signal.inputFrames == expected)
            let spectrum = signal.snapshot
            for trace in [spectrum.ambient, spectrum.masking] {
                precondition(abs(trace.reduce(0, +) - 1) < 1e-8)
                precondition(trace.max() == trace[band])
            }
        }
        precondition(peak > 0.05 && peak < 1)
        precondition(signal.outputFrames == UInt64(480 * (blocks * cases.count + 1)))
        print("PASS: \(cases.count) microphone formats → adaptive mix → 48 kHz stereo PHASE pull stream and SPL scale, input peak \(peak)")
    }
}
