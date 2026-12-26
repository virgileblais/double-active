import AVFoundation
import SwiftUI

// Renders only our own views into local bitmaps, without accessing a display,
// running a microphone, registering a shortcut or touching the user's defaults.
private actor PreviewAudio: AudioBackend {
    private let permitted: Bool

    init(permitted: Bool = true) { self.permitted = permitted }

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
    func reduceLoudAudio(_ request: ReductionRequest?) -> ReductionStatus {
        guard let request else { return .off }
        guard permitted else { return .unavailable }
        let level = min(74, request.target)
        return .active(level: level, reduction: 78 - level)
    }
    func stop() {}
}

@main
struct Gallery {
    @MainActor
    static func main() async throws {
        let app = NSApplication.shared
        app.setActivationPolicy(.prohibited)
        let suite = "Gallery.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let device = AudioEndpoint(id: 1, uid: "demo", name: "AirPods Max", transport: kAudioDeviceTransportTypeBluetooth)
        let route = AudioRoute(output: device, input: device)
        let player = Player(defaults: defaults, currentRoute: { route }, authorization: { .notDetermined })
        await player.refreshDevices()
        // An initial AppKit window loads the system glass materials for
        // ImageRenderer, which otherwise omits every glass control.
        try render("General", GeneralSettings(player: player).frame(width: 470, height: 440), dark: false)
        try setup("Setup", player)
        try setup("SetupLight", player, dark: false)
        let denied = Player(defaults: defaults, currentRoute: { route }, authorization: { .denied })
        await denied.refreshDevices()
        try setup("Denied", denied)
        try setup("DeniedLight", denied, dark: false)
        let ready = Player(defaults: defaults, audio: PreviewAudio(), currentRoute: { route }, authorization: { .authorized })
        await ready.refreshDevices()
        try setup("AudioSetup", ready)
        ready.setReductionEnabled(true)
        ready.observeOutput()
        try renderPlayer("Player", player: ready)
        try renderPlayer("PlayerLight", player: ready, dark: false)
        ready.toggle()
        await ready.waitForTransition()
        let snapshot = ready.signal!.snapshot
        try renderPlayer("Playing", player: ready, snapshot: snapshot)
        try renderPlayer("PlayingLight", player: ready, snapshot: snapshot, dark: false)
        try renderPlayer("Contrast", player: ready, snapshot: snapshot, selection: 7)
        // Exercise the widest frequency and percentage labels above a full-height peak.
        var highest = [Double](repeating: 0, count: FrequencyRibbon.count)
        highest[highest.count - 1] = 1
        let edge = SpectrumSnapshot(ambient: highest, masking: highest)
        try renderPlayer("EdgeReadout", player: ready, snapshot: edge, selection: highest.count - 1, dark: false)
        for step in 1...3 {
            try renderPlayer("Transition\(step)", player: ready, snapshot: snapshot, progress: Double(step) / 4)
        }
        ready.pause(reason: AudioError.outputUnavailable.localizedDescription)
        await ready.waitForTransition()
        try renderPlayer("OutputIssue", player: ready)
        try render("Sound", SoundSettings(player: ready).frame(width: 470, height: 440), dark: false)
        ready.preferences.loudAudio.decibels = 70
        for _ in 0..<50 where ready.reduction != .active(level: 70, reduction: 8) {
            try await Task.sleep(for: .milliseconds(5))
        }
        try render("Custom", SoundSettings(player: ready).frame(width: 470, height: 440))
        ready.setReductionEnabled(false)
        try render("Off", SoundSettings(player: ready).frame(width: 470, height: 440), dark: false)
        let unavailable = Player(
            defaults: defaults, audio: PreviewAudio(permitted: false),
            currentRoute: { route }, authorization: { .authorized }
        )
        await unavailable.refreshDevices()
        unavailable.observeOutput()
        unavailable.beginAudioSetup()
        for _ in 0..<50 where unavailable.reduction != .unavailable {
            try await Task.sleep(for: .milliseconds(5))
        }
        precondition(unavailable.reduction == .unavailable)
        try setup("AudioDenied", unavailable)
        try render("SoundDenied", SoundSettings(player: unavailable).frame(width: 470, height: 440), dark: false)
        let restricted = Player(
            defaults: defaults, currentRoute: { route }, authorization: { .restricted }
        )
        await restricted.refreshPermission()
        try setup("Restricted", restricted)
    }

    @MainActor
    static func setup(_ name: String, _ player: Player, dark: Bool = true) throws {
        precondition(player.needsSetup)
        let content = PlayerPanel(player: player, playback: EmptyView(), openSettings: {})
            .background(.windowBackground)
        try renderContent(name, content, dark: dark)
    }

    @MainActor
    static func renderPlayer(
        _ name: String, player: Player, snapshot: SpectrumSnapshot? = nil,
        selection: Int? = nil, dark: Bool = true, progress: Double = 1
    ) throws {
        let view = PlayerLayout(player: player, expansion: snapshot == nil ? 0 : progress) {
            Waveform(frame: snapshot.map(WaveformFrame.init) ?? .silent, selection: selection, differentiate: selection != nil)
                .overlay(alignment: .top) {
                    if let snapshot, let selection {
                        WaveformReadout(snapshot: snapshot, selection: selection, differentiate: true)
                    }
                }
        }
        let panel = PlayerPanel(player: player, playback: view, openSettings: {})
            .background(.windowBackground)
        try renderContent(name, panel, dark: dark)
    }

    @MainActor
    static func renderContent(_ name: String, _ view: some View, dark: Bool = true) throws {
        let renderer = ImageRenderer(content: view.environment(\.colorScheme, dark ? .dark : .light))
        renderer.scale = 2
        let bitmap = NSBitmapImageRep(cgImage: renderer.cgImage!)
        precondition(bitmap.pixelsWide * 3 == bitmap.pixelsHigh * 2, "\(name) is not a 2:3 panel")
        precondition(CGFloat(bitmap.pixelsWide) == PlayerSize.width * renderer.scale, "\(name) changed panel width")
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
