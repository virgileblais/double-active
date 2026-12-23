import AVFoundation

enum AudioError: LocalizedError {
    case noInput, noOutput, unsupportedFormat, inputStopped, outputUnavailable, routeChanged

    var errorDescription: String? {
        switch self {
        case .noInput: "Waiting for a microphone"
        case .noOutput: "Waiting for an audio output"
        case .outputUnavailable: "Couldn’t start audio. Check Sound in System Settings."
        case .unsupportedFormat: "This device uses an unsupported audio format."
        case .inputStopped: "Couldn’t hear the microphone. Check Sound in System Settings."
        case .routeChanged: "Reconnecting…"
        }
    }
}

// AVCaptureSession start/stop are blocking. Only this actor owns the session.
// The serial capture delegate and render callback share the lock-free signal.
actor AudioService {
    private let output = SystemOutput()
    private var input: AVCaptureSession?
    private var sink: InputSink?
    private let queue = DispatchQueue(label: "Double Active.analysis", qos: .userInitiated)

    func start(route: AudioRoute) async throws -> MaskingSignal {
        try Task.checkCancellation()
        guard let device = route.output else { throw AudioError.noOutput }
        guard let mic = route.input else { throw AudioError.noInput }
        let signal = try MaskingSignal()
        do {
            // Opening the headset mic can switch the Bluetooth profile. Establish
            // capture before playback so we start against the resulting route.
            try startInput(mic, signal: signal)
            try Task.checkCancellation()
            guard AudioRoute.current() == route else { throw AudioError.routeChanged }
            try await output.attach(signal, to: device)

            // A successful start can still leave a driver stalled. Stay muted
            // until both devices are delivering buffers on this exact route.
            for _ in 0..<125 {
                if signal.inputFrames > 0 && signal.outputFrames > 0 { break }
                try await Task.sleep(for: .milliseconds(20))
            }
            try Task.checkCancellation()
            guard AudioRoute.current() == route else { throw AudioError.routeChanged }
            guard signal.inputFrames > 0 else { throw AudioError.inputStopped }
            guard signal.outputFrames > 0 else { throw AudioError.outputUnavailable }
            return signal
        } catch {
            await stop()
            throw error
        }
    }

    static func analysisOutput() -> AVCaptureAudioDataOutput {
        let destination = AVCaptureAudioDataOutput()
        destination.audioSettings = [AVFormatIDKey: kAudioFormatLinearPCM]
        return destination
    }

    private func startInput(_ mic: AudioEndpoint, signal: MaskingSignal) throws {
        guard AVCaptureDevice.authorizationStatus(for: .audio) == .authorized,
              let device = mic.microphone()
        else { throw AudioError.noInput }

        let session = AVCaptureSession()
        let source = try AVCaptureDeviceInput(device: device)
        let destination = Self.analysisOutput()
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
    }

    func play() async { await output.setPlaying(true) }

    func reduceLoudAudio(_ request: ReductionRequest?, polling: Bool) async -> ReductionStatus {
        guard !Task.isCancelled else { return .off }
        return await output.configure(request, polling: polling)
    }

    func stop() async {
        await output.setPlaying(false)
        input?.stopRunning()
        if input != nil { try? await Task.sleep(for: .milliseconds(90)) }
        await output.detach()
        input = nil
        sink = nil
    }
}
