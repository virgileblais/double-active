import AVFoundation
import Observation

protocol AudioBackend: Actor {
    func start(route: AudioRoute) async throws -> MaskingSignal
    func stop()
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
            if phase == .playing { signal?.configure(preferences.mix) }
        }
    }
    private(set) var phase = Phase.idle
    private(set) var requested = false
    private(set) var signal: MaskingSignal?
    private(set) var route: AudioRoute
    private(set) var permission: AVAuthorizationStatus
    private(set) var requestingAccess = false
    private(set) var message: String?

    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let audio: any AudioBackend
    @ObservationIgnored private let authorization: () -> AVAuthorizationStatus
    @ObservationIgnored private let currentRoute: () -> AudioRoute
    @ObservationIgnored private var transition: Task<Void, Never>?
    @ObservationIgnored private var startup: Task<MaskingSignal, Error>?
    @ObservationIgnored private var monitoring: Task<Void, Never>?
    @ObservationIgnored private var failures = 0

    init(
        defaults: UserDefaults = .standard, audio: any AudioBackend = AudioService(),
        currentRoute: @escaping () -> AudioRoute = AudioRoute.current,
        authorization: @escaping () -> AVAuthorizationStatus = {
            AVCaptureDevice.authorizationStatus(for: .audio)
        }
    ) {
        self.defaults = defaults
        self.audio = audio
        self.currentRoute = currentRoute
        self.authorization = authorization
        preferences = Preferences(defaults: defaults)
        permission = authorization()
        route = currentRoute()
    }

    var needsSetup: Bool { permission != .authorized }

    func refreshPermission() {
        permission = authorization()
        if needsSetup && requested { pause() }
    }

    func requestMicrophone() async {
        guard !requestingAccess else { return }
        requestingAccess = true
        if authorization() == .notDetermined {
            _ = await AVCaptureDevice.requestAccess(for: .audio)
        }
        requestingAccess = false
        refreshPermission()
    }

    func refreshRoute() {
        let next = currentRoute()
        guard next != route else { return }
        route = next
        message = nil
        failures = 0
        if requested { reconcile() }
    }

    func toggle() {
        if requested {
            pause()
        } else {
            refreshPermission()
            guard !needsSetup else { return }
            refreshRoute()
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

    func waitForTransition() async {
        await transition?.value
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
                if let signal {
                    phase = requested ? .reconnecting : .stopping
                    var faded = preferences.mix
                    faded.level = 0
                    signal.configure(faded)
                    try? await Task.sleep(for: .milliseconds(120))
                    await audio.stop()
                    self.signal = nil
                }
                guard requested else { phase = .idle; return }
                guard route.output != nil, route.input != nil else {
                    phase = .waiting
                    return
                }
                let reconnecting = phase != .idle
                phase = reconnecting ? .reconnecting : .starting
                let delay = reconnecting ? 250 * (1 << failures) : 0
                let opening = Task { [audio, route] in
                    // HAL publishes several events when Bluetooth profiles change.
                    if delay > 0 { try await Task.sleep(for: .milliseconds(delay)) }
                    return try await audio.start(route: route)
                }
                startup = opening
                do {
                    signal = try await opening.value
                    startup = nil
                    guard requested, !opening.isCancelled, let signal else { continue }
                    refreshPermission()
                    guard requested else { continue }
                    signal.configure(preferences.mix)
                    phase = .playing
                    monitor(signal)
                    return
                } catch {
                    startup = nil
                    guard requested, !opening.isCancelled else { continue }
                    refreshPermission()
                    guard requested else { continue }
                    if currentRoute() != route {
                        refreshRoute()
                    } else {
                        recover(from: error)
                    }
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
                    self.refreshPermission()
                    guard self.requested else { return }
                    if self.currentRoute() != self.route {
                        self.refreshRoute()
                    } else {
                        self.recover(from: inputMisses >= 4 ? AudioError.inputStopped : AudioError.outputUnavailable)
                    }
                    return
                }
            }
        }
    }
}
