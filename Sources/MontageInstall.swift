import AppKit
import CoreServices

// «Монтаж» в «Программах». Приложение «Монтаж» лежит внутри «Пуска» (Contents/Applications/Montage.app). Инструмент копирует его
// в /Applications (если туда нельзя писать — в ~/Applications): оно появляется в меню «Пуск» в разделе «Медиа» (категория «Видео»),
// в Launchpad и Spotlight, а «Видео монтаж» в «Пуске» запускает уже его. Настройки не переносятся: у «Монтажа» свой
// идентификатор, поэтому они лежат в одном месте, откуда бы он ни запускался (язык и тема берутся у «Пуска» при первом запуске).
// При обновлении «Пуска» копия обновляется сама, как только «Монтаж» не запущен.

enum MontageInstall {
    static let flagKey = "montageInstalledInApplications"
    static let appName = "Montage.app"
    private static var observer: NSObjectProtocol?

    private static var dirs: [URL] {
        [URL(fileURLWithPath: "/Applications", isDirectory: true),
         FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Applications", isDirectory: true)]
    }

    /// Копия «Монтажа» в «Программах» (nil — её там нет)
    static var installedURL: URL? {
        for d in dirs {
            let u = d.appendingPathComponent(appName, isDirectory: true)
            if FileManager.default.fileExists(atPath: u.path), Bundle(url: u)?.bundleIdentifier == MontageLauncher.bundleID { return u }
        }
        return nil
    }

    static var isInstalled: Bool { installedURL != nil }

    /// Запущена ли копия по этому адресу
    private static func isRunning(_ url: URL) -> Bool {
        NSRunningApplication.runningApplications(withBundleIdentifier: MontageLauncher.bundleID)
            .contains { $0.bundleURL?.standardizedFileURL == url.standardizedFileURL }
    }

    /// Копия совпадает с вложенной (исполняемый файл тот же)?
    private static func isCurrent(_ dest: URL, _ src: URL) -> Bool {
        let a = dest.appendingPathComponent("Contents/MacOS/Montage").path, b = src.appendingPathComponent("Contents/MacOS/Montage").path
        return FileManager.default.contentsEqual(atPath: a, andPath: b)
    }

    /// Ставит или обновляет копию. Блокирует поток — вызывать не из главного
    static func install() -> Result<URL, MontageInstallError> {
        guard let src = MontageLauncher.nestedURL else { return .failure(.init(T("Внутри «Пуска» нет приложения «Монтаж»: запустите «Пуск» из собранного пакета"))) }
        let fm = FileManager.default
        var lastError = ""
        let existing = installedURL
        var targets = dirs
        if let e = existing { targets = [e.deletingLastPathComponent()] + dirs.filter { $0 != e.deletingLastPathComponent() } }
        for d in targets {
            if !fm.fileExists(atPath: d.path) { try? fm.createDirectory(at: d, withIntermediateDirectories: true) }
            guard fm.isWritableFile(atPath: d.path) else { continue }
            let dest = d.appendingPathComponent(appName, isDirectory: true)
            if isRunning(dest) { return .failure(.init(T("«Монтаж» сейчас запущен. Закройте его и повторите."))) }
            let tmp = d.appendingPathComponent(".Montage.new.app", isDirectory: true)
            try? fm.removeItem(at: tmp)
            do {
                try fm.copyItem(at: src, to: tmp)
                // копия из скачанного «Пуска» может нести отметку карантина: без неё Mac не спрашивает подтверждение при первом запуске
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

    /// Убирает копию (в Корзину) и перестаёт её обновлять
    static func uninstall() -> Result<Void, MontageInstallError> {
        guard let u = installedURL else { UserDefaults.standard.set(false, forKey: flagKey); return .success(()) }
        if isRunning(u) { return .failure(.init(T("«Монтаж» сейчас запущен. Закройте его и повторите."))) }
        do {
            try FileManager.default.trashItem(at: u, resultingItemURL: nil)
            UserDefaults.standard.set(false, forKey: flagKey)
            DispatchQueue.main.async { Store.current?.rescan() }
            return .success(())
        } catch { return .failure(.init(error.localizedDescription)) }
    }

    /// При запуске «Пуска» (в том числе после обновления): если копия в «Программах» устарела, заменяет её вложенной.
    /// Пока «Монтаж» запущен, ждёт, когда его закроют
    static func syncIfNeeded() {
        guard UserDefaults.standard.bool(forKey: flagKey) else { return }
        DispatchQueue.global(qos: .utility).async {
            guard let dest = installedURL else { UserDefaults.standard.set(false, forKey: flagKey); return }   // копию удалили вручную: не возвращаем
            guard let src = MontageLauncher.nestedURL, !isCurrent(dest, src) else { return }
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
                  app.bundleIdentifier == MontageLauncher.bundleID else { return }
            if let o = observer { NSWorkspace.shared.notificationCenter.removeObserver(o); observer = nil }
            DispatchQueue.global(qos: .utility).async { syncIfNeeded() }
        }
    }

    // MARK: выключатель в настройках

    /// Включает или выключает значок; результат — на главном потоке (nil — всё получилось, иначе текст ошибки)
    static func setEnabled(_ on: Bool, done: @escaping (String?) -> Void) {
        DispatchQueue.global(qos: .userInitiated).async {
            var err: String?
            if on { if case .failure(let e) = install() { err = e.message } }
            else if case .failure(let e) = uninstall() { err = e.message }
            DispatchQueue.main.async { done(err) }
        }
    }
}

struct MontageInstallError: Error {
    let message: String
    init(_ m: String) { message = m }
}
