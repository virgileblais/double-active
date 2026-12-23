import CoreAudio
import Foundation

struct OutputFormat: Equatable, Sendable {
    let device: AudioEndpoint
    let rate: Double
    let channels: [UInt32]
    var count: UInt32 { channels.reduce(0, +) }

    init(_ endpoint: AudioEndpoint) throws {
        let hardware = AudioHardwareDevice(id: endpoint.id)
        guard try hardware.uid == endpoint.uid, try hardware.isAlive else { throw AudioError.routeChanged }
        let streams = try hardware.streams.filter { try $0.direction == .output }
        let formats = try streams.map { try $0.virtualFormat }
        let rate = try hardware.nominalSampleRate
        guard !formats.isEmpty, (8000...384000).contains(rate),
              formats.allSatisfy({ Self.valid($0, rate: rate) })
        else { throw AudioError.unsupportedFormat }
        device = endpoint
        self.rate = rate
        channels = formats.map(\.mChannelsPerFrame)
        guard count <= 32 else { throw AudioError.unsupportedFormat }
    }

    static func valid(_ format: AudioStreamBasicDescription, rate: Double) -> Bool {
        let flags = format.mFormatFlags
        let stride = flags & kAudioFormatFlagIsNonInterleaved == 0 ? format.mChannelsPerFrame : 1
        return format.mFormatID == kAudioFormatLinearPCM && format.mSampleRate == rate
            && flags & kAudioFormatFlagIsFloat != 0 && flags & kAudioFormatFlagIsBigEndian == 0
            && format.mBitsPerChannel == 32 && (1...32).contains(format.mChannelsPerFrame)
            && format.mBytesPerFrame == 4 * stride
    }
}

// Owned by AudioService. No Swift code runs in the HAL callback. A private
// aggregate shares the output device's clock without becoming the Mac's default.
final class OutputPath {
    enum Mode: Equatable { case direct, checking(AudioObjectID), reducing }

    let format: OutputFormat
    let mode: Mode
    private let hal = AudioHardwareSystem.shared
    private var taps: [AudioHardwareTap] = []
    private var aggregate: AudioHardwareAggregateDevice?
    private var ioProc: AudioDeviceIOProcID?
    private var mix: OpaquePointer?
    private var inputStreams: UInt32 = 0
    private var started = false
    private var source: MaskingSignal?
    private var device: AudioDeviceID { aggregate?.id ?? format.device.id }

    var verified: Bool { mix.map(DAOutputHasSignal) ?? false }
    var invalid: Bool { mix.map(DAOutputInvalid) ?? true }
    var callbacks: UInt64 { mix.map(DAOutputCallbacks) ?? 0 }
    var maskGain: Float { mix.map(DAOutputMaskGain) ?? 0 }
    var gain: Float { mix.map(DAOutputReduction) ?? 1 }
    var power: Float { mix.map(DAOutputMeanSquare) ?? 0 }

    init(format: OutputFormat, mode: Mode) throws {
        self.format = format
        self.mode = mode
        do {
            if mode != .direct { try prepareTaps() }
            try prepareMix()
        } catch {
            close()
            throw error
        }
    }

    private func prepareTaps() throws {
        guard let ownProcess = try hal.process(for: getpid()) else { throw AudioError.outputUnavailable }
        var entries: [[String: Any]] = []
        for (index, channels) in format.channels.enumerated() {
            let description: CATapDescription
            switch mode {
            case .direct: throw AudioError.unsupportedFormat
            case .checking(let helper):
                // Only the helper is muted. The user's programs keep playing
                // normally throughout the permission prompt and verification.
                guard helper != kAudioObjectUnknown, helper != ownProcess.id else { throw AudioError.routeChanged }
                description = CATapDescription(processes: [helper], deviceUID: format.device.uid, stream: UInt(index))
                description.muteBehavior = .muted
            case .reducing:
                // Exclude the entire host to prevent a feedback loop.
                description = CATapDescription(
                    excludingProcesses: [ownProcess.id], deviceUID: format.device.uid, stream: UInt(index)
                )
                description.muteBehavior = .mutedWhenTapped
            }
            description.isProcessRestoreEnabled = false
            description.name = "Double Active"
            description.isPrivate = true
            guard let tap = try hal.makeProcessTap(description: description)
            else { throw AudioError.outputUnavailable }
            taps.append(tap)
            let actual = try tap.description
            guard actual.isPrivate, actual.isExclusive == description.isExclusive,
                  actual.processes == description.processes, actual.muteBehavior == description.muteBehavior,
                  actual.deviceUID == format.device.uid else { throw AudioError.outputUnavailable }
            let stream = try tap.format
            guard OutputFormat.valid(stream, rate: format.rate), stream.mChannelsPerFrame == channels
            else { throw AudioError.unsupportedFormat }
            entries.append([kAudioSubTapUIDKey: try tap.uid, kAudioSubTapDriftCompensationKey: true])
        }
        let hardware: [String: Any] = [
            kAudioSubDeviceUIDKey: format.device.uid,
            kAudioSubDeviceInputChannelsKey: 0,
        ]
        let description: [String: Any] = [
            kAudioAggregateDeviceUIDKey: UUID().uuidString,
            kAudioAggregateDeviceNameKey: "Double Active",
            kAudioAggregateDeviceIsPrivateKey: true,
            kAudioAggregateDeviceIsStackedKey: false,
            kAudioAggregateDeviceMainSubDeviceKey: format.device.uid,
            kAudioAggregateDeviceSubDeviceListKey: [hardware],
            kAudioAggregateDeviceTapListKey: entries,
            // The masker needs an output clock even in a silent room.
            kAudioAggregateDeviceTapAutoStartKey: false,
        ]
        aggregate = try hal.makeAggregateDevice(description: description)
        guard aggregate != nil else { throw AudioError.outputUnavailable }
    }

    private func prepareMix() throws {
        let device = AudioHardwareDevice(id: device)
        let inputs = try device.inputStreamConfiguration
        let outputs = try device.outputStreamConfiguration
        guard inputs.count >= taps.count,
              outputs.map(\.mNumberChannels) == format.channels,
              try device.nominalSampleRate == format.rate,
              taps.isEmpty || inputs.suffix(taps.count).map(\.mNumberChannels) == format.channels
        else { throw AudioError.unsupportedFormat }
        let firstTap = UInt32(inputs.count - taps.count)
        let operation: DAOutputMode = switch mode {
        case .direct: DAOutputDirect
        case .checking: DAOutputChecking
        case .reducing: DAOutputReducing
        }
        guard let mix = DAOutputCreate(format.rate, format.count, firstTap, operation)
        else { throw AudioError.unsupportedFormat }
        self.mix = mix
        inputStreams = UInt32(inputs.count)
    }

    // Even registering an IOProc can wait for the system audio permission
    // dialog. Only do so after consent, away from the UI and microphone queues.
    func start() throws {
        guard !started, ioProc == nil, let mix, try hal.defaultOutputDevice?.id == format.device.id
        else { throw AudioError.routeChanged }
        guard DARegisterOutput(device, mix, &ioProc, inputStreams, UInt32(taps.count)) == noErr,
              let ioProc else { throw AudioError.outputUnavailable }
        guard try hal.defaultOutputDevice?.id == format.device.id,
              try OutputFormat(format.device) == format else { throw AudioError.routeChanged }
        guard AudioDeviceStart(device, ioProc) == noErr else { throw AudioError.outputUnavailable }
        started = true
    }

    func update(target: Float, reference: Float) {
        if let mix { DAOutputSetLevel(mix, target, reference) }
    }

    func setSource(_ signal: MaskingSignal?) {
        guard let mix else { return }
        DAOutputSetMasker(mix, signal?.state)
        source = signal
    }

    func setPlaying(_ playing: Bool) {
        if let mix { DAOutputSetPlaying(mix, playing) }
    }

    func close() {
        if let ioProc {
            if started { AudioDeviceStop(device, ioProc) }
            started = false
            AudioDeviceDestroyIOProcID(device, ioProc)
            self.ioProc = nil
        }
        if let mix {
            DAOutputSetMasker(mix, nil)
            DAOutputDestroy(mix)
            self.mix = nil
            source = nil
        }
        if let aggregate { try? hal.destroyAggregateDevice(aggregate) }
        aggregate = nil
        for tap in taps { try? hal.destroyProcessTap(tap) }
        taps.removeAll()
    }

    deinit { close() }
}
