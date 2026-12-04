import Foundation
let probe = LocalNetworkPermission()
var result: LocalNetworkPermission.State = .unknown
var checks = 0
probe.onChange = { result = $0; if $0 == .checking { checks += 1 } }
probe.request()
probe.request()
precondition(checks == 1, "A second UI activation restarted a pending system permission request")
let deadline = Date().addingTimeInterval(10)
while Date() < deadline && result == .checking {
    RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.05))
}
probe.stop()
precondition(result == .allowed, "Native Bonjour permission probe did not discover its own advertisement")
print("PASS actual native Bonjour self-discovery confirms access; temporary listener/browser cancelled")
