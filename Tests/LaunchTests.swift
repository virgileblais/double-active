import AppKit

@main
struct LaunchTests {
    enum Failure: Error { case alreadyRunning, noWindow, didNotExit }

    @MainActor
    static func main() async {
        do {
            try await verifyWindow()
        } catch {
            print("Could not verify app launch (\(error)). Close any existing instance and test in an active desktop session.")
            exit(1)
        }
    }

    @MainActor
    static func verifyWindow() async throws {
        let id = "com.virgileblais.DoubleActive"
        guard NSRunningApplication.runningApplications(withBundleIdentifier: id).isEmpty else {
            throw Failure.alreadyRunning
        }
        let target = URL(filePath: CommandLine.arguments[1]).standardizedFileURL
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = false
        configuration.createsNewApplicationInstance = true
        let app = try await NSWorkspace.shared.openApplication(at: target, configuration: configuration)
        defer { if !app.isTerminated { app.terminate() } }

        for _ in 0..<80 {
            try await Task.sleep(for: .milliseconds(100))
            if app.isTerminated { throw Failure.noWindow }
            if app.isFinishedLaunching, let size = mainWindow(of: app) {
                print("PASS: release app opened a \(Int(size.width)) × \(Int(size.height)) window")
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
        }
        throw Failure.noWindow
    }

    @MainActor
    static func mainWindow(of app: NSRunningApplication) -> CGSize? {
        // A sleeping display and a window on another Space both exclude the
        // app from the on-screen set. Still require a real window of its PID.
        let list = CGWindowListCopyWindowInfo([.excludeDesktopElements], kCGNullWindowID)
        for window in list as? [[String: Any]] ?? [] {
            guard window[kCGWindowOwnerPID as String] as? Int32 == app.processIdentifier,
                  window[kCGWindowLayer as String] as? Int == 0,
                  let bounds = window[kCGWindowBounds as String] as? [String: CGFloat],
                  let rect = CGRect(dictionaryRepresentation: bounds as CFDictionary),
                  rect.width >= 484, rect.height >= 328 else { continue }
            return rect.size
        }
        return nil
    }
}
