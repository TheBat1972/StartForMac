import AppKit
import SwiftUI
import CoreServices

// «Рисунок» как отдельное приложение, по образцу «Монтажа».
// Оно лежит внутри «Пуска» (Contents/Applications/Drawing.app), исполняемый файл тот же: по идентификатору пакета он понимает, что запущен
// как «Рисунок», и открывает только окно рисования. У «Рисунка» свой значок в Dock, свой пункт в ⌘Tab, свои язык и тема.
// Переключатель в настройках «Пуска» копирует его в /Applications (или в ~/Applications), там он виден в «Графике и фото», Launchpad и Spotlight.

enum DrawingLauncher {
    static let bundleID = "ru.local.StartMenu.Drawing"

    static var isStandalone: Bool { Bundle.main.bundleIdentifier == bundleID }

    static var nestedURL: URL? {
        let u = Bundle.main.bundleURL.appendingPathComponent("Contents/Applications/Drawing.app", isDirectory: true)
        return FileManager.default.fileExists(atPath: u.path) ? u : nil
    }

    /// Открывает «Рисунок» (с картинками или без). Если вложенного приложения нет, окно открывается внутри «Пуска»
    static func open(_ files: [URL] = []) {
        func inProcess() { DrawingWindowController.shared.show(files: files) }
        guard let app = DrawingInstall.installedURL ?? nestedURL else { inProcess(); return }
        let cfg = NSWorkspace.OpenConfiguration()
        cfg.activates = true
        let done: (NSRunningApplication?, Error?) -> Void = { _, err in
            if err != nil { DispatchQueue.main.async { inProcess() } }
        }
        if files.isEmpty { NSWorkspace.shared.openApplication(at: app, configuration: cfg, completionHandler: done) }
        else { NSWorkspace.shared.open(files, withApplicationAt: app, configuration: cfg, completionHandler: done) }
    }
}

enum DrawingStandalone {
    /// Язык и тема берутся у «Пуска» один раз, дальше у «Рисунка» свои
    private static func migrateSettings() {
        let d = UserDefaults.standard
        guard !d.bool(forKey: "drawingMigratedFromStart"),
              let old = d.persistentDomain(forName: "ru.local.StartMenu") else { return }
        for (k, v) in old where k == "appLanguage" || k == "appTheme" {
            if d.object(forKey: k) == nil { d.set(v, forKey: k) }
        }
        d.set(true, forKey: "drawingMigratedFromStart")
    }

    static func run() -> Never {
        migrateSettings()
        let app = NSApplication.shared
        let delegate = DrawingAppDelegate()
        app.delegate = delegate
        app.setActivationPolicy(.regular)
        withExtendedLifetime(delegate) { app.run() }
        exit(0)
    }
}

final class DrawingAppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        AppTheme.apply()
        WinKeys.install()
        setupMenu()
        NotificationCenter.default.addObserver(forName: .languageChanged, object: nil, queue: .main) { [weak self] _ in self?.setupMenu() }
        DrawingWindowController.shared.show()
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag { DrawingWindowController.shared.show() }
        return true
    }

    func application(_ sender: NSApplication, openFiles filenames: [String]) {
        DrawingWindowController.shared.show(files: filenames.first.map { [URL(fileURLWithPath: $0)] } ?? [])
        sender.reply(toOpenOrPrint: .success)
    }

    func applicationWillTerminate(_ notification: Notification) {
        DModel.shared.saveState(final: true)
    }

    private var textEditing: Bool { NSApp.keyWindow?.firstResponder is NSTextView }
    private func forward(_ sel: Selector) { NSApp.sendAction(sel, to: nil, from: nil) }

    @objc private func newItem() { DModel.shared.newDocument() }
    @objc private func openItem() { DModel.shared.open() }
    @objc private func saveItem() { DModel.shared.save() }
    @objc private func saveAsItem() { DModel.shared.saveAs() }
    @objc private func undoItem() { if textEditing { forward(Selector(("undo:"))) } else { DModel.shared.undo() } }
    @objc private func redoItem() { if textEditing { forward(Selector(("redo:"))) } else { DModel.shared.redo() } }
    @objc private func cutItem() { if textEditing { forward(#selector(NSText.cut(_:))) } else { DModel.shared.cut() } }
    @objc private func copyItem() { if textEditing { forward(#selector(NSText.copy(_:))) } else { DModel.shared.copy() } }
    @objc private func pasteItem() { if textEditing { forward(#selector(NSText.paste(_:))) } else { DModel.shared.paste() } }
    @objc private func selectAllItem() { if textEditing { forward(#selector(NSText.selectAll(_:))) } else { DModel.shared.selectAll() } }
    @objc private func showSettings() { DrawingSettingsWindow.shared.show() }
    @objc private func showAbout() { NSApp.orderFrontStandardAboutPanel(nil) }

    private func setupMenu() {
        let main = NSMenu()
        let appItem = NSMenuItem(); main.addItem(appItem)
        let appMenu = NSMenu(); appItem.submenu = appMenu
        appMenu.addItem(withTitle: T("О программе «Рисунок»"), action: #selector(showAbout), keyEquivalent: "")
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: T("Настройки…"), action: #selector(showSettings), keyEquivalent: ",").target = self
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: T("Скрыть «Рисунок»"), action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        let others = appMenu.addItem(withTitle: T("Скрыть остальные"), action: #selector(NSApplication.hideOtherApplications(_:)), keyEquivalent: "h")
        others.keyEquivalentModifierMask = [.command, .option]
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: T("Завершить «Рисунок»"), action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")

        let fileItem = NSMenuItem(); main.addItem(fileItem)
        let file = NSMenu(title: T("Файл")); fileItem.submenu = file
        file.addItem(withTitle: T("Новый"), action: #selector(newItem), keyEquivalent: "n").target = self
        file.addItem(withTitle: T("Открыть…"), action: #selector(openItem), keyEquivalent: "o").target = self
        file.addItem(withTitle: T("Сохранить"), action: #selector(saveItem), keyEquivalent: "s").target = self
        let asNew = file.addItem(withTitle: T("Сохранить как…"), action: #selector(saveAsItem), keyEquivalent: "s")
        asNew.keyEquivalentModifierMask = [.command, .shift]
        asNew.target = self

        let editItem = NSMenuItem(); main.addItem(editItem)
        let edit = NSMenu(title: T("Правка")); editItem.submenu = edit
        edit.addItem(withTitle: T("Отменить"), action: #selector(undoItem), keyEquivalent: "z").target = self
        let redo = edit.addItem(withTitle: T("Вернуть"), action: #selector(redoItem), keyEquivalent: "z")
        redo.keyEquivalentModifierMask = [.command, .shift]
        redo.target = self
        edit.addItem(.separator())
        edit.addItem(withTitle: T("Вырезать"), action: #selector(cutItem), keyEquivalent: "x").target = self
        edit.addItem(withTitle: T("Копировать"), action: #selector(copyItem), keyEquivalent: "c").target = self
        edit.addItem(withTitle: T("Вставить"), action: #selector(pasteItem), keyEquivalent: "v").target = self
        edit.addItem(withTitle: T("Выбрать всё"), action: #selector(selectAllItem), keyEquivalent: "a").target = self

        let winItem = NSMenuItem(); main.addItem(winItem)
        let win = NSMenu(title: T("Окно")); winItem.submenu = win
        win.addItem(withTitle: T("Свернуть в Dock"), action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        win.addItem(withTitle: T("Увеличить"), action: #selector(NSWindow.performZoom(_:)), keyEquivalent: "")
        NSApp.windowsMenu = win
        NSApp.mainMenu = main
    }
}

// Настройки отдельного «Рисунка»: язык и тема
final class DrawingSettingsWindow: NSObject {
    static let shared = DrawingSettingsWindow()
    private var window: NSWindow?

    func show() {
        if window == nil {
            let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 380, height: 220),
                             styleMask: [.titled, .closable], backing: .buffered, defer: false)
            w.isReleasedWhenClosed = false
            w.contentView = NSHostingView(rootView: LangRefresh { DrawingSettingsView() })
            w.center()
            window = w
            NotificationCenter.default.addObserver(forName: .languageChanged, object: nil, queue: .main) { [weak self] _ in
                self?.window?.title = T("Настройки")
            }
        }
        window?.title = T("Настройки")
        window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }
}

struct DrawingSettingsView: View {
    @State private var language = Loc.setting
    @State private var theme = AppTheme.setting

    private func languageTitle(_ l: AppLanguage) -> String {
        switch l {
        case .system: return T("Как в системе")
        case .ru: return "Русский"
        case .en: return "English"
        }
    }
    private func themeTitle(_ t: AppTheme) -> String {
        switch t {
        case .system: return T("Как в системе")
        case .light: return T("Светлая")
        case .dark: return T("Тёмная")
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(T("Язык")).font(.headline)
            Picker("", selection: Binding(get: { language }, set: { l in
                language = l
                Loc.setting = l
                NotificationCenter.default.post(name: .languageChanged, object: nil)
            })) {
                ForEach(AppLanguage.allCases, id: \.self) { Text(languageTitle($0)).tag($0) }
            }
            .pickerStyle(.segmented).labelsHidden()
            Spacer().frame(height: 8)
            Text(T("Тема")).font(.headline)
            Picker("", selection: Binding(get: { theme }, set: { t in
                theme = t
                AppTheme.setting = t
                AppTheme.apply()
            })) {
                ForEach(AppTheme.allCases, id: \.self) { Text(themeTitle($0)).tag($0) }
            }
            .pickerStyle(.segmented).labelsHidden()
        }
        .padding(24)
        .frame(width: 380, alignment: .leading)
    }
}

// MARK: - «Рисунок» в «Программах»

enum DrawingInstall {
    static let flagKey = "drawingInstalledInApplications"
    static let appName = "Drawing.app"
    private static var observer: NSObjectProtocol?

    private static var dirs: [URL] {
        [URL(fileURLWithPath: "/Applications", isDirectory: true),
         FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Applications", isDirectory: true)]
    }

    static var installedURL: URL? {
        for d in dirs {
            let u = d.appendingPathComponent(appName, isDirectory: true)
            if FileManager.default.fileExists(atPath: u.path), Bundle(url: u)?.bundleIdentifier == DrawingLauncher.bundleID { return u }
        }
        return nil
    }

    static var isInstalled: Bool { installedURL != nil }

    private static func isRunning(_ url: URL) -> Bool {
        NSRunningApplication.runningApplications(withBundleIdentifier: DrawingLauncher.bundleID)
            .contains { $0.bundleURL?.standardizedFileURL == url.standardizedFileURL }
    }

    private static func isCurrent(_ dest: URL, _ src: URL) -> Bool {
        let a = dest.appendingPathComponent("Contents/MacOS/Drawing").path, b = src.appendingPathComponent("Contents/MacOS/Drawing").path
        return FileManager.default.contentsEqual(atPath: a, andPath: b)
    }

    /// Ставит или обновляет копию. Блокирует поток — вызывать не из главного
    static func install() -> Result<URL, MontageInstallError> {
        guard let src = DrawingLauncher.nestedURL else { return .failure(.init(T("Внутри «Пуска» нет приложения «Рисунок»: запустите «Пуск» из собранного пакета"))) }
        let fm = FileManager.default
        var lastError = ""
        var targets = dirs
        if let e = installedURL { targets = [e.deletingLastPathComponent()] + dirs.filter { $0 != e.deletingLastPathComponent() } }
        for d in targets {
            if !fm.fileExists(atPath: d.path) { try? fm.createDirectory(at: d, withIntermediateDirectories: true) }
            guard fm.isWritableFile(atPath: d.path) else { continue }
            let dest = d.appendingPathComponent(appName, isDirectory: true)
            if isRunning(dest) { return .failure(.init(T("«Рисунок» сейчас запущен. Закройте его и повторите."))) }
            let tmp = d.appendingPathComponent(".Drawing.new.app", isDirectory: true)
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
        if isRunning(u) { return .failure(.init(T("«Рисунок» сейчас запущен. Закройте его и повторите."))) }
        do {
            try FileManager.default.trashItem(at: u, resultingItemURL: nil)
            UserDefaults.standard.set(false, forKey: flagKey)
            DispatchQueue.main.async { Store.current?.rescan() }
            return .success(())
        } catch { return .failure(.init(error.localizedDescription)) }
    }

    /// При запуске «Пуска»: если копия в «Программах» устарела, заменяет её вложенной (когда «Рисунок» не запущен)
    static func syncIfNeeded() {
        guard UserDefaults.standard.bool(forKey: flagKey) else { return }
        DispatchQueue.global(qos: .utility).async {
            guard let dest = installedURL else { UserDefaults.standard.set(false, forKey: flagKey); return }
            guard let src = DrawingLauncher.nestedURL, !isCurrent(dest, src) else { return }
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
                  app.bundleIdentifier == DrawingLauncher.bundleID else { return }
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
