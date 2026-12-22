import AVFoundation
import CoreAudio

struct AudioEndpoint: Equatable, Sendable {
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
        return Self(output: output, input: input)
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

@MainActor
final class RouteObserver {
    private var listener: AudioObjectPropertyListenerBlock?
    private let addresses = [
        PropertyAddress(kAudioHardwarePropertyDefaultOutputDevice),
        PropertyAddress(kAudioHardwarePropertyDefaultInputDevice),
        PropertyAddress(kAudioHardwarePropertyDevices),
    ]

    func observe(_ onChange: @escaping @MainActor () -> Void) {
        stop()
        let callback: AudioObjectPropertyListenerBlock = { _, _ in
            Task { @MainActor in onChange() }
        }
        for var address in addresses {
            AudioObjectAddPropertyListenerBlock(
                AudioObjectID(kAudioObjectSystemObject), &address, .main, callback
            )
        }
        listener = callback
    }

    func stop() {
        guard let listener else { return }
        for var address in addresses {
            AudioObjectRemovePropertyListenerBlock(
                AudioObjectID(kAudioObjectSystemObject), &address, .main, listener
            )
        }
        self.listener = nil
    }
}
