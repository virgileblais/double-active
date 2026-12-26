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
    private var lastCallback: UInt64 = 0
    private var lastProgress = ContinuousClock.now

    func attach(_ signal: MaskingSignal, to endpoint: AudioEndpoint, reopening: Bool = false) throws {
        try Task.checkCancellation()
        let format = try OutputFormat(endpoint)
        // A working reduction path belongs to the whole system. A slow
        // first masking callback alone must never tear it down.
        let stalled = reopening && path?.mode == .direct && signal.outputFrames == 0
        if path?.format != format || path?.invalid == true || stalled {
            closePath()
            let direct = try OutputPath(format: format, mode: .direct)
            try direct.start()
            if endpoint.bluetooth, try OutputFormat(endpoint) != format {
                throw AudioError.routeChanged
            }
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

    func configure(_ next: ReductionRequest?) -> ReductionStatus {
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
                    guard path.callbacks > 0 else { return .requestingAccess }
                    recovery = OutputRecovery()
                    return .reading(reference: reference, power: path.power, gain: path.gain)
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
            let access = await OutputAccess.verify(format)
            guard !Task.isCancelled else { return }
            await self?.completeAccess(access, format: format, token: token)
        }
    }

    private func completeAccess(_ access: OutputAccess, format: OutputFormat, token: Int) {
        guard token == generation, let request else { return }
        opening = nil
        guard access != .unverified else {
            recovery.stop()
            return
        }
        do {
            guard access == .verified, format == (try OutputFormat(request.output)) else {
                throw AudioError.routeChanged
            }
            let path = try OutputPath(format: format, mode: .reducing)
            _ = apply(request, to: path)
            try path.start()
            install(path)
        } catch {
            recovery.recordFailure(at: .now)
        }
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

// HAL can time out while the user is reading the first permission prompt,
// or briefly reject a stream during a Bluetooth profile change. Retry only
// a bounded number of times. A new device or an explicit Retry starts over.
struct OutputRecovery {
    private var failures = 0
    private var nextAttempt: ContinuousClock.Instant?

    mutating func stop() { failures = 3 }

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
