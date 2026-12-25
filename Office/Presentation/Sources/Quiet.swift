// «Не беспокоить» на время показа. Своего способа включить этот режим macOS программам не даёт,
// поэтому работают две команды программы «Команды» (Shortcuts): их один раз добавляет сам человек.
import AppKit

enum Quiet {
    private static let names = (on: "Показ начался", off: "Показ закончился")
    private static let line = DispatchQueue(label: "presentation.quiet")
    private static var broken = false, setting = false

    static var enabled: Bool {
        get { UserDefaults.standard.bool(forKey: "quietShow") }
        set { UserDefaults.standard.set(newValue, forKey: "quietShow"); NotificationCenter.default.post(name: .presenterChanged, object: nil) }
    }
    /// Режим включили мы и ещё не выключили. Хранится на диске: пригодится, если программа закрылась посреди показа
    private static var ours: Bool {
        get { UserDefaults.standard.bool(forKey: "quietOurs") }
        set { UserDefaults.standard.set(newValue, forKey: "quietOurs") }
    }

    // MARK: Показ

    static func begin() {
        guard enabled else { return }
        line.async {
            // Режим уже включён самим человеком: не трогаем его ни сейчас, ни в конце
            guard ours || !active() else { return }
            ours = true
            if tool(["run", names.on]).code != 0 { ours = false; DispatchQueue.main.async { broken = true } }
        }
    }
    static func end() {
        restore()
        // Сообщение о неудаче ждёт конца показа, чтобы не выскочить перед зрителями
        line.async { DispatchQueue.main.async {
            guard broken, Show.current == nil else { return }
            broken = false
            if enabled { ask(again: true) }
        } }
    }
    static func restore() { line.async { if ours, tool(["run", names.off]).code == 0 { ours = false } } }
    /// Программа закрывается: недолго ждём, пока режим выключится. Не успели — выключится при следующем запуске
    static func quit() {
        guard ours else { return }
        restore()
        let done = DispatchSemaphore(value: 0)
        line.async { done.signal() }
        _ = done.wait(timeout: .now() + 3)
    }

    /// Включён ли режим сейчас. Без полного доступа к диску узнать нельзя, тогда считается, что выключен
    private static func active() -> Bool {
        guard let d = FileManager.default.contents(atPath: NSHomeDirectory() + "/Library/DoNotDisturb/DB/Assertions.json"),
              let j = (try? JSONSerialization.jsonObject(with: d)) as? [String: Any], let l = j["data"] as? [[String: Any]] else { return false }
        return l.contains { !(($0["storeAssertionRecords"] as? [Any]) ?? []).isEmpty }
    }

    @discardableResult private static func tool(_ args: [String]) -> (code: Int32, text: String) {
        let p = Process(), out = Pipe()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/shortcuts")
        p.arguments = args
        p.standardOutput = out; p.standardError = FileHandle.nullDevice; p.standardInput = FileHandle.nullDevice
        do { try p.run() } catch { return (-1, "") }
        let d = out.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        return (p.terminationStatus, String(decoding: d, as: UTF8.self))
    }

    // MARK: Настройка

    static func turn(_ on: Bool) {
        enabled = on
        guard on else { return }
        line.async {
            let l = installed()
            if !l.contains(names.on) || !l.contains(names.off) { DispatchQueue.main.async { ask(again: false) } }
        }
    }
    private static func installed() -> Set<String> { Set(tool(["list"]).text.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }) }

    private static func ask(again: Bool) {
        guard !setting else { return }
        let a = NSAlert()
        a.messageText = T(again ? "«Не беспокоить» не включился" : "Нужны две команды")
        a.informativeText = T("macOS позволяет включать «Не беспокоить» только через программу «Команды». Сейчас по очереди откроются две готовые команды: «Показ начался» и «Показ закончился». В каждой нажмите «Добавить команду». Это нужно один раз.")
        a.addButton(withTitle: T("Продолжить"))
        a.addButton(withTitle: T("Отмена"))
        guard a.runModal() == .alertFirstButtonReturn else { enabled = false; return }
        setting = true
        DispatchQueue.global(qos: .userInitiated).async {
            var fine = offer(names.on, true) && offer(names.off, false)
            // Сразу проверяем делом: включить и выключить
            if fine, !active() { fine = tool(["run", names.on]).code == 0; if tool(["run", names.off]).code != 0 { fine = false } }
            DispatchQueue.main.async {
                setting = false
                NSApp.activate(ignoringOtherApps: true)
                let r = NSAlert()
                if fine { r.messageText = T("Готово"); r.informativeText = T("Во время показа уведомления появляться не будут.") }
                else { enabled = false; r.messageText = T("Не получилось"); r.informativeText = T("Режим «Не беспокоить» во время показа включаться не будет. Поставьте галочку ещё раз, чтобы повторить.") }
                r.runModal()
            }
        }
    }

    /// Открывает готовую команду и ждёт, пока её добавят
    private static func offer(_ name: String, _ on: Bool) -> Bool {
        if installed().contains(name) { return true }
        guard let f = file(name, on) else { return false }
        DispatchQueue.main.async { NSWorkspace.shared.open(f) }
        for _ in 0..<120 {
            Thread.sleep(forTimeInterval: 1.5)
            if installed().contains(name) { return true }
        }
        return false
    }
    private static func file(_ name: String, _ on: Bool) -> URL? {
        // Режим «Команды» находят по имени на языке системы
        let ru = Locale.preferredLanguages.first?.hasPrefix("ru") == true
        var what: [String: Any] = ["FocusModes": ["Identifier": "com.apple.donotdisturb.mode.default", "DisplayString": ru ? "Не беспокоить" : "Do Not Disturb"]]
        if on { what["Enabled"] = 1 }
        let action: [String: Any] = ["WFWorkflowActionIdentifier": "is.workflow.actions.dnd.set", "WFWorkflowActionParameters": what]
        let icon: [String: Any] = ["WFWorkflowIconStartColor": 4_282_601_983, "WFWorkflowIconGlyphNumber": 61440]
        let flow: [String: Any] = [
            "WFWorkflowActions": [action], "WFWorkflowIcon": icon, "WFWorkflowClientVersion": "1300",
            "WFWorkflowMinimumClientVersion": 900, "WFWorkflowMinimumClientVersionString": "900",
            "WFWorkflowImportQuestions": [Any](), "WFWorkflowTypes": [Any](),
            "WFWorkflowInputContentItemClasses": [Any](), "WFWorkflowOutputContentItemClasses": [Any](), "WFWorkflowHasOutputFallback": false
        ]
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("quiet-" + UUID().uuidString), raw = dir.appendingPathComponent("raw.shortcut"), done = dir.appendingPathComponent(name + ".shortcut")
        do {
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            try PropertyListSerialization.data(fromPropertyList: flow, format: .binary, options: 0).write(to: raw)
        } catch { return nil }
        // Без подписи Apple «Команды» файл не примут
        for mode in ["anyone", "people-who-know-me"] {
            tool(["sign", "--mode", mode, "--input", raw.path, "--output", done.path])
            if FileManager.default.fileExists(atPath: done.path) { return done }
        }
        return nil
    }
}
