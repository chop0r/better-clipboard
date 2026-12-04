import AppKit
let name = "bc04-unit-" + UUID().uuidString
let child = Process()
let output = Pipe()
child.executableURL = URL(fileURLWithPath: CommandLine.arguments[1])
child.arguments = [name]
child.standardOutput = output
try child.run()
defer { child.terminate(); child.waitUntilExit() }
var greeting = Data()
while greeting.last != 10 {
    guard let byte = try output.fileHandleForReading.read(upToCount: 1), !byte.isEmpty else { fatalError("fixture stopped") }
    greeting.append(byte)
}
precondition(String(decoding: greeting, as: UTF8.self) == "READY\n")
let board = NSPasteboard(name: NSPasteboard.Name(name))
defer { board.releaseGlobally() }
let reader = ClipboardReadQueue()
var received = false
var uiTicked = false
reader.submit(read: { board.data(forType: .png) }) { data in
    precondition(data == Data("synthetic-promised-png".utf8))
    received = true
}
DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { uiTicked = true }
let short = Date().addingTimeInterval(0.5)
while Date() < short { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
precondition(uiTicked && !received, "main loop blocked on real pasteboard provider")
let end = Date().addingTimeInterval(6)
while !received && Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
precondition(received)
print("PASS real cross-process promised PNG: main loop responds while owner delays data")
