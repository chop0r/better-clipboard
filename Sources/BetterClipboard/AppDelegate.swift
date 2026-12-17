import AppKit

final class AppDelegate: NSObject, NSApplicationDelegate {
    private var statusItem: NSStatusItem?
    private let history = HistoryController()
    private var settings: SettingsController?
    private var lan: LanWindow?
    private lazy var sharing = SharingController()
    private var permissions: PermissionsController?
    private var servicesStarted = false

    func applicationDidFinishLaunching(_ notification: Notification) {
        Settings.shared.applyLoginDefaultOnce()
        setupMainMenu()
        setupStatusItem()
        registerHotKey()
        history.onPick = { [weak self] in self?.pick($0) }
        history.onEdit = { [weak self] in self?.edit($0) }
        history.onSettings = { [weak self] in self?.openSettings() }
        sharing.onAdvanced = { [weak self] in self?.openLan() }
        history.sendTargets = { [weak self] item in
            guard let self else { return [] }
            var targets = self.sharing.destinations(forFiles: item.kind == .files)
            if item.kind != .files, let name = self.lan?.connectedDeviceName {
                targets.append(SharingDestination(id: "legacy", name: name, supportsFiles: false))
            }
            return targets
        }
        history.onSend = { [weak self] item, id in
            if id == "legacy" { self?.lan?.sendItem(item) } else { self?.sharing.send(item, to: id) }
        }
        ClipboardMonitor.shared.onLocalCapture = { [weak self] kind, data in self?.sharing.sendLocal(kind: kind, data: data) }
        ClipboardMonitor.shared.onLocalFilesCapture = { [weak self] paths in self?.sharing.sendLocalFiles(paths: paths) }
        ClipboardMonitor.shared.onLocalCopyObserved = { [weak self] in self?.sharing.notifyLocalCopy() }
        ClipboardMonitor.shared.onProtectedPathsChanged = { [weak self] paths in self?.sharing.protectPasteboardPaths(paths) }
        let isTest = ProcessInfo.processInfo.environment["BC_TEST_MODE"] == "1"
        let permissionPreview = isTest && ProcessInfo.processInfo.environment["BC_TEST_PERMISSION_UI"] == "1"
        if !permissionPreview && (isTest || !Settings.shared.needsPermissionsSetup) { startServices() }
        ClipStore.shared.purgeOld()
        Timer.scheduledTimer(withTimeInterval: 3600, repeats: true) { _ in ClipStore.shared.purgeOld() }
        NotificationCenter.default.addObserver(forName: Settings.changed, object: nil, queue: .main) { [weak self] _ in
            self?.setupMainMenu()
            self?.rebuildStatusMenu()
            self?.registerHotKey()
            if self?.servicesStarted == true { self?.sharing.applySettings() }
        }
        if isTest {
            DispatchQueue.main.async {
                if ProcessInfo.processInfo.environment["BC_TEST_PERMISSION_UI"] == "1" { self.openPermissions() }
                else if ProcessInfo.processInfo.environment["BC_TEST_SHARING"] == "1" { self.openSharing() }
                else { self.openLan() }
            }
        } else if Settings.shared.needsPermissionsSetup {
            DispatchQueue.main.async { self.openPermissions() }
        }
        if let i = CommandLine.arguments.firstIndex(of: "--demo-render"), i + 1 < CommandLine.arguments.count {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { self.renderDemo(to: CommandLine.arguments[i + 1]) }
        }
    }

    private func startServices() {
        guard !servicesStarted else { return }
        servicesStarted = true
        ClipboardMonitor.shared.start()
        sharing.startIfEnabled()
    }

    func applicationWillTerminate(_ notification: Notification) {
        lan?.stop()
        sharing.stop()
        ClipStore.shared.saveNow()
    }

    private func registerHotKey() {
        HotKey.shared.register(id: 1, code: Settings.shared.hotKeyCode, mods: Settings.shared.hotKeyMods) { [weak self] in
            self?.history.toggle()
        }
    }

    private func setupStatusItem() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        item.button?.image = NSImage(systemSymbolName: "doc.on.clipboard", accessibilityDescription: "Better Clipboard")
        statusItem = item
        rebuildStatusMenu()
    }

    private func rebuildStatusMenu() {
        let menu = NSMenu()
        func add(_ title: String, _ action: Selector, _ key: String = "") {
            let m = NSMenuItem(title: title, action: action, keyEquivalent: key)
            m.target = self
            menu.addItem(m)
        }
        add("\(tr("menu.show")) (\(Settings.shared.hotKeyLabel))", #selector(showHistory))
        add(tr(Settings.shared.paused ? "menu.resume" : "menu.pause"), #selector(togglePause))
        add(tr("menu.clear"), #selector(clearHistory))
        menu.addItem(.separator())
        add("Общий буфер…", #selector(openSharing))
        add("Разрешения…", #selector(openPermissions))
        add(tr("menu.settings"), #selector(openSettings), ",")
        add(tr("menu.about"), #selector(showAbout))
        menu.addItem(.separator())
        menu.addItem(NSMenuItem(title: tr("menu.quit"), action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))
        statusItem?.menu = menu
        statusItem?.button?.image = NSImage(systemSymbolName: Settings.shared.paused ? "pause.circle" : "doc.on.clipboard",
                                            accessibilityDescription: "Better Clipboard")
    }

    @objc private func openLan() {
        if lan == nil { lan = LanWindow() }
        lan?.showWindow(nil)
        lan?.window?.makeKeyAndOrderFront(nil)
        NSApp.activate()
    }

    @objc private func openSharing() {
        guard servicesStarted else { openPermissions(); return }
        sharing.showWindow(nil)
    }

    @objc private func openPermissions() {
        if permissions == nil {
            permissions = PermissionsController(nativeRequests: ProcessInfo.processInfo.environment["BC_TEST_MODE"] != "1")
            permissions?.onDone = { [weak self] in
                if ProcessInfo.processInfo.environment["BC_TEST_PERMISSION_UI"] != "1" { self?.startServices() }
            }
            permissions?.onNetworkAllowed = { [weak self] in self?.sharing.refreshNetworkPermission() }
        }
        permissions?.showWindow(nil)
    }

    /// An accessory app has no visible menu bar, but key equivalents (⌘C, ⌘V, ⌘A) in text fields need these items.
    private func setupMainMenu() {
        let main = NSMenu()
        let application = NSMenuItem()
        let appMenu = NSMenu()
        let show = NSMenuItem(title: tr("menu.show"), action: #selector(showHistory), keyEquivalent: "")
        show.target = self
        appMenu.addItem(show)
        let devices = NSMenuItem(title: "Общий буфер…", action: #selector(openSharing), keyEquivalent: "")
        devices.target = self
        appMenu.addItem(devices)
        let access = NSMenuItem(title: "Разрешения…", action: #selector(openPermissions), keyEquivalent: "")
        access.target = self; appMenu.addItem(access)
        let preferences = NSMenuItem(title: tr("menu.settings"), action: #selector(openSettings), keyEquivalent: ",")
        preferences.target = self
        appMenu.addItem(preferences)
        appMenu.addItem(.separator())
        let quit = NSMenuItem(title: tr("menu.quit"), action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        quit.target = NSApp
        appMenu.addItem(quit)
        application.submenu = appMenu
        main.addItem(application)
        let top = NSMenuItem()
        let m = NSMenu(title: tr("menu.edit"))
        m.addItem(NSMenuItem(title: tr("menu.cut"), action: #selector(NSText.cut(_:)), keyEquivalent: "x"))
        m.addItem(NSMenuItem(title: tr("menu.copy"), action: #selector(NSText.copy(_:)), keyEquivalent: "c"))
        m.addItem(NSMenuItem(title: tr("menu.paste"), action: #selector(NSText.paste(_:)), keyEquivalent: "v"))
        m.addItem(NSMenuItem(title: tr("menu.selectall"), action: #selector(NSText.selectAll(_:)), keyEquivalent: "a"))
        top.submenu = m
        main.addItem(top)
        NSApp.mainMenu = main
    }

    @objc private func showHistory() { history.show() }

    @objc private func togglePause() { Settings.shared.paused.toggle() }

    @objc private func openSettings() {
        if settings == nil {
            settings = SettingsController()
            settings?.onSharing = { [weak self] in self?.openSharing() }
            settings?.onPermissions = { [weak self] in self?.openPermissions() }
        }
        settings?.show()
    }

    @objc private func clearHistory() {
        NSApp.activate(ignoringOtherApps: true)
        let a = NSAlert()
        a.messageText = tr("alert.clear.title")
        a.informativeText = tr("alert.clear.text")
        a.addButton(withTitle: tr("alert.clear.ok"))
        a.addButton(withTitle: tr("alert.cancel"))
        if a.runModal() == .alertFirstButtonReturn { ClipStore.shared.clearUnpinned() }
    }

    @objc private func showAbout() {
        let credits = NSMutableAttributedString()
        let body: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 11), .foregroundColor: NSColor.labelColor]
        func text(_ s: String) { credits.append(NSAttributedString(string: s, attributes: body)) }
        func link(_ s: String, _ url: String) {
            var a = body
            a[.link] = URL(string: url)
            credits.append(NSAttributedString(string: s, attributes: a))
        }
        text(tr("about.desc") + "\n\n")
        link(tr("about.source"), Links.repo)
        text("\n")
        link(tr("about.author"), Links.author)
        text("\n")
        link(tr("about.support"), Links.support)
        text("\n\n" + tr("about.ai"))
        credits.addAttribute(.paragraphStyle, value: {
            let p = NSMutableParagraphStyle()
            p.alignment = .center
            return p
        }(), range: NSRange(location: 0, length: credits.length))
        NSApp.activate(ignoringOtherApps: true)
        NSApp.orderFrontStandardAboutPanel(options: [.applicationName: "Better Clipboard", .credits: credits])
    }

    // MARK: pasting

    private func pick(_ item: ClipItem) {
        guard Paster.write(item) else { NSSound.beep(); return }
        guard Settings.shared.autoPaste else { return }
        if AXIsProcessTrusted() {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) { Paster.sendPaste() }
        }
    }

    /// Sends an image from the history to Better Screenshot's editor.
    private func edit(_ item: ClipItem) {
        guard item.kind == .image, let url = ClipStore.shared.imageURL(item) else { return }
        guard let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.chopor.snappy") else {
            NSApp.activate(ignoringOtherApps: true)
            let a = NSAlert()
            a.messageText = tr("alert.bs.title")
            a.informativeText = tr("alert.bs.text")
            a.addButton(withTitle: tr("alert.bs.open"))
            a.addButton(withTitle: tr("alert.bs.preview"))
            a.addButton(withTitle: tr("alert.cancel"))
            switch a.runModal() {
            case .alertFirstButtonReturn:
                if let u = URL(string: Links.screenshot + "/releases/latest") { NSWorkspace.shared.open(u) }
            case .alertSecondButtonReturn:
                NSWorkspace.shared.open(url)
            default:
                break
            }
            return
        }
        let cfg = NSWorkspace.OpenConfiguration()
        cfg.activates = true
        NSWorkspace.shared.open([url], withApplicationAt: app, configuration: cfg) { _, error in
            guard let error = error else { return }
            DispatchQueue.main.async {
                NSApp.activate(ignoringOtherApps: true)
                let a = NSAlert()
                a.messageText = tr("alert.edit.fail")
                a.informativeText = error.localizedDescription
                a.runModal()
            }
        }
    }

    // MARK: demo (used to produce README screenshots)

    private func renderDemo(to path: String) {
        history.show()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) {
            self.history.renderSnapshot(to: path)
            NSApp.terminate(nil)
        }
    }
}
