import Foundation

func checkEvents(_ writes: [Data], expected: [String]) {
    let pipe = Pipe()
    let received = DispatchSemaphore(value: 0)
    let ended = DispatchSemaphore(value: 0)
    DispatchQueue.global().async {
        var actual: [String] = []
        LanEventReader.read(from: pipe.fileHandleForReading) { line in
            actual.append(String(decoding: line, as: UTF8.self))
            if actual.count == expected.count {
                precondition(actual == expected, "Events must arrive intact and in order")
                received.signal()
            }
        }
        ended.signal()
    }
    for data in writes { try! pipe.fileHandleForWriting.write(contentsOf: data) }
    // Keep stdout open: the original implementation hangs until EOF or 64 KiB.
    precondition(received.wait(timeout: .now() + 2) == .success, "Short events blocked on an open pipe")
    try! pipe.fileHandleForWriting.close()
    precondition(ended.wait(timeout: .now() + 2) == .success, "Reader must stop at EOF")
}
let connected = "{\"Type\":\"connected\"}"
checkEvents([Data((connected + "\n").utf8)], expected: [connected])
print("PASS short event arrives before helper closes stdout")
let sent = "{\"Type\":\"sent\"}", disconnected = "{\"Type\":\"disconnected\"}"
checkEvents([Data("{\"Type\":".utf8), Data("\"connected\"}\n\(sent)\n\(disconnected)\n".utf8)],
            expected: [connected, sent, disconnected])
print("PASS fragmented/batched events and EOF")
