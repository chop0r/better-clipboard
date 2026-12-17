import AppKit
import Carbon.HIToolbox

final class HotKeyRecorder: NSButton {
    private var monitor: Any?

    private var currentLabel: String { Settings.shared.hotKeyLabel }

    init() {
        super.init(frame: .zero)
        bezelStyle = .rounded
        target = self
        action = #selector(toggle)
        title = currentLabel
    }

    required init?(coder: NSCoder) { fatalError() }

    @objc private func toggle() {
        if monitor != nil { stop(); return }
        title = tr("set.press")
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] e in
            guard let self = self else { return e }
            if e.keyCode == 53 { self.stop(); return nil }
            let flags = e.modifierFlags.intersection([.command, .shift, .option, .control])
            guard flags.contains(.command) || flags.contains(.control) || flags.contains(.option) else { return nil }
            var key = (e.charactersIgnoringModifiers ?? "").uppercased()
            if key == " " { key = "Space" }
            if key.isEmpty || key.unicodeScalars.first.map({ $0.value < 32 || $0.value > 0xF000 }) == true {
                key = "Key\(e.keyCode)"
            }
            Settings.shared.setHotKey(code: UInt32(e.keyCode), mods: carbonModifiers(flags), label: modifierLabel(flags) + key)
            self.stop()
            return nil
        }
    }

    private func stop() {
        if let m = monitor { NSEvent.removeMonitor(m) }
        monitor = nil
        title = currentLabel
    }
}

final class SettingsController: NSWindowController {
    var onSharing: (() -> Void)?
    var onPermissions: (() -> Void)?
    private var sharingMode = NSSegmentedControl()
    private var shareClipboardBox = NSButton()
    private var shareFilesBox = NSButton()
    private let limits = [50, 100, 200, 500, 1000]
    private var limit = NSPopUpButton()
    private var languages = NSPopUpButton()
    private var sounds = NSPopUpButton()
    private var clean = NSPopUpButton()
    private var position = NSPopUpButton()

    init() {
        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 600, height: 540),
                         styleMask: [.titled, .closable], backing: .buffered, defer: false)
        w.isReleasedWhenClosed = false
        super.init(window: w)
        build()
    }

    required init?(coder: NSCoder) { fatalError() }

    /// Builds the form; called again after the language changes so every label follows it.
    private func build() {
        guard let w = window else { return }
        w.title = tr("set.title")
        limit = NSPopUpButton()
        languages = NSPopUpButton()

        limit.addItems(withTitles: limits.map { String(format: tr("set.items"), $0) })
        limit.selectItem(at: limits.firstIndex(of: Settings.shared.maxItems) ?? 2)
        limit.target = self
        limit.action = #selector(limitChanged)

        languages.addItems(withTitles: Lang.names)
        languages.selectItem(at: Lang.codes.firstIndex(of: Settings.shared.language) ?? 0)
        languages.target = self
        languages.action = #selector(languageChanged)

        clean = NSPopUpButton()
        clean.addItems(withTitles: Settings.cleanChoices.map { tr("clean.\($0 == 0 ? "off" : String($0))") })
        clean.selectItem(at: Settings.cleanChoices.firstIndex(of: Settings.shared.autoCleanHours) ?? 0)
        clean.target = self
        clean.action = #selector(cleanChanged)

        position = NSPopUpButton()
        position.addItems(withTitles: Settings.positionChoices.map { tr("pos.\($0)") })
        position.selectItem(at: Settings.positionChoices.firstIndex(of: Settings.shared.panelPosition) ?? 0)
        position.target = self
        position.action = #selector(positionChanged)

        let auto = NSButton(checkboxWithTitle: tr("set.auto"), target: self, action: #selector(autoChanged(_:)))
        auto.state = Settings.shared.autoPaste ? .on : .off
        sounds = NSPopUpButton()
        sounds.addItems(withTitles: [tr("set.sound.off")] + Settings.soundChoices)
        sounds.selectItem(at: (Settings.soundChoices.firstIndex(of: Settings.shared.soundName).map { $0 + 1 }) ?? 0)
        sounds.target = self
        sounds.action = #selector(soundChanged)
        let login = NSButton(checkboxWithTitle: tr("set.login"), target: self, action: #selector(loginChanged(_:)))
        login.state = Settings.shared.launchAtLogin ? .on : .off

        sharingMode = NSSegmentedControl(labels: ["Офлайн", "Принудительно", "Онлайн"], trackingMode: .selectOne, target: self, action: #selector(sharingModeChanged))
        sharingMode.selectedSegment = ["offline", "manual", "online"].firstIndex(of: Settings.shared.sharingMode) ?? 0
        shareClipboardBox = NSButton(checkboxWithTitle: "Буфер (текст и картинки)", target: self, action: #selector(shareClipboardChanged(_:)))
        shareClipboardBox.state = Settings.shared.shareClipboard ? .on : .off
        shareFilesBox = NSButton(checkboxWithTitle: "Файлы (файлы и папки)", target: self, action: #selector(shareFilesChanged(_:)))
        shareFilesBox.state = Settings.shared.shareFiles ? .on : .off
        let shareToggles = NSStackView(views: [shareClipboardBox, shareFilesBox])
        shareToggles.orientation = .horizontal
        shareToggles.spacing = 16
        let devices = NSButton(title: "Связанные устройства…", target: self, action: #selector(showSharing))

        let grid = NSGridView(views: [
            [NSTextField(labelWithString: tr("set.hotkey")), HotKeyRecorder()],
            [NSTextField(labelWithString: tr("set.limit")), limit],
            [NSTextField(labelWithString: tr("set.pos")), position],
            [NSTextField(labelWithString: tr("set.clean")), clean],
            [NSTextField(labelWithString: tr("set.lang")), languages],
            [NSGridCell.emptyContentView, auto],
            [NSTextField(labelWithString: tr("set.sound")), sounds],
            [NSGridCell.emptyContentView, login],
            [NSTextField(labelWithString: "Общий буфер"), sharingMode],
            [NSGridCell.emptyContentView, shareToggles],
            [NSGridCell.emptyContentView, devices],
            [NSGridCell.emptyContentView, NSButton(title: "Разрешения…", target: self, action: #selector(showPermissions))],
        ])
        grid.rowSpacing = 12
        grid.columnSpacing = 12
        grid.column(at: 0).xPlacement = .trailing
        grid.translatesAutoresizingMaskIntoConstraints = false
        let content = NSView()
        content.addSubview(grid)
        NSLayoutConstraint.activate([
            grid.centerXAnchor.constraint(equalTo: content.centerXAnchor),
            grid.centerYAnchor.constraint(equalTo: content.centerYAnchor),
        ])
        w.contentView = content
    }

    @objc private func sharingModeChanged() { Settings.shared.sharingMode = ["offline", "manual", "online"][max(0, sharingMode.selectedSegment)] }
    @objc private func shareClipboardChanged(_ sender: NSButton) { Settings.shared.shareClipboard = sender.state == .on }
    @objc private func shareFilesChanged(_ sender: NSButton) { Settings.shared.shareFiles = sender.state == .on }
    @objc private func showSharing() { onSharing?() }
    @objc private func showPermissions() { onPermissions?() }

    @objc private func limitChanged() {
        Settings.shared.maxItems = limits[limit.indexOfSelectedItem]
        ClipStore.shared.trim()
    }

    @objc private func positionChanged() {
        Settings.shared.panelPosition = Settings.positionChoices[position.indexOfSelectedItem]
    }

    @objc private func cleanChanged() {
        Settings.shared.autoCleanHours = Settings.cleanChoices[clean.indexOfSelectedItem]
        ClipStore.shared.purgeOld()
    }

    @objc private func autoChanged(_ sender: NSButton) {
        Settings.shared.autoPaste = sender.state == .on
        if sender.state == .on && !AXIsProcessTrusted() { Paster.requestAccessibility() }
    }

    @objc private func soundChanged() {
        let i = sounds.indexOfSelectedItem
        Settings.shared.soundName = i <= 0 ? "" : Settings.soundChoices[i - 1]
        ClipboardMonitor.play(Settings.shared.soundName)
    }

    @objc private func loginChanged(_ sender: NSButton) {
        Settings.shared.launchAtLogin = sender.state == .on
        sender.state = Settings.shared.launchAtLogin ? .on : .off
    }

    @objc private func languageChanged() {
        Settings.shared.language = Lang.codes[languages.indexOfSelectedItem]
        build()
    }

    func show() {
        build()
        NSApp.activate(ignoringOtherApps: true)
        window?.center()
        showWindow(nil)
    }
}
