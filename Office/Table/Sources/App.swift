// Программа: документы, меню, настройки, сохранение.
import AppKit
import SwiftUI
import UniformTypeIdentifiers

@objc(WDoc)
final class WDoc: NSDocument {
    static let xlsx = "org.openxmlformats.spreadsheetml.sheet"
    private(set) var editor: Editor!
    private var backedUp = false

    override init() {
        super.init()
        if let d = Res.data("blank", "xlsx"), let p = try? Pack(data: d), let e = try? Editor(p) { attach(e) }
    }
    private func attach(_ e: Editor) { e.document = self; editor = e; hasUndoManager = false }

    override class var autosavesInPlace: Bool { false }
    override class func canConcurrentlyReadDocuments(ofType: String) -> Bool { false }
    /// Пока тип не назначен, macOS узнаёт его отсюда же: без этой отметки вопрос ходил бы по кругу до падения
    private var asking = false
    override func writableTypes(for op: NSDocument.SaveOperationType) -> [String] {
        if asking { return [WDoc.xlsx] }
        asking = true; defer { asking = false }
        return [fileType ?? WDoc.xlsx]
    }
    override func fileNameExtension(forType t: String, saveOperation: NSDocument.SaveOperationType) -> String? {
        if let e = fileURL?.pathExtension, !e.isEmpty, t == fileType { return e }
        return super.fileNameExtension(forType: t, saveOperation: saveOperation) ?? "xlsx"
    }
    override func defaultDraftName() -> String { T("Книга") }

    override func makeWindowControllers() {
        if foreign {
            // Прежний файл остаётся как есть: сохранение предложит новое имя с .xlsx
            foreign = false
            let n = fileURL?.deletingPathExtension().lastPathComponent
            fileURL = nil; fileType = WDoc.xlsx
            if let x = n { displayName = x }
        }
        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1240, height: 820), styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
        w.contentView = NSHostingView(rootView: EditorView(e: editor))
        w.tabbingMode = .preferred
        w.center()
        let c = BookWindow(window: w)
        w.delegate = c
        c.windowFrameAutosaveName = "TableWindow"
        addWindowController(c)
    }

    private var foreign = false                      // открыт .csv или старый .xls: сохраняться он будет как .xlsx
    override func read(from data: Data, ofType t: String) throws {
        if data.starts(with: [0x50, 0x4B]) { attach(try Editor(try Pack(data: data))); return }
        if data.starts(with: [0xD0, 0xCF]) { attach(try Editor(try Pack(data: try Xls.convert(data)))); foreign = true; return }
        guard let d = Res.data("blank", "xlsx") else { throw FileError(T("Не удалось прочитать файл")) }
        let e = try Editor(try Pack(data: d))
        e.fillText(Csv.read(data))
        attach(e); foreign = true
    }
    override func data(ofType t: String) throws -> Data { try editor.serialize() }

    /// Незаконченный набор попадает в файл. Если в формуле ошибка, сохранение ждёт, пока её исправят
    override func save(withDelegate d: Any?, didSave s: Selector?, contextInfo c: UnsafeMutableRawPointer?) { 
        if editor.grid?.finish() == false { return }
        if let u = fileURL, held(u) {
            let q = NSAlert()
            q.alertStyle = .warning
            q.messageText = T("Файл занят другой программой")
            q.informativeText = Tf("Книгу «%@» держит другая программа, например Excel, в котором она открыта или который ждёт ответа на вопрос. Закройте её там и сохраните ещё раз. Ваши изменения на месте.", u.lastPathComponent)
            q.runModal()
            // Тот, кто просил сохранить (закрытие окна, выход), должен узнать, что не вышло
            if let o = d as? NSObject, let k = s, let f = o.method(for: k) {
                typealias Reply = @convention(c) (NSObject, Selector, NSDocument, Bool, UnsafeMutableRawPointer?) -> Void
                unsafeBitCast(f, to: Reply.self)(o, k, self, false, c)
            }
            return
        }
        super.save(withDelegate: d, didSave: s, contextInfo: c)
    }
    /// Не отдаёт ли файл другая программа. Без проверки macOS ждала бы её молча, а окно стояло бы намертво
    private func held(_ u: URL) -> Bool {
        let c = NSFileCoordinator(filePresenter: self), done = DispatchSemaphore(value: 0)
        DispatchQueue.global(qos: .userInitiated).async {
            var e: NSError?
            c.coordinate(writingItemAt: u, options: [], error: &e) { _ in }
            done.signal()
        }
        if done.wait(timeout: .now() + 3) == .success { return false }
        c.cancel()
        return true
    }
    override func canClose(withDelegate d: Any, shouldClose s: Selector?, contextInfo c: UnsafeMutableRawPointer?) { editor.grid?.finish(); super.canClose(withDelegate: d, shouldClose: s, contextInfo: c) }

    override func save(to url: URL, ofType t: String, for op: NSDocument.SaveOperationType, completionHandler done: @escaping (Error?) -> Void) {
        super.save(to: url, ofType: t, for: op) { [weak self] err in
            if err == nil, op == .saveOperation || op == .saveAsOperation { self?.editor.noteSaved(); if let d = self { Rescue.shared.drop(d) } }
            done(err)
        }
    }
    override func write(to url: URL, ofType t: String, for op: NSDocument.SaveOperationType, originalContentsURL o: URL?) throws {
        if op == .saveOperation, !backedUp, let u = fileURL { Backup.keep(u); backedUp = true }
        try super.write(to: url, ofType: t, for: op, originalContentsURL: o)
    }
    override func close() {
        Rescue.shared.drop(self)
        super.close()
        if NSDocumentController.shared.documents.isEmpty { SettingsWindow.shared.close() }
    }
    /// Совсем нетронутая новая книга: её окно закрывается, когда открывают настоящий файл
    var pristine: Bool { fileURL == nil && !isDocumentEdited }
}

final class BookWindow: NSWindowController, NSWindowDelegate {
    /// Значок в заголовке — это сам файл: если потянуть за него и отпустить над папкой в Finder, книга переехала бы туда
    func window(_ w: NSWindow, shouldDragDocumentWith ev: NSEvent, from p: NSPoint, with b: NSPasteboard) -> Bool { false }
}

/// Текстовые таблицы: разделитель и кодировка узнаются сами
enum Csv {
    static func read(_ d: Data) -> [[String]] {
        let t = String(data: d, encoding: .utf8) ?? (d.starts(with: [0xFF, 0xFE]) || d.starts(with: [0xFE, 0xFF]) ? String(data: d, encoding: .utf16) : nil) ?? String(data: d, encoding: .windowsCP1251) ?? ""
        let s = t.hasPrefix("\u{FEFF}") ? String(t.dropFirst()) : t, head = s.prefix(4000).split(whereSeparator: { $0.isNewline }).prefix(5).joined()
        let sep: Character = [Character("\t"), ";", ","].max { a, b in head.filter { $0 == a }.count < head.filter { $0 == b }.count } ?? ";"
        var rows: [[String]] = [[]], cur: [UInt8] = [], quoted = false, fresh = true
        let k = sep.asciiValue ?? 59, b = Array(s.utf8)
        var i = 0
        func cell() { rows[rows.count - 1].append(String(decoding: cur, as: UTF8.self)); cur.removeAll(keepingCapacity: true); fresh = true }
        while i < b.count {
            let c = b[i]
            if quoted { if c == 34 { if i + 1 < b.count, b[i + 1] == 34 { cur.append(34); i += 1 } else { quoted = false } } else { cur.append(c) } }
            else if c == 34, fresh { quoted = true; fresh = false }
            else if c == k { cell() }
            else if c == 10 { cell(); rows.append([]) }
            else if c != 13 { cur.append(c); fresh = false }
            i += 1
        }
        if !cur.isEmpty || !rows[rows.count - 1].isEmpty { cell() } else { rows.removeLast() }
        return rows
    }
}
extension Editor {
    func fillText(_ l: [[String]]) {
        let s = sheet
        for (r, row) in l.prefix(maxRow).enumerated() {
            s.d.reach(r)
            for (c, t) in row.prefix(maxCol).enumerated() where !t.isEmpty {
                // Длинные номера и коды с нулём впереди остаются текстом: числом они бы испортились
                let code = t.count > 1 && t.hasPrefix("0") && t.allSatisfy { $0.isNumber } || t.filter { $0.isNumber }.count > 15
                if !code, let g = Typed.read(t) { s.d.rows[r].cells.append(Cell(c, g.code.map { book.styles.change(0, .code($0)) } ?? 0, g.value)) } else { s.d.rows[r].cells.append(Cell(c, 0, .str(t))) }
            }
        }
        s.d.touch()
    }
}

/// Копии файлов до первой перезаписи: на случай, если после правки что-то окажется не так
enum Backup {
    static var folder: URL { FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("Table/Backups", isDirectory: true) }
    static func keep(_ u: URL) {
        let fm = FileManager.default
        guard fm.fileExists(atPath: u.path) else { return }
        try? fm.createDirectory(at: folder, withIntermediateDirectories: true)
        let name = "\(u.deletingPathExtension().lastPathComponent) \(clock.string(from: Date())).\(u.pathExtension)"
        try? fm.copyItem(at: u, to: folder.appendingPathComponent(name))
        tidy()
    }

    /// Сколько дней хранить; 0 — не удалять
    static var days: Int {
        get { Int(Habit.number("backup.days", 30)) }
        set { Habit.set("backup.days", Double(newValue)) }
    }
    static let terms = [7, 30, 90, 0]
    private static let clock: DateFormatter = {
        let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "yyyy-MM-dd HH-mm-ss"
        return f
    }()
    /// Время копии берётся из имени: copyItem сохраняет дату исходника. Файлы без времени в имени программа не делала и не трогает
    private static func copies() -> [(url: URL, date: Date)] {
        let all = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.fileSizeKey])) ?? []
        return all.compactMap { u in clock.date(from: String(u.deletingPathExtension().lastPathComponent.suffix(19))).map { (url: u, date: $0) } }.sorted { $0.date > $1.date }
    }
    /// Убирает копии старше срока, а из остальных оставляет 50 последних
    static func tidy() {
        guard days > 0 else { return }
        let edge = Date().addingTimeInterval(-Double(days) * 86400)
        for (n, c) in copies().enumerated() where n >= 50 || c.date < edge { try? FileManager.default.removeItem(at: c.url) }
    }
    static func clear() { for c in copies() { try? FileManager.default.removeItem(at: c.url) } }
    static var sum: (count: Int, size: String) {
        let l = copies(), n = l.reduce(Int64(0)) { $0 + Int64((try? $1.url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0) }
        return (l.count, ByteCountFormatter.string(fromByteCount: n, countStyle: .file))
    }
}

/// Раздел настроек: срок хранения копий, папка и очистка
struct BackupSettings: View {
    @State private var days = Backup.days
    @State private var sum = Backup.sum
    init() {}
    private func name(_ d: Int) -> String { d == 0 ? T("Не удалять") : (d == 7 ? T("Неделю") : (d == 30 ? T("Месяц") : T("3 месяца"))) }
    private func clear() {
        let a = NSAlert()
        a.alertStyle = .warning
        a.messageText = T("Удалить все копии?")
        a.informativeText = Tf("Будут удалены копии всех книг, сделанные до изменений: %@ (%@). Сами книги останутся на месте. Вернуть копии будет нельзя.", String(sum.count), sum.size)
        let go = a.addButton(withTitle: T("Удалить копии"))
        go.hasDestructiveAction = true; go.keyEquivalent = ""          // случайный Enter ничего не удалит
        a.addButton(withTitle: T("Отмена")).keyEquivalent = "\u{1b}"
        if a.runModal() == .alertFirstButtonReturn { Backup.clear() }
        sum = Backup.sum
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(T("Копии файлов до изменений")).font(.headline)
            Picker("", selection: Binding(get: { days }, set: { days = $0; Backup.days = $0 })) { ForEach(Backup.terms, id: \.self) { Text(name($0)).tag($0) } }
                .pickerStyle(.segmented).labelsHidden()
            Text(T(days == 0 ? "Копия делается перед первым сохранением открытого файла. Копии хранятся, пока их не удалить." : "Копия делается перед первым сохранением открытого файла. Копии старше срока удаляются при запуске, хранится не больше 50 последних."))
                .font(.caption).foregroundColor(.secondary).fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 8) {
                Button(T("Открыть папку")) {
                    try? FileManager.default.createDirectory(at: Backup.folder, withIntermediateDirectories: true)
                    NSWorkspace.shared.open(Backup.folder)
                }
                Button(T("Удалить все…")) { clear() }.disabled(sum.count == 0)
                Spacer(minLength: 0)
                Text(Tf("Копий: %@, %@", String(sum.count), sum.size)).font(.caption).foregroundColor(.secondary)
            }
        }
        .onAppear { sum = Backup.sum }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didBecomeKeyNotification)) { _ in sum = Backup.sum }
    }
}

final class DocController: NSDocumentController {
    override var defaultType: String? { WDoc.xlsx }
    override func documentClass(forType t: String) -> AnyClass? { WDoc.self }
    override func openDocument(withContentsOf u: URL, display: Bool, completionHandler done: @escaping (NSDocument?, Bool, Error?) -> Void) {
        let empty = documents.compactMap { $0 as? WDoc }.filter { $0.pristine }
        super.openDocument(withContentsOf: u, display: display) { d, was, err in
            if d != nil { for x in empty where x !== d && x.pristine { x.close() } }
            done(d, was, err)
        }
    }
}

// MARK: - Действия, общие для меню и ленты

enum Actions {
    static var editor: Editor? { (NSDocumentController.shared.currentDocument as? WDoc)?.editor }
    /// Поле, в котором сейчас печатают: у него своя отмена и свой буфер
    private static var field: NSTextView? { NSApp.keyWindow?.firstResponder as? NSTextView }

    /// Сначала отменяется набранное в поле, а когда там нечего отменять — последняя правка книги
    static func undo(_ e: Editor) { if !typing(e, back: true) { e.stepBack() } }
    static func redo(_ e: Editor) { if !typing(e, back: false) { e.stepForward() } }
    private static func typing(_ e: Editor, back: Bool) -> Bool {
        if let u = field?.undoManager, back ? u.canUndo : u.canRedo { if back { u.undo() } else { u.redo() }; return true }
        if e.grid?.editor != nil { e.grid?.finish(false) }
        return false
    }
    static func save(_ e: Editor) { e.document?.save(nil) }
    static func paste(_ e: Editor) { if let f = field { f.pasteAsPlainText(nil) } else { e.paste() } }
}

// MARK: - Настройки

final class SettingsWindow: NSObject {
    static let shared = SettingsWindow()
    private var window: NSWindow?
    func close() { window?.close() }
    func show() {
        if window == nil {
            let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 380, height: 300), styleMask: [.titled, .closable], backing: .buffered, defer: false)
            w.isReleasedWhenClosed = false
            w.contentView = NSHostingView(rootView: LangRefresh { SettingsView() })
            w.center()
            window = w
            NotificationCenter.default.addObserver(forName: .languageChanged, object: nil, queue: .main) { [weak self] _ in self?.window?.title = T("Настройки") }
        }
        window?.title = T("Настройки")
        window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }
}

struct SettingsView: View {
    @State private var language = Loc.setting
    @State private var theme = AppTheme.setting
    @State private var office = !UserDefaults.standard.bool(forKey: "noOfficeFonts")

    private func title(_ l: AppLanguage) -> String {
        switch l {
        case .system: return T("Как в системе")
        case .ru: return "Русский"
        case .en: return "English"
        }
    }
    private func title(_ t: AppTheme) -> String {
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
            })) { ForEach(AppLanguage.allCases, id: \.self) { Text(title($0)).tag($0) } }
                .pickerStyle(.segmented).labelsHidden()
            Spacer().frame(height: 8)
            Text(T("Тема")).font(.headline)
            Picker("", selection: Binding(get: { theme }, set: { t in
                theme = t
                AppTheme.setting = t
                AppTheme.apply()
            })) { ForEach(AppTheme.allCases, id: \.self) { Text(title($0)).tag($0) } }
                .pickerStyle(.segmented).labelsHidden()
            Spacer().frame(height: 8)
            Text(T("Шрифты")).font(.headline)
            Toggle(T("Использовать шрифты установленного Microsoft Office"), isOn: Binding(get: { office }, set: { office = $0; UserDefaults.standard.set(!$0, forKey: "noOfficeFonts") }))
            Text(T("Если Office установлен на этом Mac, Calibri и другие его шрифты отображаются точно. Действует после перезапуска.")).font(.caption).foregroundColor(.secondary).fixedSize(horizontal: false, vertical: true)
            Spacer().frame(height: 8)
            BackupSettings()
        }
        .padding(24)
        .frame(width: 400, alignment: .leading)
    }
}

// MARK: - Меню и запуск

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private var recent = NSMenu()

    func applicationWillFinishLaunching(_ n: Notification) {
        setupMenu()
        NSDocumentController.shared.autosavingDelay = 0    // копии на случай сбоя программа ведёт сама: Rescue
    }
    func applicationDidFinishLaunching(_ n: Notification) {
        AppTheme.apply()
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 3) { Backup.tidy() }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { FontList.warm() }      // чтобы список шрифтов открывался сразу
        if !UserDefaults.standard.bool(forKey: "noOfficeFonts") { Fonts.useOffice(); Fonts.useOfficeDownloaded() }
        NotificationCenter.default.addObserver(forName: .languageChanged, object: nil, queue: .main) { [weak self] _ in self?.setupMenu() }
        NSApp.activate(ignoringOtherApps: true)
        Rescue.shared.start()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { Rescue.shared.offer() }
    }
    func applicationWillTerminate(_ n: Notification) { Rescue.shared.finish() }
    func applicationShouldOpenUntitledFile(_ s: NSApplication) -> Bool { true }   // без начального экрана: сразу чистый лист
    func applicationShouldTerminateAfterLastWindowClosed(_ s: NSApplication) -> Bool { true }
    func applicationSupportsSecureRestorableState(_ app: NSApplication) -> Bool { true }

    /// «Недавние» собираются каждый раз, когда меню открывают
    func menuNeedsUpdate(_ m: NSMenu) {
        guard m === recent else { return }
        m.removeAllItems()
        let c = NSDocumentController.shared
        for u in c.recentDocumentURLs {
            let i = ActionItem(u.lastPathComponent) {
                c.openDocument(withContentsOf: u, display: true) { _, _, err in if let e = err { NSAlert(error: e).runModal() } }
            }
            i.toolTip = u.path
            let icon = NSWorkspace.shared.icon(forFile: u.path); icon.size = NSSize(width: 16, height: 16)
            i.image = icon
            m.addItem(i)
        }
        if m.items.isEmpty { let i = NSMenuItem(title: T("Пусто"), action: nil, keyEquivalent: ""); m.addItem(i); return }
        m.addItem(.separator())
        m.addItem(withTitle: T("Очистить меню"), action: #selector(NSDocumentController.clearRecentDocuments(_:)), keyEquivalent: "")
    }

    private func setupMenu() {
        let main = NSMenu()
        Keys.reset()
        Keys.note(T("Настройки"), ",", .command)
        func menu(_ t: String) -> NSMenu {
            let i = NSMenuItem(), m = NSMenu(title: T(t))
            i.submenu = m; main.addItem(i)
            return m
        }
        func act(_ m: NSMenu, _ t: String, _ key: String = "", _ mask: NSEvent.ModifierFlags = .command, _ f: @escaping (Editor) -> Void) {
            Keys.note(T(t), key, mask)
            m.addItem(ActionItem(T(t), key: key, mask) { if let e = Actions.editor { f(e) } else { NSSound.beep() } })
        }
        func std(_ m: NSMenu, _ t: String, _ s: Selector, _ key: String = "", _ mask: NSEvent.ModifierFlags = .command) {
            Keys.note(T(t), key, mask)
            m.addItem(withTitle: T(t), action: s, keyEquivalent: key).keyEquivalentModifierMask = mask
        }

        let app = menu("Таблица")
        std(app, "О программе «Таблица»", #selector(NSApplication.orderFrontStandardAboutPanel(_:)))
        app.addItem(.separator())
        app.addItem(ActionItem(T("Настройки…"), key: ",") { SettingsWindow.shared.show() })
        app.addItem(.separator())
        std(app, "Скрыть «Таблицу»", #selector(NSApplication.hide(_:)), "h")
        std(app, "Скрыть остальные", #selector(NSApplication.hideOtherApplications(_:)), "h", [.command, .option])
        app.addItem(.separator())
        std(app, "Завершить «Таблицу»", #selector(NSApplication.terminate(_:)), "q")

        let file = menu("Файл")
        std(file, "Создать", #selector(NSDocumentController.newDocument(_:)), "n")
        // Не напрямую через openDocument(_:): увидев это действие, macOS добавляет в меню второй список недавних
        file.addItem(ActionItem(T("Открыть…"), key: "o") { NSDocumentController.shared.openDocument(nil) })
        let r = NSMenuItem(title: T("Открыть недавние"), action: nil, keyEquivalent: "")
        recent = NSMenu(title: T("Открыть недавние"))
        recent.delegate = self
        r.submenu = recent
        file.addItem(r)
        file.addItem(.separator())
        std(file, "Закрыть", #selector(NSWindow.performClose(_:)), "w")
        std(file, "Сохранить", #selector(NSDocument.save(_:)), "s")
        std(file, "Сохранить как…", #selector(NSDocument.saveAs(_:)), "s", [.command, .shift])
        file.addItem(.separator())
        act(file, "Лист в PDF…") { $0.exportPDF(all: false) }
        act(file, "Вся книга в PDF…") { $0.exportPDF(all: true) }
        act(file, "Страница…") { $0.pageSetup() }
        act(file, "Печать…", "p") { $0.printSheet() }

        let edit = menu("Правка")
        act(edit, "Отменить", "z") { Actions.undo($0) }
        act(edit, "Вернуть", "z", [.command, .shift]) { Actions.redo($0) }
        edit.addItem(.separator())
        std(edit, "Вырезать", #selector(NSText.cut(_:)), "x")
        std(edit, "Копировать", #selector(NSText.copy(_:)), "c")
        std(edit, "Вставить", #selector(NSText.paste(_:)), "v")
        // ⇧⌘V занята буфером обмена «Пуска»
        act(edit, "Вставить только значения", "v", [.command, .option]) { $0.paste(.values) }
        act(edit, "Вставить только оформление", "v", [.command, .control]) { $0.paste(.formats) }
        std(edit, "Выбрать всё", #selector(NSText.selectAll(_:)), "a")
        edit.addItem(.separator())
        act(edit, "Заполнить вниз", "d") { $0.fillDown(false) }
        act(edit, "Заполнить вправо", "r") { $0.fillDown(true) }
        // Клавиша не назначается пункту: иначе она перестала бы стирать буквы в полях
        Keys.note(T("Очистить"), "\u{8}", []); Keys.note(T("Удалить диаграмму"), "\u{8}", [])
        act(edit, "Очистить") { $0.clear() }
        edit.addItem(.separator())
        act(edit, "Найти и заменить…", "f") { FindPanel.open($0) }
        act(edit, "Найти следующее", "g") { FindPanel.step($0, 1) }
        act(edit, "Найти предыдущее", "g", [.command, .shift]) { FindPanel.step($0, -1) }

        let ins = menu("Вставка")
        act(ins, "Вставить строки", "+", [.command, .shift]) { $0.insertRows() }
        act(ins, "Вставить столбцы", "+", [.command, .option]) { $0.insertCols() }
        act(ins, "Удалить строки", "-", [.command, .control]) { $0.deleteRows() }
        act(ins, "Удалить столбцы", "-", [.command, .option]) { $0.deleteCols() }
        ins.addItem(.separator())
        act(ins, "Новый лист", "t", [.command, .shift]) { $0.addSheet() }
        act(ins, "Автосумма", "t", [.command, .option]) { $0.total("SUM") }
        act(ins, "Имена…", "n", [.command, .control]) { NamesView.open($0) }
        act(ins, "Графики в ячейках") { SparkView.open($0, "line") }
        act(ins, "Ссылка…", "k") { $0.editLink() }
        act(ins, "Диаграмма", "d", [.command, .shift]) { $0.insertChart(.column) }
        act(ins, "Сводная диаграмма", "p", [.command, .control]) { $0.insertPivotChart() }
        act(ins, "Сводная таблица", "p", [.command, .option]) { $0.insertPivot() }
        act(ins, "Срез…") { $0.openSlicers() }
        act(ins, "Умная таблица", "t") { $0.makeTable("TableStyleMedium7") }
        ins.addItem(.separator())
        act(ins, "Рисунок…", "i", [.command, .shift]) { $0.choosePicture() }
        act(ins, "Надпись") { $0.unpick(); $0.tab = "insert"; $0.tool = "shape:note" }
        act(ins, "Значки") { IconPanel.open($0) }
        act(ins, "Формула…", "e", [.command, .control]) { $0.unpick(); $0.editEquation() }
        act(ins, "Символы…", "y", [.command, .control]) { SymbolPanel.open($0) }
        ins.addItem(.separator())
        act(ins, "Флажок", "x", [.command, .option]) { $0.checks() }
        act(ins, "Форма…") { FormPanel.open($0) }

        let fmt = menu("Формат")
        act(fmt, "Формат ячеек…", "1") { $0.formatCells() }
        fmt.addItem(.separator())
        act(fmt, "Полужирный", "b") { $0.bold() }
        act(fmt, "Курсив", "i") { $0.italic() }
        act(fmt, "Подчёркнутый", "u") { e in e.under(e.state.under ? nil : "single") }
        act(fmt, "Зачёркнутый", "x", [.command, .shift]) { $0.strike() }
        act(fmt, "Увеличить размер шрифта", ">", [.command, .shift]) { $0.grow(1) }
        act(fmt, "Уменьшить размер шрифта", "<", [.command, .shift]) { $0.grow(-1) }
        act(fmt, "Формат по образцу", "c", [.command, .shift]) { $0.pickFormat() }
        act(fmt, "Убрать форматирование", "\u{8}", [.command, .control]) { $0.plain() }
        fmt.addItem(.separator())
        act(fmt, "По левому краю", "l") { $0.align("left") }
        act(fmt, "По центру", "e") { $0.align("center") }
        act(fmt, "Перенос по словам") { $0.wrap() }
        act(fmt, "Объединить и поместить в центре", "m", [.command, .shift]) { $0.merge("center") }
        fmt.addItem(.separator())
        act(fmt, "Общий", "1", [.command, .control]) { $0.code("General") }
        act(fmt, "С разделением тысяч", "2", [.command, .control]) { $0.code("#,##0.00") }
        act(fmt, "Короткая дата", "3", [.command, .control]) { $0.code("dd.mm.yyyy") }
        act(fmt, "Денежный, рубли", "4", [.command, .control]) { $0.code("#,##0.00\\ \"₽\"") }
        act(fmt, "Процентный", "5", [.command, .control]) { $0.code("0%") }
        fmt.addItem(.separator())
        act(fmt, "Новое правило…", "n", [.command, .option]) { $0.newCond(RuleForm("cell")) }
        act(fmt, "Все правила…") { $0.manageConds() }
        fmt.addItem(.separator())
        act(fmt, "Подобрать ширину", "w", [.command, .option]) { $0.autofit(cols: true) }
        act(fmt, "Подобрать высоту") { $0.autofit(cols: false) }
        act(fmt, "Скрыть строки", "9") { $0.hide(true, cols: false) }
        act(fmt, "Показать строки", "9", [.command, .shift]) { $0.hide(false, cols: false) }

        let draw = menu("Рисование")
        act(draw, "Перо", "p", [.command, .shift]) { $0.hold(InkHand.pen) }
        act(draw, "Ластик", "e", [.command, .shift]) { $0.hold(InkHand.rub) }
        act(draw, "Лассо", "l", [.command, .shift]) { $0.hold(InkHand.lasso) }
        draw.addItem(.separator())
        act(draw, "Преобразовать в фигуру") { if $0.inks.isEmpty { NSSound.beep() } else { $0.inkToShape() } }
        act(draw, "Преобразовать в текст") { if $0.inks.isEmpty { NSSound.beep() } else { $0.tool = nil; $0.inkToText() } }

        let data = menu("Данные")
        act(data, "Сортировка по возрастанию", String(UnicodeScalar(NSUpArrowFunctionKey)!), [.command, .option]) { $0.sort(up: true) }
        act(data, "Сортировка по убыванию", String(UnicodeScalar(NSDownArrowFunctionKey)!), [.command, .option]) { $0.sort(up: false) }
        act(data, "Своя сортировка", "r", [.command, .shift]) { $0.customSort() }
        data.addItem(.separator())
        act(data, "Фильтр", "f", [.command, .shift]) { $0.toggleFilter() }
        act(data, "Применить снова", "l", [.command, .option]) { $0.refilter() }
        act(data, "Сбросить фильтр", "f", [.command, .option]) { $0.clearFilters() }
        data.addItem(.separator())
        act(data, "Расширенный фильтр…") { $0.openWideFilter() }
        act(data, "Подбор параметра…") { $0.goalSeek() }
        act(data, "Проверка данных", "g", [.command, .option]) { $0.editRule() }
        act(data, "Убрать повторы") { $0.dropTwins() }
        act(data, "Текст по столбцам") { $0.splitText() }
        data.addItem(.separator())
        act(data, "Сгруппировать", "k", [.command, .shift]) { $0.group(1) }
        act(data, "Разгруппировать", "j", [.command, .shift]) { $0.group(-1) }
        act(data, "Группы по формулам") { $0.groupByFormulas() }
        act(data, "Свернуть всё") { $0.foldAll(true) }
        act(data, "Развернуть всё") { $0.foldAll(false) }
        data.addItem(.separator())
        act(data, "Обновить сводные", "r", [.command, .option]) { $0.refreshPivots() }
        act(data, "Пересчитать всё", "=", [.command, .option]) { $0.edit("Пересчитать всё", all: true) {} }

        let rev = menu("Рецензирование")
        act(rev, "Орфография", ";") { SpellPanel.open($0) }
        rev.addItem(.separator())
        act(rev, "Создать примечание", "m", [.command, .option]) { $0.startRemark() }
        act(rev, "Следующее примечание") { $0.nextRemark(1) }
        act(rev, "Предыдущее примечание") { $0.nextRemark(-1) }
        act(rev, "Область примечаний") { $0.side = $0.side == "remarks" ? nil : "remarks" }
        rev.addItem(.separator())
        act(rev, "Сравнить с другой книгой…") { $0.compareBooks() }
        rev.addItem(.separator())
        act(rev, "Защитить лист") { if $0.shield == nil { ProtectView.open($0) } else { $0.unprotect() } }
        act(rev, "Защитить книгу") { $0.toggleBookGuard() }

        let view = menu("Вид")
        act(view, "Увеличить", "=") { e in e.zoom(e.sheet.zoom * 1.15) }
        act(view, "Уменьшить", "-") { e in e.zoom(e.sheet.zoom / 1.15) }
        act(view, "Обычный масштаб", "0") { $0.zoom(1) }
        view.addItem(.separator())
        act(view, "Закрепить верхнюю строку") { $0.freeze("row") }
        act(view, "Закрепить первый столбец") { $0.freeze("col") }
        act(view, "Закрепить до курсора") { $0.freeze("here") }
        act(view, "Снять закрепление") { $0.freeze("none") }
        view.addItem(.separator())
        act(view, "Сетка") { $0.gridlines() }
        act(view, "Пометки ячеек") { $0.toggleMarks() }
        act(view, "Границы страниц") { $0.toggleBorders() }
        act(view, "Следующий лист", String(UnicodeScalar(NSRightArrowFunctionKey)!), [.command, .option]) { $0.grid?.turnSheet(1) }
        act(view, "Предыдущий лист", String(UnicodeScalar(NSLeftArrowFunctionKey)!), [.command, .option]) { $0.grid?.turnSheet(-1) }

        for (a, b) in [("Примечание…", "Создать примечание"), ("Открыть примечание", "Создать примечание"), ("Проверка данных…", "Проверка данных"), ("Убрать фильтр", "Фильтр"), ("По возрастанию", "Сортировка по возрастанию"), ("По убыванию", "Сортировка по убыванию"), ("100%", "Обычный масштаб"), ("Условное форматирование", "Новое правило…"), ("Своя формула…", "Новое правило…"), ("Найти", "Найти и заменить…"), ("Удалить строки и столбцы", "Удалить строки"), ("Применить снова после правок", "Применить снова"), ("Столбцы", "Диаграмма"), ("Значения", "Вставить только значения"), ("Оформление", "Вставить только оформление")] { Keys.same(T(a), T(b)) }

        let win = menu("Окно")
        std(win, "Свернуть в Dock", #selector(NSWindow.performMiniaturize(_:)), "m")
        std(win, "Изменить масштаб окна", #selector(NSWindow.performZoom(_:)))
        NSApp.windowsMenu = win
        NSApp.mainMenu = main
    }
}
