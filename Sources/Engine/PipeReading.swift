import Foundation

public extension FileHandle {
    /// Calls `body` with each piece of a program's output, and stops by itself when the output ends.
    /// A `readabilityHandler` left on a pipe whose program has exited is called over and over with nothing to read,
    /// using a whole processor core until it is removed. Use this instead of setting one.
    func onOutput(_ body: @escaping @Sendable (Data) -> Void) {
        readabilityHandler = { h in
            let d = h.availableData
            if d.isEmpty { h.readabilityHandler = nil } else { body(d) }
        }
    }
}
