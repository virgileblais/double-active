import CoreAudio
import Foundation

// Core Audio can report a successful start but deliver only zeros after a
// denial. Verify a muted helper on this output before intercepting any user's
// playback, even if no music is playing. No recording or file is involved.
enum OutputAccess: Sendable {
    case verified, unverified, interrupted

    static func verify(_ format: OutputFormat) async -> Self {
        await withCheckedContinuation { continuation in
            // HAL may block on the permission alert. Keep both audio actors
            // free for device changes, cancel, sleep and quit.
            DispatchQueue.global(qos: .userInitiated).async {
                do { continuation.resume(returning: try check(format)) }
                catch { continuation.resume(returning: .interrupted) }
            }
        }
    }

    private static func check(_ format: OutputFormat) throws -> Self {
        guard let executable = Bundle.main.url(forAuxiliaryExecutable: "OutputProbe")
        else { throw AudioError.outputUnavailable }
        let helper = Process()
        helper.executableURL = executable
        helper.arguments = [String(format.device.id)]
        let input = Pipe()
        helper.standardInput = input
        let writer = input.fileHandleForWriting
        guard fcntl(writer.fileDescriptor, F_SETNOSIGPIPE, 1) == 0 else { throw AudioError.outputUnavailable }
        try helper.run()
        var tap: OutputPath?
        defer {
            try? writer.close()
            if helper.isRunning { helper.terminate() }
            helper.waitUntilExit()
            tap?.close()
        }

        let hal = AudioHardwareSystem.shared
        for _ in 0..<100 {
            guard helper.isRunning else { throw AudioError.outputUnavailable }
            if let process = try? hal.process(for: helper.processIdentifier) {
                tap = try OutputPath(format: format, mode: .checking(process.id))
                break
            }
            Thread.sleep(forTimeInterval: 0.02)
        }
        guard let tap else { throw AudioError.outputUnavailable }
        try tap.start()
        guard helper.isRunning else { throw AudioError.outputUnavailable }
        try writer.write(contentsOf: Data([1]))
        for _ in 0..<100 {
            if tap.verified && !tap.invalid { return .verified }
            Thread.sleep(forTimeInterval: 0.015)
        }
        guard !tap.invalid, tap.callbacks > 0, !helper.isRunning, helper.terminationStatus == 0,
              format == (try OutputFormat(format.device)) else { return .interrupted }
        return .unverified
    }
}
