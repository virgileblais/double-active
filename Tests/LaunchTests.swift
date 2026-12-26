import AppKit

@main
struct LaunchTests {
    enum Failure: Error { case missingAgentFlag, alreadyRunning, launchFailed, dockIcon, playerWindow, didNotExit }

    @MainActor
    static func main() async {
        do {
            try await verifyAgent()
        } catch {
            print("Could not verify app launch (\(error)). Close any existing instance and test in an active desktop session.")
            exit(1)
        }
    }

    @MainActor
    static func verifyAgent() async throws {
        let target = URL(filePath: CommandLine.arguments[1]).standardizedFileURL
        guard let bundle = Bundle(url: target), let id = bundle.bundleIdentifier,
              bundle.object(forInfoDictionaryKey: "LSUIElement") as? Bool == true else {
            throw Failure.missingAgentFlag
        }
        guard NSRunningApplication.runningApplications(withBundleIdentifier: id).isEmpty else {
            throw Failure.alreadyRunning
        }
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = false
        configuration.createsNewApplicationInstance = true
        // Test the agent launch without restoring a tap or a keyboard shortcut.
        configuration.arguments = ["-reduceLoudAudio", "NO", "-playbackShortcut", "", "-menuBar", "NO"]
        let app = try await NSWorkspace.shared.openApplication(at: target, configuration: configuration)
        defer { if !app.isTerminated { app.terminate() } }

        var launched = 0
        for _ in 0..<80 {
            try await Task.sleep(for: .milliseconds(100))
            guard !app.isTerminated else { throw Failure.launchFailed }
            guard app.activationPolicy != .regular else { throw Failure.dockIcon }
            guard app.isFinishedLaunching else { continue }
            guard app.activationPolicy == .accessory else { throw Failure.dockIcon }
            guard !hasPlayerWindow(app) else { throw Failure.playerWindow }
            launched += 1
            if launched == 10 { break }
        }
        guard launched == 10 else { throw Failure.launchFailed }
        print("PASS: app launched as a menu bar agent without a Dock icon or standalone player")
        app.terminate()
        for _ in 0..<40 {
            try await Task.sleep(for: .milliseconds(100))
            if app.isTerminated {
                print("PASS: clean exit")
                return
            }
        }
        throw Failure.didNotExit
    }

    @MainActor
    static func hasPlayerWindow(_ app: NSRunningApplication) -> Bool {
        let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
        for window in list as? [[String: Any]] ?? [] {
            guard window[kCGWindowOwnerPID as String] as? Int32 == app.processIdentifier,
                  window[kCGWindowLayer as String] as? Int == 0,
                  let bounds = window[kCGWindowBounds as String] as? [String: CGFloat],
                  let rect = CGRect(dictionaryRepresentation: bounds as CFDictionary),
                  rect.width >= PlayerSize.width, rect.height >= PlayerSize.height else { continue }
            return true
        }
        return false
    }
}
