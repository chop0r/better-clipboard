import AppKit
import Darwin

// Shared native installer UI. Only /usr/sbin/installer is elevated; apps launch
// through the original user's NSWorkspace after an explicit Finish click.
final class InstallerDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
    private var window: NSWindow!
    private let screenshot = NSButton(checkboxWithTitle: "", target: nil, action: nil)
    private let launch = NSButton(checkboxWithTitle: "", target: nil, action: nil)
    private let action = NSButton(title: "", target: nil, action: nil)
    private let status = NSTextField(wrappingLabelWithString: "")
    private let progress = NSProgressIndicator()
    private var finished = false
    private var busy = false
    private let info = Bundle.main.infoDictionary ?? [:]
    private let russian = Locale.preferredLanguages.first?.hasPrefix("ru") == true
    private var appName: String { info["TargetApplicationName"] as? String ?? "Better Clipboard" }
    private var appID: String { info["TargetBundleIdentifier"] as? String ?? "com.chopor.betterclipboard" }
    private var target: URL { URL(fileURLWithPath: "/Applications/\(appName).app") }
    private func tr(_ ru: String, _ en: String) -> String { russian ? ru : en }

    func applicationDidFinishLaunching(_ notification: Notification) {
        window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 580, height: 330),
                          styleMask: [.titled, .closable], backing: .buffered, defer: false)
        window.title = tr("Установка ", "Install ") + appName
        window.isReleasedWhenClosed = false
        window.delegate = self
        window.center()
        let title = NSTextField(labelWithString: appName + " " + (info["ReleaseVersion"] as? String ?? ""))
        title.font = .systemFont(ofSize: 22, weight: .semibold)
        let description = NSTextField(wrappingLabelWithString: tr(
            "Приложение будет установлено в «Программы». macOS запросит подтверждение администратора. Пользовательские данные и настройки сохранятся.",
            "The app will be installed in Applications. macOS will request administrator approval. Your data and settings are preserved."))
        description.textColor = .secondaryLabelColor
        screenshot.title = tr("Установить Better Screenshot", "Install Better Screenshot")
        screenshot.state = .off
        screenshot.isHidden = !(info["OfferScreenshot"] as? Bool ?? false)
        launch.title = tr("Запустить ", "Launch ") + appName
        launch.state = .on
        launch.isHidden = true
        action.title = tr("Установить", "Install")
        action.bezelStyle = .rounded
        action.keyEquivalent = "\r"
        action.target = self
        action.action = #selector(nextStep)
        progress.style = .spinning
        progress.controlSize = .small
        progress.isDisplayedWhenStopped = false
        status.textColor = .secondaryLabelColor
        let footer = NSStackView(views: [progress, NSView(), action])
        footer.orientation = .horizontal
        footer.distribution = .fill
        let column = NSStackView(views: [title, description, screenshot, launch, status, NSView(), footer])
        column.orientation = .vertical
        column.alignment = .leading
        column.spacing = 16
        column.translatesAutoresizingMaskIntoConstraints = false
        window.contentView!.addSubview(column)
        NSLayoutConstraint.activate([
            column.leadingAnchor.constraint(equalTo: window.contentView!.leadingAnchor, constant: 28),
            column.trailingAnchor.constraint(equalTo: window.contentView!.trailingAnchor, constant: -28),
            column.topAnchor.constraint(equalTo: window.contentView!.topAnchor, constant: 26),
            column.bottomAnchor.constraint(equalTo: window.contentView!.bottomAnchor, constant: -24),
            description.widthAnchor.constraint(equalTo: column.widthAnchor),
            status.widthAnchor.constraint(equalTo: column.widthAnchor),
            footer.widthAnchor.constraint(equalTo: column.widthAnchor),
        ])
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    @objc private func nextStep() {
        guard !busy else { return }
        if finished { finish(); return }
        busy = true
        action.isEnabled = false
        screenshot.isEnabled = false
        progress.startAnimation(nil)
        status.stringValue = tr("Подтвердите установку в системном окне macOS…", "Approve installation in the macOS system dialog…")
        #if INSTALLER_PREVIEW
        complete(success: true, cancelled: false)
        #else
        let includeScreenshot = screenshot.state == .on
        DispatchQueue.global(qos: .userInitiated).async {
            var temp: URL?
            defer { if let temp { try? FileManager.default.removeItem(at: temp) } }
            do {
                guard let pkg = Bundle.main.url(forResource: "Install", withExtension: "pkg") else {
                    throw NSError(domain: "Installer", code: 1)
                }
                let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
                try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false,
                                                        attributes: [.posixPermissions: 0o700])
                temp = directory
                let choices = directory.appendingPathComponent("choices.plist")
                let data = try PropertyListSerialization.data(fromPropertyList: [
                    ["choiceIdentifier": "screenshot", "choiceAttribute": "selected", "attributeSetting": includeScreenshot ? 1 : 0]
                ], format: .xml, options: 0)
                try data.write(to: choices, options: .atomic)
                try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: choices.path)
                var command = "/usr/sbin/installer -pkg " + Self.shellQuote(pkg.path) + " -target /"
                if self.info["OfferScreenshot"] as? Bool == true {
                    command += " -applyChoiceChangesXML " + Self.shellQuote(choices.path)
                }
                let script = "do shell script " + Self.appleScriptString(command) + " with administrator privileges"
                let process = Process()
                process.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
                process.arguments = ["-e", script]
                let output = Pipe()
                process.standardOutput = output
                process.standardError = output
                try process.run()
                let response = output.fileHandleForReading.readDataToEndOfFile()
                process.waitUntilExit()
                let cancelled = String(data: response, encoding: .utf8)?.contains("(-128)") == true
                let installedBundle = Bundle(url: self.target)
                let installed = installedBundle?.bundleIdentifier == self.appID
                    && installedBundle?.object(forInfoDictionaryKey: "BCReleaseVersion") as? String == self.info["ReleaseVersion"] as? String
                let success = process.terminationStatus == 0 && installed
                DispatchQueue.main.async { self.complete(success: success, cancelled: cancelled) }
            } catch {
                DispatchQueue.main.async { self.complete(success: false, cancelled: false) }
            }
        }
        #endif
    }

    private static func shellQuote(_ value: String) -> String { "'" + value.replacingOccurrences(of: "'", with: "'\\''") + "'" }
    private static func appleScriptString(_ value: String) -> String {
        "\"" + value.replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
            .replacingOccurrences(of: "\n", with: "\\n")
            .replacingOccurrences(of: "\r", with: "\\r") + "\""
    }
    private func complete(success: Bool, cancelled: Bool) {
        busy = false
        progress.stopAnimation(nil)
        action.isEnabled = true
        if success {
            finished = true
            screenshot.isHidden = true
            launch.isHidden = false
            action.title = tr("Готово", "Finish")
            status.stringValue = tr("Установка завершена. Выберите, запускать ли приложение, и нажмите «Готово».",
                                    "Installation complete. Choose whether to launch the app, then click Finish.")
        } else {
            screenshot.isEnabled = true
            status.stringValue = cancelled
                ? tr("Установка отменена. Приложение не запускалось.", "Installation cancelled. The app was not launched.")
                : tr("Не удалось завершить установку. Проверьте системный запрос и повторите попытку.",
                     "Installation could not finish. Check the system prompt and try again.")
        }
    }
    private func finish() {
        guard geteuid() != 0 else {
            status.stringValue = tr("Откройте приложение из «Программ» под своей учётной записью.", "Open the app from Applications using your normal account.")
            return
        }
        guard launch.state == .on else { NSApp.terminate(nil); return }
        #if INSTALLER_PREVIEW
        print("PREVIEW launch requested; no application opened")
        NSApp.terminate(nil)
        #else
        busy = true
        action.isEnabled = false
        NSWorkspace.shared.openApplication(at: target, configuration: NSWorkspace.OpenConfiguration()) { _, error in
            DispatchQueue.main.async {
                if error == nil { NSApp.terminate(nil) }
                else {
                    self.busy = false
                    self.action.isEnabled = true
                    self.status.stringValue = self.tr("Приложение установлено. Откройте его из «Программ».",
                                                     "The app is installed. Open it from Applications.")
                }
            }
        }
        #endif
    }
    func windowShouldClose(_ sender: NSWindow) -> Bool { !busy }
    func windowWillClose(_ notification: Notification) { NSApp.terminate(nil) }
}
let application = NSApplication.shared
let delegate = InstallerDelegate()
application.delegate = delegate
application.setActivationPolicy(.regular)
application.run()
