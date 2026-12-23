import Foundation

// One owner for the active hardware path, independent of microphone lifetime.
// Starting or stopping masking only attaches/detaches that source. A change of
// level updates the detector in place and never restarts either device.
actor SystemOutput {
    private var path: OutputPath?
    private var signal: MaskingSignal?
    private var playing = false
    private var request: ReductionRequest?
    private var opening: Task<Void, Never>?
    private var generation = 0
    private var recovery = OutputRecovery()
    private var lastValidation = ContinuousClock.now
    private var lastCallback: UInt64 = 0
    private var lastProgress = ContinuousClock.now

    func attach(_ signal: MaskingSignal, to endpoint: AudioEndpoint) throws {
        let format = try OutputFormat(endpoint)
        if path?.format != format || path?.invalid == true {
            closePath()
            let direct = try OutputPath(format: format, mode: .direct)
            try direct.start()
            install(direct)
        }
        self.signal = signal
        playing = false
        path?.setPlaying(false)
        path?.setSource(signal)
    }

    func setPlaying(_ allowed: Bool) {
        playing = allowed
        path?.setPlaying(allowed)
    }

    func detach() {
        setPlaying(false)
        path?.setSource(nil)
        signal = nil
        if path?.mode == .direct { closePath() }
    }

    func configure(_ next: ReductionRequest?, polling: Bool = false) -> ReductionStatus {
        guard !Task.isCancelled else { return .off }
        let newRoute = next?.output != request?.output || next?.retry != request?.retry
        request = next
        if newRoute {
            cancelOpen()
            recovery = OutputRecovery()
            if path?.mode != .direct { returnToDirect() }
        }
        guard let next else { return .off }
        if let status = recovery.pending(at: .now) { return status }
        if opening != nil { return .requestingAccess }
        // While waiting for the first sound, the common poll reads two
        // atomics. Device, volume and settings events always bypass this path.
        if polling, let path, path.mode == .checking, !path.verified, !path.invalid,
           lastValidation.duration(to: .now) < .seconds(1) { return .checking }
        lastValidation = .now
        do {
            let format = try OutputFormat(next.output)
            if let path, path.mode != .direct {
                if path.format != format {
                    returnToDirect()
                } else {
                    if path.callbacks != lastCallback {
                        lastProgress = .now
                        lastCallback = path.callbacks
                    }
                    guard !path.invalid, lastProgress.duration(to: .now) < .seconds(2)
                    else { throw AudioError.outputUnavailable }
                    let reference = apply(next, to: path)
                    switch path.mode {
                    case .checking where path.verified:
                        // A denied tap can still deliver buffers filled with
                        // zeros. Only take over playback after verifying PCM
                        // from another app on this exact route.
                        let processed = try OutputPath(format: format, mode: .reducing)
                        _ = apply(next, to: processed)
                        try processed.start()
                        install(processed)
                        return .checking
                    case .reducing where path.callbacks > 0:
                        recovery = OutputRecovery()
                        return .reading(reference: reference, power: path.power, gain: path.gain)
                    default:
                        return .checking
                    }
                }
            }
            beginAccess(format)
            return .requestingAccess
        } catch {
            returnToDirect()
            recovery.recordFailure(at: .now)
            return recovery.pending(at: .now) ?? .requestingAccess
        }
    }

    private func apply(_ request: ReductionRequest, to path: OutputPath) -> Float {
        let gain = DeviceGain.read(request.output.id, channels: path.format.count)
        let reference = Float(request.reference) + gain
        path.update(target: Float(request.target), reference: reference)
        return reference
    }

    private func beginAccess(_ format: OutputFormat) {
        let token = generation
        opening = Task { [weak self] in
            let path = try? await OutputPath.checkAccess(format)
            guard !Task.isCancelled else { path?.close(); return }
            await self?.completeAccess(path, token: token)
        }
    }

    private func completeAccess(_ candidate: sending OutputPath?, token: Int) {
        guard token == generation, let request else { candidate?.close(); return }
        opening = nil
        guard let candidate, candidate.format == (try? OutputFormat(request.output)) else {
            candidate?.close()
            recovery.recordFailure(at: .now)
            return
        }
        _ = apply(request, to: candidate)
        install(candidate)
    }

    private func cancelOpen() {
        generation += 1
        opening?.cancel()
        opening = nil
    }

    private func install(_ newPath: OutputPath) {
        closePath()
        path = newPath
        path?.setSource(signal)
        path?.setPlaying(playing)
        lastCallback = 0
        lastProgress = .now
    }

    private func closePath() {
        path?.close()
        path = nil
    }

    // Tearing down a muted-when-read tap immediately restores ordinary
    // system playback. Preserve a running masker when possible.
    private func returnToDirect() {
        guard let old = path, old.mode != .direct else { return }
        closePath()
        guard signal != nil, let format = try? OutputFormat(old.format.device),
              let direct = try? OutputPath(format: format, mode: .direct) else { return }
        do { try direct.start(); install(direct) }
        catch { direct.close() }
    }
}

extension OutputPath {
    // The permission prompt can stay open indefinitely. Transfer ownership
    // once on completion and keep the audio actor available for pause or quit.
    static func checkAccess(_ format: OutputFormat) async throws -> sending OutputPath {
        try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                do {
                    let path = try OutputPath(format: format, mode: .checking)
                    try path.start()
                    continuation.resume(returning: path)
                } catch {
                    continuation.resume(throwing: error)
                }
            }
        }
    }
}

// HAL can time out while the user is reading the first permission prompt,
// or briefly reject a stream during a Bluetooth profile change. Retry only
// a bounded number of times. A new device or an explicit Retry starts over.
struct OutputRecovery {
    private var failures = 0
    private var nextAttempt: ContinuousClock.Instant?

    mutating func recordFailure(at now: ContinuousClock.Instant) {
        failures += 1
        nextAttempt = now.advanced(by: failures == 1 ? .milliseconds(350) : .seconds(2))
    }

    func pending(at now: ContinuousClock.Instant) -> ReductionStatus? {
        if failures >= 3 { return .unavailable }
        if let nextAttempt, now < nextAttempt { return .requestingAccess }
        return nil
    }
}
