import CoreAudio

@main
struct RouteTests {
    static func main() {
        let bluetooth = kAudioDeviceTransportTypeBluetooth
        let headset = AudioEndpoint(id: 1, uid: "A:output", name: "Headset", transport: bluetooth)
        let mic = AudioEndpoint(id: 2, uid: "A:input", name: "Headset", transport: bluetooth)
        let other = AudioEndpoint(id: 3, uid: "B:input", name: "Headset", transport: bluetooth)
        let builtIn = AudioEndpoint(id: 4, uid: "mic", name: "Mac", transport: kAudioDeviceTransportTypeBuiltIn)
        let display = AudioEndpoint(id: 5, uid: "display", name: "Monitor", transport: kAudioDeviceTransportTypeHDMI)
        let usb = AudioEndpoint(id: 6, uid: "USB", name: "Interface", transport: kAudioDeviceTransportTypeUSB)
        let split = AudioEndpoint(id: 7, uid: "split", name: "Headset", transport: bluetooth)

        func pair(
            _ output: AudioEndpoint, _ inputs: [AudioEndpoint], related: [AudioDeviceID] = []
        ) -> AudioEndpoint? {
            AudioRoute.pairedInput(for: output, from: inputs, related: related, preferred: builtIn.id)
        }

        precondition(pair(headset, [builtIn, other, mic]) == mic)
        precondition(pair(headset, [builtIn, other]) == builtIn)
        precondition(pair(usb, [builtIn, usb]) == usb)
        precondition(pair(display, [mic, builtIn]) == builtIn)
        precondition(pair(display, [mic, builtIn], related: [mic.id]) == mic)
        precondition(pair(split, [builtIn, mic]) == mic)
        precondition(pair(split, [builtIn, mic, other]) == builtIn)
        precondition(pair(display, []) == nil)
        print("PASS: headset identity, unrelated same-name devices, duplex, display and missing inputs")
    }
}
