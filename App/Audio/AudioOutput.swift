import AVFoundation

// Always render through the system route, including when a Bluetooth
// microphone changes the output sample rate or channel layout.
final class AudioOutput {
    private let engine = AVAudioEngine()

    init(signal: MaskingSignal) throws {
        guard let format = AVAudioFormat(standardFormatWithSampleRate: 48000, channels: 2)
        else { throw AudioError.unsupportedFormat }
        try signal.attach(to: engine, format: format)
        engine.prepare()
        try engine.start()
    }

    func stop() { engine.stop() }
}
