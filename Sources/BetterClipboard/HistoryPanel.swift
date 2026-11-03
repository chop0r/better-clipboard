import AppKit

/// Floating window that takes keystrokes without activating this app, so the previous app keeps focus for pasting.
final class KeyPanel: NSPanel {
    var onCommand: ((String) -> Bool)?
    var onHide: (() -> Void)?

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        if flags == .command, let c = event.charactersIgnoringModifiers, onCommand?(c) == true { return true }
        return super.performKeyEquivalent(with: event)
    }

    override func resignKey() {
        super.resignKey()
        hide()
    }

    override func cancelOperation(_ sender: Any?) { hide() }

    func hide() {
        guard isVisible else { return }
        orderOut(nil)
        onHide?()
    }
}

final class SelectionRowView: NSTableRowView {
    override var isEmphasized: Bool {
        get { true }
        set {}
    }

    override func drawSelection(in dirtyRect: NSRect) {
        guard isSelected else { return }
        NSColor.controlAccentColor.setFill()
        NSBezierPath(roundedRect: bounds.insetBy(dx: 6, dy: 1), xRadius: 9, yRadius: 9).fill()
    }
}

final class ClipRow: NSTableCellView {
    static let id = NSUserInterfaceItemIdentifier("ClipRow")
    static let thumbs = NSCache<NSString, NSImage>()
    static let relative: RelativeDateTimeFormatter = {
        let f = RelativeDateTimeFormatter()
        f.unitsStyle = .short
        return f
    }()

    private let badge = NSTextField(labelWithString: "")
    private let icon = NSImageView()
    private let title = NSTextField(wrappingLabelWithString: "")
    private let sub = NSTextField(labelWithString: "")
    private let pin = NSImageView()
    private var iconW: NSLayoutConstraint!
    private var iconH: NSLayoutConstraint!

    init() {
        super.init(frame: .zero)
        identifier = ClipRow.id
        badge.font = .monospacedSystemFont(ofSize: 11, weight: .medium)
        badge.alignment = .center
        title.font = .systemFont(ofSize: 13)
        title.maximumNumberOfLines = 2
        title.lineBreakMode = .byTruncatingTail
        title.cell?.truncatesLastVisibleLine = true
        sub.font = .systemFont(ofSize: 11)
        sub.lineBreakMode = .byTruncatingTail
        icon.imageScaling = .scaleProportionallyUpOrDown
        icon.wantsLayer = true
        icon.layer?.cornerRadius = 6
        icon.layer?.masksToBounds = true
        pin.image = NSImage(systemSymbolName: "pin.fill", accessibilityDescription: nil)
        pin.imageScaling = .scaleProportionallyDown
        for v in [badge, icon, title, sub, pin] {
            v.translatesAutoresizingMaskIntoConstraints = false
            addSubview(v)
        }
        iconW = icon.widthAnchor.constraint(equalToConstant: 28)
        iconH = icon.heightAnchor.constraint(equalToConstant: 28)
        NSLayoutConstraint.activate([
            badge.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 12),
            badge.widthAnchor.constraint(equalToConstant: 30),
            badge.centerYAnchor.constraint(equalTo: centerYAnchor),
            icon.leadingAnchor.constraint(equalTo: badge.trailingAnchor, constant: 6),
            icon.centerYAnchor.constraint(equalTo: centerYAnchor),
            iconW, iconH,
            pin.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -14),
            pin.centerYAnchor.constraint(equalTo: centerYAnchor),
            pin.widthAnchor.constraint(equalToConstant: 12),
            title.leadingAnchor.constraint(equalTo: icon.trailingAnchor, constant: 10),
            title.trailingAnchor.constraint(equalTo: pin.leadingAnchor, constant: -8),
            title.bottomAnchor.constraint(equalTo: centerYAnchor, constant: 3),
            sub.leadingAnchor.constraint(equalTo: title.leadingAnchor),
            sub.trailingAnchor.constraint(equalTo: title.trailingAnchor),
            sub.topAnchor.constraint(equalTo: centerYAnchor, constant: 5),
        ])
    }

    required init?(coder: NSCoder) { fatalError() }

    override var backgroundStyle: NSView.BackgroundStyle {
        didSet {
            let on = backgroundStyle == .emphasized
            title.textColor = on ? .alternateSelectedControlTextColor : .labelColor
            sub.textColor = on ? NSColor.alternateSelectedControlTextColor.withAlphaComponent(0.8) : .secondaryLabelColor
            badge.textColor = on ? NSColor.alternateSelectedControlTextColor.withAlphaComponent(0.85) : .tertiaryLabelColor
            pin.contentTintColor = on ? .alternateSelectedControlTextColor : .secondaryLabelColor
        }
    }

    static func height(for item: ClipItem) -> CGFloat { item.kind == .image ? 76 : 54 }

    func configure(_ item: ClipItem, number: Int?) {
        badge.stringValue = number.map { "⌘\($0)" } ?? ""
        pin.isHidden = !item.pinned
        var detail: [String] = []
        icon.contentTintColor = nil
        var big = false
        switch item.kind {
        case .text:
            let t = (item.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            title.stringValue = String(t.prefix(240))
            let isLink = (t.hasPrefix("http://") || t.hasPrefix("https://")) && !t.contains(" ") && !t.contains("\n")
            icon.image = NSImage(systemSymbolName: isLink ? "link" : "text.alignleft", accessibilityDescription: nil)
            icon.contentTintColor = .secondaryLabelColor
        case .image:
            big = true
            title.stringValue = tr("row.image")
            if let w = item.width, let h = item.height { detail.append("\(w)×\(h)") }
            icon.image = Self.thumbnail(item)
        case .files:
            let paths = item.paths ?? []
            let names = paths.map { ($0 as NSString).lastPathComponent }
            title.stringValue = names.joined(separator: ", ")
            if paths.count > 1 { detail.append(String(format: tr("row.files"), paths.count)) }
            icon.image = paths.first.map { NSWorkspace.shared.icon(forFile: $0) }
        }
        if let app = item.app { detail.append(app) }
        detail.append(Self.relative.localizedString(for: item.date, relativeTo: Date()))
        sub.stringValue = detail.joined(separator: " · ")
        iconW.constant = big ? 88 : 28
        iconH.constant = big ? 60 : 28
        icon.layer?.borderWidth = big ? 0.5 : 0
        icon.layer?.borderColor = NSColor.separatorColor.cgColor
        title.maximumNumberOfLines = big ? 1 : 2
    }

    private static func thumbnail(_ item: ClipItem) -> NSImage? {
        let key = item.id.uuidString as NSString
        if let c = thumbs.object(forKey: key) { return c }
        guard let url = ClipStore.shared.imageURL(item), let src = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        let opts: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true,
                                     kCGImageSourceThumbnailMaxPixelSize: 360,
                                     kCGImageSourceCreateThumbnailWithTransform: true]
        guard let cg = CGImageSourceCreateThumbnailAtIndex(src, 0, opts as CFDictionary) else { return nil }
        let img = NSImage(cgImage: cg, size: .zero)
        thumbs.setObject(img, forKey: key)
        return img
    }
}

final class HistoryController: NSObject, NSTableViewDataSource, NSTableViewDelegate, NSSearchFieldDelegate, NSMenuDelegate {
    var onPick: ((ClipItem) -> Void)?
    var onEdit: ((ClipItem) -> Void)?
    private(set) var rows: [ClipItem] = []

    private let panel: KeyPanel
    private let table = NSTableView()
    private let search = NSSearchField()
    private let tabs = NSSegmentedControl(labels: ["", ""], trackingMode: .selectOne, target: nil, action: nil)
    private let empty = NSTextField(labelWithString: "")
    private let hint = NSTextField(wrappingLabelWithString: "")
    private let store = ClipStore.shared

    var isVisible: Bool { panel.isVisible }
    var panelContentView: NSView? { panel.contentView }

    override init() {
        panel = KeyPanel(contentRect: NSRect(x: 0, y: 0, width: 500, height: 580),
                         styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        super.init()
        build()
        store.onChange = { [weak self] in
            guard let self = self, self.panel.isVisible else { return }
            self.reload()
        }
    }

    private func build() {
        panel.isFloatingPanel = true
        panel.level = .popUpMenu
        panel.hasShadow = true
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.isReleasedWhenClosed = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.onCommand = { [weak self] in self?.command($0) ?? false }

        let effect = NSVisualEffectView()
        effect.material = .popover
        effect.blendingMode = .behindWindow
        effect.state = .active
        effect.wantsLayer = true
        effect.layer?.cornerRadius = 14
        effect.layer?.masksToBounds = true
        effect.layer?.borderWidth = 0.5
        effect.layer?.borderColor = NSColor.separatorColor.cgColor
        panel.contentView = effect

        tabs.target = self
        tabs.action = #selector(tabChanged)
        tabs.selectedSegment = 0
        search.delegate = self
        search.focusRingType = .none

        let col = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("c"))
        col.resizingMask = .autoresizingMask
        table.addTableColumn(col)
        table.headerView = nil
        table.backgroundColor = .clear
        table.intercellSpacing = NSSize(width: 0, height: 2)
        table.selectionHighlightStyle = .regular
        table.dataSource = self
        table.delegate = self
        table.target = self
        table.action = #selector(rowClicked)
        let menu = NSMenu()
        menu.delegate = self
        table.menu = menu

        let scroll = NSScrollView()
        scroll.documentView = table
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true

        empty.font = .systemFont(ofSize: 14)
        empty.textColor = .secondaryLabelColor
        hint.font = .systemFont(ofSize: 10)
        hint.textColor = .secondaryLabelColor
        hint.alignment = .center
        hint.maximumNumberOfLines = 2

        let top = NSStackView(views: [tabs, search])
        top.spacing = 8
        for v in [top, scroll, empty, hint] {
            v.translatesAutoresizingMaskIntoConstraints = false
            effect.addSubview(v)
        }
        NSLayoutConstraint.activate([
            top.topAnchor.constraint(equalTo: effect.topAnchor, constant: 12),
            top.leadingAnchor.constraint(equalTo: effect.leadingAnchor, constant: 12),
            top.trailingAnchor.constraint(equalTo: effect.trailingAnchor, constant: -12),
            tabs.widthAnchor.constraint(equalToConstant: 170),
            scroll.topAnchor.constraint(equalTo: top.bottomAnchor, constant: 8),
            scroll.leadingAnchor.constraint(equalTo: effect.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: effect.trailingAnchor),
            scroll.bottomAnchor.constraint(equalTo: hint.topAnchor, constant: -6),
            hint.leadingAnchor.constraint(equalTo: effect.leadingAnchor, constant: 12),
            hint.trailingAnchor.constraint(equalTo: effect.trailingAnchor, constant: -12),
            hint.bottomAnchor.constraint(equalTo: effect.bottomAnchor, constant: -8),
            empty.centerXAnchor.constraint(equalTo: scroll.centerXAnchor),
            empty.centerYAnchor.constraint(equalTo: scroll.centerYAnchor),
        ])
    }

    // MARK: showing

    func toggle() {
        if panel.isVisible { panel.hide() } else { show() }
    }

    func hide() { panel.hide() }

    func show() {
        store.purgeOld()
        tabs.setLabel(tr("panel.all"), forSegment: 0)
        tabs.setLabel(tr("panel.pinned"), forSegment: 1)
        tabs.selectedSegment = 0
        search.placeholderString = tr("panel.search")
        search.stringValue = ""
        hint.stringValue = tr("panel.hint")
        ClipRow.relative.locale = Locale(identifier: Settings.shared.language)
        reload()
        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { NSMouseInRect(mouse, $0.frame, false) } ?? NSScreen.main ?? NSScreen.screens[0]
        let vf = screen.visibleFrame
        let size = panel.frame.size
        panel.setFrameOrigin(NSPoint(x: vf.midX - size.width / 2, y: vf.midY - size.height / 2 + vf.height * 0.04))
        panel.makeKeyAndOrderFront(nil)
        panel.makeFirstResponder(search)
    }

    // MARK: data

    private func matches(_ it: ClipItem, _ q: String) -> Bool {
        if let a = it.app, a.lowercased().contains(q) { return true }
        switch it.kind {
        case .text: return (it.text ?? "").lowercased().contains(q)
        case .files: return (it.paths ?? []).contains { ($0 as NSString).lastPathComponent.lowercased().contains(q) }
        case .image: return tr("row.image").lowercased().contains(q) || "image screenshot".contains(q)
        }
    }

    private func reload(selecting id: UUID? = nil) {
        let q = search.stringValue.trimmingCharacters(in: .whitespaces).lowercased()
        let pinnedOnly = tabs.selectedSegment == 1
        let keep = id ?? (table.selectedRow >= 0 && table.selectedRow < rows.count ? rows[table.selectedRow].id : nil)
        rows = store.items.filter { (!pinnedOnly || $0.pinned) && (q.isEmpty || matches($0, q)) }
        table.reloadData()
        empty.stringValue = rows.isEmpty ? tr(store.items.isEmpty ? "panel.empty" : "panel.nomatch") : ""
        if !rows.isEmpty {
            let idx = keep.flatMap { k in rows.firstIndex { $0.id == k } } ?? 0
            table.selectRowIndexes([idx], byExtendingSelection: false)
            table.scrollRowToVisible(idx)
        }
    }

    func numberOfRows(in tableView: NSTableView) -> Int { rows.count }

    func tableView(_ tableView: NSTableView, heightOfRow row: Int) -> CGFloat { ClipRow.height(for: rows[row]) }

    func tableView(_ tableView: NSTableView, rowViewForRow row: Int) -> NSTableRowView? { SelectionRowView() }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let v = (tableView.makeView(withIdentifier: ClipRow.id, owner: nil) as? ClipRow) ?? ClipRow()
        v.configure(rows[row], number: row < 9 ? row + 1 : nil)
        return v
    }

    // MARK: actions

    private var selected: ClipItem? {
        let r = table.selectedRow
        return r >= 0 && r < rows.count ? rows[r] : nil
    }

    private func pick(_ item: ClipItem) {
        panel.hide()
        onPick?(item)
    }

    @objc private func rowClicked() {
        let r = table.clickedRow
        if r >= 0 && r < rows.count { pick(rows[r]) }
    }

    @objc private func tabChanged() { reload() }

    private func move(_ delta: Int) {
        guard !rows.isEmpty else { return }
        let r = max(0, min(rows.count - 1, table.selectedRow + delta))
        table.selectRowIndexes([r], byExtendingSelection: false)
        table.scrollRowToVisible(r)
    }

    /// ⌘-shortcuts inside the panel: ⌘1…⌘9 paste the Nth row, ⌘P pin, ⌘E edit image, ⌘⌫ delete.
    private func command(_ key: String) -> Bool {
        if let n = Int(key), (1...9).contains(n) {
            if n <= rows.count { pick(rows[n - 1]) }
            return true
        }
        switch key {
        case "p":
            if let it = selected {
                store.togglePin(it.id)
                reload(selecting: it.id)
            }
            return true
        case "e":
            if let it = selected, it.kind == .image {
                panel.hide()
                onEdit?(it)
            }
            return true
        case "\u{7f}":
            if let it = selected {
                let r = table.selectedRow
                store.remove(it.id)
                reload()
                if !rows.isEmpty {
                    let i = min(r, rows.count - 1)
                    table.selectRowIndexes([i], byExtendingSelection: false)
                }
            }
            return true
        default:
            return false
        }
    }

    // MARK: search field

    func controlTextDidChange(_ obj: Notification) { reload() }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy sel: Selector) -> Bool {
        switch sel {
        case #selector(NSResponder.moveDown(_:)): move(1)
        case #selector(NSResponder.moveUp(_:)): move(-1)
        case #selector(NSResponder.insertNewline(_:)):
            if let it = selected { pick(it) }
        case #selector(NSResponder.cancelOperation(_:)): panel.hide()
        default: return false
        }
        return true
    }

    // MARK: context menu

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        let r = table.clickedRow
        guard r >= 0 && r < rows.count else { return }
        let it = rows[r]
        func add(_ title: String, _ action: Selector) {
            let m = NSMenuItem(title: title, action: action, keyEquivalent: "")
            m.target = self
            m.tag = r
            menu.addItem(m)
        }
        add(tr("ctx.paste"), #selector(ctxPaste(_:)))
        add(tr(it.pinned ? "ctx.unpin" : "ctx.pin"), #selector(ctxPin(_:)))
        if it.kind == .image { add(tr("ctx.edit"), #selector(ctxEdit(_:))) }
        menu.addItem(.separator())
        add(tr("ctx.delete"), #selector(ctxDelete(_:)))
    }

    @objc private func ctxPaste(_ m: NSMenuItem) { if m.tag < rows.count { pick(rows[m.tag]) } }

    @objc private func ctxPin(_ m: NSMenuItem) {
        guard m.tag < rows.count else { return }
        store.togglePin(rows[m.tag].id)
        reload()
    }

    @objc private func ctxEdit(_ m: NSMenuItem) {
        guard m.tag < rows.count else { return }
        panel.hide()
        onEdit?(rows[m.tag])
    }

    @objc private func ctxDelete(_ m: NSMenuItem) {
        guard m.tag < rows.count else { return }
        store.remove(rows[m.tag].id)
        reload()
    }
}

extension HistoryController {
    /// Renders the panel into a PNG (the translucent background is replaced by a solid one). Used for README screenshots.
    func renderSnapshot(to path: String) {
        guard let view = panelContentView else { return }
        view.layoutSubtreeIfNeeded()
        let holder = NSView(frame: view.bounds)
        holder.wantsLayer = true
        holder.layer?.backgroundColor = NSColor.windowBackgroundColor.cgColor
        holder.layer?.cornerRadius = 14
        let rep = holder.bitmapImageRepForCachingDisplay(in: holder.bounds)!
        holder.cacheDisplay(in: holder.bounds, to: rep)
        view.cacheDisplay(in: view.bounds, to: rep)
        if let data = rep.representation(using: .png, properties: [:]) { try? data.write(to: URL(fileURLWithPath: path)) }
    }
}
