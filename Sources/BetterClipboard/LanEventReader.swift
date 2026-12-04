import Foundation

enum LanEventReader {
    static func read(from reader: FileHandle, onLine: (Data) -> Void) {
        var buffer = Data()
        // read(upToCount:) waits for the requested byte count on Darwin pipes.
        // Helpers keep stdout open, so read each available chunk immediately.
        while true {
            let chunk = reader.availableData
            guard !chunk.isEmpty else { return }
            buffer.append(chunk)
            if buffer.count > 46 * 1024 * 1024 { return }
            while let newline = buffer.firstIndex(of: 10) {
                let line = Data(buffer[..<newline])
                buffer.removeSubrange(...newline)
                onLine(line)
            }
        }
    }
}
