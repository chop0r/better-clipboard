import AppKit
import ServiceManagement

final class PermissionsController: NSWindowController, NSWindowDelegate {
  private let network = LocalNetworkPermission()
  private let nativeRequests: Bool
  private var timer: Timer?
  private var requestSequence = false
  private var requestedAccessibility = false
  private var requestedClipboard = false
  private var openedLoginApproval = false
  private var advancedPastNetwork = false
  private var refreshSharingOnGrant = true
  private var activationObserver: NSObjectProtocol?
  private let networkStatus = NSTextField(labelWithString: "")
  private let accessibilityStatus = NSTextField(labelWithString: "")
  private let clipboardStatus = NSTextField(labelWithString: "")
  private let loginStatus = NSTextField(labelWithString: "")
  private let message = NSTextField(
    wrappingLabelWithString:
      "Разрешения выдаёт macOS. Вы можете продолжить и вернуться к настройке позже.")
  var onDone: (() -> Void)?
  var onNetworkAllowed: (() -> Void)?

  init(nativeRequests: Bool = true) {
    self.nativeRequests = nativeRequests
    let window = NSWindow(
      contentRect: NSRect(x: 0, y: 0, width: 660, height: 560), styleMask: [.titled, .closable],
      backing: .buffered, defer: false)
    super.init(window: window)
    window.title = "Разрешения Better Clipboard"
    window.isReleasedWhenClosed = false
    window.delegate = self
    window.center()
    let updated =
      Settings.shared.permissionsSetupVersion >= 1 && Settings.shared.needsPermissionsSetup
    let title = NSTextField(
      labelWithString: updated ? "Проверим доступ после обновления" : "Настроим доступ один раз")
    title.font = .systemFont(ofSize: 23, weight: .semibold)
    let subtitle = NSTextField(
      wrappingLabelWithString:
        "Разрешите поиск устройств и автоматическую вставку. Системные запросы и нужные разделы настроек откроются отсюда."
    )
    subtitle.textColor = .secondaryLabelColor
    func row(_ title: String, _ explanation: String, _ status: NSTextField, _ action: Selector)
      -> NSView
    {
      let heading = NSTextField(labelWithString: title)
      heading.font = .systemFont(ofSize: 14, weight: .semibold)
      let help = NSTextField(wrappingLabelWithString: explanation)
      help.textColor = .secondaryLabelColor
      help.font = .systemFont(ofSize: 12)
      let text = NSStackView(views: [heading, help, status])
      text.orientation = .vertical
      text.alignment = .leading
      text.spacing = 4
      status.font = .systemFont(ofSize: 12)
      let button = NSButton(title: "Настроить…", target: self, action: action)
      let line = NSStackView(views: [text, button])
      line.orientation = .horizontal
      line.alignment = .centerY
      line.distribution = .fill
      line.spacing = 16
      text.widthAnchor.constraint(equalToConstant: 440).isActive = true
      return line
    }
    let all = NSButton(title: "Запросить разрешения", target: self, action: #selector(requestAll))
    all.keyEquivalent = "\r"
    let done = NSButton(title: "Продолжить", target: self, action: #selector(finish))
    let actions = NSStackView(views: [all, NSView(), done])
    actions.orientation = .horizontal
    let stack = NSStackView(views: [
      title, subtitle,
      row(
        "Локальная сеть", "Поиск устройств и обмен текстом/PNG.", networkStatus,
        #selector(requestNetwork)),
      row(
        "Универсальный доступ", "Автоматическая вставка выбранной записи в другие приложения.",
        accessibilityStatus, #selector(requestAccessibility)),
      row(
        "Чтение буфера", "Разрешение macOS на сохранение новых копирований в истории.",
        clipboardStatus, #selector(requestClipboard)),
      row(
        "Запуск при входе", "Чтобы история работала после входа в систему.", loginStatus,
        #selector(requestLogin)), message, actions,
    ])
    stack.orientation = .vertical
    stack.alignment = .leading
    stack.spacing = 20
    stack.translatesAutoresizingMaskIntoConstraints = false
    window.contentView!.addSubview(stack)
    NSLayoutConstraint.activate([
      stack.leadingAnchor.constraint(equalTo: window.contentView!.leadingAnchor, constant: 24),
      stack.trailingAnchor.constraint(equalTo: window.contentView!.trailingAnchor, constant: -24),
      stack.topAnchor.constraint(equalTo: window.contentView!.topAnchor, constant: 24),
      stack.bottomAnchor.constraint(
        lessThanOrEqualTo: window.contentView!.bottomAnchor, constant: -20),
      subtitle.widthAnchor.constraint(equalTo: stack.widthAnchor),
      message.widthAnchor.constraint(equalTo: stack.widthAnchor),
      actions.widthAnchor.constraint(equalTo: stack.widthAnchor),
    ])
    network.onChange = { [weak self] value in
      guard let self else { return }
      self.refresh()
      if value == .allowed {
        if self.refreshSharingOnGrant {
          self.refreshSharingOnGrant = false
          self.onNetworkAllowed?()
        }
        if self.requestSequence && !self.advancedPastNetwork {
          self.advancedPastNetwork = true
          self.requestAccessibility()
        }
      } else if value == .denied {
        self.refreshSharingOnGrant = true
        self.message.stringValue =
          "Подтвердите запрос macOS. Если доступ уже запрещён, нажмите «Настроить…» у локальной сети."
      } else if case .unavailable = value, self.requestSequence && !self.advancedPastNetwork {
        self.advancedPastNetwork = true
        self.requestAccessibility()
      }
    }
    activationObserver = NotificationCenter.default.addObserver(
      forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main
    ) { [weak self] _ in
      guard let self, self.nativeRequests, self.window?.isVisible == true,
        self.network.state != .checking
      else { return }
      self.refresh()
      self.network.request()
    }
    refresh()
  }
  required init?(coder: NSCoder) { nil }
  override func showWindow(_ sender: Any?) {
    super.showWindow(sender)
    NSApp.activate(ignoringOtherApps: true)
    window?.makeKeyAndOrderFront(nil)
    refresh()
    timer?.invalidate()
    requestSequence = Settings.shared.needsPermissionsSetup
    advancedPastNetwork = false
    if nativeRequests { network.request() }
    timer = Timer.scheduledTimer(withTimeInterval: 0.8, repeats: true) { [weak self] _ in
      guard let self else { return }
      self.refresh()
      if self.requestSequence && self.requestedAccessibility && AXIsProcessTrusted()
        && !self.requestedClipboard
      {
        self.requestClipboard()
      }
    }
  }
  private func openPrivacy(_ anchor: String) {
    guard nativeRequests else { return }
    if let url = URL(
      string: "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension?" + anchor)
    {
      NSWorkspace.shared.open(url)
    }
  }
  @objc private func requestAll() {
    requestSequence = true
    openedLoginApproval = false
    advancedPastNetwork = false
    if network.state == .allowed {
      advancedPastNetwork = true
      requestAccessibility()
    } else {
      requestNetwork()
    }
  }
  @objc private func requestNetwork() {
    guard nativeRequests else {
      message.stringValue = "Тестовый просмотр: системные разрешения не запрашиваются."
      return
    }
    if network.state == .denied { openPrivacy("Privacy_LocalNetwork") }
    network.request()
    refresh()
  }
  @objc private func requestAccessibility() {
    guard nativeRequests else { return }
    if !AXIsProcessTrusted() {
      if !requestedAccessibility {
        requestedAccessibility = true
        Paster.requestAccessibility()
      }
      openPrivacy("Privacy_Accessibility")
    } else if requestSequence {
      requestClipboard()
    }
    refresh()
  }
  @objc private func requestClipboard() {
    guard nativeRequests else { return }
    requestedClipboard = true
    if #available(macOS 15.4, *), NSPasteboard.general.accessBehavior == .alwaysDeny {
      openPrivacy("Privacy_Pasteboard")
      refresh()
      return
    }
    // Reuse the bounded reader. Never save, transmit or log the permission
    // probe's content; secret markers and ignored apps remain excluded.
    if !ClipboardMonitor.shared.readLanPayload(completion: { [weak self] _ in
      self?.refresh()
      self?.continueWithLoginApproval()
    }) {
      message.stringValue = "Источник буфера занят. Проверку можно повторить позже."
    }
    refresh()
  }
  private func continueWithLoginApproval() {
    if requestSequence && !openedLoginApproval && SMAppService.mainApp.status == .requiresApproval {
      openedLoginApproval = true
      SMAppService.openSystemSettingsLoginItems()
    }
  }
  @objc private func requestLogin() {
    guard nativeRequests else { return }
    do {
      if SMAppService.mainApp.status == .notRegistered { try SMAppService.mainApp.register() }
    } catch { message.stringValue = error.localizedDescription }
    if SMAppService.mainApp.status != .enabled { SMAppService.openSystemSettingsLoginItems() }
    refresh()
  }
  private func refresh() {
    switch network.state {
    case .unknown: networkStatus.stringValue = "Ещё не проверено"
    case .checking: networkStatus.stringValue = "Ожидаем системное разрешение и проверяем поиск…"
    case .allowed: networkStatus.stringValue = "Разрешено · поиск проверен"
    case .denied: networkStatus.stringValue = "Нужно разрешить в системных настройках"
    case .unavailable:
      networkStatus.stringValue = "Доступ не подтверждён · проверьте сеть и системные настройки"
    }
    networkStatus.textColor = network.state == .allowed ? .systemGreen : .secondaryLabelColor
    accessibilityStatus.stringValue =
      AXIsProcessTrusted() ? "Разрешено" : "Не выдано · без него нажимайте ⌘V самостоятельно"
    accessibilityStatus.textColor = AXIsProcessTrusted() ? .systemGreen : .secondaryLabelColor
    if #available(macOS 15.4, *) {
      switch NSPasteboard.general.accessBehavior {
      case .alwaysAllow: clipboardStatus.stringValue = "Разрешено"
      case .alwaysDeny: clipboardStatus.stringValue = "Запрещено в системных настройках"
      case .ask: clipboardStatus.stringValue = "macOS спрашивает при чтении буфера"
      default:
        clipboardStatus.stringValue = "Стандартный режим macOS · запрос появится при необходимости"
      }
    } else {
      clipboardStatus.stringValue = "Отдельное разрешение в этой версии macOS не требуется"
    }
    loginStatus.stringValue =
      SMAppService.mainApp.status == .enabled
      ? "Включено"
      : SMAppService.mainApp.status == .requiresApproval
        ? "Требует подтверждения в системных настройках" : "Выключено"
  }
  @objc private func finish() { window?.close() }
  func windowWillClose(_ notification: Notification) {
    timer?.invalidate()
    timer = nil
    network.stop()
    requestSequence = false
    Settings.shared.completePermissionsSetup()
    onDone?()
  }
  deinit {
    timer?.invalidate()
    if let activationObserver { NotificationCenter.default.removeObserver(activationObserver) }
    network.stop()
  }
}
