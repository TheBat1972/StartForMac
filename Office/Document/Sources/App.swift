// Программа: документы, меню, настройки, сохранение.
import AppKit
import SwiftUI
import PDFKit
import UniformTypeIdentifiers

@objc(WDoc)
final class WDoc: NSDocument {
    static let docx = "org.openxmlformats.wordprocessingml.document"
    private(set) var editor: Editor!
    private var backedUp = false

    override init() {
        super.init()
        if let d = Res.data("blank", "docx"), let p = try? Pack(data: d) { WDoc.greet(p); p.sign(); attach(Editor(p)) }
    }
    /// Новый документ начинается последним использованным шрифтом и размером
    private static func greet(_ p: Pack) {
        Editor.start(p)
        // Запомненный в «Конструкторе» вид важнее, пока после него не выбрали другой шрифт или размер
        if Editor.hasStart, Habit.text("font") == nil, UserDefaults.standard.object(forKey: "habit.size") == nil { return }
        guard let part = p.related(p.main, "styles") else { return }
        p.edit(part) { t in
            guard let r = t.at("docDefaults/rPrDefault/rPr") else { return }
            if let f = Habit.text("font"), !f.isEmpty { r.set(W("rFonts", nil, [("ascii", f), ("hAnsi", f), ("cs", f)]), "rFonts", Order.run) }
            let s = String(Int(Habit.number("size", 11) * 2))
            r.set(W("sz", s), "sz", Order.run); r.set(W("szCs", s), "szCs", Order.run)
        }
    }
    private func attach(_ e: Editor) { e.document = self; editor = e; undoManager?.levelsOfUndo = 200 }

    override class var autosavesInPlace: Bool { false }
    override class func canConcurrentlyReadDocuments(ofType: String) -> Bool { false }
    /// Пока тип не назначен, macOS узнаёт его отсюда же: без этой отметки вопрос ходил бы по кругу до падения
    private var asking = false
    override func writableTypes(for op: NSDocument.SaveOperationType) -> [String] {
        if asking { return [WDoc.docx] }
        asking = true; defer { asking = false }
        return [fileType ?? WDoc.docx]
    }
    override func fileNameExtension(forType t: String, saveOperation: NSDocument.SaveOperationType) -> String? {
        if let e = fileURL?.pathExtension, !e.isEmpty, t == fileType { return e }
        return super.fileNameExtension(forType: t, saveOperation: saveOperation) ?? "docx"
    }
    override func defaultDraftName() -> String { T("Документ") }

    override func makeWindowControllers() {
        if foreign {
            // Прежний файл остаётся как есть: сохранение предложит новое имя с .docx
            foreign = false
            let n = fileURL?.deletingPathExtension().lastPathComponent
            fileURL = nil; fileType = WDoc.docx
            if let x = n { displayName = x }
        }
        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1240, height: 880), styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
        w.contentView = NSHostingView(rootView: EditorView(e: editor))
        w.tabbingMode = .preferred
        w.center()
        let c = NSWindowController(window: w)
        c.windowFrameAutosaveName = "DocumentWindow"
        addWindowController(c)
    }

    private var foreign = false                      // открыт .doc или другой прежний формат: сохраняться он будет как .docx
    override func read(from data: Data, ofType t: String) throws {
        // Начало «PK» — это уже нынешний формат, что бы ни говорило расширение
        if data.starts(with: [0x50, 0x4B]), t != "org.oasis-open.opendocument.text" { attach(Editor(try Pack(data: data))); return }
        attach(Editor(try Pack(data: try WDoc.modern(data, t)))); foreign = true
    }
    /// Прежний .doc, .rtf, .odt и простой текст читает сама macOS; дальше это обычный .docx
    static func modern(_ d: Data, _ t: String) throws -> Data {
        let kinds: [String: NSAttributedString.DocumentType] = ["com.microsoft.word.doc": .docFormat, "public.rtf": .rtf, "org.oasis-open.opendocument.text": .openDocument, "public.plain-text": .plain]
        var o: [NSAttributedString.DocumentReadingOptionKey: Any] = [:], a: NSDictionary?
        if let k = kinds[t] { o[.documentType] = k }
        if t == "public.plain-text", String(data: d, encoding: .utf8) != nil { o[.characterEncoding] = String.Encoding.utf8.rawValue }
        guard let s = try? NSAttributedString(data: d, options: o, documentAttributes: &a), s.length > 0 else { throw FileError(T("Не удалось прочитать файл. Возможно, он защищён паролем или повреждён")) }
        var w: [NSAttributedString.DocumentAttributeKey: Any] = [.documentType: NSAttributedString.DocumentType.officeOpenXML]
        for k in [NSAttributedString.DocumentAttributeKey.paperSize, .leftMargin, .rightMargin, .topMargin, .bottomMargin, .title, .author] { if let v = a?[k.rawValue] { w[k] = v } }
        return try s.data(from: NSRange(location: 0, length: s.length), documentAttributes: w)
    }
    override func data(ofType t: String) throws -> Data { try editor.serialize() }

    /// Незаконченная правка колонтитула попадает в файл
    override func save(withDelegate d: Any?, didSave s: Selector?, contextInfo c: UnsafeMutableRawPointer?) {
        editor.closeHead()
        if let u = fileURL, held(u) {
            let q = NSAlert()
            q.alertStyle = .warning
            q.messageText = T("Файл занят другой программой")
            q.informativeText = Tf("Документ «%@» держит другая программа, например Word, в котором файл открыт или который ждёт ответа на вопрос. Закройте файл там и сохраните ещё раз. Ваши изменения на месте.", u.lastPathComponent)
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
    override func canClose(withDelegate d: Any, shouldClose s: Selector?, contextInfo c: UnsafeMutableRawPointer?) { editor.closeHead(); super.canClose(withDelegate: d, shouldClose: s, contextInfo: c) }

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
    override func printOperation(withSettings s: [NSPrintInfo.AttributeKey: Any]) throws -> NSPrintOperation {
        editor.closeHead()
        guard let d = editor.pages.pdf(color: false), let p = PDFDocument(data: d) else { throw FileError(T("Не удалось подготовить печать")) }
        let info = printInfo
        info.orientation = editor.geo.w > editor.geo.h ? .landscape : .portrait
        info.topMargin = 0; info.bottomMargin = 0; info.leftMargin = 0; info.rightMargin = 0
        for (k, v) in s { info.dictionary()[k.rawValue] = v }
        guard let op = p.printOperation(for: info, scalingMode: .pageScaleToFit, autoRotate: true) else { throw FileError(T("Не удалось подготовить печать")) }
        return op
    }
    override func close() {
        if Dictation.shared.e === editor { Dictation.shared.stop() }
        Rescue.shared.drop(self)
        super.close()
        if NSDocumentController.shared.documents.isEmpty { SettingsWindow.shared.close() }
    }
    /// Совсем нетронутый новый документ: его окно закрывается, когда открывают настоящий файл
    var pristine: Bool { fileURL == nil && !isDocumentEdited }
}

/// Копии файлов до первой перезаписи: на случай, если после правки что-то окажется не так
enum Backup {
    static var folder: URL { FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("Document/Backups", isDirectory: true) }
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
        a.informativeText = Tf("Будут удалены копии всех документов, сделанные до изменений: %@ (%@). Сами документы останутся на месте. Вернуть копии будет нельзя.", String(sum.count), sum.size)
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
    override var defaultType: String? { WDoc.docx }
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
    private static var field: NSTextView? { NSApp.keyWindow?.firstResponder as? NSTextView }

    static func undo(_ e: Editor) { let u = field?.undoManager ?? e.pane?.undoManager ?? e.undo; if u?.canUndo == true { u?.undo() } else { NSSound.beep() } }
    static func redo(_ e: Editor) { let u = field?.undoManager ?? e.pane?.undoManager ?? e.undo; if u?.canRedo == true { u?.redo() } else { NSSound.beep() } }
    static func exportPDF(_ e: Editor) {
        e.closeHead()
        let p = NSSavePanel()
        p.allowedContentTypes = [.pdf]
        p.nameFieldStringValue = (e.document?.fileURL?.deletingPathExtension().lastPathComponent ?? T("Документ")) + ".pdf"
        guard p.runModal() == .OK, let u = p.url else { return }
        do {
            guard let d = e.pages.pdf() else { throw FileError(T("Не удалось создать PDF")) }
            try d.write(to: u, options: .atomic)
        } catch { NSAlert(error: error).runModal() }
    }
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
    @State private var spell = Habit.flag("spell", true)
    @State private var fixes = Habit.flag("fixes", false)
    @State private var quotes = Habit.flag("quotes", true)
    @State private var dashes = Habit.flag("dashes", true)
    @State private var autonum = Habit.flag("autonum", true)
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
    /// Настройка набора действует сразу во всех открытых документах
    private func typing(_ k: String, _ v: Bool) {
        Habit.set(k, v)
        for d in NSDocumentController.shared.documents { for s in (d as? WDoc)?.editor.pages.sheets ?? [] { for p in s.views { if let e = p.editor { p.setup(e) } } } }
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
            Text(T("При наборе")).font(.headline)
            Toggle(T("Подчёркивать ошибки"), isOn: Binding(get: { spell }, set: { spell = $0; typing("spell", $0) }))
            Toggle(T("Исправлять опечатки"), isOn: Binding(get: { fixes }, set: { fixes = $0; typing("fixes", $0) }))
            Toggle(T("Ставить «ёлочки» вместо прямых кавычек"), isOn: Binding(get: { quotes }, set: { quotes = $0; typing("quotes", $0) }))
            Toggle(T("Заменять два дефиса на тире"), isOn: Binding(get: { dashes }, set: { dashes = $0; typing("dashes", $0) }))
            Toggle(T("Продолжать нумерацию: 1.  1)  1.1"), isOn: Binding(get: { autonum }, set: { autonum = $0; typing("autonum", $0) }))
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

        let app = menu("Документ")
        std(app, "О программе «Документ»", #selector(NSApplication.orderFrontStandardAboutPanel(_:)))
        app.addItem(.separator())
        app.addItem(ActionItem(T("Настройки…"), key: ",") { SettingsWindow.shared.show() })
        app.addItem(.separator())
        std(app, "Скрыть «Документ»", #selector(NSApplication.hide(_:)), "h")
        std(app, "Скрыть остальные", #selector(NSApplication.hideOtherApplications(_:)), "h", [.command, .option])
        app.addItem(.separator())
        std(app, "Завершить «Документ»", #selector(NSApplication.terminate(_:)), "q")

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
        act(file, "Сведения о документе…", "i", [.command, .option]) { $0.editInfo() }
        act(file, "Экспорт в PDF…", "e", [.command, .shift]) { Actions.exportPDF($0) }
        std(file, "Печать…", #selector(NSDocument.printDocument(_:)), "p")

        let edit = menu("Правка")
        act(edit, "Отменить", "z") { Actions.undo($0) }
        act(edit, "Вернуть", "z", [.command, .shift]) { Actions.redo($0) }
        edit.addItem(.separator())
        std(edit, "Вырезать", #selector(NSText.cut(_:)), "x")
        std(edit, "Копировать", #selector(NSText.copy(_:)), "c")
        std(edit, "Вставить", #selector(NSText.paste(_:)), "v")
        std(edit, "Вставить только текст", #selector(NSTextView.pasteAsPlainText(_:)), "v", [.command, .shift, .option])
        std(edit, "Выбрать всё", #selector(NSText.selectAll(_:)), "a")
        edit.addItem(.separator())
        act(edit, "Найти и заменить…", "f") { FindPanel.open($0) }
        act(edit, "Найти следующее", "g") { FindPanel.step($0, 1) }
        act(edit, "Найти предыдущее", "g", [.command, .shift]) { FindPanel.step($0, -1) }

        edit.addItem(.separator())
        act(edit, "Диктовка", "d", [.command, .shift]) { Dictation.shared.toggle($0) }
        act(edit, "Удалить пустые страницы") { $0.dropBlanks() }

        let ins = menu("Вставка")
        act(ins, "Ссылка…", "k") { $0.editLink() }
        act(ins, "Рисунок…") { $0.choosePicture() }
        act(ins, "Формула…", "=", [.command, .option]) { $0.editFormula() }
        act(ins, "Символы…", "t", [.command, .option]) { SymbolPanel.open($0) }
        act(ins, "Диаграмма") { $0.addChart(.column) }
        act(ins, "Сноска…", "f", [.command, .option]) { $0.editFoot(nil) }
        act(ins, "Оглавление") { $0.insertToc() }
        act(ins, "Обновить ссылки и оглавление") { $0.updateRefs() }
        act(ins, "Надпись") { $0.tool = InkHand.shape + "note" }
        act(ins, "Значки…") { IconPanel.open($0) }
        ins.addItem(.separator())
        act(ins, "Разрыв страницы", "\r") { $0.pageBreak() }
        act(ins, "Разрыв столбца", "\r", [.command, .shift]) { $0.columnBreak() }
        act(ins, "Новый раздел") { $0.sectionBreak() }
        ins.addItem(.separator())
        act(ins, "Верхний колонтитул") { $0.openHead(nil, top: true) }
        act(ins, "Нижний колонтитул") { $0.openHead(nil, top: false) }

        let fmt = menu("Формат")
        act(fmt, "Полужирный", "b") { $0.bold() }
        act(fmt, "Курсив", "i") { $0.italic() }
        act(fmt, "Подчёркнутый", "u") { e in e.under(e.state.under ? nil : "single") }
        act(fmt, "Зачёркнутый", "x", [.command, .shift]) { $0.strike() }
        act(fmt, "Надстрочный", "=", [.command, .shift]) { $0.vert("superscript") }
        act(fmt, "Подстрочный", "=", [.command, .control]) { $0.vert("subscript") }
        act(fmt, "Увеличить размер шрифта", ">", [.command, .shift]) { $0.grow(1) }
        act(fmt, "Уменьшить размер шрифта", "<", [.command, .shift]) { $0.grow(-1) }
        act(fmt, "Формат по образцу", "c", [.command, .shift]) { $0.copyFormat() }
        act(fmt, "Убрать форматирование", "\u{8}", [.command, .control]) { $0.plainText() }
        fmt.addItem(.separator())
        act(fmt, "По левому краю", "l") { $0.align("left") }
        act(fmt, "По центру", "e") { $0.align("center") }
        act(fmt, "По правому краю", "r") { $0.align("right") }
        act(fmt, "По ширине", "j") { $0.align("both") }
        fmt.addItem(.separator())
        act(fmt, "Маркеры", "l", [.command, .shift]) { $0.toggleList("bullet") }
        act(fmt, "Нумерация", "7", [.command, .shift]) { $0.toggleList("number") }
        act(fmt, "Увеличить отступ", "]") { $0.indent(1) }
        act(fmt, "Уменьшить отступ", "[") { $0.indent(-1) }
        fmt.addItem(.separator())
        act(fmt, "Обычный", "0", [.command, .option]) { $0.style($0.book.normal) }
        for k in 1...3 {
            let t = Tf("Заголовок %@", String(k))
            Keys.note(t, String(k), [.command, .option])
            fmt.addItem(ActionItem(t, key: String(k), [.command, .option]) { if let e = Actions.editor, let s = e.book.gallery.first(where: { $0.name == Tf("Заголовок %@", String(k)) }) { e.style(s.id) } else { NSSound.beep() } })
        }

        let rev = menu("Рецензирование")
        act(rev, "Новое примечание", "a", [.command, .option]) { $0.startRemark() }
        act(rev, "Следующее примечание") { $0.stepRemark(1) }
        rev.addItem(.separator())
        act(rev, "Записывать исправления", "e", [.command, .option]) { $0.setTracking(!$0.tracking) }
        act(rev, "Следующее исправление") { $0.stepEdit(1) }
        act(rev, "Принять исправление") { $0.decide(true) }
        act(rev, "Отклонить исправление") { $0.decide(false) }
        rev.addItem(.separator())
        act(rev, "Сравнить с другим документом…") { $0.compare() }
        let view = menu("Вид")
        act(view, "Увеличить", "=") { e in e.scroll?.zoom(e.zoom * 1.15) }
        act(view, "Уменьшить", "-") { e in e.scroll?.zoom(e.zoom / 1.15) }
        act(view, "Обычный масштаб", "0") { $0.scroll?.zoom(1.25) }
        act(view, "По ширине окна", "9") { $0.scroll?.fitWidth() }
        view.addItem(.separator())
        act(view, "Список заголовков", "n", [.command, .option]) { $0.openOutline(!$0.outline) }
        act(view, "Линейки", "r", [.command, .option]) { $0.rulers.toggle() }
        act(view, "Знаки форматирования", "8") { $0.signs.toggle() }

        let win = menu("Окно")
        std(win, "Свернуть в Dock", #selector(NSWindow.performMiniaturize(_:)), "m")
        std(win, "Изменить масштаб окна", #selector(NSWindow.performZoom(_:)))
        NSApp.windowsMenu = win
        NSApp.mainMenu = main
    }
}
