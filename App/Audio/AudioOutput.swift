import AVFoundation
import PHASE

// PHASE routes its non-spatial channel mixer to the current system output.
// All PHASE objects stay on AudioService's actor. The pull handler captures
// only the signal, which owns the real-time C++ state.
final class AudioOutput {
    private let engine = PHASEEngine(updateMode: .automatic)
    private let event: PHASESoundEvent
    private let gate: PHASENumberMetaParameter
    private let calibrated: Bool
    private var target = 0.0

    // PHASE's absolute SPL calibration is device-dependent. It isn't a
    // measurement at the ear. Never fall back to raw output on setup failure.
    static func definition(calibrated: Bool) throws -> PHASEPullStreamNodeDefinition {
        guard let stereo = AVAudioChannelLayout(layoutTag: kAudioChannelLayoutTag_Stereo)
        else { throw AudioError.unsupportedFormat }
        let mixer = PHASEChannelMixerDefinition(channelLayout: stereo, identifier: "masking")
        mixer.gainMetaParameterDefinition = PHASENumberMetaParameterDefinition(
            value: 0, minimum: 0, maximum: 1, identifier: "gate"
        )
        let format = AVAudioFormat(standardFormatWithSampleRate: MaskingSignal.rate, channelLayout: stereo)
        let source = PHASEPullStreamNodeDefinition(
            mixerDefinition: mixer, format: format, identifier: "signal"
        )
        source.normalize = calibrated
        if calibrated {
            source.setCalibrationMode(calibrationMode: .absoluteSpl, level: SoundLimit.reference)
        }
        return source
    }

    init(signal: MaskingSignal, calibrated: Bool) throws {
        self.calibrated = calibrated
        let source = try Self.definition(calibrated: calibrated)
        let asset = try engine.assetRegistry.registerSoundEventAsset(rootNode: source, identifier: "mask")
        event = try PHASESoundEvent(engine: engine, assetIdentifier: asset.identifier)
        guard let stream = event.pullStreamNodes["signal"],
              let gate = event.metaParameters["gate"] as? PHASENumberMetaParameter
        else { throw AudioError.outputUnavailable }
        self.gate = gate
        stream.renderHandler = { silent, _, frames, output in
            signal.render(frames: frames, output: output, silent: silent)
        }
        try engine.start()
        event.start(completion: nil)
    }

    var currentGain: Double { (gate.value as? NSNumber)?.doubleValue ?? 0 }

    func apply(_ limit: SoundLimit) {
        guard calibrated == limit.enabled else { mute(); return }
        let gain = limit.attenuation
        if gain < max(target, currentGain) {
            // Apply a tighter limit immediately, even during an earlier fade.
            gate.value = gain
        } else {
            gate.fade(value: gain, duration: target == 0 ? 1.2 : 0.6)
        }
        target = gain
    }

    func mute() {
        gate.fade(value: 0, duration: 0.08)
        target = 0
    }

    func stop() {
        event.stopAndInvalidate()
        engine.stop()
    }
}
