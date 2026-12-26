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
            try await StreamStartup.connect(signal, route: route) { [output] reopening in
                try await output.attach(signal, to: device, reopening: reopening)
            }
            return signal
        } catch {
            // This attempt never unmuted, so there is no fade to drain.
            await stop(fade: false)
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

    func reduceLoudAudio(_ request: ReductionRequest?) async -> ReductionStatus {
        guard !Task.isCancelled else { return .off }
        return await output.configure(request)
    }

    func stop() async {
        await stop(fade: true)
    }

    private func stop(fade: Bool) async {
        await output.setPlaying(false)
        input?.stopRunning()
        if fade && input != nil { try? await Task.sleep(for: .milliseconds(90)) }
        await output.detach()
        input = nil
        sink = nil
    }
}

// Starting the microphone can move a Bluetooth headset from stereo to
// duplex while AudioDeviceStart is in flight. Keep capture alive through
// that change. Releasing it would switch the headset back to stereo.
enum StreamStartup {
    static func connect(
        _ signal: MaskingSignal, route: AudioRoute,
        currentRoute: @Sendable () -> AudioRoute = AudioRoute.current,
        attach: @Sendable (_ reopening: Bool) async throws -> Void
    ) async throws {
        let headset = route.input?.bluetooth == true && route.output?.bluetooth == true
        func checkRoute() throws {
            try Task.checkCancellation()
            guard currentRoute() == route else { throw AudioError.routeChanged }
        }

        try checkRoute()
        var reopened = false
        do {
            try await attach(false)
        } catch {
            // Format reads can throw a native Core Audio error before the
            // output path is constructed. Only retry on the same headset.
            guard headset, !(error is CancellationError) else { throw error }
            try await Task.sleep(for: .milliseconds(40))
            try checkRoute()
            try await attach(true)
            reopened = true
        }

        let started = ContinuousClock.now
        while signal.inputFrames == 0 || signal.outputFrames == 0 {
            try Task.checkCancellation()
            let elapsed = started.duration(to: .now)
            if elapsed >= .milliseconds(2500) { break }
            if headset, !reopened, signal.inputFrames > 0, signal.outputFrames == 0,
               elapsed >= .milliseconds(120) {
                try checkRoute()
                try await attach(true)
                reopened = true
                continue
            }
            try await Task.sleep(for: .milliseconds(10))
        }
        // No retry may make the source audible before both streams work.
        try checkRoute()
        guard signal.inputFrames > 0 else { throw AudioError.inputStopped }
        guard signal.outputFrames > 0 else { throw AudioError.outputUnavailable }
    }
}
