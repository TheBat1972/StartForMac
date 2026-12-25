import AppKit
import CoreServices

// «Офис»: «Документ», «Таблица» и «Презентация». Это три самостоятельные программы со своим кодом (папка Office), build.sh
// собирает их и кладёт внутрь «Пуска» (Contents/Applications) с его номером версии, как «Монтаж». Запускаются из раздела «Офис» в инструментах.
// Выключатель «Отделить офис» в настройках копирует все три в «Программы»; копии обновляются вместе с «Пуском», когда программы закрыты.

enum OfficeApp: String, CaseIterable {
    case document = "Document", table = "Table", presentation = "Presentation"

    /// Идентификатор тот же, что у отдельной сборки: настройки и выданные разрешения общие, откуда бы программа ни запускалась
    var bundleID: String { "ru.local." + rawValue }
    var appName: String { rawValue + ".app" }
    var title: String {
        switch self {
        case .document: return T("Документ")
        case .table: return T("Таблица")
        case .presentation: return T("Презентация")
        }
    }
    var symbol: String {
        switch self {
        case .document: return "doc.text"
        case .table: return "tablecells"
        case .presentation: return "play.rectangle.on.rectangle"
        }
    }
    var nestedURL: URL? {
        let u = Bundle.main.bundleURL.appendingPathComponent("Contents/Applications/" + appName, isDirectory: true)
        return FileManager.default.fileExists(atPath: u.path) ? u : nil
    }
    /// Копия в «Программах» (nil — её там нет)
    var installedURL: URL? {
        OfficeInstall.dirs.map { $0.appendingPathComponent(appName, isDirectory: true) }.first { OfficeInstall.id(of: $0) == bundleID }
    }
    var running: [NSRunningApplication] { NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).filter { !$0.isTerminated } }

    func open() {
        OfficeInstall.adoptSettings(self)
        // копия в «Программах» могла остаться от прошлой версии: перед запуском обновляем её вложенной (если она не запущена)
        if let dest = installedURL, let src = nestedURL, !OfficeInstall.isCurrent(dest, src, self), !OfficeInstall.isRunning(dest, self) {
            _ = OfficeInstall.install(self)
        }
        guard let app = installedURL ?? nestedURL else { OfficeApp.alert(missing); return }
        let cfg = NSWorkspace.OpenConfiguration()
        cfg.activates = true
        NSWorkspace.shared.openApplication(at: app, configuration: cfg) { _, err in
            if let e = err { DispatchQueue.main.async { OfficeApp.alert(e.localizedDescription) } }
        }
    }
    var missing: String { Tf("Внутри «Пуска» нет приложения «%@»: запустите «Пуск» из собранного пакета", title) }

    static func alert(_ text: String) {
        let a = NSAlert()
        a.alertStyle = .warning
        a.messageText = T("Не получилось")
        a.informativeText = text
        NSApp.activate(ignoringOtherApps: true)
        a.runModal()
    }

    /// Перед обновлением «Пуска» закрываются программы, запущенные прямо из него. Принудительно не завершаются: в них могут быть
    /// несохранённые документы. Возвращает название той, что осталась открытой. Вызывать не из главного потока
    static func closeForUpdate() -> String? {
        let home = Bundle.main.bundleURL.standardizedFileURL.path + "/"
        func inside() -> [(app: OfficeApp, run: NSRunningApplication)] {
            allCases.flatMap { a in a.running.filter { ($0.bundleURL?.standardizedFileURL.path ?? "").hasPrefix(home) }.map { (app: a, run: $0) } }
        }
        let list = inside()
        guard !list.isEmpty else { return nil }
        DispatchQueue.main.sync {
            for x in list { x.run.activate(options: []); x.run.terminate() }
        }
        let deadline = Date().addingTimeInterval(120)
        while Date() < deadline {
            if inside().isEmpty { Thread.sleep(forTimeInterval: 0.5); return nil }
            Thread.sleep(forTimeInterval: 0.3)
        }
        return inside().first?.app.title
    }
}

enum OfficeInstall {
    static let flagKey = "officeInstalledInApplications"
    private static var observer: NSObjectProtocol?

    static var dirs: [URL] {
        [URL(fileURLWithPath: "/Applications", isDirectory: true),
         FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Applications", isDirectory: true)]
    }
    /// Читается из файла каждый раз: Bundle запоминает сведения о папке и после замены программы отвечал бы по-старому
    static func id(of app: URL) -> String? {
        NSDictionary(contentsOf: app.appendingPathComponent("Contents/Info.plist"))?["CFBundleIdentifier"] as? String
    }
    static var isInstalled: Bool { UserDefaults.standard.bool(forKey: flagKey) && OfficeApp.allCases.contains { $0.installedURL != nil } }

    static func isRunning(_ url: URL, _ app: OfficeApp) -> Bool {
        app.running.contains { $0.bundleURL?.standardizedFileURL == url.standardizedFileURL }
    }
    static func isCurrent(_ dest: URL, _ src: URL, _ app: OfficeApp) -> Bool {
        let p = "Contents/MacOS/" + app.rawValue
        return FileManager.default.contentsEqual(atPath: dest.appendingPathComponent(p).path, andPath: src.appendingPathComponent(p).path)
    }

    /// Язык и тема берутся у «Пуска» один раз, дальше у каждой программы свои
    static func adoptSettings(_ app: OfficeApp) {
        let mark = "officeSettingsGiven." + app.rawValue, d = UserDefaults.standard
        guard !d.bool(forKey: mark), let own = UserDefaults(suiteName: app.bundleID) else { return }
        let was = d.persistentDomain(forName: app.bundleID) ?? [:]
        for k in ["appLanguage", "appTheme"] where was[k] == nil {
            if let v = d.string(forKey: k) { own.set(v, forKey: k) }
        }
        d.set(true, forKey: mark)
    }

    /// Ставит или обновляет одну программу. Возвращает текст ошибки, nil — всё получилось
    static func install(_ app: OfficeApp) -> String? {
        guard let src = app.nestedURL else { return app.missing }
        let fm = FileManager.default
        var lastError = "", targets = dirs
        if let e = app.installedURL?.deletingLastPathComponent() { targets = [e] + dirs.filter { $0 != e } }
        for d in targets {
            if !fm.fileExists(atPath: d.path) { try? fm.createDirectory(at: d, withIntermediateDirectories: true) }
            guard fm.isWritableFile(atPath: d.path) else { continue }
            let dest = d.appendingPathComponent(app.appName, isDirectory: true)
            // чужая программа с таким же именем: её не трогаем
            if fm.fileExists(atPath: dest.path), id(of: dest) != app.bundleID {
                lastError = Tf("В «Программах» уже есть другая программа с именем %@", app.appName)
                continue
            }
            if isRunning(dest, app) { return Tf("«%@» сейчас запущена. Закройте её и повторите.", app.title) }
            let tmp = d.appendingPathComponent("." + app.rawValue + ".new.app", isDirectory: true)
            try? fm.removeItem(at: tmp)
            do {
                try fm.copyItem(at: src, to: tmp)
                let p = Process()
                p.executableURL = URL(fileURLWithPath: "/usr/bin/xattr")
                p.arguments = ["-dr", "com.apple.quarantine", tmp.path]
                if (try? p.run()) != nil { p.waitUntilExit() }
                if fm.fileExists(atPath: dest.path) { _ = try fm.replaceItemAt(dest, withItemAt: tmp) } else { try fm.moveItem(at: tmp, to: dest) }
                LSRegisterURL(dest as CFURL, true)
                return nil
            } catch {
                try? fm.removeItem(at: tmp)
                lastError = error.localizedDescription
            }
        }
        return lastError.isEmpty ? T("Нет прав записи в «Программы»") : lastError
    }

    /// При запуске «Пуска» (в том числе после обновления): устаревшие копии заменяются вложенными. Запущенные ждут, пока их закроют.
    /// Удалённую вручную копию программа не возвращает
    static func syncIfNeeded() {
        guard UserDefaults.standard.bool(forKey: flagKey) else { return }
        DispatchQueue.global(qos: .utility).async {
            let here = OfficeApp.allCases.compactMap { a in a.installedURL.map { (app: a, url: $0) } }
            if here.isEmpty { UserDefaults.standard.set(false, forKey: flagKey); return }
            var wait = false, changed = false
            for x in here {
                guard let src = x.app.nestedURL, !isCurrent(x.url, src, x.app) else { continue }
                if isRunning(x.url, x.app) { wait = true } else if install(x.app) == nil { changed = true }
            }
            DispatchQueue.main.async {
                if changed { Store.current?.rescan() }
                if wait { waitForQuit() }
            }
        }
    }
    private static func waitForQuit() {
        guard observer == nil else { return }
        observer = NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didTerminateApplicationNotification, object: nil, queue: .main) { n in
            guard let app = n.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
                  let id = app.bundleIdentifier, OfficeApp.allCases.contains(where: { $0.bundleID == id }) else { return }
            if let o = observer { NSWorkspace.shared.notificationCenter.removeObserver(o); observer = nil }
            syncIfNeeded()
        }
    }

    /// Выключатель в настройках; результат на главном потоке (nil — получилось, иначе текст ошибки)
    static func setEnabled(_ on: Bool, done: @escaping (String?) -> Void) {
        DispatchQueue.global(qos: .userInitiated).async {
            var err: String?
            if on {
                for a in OfficeApp.allCases {
                    adoptSettings(a)
                    if let e = install(a) { err = e; break }
                }
                // часть программ уже на месте: они тоже должны обновляться
                if OfficeApp.allCases.contains(where: { $0.installedURL != nil }) { UserDefaults.standard.set(true, forKey: flagKey) }
            } else {
                let here = OfficeApp.allCases.compactMap { a in a.installedURL.map { (app: a, url: $0) } }
                if let x = here.first(where: { isRunning($0.url, $0.app) }) {
                    err = Tf("«%@» сейчас запущена. Закройте её и повторите.", x.app.title)
                } else {
                    for x in here {
                        do { try FileManager.default.trashItem(at: x.url, resultingItemURL: nil) } catch { err = error.localizedDescription; break }
                    }
                    if err == nil { UserDefaults.standard.set(false, forKey: flagKey) }
                }
            }
            DispatchQueue.main.async { Store.current?.rescan(); done(err) }
        }
    }
}
