import AppKit
import CryptoKit

enum ClipKind: String, Codable { case text, image, files }

struct ClipItem: Codable {
    var id = UUID()
    var kind: ClipKind
    var text: String?
    var imageFile: String?
    var paths: [String]?
    var hash: String
    var date: Date
    var pinned = false
    var app: String?
    var sourceDevice: String?
    var width: Int?
    var height: Int?
}

func sha(_ data: Data) -> String {
    SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
}

/// Clipboard history, newest first. Text and file lists live in history.json, images are PNG files next to it.
final class ClipStore {
    static let shared = ClipStore()
    private(set) var items: [ClipItem] = []
    var onChange: (() -> Void)?
    let dir: URL
    private let imagesDir: URL
    private var saveWork: DispatchWorkItem?

    init() {
        let base: URL
        if let custom = ProcessInfo.processInfo.environment["BC_DATA_DIR"] {
            base = URL(fileURLWithPath: custom, isDirectory: true)
        } else {
            base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
                .appendingPathComponent("Better Clipboard", isDirectory: true)
        }
        dir = base
        imagesDir = base.appendingPathComponent("images", isDirectory: true)
        try? FileManager.default.createDirectory(at: imagesDir, withIntermediateDirectories: true)
        load()
    }

    private var file: URL { dir.appendingPathComponent("history.json") }

    private func load() {
        guard let data = try? Data(contentsOf: file) else { return }
        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .iso8601
        items = (try? dec.decode([ClipItem].self, from: data)) ?? []
    }

    private func scheduleSave() {
        saveWork?.cancel()
        let w = DispatchWorkItem { [weak self] in self?.saveNow() }
        saveWork = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4, execute: w)
    }

    func saveNow() {
        let enc = JSONEncoder()
        enc.dateEncodingStrategy = .iso8601
        if let data = try? enc.encode(items) { try? data.write(to: file, options: .atomic) }
    }

    private func changed() {
        scheduleSave()
        onChange?()
    }

    func imageURL(_ item: ClipItem) -> URL? {
        item.imageFile.map { imagesDir.appendingPathComponent($0) }
    }

    func contains(hash: String) -> Bool { items.contains { $0.hash == hash } }

    func storedImageFile(hash: String) -> String? {
        guard let item = items.first(where: { $0.hash == hash }), let file = item.imageFile,
              FileManager.default.fileExists(atPath: imagesDir.appendingPathComponent(file).path) else { return nil }
        return file
    }

    func writeImage(_ png: Data) -> String? {
        let name = UUID().uuidString + ".png"
        do {
            try png.write(to: imagesDir.appendingPathComponent(name))
            return name
        } catch {
            return nil
        }
    }

    /// Adds an item, or lifts an identical one to the top.
    func add(_ new: ClipItem) {
        if let i = items.firstIndex(where: { $0.hash == new.hash }) {
            var it = items.remove(at: i)
            it.date = Date()
            if let app = new.app { it.app = app }
            // A later local copy must not erase the origin of a received item.
            if let source = new.sourceDevice { it.sourceDevice = source }
            if let file = new.imageFile {
                let oldExists = it.imageFile.map { FileManager.default.fileExists(atPath: imagesDir.appendingPathComponent($0).path) } ?? false
                if !oldExists {
                    it.imageFile = file
                    it.width = new.width ?? it.width; it.height = new.height ?? it.height
                } else if file != it.imageFile {
                    try? FileManager.default.removeItem(at: imagesDir.appendingPathComponent(file))
                }
            }
            items.insert(it, at: 0)
        } else {
            items.insert(new, at: 0)
        }
        trim()
        changed()
    }

    func touch(_ id: UUID) {
        guard let i = items.firstIndex(where: { $0.id == id }) else { return }
        var it = items.remove(at: i)
        it.date = Date()
        items.insert(it, at: 0)
        changed()
    }

    func togglePin(_ id: UUID) {
        guard let i = items.firstIndex(where: { $0.id == id }) else { return }
        items[i].pinned.toggle()
        trim()
        changed()
    }

    func remove(_ id: UUID) {
        guard let i = items.firstIndex(where: { $0.id == id }) else { return }
        deleteFiles(items.remove(at: i))
        changed()
    }

    func clearUnpinned() {
        items.filter { !$0.pinned }.forEach(deleteFiles)
        items.removeAll { !$0.pinned }
        changed()
    }

    /// Removes unpinned items older than the auto-clean period.
    func purgeOld() {
        let hours = Settings.shared.autoCleanHours
        guard hours > 0 else { return }
        let cutoff = Date().addingTimeInterval(-Double(hours) * 3600)
        let old = items.filter { !$0.pinned && $0.date < cutoff }
        guard !old.isEmpty else { return }
        old.forEach(deleteFiles)
        items.removeAll { !$0.pinned && $0.date < cutoff }
        changed()
    }

    func trim() {
        var kept = 0
        var dropped: [ClipItem] = []
        items = items.filter { it in
            if it.pinned { return true }
            kept += 1
            if kept > Settings.shared.maxItems {
                dropped.append(it)
                return false
            }
            return true
        }
        dropped.forEach(deleteFiles)
    }

    private func deleteFiles(_ item: ClipItem) {
        if let f = item.imageFile { try? FileManager.default.removeItem(at: imagesDir.appendingPathComponent(f)) }
    }
}
