import Foundation
import Network

/// Ask through the GUI process so macOS can attribute the request to this app.
/// Browser.ready alone is not evidence of permission: verify our own Bonjour
/// advertisement, and never describe a timeout/network outage as a denial.
final class LocalNetworkPermission {
  enum State: Equatable {
    case unknown, checking, allowed, denied
    case unavailable(String)
  }
  private(set) var state: State = .unknown
  var onChange: ((State) -> Void)?
  private var browser: NWBrowser?
  private var listener: NWListener?
  private var generation = UUID()

  func request() {
    guard browser == nil && listener == nil else { return }
    stop()
    let session = UUID()
    generation = session
    let name = "BetterClipboard-Permission-" + session.uuidString
    update(.checking)
    do {
      let listener = try NWListener(using: .tcp)
      listener.service = NWListener.Service(name: name, type: "_betterclipboard._tcp")
      listener.newConnectionHandler = { $0.cancel() }
      listener.stateUpdateHandler = { [weak self] state in
        guard let self, self.generation == session else { return }
        switch state {
        case .failed(let error): self.handle(error, terminal: true)
        case .waiting(let error): self.handle(error, terminal: false)
        default: break
        }
      }
      self.listener = listener
      let browser = NWBrowser(
        for: .bonjour(type: "_betterclipboard._tcp", domain: "local."), using: .tcp)
      browser.stateUpdateHandler = { [weak self] state in
        guard let self, self.generation == session else { return }
        switch state {
        case .failed(let error): self.handle(error, terminal: true)
        case .waiting(let error): self.handle(error, terminal: false)
        default: break
        }
      }
      browser.browseResultsChangedHandler = { [weak self] results, _ in
        guard let self, self.generation == session else { return }
        if results.contains(where: { result in
          if case .service(let found, _, _, _) = result.endpoint { return found == name }
          return false
        }) {
          self.stop()
          self.update(.allowed)
        }
      }
      self.browser = browser
      listener.start(queue: .main)
      browser.start(queue: .main)
    } catch {
      stop()
      update(.unavailable(error.localizedDescription))
    }
  }

  private func handle(_ error: NWError, terminal: Bool) {
    // PolicyDenied may be delivered while the system alert is still waiting
    // for its first answer. Keep waiting operations alive so Allow can recover.
    if terminal { stop() }
    if case .dns(let code) = error, code == -65570 {
      update(.denied)
    } else {
      update(.unavailable(error.localizedDescription))
    }
  }
  private func update(_ value: State) {
    state = value
    onChange?(value)
  }
  func stop() {
    if state == .checking { state = .unknown }
    generation = UUID()
    browser?.stateUpdateHandler = nil
    browser?.browseResultsChangedHandler = nil
    listener?.stateUpdateHandler = nil
    listener?.newConnectionHandler = nil
    browser?.cancel()
    listener?.cancel()
    browser = nil
    listener = nil
  }
  deinit { stop() }
}
