import SwiftUI

// Renders only our own views into local bitmaps, without accessing a display,
// running a microphone, registering a shortcut or touching the user's defaults.
@main
struct Gallery {
    @MainActor
    static func main() throws {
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
        let ready = Player(defaults: defaults, authorization: { .authorized })
        ready.choose(.adaptive)
        try render("Player", PlayerView(player: ready).frame(width: 484, height: 448).background(Soundscape()))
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
        guard let bitmap = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { fatalError() }
        host.cacheDisplay(in: host.bounds, to: bitmap)
        let url = URL(filePath: ".build/\(name).png")
        try bitmap.representation(using: .png, properties: [:])!.write(to: url)
        print("Rendered \(name) at \(host.bounds.size)")
    }
}
