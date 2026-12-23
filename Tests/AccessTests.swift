import AppKit
import CoreAudio

// Optional on-device test. The only path opened here is the process-only,
// muted verification tap. Never enable the system-wide reduction path.
@main
struct AccessTests {
    @MainActor
    static func main() async {
        _ = NSApplication.shared
        do {
            let hal = AudioHardwareSystem.shared
            guard let device = try hal.defaultOutputDevice, let endpoint = AudioEndpoint(device)
            else { throw AudioError.noOutput }
            let original = try Set(hal.taps.map(\.id))
            let format = try OutputFormat(endpoint)
            print("Waiting for the system audio permission for Double Active Check.")
            fflush(nil)
            var recovery = OutputRecovery()
            for _ in 0..<3 {
                let result = await OutputAccess.verify(format)
                print("Muted verification at \(format.rate) Hz: \(result)")
                fflush(nil)
                if result == .verified {
                    try await Task.sleep(for: .milliseconds(500))
                    guard try hal.defaultOutputDevice?.id == device.id,
                          Set(try hal.taps.map(\.id)).isSubset(of: original) else { throw AudioError.routeChanged }
                    print("PASS: muted helper verified on the selected output, taps released and route unchanged")
                    return
                }
                if result == .unverified { break }
                recovery.recordFailure(at: .now)
                while recovery.pending(at: .now) == .requestingAccess {
                    try await Task.sleep(for: .milliseconds(100))
                }
            }
            throw AudioError.outputUnavailable
        } catch {
            print("Verification did not complete: \(error)")
            exit(1)
        }
    }
}
