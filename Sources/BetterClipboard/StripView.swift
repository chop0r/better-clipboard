import AppKit

/// Scroll view for the bottom strip: a vertical mouse wheel scrolls it sideways.
final class HorizontalScrollView: NSScrollView {
    override func scrollWheel(with e: NSEvent) {
        guard abs(e.scrollingDeltaY) > abs(e.scrollingDeltaX), let doc = documentView else {
            super.scrollWheel(with: e)
            return
        }
        let step = e.scrollingDeltaY * (e.hasPreciseScrollingDeltas ? 1 : 12)
        var o = contentView.bounds.origin
        o.x = max(0, min(doc.frame.width - contentView.bounds.width, o.x - step))
        contentView.scroll(to: o)
        reflectScrolledClipView(contentView)
    }
}

/// One card of the bottom strip, laid out by hand in a top-left coordinate system.
final class CardView: NSView {
    let badge = NSTextField(labelWithString: "")
    let preview = NSImageView()
    let text = NSTextField(wrappingLabelWithString: "")
    let footer = NSTextField(labelWithString: "")
    let pin = NSImageView()
    let editButton = NSButton()
    var kind: ClipKind = .text

    override var isFlipped: Bool { true }

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.cornerRadius = 12
        badge.alignment = .center
        badge.wantsLayer = true
        badge.layer?.cornerRadius = 8
        text.font = .systemFont(ofSize: 12)
        text.maximumNumberOfLines = 6
        text.lineBreakMode = .byWordWrapping
        text.cell?.truncatesLastVisibleLine = true
        footer.font = .systemFont(ofSize: 10)
        footer.textColor = .secondaryLabelColor
        footer.lineBreakMode = .byTruncatingTail
        preview.imageScaling = .scaleProportionallyUpOrDown
        preview.wantsLayer = true
        preview.layer?.cornerRadius = 6
        preview.layer?.masksToBounds = true
        pin.image = NSImage(systemSymbolName: "pin.fill", accessibilityDescription: nil)
        pin.contentTintColor = .secondaryLabelColor
        editButton.image = NSImage(systemSymbolName: "square.and.pencil", accessibilityDescription: nil)
        editButton.isBordered = false
        editButton.imageScaling = .scaleProportionallyDown
        editButton.contentTintColor = .controlAccentColor
        for v in [preview, text, badge, footer, pin, editButton] { addSubview(v) }
    }

    required init?(coder: NSCoder) { fatalError() }

    override func layout() {
        super.layout()
        let w = bounds.width, h = bounds.height
        badge.frame = NSRect(x: 8, y: 8, width: 46, height: 26)
        pin.frame = NSRect(x: w - 26, y: 12, width: 14, height: 14)
        footer.frame = NSRect(x: 10, y: h - 24, width: w - 20 - (kind == .image ? 30 : 0), height: 16)
        editButton.frame = NSRect(x: w - 34, y: h - 32, width: 26, height: 26)
        let content = NSRect(x: 8, y: 40, width: w - 16, height: h - 40 - 30)
        switch kind {
        case .image:
            preview.frame = content
        case .files:
            preview.frame = NSRect(x: 10, y: 40, width: 40, height: 40)
            text.frame = NSRect(x: 10, y: 86, width: w - 20, height: 36)
        case .text:
            text.frame = NSRect(x: 10, y: 40, width: w - 20, height: content.height)
        }
    }
}

final class ClipCard: NSCollectionViewItem {
    static let id = NSUserInterfaceItemIdentifier("ClipCard")
    var onEdit: (() -> Void)?
    private let card = CardView()
    private var number: Int?
    private var held = false

    override func loadView() {
        view = card
        card.editButton.target = self
        card.editButton.action = #selector(editTapped)
    }

    override var isSelected: Bool {
        didSet { applySelection() }
    }

    @objc private func editTapped() { onEdit?() }

    private func applySelection() {
        card.layer?.backgroundColor = (isSelected ? NSColor.controlAccentColor.withAlphaComponent(0.20)
                                                  : NSColor.labelColor.withAlphaComponent(0.07)).cgColor
        card.layer?.borderWidth = isSelected ? 2.5 : 0.5
        card.layer?.borderColor = (isSelected ? NSColor.controlAccentColor : NSColor.separatorColor).cgColor
    }

    func setHeld(_ h: Bool) {
        held = h
        refreshBadge()
    }

    private func refreshBadge() {
        let b = card.badge
        guard let n = number else {
            b.stringValue = ""
            b.layer?.backgroundColor = nil
            return
        }
        if held {
            b.stringValue = "⌘\(n)"
            b.font = .monospacedSystemFont(ofSize: 17, weight: .bold)
            b.textColor = .controlAccentColor
            b.layer?.backgroundColor = NSColor.controlAccentColor.withAlphaComponent(0.18).cgColor
        } else {
            b.stringValue = "\(n)"
            b.font = .monospacedSystemFont(ofSize: 13, weight: .medium)
            b.textColor = .tertiaryLabelColor
            b.layer?.backgroundColor = nil
        }
    }

    func configure(_ item: ClipItem, number: Int?, held: Bool) {
        _ = view
        self.number = number
        self.held = held
        refreshBadge()
        card.kind = item.kind
        card.pin.isHidden = !item.pinned
        card.editButton.isHidden = item.kind != .image
        card.editButton.toolTip = tr("ctx.edit")
        card.preview.isHidden = item.kind == .text
        card.text.isHidden = item.kind == .image
        switch item.kind {
        case .text:
            card.text.stringValue = String((item.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines).prefix(300))
        case .image:
            card.preview.image = ClipRow.thumbnail(item)
        case .files:
            let paths = item.paths ?? []
            card.text.stringValue = paths.map { ($0 as NSString).lastPathComponent }.joined(separator: ", ")
            card.preview.image = paths.first.map { NSWorkspace.shared.icon(forFile: $0) }
        }
        var detail: [String] = []
        if let origin = item.sourceDevice ?? item.app { detail.append(origin) }
        detail.append(ClipRow.relative.localizedString(for: item.date, relativeTo: Date()))
        card.footer.stringValue = detail.joined(separator: " · ")
        card.needsLayout = true
        applySelection()
    }
}
