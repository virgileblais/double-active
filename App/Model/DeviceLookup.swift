import Foundation

// A popover, app activation and a shortcut can all ask for the same
// information in one run-loop turn. Share the read. If the hardware changes
// underneath it, discard that result and read the new state exactly once.
@MainActor
final class DeviceLookup<Value: Sendable> {
    private let read: @Sendable () -> Value
    private var pending: Task<Value, Never>?
    private var invalidated = false

    init(_ read: @escaping @Sendable () -> Value) {
        self.read = read
    }

    func value(invalidate: Bool = false) async -> Value {
        if let pending {
            if invalidate { invalidated = true }
            return await pending.value
        }
        let task = Task {
            defer { pending = nil }
            while true {
                invalidated = false
                // Both HAL and the privacy service can block in IPC. Don't
                // occupy a thread in the cooperative Swift task pool.
                let result = await withCheckedContinuation { continuation in
                    DispatchQueue.global(qos: .userInitiated).async { [read] in
                        continuation.resume(returning: read())
                    }
                }
                if !invalidated { return result }
            }
        }
        pending = task
        return await task.value
    }
}
