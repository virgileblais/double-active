import AVFoundation
import CoreAudio

struct OutputDevice: Identifiable, Equatable, Sendable {
    let id: String
    let name: String
    let isBuiltIn: Bool

    static func available() -> [OutputDevice] {
        let devices = (try? AudioHardwareSystem.shared.devices) ?? []
        return devices.compactMap { device in
            guard (try? device.isAlive) == true,
                  (try? device.isHidden) != true,
                  (try? device.outputStreamConfiguration.isEmpty) == false,
                  let uid = try? device.uid, let name = try? device.name
            else { return nil }
            return OutputDevice(
                id: uid, name: name,
                isBuiltIn: (try? device.transportType) == kAudioDeviceTransportTypeBuiltIn
            )
        }
    }

    static func resolve(_ uid: String) -> AudioDeviceID? {
        let system = AudioHardwareSystem.shared
        let device: AudioHardwareDevice?
        if uid.isEmpty {
            device = try? system.defaultOutputDevice
        } else {
            device = try? system.device(forUID: uid)
        }
        guard let device, (try? device.isAlive) == true else { return nil }
        return device.id
    }

    // Change only this engine's HAL output. Never set the system device or
    // take exclusive ownership, including when a saved device disappears.
    static func select(_ device: AudioDeviceID, on node: AVAudioOutputNode) throws {
        func bind(_ unit: AudioUnit?) throws {
            guard let unit else { throw AudioError.noOutput }
            var id = device
            let result = AudioUnitSetProperty(
                unit, kAudioOutputUnitProperty_CurrentDevice, kAudioUnitScope_Global, 0,
                &id, UInt32(MemoryLayout.size(ofValue: id))
            )
            guard result == noErr else { throw AudioError.noOutput }
        }
        #if compiler(>=6.4)
        if #available(macOS 27, *) {
            try node.withAudioUnit { try bind($0) }
            return
        }
        #endif
        try bind(node.audioUnit)
    }
}

@MainActor
final class OutputRoute {
    private var listener: AudioObjectPropertyListenerBlock?
    private var addresses = [
        PropertyAddress(kAudioHardwarePropertyDefaultOutputDevice),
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
