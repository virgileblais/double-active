import AVFoundation
import SwiftUI

// Renders only our own views into local bitmaps, without accessing a display,
// running a microphone, registering a shortcut or touching the user's defaults.
private actor PreviewAudio: AudioBackend {
    func start(route: AudioRoute) throws -> MaskingSignal {
        let signal = try MaskingSignal()
        signal.setMetering(true)
        // Play a synthetic room into memory only. A midrange sound appears
        // late, so the two real ribbons show different distributions.
        let format = AVAudioFormat(standardFormatWithSampleRate: MaskingSignal.rate, channels: 2)!
        let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 4800)!
        buffer.frameLength = buffer.frameCapacity
        var silent = ObjCBool(false)
        func feed(_ tones: [(Double, Double)], seconds: Int) {
            let samples: [Float] = (0..<48000).map { index in
                let t = Double(index) / 48000
                var value = 0.0
                for (hz, amplitude) in tones { value += sin(t * 2 * .pi * hz) * amplitude }
                return Float(value)
            }
            for _ in 0..<seconds {
                samples.withUnsafeBufferPointer { input in
                    for step in 0..<10 {
                        signal.analyze(input.baseAddress! + step * 4800, frames: 4800, sampleRate: 48000)
                        _ = signal.render(frames: 4800, output: buffer.mutableAudioBufferList, silent: &silent)
                    }
                }
            }
        }
        feed([(180, 0.14), (360, 0.051), (980, 0.09), (4000, 0.035)], seconds: 25)
        feed([(115, 0.038), (180, 0.062), (680, 0.14), (1250, 0.05), (3100, 0.047)], seconds: 2)
        return signal
    }
    func play() {}
    func reduceLoudAudio(_ request: ReductionRequest?, polling: Bool) -> ReductionStatus {
        request == nil ? .off : .active(level: 74, reduction: 4)
    }
    func stop() {}
}

@main
struct Gallery {
    @MainActor
    static func main() async throws {
        let app = NSApplication.shared
        app.setActivationPolicy(.prohibited)
        app.applicationIconImage = NSImage(contentsOfFile: ".build/Icon.png")
        let suite = "Gallery.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let device = AudioEndpoint(id: 1, uid: "demo", name: "AirPods Max", transport: kAudioDeviceTransportTypeBluetooth)
        let route = AudioRoute(output: device, input: device)
        let player = Player(defaults: defaults, currentRoute: { route }, authorization: { .notDetermined })
        try render("Setup", SetupView(player: player).frame(width: 484, height: 448).background(Soundscape()))
        let denied = Player(defaults: defaults, currentRoute: { route }, authorization: { .denied })
        try render("Denied", SetupView(player: denied).frame(width: 484, height: 448).background(Soundscape()))
        let ready = Player(defaults: defaults, audio: PreviewAudio(), currentRoute: { route }, authorization: { .authorized })
        try render("AudioSetup", SystemAudioSetup(player: ready).frame(width: 484, height: 448).background(Soundscape()))
        ready.setReductionEnabled(true)
        ready.observeOutput()
        let renderer = try WaveformRenderer()
        let resting = try renderer.capture(.resting)
        try renderPlayer("Player", player: ready, image: resting)
        ready.toggle()
        await ready.waitForTransition()
        let snapshot = ready.signal!.snapshot
        var motion = WaveformMotion()
        let frame = motion.advance(snapshot)
        try renderPlayer("Playing", player: ready, image: renderer.capture(frame))
        let style = WaveformStyle(highContrast: true, differentiate: true, selection: 7)
        let highlighted = try renderer.capture(frame, style: style)
        try render("Contrast", PlayerLayout(player: ready) {
            Image(decorative: highlighted, scale: 2)
                .overlay { WaveformReadout(snapshot: snapshot, selection: 7, differentiate: true) }
        }.frame(width: 484, height: 448).background(Soundscape()))
        ready.pause(reason: AudioError.outputUnavailable.localizedDescription)
        await ready.waitForTransition()
        try renderPlayer("OutputIssue", player: ready, image: resting)
        try render("General", GeneralSettings(player: ready).frame(width: 470, height: 440), dark: false)
        try render("Sound", SoundSettings(player: ready).frame(width: 470, height: 440), dark: false)
        ready.preferences.loudAudio.decibels = 70
        try render("Custom", SoundSettings(player: ready).frame(width: 470, height: 440))
        ready.setReductionEnabled(false)
        try render("Off", SoundSettings(player: ready).frame(width: 470, height: 440), dark: false)
        try render("Restricted", SetupView(player: Player(
            defaults: defaults, currentRoute: { route }, authorization: { .restricted }
        )).frame(width: 484, height: 448).background(Soundscape()))
    }

    // NSView caching omits the Metal layer. Composite the same render pass
    // with the native player at its actual 2× backing resolution.
    @MainActor
    static func renderPlayer(_ name: String, player: Player, image: CGImage) throws {
        let view = PlayerLayout(player: player) { Image(decorative: image, scale: 2) }
            .frame(width: 484, height: 448)
            .background(Soundscape())
            .environment(\.colorScheme, .dark)
        let renderer = ImageRenderer(content: view)
        renderer.scale = 2
        let bitmap = NSBitmapImageRep(cgImage: renderer.cgImage!)
        try bitmap.representation(using: .png, properties: [:])!.write(to: URL(filePath: ".build/\(name).png"))
        print("Rendered \(name) at 2×")
    }

    @MainActor
    static func render(_ name: String, _ view: some View, dark: Bool = true) throws {
        let host = NSHostingView(rootView: view)
        let window = NSWindow(
            contentRect: CGRect(origin: .zero, size: host.fittingSize),
            styleMask: .borderless, backing: .buffered, defer: false
        )
        window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        window.contentView = host
        window.display()
        RunLoop.main.run(until: Date.now.addingTimeInterval(0.18))
        host.layoutSubtreeIfNeeded()
        let scale = 2
        let bitmap = NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: Int(host.bounds.width) * scale,
            pixelsHigh: Int(host.bounds.height) * scale, bitsPerSample: 8, samplesPerPixel: 4,
            hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
        )!
        bitmap.size = host.bounds.size
        host.cacheDisplay(in: host.bounds, to: bitmap)
        let url = URL(filePath: ".build/\(name).png")
        try bitmap.representation(using: .png, properties: [:])!.write(to: url)
        print("Rendered \(name) at \(host.bounds.size)")
    }
}
