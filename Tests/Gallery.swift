import SwiftUI

// Renders only our own views into local bitmaps, without accessing a display,
// running a microphone, registering a shortcut or touching the user's defaults.
private actor PreviewAudio: AudioBackend {
    func start(inputID: String?, outputUID: String) throws -> AudioFeed {
        AudioFeed(signal: try MaskingSignal(sampleRate: 48000), microphone: "Built-in Microphone", outputID: 1)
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
        let player = Player(defaults: defaults, authorization: { .notDetermined })
        try render("Setup", SetupView(player: player).frame(width: 484, height: 448).background(Soundscape()))
        let denied = Player(defaults: defaults, authorization: { .denied })
        try render("Denied", SetupView(player: denied).frame(width: 484, height: 448).background(Soundscape()))
        player.choose(.steady)
        let ready = Player(defaults: defaults, audio: PreviewAudio(), authorization: { .authorized })
        ready.choose(.adaptive)
        try render("Player", PlayerView(player: ready).frame(width: 484, height: 448).background(Soundscape()))
        ready.toggle()
        await ready.waitForTransition()
        ready.scheduleStop(after: 1800)
        try render("Playing", PlayerView(player: ready).frame(width: 484, height: 448).background(Soundscape()))
        try render("Mix", SpectrumView(signal: ready.feed!.signal).background(.background))
        ready.pause(reason: AudioError.outputUnavailable.localizedDescription, suggestOutput: true)
        await ready.waitForTransition()
        try render("OutputIssue", PlayerView(player: ready).frame(width: 484, height: 448).background(Soundscape()))
        try render("Limit", LimitControls(player: ready).padding(20).frame(width: 324).background(.background))
        try render("General", GeneralSettings(player: ready).frame(width: 470, height: 440), dark: false)
        try render("Sound", SoundSettings(player: denied).frame(width: 470, height: 440), dark: false)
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
