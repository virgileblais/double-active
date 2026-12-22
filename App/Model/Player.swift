import AVFoundation
import Observation

protocol AudioBackend: Actor {
    func start(inputID: String?, outputUID: String) async throws -> AudioFeed
    func stop()
}

extension AudioService: AudioBackend {}

@MainActor @Observable
final class Player {
    static let shared = Player()

    enum Phase { case idle, starting, playing, stopping }

    var preferences: Preferences {
        didSet {
            guard oldValue != preferences else { return }
            preferences.save(to: defaults)
            if preferences.outputUID != oldValue.outputUID {
                // A new route can have a very different physical volume.
                pause()
            } else if preferences.inputID != oldValue.inputID {
                message = nil
                suggestOutput = false
                startup?.cancel()
                if requested { reconcile() }
            } else if phase == .playing {
                feed?.signal.configure(preferences.mix)
            }
        }
    }
    private(set) var phase = Phase.idle
    private(set) var requested = false
    private(set) var feed: AudioFeed?
    private(set) var permission: AVAuthorizationStatus
    private(set) var requestingAccess = false
    private(set) var message: String?
    private(set) var suggestOutput = false
    private(set) var outputs: [OutputDevice] = []

    func refreshOutputs() {
        outputs = OutputDevice.available()
        if let feed, requested, feed.outputID != OutputDevice.resolve(preferences.outputUID) {
            pause(reason: AudioError.outputStopped.localizedDescription)
        }
    }

    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let audio: any AudioBackend
    @ObservationIgnored private let authorization: () -> AVAuthorizationStatus
    @ObservationIgnored private var transition: Task<Void, Never>?
    @ObservationIgnored private var startup: Task<AudioFeed, Error>?
    @ObservationIgnored private var monitoring: Task<Void, Never>?
    private var currentInput: String?
    private var currentOutput = ""

    private var matchesSelection: Bool {
        currentInput == preferences.inputID && currentOutput == preferences.outputUID
    }

    init(
        defaults: UserDefaults = .standard, audio: any AudioBackend = AudioService(),
        authorization: @escaping () -> AVAuthorizationStatus = {
            AVCaptureDevice.authorizationStatus(for: .audio)
        }
    ) {
        self.defaults = defaults
        self.audio = audio
        self.authorization = authorization
        preferences = Preferences(defaults: defaults)
        permission = authorization()
    }

    var needsSetup: Bool {
        permission != .authorized
    }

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

    func toggle() {
        if requested {
            pause()
        } else {
            refreshPermission()
            guard !needsSetup else { return }
            message = nil
            suggestOutput = false
            requested = true
            reconcile()
        }
    }

    func pause(reason: String? = nil, suggestOutput: Bool = false) {
        requested = false
        startup?.cancel()
        self.suggestOutput = suggestOutput
        if suggestOutput { outputs = OutputDevice.available() }
        message = reason
        reconcile()
    }

    func waitForTransition() async {
        await transition?.value
    }

    // One owner for start/stop. If the user toggles or switches inputs while
    // the OS opens a device, discard the stale result before unmuting it.
    private func reconcile() {
        guard transition == nil else { return }
        transition = Task {
            defer { transition = nil }
            while true {
                if let feed {
                    if requested && matchesSelection && phase == .playing {
                        return
                    }
                    monitoring?.cancel()
                    phase = .stopping
                    var faded = preferences.mix
                    faded.level = 0
                    feed.signal.configure(faded)
                    try? await Task.sleep(for: .milliseconds(120))
                    await audio.stop()
                    self.feed = nil
                }
                phase = .idle
                guard requested else { return }
                phase = .starting
                currentInput = preferences.inputID
                currentOutput = preferences.outputUID
                let opening = Task { [audio, currentInput, currentOutput] in
                    try await audio.start(inputID: currentInput, outputUID: currentOutput)
                }
                startup = opening
                defer { startup = nil }
                do {
                    let next = try await opening.value
                    feed = next
                    guard requested, matchesSelection else { continue }
                    next.signal.configure(preferences.mix)
                    phase = .playing
                    monitor(next)
                    return
                } catch {
                    guard !opening.isCancelled, requested, matchesSelection else { continue }
                    let issue = error as? AudioError
                    pause(
                        reason: error.localizedDescription,
                        suggestOutput: issue == .outputUnavailable || issue == .noOutput
                    )
                }
            }
        }
    }

    private func monitor(_ active: AudioFeed) {
        monitoring = Task { [weak self] in
            var lastInput: UInt64 = 0
            var lastOutput: UInt64 = 0
            var inputMisses = 0
            var outputMisses = 0
            while !Task.isCancelled {
                do { try await Task.sleep(for: .milliseconds(500)) } catch { return }
                guard let self, self.requested else { return }
                let input = active.signal.inputFrames
                let output = active.signal.outputFrames
                inputMisses = input == lastInput ? inputMisses + 1 : 0
                outputMisses = output == lastOutput ? outputMisses + 1 : 0
                lastInput = input
                lastOutput = output
                if active.microphone != nil && inputMisses >= 6 {
                    self.refreshPermission()
                    self.pause(reason: AudioError.inputStopped.localizedDescription)
                    return
                }
                if outputMisses >= 6 {
                    self.pause(reason: AudioError.outputUnavailable.localizedDescription, suggestOutput: true)
                    return
                }
            }
        }
    }
}
