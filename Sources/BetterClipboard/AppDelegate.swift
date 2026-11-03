import AppKit

final class AppDelegate: NSObject, NSApplicationDelegate {
    private var statusItem: NSStatusItem?
    private let history = HistoryController()
    private var settings: SettingsController?

    func applicationDidFinishLaunching(_ notification: Notification) {
        Settings.shared.applyLoginDefaultOnce()
        setupMainMenu()
        setupStatusItem()
        registerHotKey()
        history.onPick = { [weak self] in self?.pick($0) }
        history.onEdit = { [weak self] in self?.edit($0) }
        ClipboardMonitor.shared.start()
        ClipStore.shared.purgeOld()
        Timer.scheduledTimer(withTimeInterval: 3600, repeats: true) { _ in ClipStore.shared.purgeOld() }
        NotificationCenter.default.addObserver(forName: Settings.changed, object: nil, queue: .main) { [weak self] _ in
            self?.setupMainMenu()
            self?.rebuildStatusMenu()
            self?.registerHotKey()
        }
        if Settings.shared.autoPaste && !AXIsProcessTrusted() { Paster.requestAccessibility() }
        if let i = CommandLine.arguments.firstIndex(of: "--demo-render"), i + 1 < CommandLine.arguments.count {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { self.renderDemo(to: CommandLine.arguments[i + 1]) }
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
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
        add(tr("menu.settings"), #selector(openSettings), ",")
        add(tr("menu.about"), #selector(showAbout))
        menu.addItem(.separator())
        menu.addItem(NSMenuItem(title: tr("menu.quit"), action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))
        statusItem?.menu = menu
        statusItem?.button?.image = NSImage(systemSymbolName: Settings.shared.paused ? "pause.circle" : "doc.on.clipboard",
                                            accessibilityDescription: "Better Clipboard")
    }

    /// An accessory app has no visible menu bar, but key equivalents (⌘C, ⌘V, ⌘A) in text fields need these items.
    private func setupMainMenu() {
        let main = NSMenu()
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
        if settings == nil { settings = SettingsController() }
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
        Paster.write(item)
        guard Settings.shared.autoPaste else { return }
        if AXIsProcessTrusted() {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) { Paster.sendPaste() }
        } else {
            Paster.requestAccessibility()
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
