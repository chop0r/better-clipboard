import AppKit

struct SharingDestination {
  let id: String
  let name: String
  let supportsFiles: Bool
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
    var paused: Bool
    var supportsFiles: Bool
    var available: Bool
  }

  private struct FileTransferItem {
    var id: String
    var direction: String
    var peerID: String
    var peerName: String
    var title: String
    var itemCount: Int
    var state: String
    var transferredBytes: Int64
    var totalBytes: Int64
    var speedBytesPerSec: Int64
    var remainingSeconds: Int64
    var canCancel: Bool
    var canRetry: Bool
    var errorCode: String?
    var clipboardPreserved: Bool
    var startUserGeneration: UInt64
    var startPasteboardCount: Int
  }

  private static let maxVisibleTransfers = 4

  private var devices: [Device] = []
  private var transfers: [FileTransferItem] = []
  private var helper: Process?
  private var input: Pipe?
  private var lastSharedDigest: String?
  private var pendingPayloadWrites = 0
  private let writer = DispatchQueue(label: "BetterClipboard.devices.write")
  private let payloads = DispatchQueue(label: "BetterClipboard.devices.payload")

  private let mode = NSSegmentedControl(
    labels: ["Офлайн", "Принудительно", "Онлайн"], trackingMode: .selectOne, target: nil,
    action: nil)
  private let clipboardToggle = NSButton(checkboxWithTitle: "Буфер", target: nil, action: nil)
  private let filesToggle = NSButton(checkboxWithTitle: "Файлы", target: nil, action: nil)
  private let hint = NSTextField(wrappingLabelWithString: "")
  private let status = NSTextField(wrappingLabelWithString: "")
  private let table = NSTableView()
  private let transfersStack = NSStackView()
  private let pair = NSButton(title: "Связать устройство", target: nil, action: nil)
  private let forget = NSButton(title: "Забыть", target: nil, action: nil)
  var onAdvanced: (() -> Void)?

  private var stateDir: URL {
    ClipStore.shared.dir.appendingPathComponent("sharing", isDirectory: true)
  }
  private var transferCacheDir: URL {
    stateDir.appendingPathComponent("file-transfers", isDirectory: true)
  }

  func destinations(forFiles: Bool = false) -> [SharingDestination] {
    devices.filter { $0.connected && !$0.paused && (!forFiles || $0.supportsFiles) }
      .map { SharingDestination(id: $0.id, name: $0.name, supportsFiles: $0.supportsFiles) }
  }

  init() {
    let window = NSWindow(
      contentRect: NSRect(x: 0, y: 0, width: 580, height: 500),
      styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
    super.init(window: window)
    window.title = "Общий буфер"
    #if BC_PAIR_TEST_B
      window.title = "Общий буфер · тест B"
    #endif
    window.isReleasedWhenClosed = false
    window.delegate = self
    window.minSize = NSSize(width: 540, height: 420)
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
    for index in 0..<3 { mode.setWidth(120, forSegment: index) }

    clipboardToggle.target = self
    clipboardToggle.action = #selector(sharePolicyChanged)
    clipboardToggle.toolTip = "Синхронизировать текст и картинки"
    filesToggle.target = self
    filesToggle.action = #selector(sharePolicyChanged)
    filesToggle.toolTip = "Синхронизировать файлы и папки"

    let controlsRow = NSStackView(views: [mode, NSView(), clipboardToggle, filesToggle])
    controlsRow.orientation = .horizontal
    controlsRow.alignment = .centerY
    controlsRow.spacing = 12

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

    transfersStack.orientation = .vertical
    transfersStack.alignment = .leading
    transfersStack.spacing = 8
    transfersStack.isHidden = true

    pair.target = self
    pair.action = #selector(pairSelected)
    forget.target = self
    forget.action = #selector(forgetSelected)
    let advanced = NSButton(
      title: "Расширенное подключение…", target: self, action: #selector(openAdvanced))
    let buttons = NSStackView(views: [pair, forget, NSView(), advanced])
    buttons.orientation = .horizontal
    buttons.distribution = .fill

    let stack = NSStackView(views: [
      title, subtitle, controlsRow, hint, scroll, transfersStack, buttons, status,
    ])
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
      controlsRow.widthAnchor.constraint(equalTo: stack.widthAnchor),
      scroll.widthAnchor.constraint(equalTo: stack.widthAnchor),
      scroll.heightAnchor.constraint(greaterThanOrEqualToConstant: 130),
      transfersStack.widthAnchor.constraint(equalTo: stack.widthAnchor),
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
      syncPolicyAndMode()
    }
  }

  func refreshNetworkPermission() {
    guard helper != nil, destinations().isEmpty, Settings.shared.sharingMode != "offline" else {
      return
    }
    write(Command(type: "mode", Mode: "offline"))
    write(Command(type: "mode", Mode: Settings.shared.sharingMode))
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

  private func syncPolicyAndMode() {
    write(
      Command(
        type: "policy",
        Clipboard: Settings.shared.shareClipboard,
        Files: Settings.shared.shareFiles
      ))
    write(Command(type: "mode", Mode: Settings.shared.sharingMode))
  }

  private func readCurrentPasteboardFilePaths() -> [String] {
    guard
      let urls = NSPasteboard.general.readObjects(
        forClasses: [NSURL.self],
        options: [.urlReadingFileURLsOnly: true]
      ) as? [URL]
    else { return [] }
    return urls.map(\.path)
  }

  private func isStagedTransferPath(_ paths: [String]) -> Bool {
    guard !paths.isEmpty else { return false }
    let base = transferCacheDir.standardizedFileURL.resolvingSymlinksInPath().path
    let prefix = base.hasSuffix("/") ? base : base + "/"
    for raw in paths where !raw.isEmpty {
      let resolved = URL(fileURLWithPath: raw).standardizedFileURL.resolvingSymlinksInPath().path
      if resolved == base || resolved.lowercased().hasPrefix(prefix.lowercased()) {
        return true
      }
    }
    return false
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
    child.arguments = ["--service", stateDir.path]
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
    syncPolicyAndMode()
  }

  private func write(_ command: Command) {
    guard let pipe = input, let child = helper else { return }
    let payload = command.Data != nil
    if payload && pendingPayloadWrites >= 2 {
      lastSharedDigest = nil
      status.stringValue = "Передача занята. Повторите отправку."
      return
    }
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
    syncPolicyAndMode()
    refreshMode()
  }

  @objc private func sharePolicyChanged() {
    let nextClip = clipboardToggle.state == .on
    let nextFiles = filesToggle.state == .on
    if Settings.shared.shareClipboard != nextClip {
      Settings.shared.shareClipboard = nextClip
    }
    if Settings.shared.shareFiles != nextFiles {
      Settings.shared.shareFiles = nextFiles
    }
    if helper != nil {
      write(Command(type: "policy", Clipboard: nextClip, Files: nextFiles))
    }
    refreshMode()
  }

  func applySettings() {
    refreshMode()
    if helper != nil || Settings.shared.sharingMode != "offline" {
      start()
      syncPolicyAndMode()
    }
  }

  private func refreshMode() {
    let value = Settings.shared.sharingMode
    mode.selectedSegment = ["offline", "manual", "online"].firstIndex(of: value) ?? 0
    clipboardToggle.state = Settings.shared.shareClipboard ? .on : .off
    filesToggle.state = Settings.shared.shareFiles ? .on : .off
    hint.stringValue =
      value == "offline"
      ? "Только локальный буфер. Устройства остаются связанными."
      : value == "manual"
        ? "Отправляйте запись из истории: правой кнопкой → Отправить на…"
        : "Новые копии автоматически синхронизируются с активными связанными устройствами."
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

  @objc private func toggleDevicePause(_ sender: NSButton) {
    guard let id = sender.identifier?.rawValue,
      let index = devices.firstIndex(where: { $0.id == id }),
      devices[index].trusted
    else { return }
    let nextPaused = !devices[index].paused
    devices[index].paused = nextPaused
    if nextPaused { devices[index].connected = false }
    write(Command(type: "pause", ID: id, Paused: nextPaused))
    table.reloadData()
    refreshButtons()
  }

  @objc private func cancelTransferTapped(_ sender: NSButton) {
    guard let tid = sender.identifier?.rawValue, !tid.isEmpty else { return }
    write(Command(type: "cancel_transfer", TransferID: tid))
  }

  @objc private func retryTransferTapped(_ sender: NSButton) {
    guard let tid = sender.identifier?.rawValue, !tid.isEmpty else { return }
    write(Command(type: "retry_transfer", TransferID: tid))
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
      && selected?.connected != true && selected?.paused != true
    forget.isEnabled = selected?.trusted == true
  }

  func numberOfRows(in tableView: NSTableView) -> Int { devices.count }
  func tableViewSelectionDidChange(_ notification: Notification) { refreshButtons() }

  func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView?
  {
    let device = devices[row]
    let name = NSTextField(labelWithString: device.name)
    name.font = .systemFont(ofSize: 13, weight: .semibold)
    name.textColor = device.paused ? .secondaryLabelColor : .labelColor

    let detailText: String
    let detailColor: NSColor
    if device.paused {
      detailText = "⏸ На паузе"
      detailColor = .systemOrange
    } else if device.connected {
      detailText = "● Подключено"
      detailColor = .systemGreen
    } else if device.trusted {
      detailText = "Связано · не подключено"
      detailColor = .secondaryLabelColor
    } else {
      detailText = "Рядом · требуется подтверждение"
      detailColor = .secondaryLabelColor
    }
    let detail = NSTextField(labelWithString: detailText)
    detail.font = .systemFont(ofSize: 11)
    detail.textColor = detailColor

    let labels = NSStackView(views: [name, detail])
    labels.orientation = .vertical
    labels.alignment = .leading
    labels.spacing = 3

    var rowViews: [NSView] = [labels, NSView()]
    if device.trusted {
      let pauseBtn = NSButton()
      pauseBtn.bezelStyle = .rounded
      pauseBtn.controlSize = .small
      pauseBtn.imagePosition = .imageOnly
      let symbol = device.paused ? "play.fill" : "pause.fill"
      let tip = device.paused ? "Возобновить обмен" : "Приостановить обмен"
      pauseBtn.image = NSImage(systemSymbolName: symbol, accessibilityDescription: tip)
      pauseBtn.toolTip = tip
      pauseBtn.identifier = NSUserInterfaceItemIdentifier(device.id)
      pauseBtn.target = self
      pauseBtn.action = #selector(toggleDevicePause(_:))
      rowViews.append(pauseBtn)
    }

    let container = NSStackView(views: rowViews)
    container.orientation = .horizontal
    container.alignment = .centerY
    container.spacing = 8
    container.edgeInsets = NSEdgeInsets(top: 7, left: 10, bottom: 7, right: 10)
    return container
  }

  private static func formatBytes(_ bytes: Int64) -> String {
    let v = Double(max(0, bytes))
    if v < 1024 { return "\(Int64(v)) Б" }
    let kib = v / 1024.0
    if kib < 1024 { return String(format: "%.1f КиБ", kib) }
    let mib = kib / 1024.0
    if mib < 1024 { return String(format: "%.1f МиБ", mib) }
    return String(format: "%.2f ГиБ", mib / 1024.0)
  }

  private static func formatEta(_ seconds: Int64) -> String? {
    guard seconds >= 0 else { return nil }
    if seconds < 60 { return "\(max(1, seconds)) с" }
    return String(format: "%lld мин %02lld с", seconds / 60, seconds % 60)
  }

  private static func formatReason(_ code: String?) -> String {
    switch code ?? "" {
    case "files_disabled": return "Обмен файлами выключен на другом устройстве"
    case "insufficient_space": return "Недостаточно свободного места у получателя"
    case "device_paused": return "Устройство на паузе"
    case "connection_lost": return "Соединение прервано"
    case "file checksum mismatch": return "Ошибка контрольной суммы файла"
    case "source file changed since copy",
      "source file changed before opening",
      "source file changed during transfer":
      return "Исходный файл изменился во время передачи"
    case "peer does not support file transfer":
      return "Устройство не поддерживает передачу файлов"
    case "": return "Ошибка передачи"
    default: return code!
    }
  }

  private func rebuildTransfersView() {
    for sub in transfersStack.arrangedSubviews {
      transfersStack.removeArrangedSubview(sub)
      sub.removeFromSuperview()
    }
    transfersStack.isHidden = transfers.isEmpty
    guard !transfers.isEmpty else { return }

    for tr in transfers.prefix(3) {
      let box = NSBox()
      box.boxType = .custom
      box.cornerRadius = 8
      box.borderWidth = 1
      box.borderColor = .separatorColor
      box.fillColor = .controlBackgroundColor
      box.contentViewMargins = NSSize(width: 10, height: 8)
      box.translatesAutoresizingMaskIntoConstraints = false

      let dirText =
        tr.direction == "outgoing"
        ? "↑ Отправка на \(tr.peerName)" : "↓ Получение от \(tr.peerName)"
      let titleLabel = NSTextField(labelWithString: "\(dirText) · \(tr.title)")
      titleLabel.font = .systemFont(ofSize: 12, weight: .semibold)
      titleLabel.lineBreakMode = .byTruncatingMiddle

      var headerViews: [NSView] = [titleLabel, NSView()]
      if tr.canCancel || tr.canRetry {
        let btn = NSButton(
          title: tr.canCancel ? "Отмена" : "Повторить",
          target: self,
          action: tr.canCancel ? #selector(cancelTransferTapped(_:)) : #selector(retryTransferTapped(_:))
        )
        btn.bezelStyle = .rounded
        btn.controlSize = .small
        btn.identifier = NSUserInterfaceItemIdentifier(tr.id)
        headerViews.append(btn)
      }
      let header = NSStackView(views: headerViews)
      header.orientation = .horizontal
      header.alignment = .centerY

      let bar = NSProgressIndicator()
      bar.style = .bar
      bar.isIndeterminate = false
      bar.minValue = 0
      bar.maxValue = 100
      if tr.state == "ready" || tr.state == "sent" {
        bar.doubleValue = 100
      } else if tr.totalBytes > 0 {
        bar.doubleValue = min(100, max(0, Double(tr.transferredBytes) * 100.0 / Double(tr.totalBytes)))
      } else {
        bar.doubleValue = 0
      }

      let detailText: String
      var detailColor: NSColor = .secondaryLabelColor
      switch tr.state {
      case "ready":
        let statusLabel =
          tr.clipboardPreserved ? "Готово в истории (буфер изменён)" : "Готово к вставке"
        detailText = "\(statusLabel) · \(Self.formatBytes(tr.totalBytes))"
        detailColor = .systemGreen
      case "sent":
        detailText = "Отправлено · \(Self.formatBytes(tr.totalBytes))"
        detailColor = .systemGreen
      case "cancelled":
        detailText =
          "Отменено · \(Self.formatBytes(tr.transferredBytes)) / \(Self.formatBytes(tr.totalBytes))"
      case "failed":
        detailText = Self.formatReason(tr.errorCode)
        detailColor = .systemRed
      case "starting":
        detailText = "Подготовка… · \(Self.formatBytes(tr.totalBytes))"
      default:
        var parts = [
          "\(Self.formatBytes(tr.transferredBytes)) / \(Self.formatBytes(tr.totalBytes))"
        ]
        if tr.speedBytesPerSec > 0 {
          parts.append("\(Self.formatBytes(tr.speedBytesPerSec))/с")
        }
        if let eta = Self.formatEta(tr.remainingSeconds) {
          parts.append("осталось ~\(eta)")
        }
        detailText = parts.joined(separator: " · ")
      }
      let detailLabel = NSTextField(labelWithString: detailText)
      detailLabel.font = .systemFont(ofSize: 11)
      detailLabel.textColor = detailColor
      detailLabel.lineBreakMode = .byTruncatingTail

      let inner = NSStackView(views: [header, bar, detailLabel])
      inner.orientation = .vertical
      inner.alignment = .leading
      inner.spacing = 4
      inner.translatesAutoresizingMaskIntoConstraints = false
      box.contentView = inner
      NSLayoutConstraint.activate([
        header.widthAnchor.constraint(equalTo: inner.widthAnchor),
        bar.widthAnchor.constraint(equalTo: inner.widthAnchor),
        detailLabel.widthAnchor.constraint(equalTo: inner.widthAnchor),
      ])
      transfersStack.addArrangedSubview(box)
      box.widthAnchor.constraint(equalTo: transfersStack.widthAnchor).isActive = true
    }
  }

  private func handleFileTransfer(_ event: Event) {
    guard let tid = event.TransferID, !tid.isEmpty else { return }
    var index: Int?
    if let rep = event.ReplacesID, !rep.isEmpty,
      let oldIdx = transfers.firstIndex(where: { $0.id == rep })
    {
      transfers[oldIdx].id = tid
      transfers[oldIdx].startUserGeneration = ClipboardMonitor.shared.userCopyGeneration
      transfers[oldIdx].startPasteboardCount = NSPasteboard.general.changeCount
      transfers[oldIdx].clipboardPreserved = false
      index = oldIdx
    } else {
      index = transfers.firstIndex(where: { $0.id == tid })
    }

    let state = event.State ?? "transferring"
    let rem: Int64
    if state == "ready" || state == "sent" {
      rem = 0
    } else if let r = event.RemainingSeconds {
      rem = r
    } else {
      rem = -1
    }

    if let idx = index {
      transfers[idx].direction = event.Direction ?? transfers[idx].direction
      transfers[idx].peerID = event.ID ?? transfers[idx].peerID
      transfers[idx].peerName = event.Name ?? transfers[idx].peerName
      if let t = event.Title, !t.isEmpty { transfers[idx].title = t }
      if let c = event.ItemCount, c > 0 { transfers[idx].itemCount = c }
      transfers[idx].state = state
      transfers[idx].transferredBytes = event.TransferredBytes ?? 0
      transfers[idx].totalBytes = event.TotalBytes ?? transfers[idx].totalBytes
      transfers[idx].speedBytesPerSec = event.SpeedBytesPerSec ?? 0
      transfers[idx].remainingSeconds = rem
      transfers[idx].canCancel = event.CanCancel ?? false
      transfers[idx].canRetry = event.CanRetry ?? false
      transfers[idx].errorCode = event.Text
    } else {
      let item = FileTransferItem(
        id: tid,
        direction: event.Direction ?? "incoming",
        peerID: event.ID ?? "",
        peerName: event.Name ?? "Устройство",
        title: event.Title ?? "Файлы",
        itemCount: event.ItemCount ?? 1,
        state: state,
        transferredBytes: event.TransferredBytes ?? 0,
        totalBytes: event.TotalBytes ?? 0,
        speedBytesPerSec: event.SpeedBytesPerSec ?? 0,
        remainingSeconds: rem,
        canCancel: event.CanCancel ?? false,
        canRetry: event.CanRetry ?? false,
        errorCode: event.Text,
        clipboardPreserved: false,
        startUserGeneration: ClipboardMonitor.shared.userCopyGeneration,
        startPasteboardCount: NSPasteboard.general.changeCount
      )
      transfers.insert(item, at: 0)
      index = 0
    }

    if let idx = index, transfers[idx].direction == "incoming", state == "ready",
      let paths = event.Paths, !paths.isEmpty
    {
      let currentPBCount = NSPasteboard.general.changeCount
      let localUnchanged =
        ClipboardMonitor.shared.userCopyGeneration == transfers[idx].startUserGeneration
        && (currentPBCount == transfers[idx].startPasteboardCount
          || currentPBCount == ClipboardMonitor.shared.ownChange)
      let shouldApply =
        event.Apply == true && Settings.shared.sharingMode == "online"
        && Settings.shared.shareFiles && localUnchanged
      transfers[idx].clipboardPreserved =
        Settings.shared.sharingMode == "online" && Settings.shared.shareFiles && !shouldApply

      let peerName = transfers[idx].peerName
      let clip = ClipItem(
        kind: .files,
        paths: paths,
        hash: "f:" + paths.joined(separator: "\n"),
        date: Date(),
        app: "Better Clipboard LAN",
        sourceDevice: peerName
      )
      ClipStore.shared.add(clip)
      if shouldApply {
        _ = Paster.write(clip)
        status.stringValue = "Готово к вставке от \(peerName)"
      } else {
        status.stringValue = "Файлы от \(peerName) сохранены в истории"
      }
    }

    while transfers.count > Self.maxVisibleTransfers {
      if let drop = transfers.lastIndex(where: { !$0.canCancel }) {
        transfers.remove(at: drop)
      } else {
        break
      }
    }
    rebuildTransfersView()
  }

  private func handle(_ event: Event) {
    switch event.type {
    case "identity":
      protectPasteboardPaths(readCurrentPasteboardFilePaths())
      syncPolicyAndMode()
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
      let connected = (event.Connected ?? false) && event.type != "disconnected"
      let paused = event.Paused ?? old?.paused ?? false
      let supportsFiles =
        event.SupportsFiles ?? (connected ? (old?.supportsFiles ?? false) : false)
      let device = Device(
        id: id,
        name: event.Name ?? old?.name ?? "Устройство",
        trusted: event.Trusted ?? old?.trusted ?? false,
        connected: paused ? false : connected,
        paused: paused,
        supportsFiles: supportsFiles,
        available: event.type == "device_gone"
          ? false : event.type == "device" || event.type == "connected" || old?.available == true
      )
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
    case "file_transfer": handleFileTransfer(event)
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
    guard Settings.shared.sharingMode != "offline" else { return }
    if item.kind == .files {
      guard Settings.shared.shareFiles,
        let paths = item.paths, !paths.isEmpty,
        paths.allSatisfy({ FileManager.default.fileExists(atPath: $0) })
      else { return }
      start()
      write(Command(type: "send_files", ID: id, Paths: paths))
      return
    }
    guard Settings.shared.shareClipboard else { return }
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
    guard Settings.shared.sharingMode == "online",
      Settings.shared.shareClipboard,
      !destinations().isEmpty,
      !data.isEmpty,
      data.count <= (kind == "text" ? 1024 * 1024 : 32 * 1024 * 1024)
    else {
      notifyLocalCopy()
      return
    }
    let digest = kind + ":" + sha(data)
    guard digest != lastSharedDigest else { return }
    lastSharedDigest = digest
    write(Command(type: "send", Kind: kind, Data: data))
  }

  func sendLocalFiles(paths: [String]) {
    guard Settings.shared.sharingMode == "online",
      Settings.shared.shareFiles,
      !paths.isEmpty,
      !isStagedTransferPath(paths),
      !destinations(forFiles: true).isEmpty
    else {
      notifyLocalCopy()
      return
    }
    write(Command(type: "send_files", Paths: paths))
  }

  func notifyLocalCopy() {
    guard helper != nil else { return }
    write(Command(type: "local_copy"))
  }

  func protectPasteboardPaths(_ paths: [String]) {
    guard helper != nil else { return }
    let protected = isStagedTransferPath(paths) ? paths : []
    write(Command(type: "protect_files", Paths: protected))
  }

  private func receive(_ event: Event) {
    guard Settings.shared.shareClipboard,
      let kind = event.Kind, let data = event.Data
    else { return }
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
