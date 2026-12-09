import AppKit
import SwiftUI

// «Загрузка и конвертация» как отдельное приложение — так же, как «Монтаж» и «Рисунок».
// Оно лежит внутри «Пуска» (Contents/Applications/Convert.app). Исполняемый файл тот же, по идентификатору пакета он понимает,
// что запущен как «Загрузка и конвертация», и открывает только своё окно: свой значок в Dock и в ⌘Tab, долгие загрузки и конвертации
// не зависят от «Пуска». Версия всегда совпадает с версией «Пуска»: копия обновляется вместе с ним.

enum ConvertLauncher {
    static let bundleID = "ru.local.StartMenu.Convert"

    static var isStandalone: Bool { Bundle.main.bundleIdentifier == bundleID }

    static var nestedURL: URL? {
        let u = Bundle.main.bundleURL.appendingPathComponent("Contents/Applications/Convert.app", isDirectory: true)
        return FileManager.default.fileExists(atPath: u.path) ? u : nil
    }

    /// Открывает «Загрузку и конвертацию» (с файлами или без). Если вложенного приложения нет, окно открывается внутри «Пуска»
    static func open(_ files: [URL] = []) {
        func inProcess() {
            DCWindowController.shared.show()
            if !files.isEmpty { ConvertRouter.route(files) }
        }
        // копия в «Программах» могла остаться от старой сборки: перед запуском обновляем её вложенной (если она не запущена)
        ConvertInstall.refreshIfStale()
        guard let app = ConvertInstall.installedURL ?? nestedURL else { inProcess(); return }
        let cfg = NSWorkspace.OpenConfiguration()
        cfg.activates = true
        let done: (NSRunningApplication?, Error?) -> Void = { _, err in
            if err != nil { DispatchQueue.main.async { inProcess() } }
        }
        if files.isEmpty { NSWorkspace.shared.openApplication(at: app, configuration: cfg, completionHandler: done) }
        else { NSWorkspace.shared.open(files, withApplicationAt: app, configuration: cfg, completionHandler: done) }
    }
}

/// Файлы, открытые «в» приложении: распределяются по разделам по расширению
enum ConvertRouter {
    private static let audio: Set<String> = ["mp3", "m4a", "flac", "wav", "ogg", "opus", "aiff", "aif", "aac", "wma"]
    private static let video: Set<String> = ["mp4", "mov", "mkv", "avi", "webm", "m4v", "mts", "m2ts", "mpg", "mpeg", "wmv", "3gp", "gif"]
    private static let images: Set<String> = ["png", "jpg", "jpeg", "heic", "webp", "tif", "tiff", "bmp"]
    private static let texts: Set<String> = ["epub", "fb2", "txt", "docx", "pdf", "rtf", "html"]

    static func route(_ files: [URL]) {
        func pick(_ set: Set<String>) -> [URL] { files.filter { set.contains($0.pathExtension.lowercased()) } }
        let v = pick(video), a = pick(audio), i = pick(images), t = pick(texts)
        if !v.isEmpty { UserDefaults.standard.set(DCSection.video.rawValue, forKey: "dc.section"); VideoConverter.shared.add(v) }
        else if !a.isEmpty { UserDefaults.standard.set(DCSection.audio.rawValue, forKey: "dc.section"); AudioConverter.shared.add(a) }
        else if !i.isEmpty { UserDefaults.standard.set(DCSection.images.rawValue, forKey: "dc.section"); ImageConverter.shared.add(i) }
        else if !t.isEmpty { UserDefaults.standard.set(DCSection.text.rawValue, forKey: "dc.section"); TextConverter.shared.add(t) }
    }
}

enum ConvertStandalone {
    /// Настройки, которые приложение берёт у «Пуска» при первом запуске: язык, тема и сохранённые параметры загрузки и конвертации
    private static func migrateSettings() {
        let d = UserDefaults.standard
        guard !d.bool(forKey: "convertMigratedFromStart"),
              let old = d.persistentDomain(forName: "ru.local.StartMenu") else { return }
        let prefixes = ["vid.", "aud.", "img.", "txt.", "mp3.", "yt.", "dc."]
        for (k, v) in old where k == "appLanguage" || k == "appTheme" || prefixes.contains(where: { k.hasPrefix($0) }) {
            if d.object(forKey: k) == nil { d.set(v, forKey: k) }
        }
        d.set(true, forKey: "convertMigratedFromStart")
    }

    static func run() -> Never {
        migrateSettings()
        let app = NSApplication.shared
        let delegate = ConvertAppDelegate()
        app.delegate = delegate
        app.setActivationPolicy(.regular)
        withExtendedLifetime(delegate) { app.run() }
        exit(0)
    }
}

final class ConvertAppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        AppTheme.apply()
        WinKeys.install()
        setupMenu()
        NotificationCenter.default.addObserver(forName: .languageChanged, object: nil, queue: .main) { [weak self] _ in self?.setupMenu() }
        DCWindowController.shared.show()
    }

    /// Красный крестик закрывает приложение (если что-то идёт, окно сначала спросит)
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        DCWindowController.shared.confirmQuit() ? .terminateNow : .terminateCancel
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag { DCWindowController.shared.show() }
        return true
    }

    func application(_ sender: NSApplication, openFiles filenames: [String]) {
        DCWindowController.shared.show()
        ConvertRouter.route(filenames.map { URL(fileURLWithPath: $0) })
        sender.reply(toOpenOrPrint: .success)
    }

    @objc private func showAbout() { NSApp.orderFrontStandardAboutPanel(nil) }

    private func setupMenu() {
        let main = NSMenu()
        let appItem = NSMenuItem(); main.addItem(appItem)
        let appMenu = NSMenu(); appItem.submenu = appMenu
        appMenu.addItem(withTitle: T("О программе «Загрузка и конвертация»"), action: #selector(showAbout), keyEquivalent: "")
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: T("Скрыть «Загрузка и конвертация»"), action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        let others = appMenu.addItem(withTitle: T("Скрыть остальные"), action: #selector(NSApplication.hideOtherApplications(_:)), keyEquivalent: "h")
        others.keyEquivalentModifierMask = [.command, .option]
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: T("Завершить «Загрузка и конвертация»"), action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")

        let editItem = NSMenuItem(); main.addItem(editItem)
        let edit = NSMenu(title: T("Правка")); editItem.submenu = edit
        edit.addItem(withTitle: T("Вырезать"), action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        edit.addItem(withTitle: T("Копировать"), action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: T("Вставить"), action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: T("Выбрать всё"), action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")

        let winItem = NSMenuItem(); main.addItem(winItem)
        let win = NSMenu(title: T("Окно")); winItem.submenu = win
        win.addItem(withTitle: T("Свернуть в Dock"), action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        win.addItem(withTitle: T("Увеличить"), action: #selector(NSWindow.performZoom(_:)), keyEquivalent: "")
        NSApp.windowsMenu = win
        NSApp.mainMenu = main
    }
}

enum ConvertInstall {
    static let flagKey = "convertInstalledInApplications"
    static let appName = "Convert.app"
    private static var observer: NSObjectProtocol?

    private static var dirs: [URL] {
        [URL(fileURLWithPath: "/Applications", isDirectory: true),
         FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Applications", isDirectory: true)]
    }

    static var installedURL: URL? {
        for d in dirs {
            let u = d.appendingPathComponent(appName, isDirectory: true)
            if FileManager.default.fileExists(atPath: u.path), Bundle(url: u)?.bundleIdentifier == ConvertLauncher.bundleID { return u }
        }
        return nil
    }

    static var isInstalled: Bool { installedURL != nil }

    /// Синхронно заменяет устаревшую копию в «Программах» вложенной. Если копия запущена, ничего не трогает
    static func refreshIfStale() {
        guard let dest = installedURL, let src = ConvertLauncher.nestedURL else { return }
        guard !isCurrent(dest, src), !isRunning(dest) else { return }
        _ = install()
    }

    private static func isRunning(_ url: URL) -> Bool {
        NSRunningApplication.runningApplications(withBundleIdentifier: ConvertLauncher.bundleID)
            .contains { $0.bundleURL?.standardizedFileURL == url.standardizedFileURL }
    }

    private static func isCurrent(_ dest: URL, _ src: URL) -> Bool {
        let a = dest.appendingPathComponent("Contents/MacOS/Convert").path, b = src.appendingPathComponent("Contents/MacOS/Convert").path
        return FileManager.default.contentsEqual(atPath: a, andPath: b)
    }

    /// Ставит или обновляет копию. Блокирует поток — вызывать не из главного
    static func install() -> Result<URL, MontageInstallError> {
        guard let src = ConvertLauncher.nestedURL else { return .failure(.init(T("Внутри «Пуска» нет приложения «Загрузка и конвертация»: запустите «Пуск» из собранного пакета"))) }
        let fm = FileManager.default
        var lastError = ""
        var targets = dirs
        if let e = installedURL { targets = [e.deletingLastPathComponent()] + dirs.filter { $0 != e.deletingLastPathComponent() } }
        for d in targets {
            if !fm.fileExists(atPath: d.path) { try? fm.createDirectory(at: d, withIntermediateDirectories: true) }
            guard fm.isWritableFile(atPath: d.path) else { continue }
            let dest = d.appendingPathComponent(appName, isDirectory: true)
            if isRunning(dest) { return .failure(.init(T("«Загрузка и конвертация» сейчас запущена. Закройте её и повторите."))) }
            let tmp = d.appendingPathComponent(".Convert.new.app", isDirectory: true)
            try? fm.removeItem(at: tmp)
            do {
                try fm.copyItem(at: src, to: tmp)
                let p = Process()
                p.executableURL = URL(fileURLWithPath: "/usr/bin/xattr")
                p.arguments = ["-dr", "com.apple.quarantine", tmp.path]
                try? p.run(); p.waitUntilExit()
                if fm.fileExists(atPath: dest.path) { _ = try fm.replaceItemAt(dest, withItemAt: tmp) } else { try fm.moveItem(at: tmp, to: dest) }
                LSRegisterURL(dest as CFURL, true)
                UserDefaults.standard.set(true, forKey: flagKey)
                DispatchQueue.main.async { Store.current?.rescan() }
                return .success(dest)
            } catch {
                try? fm.removeItem(at: tmp)
                lastError = error.localizedDescription
            }
        }
        return .failure(.init(lastError.isEmpty ? T("Нет прав записи в «Программы»") : lastError))
    }

    static func uninstall() -> Result<Void, MontageInstallError> {
        guard let u = installedURL else { UserDefaults.standard.set(false, forKey: flagKey); return .success(()) }
        if isRunning(u) { return .failure(.init(T("«Загрузка и конвертация» сейчас запущена. Закройте её и повторите."))) }
        do {
            try FileManager.default.trashItem(at: u, resultingItemURL: nil)
            UserDefaults.standard.set(false, forKey: flagKey)
            DispatchQueue.main.async { Store.current?.rescan() }
            return .success(())
        } catch { return .failure(.init(error.localizedDescription)) }
    }

    /// При запуске «Пуска»: если копия в «Программах» устарела, заменяет её вложенной (когда «Загрузка и конвертация» не запущен)
    static func syncIfNeeded() {
        guard UserDefaults.standard.bool(forKey: flagKey) else { return }
        DispatchQueue.global(qos: .utility).async {
            guard let dest = installedURL else { UserDefaults.standard.set(false, forKey: flagKey); return }
            guard let src = ConvertLauncher.nestedURL, !isCurrent(dest, src) else { return }
            if isRunning(dest) {
                DispatchQueue.main.async { waitForQuit() }
                return
            }
            _ = install()
        }
    }

    private static func waitForQuit() {
        guard observer == nil else { return }
        observer = NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didTerminateApplicationNotification, object: nil, queue: .main) { n in
            guard let app = n.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
                  app.bundleIdentifier == ConvertLauncher.bundleID else { return }
            if let o = observer { NSWorkspace.shared.notificationCenter.removeObserver(o); observer = nil }
            DispatchQueue.global(qos: .utility).async { syncIfNeeded() }
        }
    }

    /// Переключатель в настройках; результат на главном потоке (nil — получилось, иначе текст ошибки)
    static func setEnabled(_ on: Bool, done: @escaping (String?) -> Void) {
        DispatchQueue.global(qos: .userInitiated).async {
            var err: String?
            if on { if case .failure(let e) = install() { err = e.message } }
            else if case .failure(let e) = uninstall() { err = e.message }
            DispatchQueue.main.async { done(err) }
        }
    }
}
