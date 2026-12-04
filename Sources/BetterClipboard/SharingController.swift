import AppKit

struct SharingDestination {
  let id: String
  let name: String
}

/// The saved-device UI owns a separate helper; the legacy invitation window is
/// retained as an explicit advanced tool and does not grant v2 device trust.
final class SharingController: NSWindowController, NSWindowDelegate, NSTableViewDataSource,
  NSTableViewDelegate
{
  private typealias Event = SharingProtocol.Event
  private typealias Command = SharingProtocol.Command
  private struct Device {
    var id: String
    var name: String
    var trusted: Bool
    var connected: Bool
    var available: Bool
  }
  private var devices: [Device] = []
  private var helper: Process?
  private var input: Pipe?
  private var lastSharedDigest: String?
  private var pendingPayloadWrites = 0
  private let writer = DispatchQueue(label: "BetterClipboard.devices.write")
  private let payloads = DispatchQueue(label: "BetterClipboard.devices.payload")
  private let mode = NSSegmentedControl(
    labels: ["Офлайн", "Принудительно", "Онлайн"], trackingMode: .selectOne, target: nil,
    action: nil)
  private let hint = NSTextField(wrappingLabelWithString: "")
  private let status = NSTextField(wrappingLabelWithString: "")
  private let table = NSTableView()
  private let pair = NSButton(title: "Связать устройство", target: nil, action: nil)
  private let forget = NSButton(title: "Забыть", target: nil, action: nil)
  var onAdvanced: (() -> Void)?
  var destinations: [SharingDestination] {
    devices.filter(\.connected).map { SharingDestination(id: $0.id, name: $0.name) }
  }

  init() {
    let window = NSWindow(
      contentRect: NSRect(x: 0, y: 0, width: 560, height: 420),
      styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
    super.init(window: window)
    window.title = "Общий буфер"
    #if BC_PAIR_TEST_B
      window.title = "Общий буфер · тест B"
    #endif
    window.isReleasedWhenClosed = false
    window.delegate = self
    window.minSize = NSSize(width: 520, height: 380)
    window.center()
    let title = NSTextField(labelWithString: "Ваши устройства")
    title.font = .systemFont(ofSize: 22, weight: .semibold)
    let subtitle = NSTextField(
      wrappingLabelWithString:
        "Свяжите устройства один раз. В одной локальной сети они будут подключаться снова автоматически."
    )
    subtitle.textColor = .secondaryLabelColor
    mode.target = self
    mode.action = #selector(sharingModeSelected)
    for index in 0..<3 { mode.setWidth(160, forSegment: index) }
    hint.textColor = .secondaryLabelColor
    status.textColor = .secondaryLabelColor
    let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("device"))
    column.title = "Устройство"
    table.addTableColumn(column)
    table.headerView = nil
    table.rowHeight = 52
    table.delegate = self
    table.dataSource = self
    table.target = self
    table.doubleAction = #selector(pairSelected)
    let scroll = NSScrollView()
    scroll.documentView = table
    scroll.hasVerticalScroller = true
    scroll.borderType = .bezelBorder
    pair.target = self
    pair.action = #selector(pairSelected)
    forget.target = self
    forget.action = #selector(forgetSelected)
    let advanced = NSButton(
      title: "Расширенное подключение…", target: self, action: #selector(openAdvanced))
    let buttons = NSStackView(views: [pair, forget, NSView(), advanced])
    buttons.orientation = .horizontal
    buttons.distribution = .fill
    let stack = NSStackView(views: [title, subtitle, mode, hint, scroll, buttons, status])
    stack.orientation = .vertical
    stack.alignment = .leading
    stack.spacing = 12
    stack.translatesAutoresizingMaskIntoConstraints = false
    window.contentView!.addSubview(stack)
    NSLayoutConstraint.activate([
      stack.leadingAnchor.constraint(equalTo: window.contentView!.leadingAnchor, constant: 24),
      stack.trailingAnchor.constraint(equalTo: window.contentView!.trailingAnchor, constant: -24),
      stack.topAnchor.constraint(equalTo: window.contentView!.topAnchor, constant: 22),
      stack.bottomAnchor.constraint(equalTo: window.contentView!.bottomAnchor, constant: -20),
      scroll.widthAnchor.constraint(equalTo: stack.widthAnchor),
      scroll.heightAnchor.constraint(greaterThanOrEqualToConstant: 130),
      buttons.widthAnchor.constraint(equalTo: stack.widthAnchor),
      hint.widthAnchor.constraint(equalTo: stack.widthAnchor),
      status.widthAnchor.constraint(equalTo: stack.widthAnchor),
    ])
    refreshMode()
    refreshButtons()
  }
  required init?(coder: NSCoder) { nil }
  func startIfEnabled() {
    if Settings.shared.sharingMode != "offline" {
      start()
      write(Command(type: "mode", Mode: Settings.shared.sharingMode))
    }
  }
  func refreshNetworkPermission() {
    guard helper != nil, destinations.isEmpty, Settings.shared.sharingMode != "offline" else { return }
    write(Command(type:"mode",Mode:"offline"))
    write(Command(type:"mode",Mode:Settings.shared.sharingMode))
  }
  override func showWindow(_ sender: Any?) {
    super.showWindow(sender)
    NSApp.activate(ignoringOtherApps: true)
    window?.makeKeyAndOrderFront(nil)
    start()
    write(Command(type: "pairing_window", Approved: true))
    refreshMode()
  }
  func windowWillClose(_ notification: Notification) {
    write(Command(type: "pairing_window", Approved: false))
  }
  func stop() {
    let child = helper
    helper = nil
    input = nil
    if child?.isRunning == true { child?.terminate() }
  }
  private func start() {
    guard helper == nil else { return }
    guard
      let executable = Bundle.main.executableURL?.deletingLastPathComponent()
        .appendingPathComponent("BetterClipboardLink")
    else { return }
    let child = Process()
    let stdin = Pipe()
    let stdout = Pipe()
    child.executableURL = executable
    child.arguments = ["--service", ClipStore.shared.dir.appendingPathComponent("sharing").path]
    child.standardInput = stdin
    child.standardOutput = stdout
    helper = child
    input = stdin
    child.terminationHandler = { [weak self] process in
      DispatchQueue.main.async {
        guard let self, self.helper === process else { return }
        self.helper = nil
        self.input = nil
        for i in self.devices.indices { self.devices[i].connected = false }
        self.table.reloadData()
        self.refreshButtons()
        self.status.stringValue = "Помощник остановлен. Откройте окно устройств ещё раз."
      }
    }
    do { try child.run() } catch {
      helper = nil
      input = nil
      status.stringValue = error.localizedDescription
      return
    }
    DispatchQueue.global(qos: .userInitiated).async { [weak self] in
      LanEventReader.read(from: stdout.fileHandleForReading) { line in
        guard let event = try? JSONDecoder().decode(Event.self, from: line) else { return }
        DispatchQueue.main.async {
          guard let self, self.helper === child else { return }
          self.handle(event)
        }
      }
    }
    write(Command(type: "mode", Mode: Settings.shared.sharingMode))
  }
  private func write(_ command: Command) {
    guard let pipe = input, let child = helper else { return }
    let payload = command.Data != nil
    if payload && pendingPayloadWrites >= 2 { lastSharedDigest = nil; status.stringValue = "Передача занята. Повторите отправку."; return }
    if payload { pendingPayloadWrites += 1 }
    writer.async { [weak self] in
      defer { if payload { DispatchQueue.main.async { self?.pendingPayloadWrites -= 1 } } }
      do {
        var data = try JSONEncoder().encode(command)
        data.append(10)
        try pipe.fileHandleForWriting.write(contentsOf: data)
      } catch {
        DispatchQueue.main.async {
          guard let self, self.helper === child else { return }
          self.status.stringValue = error.localizedDescription
        }
      }
    }
  }
  @objc private func sharingModeSelected() {
    Settings.shared.sharingMode = ["offline", "manual", "online"][max(0, mode.selectedSegment)]
    start()
    write(Command(type: "mode", Mode: Settings.shared.sharingMode))
    refreshMode()
  }
  func applySettings() {
    refreshMode()
    if helper != nil || Settings.shared.sharingMode != "offline" {
      start()
      write(Command(type: "mode", Mode: Settings.shared.sharingMode))
    }
  }
  private func refreshMode() {
    let value = Settings.shared.sharingMode
    mode.selectedSegment = ["offline", "manual", "online"].firstIndex(of: value) ?? 0
    hint.stringValue =
      value == "offline"
      ? "Только локальный буфер. Устройства остаются связанными."
      : value == "manual"
        ? "Отправляйте запись из истории: правой кнопкой → Отправить на…"
        : "Скопированный текст и изображения становятся общими для связанных устройств."
    refreshButtons()
  }
  @objc private func pairSelected() {
    guard let device = selected else { return }
    write(Command(type: "pair", ID: device.id))
    status.stringValue = "Подключаемся к \(device.name)…"
  }
  @objc private func forgetSelected() {
    guard let device = selected else { return }
    write(Command(type: "forget", ID: device.id))
    devices.removeAll { $0.id == device.id }
    table.reloadData()
    refreshButtons()
  }
  @objc private func openAdvanced() { onAdvanced?() }
  private var selected: Device? {
    let i = table.selectedRow
    return devices.indices.contains(i) ? devices[i] : nil
  }
  private func refreshButtons() {
    pair.title = selected?.trusted == true ? "Подключить" : "Связать устройство"
    pair.isEnabled =
      Settings.shared.sharingMode != "offline" && selected?.available == true
      && selected?.connected != true
    forget.isEnabled = selected?.trusted == true
  }
  func numberOfRows(in tableView: NSTableView) -> Int { devices.count }
  func tableViewSelectionDidChange(_ notification: Notification) { refreshButtons() }
  func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView?
  {
    let device = devices[row]
    let name = NSTextField(labelWithString: device.name)
    name.font = .systemFont(ofSize: 13, weight: .semibold)
    let detail = NSTextField(
      labelWithString: device.connected
        ? "● Подключено"
        : device.trusted ? "Связано · не подключено" : "Рядом · требуется подтверждение")
    detail.font = .systemFont(ofSize: 11)
    detail.textColor = device.connected ? .systemGreen : .secondaryLabelColor
    let view = NSStackView(views: [name, detail])
    view.orientation = .vertical
    view.alignment = .leading
    view.spacing = 3
    view.edgeInsets = NSEdgeInsets(top: 7, left: 10, bottom: 7, right: 10)
    return view
  }
  private func handle(_ event: Event) {
    switch event.type {
    case "device", "connected", "disconnected", "device_gone":
      guard let id = event.ID else { return }
      let index = devices.firstIndex { $0.id == id }
      let old = index.map { devices[$0] }
      if event.type == "device_gone", event.Trusted != true, event.Connected != true {
        devices.removeAll { $0.id == id }
        table.reloadData()
        refreshButtons()
        return
      }
      let device = Device(
        id: id, name: event.Name ?? old?.name ?? "Устройство",
        trusted: event.Trusted ?? old?.trusted ?? false, connected: event.Connected ?? false,
        available: event.type == "device_gone"
          ? false : event.type == "device" || event.type == "connected" || old?.available == true)
      if let index { devices[index] = device } else { devices.append(device) }
      devices.sort { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
      table.reloadData()
      refreshButtons()
      if event.type == "connected" { status.stringValue = "Подключено: \(device.name)" }
    case "pairing":
      guard let id = event.ID, let code = event.Code else { return }
      guard window?.isVisible == true else {
        write(Command(type: "confirm", ID: id, Approved: false))
        return
      }
      let alert = NSAlert()
      alert.messageText = "Связать \(event.Name ?? "устройство")?"
      alert.informativeText =
        "Код на обоих устройствах должен совпадать:\n\n\(code)\n\nПодтвердите его на обоих экранах."
      alert.addButton(withTitle: "Код совпадает")
      alert.addButton(withTitle: "Отмена")
      alert.beginSheetModal(for: window!) { [weak self] response in
        self?.write(Command(type: "confirm", ID: id, Approved: response == .alertFirstButtonReturn))
      }
    case "received": receive(event)
    case "error":
      lastSharedDigest = nil
      status.stringValue = event.Text ?? "Не удалось подключиться."
    case "mode":
      if event.Mode == "offline" {
        devices.removeAll { !$0.trusted }
        for i in devices.indices {
          devices[i].connected = false
          devices[i].available = false
        }
        table.reloadData()
      }
      refreshMode()
    default: break
    }
  }
  func send(_ item: ClipItem, to id: String) {
    guard item.kind != .files else { return }
    payloads.async { [weak self] in
      var kind: String
      var data: Data
      if item.kind == .text, let text = item.text, !LanInvitation.containsCredentials(text) {
        kind = "text"
        data = Data(text.utf8)
      } else if item.kind == .image, let url = ClipStore.shared.imageURL(item),
        let bytes = try? Data(contentsOf: url)
      {
        kind = "png"
        data = bytes
      } else {
        return
      }
      DispatchQueue.main.async {
        self?.write(Command(type: "send", ID: id, Kind: kind, Data: data))
      }
    }
  }
  func sendLocal(kind: String, data: Data) {
    guard Settings.shared.sharingMode == "online", !destinations.isEmpty,
      !data.isEmpty, data.count <= (kind == "text" ? 1024 * 1024 : 32 * 1024 * 1024)
    else { return }
    let digest = kind + ":" + sha(data)
    guard digest != lastSharedDigest else { return }
    lastSharedDigest = digest
    write(Command(type: "send", Kind: kind, Data: data))
  }
  private func receive(_ event: Event) {
    guard let kind = event.Kind, let data = event.Data else { return }
    let store = ClipStore.shared
    let name = event.Name ?? "Устройство"
    var item: ClipItem
    if kind == "text", let text = String(data: data, encoding: .utf8),
      !LanInvitation.containsCredentials(text)
    {
      item = ClipItem(
        kind: .text, text: text, hash: "t:" + text, date: Date(), app: "Better Clipboard LAN",
        sourceDevice: name)
    } else if kind == "png", let bitmap = NSBitmapImageRep(data: data) {
      let hash = "i:" + sha(data)
      let file = store.storedImageFile(hash: hash) ?? store.writeImage(data)
      guard let file else { return }
      item = ClipItem(
        kind: .image, imageFile: file, hash: hash, date: Date(), app: "Better Clipboard LAN",
        sourceDevice: name, width: bitmap.pixelsWide, height: bitmap.pixelsHigh)
    } else {
      return
    }
    store.add(item)
    if event.Apply == true, Settings.shared.sharingMode == "online", Paster.write(item) {
      lastSharedDigest = kind + ":" + sha(data)
    }
    status.stringValue = "Получено от \(name)"
  }
}
