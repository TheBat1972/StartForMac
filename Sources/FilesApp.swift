import AppKit
import SwiftUI

// «Файл менеджер» как отдельное приложение — так же, как «Монтаж», «Рисунок» и «Загрузка и конвертация».
// Оно лежит внутри «Пуска» (Contents/Applications/Files.app). Исполняемый файл тот же, по идентификатору пакета он понимает,
// что запущен как «Файл менеджер», и открывает только своё окно: свой значок в Dock и в ⌘Tab, долгое копирование не зависит от «Пуска».

/// Что отметить в панелях после «Сравнения папок», запущенного из «Пуска»
struct FilesMarkRequest: Codable {
    static let ext = "puskfm"
    var left: String
    var right: String
    var names: [String]
}

enum FilesLauncher {
    static let bundleID = "ru.local.StartMenu.Files"

    static var isStandalone: Bool { Bundle.main.bundleIdentifier == bundleID }

    static var nestedURL: URL? {
        let u = Bundle.main.bundleURL.appendingPathComponent("Contents/Applications/Files.app", isDirectory: true)
        return FileManager.default.fileExists(atPath: u.path) ? u : nil
    }

    /// Есть ли куда передать: вложенное приложение или копия в «Программах»
    static var isAvailable: Bool { !isStandalone && (FilesInstall.installedURL ?? nestedURL) != nil }

    /// Открывает «Файл менеджер». Если вложенного приложения нет, окно открывается внутри «Пуска»
    static func open(_ files: [URL] = []) {
        func inProcess() {
            TPWindowController.shared.show()
            FilesRouter.route(files)
        }
        // копия в «Программах» могла остаться от старой сборки: перед запуском обновляем её вложенной (если она не запущена)
        FilesInstall.refreshIfStale()
        guard let app = FilesInstall.installedURL ?? nestedURL else { inProcess(); return }
        NSApp.windows.compactMap { $0 as? PopupWindow }.forEach { $0.orderOut(nil) }
        let cfg = NSWorkspace.OpenConfiguration()
        cfg.activates = true
        let done: (NSRunningApplication?, Error?) -> Void = { _, err in
            if err != nil { DispatchQueue.main.async { inProcess() } }
        }
        if files.isEmpty { NSWorkspace.shared.openApplication(at: app, configuration: cfg, completionHandler: done) }
        else { NSWorkspace.shared.open(files, withApplicationAt: app, configuration: cfg, completionHandler: done) }
    }

    static func openMarks(_ r: FilesMarkRequest) {
        let u = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("marks-" + UUID().uuidString + "." + FilesMarkRequest.ext)
        guard let d = try? JSONEncoder().encode(r), (try? d.write(to: u)) != nil else { open(); return }
        open([u])
    }
}

/// Открытое «в» приложении: папка — в активной панели, запрос отметок — в обеих
enum FilesRouter {
    static func route(_ files: [URL]) {
        let st = TPState.shared
        for u in files {
            if u.pathExtension == FilesMarkRequest.ext {
                guard let d = try? Data(contentsOf: u), let r = try? JSONDecoder().decode(FilesMarkRequest.self, from: d) else { continue }
                try? FileManager.default.removeItem(at: u)
                for (i, root) in [r.left, r.right].enumerated() {
                    let p = st.panes[i]
                    p.pendingMarks = Set(r.names)
                    if !p.navigate(to: URL(fileURLWithPath: root, isDirectory: true)) { p.pendingMarks = nil }
                }
            } else {
                st.src.navigate(to: u)          // не папка — панель остаётся как была
            }
        }
    }
}

enum FilesStandalone {
    /// Язык, тема и ⌘Insert берутся у «Пуска» при каждом запуске (своих настроек здесь нет);
    /// панели, серверы и сравнение папок — один раз при первом
    private static func migrateSettings() {
        let d = UserDefaults.standard
        guard let old = d.persistentDomain(forName: "ru.local.StartMenu") else { return }
        for k in ["appLanguage", "appTheme", WinKeys.key] {
            if let v = old[k] { d.set(v, forKey: k) }
        }
        guard !d.bool(forKey: "filesMigratedFromStart") else { return }
        for (k, v) in old where k.hasPrefix("tp.") || k.hasPrefix("cmp.") || k == "NSWindow Frame TPWindow" {
            if d.object(forKey: k) == nil { d.set(v, forKey: k) }
        }
        d.set(true, forKey: "filesMigratedFromStart")
    }

    static func run() -> Never {
        migrateSettings()
        let app = NSApplication.shared
        let delegate = FilesAppDelegate()
        app.delegate = delegate
        app.setActivationPolicy(.regular)
        withExtendedLifetime(delegate) { app.run() }
        exit(0)
    }
}

final class FilesAppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        AppTheme.apply()
        WinKeys.install()
        setupMenu()
        NotificationCenter.default.addObserver(forName: .languageChanged, object: nil, queue: .main) { [weak self] _ in self?.setupMenu() }
        TPWindowController.shared.show()
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }

    /// Пока идёт копирование или удаление, выход переспрашивается
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard TPState.shared.busy else { return .terminateNow }
        let a = NSAlert()
        a.alertStyle = .warning
        a.messageText = T("Операция с файлами ещё идёт. Завершить «Файл менеджер»?")
        a.informativeText = T("Копирование или удаление прервётся, часть файлов может остаться незаконченной.")
        a.addButton(withTitle: T("Продолжить работу"))
        a.addButton(withTitle: T("Завершить"))
        return a.runModal() == .alertSecondButtonReturn ? .terminateNow : .terminateCancel
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag { TPWindowController.shared.show() }
        return true
    }

    func application(_ sender: NSApplication, openFiles filenames: [String]) {
        TPWindowController.shared.show()
        FilesRouter.route(filenames.map { URL(fileURLWithPath: $0) })
        sender.reply(toOpenOrPrint: .success)
    }

    @objc private func showAbout() { NSApp.orderFrontStandardAboutPanel(nil) }

    private func setupMenu() {
        let main = NSMenu()
        let appItem = NSMenuItem(); main.addItem(appItem)
        let appMenu = NSMenu(); appItem.submenu = appMenu
        appMenu.addItem(withTitle: T("О программе «Файл менеджер»"), action: #selector(showAbout), keyEquivalent: "")
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: T("Скрыть «Файл менеджер»"), action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        let others = appMenu.addItem(withTitle: T("Скрыть остальные"), action: #selector(NSApplication.hideOtherApplications(_:)), keyEquivalent: "h")
        others.keyEquivalentModifierMask = [.command, .option]
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: T("Завершить «Файл менеджер»"), action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")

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

enum FilesInstall {
    static let flagKey = "filesInstalledInApplications"
    static let appName = "Files.app"
    private static var observer: NSObjectProtocol?

    private static var dirs: [URL] {
        [URL(fileURLWithPath: "/Applications", isDirectory: true),
         FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Applications", isDirectory: true)]
    }

    static var installedURL: URL? {
        for d in dirs {
            let u = d.appendingPathComponent(appName, isDirectory: true)
            if FileManager.default.fileExists(atPath: u.path), Bundle(url: u)?.bundleIdentifier == FilesLauncher.bundleID { return u }
        }
        return nil
    }

    static var isInstalled: Bool { installedURL != nil }

    /// Синхронно заменяет устаревшую копию в «Программах» вложенной. Если копия запущена, ничего не трогает
    static func refreshIfStale() {
        guard let dest = installedURL, let src = FilesLauncher.nestedURL else { return }
        guard !isCurrent(dest, src), !isRunning(dest) else { return }
        _ = install()
    }

    private static func isRunning(_ url: URL) -> Bool {
        NSRunningApplication.runningApplications(withBundleIdentifier: FilesLauncher.bundleID)
            .contains { $0.bundleURL?.standardizedFileURL == url.standardizedFileURL }
    }

    private static func isCurrent(_ dest: URL, _ src: URL) -> Bool {
        let a = dest.appendingPathComponent("Contents/MacOS/Files").path, b = src.appendingPathComponent("Contents/MacOS/Files").path
        return FileManager.default.contentsEqual(atPath: a, andPath: b)
    }

    /// Ставит или обновляет копию. Блокирует поток — вызывать не из главного
    static func install() -> Result<URL, MontageInstallError> {
        guard let src = FilesLauncher.nestedURL else { return .failure(.init(T("Внутри «Пуска» нет приложения «Файл менеджер»: запустите «Пуск» из собранного пакета"))) }
        let fm = FileManager.default
        var lastError = ""
        var targets = dirs
        if let e = installedURL { targets = [e.deletingLastPathComponent()] + dirs.filter { $0 != e.deletingLastPathComponent() } }
        for d in targets {
            if !fm.fileExists(atPath: d.path) { try? fm.createDirectory(at: d, withIntermediateDirectories: true) }
            guard fm.isWritableFile(atPath: d.path) else { continue }
            let dest = d.appendingPathComponent(appName, isDirectory: true)
            if isRunning(dest) { return .failure(.init(T("«Файл менеджер» сейчас запущен. Закройте его и повторите."))) }
            let tmp = d.appendingPathComponent(".Files.new.app", isDirectory: true)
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
        if isRunning(u) { return .failure(.init(T("«Файл менеджер» сейчас запущен. Закройте его и повторите."))) }
        do {
            try FileManager.default.trashItem(at: u, resultingItemURL: nil)
            UserDefaults.standard.set(false, forKey: flagKey)
            DispatchQueue.main.async { Store.current?.rescan() }
            return .success(())
        } catch { return .failure(.init(error.localizedDescription)) }
    }

    /// При запуске «Пуска»: если копия в «Программах» устарела, заменяет её вложенной (когда «Файл менеджер» не запущен)
    static func syncIfNeeded() {
        guard UserDefaults.standard.bool(forKey: flagKey) else { return }
        DispatchQueue.global(qos: .utility).async {
            guard let dest = installedURL else { UserDefaults.standard.set(false, forKey: flagKey); return }
            guard let src = FilesLauncher.nestedURL, !isCurrent(dest, src) else { return }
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
                  app.bundleIdentifier == FilesLauncher.bundleID else { return }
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
