import AVFoundation
import CoreAudio

enum AudioError: LocalizedError {
    case noInput, noOutput, unsupportedFormat, inputStopped, outputStopped, outputUnavailable

    var errorDescription: String? {
        switch self {
        case .noInput: "Microphone unavailable. Choose another input or switch to Steady."
        case .noOutput: "Output disconnected."
        case .outputUnavailable: "Couldn’t start this output."
        case .unsupportedFormat: "This audio device uses an unsupported format."
        case .inputStopped: "The microphone stopped responding. Check the input or use Steady."
        case .outputStopped: "Audio output changed. Check your volume before playing again."
        }
    }
}

struct Microphone: Identifiable, Hashable, Sendable {
    let id: String
    let name: String

    static func devices() -> [AVCaptureDevice] {
        AVCaptureDevice.DiscoverySession(
            deviceTypes: [.microphone, .external], mediaType: .audio, position: .unspecified
        ).devices
    }

    static func resolve(_ id: String) -> AVCaptureDevice? {
        let devices = devices()
        if !id.isEmpty { return devices.first { $0.uniqueID == id } }
        // Using the built-in input avoids switching Bluetooth headsets to
        // a lower-bandwidth microphone profile. Never change the OS default.
        return devices.first { UInt32(bitPattern: $0.transportType) == kAudioDeviceTransportTypeBuiltIn }
            ?? AVCaptureDevice.default(for: .audio)
    }
}

private final class InputSink: NSObject, AVCaptureAudioDataOutputSampleBufferDelegate {
    private let signal: MaskingSignal

    init(signal: MaskingSignal) { self.signal = signal }

    func captureOutput(
        _ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer,
        from connection: AVCaptureConnection
    ) {
        signal.analyze(sampleBuffer)
    }
}

struct AudioFeed: Sendable {
    let signal: MaskingSignal
    let microphone: String?
    let outputID: AudioDeviceID
}

// startRunning and stopRunning are blocking. Serialize them away from both
// the main actor and the two independent audio callbacks.
actor AudioService {
    private var output: AVAudioEngine?
    private var input: AVCaptureSession?
    private var sink: InputSink?
    private let queue = DispatchQueue(label: "Double Active.analysis", qos: .userInitiated)

    func start(inputID: String?, outputUID: String) async throws -> AudioFeed {
        try Task.checkCancellation()
        guard let outputID = OutputDevice.resolve(outputUID) else { throw AudioError.noOutput }
        let engine = AVAudioEngine()
        if !outputUID.isEmpty { try OutputDevice.select(outputID, on: engine.outputNode) }
        let hardware = engine.outputNode.outputFormat(forBus: 0)
        guard hardware.channelCount > 0, hardware.sampleRate > 0,
            let format = AVAudioFormat(standardFormatWithSampleRate: hardware.sampleRate, channels: 2)
        else { throw AudioError.noOutput }

        let signal = try MaskingSignal(sampleRate: hardware.sampleRate)
        try signal.attach(to: engine, format: format)

        var deviceName: String?
        do {
            engine.prepare()
            do {
                try engine.start()
            } catch {
                throw AudioError.outputUnavailable
            }
            output = engine
            // Some devices report a successful start but never request audio.
            // Stay muted and keep the microphone closed until render begins.
            for _ in 0..<100 {
                if signal.outputFrames > 0 { break }
                try await Task.sleep(for: .milliseconds(20))
            }
            guard signal.outputFrames > 0 else { throw AudioError.outputUnavailable }
            try Task.checkCancellation()
            if let inputID {
                deviceName = try startInput(id: inputID, signal: signal)
            }
            try Task.checkCancellation()
            guard OutputDevice.resolve(outputUID) == outputID else { throw AudioError.outputStopped }
            return AudioFeed(signal: signal, microphone: deviceName, outputID: outputID)
        } catch {
            stop()
            throw error
        }
    }

    private func startInput(id: String, signal: MaskingSignal) throws -> String {
        guard AVCaptureDevice.authorizationStatus(for: .audio) == .authorized,
            let device = Microphone.resolve(id)
        else { throw AudioError.noInput }

        let session = AVCaptureSession()
        let source = try AVCaptureDeviceInput(device: device)
        let destination = AVCaptureAudioDataOutput()
        destination.audioSettings = [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVLinearPCMBitDepthKey: 32,
            AVLinearPCMIsFloatKey: true,
            AVLinearPCMIsBigEndianKey: false,
            AVLinearPCMIsNonInterleaved: false,
        ]
        let delegate = InputSink(signal: signal)
        destination.setSampleBufferDelegate(delegate, queue: queue)
        guard session.canAddInput(source) else { throw AudioError.noInput }
        session.addInput(source)
        guard session.canAddOutput(destination) else { throw AudioError.noInput }
        session.addOutput(destination)
        sink = delegate
        input = session
        session.startRunning()
        guard session.isRunning else { throw AudioError.inputStopped }
        return device.localizedName
    }

    func stop() {
        output?.stop()
        input?.stopRunning()
        output = nil
        input = nil
        sink = nil
    }
}
