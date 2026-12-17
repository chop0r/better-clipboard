import AppKit

/// Floating window that takes keystrokes without activating this app, so the previous app keeps focus for pasting.
final class KeyPanel: NSPanel {
    var onCommand: ((String) -> Bool)?
    var onHide: (() -> Void)?
    var trackingSourceMenu = false

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        if flags == .command, let c = event.charactersIgnoringModifiers, onCommand?(c) == true { return true }
        return super.performKeyEquivalent(with: event)
    }

    override func resignKey() {
        super.resignKey()
        if !trackingSourceMenu { hide() }
    }

    override func cancelOperation(_ sender: Any?) { hide() }

    func hide() {
        guard isVisible else { return }
        orderOut(nil)
        onHide?()
    }
}

private final class SourceMenuTracker: NSObject, NSMenuDelegate {
    weak var panel: KeyPanel?
    func menuWillOpen(_ menu: NSMenu) { panel?.trackingSourceMenu = true }
    func menuDidClose(_ menu: NSMenu) {
        panel?.trackingSourceMenu = false
        if panel?.isVisible == true { panel?.makeKey() }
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
    private let editButton = NSButton()
    var onEdit: (() -> Void)?
    private var number: Int?
    private var held = false
    private var emphasized = false
    private var iconW: NSLayoutConstraint!
    private var iconH: NSLayoutConstraint!

    init() {
        super.init(frame: .zero)
        identifier = ClipRow.id
        badge.alignment = .center
        badge.wantsLayer = true
        badge.layer?.cornerRadius = 8
        title.font = .systemFont(ofSize: 13)
        title.maximumNumberOfLines = 2
        title.lineBreakMode = .byWordWrapping
        title.cell?.truncatesLastVisibleLine = true
        sub.font = .systemFont(ofSize: 11)
        sub.lineBreakMode = .byTruncatingTail
        icon.imageScaling = .scaleProportionallyUpOrDown
        icon.wantsLayer = true
        icon.layer?.cornerRadius = 6
        icon.layer?.masksToBounds = true
        pin.image = NSImage(systemSymbolName: "pin.fill", accessibilityDescription: nil)
        pin.imageScaling = .scaleProportionallyDown
        editButton.image = NSImage(systemSymbolName: "square.and.pencil", accessibilityDescription: nil)
        editButton.isBordered = false
        editButton.imageScaling = .scaleProportionallyDown
        editButton.target = self
        editButton.action = #selector(editTapped)
        for v in [badge, icon, title, sub, pin, editButton] {
            v.translatesAutoresizingMaskIntoConstraints = false
            addSubview(v)
        }
        iconW = icon.widthAnchor.constraint(equalToConstant: 28)
        iconH = icon.heightAnchor.constraint(equalToConstant: 28)
        NSLayoutConstraint.activate([
            badge.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 10),
            badge.widthAnchor.constraint(equalToConstant: 44),
            badge.heightAnchor.constraint(equalToConstant: 28),
            badge.centerYAnchor.constraint(equalTo: centerYAnchor),
            icon.leadingAnchor.constraint(equalTo: badge.trailingAnchor, constant: 6),
            icon.centerYAnchor.constraint(equalTo: centerYAnchor),
            iconW, iconH,
            pin.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -14),
            pin.topAnchor.constraint(equalTo: topAnchor, constant: 8),
            pin.widthAnchor.constraint(equalToConstant: 12),
            editButton.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -12),
            editButton.centerYAnchor.constraint(equalTo: centerYAnchor, constant: 8),
            editButton.widthAnchor.constraint(equalToConstant: 26),
            editButton.heightAnchor.constraint(equalToConstant: 26),
            title.leadingAnchor.constraint(equalTo: icon.trailingAnchor, constant: 10),
            title.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -44),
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
            emphasized = on
            title.textColor = on ? .alternateSelectedControlTextColor : .labelColor
            sub.textColor = on ? NSColor.alternateSelectedControlTextColor.withAlphaComponent(0.8) : .secondaryLabelColor
            pin.contentTintColor = on ? .alternateSelectedControlTextColor : .secondaryLabelColor
            editButton.contentTintColor = on ? .alternateSelectedControlTextColor : .controlAccentColor
            refreshBadge()
        }
    }

    @objc private func editTapped() { onEdit?() }

    /// While ⌘ is held the number lights up as "⌘N" in a large accent pill; otherwise it is a dim "N".
    func setHeld(_ h: Bool) {
        held = h
        refreshBadge()
    }

    private func refreshBadge() {
        guard let n = number else {
            badge.stringValue = ""
            badge.layer?.backgroundColor = nil
            return
        }
        let light = NSColor.alternateSelectedControlTextColor
        if held {
            badge.stringValue = "⌘\(n)"
            badge.font = .monospacedSystemFont(ofSize: 17, weight: .bold)
            badge.textColor = emphasized ? light : .controlAccentColor
            badge.layer?.backgroundColor = (emphasized ? NSColor.white.withAlphaComponent(0.28)
                                                       : NSColor.controlAccentColor.withAlphaComponent(0.16)).cgColor
        } else {
            badge.stringValue = "\(n)"
            badge.font = .monospacedSystemFont(ofSize: 13, weight: .medium)
            badge.textColor = emphasized ? light.withAlphaComponent(0.75) : .tertiaryLabelColor
            badge.layer?.backgroundColor = nil
        }
    }

    static func height(for item: ClipItem) -> CGFloat { item.kind == .image ? 76 : 54 }

    func configure(_ item: ClipItem, number: Int?, held: Bool) {
        self.number = number
        self.held = held
        editButton.isHidden = item.kind != .image
        editButton.toolTip = tr("ctx.edit")
        refreshBadge()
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
        if let origin = item.sourceDevice ?? item.app { detail.append(origin) }
        detail.append(Self.relative.localizedString(for: item.date, relativeTo: Date()))
        sub.stringValue = detail.joined(separator: " · ")
        iconW.constant = big ? 88 : 28
        iconH.constant = big ? 60 : 28
        icon.layer?.borderWidth = big ? 0.5 : 0
        icon.layer?.borderColor = NSColor.separatorColor.cgColor
        title.maximumNumberOfLines = big ? 1 : 2
    }

    static func thumbnail(_ item: ClipItem) -> NSImage? {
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

final class HistoryController: NSObject, NSTableViewDataSource, NSTableViewDelegate, NSSearchFieldDelegate, NSMenuDelegate, NSCollectionViewDataSource, NSCollectionViewDelegate {
    var onPick: ((ClipItem) -> Void)?
    var onEdit: ((ClipItem) -> Void)?
    var sendTargets: ((ClipItem) -> [SharingDestination])?
    var onSend: ((ClipItem, String) -> Void)?
    var onSettings: (() -> Void)?
    private(set) var rows: [ClipItem] = []

    private let panel: KeyPanel
    private let table = NSTableView()
    private let collection = NSCollectionView()
    private let listScroll = NSScrollView()
    private let stripScroll = HorizontalScrollView()
    private let collectionMenu = NSMenu()
    private var stripMode = false

    private let search = NSSearchField()
    private let sources = NSPopUpButton()
    private let sourceMenuTracker = SourceMenuTracker()
    private let tabs = NSSegmentedControl(labels: ["", ""], trackingMode: .selectOne, target: nil, action: nil)
    private let empty = NSTextField(labelWithString: "")
    private let hint = NSTextField(wrappingLabelWithString: "")
    private let settingsButton = NSButton()
    private let store = ClipStore.shared
    private var commandHeld = false
    private var flagsMonitor: Any?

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
        panel.onHide = { [weak self] in self?.stopFlagsMonitor() }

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

        let scroll = listScroll
        scroll.documentView = table
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true

        let layout = NSCollectionViewFlowLayout()
        layout.scrollDirection = .horizontal
        layout.itemSize = NSSize(width: 200, height: 170)
        layout.minimumInteritemSpacing = 8
        layout.minimumLineSpacing = 8
        layout.sectionInset = NSEdgeInsets(top: 2, left: 12, bottom: 2, right: 12)
        collection.collectionViewLayout = layout
        collection.isSelectable = true
        collection.allowsMultipleSelection = false
        collection.backgroundColors = [.clear]
        collection.dataSource = self
        collection.delegate = self
        collection.register(ClipCard.self, forItemWithIdentifier: ClipCard.id)
        collectionMenu.delegate = self
        collection.menu = collectionMenu
        stripScroll.documentView = collection
        stripScroll.drawsBackground = false
        stripScroll.hasHorizontalScroller = true
        stripScroll.hasVerticalScroller = false
        stripScroll.autohidesScrollers = true
        stripScroll.isHidden = true

        empty.font = .systemFont(ofSize: 14)
        empty.textColor = .secondaryLabelColor
        hint.font = .systemFont(ofSize: 10)
        hint.textColor = .secondaryLabelColor
        hint.alignment = .center
        hint.maximumNumberOfLines = 3
        settingsButton.image = NSImage(systemSymbolName: "gearshape", accessibilityDescription: tr("menu.settings"))
        settingsButton.bezelStyle = .regularSquare
        settingsButton.isBordered = false
        settingsButton.imagePosition = .imageOnly
        settingsButton.imageScaling = .scaleProportionallyDown
        settingsButton.contentTintColor = .secondaryLabelColor
        settingsButton.target = self
        settingsButton.action = #selector(openSettingsTapped)

        sources.target = self
        sourceMenuTracker.panel = panel
        sources.menu?.delegate = sourceMenuTracker
        sources.action = #selector(tabChanged)
        sources.addItem(withTitle: tr("lan.allSources"))
        sources.lineBreakMode = .byTruncatingTail
        sources.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        sources.setAccessibilityLabel(tr("lan.allSources"))
        sources.isHidden = true
        let primary = NSStackView(views: [tabs, search])
        primary.spacing = 8
        primary.alignment = .centerY
        primary.setContentHuggingPriority(.defaultLow, for: .horizontal)
        search.setContentHuggingPriority(.defaultLow, for: .horizontal)
        let top = NSStackView()
        top.addArrangedSubview(primary)
        top.addArrangedSubview(sources)
        top.orientation = .vertical
        top.alignment = .leading
        top.spacing = 8
        for v in [top, scroll, stripScroll, empty, hint, settingsButton] {
            v.translatesAutoresizingMaskIntoConstraints = false
            effect.addSubview(v)
        }

        NSLayoutConstraint.activate([
            search.widthAnchor.constraint(greaterThanOrEqualToConstant: 96),
            primary.widthAnchor.constraint(equalTo: top.widthAnchor),
            sources.widthAnchor.constraint(equalTo: top.widthAnchor),
            stripScroll.topAnchor.constraint(equalTo: scroll.topAnchor),
            stripScroll.leadingAnchor.constraint(equalTo: scroll.leadingAnchor),
            stripScroll.trailingAnchor.constraint(equalTo: scroll.trailingAnchor),
            stripScroll.bottomAnchor.constraint(equalTo: scroll.bottomAnchor),
            top.topAnchor.constraint(equalTo: effect.topAnchor, constant: 12),
            top.leadingAnchor.constraint(equalTo: effect.leadingAnchor, constant: 12),
            top.trailingAnchor.constraint(equalTo: effect.trailingAnchor, constant: -12),
            tabs.widthAnchor.constraint(equalToConstant: 150),
            scroll.topAnchor.constraint(equalTo: top.bottomAnchor, constant: 8),
            scroll.leadingAnchor.constraint(equalTo: effect.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: effect.trailingAnchor),
            scroll.bottomAnchor.constraint(equalTo: hint.topAnchor, constant: -6),
            hint.leadingAnchor.constraint(equalTo: effect.leadingAnchor, constant: 12),
            hint.trailingAnchor.constraint(equalTo: settingsButton.leadingAnchor, constant: -6),
            hint.bottomAnchor.constraint(equalTo: effect.bottomAnchor, constant: -8),
            settingsButton.trailingAnchor.constraint(equalTo: effect.trailingAnchor, constant: -10),
            settingsButton.centerYAnchor.constraint(equalTo: hint.centerYAnchor),
            settingsButton.widthAnchor.constraint(equalToConstant: 22),
            settingsButton.heightAnchor.constraint(equalToConstant: 22),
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
        hint.stringValue = tr(Settings.shared.autoPaste && AXIsProcessTrusted() ? "panel.hint" : "panel.hint.copy")
        settingsButton.toolTip = tr("menu.settings")
        ClipRow.relative.locale = Locale(identifier: Settings.shared.language)
        stripMode = Settings.shared.panelPosition == "bottom"
        listScroll.isHidden = stripMode
        stripScroll.isHidden = !stripMode

        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { NSMouseInRect(mouse, $0.frame, false) } ?? NSScreen.main ?? NSScreen.screens[0]
        panel.setFrame(dockedFrame(on: screen.visibleFrame), display: true)
        panel.contentView?.layoutSubtreeIfNeeded()
        reload(preservingSelection: false)
        startFlagsMonitor()
        panel.makeKeyAndOrderFront(nil)
        panel.makeFirstResponder(search)
    }

    /// A narrow column along the right or left edge (default right), or a strip of cards along the bottom edge.
    private func dockedFrame(on vf: NSRect) -> NSRect {
        let margin: CGFloat = 10
        var h = vf.height - margin * 2
        if let demo = ProcessInfo.processInfo.environment["BC_DEMO_H"], let v = Double(demo) { h = CGFloat(v) }
        switch Settings.shared.panelPosition {
        case "left":
            return NSRect(x: vf.minX + margin, y: vf.minY + margin, width: 340, height: h)
        case "bottom":
            return NSRect(x: vf.minX + margin, y: vf.minY + margin, width: vf.width - margin * 2, height: store.items.contains(where: { $0.sourceDevice != nil }) ? 296 : 264)
        default:
            return NSRect(x: vf.maxX - 340 - margin, y: vf.minY + margin, width: 340, height: h)
        }
    }

    // MARK: ⌘ held

    private func startFlagsMonitor() {
        stopFlagsMonitor()
        setHeld(NSEvent.modifierFlags.contains(.command) || ProcessInfo.processInfo.environment["BC_DEMO_CMD"] != nil)
        flagsMonitor = NSEvent.addLocalMonitorForEvents(matching: .flagsChanged) { [weak self] e in
            self?.setHeld(e.modifierFlags.contains(.command))
            return e
        }
    }

    private func stopFlagsMonitor() {
        if let m = flagsMonitor { NSEvent.removeMonitor(m) }
        flagsMonitor = nil
    }

    private func setHeld(_ h: Bool) {
        commandHeld = h
        table.enumerateAvailableRowViews { rowView, _ in
            (rowView.view(atColumn: 0) as? ClipRow)?.setHeld(h)
        }
        collection.visibleItems().forEach { ($0 as? ClipCard)?.setHeld(h) }
    }

    // MARK: data

    private func matches(_ it: ClipItem, _ q: String) -> Bool {
        if let a = it.app, a.lowercased().contains(q) { return true }
        if let source = it.sourceDevice, source.lowercased().contains(q) { return true }
        switch it.kind {
        case .text: return (it.text ?? "").lowercased().contains(q)
        case .files: return (it.paths ?? []).contains { ($0 as NSString).lastPathComponent.lowercased().contains(q) }
        case .image: return tr("row.image").lowercased().contains(q) || "image screenshot".contains(q)
        }
    }

    private func reload(selecting id: UUID? = nil, preservingSelection: Bool = true) {
        let previousSource = sources.selectedItem?.representedObject as? String
        let names = Set(store.items.compactMap(\.sourceDevice)).sorted()
        sources.removeAllItems()
        sources.addItem(withTitle: tr("lan.allSources"))
        for name in names {
            sources.addItem(withTitle: name)
            sources.lastItem?.representedObject = name
        }
        if let previousSource, let index = names.firstIndex(of: previousSource) {
            sources.selectItem(at: index + 1)
        }
        sources.isHidden = names.isEmpty
        let source = sources.selectedItem?.representedObject as? String
        let q = search.stringValue.trimmingCharacters(in: .whitespaces).lowercased()
        let pinnedOnly = tabs.selectedSegment == 1
        let cur = selectedIndex
        // Reopening starts at the newest copy; updates within an open panel keep the selection.
        let keep = id ?? (preservingSelection && cur >= 0 && cur < rows.count ? rows[cur].id : nil)
        rows = store.items.filter { (!pinnedOnly || $0.pinned) && (source == nil || $0.sourceDevice == source) && (q.isEmpty || matches($0, q)) }
        if stripMode { collection.reloadData() } else { table.reloadData() }
        empty.stringValue = rows.isEmpty ? tr(store.items.isEmpty ? "panel.empty" : "panel.nomatch") : ""
        if !rows.isEmpty {
            let idx = keep.flatMap { k in rows.firstIndex { $0.id == k } } ?? 0
            select(idx)
        }
    }

    private var selectedIndex: Int {
        stripMode ? (collection.selectionIndexPaths.first?.item ?? -1) : table.selectedRow
    }

    private func select(_ i: Int) {
        if stripMode {
            let ip = IndexPath(item: i, section: 0)
            collection.selectionIndexPaths = [ip]
            collection.scrollToItems(at: [ip], scrollPosition: .nearestHorizontalEdge)
        } else {
            table.selectRowIndexes([i], byExtendingSelection: false)
            table.scrollRowToVisible(i)
        }
    }

    // MARK: strip (bottom position)

    func collectionView(_ collectionView: NSCollectionView, numberOfItemsInSection section: Int) -> Int { rows.count }

    func collectionView(_ collectionView: NSCollectionView, itemForRepresentedObjectAt indexPath: IndexPath) -> NSCollectionViewItem {
        let card = collectionView.makeItem(withIdentifier: ClipCard.id, for: indexPath) as! ClipCard
        let item = rows[indexPath.item]
        card.configure(item, number: indexPath.item < 9 ? indexPath.item + 1 : nil, held: commandHeld)
        card.onEdit = { [weak self] in self?.edit(item) }
        return card
    }

    func collectionView(_ collectionView: NSCollectionView, didSelectItemsAt indexPaths: Set<IndexPath>) {
        if let i = indexPaths.first?.item, i < rows.count { pick(rows[i]) }
    }

    // MARK: table

    func numberOfRows(in tableView: NSTableView) -> Int { rows.count }

    func tableView(_ tableView: NSTableView, heightOfRow row: Int) -> CGFloat { ClipRow.height(for: rows[row]) }

    func tableView(_ tableView: NSTableView, rowViewForRow row: Int) -> NSTableRowView? { SelectionRowView() }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let v = (tableView.makeView(withIdentifier: ClipRow.id, owner: nil) as? ClipRow) ?? ClipRow()
        let item = rows[row]
        v.configure(item, number: row < 9 ? row + 1 : nil, held: commandHeld)
        v.onEdit = { [weak self] in self?.edit(item) }
        return v
    }

    // MARK: actions

    private var selected: ClipItem? {
        let r = selectedIndex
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

    private func edit(_ item: ClipItem) {
        panel.hide()
        onEdit?(item)
    }

    @objc private func tabChanged() { reload() }
    @objc private func openSettingsTapped() {
        hide()
        onSettings?()
    }

    private func move(_ delta: Int) {
        guard !rows.isEmpty else { return }
        select(max(0, min(rows.count - 1, selectedIndex + delta)))
    }

    /// ⌘-shortcuts inside the panel: ⌘1…⌘9 paste the Nth row, ⌘P pin, ⌘⌫ delete.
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
        case "\u{7f}":
            if let it = selected {
                let r = selectedIndex
                store.remove(it.id)
                reload()
                if !rows.isEmpty { select(min(r, rows.count - 1)) }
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
        case #selector(NSResponder.moveRight(_:)):
            guard stripMode, search.stringValue.isEmpty else { return false }
            move(1)
        case #selector(NSResponder.moveLeft(_:)):
            guard stripMode, search.stringValue.isEmpty else { return false }
            move(-1)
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
        var r = -1
        if menu === collectionMenu {
            if let e = NSApp.currentEvent {
                r = collection.indexPathForItem(at: collection.convert(e.locationInWindow, from: nil))?.item ?? -1
            }
        } else {
            r = table.clickedRow
        }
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
        let canSendItem = it.kind == .files ? Settings.shared.shareFiles : Settings.shared.shareClipboard
        if Settings.shared.sharingMode != "offline", canSendItem {
            let sendMenu = NSMenu()
            let targets = sendTargets?(it) ?? []
            sendMenu.autoenablesItems = false
            for target in targets {
                let destination = NSMenuItem(title: target.name, action: #selector(ctxSend(_:)), keyEquivalent: "")
                destination.target = self; destination.tag = r; destination.representedObject = target.id
                sendMenu.addItem(destination)
            }
            if targets.isEmpty {
                let empty = NSMenuItem(title: tr("lan.noDevice"), action: nil, keyEquivalent: "")
                empty.isEnabled = false; sendMenu.addItem(empty)
            }
            let entry = NSMenuItem(title: tr("lan.sendTo"), action: nil, keyEquivalent: "")
            entry.submenu = sendMenu
            menu.addItem(entry)
        }
        menu.addItem(.separator())
        add(tr("ctx.delete"), #selector(ctxDelete(_:)))
    }

    @objc private func ctxPaste(_ m: NSMenuItem) { if m.tag < rows.count { pick(rows[m.tag]) } }

    @objc private func ctxSend(_ m: NSMenuItem) {
        guard m.tag >= 0, m.tag < rows.count else { return }
        guard let id = m.representedObject as? String else { return }
        onSend?(rows[m.tag], id)
    }

    @objc private func ctxPin(_ m: NSMenuItem) {
        guard m.tag < rows.count else { return }
        store.togglePin(rows[m.tag].id)
        reload()
    }

    @objc private func ctxEdit(_ m: NSMenuItem) {
        guard m.tag < rows.count else { return }
        edit(rows[m.tag])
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
        search.stringValue = ""
        reload()
        search.currentEditor()?.selectedRange = NSRange(location: 0, length: 0)
        panel.makeFirstResponder(nil)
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
