import SwiftUI
import AppKit
import Carbon.HIToolbox
import ApplicationServices

// MARK: - «Горячие клавиши»
//
// Три вкладки: «Нажми и узнай» (что значит нажатое сочетание: системное действие, пункт меню последней программы,
// сочетание «Пуска»), «Системные» (все системные сочетания с поиском, переназначением, отключением и возвратом
// стандартного) и «Текущая программа» (сочетания из меню программы, которая была на переднем плане).
// Сочетания текущей программы по ⌃⌥H выходят отдельным окошком поверх всех окон; Esc закрывает.
// Системные сочетания лежат в настройках com.apple.symbolichotkeys: читаются и пишутся оттуда же, где их хранят
// «Системные настройки».

// MARK: Названия клавиш

enum KeyNames {
    static let table: [Int: String] = [
        0: "A", 1: "S", 2: "D", 3: "F", 4: "H", 5: "G", 6: "Z", 7: "X", 8: "C", 9: "V", 11: "B", 12: "Q", 13: "W",
        14: "E", 15: "R", 16: "Y", 17: "T", 18: "1", 19: "2", 20: "3", 21: "4", 22: "6", 23: "5", 24: "=", 25: "9",
        26: "7", 27: "-", 28: "8", 29: "0", 30: "]", 31: "O", 32: "U", 33: "[", 34: "I", 35: "P", 36: "↩", 37: "L",
        38: "J", 39: "'", 40: "K", 41: ";", 42: "\\", 43: ",", 44: "/", 45: "N", 46: "M", 47: ".", 48: "⇥", 49: "Space",
        50: "`", 51: "⌫", 53: "⎋", 117: "⌦", 115: "↖", 116: "⇞", 119: "↘", 121: "⇟", 123: "←", 124: "→", 125: "↓", 126: "↑",
        122: "F1", 120: "F2", 99: "F3", 118: "F4", 96: "F5", 97: "F6", 98: "F7", 100: "F8", 101: "F9", 109: "F10",
        103: "F11", 111: "F12", 105: "F13", 107: "F14", 113: "F15"
    ]
    /// Клавиши, у которых система добавляет к сочетанию флаг fn (стрелки, F-клавиши, навигация)
    static let fnKeys: Set<Int> = [122, 120, 99, 118, 96, 97, 98, 100, 101, 109, 103, 111, 105, 107, 113,
                                   123, 124, 125, 126, 115, 116, 117, 119, 121]
    static let fnFlag = 8388608

    static func name(_ code: Int) -> String? { table[code] }

    static func glyphs(raw: Int) -> String {
        var s = ""
        if raw & 262144 != 0 { s += "⌃" }
        if raw & 524288 != 0 { s += "⌥" }
        if raw & 131072 != 0 { s += "⇧" }
        if raw & 1048576 != 0 { s += "⌘" }
        return s
    }

    /// Код символа для настроек системных сочетаний (65535 — у клавиши нет символа)
    static func ascii(_ code: Int) -> Int {
        switch code {
        case 49: return 32
        case 36: return 13
        case 48: return 9
        default:
            if let n = table[code], n.unicodeScalars.count == 1, let v = n.lowercased().unicodeScalars.first?.value, v < 128 { return Int(v) }
            return 65535
        }
    }
}

struct Chord: Equatable {
    var code: Int
    var mods: Int     // только ⇧⌃⌥⌘ в битах NSEvent.ModifierFlags
    static let mask = 131072 | 262144 | 524288 | 1048576
    var title: String { KeyNames.glyphs(raw: mods) + (KeyNames.name(code) ?? "?") }
}

// MARK: Перехват нажатого сочетания

/// Ловит сочетание, не давая системе его выполнить (пока окно «Пуска» на переднем плане). Без доступа к управлению
/// компьютером видит только то, что не занято системой.
final class ChordRecorder {
    static let shared = ChordRecorder()
    private var tap: CFMachPort?
    private var source: CFRunLoopSource?
    private var monitor: Any?
    private var handler: ((Chord) -> Void)?
    private var idle: Timer?
    private(set) var active = false

    var fullAccess: Bool { AXIsProcessTrusted() }

    func start(_ h: @escaping (Chord) -> Void) {
        stop()
        handler = h
        active = true
        let mask = CGEventMask(1 << CGEventType.keyDown.rawValue)
        if AXIsProcessTrusted(),
           let t = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap,
                                     eventsOfInterest: mask, callback: { _, type, event, _ in
            if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
                if let t = ChordRecorder.shared.tap { CGEvent.tapEnable(tap: t, enable: true) }
                return Unmanaged.passUnretained(event)
            }
            guard type == .keyDown else { return Unmanaged.passUnretained(event) }
            // ловим только пока «Пуск» на переднем плане: иначе клавиши уходят в другие программы как обычно
            guard NSWorkspace.shared.frontmostApplication?.processIdentifier == getpid() else { return Unmanaged.passUnretained(event) }
            let code = Int(event.getIntegerValueField(.keyboardEventKeycode))
            let flags = Int(event.flags.rawValue)
            DispatchQueue.main.async { ChordRecorder.shared.deliver(code: code, flags: flags) }
            return nil
        }, userInfo: nil) {
            tap = t
            source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, t, 0)
            CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
            CGEvent.tapEnable(tap: t, enable: true)
        } else {
            monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] e in
                self?.deliver(code: Int(e.keyCode), flags: Int(e.modifierFlags.rawValue))
                return nil
            }
        }
        // страховка: перехват не должен остаться включённым навсегда
        idle?.invalidate()
        idle = Timer.scheduledTimer(withTimeInterval: 120, repeats: false) { [weak self] _ in self?.stop() }
    }

    func stop() {
        idle?.invalidate(); idle = nil
        if let t = tap { CGEvent.tapEnable(tap: t, enable: false); CFMachPortInvalidate(t) }
        if let s = source { CFRunLoopRemoveSource(CFRunLoopGetMain(), s, .commonModes) }
        tap = nil; source = nil
        if let m = monitor { NSEvent.removeMonitor(m); monitor = nil }
        handler = nil
        active = false
    }

    private func deliver(code: Int, flags: Int) {
        idle?.invalidate()
        idle = Timer.scheduledTimer(withTimeInterval: 120, repeats: false) { [weak self] _ in self?.stop() }
        handler?(Chord(code: code, mods: flags & Chord.mask))
    }
}

// MARK: Системные сочетания

struct SysHotkey: Identifiable {
    var id: Int
    var name: String
    var enabled: Bool
    var ascii: Int
    var code: Int
    var mods: Int
    var known: Bool
    var hasKey: Bool { code != 65535 }
    /// Сочетания старых версий: запись в настройках осталась включённой, но система их не выполняет
    static let obsoleteIDs: Set<Int> = [34, 35, 37, 51, 62, 63, 73, 75, 76, 80, 82]
    var obsolete: Bool { SysHotkey.obsoleteIDs.contains(id) }
    var title: String { hasKey ? KeyNames.glyphs(raw: mods) + (KeyNames.name(code) ?? "?") : "—" }
}

enum SystemHotkeys {
    private static let domain = "com.apple.symbolichotkeys" as CFString
    private static let key = "AppleSymbolicHotKeys" as CFString

    /// Названия известных сочетаний; остальные показываются по номеру
    static var names: [Int: String] {
        var n: [Int: String] = [
            7: T("Фокус на строку меню"), 8: T("Фокус на Dock"), 9: T("Фокус на активное или следующее окно"),
            10: T("Фокус на панель инструментов окна"), 11: T("Фокус на плавающее окно"),
            12: T("Клавиатурный доступ: включить или выключить"), 13: T("Клавиатурный доступ: способ перехода Tab"),
            15: T("Увеличение: включить или выключить"), 17: T("Увеличить масштаб"), 19: T("Уменьшить масштаб"),
            27: T("Переключить окна программы (⌘`)"),
            28: T("Снимок экрана в файл"), 29: T("Снимок экрана в буфер обмена"),
            30: T("Снимок области в файл"), 31: T("Снимок области в буфер обмена"),
            32: "Mission Control", 33: T("Окна программы"), 36: T("Показать рабочий стол"),
            52: T("Автоскрытие Dock"), 57: T("Фокус на значки в строке меню"),
            60: T("Предыдущий источник ввода"), 61: T("Следующий источник в меню ввода"),
            64: T("Поиск Spotlight"), 65: T("Окно поиска Finder"),
            79: T("Рабочий стол слева"), 81: T("Рабочий стол справа"),
            98: T("Меню «Справка»"), 160: "Launchpad", 163: T("Пункт управления: уведомления"),
            175: T("Не беспокоить"), 184: T("Снимки и запись экрана"), 190: T("Быстрая заметка"),
            21: T("Универсальный доступ: инвертировать цвета"), 23: T("Увеличение: сглаживание изображения"), 25: T("Универсальный доступ: повысить контрастность"), 26: T("Универсальный доступ: понизить контрастность"), 59: T("VoiceOver: включить или выключить"), 53: T("Экран: уменьшить яркость"), 55: T("Экран: уменьшить яркость (с ⌥ — настройки мониторов)"), 54: T("Экран: увеличить яркость"), 56: T("Экран: увеличить яркость (с ⌥ — настройки мониторов)"), 34: T("Mission Control, замедленно (устарело)"), 35: T("Окна программы, замедленно (устарело)"), 37: T("Показать рабочий стол, замедленно (устарело)"), 51: T("Фокус на боковую панель окна (устарело)"), 80: T("Рабочий стол слева, замедленно (устарело)"), 82: T("Рабочий стол справа, замедленно (устарело)"), 70: T("Словарь: справка по слову под курсором"), 62: T("Dashboard (устарело: удалён в macOS Catalina)"), 63: T("Dashboard, замедленно (устарело)"), 73: T("Front Row (устарело)"), 75: T("Обзор рабочих столов Spaces (устарело)"), 76: T("Обзор рабочих столов Spaces, замедленно (устарело)")
        ]
        for i in 0..<10 { n[118 + i] = Tf("Рабочий стол %@", "\(i + 1)") }
        return n
    }

    /// Стандартные значения (ascii, код клавиши, модификаторы) для известных сочетаний
    static let defaults: [Int: [Int]] = {
        var d: [Int: [Int]] = [
            27: [96, 50, 1048576], 28: [51, 20, 1179648], 29: [51, 20, 1441792], 30: [52, 21, 1179648], 31: [52, 21, 1441792],
            32: [65535, 126, 8650752], 33: [65535, 125, 8650752], 36: [65535, 103, 8388608], 52: [100, 2, 1572864],
            60: [32, 49, 262144], 61: [32, 49, 786432], 64: [32, 49, 1048576], 65: [32, 49, 1572864],
            79: [65535, 123, 8650752], 81: [65535, 124, 8650752], 184: [53, 23, 1179648]
        ]
        let digits: [(Int, Int)] = [(49, 18), (50, 19), (51, 20), (52, 21), (53, 23), (54, 22), (55, 26), (56, 28), (57, 25), (48, 29)]
        for (i, p) in digits.enumerated() { d[118 + i] = [p.0, p.1, 262144] }
        return d
    }()

    /// Какие из известных сочетаний включены в системе по умолчанию
    private static let onByDefault: Set<Int> = [27, 28, 29, 30, 31, 32, 33, 36, 52, 60, 64, 79, 81, 184]

    private static func all() -> [String: Any] {
        CFPreferencesAppSynchronize(domain)
        return (CFPreferencesCopyAppValue(key, domain) as? [String: Any]) ?? [:]
    }

    static func load() -> [SysHotkey] {
        let nm = names
        var out: [SysHotkey] = []
        for (k, v) in all() {
            guard let id = Int(k), let d = v as? [String: Any] else { continue }
            let enabled = (d["enabled"] as? NSNumber)?.boolValue ?? false
            let val = d["value"] as? [String: Any]
            let p = (val?["parameters"] as? [NSNumber])?.map { $0.intValue } ?? []
            guard p.count >= 3 else { continue }
            if nm[id] == nil && p[1] == 65535 { continue }
            out.append(SysHotkey(id: id, name: nm[id] ?? Tf("Системное сочетание № %@", "\(id)"), enabled: enabled,
                                 ascii: p[0], code: p[1], mods: p[2], known: nm[id] != nil))
        }
        // Системные настройки записывают сочетание в файл только после первого изменения: до этого его в списке нет
        // (например ⇧⌘5 «Снимки и запись экрана»). Для известных добавляем стандартное значение.
        let present = Set(out.map { $0.id })
        for (id, p) in defaults where !present.contains(id) && nm[id] != nil {
            out.append(SysHotkey(id: id, name: nm[id] ?? "", enabled: onByDefault.contains(id),
                                 ascii: p[0], code: p[1], mods: p[2], known: true))
        }
        return out.sorted { a, b in
            if a.obsolete != b.obsolete { return !a.obsolete }
            if a.known != b.known { return a.known }
            return a.name.localizedCaseInsensitiveCompare(b.name) == .orderedAscending
        }
    }

    private static func origKey(_ id: Int) -> String { "hotkeys.orig.\(id)" }

    /// Первое изменение запоминает исходное значение, чтобы потом вернуть
    private static func rememberOriginal(_ id: Int) {
        let d = UserDefaults.standard
        guard d.array(forKey: origKey(id)) == nil, let h = load().first(where: { $0.id == id }) else { return }
        d.set([h.enabled ? 1 : 0, h.ascii, h.code, h.mods], forKey: origKey(id))
    }

    private static func original(_ id: Int) -> (enabled: Bool, p: [Int])? {
        if let a = UserDefaults.standard.array(forKey: origKey(id)) as? [Int], a.count == 4 { return (a[0] == 1, Array(a[1...3])) }
        if let p = defaults[id] { return (true, p) }
        return nil
    }

    static func canReset(_ h: SysHotkey) -> Bool {
        guard let o = original(h.id) else { return false }
        return o.enabled != h.enabled || o.p[1] != h.code || (o.p[2] & Chord.mask) != (h.mods & Chord.mask)
    }

    private static func write(_ id: Int, enabled: Bool, params: [Int]?) {
        var a = all()
        var entry = (a[String(id)] as? [String: Any]) ?? [:]
        entry["enabled"] = enabled
        if let p = params ?? (entry["value"] == nil ? defaults[id] : nil) {
            entry["value"] = ["parameters": p, "type": "standard"] as [String: Any]
        }
        a[String(id)] = entry
        CFPreferencesSetAppValue(key, a as CFDictionary, domain)
        CFPreferencesAppSynchronize(domain)
        activate()
    }

    static func setEnabled(_ h: SysHotkey, _ on: Bool) {
        rememberOriginal(h.id)
        write(h.id, enabled: on, params: nil)
    }

    static func rebind(_ h: SysHotkey, to c: Chord) {
        rememberOriginal(h.id)
        var mods = c.mods
        if KeyNames.fnKeys.contains(c.code) { mods |= KeyNames.fnFlag }
        write(h.id, enabled: true, params: [KeyNames.ascii(c.code), c.code, mods])
    }

    static func reset(_ h: SysHotkey) {
        guard let o = original(h.id) else { return }
        write(h.id, enabled: o.enabled, params: o.p)
        UserDefaults.standard.removeObject(forKey: origKey(h.id))
    }

    /// Просит систему перечитать настройки сочетаний без выхода из учётной записи
    private static func activate() {
        DispatchQueue.global(qos: .utility).async {
            let p = Process()
            p.executableURL = URL(fileURLWithPath: "/System/Library/PrivateFrameworks/SystemAdministration.framework/Resources/activateSettings")
            p.arguments = ["-u"]
            try? p.run()
            p.waitUntilExit()
        }
    }
}

// MARK: Сочетания программы (из её меню)

struct AppShortcut: Identifiable {
    let id = UUID()
    let menu: String
    let title: String
    let chord: String
}

enum AppShortcuts {
    private static func attr(_ e: AXUIElement, _ n: String) -> AnyObject? {
        var v: CFTypeRef?
        guard AXUIElementCopyAttributeValue(e, n as CFString, &v) == .success else { return nil }
        return v
    }

    static func read(pid: pid_t) -> [AppShortcut] {
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 1.5)
        guard let any = attr(app, "AXMenuBar"), CFGetTypeID(any) == AXUIElementGetTypeID() else { return [] }
        let bar = any as! AXUIElement
        var out: [AppShortcut] = []
        let tops = (attr(bar, "AXChildren") as? [AXUIElement]) ?? []
        for (i, top) in tops.enumerated() where i > 0 {          // первое меню — системное «Apple»
            let t = attr(top, "AXTitle") as? String ?? ""
            walk(top, path: [t], out: &out)
            if out.count > 1500 { break }
        }
        return out
    }

    private static func walk(_ el: AXUIElement, path: [String], out: inout [AppShortcut]) {
        guard path.count < 6, out.count <= 1500 else { return }
        for ch in (attr(el, "AXChildren") as? [AXUIElement]) ?? [] {
            let role = attr(ch, "AXRole") as? String ?? ""
            if role == "AXMenu" { walk(ch, path: path, out: &out); continue }
            guard role == "AXMenuItem" else { continue }
            let title = attr(ch, "AXTitle") as? String ?? ""
            if title.isEmpty { continue }
            if let c = chord(ch) { out.append(AppShortcut(menu: path.joined(separator: " ▸ "), title: title, chord: c)) }
            walk(ch, path: path + [title], out: &out)
        }
    }

    /// Коды значков клавиш в меню (стрелки, F-клавиши и т. п.), когда у пункта нет символа
    private static let glyphNames: [Int: String] = [
        0x02: "⇥", 0x03: "⇤", 0x04: "⌤", 0x09: "Space", 0x0A: "⌦", 0x0B: "↩", 0x17: "⌫", 0x1B: "⎋", 0x1C: "⌧",
        0x62: "⇞", 0x64: "←", 0x65: "→", 0x66: "↖", 0x68: "↑", 0x69: "↘", 0x6A: "↓", 0x6B: "⇟",
        0x6F: "F1", 0x70: "F2", 0x71: "F3", 0x72: "F4", 0x73: "F5", 0x74: "F6", 0x75: "F7", 0x76: "F8",
        0x77: "F9", 0x78: "F10", 0x79: "F11", 0x7A: "F12", 0x87: "F13", 0x88: "F14", 0x89: "F15"
    ]

    private static func chord(_ el: AXUIElement) -> String? {
        let ch = attr(el, "AXMenuItemCmdChar") as? String ?? ""
        let vk = (attr(el, "AXMenuItemCmdVirtualKey") as? NSNumber)?.intValue ?? 0
        let gl = (attr(el, "AXMenuItemCmdGlyph") as? NSNumber)?.intValue ?? 0
        let m = (attr(el, "AXMenuItemCmdModifiers") as? NSNumber)?.intValue ?? 0
        var key = ""
        if let u = ch.unicodeScalars.first, u.value > 32, u.value != 127 { key = ch.uppercased() }
        else if vk > 0 { key = KeyNames.name(vk) ?? "" }
        else if gl > 0 { key = glyphNames[gl] ?? "" }
        if key.isEmpty { return nil }
        // системные сочетания с клавишей fn (без модификаторов в меню): «Эмодзи и символы», «Во весь экран»
        if m & 8 != 0, m & 7 == 0, key == "E" || key == "F" { return "fn " + key }
        var s = ""
        if m & 4 != 0 { s += "⌃" }
        if m & 2 != 0 { s += "⌥" }
        if m & 1 != 0 { s += "⇧" }
        if m & 8 == 0 { s += "⌘" }
        return s + key
    }
}

/// Последняя программа, которая была на переднем плане (не «Пуск»): её сочетания показывает инструмент
final class FrontApp {
    static let shared = FrontApp()
    private(set) var last: NSRunningApplication?
    private var started = false

    func start() {
        guard !started else { return }
        started = true
        update(NSWorkspace.shared.frontmostApplication)
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { [weak self] n in
            self?.update(n.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)
        }
    }

    private func update(_ a: NSRunningApplication?) {
        guard let a = a, a.processIdentifier != getpid(), a.activationPolicy == .regular else { return }
        last = a
    }

    var target: NSRunningApplication? {
        if let l = last, !l.isTerminated { return l }
        return nil
    }
}

final class AppShortcutsModel: ObservableObject {
    @Published var name = ""
    @Published var icon: NSImage?
    @Published var items: [AppShortcut] = []
    @Published var loading = false
    @Published var trusted = true
    @Published var query = ""
    @Published var hasApp = true
    /// Показывает программу из справочника (не запущенную)
    func loadReference(_ r: RefApp) {
        hasApp = true; trusted = true; loading = false
        name = r.name; bundleID = r.bundle
        icon = NSWorkspace.shared.urlForApplication(withBundleIdentifier: r.bundle).map { NSWorkspace.shared.icon(forFile: $0.path) }
        items = r.items
        note = ""; reloadOverrides()
    }

    /// «Добавить в справочник»: с подтверждением, проверкой повторов и итогом
    func addToReference() {
        // окошко по ⌃⌥H закрывается, чтобы окна подтверждения не мешали
        if let close = beforeSave {
            close()
            DispatchQueue.main.async { [self] in NSApp.activate(ignoringOtherApps: true); doAddToReference() }
        } else {
            doAddToReference()
        }
    }

    private func doAddToReference() {
        guard !bundleID.isEmpty, !items.isEmpty else {
            alert(T("Не добавлено"), items.isEmpty ? Tf("В меню программы «%@» не найдено сочетаний.", name) : T("У программы нет идентификатора."))
            return
        }
        let name = self.name, bundle = bundleID
        let a = NSAlert()
        a.messageText = Tf("Добавить «%@» в справочник?", name)
        a.informativeText = Tf("Сочетаний в меню программы: %@. Те, что уже есть в справочнике, будут пропущены.", "\(items.count)")
        a.addButton(withTitle: T("Добавить"))
        a.addButton(withTitle: T("Отмена"))
        guard a.runModal() == .alertFirstButtonReturn else { return }
        // сочетания, которые вы переназначили, попадают в справочник стандартными
        let list: [AppShortcut] = items.map { it in
            guard overrideValue(it) != nil, let orig = AppKeyOverrides.original(bundle, key: editKey(it)) else { return it }
            return AppShortcut(menu: it.menu, title: it.title, chord: orig)
        }
        let r = HotkeyReference.add(name: name, bundle: bundle, items: list)
        var text: String
        if r.added > 0 {
            text = Tf("Добавлено сочетаний для «%@»: %@.", name, "\(r.added)")
            if r.duplicates > 0 { text += " " + Tf("Уже были в справочнике: %@.", "\(r.duplicates)") }
            if !r.wasKnown { text += " " + T("Программа добавлена в справочник.") }
            alert(T("Готово"), text)
        } else {
            alert(T("Не добавлено"), Tf("Для «%@» все %@ сочетаний уже есть в справочнике.", name, "\(r.duplicates)"))
        }
        if let i = HotkeyReference.apps.firstIndex(where: { $0.bundle == bundle }) { HotkeysModel.shared.refIndex = i }
    }

    private func alert(_ title: String, _ text: String) {
        let a = NSAlert()
        a.messageText = title
        a.informativeText = text
        a.addButton(withTitle: T("OK"))
        a.runModal()
    }

    /// Все программы справочника одним списком: поиск идёт сразу по всем, в заголовке группы — «Программа ▸ Меню»
    func loadAllReference(_ apps: [RefApp], extra: [AppShortcut] = []) {
        hasApp = true; trusted = true; loading = false
        name = T("Все программы"); bundleID = ""
        icon = nil; overrides = [:]; note = ""
        items = extra + apps.flatMap { a in
            a.items.map { AppShortcut(menu: ([a.name] + ($0.menu.isEmpty ? [] : [$0.menu])).joined(separator: " ▸ "), title: $0.title, chord: $0.chord) }
        }
    }

    /// Вызывается перед окном сохранения (окошко по ⌃⌥H закрывается, чтобы не мешать)
    var beforeSave: (() -> Void)?
    private(set) var bundleID = ""
    private var generation = 0
    @Published var overrides: [String: String] = [:]
    @Published var editingItem: UUID?
    @Published var note = ""
    @Published var noteBad = false

    /// Начало названия функции, если оно длинное
    static func short(_ s: String, _ n: Int = 40) -> String { s.count > n ? String(s.prefix(n)) + "…" : s }

    /// Можно ли переопределить: нужна программа с bundle и обычный пункт меню (не fn-сочетание)
    func canEdit(_ it: AppShortcut) -> Bool {
        !bundleID.isEmpty && !it.title.isEmpty && !it.chord.hasPrefix("fn ") && !it.chord.contains("🎤")
    }

    /// Ключ пункта в настройках: название, а при одинаковых названиях — путь по меню
    func editKey(_ it: AppShortcut) -> String {
        let same = items.filter { $0.title == it.title }.count > 1
        guard same else { return it.title }
        return (it.menu.components(separatedBy: " ▸ ") + [it.title]).joined(separator: "->")
    }

    func overrideValue(_ it: AppShortcut) -> String? { canEdit(it) ? overrides[editKey(it)] : nil }
    func shownChord(_ it: AppShortcut) -> String { overrideValue(it).map { AppKeyOverrides.display($0) } ?? it.chord }

    func reloadOverrides() { overrides = AppKeyOverrides.read(bundleID) }

    func beginEdit(_ it: AppShortcut) {
        note = ""; noteBad = false
        editingItem = it.id
        ChordRecorder.shared.start { [weak self] c in self?.finishEdit(it, c) }
    }

    func cancelEdit() { editingItem = nil; ChordRecorder.shared.stop() }

    private func finishEdit(_ it: AppShortcut, _ c: Chord) {
        if c.code == 53 && c.mods == 0 { cancelEdit(); return }
        if c.mods == 0 && !KeyNames.fnKeys.contains(c.code) { note = T("Нужна хотя бы одна клавиша-модификатор (⌃ ⌥ ⇧ ⌘)."); noteBad = true; return }
        guard let v = AppKeyOverrides.encode(c) else { note = T("Эту клавишу для пункта меню назначить нельзя."); noteBad = true; return }
        // конфликт внутри программы: такое сочетание уже стоит на другом пункте меню
        let shown = AppKeyOverrides.display(v)
        if let other = items.first(where: { $0.id != it.id && shownChord($0).caseInsensitiveCompare(shown) == .orderedSame }) {
            note = Tf("Конфликт: сочетание %@ уже занято функцией «%@». Нажмите другое или Esc.", shown, AppShortcutsModel.short(other.title))
            noteBad = true
            return
        }
        cancelEdit()
        noteBad = false
        let key = editKey(it)
        AppKeyOverrides.remember(bundleID, key: key, chord: it.chord)
        AppKeyOverrides.set(bundleID, key: key, value: v)
        reloadOverrides()
        note = T("Сочетание изменится после перезапуска программы.")
    }

    func resetOverride(_ it: AppShortcut) {
        let key = editKey(it)
        AppKeyOverrides.set(bundleID, key: key, value: nil)
        AppKeyOverrides.forget(bundleID, key: key)
        reloadOverrides()
        noteBad = false
        note = T("Стандартное сочетание вернётся после перезапуска программы.")
    }

    /// Все сочетания программы читаемым текстом: для справочника
    func saveToFile() {
        let items = self.items, app = name
        guard !items.isEmpty else { NSSound.beep(); return }
        let df = DateFormatter()
        df.dateStyle = .medium; df.timeStyle = .short
        var text = Tf("Сочетания клавиш: %@", app) + (bundleID.isEmpty ? "" : " (\(bundleID))") + "\n"
        text += Tf("Дата: %@", df.string(from: Date())) + "\n"
        text += Tf("Сочетаний: %@", "\(items.count)") + "\n"
        var lastMenu: String? = nil
        let width = (items.map { $0.chord.count }.max() ?? 6) + 2
        for it in items {
            if it.menu != lastMenu { text += "\n== " + it.menu + " ==\n"; lastMenu = it.menu }
            text += it.chord.padding(toLength: width, withPad: " ", startingAt: 0) + it.title + "\n"
        }
        beforeSave?()
        DispatchQueue.main.async {
            NSApp.activate(ignoringOtherApps: true)
            let p = NSSavePanel()
            p.nameFieldStringValue = Tf("Сочетания — %@.txt", app)
            p.allowedContentTypes = [.plainText]
            if p.runModal() == .OK, let u = p.url { try? text.write(to: u, atomically: true, encoding: .utf8) }
        }
    }

    func load(_ app: NSRunningApplication? = FrontApp.shared.target) {
        guard let app = app else { hasApp = false; items = []; name = ""; icon = nil; return }
        hasApp = true
        name = app.localizedName ?? ""
        bundleID = app.bundleIdentifier ?? ""
        icon = app.icon
        note = ""; reloadOverrides()
        trusted = AXIsProcessTrusted()
        guard trusted else { items = []; return }
        loading = true
        generation += 1
        let g = generation, pid = app.processIdentifier
        DispatchQueue.global(qos: .userInitiated).async {
            let r = AppShortcuts.read(pid: pid)
            DispatchQueue.main.async {
                guard g == self.generation else { return }
                self.items = r
                self.loading = false
            }
        }
    }

    var groups: [(String, [AppShortcut])] {
        let q = query.trimmingCharacters(in: .whitespaces)
        let list = q.isEmpty ? items : items.filter { ShortcutSearch.matches(q, [$0.title, $0.menu], chord: $0.chord) }
        var order: [String] = []
        var dict: [String: [AppShortcut]] = [:]
        for it in list {
            if dict[it.menu] == nil { order.append(it.menu) }
            dict[it.menu, default: []].append(it)
        }
        return order.map { ($0, dict[$0] ?? []) }
    }
}

// MARK: Поиск по сочетаниям

struct ReferenceHit: Identifiable {
    let id = UUID()
    let appIndex: Int
    let app: String
    let item: AppShortcut
}

enum ShortcutSearch {
    private static func fold(_ s: String) -> String {
        s.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
    }

    /// Названия модификаторов словами, чтобы находилось и по «cmd», и по «команд», и по «опция»
    private static func words(_ chord: String) -> String {
        var w = ""
        if chord.contains("⌘") { w += " cmd command команд командой" }
        if chord.contains("⌥") { w += " opt option alt опция опшн альт" }
        if chord.contains("⌃") { w += " ctrl control контрол" }
        if chord.contains("⇧") { w += " shift шифт" }
        if chord.contains("fn") { w += " fn" }
        return w
    }

    /// Совпадения в справочнике для общего поиска «Пуска»
    static func referenceHits(_ q: String, limit: Int = 12) -> [ReferenceHit] {
        let q = q.trimmingCharacters(in: .whitespaces)
        guard q.count >= 2 else { return [] }
        var out: [ReferenceHit] = []
        for (i, a) in HotkeyReference.apps.enumerated() {
            for it in a.items where matches(q, [a.name, it.title, it.menu], chord: it.chord) {
                out.append(ReferenceHit(appIndex: i, app: a.name, item: it))
                if out.count >= limit { return out }
            }
        }
        return out
    }

    /// Каждое слово запроса должно встретиться где угодно: в названии, меню, сочетании; регистр не важен
    static func matches(_ q: String, _ parts: [String], chord: String = "") -> Bool {
        let tokens = q.split(whereSeparator: { $0 == " " || $0 == "\t" }).map { fold(String($0)) }
        if tokens.isEmpty { return true }
        let hay = fold(parts.joined(separator: " ") + " " + chord + words(chord))
        return tokens.allSatisfy { hay.contains($0) }
    }
}

/// Строка поиска: можно печатать, а можно нажать кнопку с клавиатурой и нажать само сочетание
struct ShortcutSearchField: View {
    @Binding var text: String
    @State private var recording = false

    var body: some View {
        HStack(spacing: 6) {
            TextField(recording ? T("Нажмите сочетание…") : T("Найти сочетание или действие"), text: $text)
                .textFieldStyle(RoundedBorderTextFieldStyle())
            Button(action: toggle) {
                Image(systemName: "keyboard")
                    .foregroundColor(recording ? .accentColor : .secondary)
            }
            .buttonStyle(PlainButtonStyle())
            .help(T("Нажать сочетание клавиш вместо ввода текста"))
        }
        .onDisappear { if recording { ChordRecorder.shared.stop(); recording = false } }
    }

    private func toggle() {
        if recording { ChordRecorder.shared.stop(); recording = false; return }
        recording = true
        ChordRecorder.shared.start { c in
            ChordRecorder.shared.stop()
            recording = false
            if c.code == 53 && c.mods == 0 { return }       // Esc — отмена
            text = c.title
        }
    }
}

// MARK: Переопределение сочетаний программ

/// Сочетания пунктов меню можно заменить через настройку NSUserKeyEquivalents в настройках самой программы
/// (так делает раздел «Сочетания клавиш → Сочетания программ» в «Системных настройках»). Действует после перезапуска программы.
enum AppKeyOverrides {
    private static let domainKey = "NSUserKeyEquivalents"

    static func read(_ bundle: String) -> [String: String] {
        guard !bundle.isEmpty else { return [:] }
        CFPreferencesAppSynchronize(bundle as CFString)
        return (CFPreferencesCopyAppValue(domainKey as CFString, bundle as CFString) as? [String: String]) ?? [:]
    }

    static func set(_ bundle: String, key: String, value: String?) {
        var d = read(bundle)
        if let v = value { d[key] = v } else { d.removeValue(forKey: key) }
        CFPreferencesSetAppValue(domainKey as CFString, d.isEmpty ? nil : d as CFDictionary, bundle as CFString)
        CFPreferencesAppSynchronize(bundle as CFString)
    }

    // стандартное сочетание запоминаем в «Пуске», чтобы его можно было вернуть и показать
    private static func origKey(_ bundle: String, _ key: String) -> String { "appkeys.orig.\(bundle)|\(key)" }
    static func remember(_ bundle: String, key: String, chord: String) {
        let k = origKey(bundle, key)
        if UserDefaults.standard.string(forKey: k) == nil { UserDefaults.standard.set(chord, forKey: k) }
    }
    static func original(_ bundle: String, key: String) -> String? { UserDefaults.standard.string(forKey: origKey(bundle, key)) }
    static func forget(_ bundle: String, key: String) { UserDefaults.standard.removeObject(forKey: origKey(bundle, key)) }

    /// Символ клавиши в формате NSUserKeyEquivalents
    private static let special: [Int: UInt32] = [
        36: 13, 48: 9, 49: 32, 51: 8, 117: 127, 53: 27,
        126: 0xF700, 125: 0xF701, 123: 0xF702, 124: 0xF703,
        122: 0xF704, 120: 0xF705, 99: 0xF706, 118: 0xF707, 96: 0xF708, 97: 0xF709, 98: 0xF70A, 100: 0xF70B,
        101: 0xF70C, 109: 0xF70D, 103: 0xF70E, 111: 0xF70F, 105: 0xF710, 107: 0xF711, 113: 0xF712,
        115: 0xF729, 119: 0xF72B, 116: 0xF72C, 121: 0xF72D
    ]

    static func encode(_ c: Chord) -> String? {
        var key = ""
        if let u = special[c.code], let sc = Unicode.Scalar(u) { key = String(Character(sc)) }
        else if let n = KeyNames.name(c.code), n.unicodeScalars.count == 1 { key = n.lowercased() }
        else { return nil }
        var m = ""
        if c.mods & 262144 != 0 { m += "^" }
        if c.mods & 524288 != 0 { m += "~" }
        if c.mods & 131072 != 0 { m += "$" }
        if c.mods & 1048576 != 0 { m += "@" }
        return m + key
    }

    /// Запись из настроек → вид «⇧⌘K»
    static func display(_ v: String) -> String {
        var g = "", rest = Substring(v)
        while let f = rest.first, "^~$@".contains(f) {
            switch f { case "^": g += "⌃"; case "~": g += "⌥"; case "$": g += "⇧"; default: g += "⌘" }
            rest = rest.dropFirst()
        }
        guard let ch = rest.unicodeScalars.first else { return g }
        if let code = special.first(where: { $0.value == ch.value })?.key, let n = KeyNames.name(code) { return g + n }
        return g + String(rest).uppercased()
    }
}

struct AppShortcutsListView: View {
    @ObservedObject var model: AppShortcutsModel
    var focusSearch = false
    /// В окошке по ⌃⌥H сочетания только смотрят: переназначать нужно в окне инструмента
    var editable = true
    /// Показывает кнопку «Добавить в справочник» (вкладка «Текущая программа»)
    var canAddToReference = false
    @State private var cycle = 0

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if !model.hasApp {
                Text(T("Нет программы, чьи сочетания можно показать. Переключитесь на нужную программу и вызовите ещё раз."))
                    .foregroundColor(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                HStack(spacing: 8) {
                    if let i = model.icon { Image(nsImage: i).resizable().frame(width: 24, height: 24) }
                    Text(model.name).font(.headline)
                    Spacer()
                    if model.loading { Text(T("Читаю меню…")).font(.caption).foregroundColor(.secondary) }
                    else if model.trusted {
                        Text(Tf("Сочетаний: %@", "\(model.items.count)")).font(.caption).foregroundColor(.secondary)
                        Button(T("Записать в файл")) { model.saveToFile() }
                            .controlSize(.small)
                            .disabled(model.items.isEmpty)
                            .help(T("Сохранить все сочетания этой программы в текстовый файл"))
                        if canAddToReference {
                            Button(T("Добавить в справочник")) { model.addToReference() }
                                .controlSize(.small)
                                .disabled(model.items.isEmpty)
                                .help(T("Добавить сочетания этой программы в справочник «Пуска»"))
                        }
                    }
                }
                if !model.trusted {
                    Text(T("Нет доступа к меню программ: включите «Пуск» в «Системные настройки» → «Конфиденциальность и безопасность» → «Универсальный доступ»."))
                        .font(.callout).foregroundColor(.secondary)
                    Button(T("Выдать доступ")) {
                        _ = AXIsProcessTrustedWithOptions([kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary)
                    }
                    Spacer()
                } else {
                    ShortcutSearchField(text: $model.query)
                    if !model.note.isEmpty {
                        Text(model.note).font(model.noteBad ? .callout : .caption)
                            .foregroundColor(model.noteBad ? .red : .secondary)
                            .lineLimit(2).fixedSize(horizontal: false, vertical: true)
                    }
                    ScrollView {
                        VStack(alignment: .leading, spacing: 10) {
                            if model.groups.isEmpty && !model.loading {
                                Text(T("В меню этой программы сочетаний не найдено.")).foregroundColor(.secondary)
                            }
                            ForEach(model.groups, id: \.0) { g in
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(g.0).font(.caption).foregroundColor(.secondary).padding(.bottom, 1)
                                    ForEach(g.1) { it in
                                        let changed = model.overrideValue(it) != nil
                                        HStack(spacing: 8) {
                                            Text(it.title).lineLimit(1)
                                            Spacer()
                                            if model.editingItem == it.id {
                                                Text(T("Нажмите сочетание…")).foregroundColor(.accentColor)
                                                Button(T("Отмена")) { model.cancelEdit() }.controlSize(.small)
                                            } else {
                                                Text(model.shownChord(it)).font(.system(.body, design: .monospaced))
                                                    .foregroundColor(changed ? .accentColor : .secondary)
                                                if editable && model.canEdit(it) {
                                                    Button(T("Изменить")) { model.beginEdit(it) }.controlSize(.small)
                                                    if changed {
                                                        Button(T("Вернуть стандартное")) { model.resetOverride(it) }.controlSize(.small)
                                                    }
                                                }
                                            }
                                        }
                                        .padding(.vertical, 1)
                                    }
                                }
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
            }
        }
        .onDisappear { if model.editingItem != nil { model.cancelEdit() } }
    }
}

// MARK: Окошко сочетаний программы по ⌃⌥H

private final class ShortcutsPanel: NSPanel {
    var onClose: (() -> Void)?
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
    override func cancelOperation(_ sender: Any?) { onClose?() }
    override func resignKey() { super.resignKey(); onClose?() }
}

final class ShortcutsOverlay {
    static let shared = ShortcutsOverlay()
    private var panel: ShortcutsPanel?

    func toggle() { if panel != nil { close() } else { show() } }

    func show() {
        close()
        let model = AppShortcutsModel()
        model.load()
        model.beforeSave = { [weak self] in self?.close() }
        let view = VStack(spacing: 0) {
            AppShortcutsListView(model: model, editable: false, canAddToReference: true)
                .padding(14)
            Text(T("Esc — закрыть")).font(.caption2).foregroundColor(.secondary).padding(.bottom, 6)
        }
        .frame(width: 520, height: 600)
        .background(VisualEffect())
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        // тонкий контур и блик, как у карточек «Монтажа»
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(MTheme.hairlineStrong, lineWidth: 0.75).allowsHitTesting(false))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(LinearGradient(colors: [MTheme.highlight, .clear], startPoint: .top, endPoint: .center), lineWidth: 0.75).padding(0.75).allowsHitTesting(false))
        .mToolStyle()
        let host = NSHostingView(rootView: view)
        host.frame = NSRect(x: 0, y: 0, width: 520, height: 600)
        let p = ShortcutsPanel(contentRect: host.frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = true
        p.level = .statusBar
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        p.hidesOnDeactivate = false
        p.isReleasedWhenClosed = false
        p.contentView = host
        p.onClose = { [weak self] in self?.close() }
        let mouse = NSEvent.mouseLocation
        let scr = NSScreen.screens.first { NSMouseInRect(mouse, $0.frame, false) } ?? NSScreen.main
        if let vf = scr?.visibleFrame {
            p.setFrameOrigin(NSPoint(x: vf.midX - 260, y: vf.midY - 300))
        }
        panel = p
        p.makeKeyAndOrderFront(nil)
    }

    func close() {
        guard let p = panel else { return }
        panel = nil
        p.onClose = nil
        p.orderOut(nil)
    }
}

// MARK: Модель и окно инструмента

final class HotkeysModel: ObservableObject {
    static let shared = HotkeysModel()
    @Published var tab = 0
    @Published var pressed: Chord?
    @Published var meanings: [String] = []
    @Published var sys: [SysHotkey] = []
    @Published var query = ""
    @Published var editing: Int? = nil
    @Published var note = ""
    @Published var noteBad = false
    /// Сочетания из меню всех запущенных программ (для вкладки «Нажми и узнай»)
    @Published var index: [(name: String, bundle: String, items: [AppShortcut])] = []
    @Published var indexing = false
    private var indexedAt = Date.distantPast
    let app = AppShortcutsModel()
    let ref = AppShortcutsModel()
    @Published var refIndex = 0 { didSet { loadRef() } }
    func loadRefPublic() { loadRef() }

    func loadRef() {
        let a = HotkeyReference.apps
        if refIndex == -2 { sys = SystemHotkeys.load(); return }
        if refIndex < 0 {
            if sys.isEmpty { sys = SystemHotkeys.load() }
            let sysItems = sys.filter { $0.hasKey && !$0.obsolete }.map { AppShortcut(menu: T("Системные"), title: $0.name, chord: $0.title) }
            ref.loadAllReference(a, extra: sysItems); return
        }
        guard a.indices.contains(refIndex) else { ref.hasApp = false; return }
        ref.loadReference(a[refIndex])
    }

    /// Читает меню всех запущенных программ в фоне: так нажатое сочетание сверяется со всеми, а не только с последней
    func buildIndex(force: Bool = false) {
        guard !indexing, force || Date().timeIntervalSince(indexedAt) > 20, AXIsProcessTrusted() else { return }
        indexing = true
        let apps = NSWorkspace.shared.runningApplications.filter { $0.activationPolicy == .regular && $0.processIdentifier != getpid() }
        let last = FrontApp.shared.target?.processIdentifier
        DispatchQueue.global(qos: .userInitiated).async {
            var res: [(Bool, String, String, [AppShortcut])] = []
            let lock = NSLock(), group = DispatchGroup(), q = DispatchQueue(label: "hotkeys.index", attributes: .concurrent)
            for a in apps {
                group.enter()
                q.async {
                    let items = AppShortcuts.read(pid: a.processIdentifier)
                    lock.lock(); res.append((a.processIdentifier == last, a.localizedName ?? "?", a.bundleIdentifier ?? "", items)); lock.unlock()
                    group.leave()
                }
            }
            group.wait()
            let sorted = res.filter { !$0.3.isEmpty }.sorted { a, b in
                if a.0 != b.0 { return a.0 }
                return a.1.localizedCaseInsensitiveCompare(b.1) == .orderedAscending
            }.map { (name: $0.1, bundle: $0.2, items: $0.3) }
            DispatchQueue.main.async {
                self.index = sorted
                self.indexing = false
                self.indexedAt = Date()
                if let c = self.pressed { self.explain(c) }
            }
        }
    }

    func appear() {
        sys = SystemHotkeys.load()
        app.load()
        buildIndex()
        refreshRecording()
    }

    func disappear() { ChordRecorder.shared.stop(); editing = nil }

    func refreshRecording() {
        if tab == 0 { startPress() }
        else if editing == nil { ChordRecorder.shared.stop() }
        if tab == 2 { app.load() }
        if tab == 3 { loadRef() }
    }

    func startPress() {
        editing = nil
        ChordRecorder.shared.start { [weak self] c in self?.explain(c) }
    }

    private func carbonMods(_ m: Int) -> UInt32 {
        var r = 0
        if m & 131072 != 0 { r |= shiftKey }
        if m & 262144 != 0 { r |= controlKey }
        if m & 524288 != 0 { r |= optionKey }
        if m & 1048576 != 0 { r |= cmdKey }
        return UInt32(r)
    }

    func explain(_ c: Chord) {
        pressed = c
        var r: [String] = []
        for h in sys where !h.obsolete && h.hasKey && h.code == c.code && (h.mods & Chord.mask) == c.mods {
            r.append(h.enabled ? Tf("Система: %@", h.name) : Tf("Система (отключено): %@", h.name))
        }
        let t = c.title
        for (id, cb) in HotKeyCenter.shared.combos where cb.keyCode == UInt32(c.code) && cb.mods == carbonMods(c.mods) {
            r.append(Tf("Пуск: %@", HotKeyCenter.ownNames[id] ?? T("Глобальное сочетание «Пуска»")))
        }
        // все запущенные программы, меню которых прочитано: каждая находка отдельной строкой
        for entry in index {
            for it in entry.items where it.chord == t {
                r.append(Tf("Программа «%@»: %@", entry.name, it.menu + " ▸ " + it.title))
            }
        }
        // справочник: программы, которых сейчас нет среди запущенных
        let running = Set(NSWorkspace.shared.runningApplications.compactMap { $0.bundleIdentifier })
        for ra in HotkeyReference.apps where !running.contains(ra.bundle) {
            for it in ra.items where it.chord == t {
                r.append(Tf("Справочник, «%@»: %@", ra.name, it.menu + " ▸ " + it.title))
            }
        }
        meanings = r
    }

    // MARK: системные

    func toggle(_ h: SysHotkey, _ on: Bool) {
        SystemHotkeys.setEnabled(h, on)
        reloadSoon()
    }

    func reset(_ h: SysHotkey) {
        SystemHotkeys.reset(h)
        note = ""; noteBad = false
        reloadSoon()
    }

    func beginRebind(_ h: SysHotkey) {
        note = ""; noteBad = false
        editing = h.id
        ChordRecorder.shared.start { [weak self] c in self?.finishRebind(h, c) }
    }

    func cancelRebind() {
        editing = nil
        ChordRecorder.shared.stop()
    }

    private func finishRebind(_ h: SysHotkey, _ c: Chord) {
        if c.code == 53 && c.mods == 0 { cancelRebind(); return }
        if c.mods == 0 && !KeyNames.fnKeys.contains(c.code) { note = T("Нужна хотя бы одна клавиша-модификатор (⌃ ⌥ ⇧ ⌘)."); noteBad = true; return }
        if let other = sys.first(where: { $0.id != h.id && $0.enabled && !$0.obsolete && $0.hasKey && $0.code == c.code && ($0.mods & Chord.mask) == c.mods }) {
            note = Tf("Конфликт: сочетание %@ уже занято функцией «%@». Нажмите другое или Esc.", c.title, AppShortcutsModel.short(other.name))
            noteBad = true
            return
        }
        if let own = HotKeyCenter.shared.combos.first(where: { $0.value.keyCode == UInt32(c.code) && $0.value.mods == carbonMods(c.mods) }) {
            note = Tf("Конфликт: сочетание %@ уже занято функцией «%@». Нажмите другое или Esc.", c.title,
                      AppShortcutsModel.short(Tf("Пуск: %@", HotKeyCenter.ownNames[own.key] ?? T("Глобальное сочетание «Пуска»"))))
            noteBad = true
            return
        }
        cancelRebind()
        noteBad = false
        SystemHotkeys.rebind(h, to: c)
        note = T("Изменения применяются сразу. Если сочетание не сработало, выйдите из учётной записи и войдите снова.")
        reloadSoon()
    }

    private func reloadSoon() {
        sys = SystemHotkeys.load()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { [weak self] in self?.sys = SystemHotkeys.load() }
    }

    /// Список системных сочетаний читаемым текстом (в файл, как и у программ)
    func saveSystemToFile() {
        let tmp = AppShortcutsModel()
        tmp.name = T("Системные")
        tmp.items = sys.filter { $0.hasKey }.map { AppShortcut(menu: T("Системные"), title: $0.name + ($0.enabled ? "" : " (" + T("отключено") + ")"), chord: $0.title) }
        tmp.saveToFile()
    }

    var filteredSys: [SysHotkey] {
        let q = query.trimmingCharacters(in: .whitespaces)
        return q.isEmpty ? sys : sys.filter { ShortcutSearch.matches(q, [$0.name], chord: $0.title) }
    }
}

struct HotkeysView: View {
    @ObservedObject private var m = HotkeysModel.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Picker("", selection: $m.tab) {
                Label(T("Нажми и узнай"), systemImage: "keyboard").tag(0)
                Label(T("Справочник"), systemImage: "books.vertical").tag(3)
                Label(T("Текущая программа"), systemImage: "app.badge").tag(2)
            }
            .pickerStyle(SegmentedPickerStyle())
            .labelsHidden()
            .padding(10).frame(maxWidth: .infinity).mZone()
            .onChange(of: m.tab) { _ in m.refreshRecording() }
            Group {
                switch m.tab {
                case 0: pressTab
                case 1: systemTab
                case 2: AppShortcutsListView(model: m.app, canAddToReference: true)
                default: referenceTab
                }
            }
            .padding(12)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .mZone()
            Text(Tf("Горячая клавиша %@: сочетания программы, которая сейчас на переднем плане, окошком поверх всех окон (Esc — закрыть).", HotkeysTool.combo.title))
                .font(.caption).foregroundColor(.secondary)
                .padding(.horizontal, 4)
        }
        .padding(10)
        .onAppear { m.appear() }
        .onDisappear { m.disappear() }
    }

    private var pressTab: some View {
        VStack(alignment: .leading, spacing: 10) {
            VStack(spacing: 8) {
                if let c = m.pressed {
                    Text(c.title).font(.system(size: 40, weight: .medium, design: .rounded))
                    if m.indexing {
                        Text(T("Читаю меню запущенных программ…")).font(.caption).foregroundColor(.secondary)
                    } else {
                        Text(m.meanings.isEmpty ? T("Совпадений нет") : Tf("Найдено совпадений: %@", "\(m.meanings.count)"))
                            .font(.caption).foregroundColor(.secondary)
                    }
                } else {
                    Image(systemName: "keyboard").font(.system(size: 34)).foregroundColor(.secondary)
                    Text(T("Нажмите любое сочетание клавиш")).foregroundColor(.secondary)
                }
            }
            .frame(maxWidth: .infinity, minHeight: 120)
            .background(RoundedRectangle(cornerRadius: 10).fill(Color.secondary.opacity(0.1)))
            // все варианты: система, «Пуск» и каждая программа, у которой это сочетание есть в меню; много — прокрутка
            if m.pressed != nil {
                ScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        ForEach(Array(m.meanings.enumerated()), id: \.offset) { _, line in
                            Text(line).frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 4)
                            Divider()
                        }
                    }
                }
                .frame(maxHeight: .infinity)
            } else {
                Spacer(minLength: 0)
            }
            if !ChordRecorder.shared.fullAccess {
                Text(T("Без доступа «Универсальный доступ» видно только сочетания, не занятые системой (⌘Пробел, ⌃↑ и другие система выполнит сама). Выдайте доступ — и «Пуск» перехватит и их, не выполняя."))
                    .font(.caption).foregroundColor(.secondary)
                Button(T("Выдать доступ")) {
                    _ = AXIsProcessTrustedWithOptions([kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary)
                }
            }
            Text(T("Пока открыта эта вкладка, нажатые сочетания не выполняются, а только показываются. Чтобы выйти, переключите вкладку или закройте окно."))
                .font(.caption).foregroundColor(.secondary)
        }
    }

    private var referenceTab: some View {
        VStack(alignment: .leading, spacing: 8) {
            if HotkeyReference.apps.isEmpty {
                Text(T("Справочник пока пуст.")).foregroundColor(.secondary)
            } else {
                HStack {
                    Text(T("Программа:"))
                    Picker("", selection: $m.refIndex) {
                        Text(T("Все программы")).tag(-1)
                        Text(T("Системные")).tag(-2)
                        Divider()
                        ForEach(Array(HotkeyReference.apps.enumerated()), id: \.offset) { i, a in Text(a.name).tag(i) }
                    }
                    .labelsHidden()
                    .fixedSize()
                    Spacer()
                }
                if m.refIndex == -2 {
                    systemTab
                } else {
                    Text(T("Сочетания программ, сохранённые в «Пуске»: они видны, даже когда программа не запущена."))
                        .font(.caption).foregroundColor(.secondary)
                    AppShortcutsListView(model: m.ref)
                }
            }
        }
    }

    private var systemTab: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Text(T("Системные")).font(.headline)
                Spacer()
                Text(Tf("Сочетаний: %@", "\(m.sys.count)")).font(.caption).foregroundColor(.secondary)
                Button(T("Записать в файл")) { m.saveSystemToFile() }
                    .controlSize(.small)
                    .disabled(m.sys.isEmpty)
                    .help(T("Сохранить все сочетания этой программы в текстовый файл"))
            }
            ShortcutSearchField(text: $m.query)
            if !m.note.isEmpty {
                Text(m.note).font(m.noteBad ? .callout : .caption)
                    .foregroundColor(m.noteBad ? .red : .secondary)
                    .lineLimit(2).fixedSize(horizontal: false, vertical: true)
            }
            ScrollView {
                VStack(spacing: 0) {
                    ForEach(m.filteredSys) { h in
                        HStack(spacing: 8) {
                            if h.obsolete {
                                Image(systemName: "minus.circle").foregroundColor(.secondary).frame(width: 16)
                            } else {
                                Toggle("", isOn: Binding(get: { h.enabled }, set: { m.toggle(h, $0) }))
                                    .labelsHidden()
                            }
                            Text(h.name).lineLimit(2).opacity(h.enabled && !h.obsolete ? 1 : 0.5)
                            Spacer()
                            if h.obsolete {
                                Text(T("не действует в этой версии macOS")).font(.caption).foregroundColor(.secondary)
                                Text(h.title).font(.system(.body, design: .monospaced)).foregroundColor(.secondary).opacity(0.5)
                            } else if m.editing == h.id {
                                Text(T("Нажмите новое сочетание, Esc — отмена")).font(.caption).foregroundColor(.accentColor)
                                Button(T("Отмена")) { m.cancelRebind() }
                            } else {
                                Text(h.title).font(.system(.body, design: .monospaced)).foregroundColor(.secondary).opacity(h.enabled ? 1 : 0.5)
                                Button(T("Изменить")) { m.beginRebind(h) }
                                if SystemHotkeys.canReset(h) {
                                    Button(T("Вернуть стандартное")) { m.reset(h) }
                                }
                            }
                        }
                        .padding(.vertical, 5)
                        Divider()
                    }
                }
            }
        }
    }
}

final class HotkeysController: NSObject, NSWindowDelegate {
    static let shared = HotkeysController()
    private var window: NSWindow?

    /// Открывает вкладку «Справочник» на программе из результата общего поиска
    func showReference(app: Int, query: String) {
        show()
        let m = HotkeysModel.shared
        m.tab = 3
        if m.refIndex == app { m.loadRefPublic() } else { m.refIndex = app }
        m.ref.query = query
    }

    func show() {
        if window == nil {
            let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 560, height: 565),
                             styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
            w.isReleasedWhenClosed = false
            w.minSize = NSSize(width: 560, height: 420)
            w.contentView = NSHostingView(rootView: LangRefresh { HotkeysView().mToolStyle() })
            w.delegate = self
            // имя новое: прежнее сохранённое положение и размер не мешают новому размеру по умолчанию
            if !w.setFrameUsingName("HotkeysWindow2") { w.center() }
            w.setFrameAutosaveName("HotkeysWindow2")
            window = w
            NotificationCenter.default.addObserver(self, selector: #selector(languageChanged), name: .languageChanged, object: nil)
        }
        window?.title = T("Горячие клавиши")
        NSApp.windows.compactMap { $0 as? PopupWindow }.forEach { $0.orderOut(nil) }
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
        HotkeysModel.shared.appear()
    }

    @objc private func languageChanged() { window?.title = T("Горячие клавиши") }

    func windowDidResignKey(_ notification: Notification) { ChordRecorder.shared.stop(); HotkeysModel.shared.editing = nil }
    func windowDidBecomeKey(_ notification: Notification) { HotkeysModel.shared.refreshRecording() }
    func windowWillClose(_ notification: Notification) {
        ChordRecorder.shared.stop(); HotkeysModel.shared.editing = nil
        NotificationCenter.default.removeObserver(self, name: .languageChanged, object: nil)
        let w = window
        window = nil
        unloadClosedWindow(w)
    }
}

enum HotkeysTool {
    static let hotKeyID: UInt32 = 42
    /// ⌃⌥H — сочетания программы, которая сейчас на переднем плане
    static let combo = Combo(keyCode: 4, mods: UInt32(controlKey | optionKey), keyTitle: "H")

    static func start() {
        FrontApp.shared.start()
        HotKeyCenter.shared.register(combo, id: hotKeyID) { ShortcutsOverlay.shared.toggle() }
    }

    static func showApp() { ShortcutsOverlay.shared.toggle() }
}
