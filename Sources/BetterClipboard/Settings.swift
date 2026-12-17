import AppKit
import Carbon.HIToolbox
import ServiceManagement
import Security
import CryptoKit

final class Settings {
    static let shared = Settings()
    static let changed = Notification.Name("BetterClipboardSettingsChanged")
    private let d = UserDefaults.standard

    var permissionsSetupVersion: Int {
        get { d.integer(forKey: "permissionsSetupVersion") }
        set { d.set(newValue, forKey: "permissionsSetupVersion") }
    }

    private static let permissionsIdentity: String = {
        let bundle = Bundle.main.bundleIdentifier ?? "BetterClipboard"
        var code: SecCode?
        var staticCode: SecStaticCode?
        var info: CFDictionary?
        if SecCodeCopySelf([], &code) == errSecSuccess, let code,
           SecCodeCopyStaticCode(code, [], &staticCode) == errSecSuccess, let staticCode,
           SecCodeCopySigningInformation(staticCode, SecCSFlags(rawValue: kSecCSSigningInformation), &info) == errSecSuccess,
           let fields = info as? [String: Any] {
            if let team = fields[kSecCodeInfoTeamIdentifier as String] as? String, !team.isEmpty {
                return "team:" + team + ":" + bundle
            }
            if let hash = fields[kSecCodeInfoUnique as String] as? Data {
                return "adhoc:" + hash.map { String(format: "%02x", $0) }.joined()
            }
        }
        if let url = Bundle.main.executableURL, let data = try? Data(contentsOf: url, options: .mappedIfSafe) {
            return "unsigned:" + SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        }
        return bundle
    }()

    var needsPermissionsSetup: Bool {
        permissionsSetupVersion < 1 || d.string(forKey: "permissionsSetupIdentity") != Self.permissionsIdentity
    }
    func completePermissionsSetup() {
        permissionsSetupVersion = 1
        d.set(Self.permissionsIdentity, forKey: "permissionsSetupIdentity")
    }

    var sharingMode: String {
        get { let value = d.string(forKey: "sharingMode") ?? "offline"; return ["offline", "manual", "online"].contains(value) ? value : "offline" }
        set { d.set(newValue, forKey: "sharingMode"); NotificationCenter.default.post(name: Settings.changed, object: nil) }
    }

    /// Independent toggle for text and image synchronization (enabled by default).
    var shareClipboard: Bool {
        get { d.object(forKey: "shareClipboard") == nil ? true : d.bool(forKey: "shareClipboard") }
        set { d.set(newValue, forKey: "shareClipboard"); NotificationCenter.default.post(name: Settings.changed, object: nil) }
    }

    /// Independent toggle for file and folder synchronization (disabled by default).
    var shareFiles: Bool {
        get { d.bool(forKey: "shareFiles") }
        set { d.set(newValue, forKey: "shareFiles"); NotificationCenter.default.post(name: Settings.changed, object: nil) }
    }

    var hotKeyCode: UInt32 {
        d.object(forKey: "hotKeyCode") == nil ? UInt32(kVK_ANSI_V) : UInt32(d.integer(forKey: "hotKeyCode"))
    }
    var hotKeyMods: UInt32 {
        d.object(forKey: "hotKeyMods") == nil ? UInt32(cmdKey | shiftKey) : UInt32(d.integer(forKey: "hotKeyMods"))
    }
    var hotKeyLabel: String { d.string(forKey: "hotKeyLabel") ?? "⇧⌘V" }

    func setHotKey(code: UInt32, mods: UInt32, label: String) {
        d.set(Int(code), forKey: "hotKeyCode")
        d.set(Int(mods), forKey: "hotKeyMods")
        d.set(label, forKey: "hotKeyLabel")
        NotificationCenter.default.post(name: Settings.changed, object: nil)
    }

    /// How many unpinned items are kept.
    var maxItems: Int {
        get { d.object(forKey: "maxItems") == nil ? 200 : d.integer(forKey: "maxItems") }
        set { d.set(newValue, forKey: "maxItems") }
    }

    /// Unpinned items older than this many hours are removed automatically; 0 keeps everything.
    static let cleanChoices = [0, 24, 24 * 7, 24 * 30]
    var autoCleanHours: Int {
        get { d.integer(forKey: "autoCleanHours") }
        set { d.set(newValue, forKey: "autoCleanHours") }
    }

    /// Where the history panel docks: "right" (default), "left" or "bottom".
    static let positionChoices = ["right", "left", "bottom"]
    var panelPosition: String {
        get { ProcessInfo.processInfo.environment["BC_POSITION"] ?? d.string(forKey: "panelPosition") ?? "right" }
        set { d.set(newValue, forKey: "panelPosition") }
    }

    /// After choosing an item, press ⌘V in the app that was in front (needs Accessibility access).
    var autoPaste: Bool {
        get {
            if ProcessInfo.processInfo.environment["BC_TEST_MODE"] == "1" { return false }
            return d.object(forKey: "autoPaste") == nil ? true : d.bool(forKey: "autoPaste")
        }
        set { d.set(newValue, forKey: "autoPaste") }
    }

    /// Name of the system sound played when something new is copied; empty means silent.
    static let soundChoices = ["Pop", "Tink", "Glass", "Ping", "Bottle", "Morse", "Purr", "Frog", "Hero", "Funk"]
    var soundName: String {
        get { d.string(forKey: "soundName") ?? "Pop" }
        set { d.set(newValue, forKey: "soundName") }
    }

    var paused: Bool {
        get { d.bool(forKey: "paused") }
        set {
            d.set(newValue, forKey: "paused")
            NotificationCenter.default.post(name: Settings.changed, object: nil)
        }
    }

    /// UI language code (see `Lang.codes`); English unless the user picks another one.
    var language: String {
        get { d.string(forKey: "language") ?? "en" }
        set {
            d.set(newValue, forKey: "language")
            NotificationCenter.default.post(name: Settings.changed, object: nil)
        }
    }

    var launchAtLogin: Bool {
        get { SMAppService.mainApp.status == .enabled }
        set {
            do {
                if newValue { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
            } catch {
                NSLog("Login item change failed: \(error)")
            }
        }
    }

    /// Turns launch-at-login on once, on the very first run; afterwards the user's choice wins.
    func applyLoginDefaultOnce() {
        guard ProcessInfo.processInfo.environment["BC_TEST_MODE"] != "1" else { return }
        guard d.object(forKey: "loginDefaultApplied") == nil else { return }
        d.set(true, forKey: "loginDefaultApplied")
        launchAtLogin = true
    }
}

func carbonModifiers(_ f: NSEvent.ModifierFlags) -> UInt32 {
    var m = 0
    if f.contains(.command) { m |= cmdKey }
    if f.contains(.shift) { m |= shiftKey }
    if f.contains(.option) { m |= optionKey }
    if f.contains(.control) { m |= controlKey }
    return UInt32(m)
}

func modifierLabel(_ f: NSEvent.ModifierFlags) -> String {
    var s = ""
    if f.contains(.control) { s += "⌃" }
    if f.contains(.option) { s += "⌥" }
    if f.contains(.shift) { s += "⇧" }
    if f.contains(.command) { s += "⌘" }
    return s
}
