import Foundation
import AppKit

// macOS 27.3 и новее: программам с разрешением «System & App Protection Override» (раньше «Универсальный доступ») система
// показывает в строке меню синюю плашку Live Activity, а если её скрыть — белую запасную иконку, которую в настройках не выключить.
// «Пуск» прячет обе:
//  • плашку — запрещает агенту Live Activity в настройках службы liveactivitiesd (AppAuthorizationRecords) и перезапускает её;
//    при выключении запись возвращается как была, сама плашка появляется после выхода из системы и входа;
//  • иконку — как Disbar, applewtf и QuietAX: NSStatusItem VisibleCC Item-0 = false у com.apple.accessibility.AXVisualSupportAgent
//    (для этого Mac и для всех) и isAllowed = false у её записи в trackedApplications списка строки меню Control Center
//    (~/Library/Group Containers/group.com.apple.controlcenter). MenuBarAgent убирает иконку только при переходе true → false,
//    поэтому после перезагрузки, сна и разблокировки запись «перещёлкивается» (true, затем false).
// Пишется только в эти настройки; системные файлы и SIP не трогаются.

enum ActivityIcon {
    static let agentID = "com.apple.accessibility.AXVisualSupportAgent"
    private static let ccApp = "group.com.apple.controlcenter" as CFString
    private static let key = "hideActivityIcon"
    private static var ccContainer: String {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Group Containers/group.com.apple.controlcenter").path
    }

    /// Только macOS 27.3 и новее: раньше такой иконки нет
    static var available: Bool {
        ProcessInfo.processInfo.isOperatingSystemAtLeast(OperatingSystemVersion(majorVersion: 27, minorVersion: 3, patchVersion: 0))
    }

    static var enabled: Bool {
        get { UserDefaults.standard.bool(forKey: key) }
        set { UserDefaults.standard.set(newValue, forKey: key) }
    }

    // MARK: журнал (~/Library/Logs/Pusk-ActivityIcon.log)

    static func log(_ m: String) {
        let url = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Logs/Pusk-ActivityIcon.log")
        let df = DateFormatter(); df.dateFormat = "yyyy-MM-dd HH:mm:ss"
        let line = df.string(from: Date()) + " " + m + "\n"
        if let a = try? FileManager.default.attributesOfItem(atPath: url.path), ((a[.size] as? NSNumber)?.intValue ?? 0) > 300_000 {
            try? FileManager.default.removeItem(at: url)
        }
        if !FileManager.default.fileExists(atPath: url.path) { FileManager.default.createFile(atPath: url.path, contents: nil) }
        if let h = try? FileHandle(forWritingTo: url) { _ = try? h.seekToEnd(); try? h.write(contentsOf: Data(line.utf8)); try? h.close() }
    }

    /// Короткое описание значения для журнала
    private static func brief(_ x: Any, depth: Int = 0) -> String {
        if depth > 3 { return "…" }
        if let s = x as? String { return "\"" + s + "\"" }
        if let b = x as? Bool { return b ? "true" : "false" }
        if let n = x as? NSNumber { return n.stringValue }
        if let d = x as? Data { return "<data \(d.count)>" }
        if let a = x as? [Any] { return "[" + a.prefix(6).map { brief($0, depth: depth + 1) }.joined(separator: ", ") + (a.count > 6 ? ", … \(a.count)" : "") + "]" }
        if let d = x as? [String: Any] { return "{" + d.keys.sorted().map { $0 + ": " + brief(d[$0]!, depth: depth + 1) }.joined(separator: ", ") + "}" }
        return String(describing: type(of: x))
    }

    // MARK: настройки в контейнере группы (закрытые функции CoreFoundation, как у Barback и Disbar)

    private typealias CopyFn = @convention(c) (CFString, CFString, CFString, CFString, CFString) -> Unmanaged<CFPropertyList>?
    private typealias SetFn = @convention(c) (CFString, CFPropertyList?, CFString, CFString, CFString, CFString) -> Void
    private typealias SyncFn = @convention(c) (CFString, CFString, CFString, CFString) -> DarwinBoolean

    private static let cf = dlopen(nil, RTLD_NOW)
    private static let copyFn: CopyFn? = dlsym(cf, "_CFPreferencesCopyValueWithContainer").map { unsafeBitCast($0, to: CopyFn.self) }
    private static let setFn: SetFn? = dlsym(cf, "_CFPreferencesSetValueWithContainer").map { unsafeBitCast($0, to: SetFn.self) }
    private static let syncFn: SyncFn? = dlsym(cf, "_CFPreferencesSynchronizeWithContainer").map { unsafeBitCast($0, to: SyncFn.self) }

    private static func readTracked(verbose: Bool = false) -> Any? {
        guard let copy = copyFn else { log("нет _CFPreferencesCopyValueWithContainer"); return nil }
        guard let v = copy("trackedApplications" as CFString, ccApp, kCFPreferencesCurrentUser, kCFPreferencesAnyHost, ccContainer as CFString)?.takeRetainedValue() else {
            if verbose { log("trackedApplications не прочитан (нет доступа к настройкам Control Center или ключа нет)") }
            return nil
        }
        guard let data = v as? Data else {
            if verbose { log("trackedApplications не данные: " + brief(v)) }
            return v      // вдруг система хранит список как есть
        }
        let obj = try? PropertyListSerialization.propertyList(from: data, options: [.mutableContainersAndLeaves], format: nil)
        if verbose {
            if let arr = obj as? [Any] {
                log("trackedApplications: \(arr.count) элементов")
                for (i, x) in arr.enumerated() where mentionsAgent(x) || (i > 0 && mentionsAgent(arr[i - 1])) {
                    log("  [\(i)] " + brief(x))
                }
                if !arr.contains(where: { mentionsAgent($0) }) {
                    log("  записи AXVisualSupportAgent нет. Ключи списка:")
                    for i in stride(from: 0, to: arr.count, by: 2) {
                        let allowed = (i + 1 < arr.count ? (arr[i + 1] as? [String: Any])?["isAllowed"] as? Bool : nil).map { $0 ? "да" : "нет" } ?? "?"
                        log("    " + brief(arr[i]) + " — разрешено: " + allowed)
                    }
                }
            } else {
                log("trackedApplications разобрать не удалось: " + (obj.map { brief($0) } ?? "nil"))
            }
        }
        return obj
    }

    private static func writeTracked(_ obj: Any) -> Bool {
        guard let set = setFn, let sync = syncFn,
              let data = try? PropertyListSerialization.data(fromPropertyList: obj, format: .binary, options: 0) else { log("запись: нет функций или не собрать данные"); return false }
        set("trackedApplications" as CFString, data as CFData, ccApp, kCFPreferencesCurrentUser, kCFPreferencesAnyHost, ccContainer as CFString)
        let ok = sync(ccApp, kCFPreferencesCurrentUser, kCFPreferencesAnyHost, ccContainer as CFString).boolValue
        let back = readTracked().flatMap { agentAllowed($0) }
        log("запись trackedApplications: синхронизация \(ok ? "да" : "нет"), теперь isAllowed = " + (back.map { $0 ? "true" : "false" } ?? "?"))
        return ok
    }

    private static func mentionsAgent(_ x: Any) -> Bool {
        if let s = x as? String { return s == agentID || s.contains("AXVisualSupportAgent") }
        if let d = x as? [String: Any] { return d.values.contains { mentionsAgent($0) } }
        if let a = x as? [Any] { return a.contains { mentionsAgent($0) } }
        return false
    }

    /// Запись иконки в списке строки меню: список — словарь Swift, сохранённый плоским массивом [ключ, значение, …]
    private static func agentAllowed(_ obj: Any) -> Bool? {
        guard let arr = obj as? [Any] else { return nil }
        for (i, x) in arr.enumerated() {
            guard let d = x as? [String: Any], let allowed = d["isAllowed"] as? Bool else { continue }
            if mentionsAgent(d) || (i > 0 && mentionsAgent(arr[i - 1])) { return allowed }
        }
        return nil
    }

    private static func setAgentAllowed(_ obj: Any, _ on: Bool) -> Any? {
        guard var arr = obj as? [Any] else { return nil }
        var changed = false
        for i in arr.indices {
            guard var d = arr[i] as? [String: Any], d["isAllowed"] is Bool else { continue }
            if mentionsAgent(d) || (i > 0 && mentionsAgent(arr[i - 1])) {
                d["isAllowed"] = on
                arr[i] = d
                changed = true
            }
        }
        return changed ? arr : nil
    }

    // MARK: применение

    private static func setStatusItem(visible: Bool?) {
        let k = "NSStatusItem VisibleCC Item-0" as CFString, app = agentID as CFString
        let v: CFPropertyList? = visible.map { $0 ? kCFBooleanTrue : kCFBooleanFalse }
        for host in [kCFPreferencesCurrentHost, kCFPreferencesAnyHost] {
            CFPreferencesSetValue(k, v, app, kCFPreferencesCurrentUser, host)
            CFPreferencesSynchronize(app, kCFPreferencesCurrentUser, host)
        }
    }

    private static func pkill(_ name: String) {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/pkill")
        p.arguments = ["-x", name]
        p.standardOutput = FileHandle.nullDevice
        p.standardError = FileHandle.nullDevice
        try? p.run()
        p.waitUntilExit()
    }

    // MARK: плашка — системный запрет Live Activity для агента (liveactivitiesd, AppAuthorizationRecords)

    private static let la = "com.apple.liveactivitiesd" as CFString
    private static let laKey = "AppAuthorizationRecords" as CFString
    private static let beforeKey = "hideActivityIcon.recordBefore"

    private static func records() -> [String: Any] { CFPreferencesCopyAppValue(laKey, la) as? [String: Any] ?? [:] }

    private static func writeRecords(_ recs: [String: Any]) {
        CFPreferencesSetValue(laKey, recs as CFDictionary, la, kCFPreferencesCurrentUser, kCFPreferencesAnyHost)
        CFPreferencesSynchronize(la, kCFPreferencesCurrentUser, kCFPreferencesAnyHost)
    }

    /// Скрыть синюю плашку. Службы перезапускаются, только если запрета ещё нет
    static func hidePill() {
        cleanHiddenList()
        var recs = records()
        let now = (recs[agentID] as? NSNumber)?.boolValue
        guard now != false else { return }
        if UserDefaults.standard.string(forKey: beforeKey) == nil {
            UserDefaults.standard.set(now == nil ? "absent" : "allowed", forKey: beforeKey)
        }
        recs[agentID] = false
        writeRecords(recs)
        log("плашка: агенту запрещён Live Activity, записалось: " + ((records()[agentID] as? NSNumber)?.boolValue == false ? "да" : "нет"))
        pkill("liveactivitiesd")
        pkill("AXVisualSupportAgent")
        // агент при запуске заново показывает белую иконку
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) { _ = hideIconOnly(pulse: true) }
    }

    /// Вернуть запись как была (плашка появится после выхода из системы и входа)
    private static func restorePill() {
        cleanHiddenList()
        let before = UserDefaults.standard.string(forKey: beforeKey)
        UserDefaults.standard.removeObject(forKey: beforeKey)
        var recs = records()
        guard (recs[agentID] as? NSNumber)?.boolValue == false else { return }
        if before == "allowed" { recs[agentID] = true } else { recs.removeValue(forKey: agentID) }
        writeRecords(recs)
        pkill("liveactivitiesd")
        log("плашка: запрет снят")
    }

    /// Убрать то, что прежние сборки добавили в список скрытых плашек универсального доступа
    private static func cleanHiddenList() {
        let addedKey = "hideActivityIcon.hiddenAdded"
        let mine = Set(UserDefaults.standard.stringArray(forKey: addedKey) ?? [])
        guard !mine.isEmpty else { return }
        UserDefaults.standard.removeObject(forKey: addedKey)
        let ua = "com.apple.universalaccess" as CFString, k = "APIUsageLiveActivityHiddenClients" as CFString
        guard let cur = CFPreferencesCopyAppValue(k, ua) as? [String] else { return }
        let left = cur.filter { !mine.contains($0) }
        CFPreferencesSetAppValue(k, (left.isEmpty ? nil : left as CFArray), ua)
        CFPreferencesAppSynchronize(ua)
        log("плашка: прежние записи убраны из списка скрытых")
    }

    /// Убрать иконку. pulse — сначала разрешить, потом запретить: после перезапуска строки меню иконка появляется заново,
    /// хотя в списке она уже запрещена, и исчезает только при переходе true → false.
    /// Возвращает false, если список строки меню не удалось прочитать или записать (нет доступа)
    @discardableResult
    static func hide(pulse: Bool) -> Bool {
        setStatusItem(visible: false)
        hidePill()
        log("скрыть (перещёлкнуть: \(pulse ? "да" : "нет")), macOS " + ProcessInfo.processInfo.operatingSystemVersionString)
        guard let obj = readTracked(verbose: true) else { return false }
        guard let allowed = agentAllowed(obj) else {
            // записи нет: добавляем её так же, как система записывает программы (ключ — {bundle: {_0: id}}), сначала разрешённой
            guard var arr = obj as? [Any] else { return false }
            let loc: [String: Any] = ["bundle": ["_0": agentID]]
            arr.append(loc)
            arr.append(["isAllowed": true, "location": loc, "menuItemLocations": [loc]] as [String: Any])
            log("иконки в списке нет — добавляю запись")
            UserDefaults.standard.set(true, forKey: "hideActivityIcon.addedEntry")
            guard writeTracked(arr) else { return false }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) {
                if let o = readTracked(), let off = setAgentAllowed(o, false) { _ = writeTracked(off) }
            }
            return true
        }
        if allowed {
            guard let off = setAgentAllowed(obj, false) else { return false }
            return writeTracked(off)
        }
        if pulse, let on = setAgentAllowed(obj, true), writeTracked(on) {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) {
                if let o = readTracked(), let off = setAgentAllowed(o, false) { _ = writeTracked(off) }
            }
        }
        return true
    }

    /// Только белая иконка (после перезапуска агента)
    @discardableResult
    private static func hideIconOnly(pulse: Bool) -> Bool {
        setStatusItem(visible: false)
        guard let obj = readTracked(), agentAllowed(obj) != nil else { return false }
        if let on = setAgentAllowed(obj, true), writeTracked(on) {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) {
                if let o = readTracked(), let off = setAgentAllowed(o, false) { _ = writeTracked(off) }
            }
        }
        return true
    }

    /// Вернуть как было: иконка разрешена, плашка — по настройкам системы
    static func restore() {
        setStatusItem(visible: nil)
        // список строки меню — как было: свою запись убираем совсем, системную снова разрешаем
        if let obj = readTracked() {
            if UserDefaults.standard.bool(forKey: "hideActivityIcon.addedEntry"), var arr = obj as? [Any] {
                var out: [Any] = []
                var i = 0
                while i < arr.count {
                    if i + 1 < arr.count, mentionsAgent(arr[i]) { i += 2; continue }
                    out.append(arr[i]); i += 1
                }
                arr = out
                _ = writeTracked(arr)
            } else if let on = setAgentAllowed(obj, true) {
                _ = writeTracked(on)
            }
        }
        UserDefaults.standard.removeObject(forKey: "hideActivityIcon.addedEntry")
        restorePill()
        pkill("AXVisualSupportAgent")                    // последним: после перезапуска агент заново показывает плашку и иконку
    }

    // MARK: слежение

    private static var timer: Timer?
    private static var observers: [NSObjectProtocol] = []

    /// При запуске «Пуска»: если включено — убрать сейчас и следить дальше
    static func start() {
        guard available, enabled else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) { _ = hide(pulse: true) }
        watch()
    }

    private static func watch() {
        guard timer == nil else { return }
        // на случай, если строка меню перезапустилась сама: раз в минуту читаем одну настройку (сон, разблокировку и запуск ловят события).
        // Допуск даёт системе объединить пробуждения с другими таймерами — для батареи это почти ничего
        let t = Timer(timeInterval: 60, repeats: true) { _ in
            if let o = readTracked(), agentAllowed(o) == true { _ = hide(pulse: false) } else { hidePill() }
        }
        t.tolerance = 20
        RunLoop.main.add(t, forMode: .common)
        timer = t
        let later: (Notification) -> Void = { _ in DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { _ = hide(pulse: true) } }
        observers.append(NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main, using: later))
        observers.append(DistributedNotificationCenter.default().addObserver(forName: Notification.Name("com.apple.screenIsUnlocked"), object: nil, queue: .main, using: later))
    }

    private static func unwatch() {
        timer?.invalidate(); timer = nil
        for o in observers {
            NSWorkspace.shared.notificationCenter.removeObserver(o)
            DistributedNotificationCenter.default().removeObserver(o)
        }
        observers.removeAll()
    }

    /// Выключатель в настройках
    static func set(_ on: Bool) {
        enabled = on
        guard available else { return }
        if on {
            if !hide(pulse: true) { askAccess() }
            watch()
        } else {
            unwatch()
            restore()
        }
    }

    /// Нет доступа к настройкам строки меню: просим один раз указать папку (так macOS разрешает «Пуску» её менять)
    private static func askAccess() {
        let al = NSAlert()
        al.messageText = T("Нужен доступ к настройкам строки меню")
        al.informativeText = T("Чтобы убрать иконку, «Пуск» меняет одну запись в списке строки меню. В следующем окне просто нажмите «Разрешить» — папка уже выбрана. Если macOS спросит о доступе к данным других программ, разрешите.")
        al.addButton(withTitle: T("Продолжить"))
        al.addButton(withTitle: T("Отмена"))
        guard al.runModal() == .alertFirstButtonReturn else { return }
        let p = NSOpenPanel()
        p.canChooseDirectories = true
        p.canChooseFiles = false
        p.allowsMultipleSelection = false
        p.directoryURL = URL(fileURLWithPath: ccContainer + "/Library/Preferences")
        p.prompt = T("Разрешить")
        p.message = T("Папка настроек строки меню (Control Center)")
        guard p.runModal() == .OK else { return }
        if !hide(pulse: true) {
            let e = NSAlert()
            e.messageText = T("Иконку убрать не удалось")
            e.informativeText = T("macOS не дала изменить список строки меню. Плашка «Эфира активности» скрыта; иконка может исчезнуть после выхода из системы.")
            e.runModal()
        }
    }
}
