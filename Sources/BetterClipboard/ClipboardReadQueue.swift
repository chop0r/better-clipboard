import Foundation

/// Pasteboard owners may take indefinitely to provide promised data. Never wait
/// for that IPC on the main thread and never accumulate concurrent blocked reads.
final class ClipboardReadQueue {
    private let queue = DispatchQueue(label: "BetterClipboard.pasteboard.read", qos: .userInitiated)
    private(set) var isReading = false

    @discardableResult
    func submit<Value>(read: @escaping () -> Value, completion: @escaping (Value) -> Void) -> Bool {
        precondition(Thread.isMainThread)
        guard !isReading else { return false }
        isReading = true
        queue.async {
            let value = read()
            DispatchQueue.main.async {
                self.isReading = false
                completion(value)
            }
        }
        return true
    }
}
