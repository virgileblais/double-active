import AVFoundation
import AudioToolbox
import CoreAudio

struct AudioEndpoint: Equatable, Identifiable, Sendable {
    let id: AudioDeviceID
    let uid: String
    let name: String
    let transport: UInt32

    var bluetooth: Bool {
        transport == kAudioDeviceTransportTypeBluetooth || transport == kAudioDeviceTransportTypeBluetoothLE
    }

    init(id: AudioDeviceID, uid: String, name: String, transport: UInt32) {
        self.id = id
        self.uid = uid
        self.name = name
        self.transport = transport
    }

    init?(_ device: AudioHardwareDevice) {
        guard (try? device.isAlive) == true, (try? device.isHidden) != true,
              let uid = try? device.uid, !uid.isEmpty, let name = try? device.name
        else { return nil }
        self.init(id: device.id, uid: uid, name: name, transport: (try? device.transportType) ?? 0)
    }

    // Querying descriptors doesn't start a capture session. Never let AVFoundation
    // silently substitute a different microphone while a headset reconnects.
    func microphone() -> AVCaptureDevice? {
        let devices = AVCaptureDevice.DiscoverySession(
            deviceTypes: [.microphone, .external], mediaType: .audio, position: .unspecified
        ).devices
        if let exact = devices.first(where: { $0.uniqueID == uid }) { return exact }
        let named = devices.filter {
            $0.localizedName == name && UInt32(bitPattern: $0.transportType) == transport
        }
        return named.count == 1 ? named.first : nil
    }
}

struct AudioRoute: Equatable, Sendable {
    let output: AudioEndpoint?
    let input: AudioEndpoint?
    var muted = false

    static func current() -> Self {
        let system = AudioHardwareSystem.shared
        guard let device = try? system.defaultOutputDevice, let output = AudioEndpoint(device) else {
            return Self(output: nil, input: nil)
        }
        let inputs = ((try? system.devices) ?? []).compactMap { device -> AudioEndpoint? in
            guard (try? device.inputStreamConfiguration.isEmpty) == false else { return nil }
            return AudioEndpoint(device)
        }
        let related = (try? device.relatedDevices.map(\.id)) ?? []
        let preferred = try? system.defaultInputDevice?.id
        let input = pairedInput(for: output, from: inputs, related: related, preferred: preferred)
        return Self(output: output, input: input, muted: OutputVolume.isSilent(output.id))
    }

    static func pairedInput(
        for output: AudioEndpoint, from inputs: [AudioEndpoint], related: [AudioDeviceID],
        preferred: AudioDeviceID?
    ) -> AudioEndpoint? {
        if let duplex = inputs.first(where: { $0.uid == output.uid }) { return duplex }

        // AirPods appear as two unrelated HAL devices with the same address.
        // Use the address before the display name, which needn't be unique.
        if output.uid.hasSuffix(":output") {
            let uid = output.uid.dropLast(":output".count) + ":input"
            if let pair = inputs.first(where: { $0.uid == uid }) { return pair }
        }
        let candidates = inputs.filter { related.contains($0.id) }
        if candidates.count == 1 { return candidates[0] }
        let named = inputs.filter {
            $0.transport == output.transport && $0.name == output.name
                && !(output.uid.hasSuffix(":output") && $0.uid.hasSuffix(":input"))
        }
        if named.count == 1 { return named[0] }
        if let match = named.first(where: { $0.id == preferred }) { return match }
        // A display or a speaker can have no input of its own.
        return inputs.first { $0.id == preferred }
    }
}

// Read-only. Some digital outputs have no software gain or mute property.
// Unknown volume must not be mistaken for a muted device.
enum OutputVolume {
    static let selectors = [
        kAudioDevicePropertyMute, kAudioHardwareServiceDeviceProperty_VirtualMainVolume,
        kAudioDevicePropertyVolumeScalar, kAudioDevicePropertyVolumeDecibels,
    ]

    static func address(_ selector: AudioObjectPropertySelector) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(
            mSelector: selector, mScope: kAudioObjectPropertyScopeOutput, mElement: kAudioObjectPropertyElementMain
        )
    }

    static func isSilent(_ id: AudioDeviceID) -> Bool {
        func read(_ selector: AudioObjectPropertySelector) -> UInt32? {
            var key = address(selector)
            var value: UInt32 = 0
            var size = UInt32(MemoryLayout.size(ofValue: value))
            guard AudioObjectHasProperty(id, &key),
                  AudioObjectGetPropertyData(id, &key, 0, nil, &size, &value) == noErr,
                  size == MemoryLayout.size(ofValue: value)
            else { return nil }
            return value
        }
        if let muted = read(kAudioDevicePropertyMute), muted != 0 { return true }
        let scalar = read(kAudioHardwareServiceDeviceProperty_VirtualMainVolume)
            ?? read(kAudioDevicePropertyVolumeScalar)
        return scalar.map { Float(bitPattern: $0) == 0 } ?? false
    }
}

// Registration, stream configuration and mute checks can all block in HAL.
// Keep listener lifetime and hardware reads serialized away from AppKit.
actor RouteObserver {
    private let queue = DispatchQueue(label: "Double Active.routes", qos: .userInitiated)
    private var listener: AudioObjectPropertyListenerBlock?
    private var outputID: AudioDeviceID?
    private var watched: [AudioObjectPropertyAddress] = []
    private var silent = false
    private let system = AudioObjectID(kAudioObjectSystemObject)
    private let addresses = [
        PropertyAddress(kAudioHardwarePropertyDefaultOutputDevice),
        PropertyAddress(kAudioHardwarePropertyDefaultInputDevice),
        PropertyAddress(kAudioHardwarePropertyDevices),
    ]

    func observe(
        outputChanged: @escaping @MainActor @Sendable () -> Void = {},
        _ onChange: @escaping @MainActor @Sendable () async -> Void
    ) {
        stop()
        guard !Task.isCancelled else { return }
        let callback: AudioObjectPropertyListenerBlock = { @Sendable [weak self] count, keys in
            let volumeOnly = UnsafeBufferPointer(start: keys, count: Int(count)).allSatisfy {
                OutputVolume.selectors.contains($0.mSelector)
            }
            Task {
                guard let changes = await self?.changes(volumeOnly: volumeOnly) else { return }
                if changes.output { await outputChanged() }
                if changes.route { await onChange() }
            }
        }
        listener = callback
        for var address in addresses {
            AudioObjectAddPropertyListenerBlock(system, &address, queue, callback)
        }
        watchVolume(try? AudioHardwareSystem.shared.defaultOutputDevice?.id)
    }

    private func changes(volumeOnly: Bool) -> (output: Bool, route: Bool)? {
        guard listener != nil else { return nil }
        // Don't re-enumerate microphones while a user changes volume.
        if volumeOnly, let outputID {
            let wasSilent = silent
            silent = OutputVolume.isSilent(outputID)
            return (true, silent != wasSilent)
        }
        watchVolume(try? AudioHardwareSystem.shared.defaultOutputDevice?.id)
        return (outputID != nil, true)
    }

    private func watchVolume(_ id: AudioDeviceID?) {
        guard let listener, outputID != id else { return }
        if let outputID {
            for var address in watched {
                AudioObjectRemovePropertyListenerBlock(outputID, &address, queue, listener)
            }
        }
        watched = []
        outputID = id
        guard let id else { return }
        let device = AudioHardwareDevice(id: id)
        let count = (try? device.outputStreamConfiguration.reduce(0) { $0 + $1.mNumberChannels }) ?? 0
        // Bluetooth devices often expose independent channel volume controls
        // and no master. Reevaluate the threshold on any channel change.
        var properties = [PropertyAddress(kAudioDevicePropertyNominalSampleRate)]
        for channel: UInt32 in 0...min(count, 32) {
            properties += OutputVolume.selectors.map {
                PropertyAddress($0, scope: kAudioObjectPropertyScopeOutput, element: channel)
            }
        }
        for var address in properties {
            if AudioObjectHasProperty(id, &address),
               AudioObjectAddPropertyListenerBlock(id, &address, queue, listener) == noErr {
                watched.append(address)
            }
        }
        silent = OutputVolume.isSilent(id)
    }

    func stop() {
        guard let listener else { return }
        watchVolume(nil)
        for var address in addresses {
            AudioObjectRemovePropertyListenerBlock(system, &address, queue, listener)
        }
        self.listener = nil
    }
}
