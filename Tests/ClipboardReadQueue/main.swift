import Foundation
let reader = ClipboardReadQueue()
let release = DispatchSemaphore(value: 0)
var completed = false
var uiTicked = false
precondition(reader.submit(read: { release.wait(); return "ready" }) { value in
    precondition(value == "ready")
    precondition(Thread.isMainThread)
    completed = true
})
precondition(!reader.submit(read: { "should not run" }, completion: { _ in fatalError("unbounded read") }))
DispatchQueue.main.async { uiTicked = true }
let deadline = Date().addingTimeInterval(1)
while !uiTicked && Date() < deadline { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
precondition(uiTicked && !completed && reader.isReading)
print("PASS main event loop stays responsive while clipboard owner blocks; reads bounded to one")
release.signal()
let finish = Date().addingTimeInterval(2)
while !completed && Date() < finish { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
precondition(completed && !reader.isReading)
print("PASS delayed result returns on main thread and releases reader")
