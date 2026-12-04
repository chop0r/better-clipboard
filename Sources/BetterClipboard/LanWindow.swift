import AppKit
import Darwin

/// A temporary, explicitly paired LAN session. The helper owns TLS and never reads the pasteboard.
final class LanWindow: NSWindowController, NSWindowDelegate {
    private struct Message: Codable {
        var type: String
        var address: String?
        var invite: String?
        var kind: String?
        var data: Data?
        var text: String?
        var name: String?

        enum CodingKeys: String, CodingKey {
            case type = "Type", address = "Address", invite = "Invite"
            case kind = "Kind", data = "Data", text = "Text"
            case name = "Name"
        }
    }

    private let addresses = NSPopUpButton()
    private let invitation = NSTextField()
    private let status = NSTextField(wrappingLabelWithString: "")
    private let create = NSButton(title: "Create invitation", target: nil, action: nil)
    private let join = NSButton(title: "Join", target: nil, action: nil)
    private let send = NSButton(title: "Send clipboard", target: nil, action: nil)
    private let disconnect = NSButton(title: "Disconnect", target: nil, action: nil)
    private var helper: Process?
    private var input: Pipe?
    private var output: Pipe?
    private var connected = false
    private let writer = DispatchQueue(label: "BetterClipboard.LAN.write")
    private var peerName = "Connected device"
    var connectedDeviceName: String? { connected ? peerName : nil }

    func sendItem(_ item: ClipItem) {
        guard connected else { return }
        switch item.kind {
        case .text:
            guard let text = item.text, !LanInvitation.containsCredentials(text) else { return }
            let data = Data(text.utf8)
            guard !data.isEmpty, data.count <= 1024 * 1024 else { return }
            write(Message(type: "send", kind: "text", data: data))
        case .image:
            guard let url = ClipStore.shared.imageURL(item),
                  let data = try? Data(contentsOf: url), data.count <= 32 * 1024 * 1024 else { return }
            write(Message(type: "send", kind: "png", data: data))
        case .files: return
        }
    }

    init() {
        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 490, height: 190),
                         styleMask: [.titled, .closable], backing: .buffered, defer: false)
        super.init(window: w)
        w.title = "Better Clipboard 0.4 — LAN exchange"
        w.isReleasedWhenClosed = false
        w.delegate = self
        if ProcessInfo.processInfo.environment["BC_TEST_MODE"] == "1" {
            w.level = .floating
            w.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        }
        w.center()

        let available = Self.localAddresses()
        addresses.addItems(withTitles: available)
        invitation.placeholderString = "Paste an invitation"
        invitation.isEditable = true
        invitation.isSelectable = true
        w.initialFirstResponder = invitation
        status.stringValue = "Create an invitation or paste one from the other device."
        let actions = NSStackView(views: [create, join, send, disconnect])
        actions.orientation = .horizontal
        let stack = NSStackView(views: [addresses, invitation, actions, status])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 12
        stack.translatesAutoresizingMaskIntoConstraints = false
        if let content = w.contentView {
            content.addSubview(stack)
            NSLayoutConstraint.activate([
                stack.topAnchor.constraint(equalTo: content.topAnchor, constant: 16),
                stack.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 16),
                stack.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -16),
                invitation.widthAnchor.constraint(equalTo: stack.widthAnchor),
                status.widthAnchor.constraint(equalTo: stack.widthAnchor)
            ])
        }
        create.target = self; create.action = #selector(createInvite)
        join.target = self; join.action = #selector(joinInvite)
        send.target = self; send.action = #selector(sendClipboard)
        disconnect.target = self; disconnect.action = #selector(disconnectLink)
        setBusy(false)
    }

    required init?(coder: NSCoder) { nil }

    override func showWindow(_ sender: Any?) {
        super.showWindow(sender)
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(sender)
        window?.orderFrontRegardless()
        window?.makeFirstResponder(invitation)
    }

    private static func localAddresses() -> [String] {
        var list: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&list) == 0, let first = list else { return [] }
        defer { freeifaddrs(first) }
        var result: [String] = []
        var item: UnsafeMutablePointer<ifaddrs>? = first
        while let current = item {
            let interface = current.pointee
            item = interface.ifa_next
            guard interface.ifa_flags & UInt32(IFF_UP) != 0,
                  let address = interface.ifa_addr, address.pointee.sa_family == UInt8(AF_INET) else { continue }
            var name = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            let nameCapacity = socklen_t(name.count)
            let status = getnameinfo(address, socklen_t(address.pointee.sa_len), &name, nameCapacity,
                                     nil, 0, NI_NUMERICHOST)
            guard status == 0 else { continue }
            let host = String(cString: name)
            let octets = host.split(separator: ".").compactMap { Int($0) }
            guard octets.count == 4 else { continue }
            let a = octets[0], b = octets[1]
            if a == 10 || a == 127 || (a == 172 && (16...31).contains(b)) ||
               (a == 192 && b == 168) || (a == 169 && b == 254) {
                if !result.contains(host) { result.append(host) }
            }
        }
        return result.filter { !$0.hasPrefix("127.") } + result.filter { $0.hasPrefix("127.") }
    }

    private func setBusy(_ busy: Bool) {
        create.isEnabled = !busy && addresses.numberOfItems > 0
        addresses.isEnabled = !busy
        join.isEnabled = !busy
        send.isEnabled = connected
        disconnect.isEnabled = busy
    }

    @objc private func createInvite() {
        guard let address = addresses.titleOfSelectedItem else { return }
        start(Message(type: "listen", address: address + ":0"))
    }

    @objc private func joinInvite() {
        let code = invitation.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard code.hasPrefix("BC1-") else { status.stringValue = "Paste a Better Clipboard invitation."; return }
        start(Message(type: "pair", invite: code))
    }

    private func start(_ request: Message) {
        guard let executable = Bundle.main.executableURL?.deletingLastPathComponent().appendingPathComponent("BetterClipboardLink"),
              FileManager.default.isExecutableFile(atPath: executable.path) else {
            status.stringValue = "BetterClipboardLink is missing from this build."
            return
        }
        stop("Connecting…")
        let child = Process()
        let stdin = Pipe(), stdout = Pipe()
        child.executableURL = executable
        child.standardInput = stdin
        child.standardOutput = stdout
        helper = child
        input = stdin
        output = stdout
        child.terminationHandler = { [weak self] process in
            DispatchQueue.main.async {
                guard let self, self.helper === process else { return }
                self.stop("LAN helper stopped.")
            }
        }
        do {
            try child.run()
            setBusy(true)
            readEvents(from: stdout.fileHandleForReading, child: child)
            write(request)
        } catch { stop(error.localizedDescription) }
    }

    private func readEvents(from reader: FileHandle, child: Process) {
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let decoder = JSONDecoder()
            LanEventReader.read(from: reader) { line in
                guard let event = try? decoder.decode(Message.self, from: line) else { return }
                DispatchQueue.main.async {
                    guard let self, self.helper === child else { return }
                    self.handle(event)
                }
            }
        }
    }

    private func write(_ message: Message) {
        guard let pipe = input, let child = helper else { return }
        writer.async { [weak self] in
            do {
                var data = try JSONEncoder().encode(message)
                data.append(10)
                try pipe.fileHandleForWriting.write(contentsOf: data)
            } catch {
                DispatchQueue.main.async {
                    guard let self, self.helper === child else { return }
                    self.stop(error.localizedDescription)
                }
            }
        }
    }

    private func handle(_ event: Message) {
        switch event.type {
        case "invite":
            invitation.stringValue = event.invite ?? ""
            window?.makeFirstResponder(invitation)
            invitation.selectText(nil)
            status.stringValue = "Copy the invitation to the other device. It expires in three minutes."
        case "connected":
            connected = true
            let name = String((event.name ?? "").unicodeScalars.filter { !CharacterSet.controlCharacters.contains($0) }.prefix(100).map(String.init).joined())
            peerName = name.isEmpty ? "Connected device" : name
            invitation.stringValue = ""
            setBusy(true)
            status.stringValue = "Connected."
        case "received":
            guard let kind = event.kind, let data = event.data, save(kind: kind, data: data) else {
                status.stringValue = "Could not save the received item."
                return
            }
            status.stringValue = "Received. Open clipboard history to paste."
        case "sent": status.stringValue = "Sent."
        case "disconnected": stop("The other device disconnected.")
        case "error":
            if connected { status.stringValue = event.text ?? "Transfer failed." }
            else { stop(event.text ?? "Pairing failed.") }
        default: break
        }
    }

    @objc private func sendClipboard() {
        guard let child = helper, connected else { return }
        status.stringValue = "Reading clipboard…"
        let started = ClipboardMonitor.shared.readLanPayload { [weak self] payload in
            guard let self, self.helper === child, self.connected else { return }
            guard let payload else {
                self.status.stringValue = "Copy text or an image first."
                return
            }
            self.status.stringValue = "Sending…"
            self.write(Message(type: "send", kind: payload.kind, data: payload.data))
        }
        if !started { status.stringValue = "Clipboard source is busy. Copy again, then retry Send." }
    }

    private func save(kind: String, data: Data) -> Bool {
        let store = ClipStore.shared
        if kind == "text", let text = String(data: data, encoding: .utf8) {
            guard !LanInvitation.containsCredentials(text) else { return false }
            store.add(ClipItem(kind: .text, text: text, hash: "t:" + text, date: Date(), app: "Better Clipboard LAN", sourceDevice: peerName))
            return true
        }
        guard kind == "png", let image = NSBitmapImageRep(data: data) else { return false }
        let hash = "i:" + sha(data)
        let file = store.storedImageFile(hash: hash) == nil ? store.writeImage(data) : nil
        guard file != nil || store.storedImageFile(hash: hash) != nil else { return false }
        store.add(ClipItem(kind: .image, imageFile: file, hash: hash, date: Date(), app: "Better Clipboard LAN", sourceDevice: peerName,
                           width: image.pixelsWide, height: image.pixelsHigh))
        return true
    }

    @objc private func disconnectLink() { stop("Disconnected.") }

    func stop(_ message: String = "") {
        let child = helper
        helper = nil
        if child?.isRunning == true { child?.terminate() }
        input = nil
        output = nil
        connected = false
        invitation.stringValue = ""
        status.stringValue = message
        setBusy(false)
    }

    func windowWillClose(_ notification: Notification) { stop() }
}
