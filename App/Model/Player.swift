import AVFoundation
import Observation

protocol AudioBackend: Actor {
    func start(route: AudioRoute) async throws -> MaskingSignal
    func play() async
    func reduceLoudAudio(_ request: ReductionRequest?) async -> ReductionStatus
    func stop() async
}

extension AudioService: AudioBackend {}

@MainActor @Observable
final class Player {
    static let shared = Player()
    enum Phase { case idle, starting, playing, reconnecting, waiting, stopping }

    var preferences: Preferences {
        didSet {
            guard oldValue != preferences else { return }
            preferences.save(to: defaults)
            if oldValue.loudAudio != preferences.loudAudio
                || oldValue.choseSystemAudio != preferences.choseSystemAudio {
                refreshReduction()
            }
        }
    }
    private(set) var reduction: ReductionStatus = .off
    private var finishingAudioSetup = false
    var needsAudioSetup: Bool {
        preferences.loudAudio.enabled && (!preferences.choseSystemAudio || finishingAudioSetup)
    }
    private(set) var phase = Phase.idle
    private(set) var requested = false
    private(set) var signal: MaskingSignal?
    private(set) var route = AudioRoute(output: nil, input: nil)
    private(set) var hasResolvedRoute = false
    private(set) var permission: AVAuthorizationStatus?
    private(set) var requestingAccess = false
    private(set) var message: String?

    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let audio: any AudioBackend
    @ObservationIgnored private let authorization: DeviceLookup<AVAuthorizationStatus>
    @ObservationIgnored private let currentRoute: DeviceLookup<AudioRoute>
    @ObservationIgnored private var transition: Task<Void, Never>?
    @ObservationIgnored private var startup: Task<MaskingSignal, Error>?
    @ObservationIgnored private var monitoring: Task<Void, Never>?
    @ObservationIgnored private var reductionTask: Task<Void, Never>?
    @ObservationIgnored private var observingOutput = false
    @ObservationIgnored private var retry = 0
    @ObservationIgnored private var failures = 0

    init(
        defaults: UserDefaults = .standard, audio: any AudioBackend = AudioService(),
        currentRoute: @escaping @Sendable () -> AudioRoute = AudioRoute.current,
        authorization: @escaping @Sendable () -> AVAuthorizationStatus = {
            AVCaptureDevice.authorizationStatus(for: .audio)
        }
    ) {
        self.defaults = defaults
        self.audio = audio
        self.currentRoute = DeviceLookup(currentRoute)
        self.authorization = DeviceLookup(authorization)
        preferences = Preferences(defaults: defaults)
        if preferences.loudAudio.enabled {
            reduction = preferences.choseSystemAudio ? .requestingAccess : .setup
        }
    }

    var needsMicrophoneSetup: Bool { permission != .authorized }
    var needsSetup: Bool { needsMicrophoneSetup || needsAudioSetup }

    func refreshDevices() async {
        async let access: Void = refreshPermission()
        await refreshRoute()
        await access
    }

    func refreshPermission(invalidate: Bool = false) async {
        let next = await authorization.value(invalidate: invalidate)
        guard !Task.isCancelled else { return }
        if permission != next { permission = next }
        if needsSetup && requested { pause() }
    }

    func requestMicrophone() async {
        guard !requestingAccess else { return }
        requestingAccess = true
        if await authorization.value() == .notDetermined {
            _ = await AVCaptureDevice.requestAccess(for: .audio)
        }
        await refreshPermission(invalidate: true)
        requestingAccess = false
    }

    func refreshRoute(invalidate: Bool = false) async {
        let next = await currentRoute.value(invalidate: invalidate)
        guard !Task.isCancelled, !hasResolvedRoute || next != route else { return }
        hasResolvedRoute = true
        if next.output != route.output && preferences.loudAudio.enabled && !needsAudioSetup {
            reduction = .waitingForDevice
        }
        route = next
        refreshReduction()
        message = nil
        failures = 0
        if requested { reconcile() }
    }

    func toggle() {
        if requested {
            pause()
        } else {
            guard !needsAudioSetup, permission == nil || permission == .authorized else { return }
            message = nil
            failures = 0
            requested = true
            reconcile()
        }
    }

    func pause(reason: String? = nil) {
        requested = false
        message = reason
        reconcile()
    }

    func waitForTransition() async { await transition?.value }

    func beginAudioSetup() {
        finishingAudioSetup = true
        reduction = .requestingAccess
        setReductionEnabled(true)
    }

    func setReductionEnabled(_ enabled: Bool) {
        if !enabled { finishingAudioSetup = false }
        var updated = preferences
        updated.choseSystemAudio = true
        updated.loudAudio.enabled = enabled
        preferences = updated
    }

    func observeOutput() {
        observingOutput = true
        refreshReduction()
    }

    func retryReduction() {
        reduction = .requestingAccess
        retry += 1
        refreshReduction()
    }

    // Keep this task separate from microphone monitoring. Closing the player
    // popover or pausing masking must leave the rest of the Mac's audio alone.
    func refreshReduction() {
        guard observingOutput, hasResolvedRoute else { return }
        reductionTask?.cancel()
        let settings = preferences.loudAudio
        let request: ReductionRequest?
        if settings.enabled, preferences.choseSystemAudio, let device = route.output {
            request = ReductionRequest(output: device, settings: settings, retry: retry)
        } else {
            request = nil
            finishingAudioSetup = false
            reduction = !settings.enabled ? .off : (needsAudioSetup ? .setup : .waitingForDevice)
        }
        reductionTask = Task { [weak self, audio] in
            while !Task.isCancelled {
                let status = await audio.reduceLoudAudio(request)
                guard !Task.isCancelled, request != nil, self != nil else { return }
                if self?.reduction != status { self?.reduction = status }
                if case .active = status, self?.finishingAudioSetup == true {
                    self?.finishingAudioSetup = false
                }
                if status == .unavailable { return }
                do { try await Task.sleep(for: .milliseconds(300)) } catch { return }
            }
        }
    }

    func suspend() async {
        observingOutput = false
        reductionTask?.cancel()
        if requested { pause() }
        await waitForTransition()
        guard !observingOutput else { return }
        _ = await audio.reduceLoudAudio(nil)
    }

    // Keep the play request through temporary disconnects. Only one transition
    // owns the devices. A canceled opening is disposed of before it can unmute,
    // even when a driver finishes a blocking start after a newer request.
    private func reconcile() {
        startup?.cancel()
        monitoring?.cancel()
        guard transition == nil else { return }
        transition = Task {
            defer { transition = nil }
            while true {
                if signal != nil {
                    phase = requested ? .reconnecting : .stopping
                    await audio.stop()
                    self.signal = nil
                }
                guard requested else { phase = .idle; return }
                // Show the request immediately. Neither a cold driver nor a
                // permission lookup may block the menu bar or the Pause action.
                await refreshDevices()
                guard requested else { continue }
                guard !route.muted, route.output != nil, route.input != nil else {
                    phase = .waiting
                    return
                }
                let reconnecting = phase != .idle
                phase = reconnecting ? .reconnecting : .starting
                let delay = reconnecting ? 250 * (1 << failures) : 0
                let openingRoute = route
                let opening = Task { [audio] in
                    // HAL publishes several events when Bluetooth profiles change.
                    if delay > 0 { try await Task.sleep(for: .milliseconds(delay)) }
                    return try await audio.start(route: openingRoute)
                }
                startup = opening
                defer { startup = nil }
                do {
                    signal = try await opening.value
                    guard requested, !opening.isCancelled, let signal else { continue }
                    await refreshDevices()
                    guard requested, !opening.isCancelled, route == openingRoute else { continue }
                    await audio.play()
                    guard requested, !opening.isCancelled, route == openingRoute else { continue }
                    phase = .playing
                    monitor(signal)
                    return
                } catch {
                    guard requested, !opening.isCancelled else { continue }
                    await refreshDevices()
                    guard requested, !opening.isCancelled, route == openingRoute else { continue }
                    recover(from: error)
                }
            }
        }
    }

    private func recover(from error: Error) {
        if failures < 3 {
            failures += 1
            reconcile()
        } else {
            pause(reason: error.localizedDescription)
        }
    }

    private func monitor(_ active: MaskingSignal) {
        monitoring = Task { [weak self] in
            var lastInput = active.inputFrames
            var lastOutput = active.outputFrames
            var inputMisses = 0
            var outputMisses = 0
            var healthy = 0
            while !Task.isCancelled {
                do { try await Task.sleep(for: .milliseconds(500)) } catch { return }
                guard let self, self.requested else { return }
                let input = active.inputFrames
                let output = active.outputFrames
                inputMisses = input == lastInput ? inputMisses + 1 : 0
                outputMisses = output == lastOutput ? outputMisses + 1 : 0
                lastInput = input
                lastOutput = output
                healthy = inputMisses + outputMisses == 0 ? healthy + 1 : 0
                if healthy >= 10 { self.failures = 0 }
                if max(inputMisses, outputMisses) >= 4 {
                    await self.refreshDevices()
                    guard !Task.isCancelled, self.requested else { return }
                    self.recover(from: inputMisses >= 4 ? AudioError.inputStopped : AudioError.outputUnavailable)
                    return
                }
            }
        }
    }
}
