import SwiftUI

@MainActor
final class PermissionGuide {
    static let shared = PermissionGuide()
    private var panel: NSPanel?
    private var watch: Task<Void, Never>?

    func show(for player: Player, systemAudio: Bool = false) {
        close()
        let pane = systemAudio ? "Privacy_ScreenCapture" : "Privacy_Microphone"
        let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?\(pane)")!
        NSWorkspace.shared.open(url)

        let panel = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 254, height: 244),
            styleMask: [.titled, .closable, .fullSizeContentView, .nonactivatingPanel],
            backing: .buffered, defer: false
        )
        panel.title = systemAudio ? "System Audio Access" : "Microphone Access"
        panel.titleVisibility = .hidden
        panel.titlebarAppearsTransparent = true
        panel.isFloatingPanel = true
        panel.isReleasedWhenClosed = false
        panel.hidesOnDeactivate = false
        panel.isMovableByWindowBackground = true
        panel.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
        panel.contentView = NSHostingView(rootView: GuideCard(systemAudio: systemAudio))
        self.panel = panel
        position(panel)
        panel.orderFrontRegardless()
        watch = Task {
            while panel.isVisible {
                do { try await Task.sleep(for: .milliseconds(500)) } catch { return }
                if NSWorkspace.shared.frontmostApplication?.bundleIdentifier == "com.apple.systempreferences" {
                    position(panel)
                }
                if systemAudio {
                    if case .active = player.reduction { close(); return }
                } else {
                    await player.refreshPermission()
                    if player.permission == .authorized { close(); return }
                }
            }
        }
    }

    func close() {
        watch?.cancel()
        watch = nil
        panel?.close()
        panel = nil
    }

    private func position(_ panel: NSPanel) {
        guard let screen = NSScreen.main, let primary = NSScreen.screens.first else { return }
        let frame = screen.visibleFrame
        var x = frame.maxX - panel.frame.width - 22
        var y = frame.midY - panel.frame.height / 2
        // Window bounds only. No screenshot, Accessibility or window control.
        if let app = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.systempreferences").first,
            let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
                as? [[String: Any]],
            let window = windows.first(where: {
                $0[kCGWindowOwnerPID as String] as? Int32 == app.processIdentifier
                    && $0[kCGWindowLayer as String] as? Int == 0
            }), let bounds = window[kCGWindowBounds as String] as? [String: CGFloat],
            let rect = CGRect(dictionaryRepresentation: bounds as CFDictionary) {
            x = rect.maxX + 12
            if x + panel.frame.width > frame.maxX { x = rect.minX - panel.frame.width - 12 }
            y = primary.frame.height - rect.midY - panel.frame.height / 2
        }
        let point = NSPoint(
            x: max(frame.minX + 8, min(x, frame.maxX - panel.frame.width - 8)),
            y: max(frame.minY + 8, min(y, frame.maxY - panel.frame.height - 8))
        )
        panel.setFrameOrigin(point)
    }
}

private struct GuideCard: View {
    let systemAudio: Bool
    var body: some View {
        VStack(spacing: 10) {
            Image(.doubleActiveIcon)
                .resizable()
                .frame(width: 70, height: 70)
                .accessibilityLabel("Double Active application")
                .onDrag { NSItemProvider(object: Bundle.main.bundleURL as NSURL) }
            Text("Double Active").font(.title3.bold())
            Text(systemAudio
                 ? "In Screen & System Audio Recording, add Double Active under System Audio Recording Only. Drag the icon above or use the + button."
                 : "In Privacy & Security → Microphone, turn on the switch next to Double Active. Reopen the app if macOS asks.")
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            Button("Done") { PermissionGuide.shared.close() }
                .buttonStyle(.glass)
        }
        .padding(18)
        .frame(width: 254)
    }
}
