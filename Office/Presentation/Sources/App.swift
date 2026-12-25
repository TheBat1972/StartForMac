// Программа: документы, меню, настройки, сохранение, показ.
import AppKit
import SwiftUI
import PDFKit
import AVFoundation
import UniformTypeIdentifiers

// MARK: - Документ

@objc(PDoc)
final class PDoc: NSDocument {
    static let pptx = "org.openxmlformats.presentationml.presentation"
    private(set) var editor: Editor!
    private var backedUp = false

    override init() {
        super.init()
        if let d = Res.data("blank", "pptx"), let deck = try? Deck(data: d) { deck.sign(); attach(deck) }
    }
    private func attach(_ d: Deck) { let e = Editor(d); e.document = self; editor = e }

    override class var autosavesInPlace: Bool { false }
    override class func canConcurrentlyReadDocuments(ofType: String) -> Bool { false }
    /// Пока тип не назначен, macOS узнаёт его отсюда же: без этой отметки вопрос ходил бы по кругу до падения
    private var asking = false
    override func writableTypes(for op: NSDocument.SaveOperationType) -> [String] {
        if asking { return [PDoc.pptx] }
        asking = true; defer { asking = false }
        return [fileType ?? PDoc.pptx]
    }
    override func fileNameExtension(forType t: String, saveOperation: NSDocument.SaveOperationType) -> String? {
        if let e = fileURL?.pathExtension, !e.isEmpty, t == fileType { return e }
        return super.fileNameExtension(forType: t, saveOperation: saveOperation) ?? "pptx"
    }
    private var oldName: String?
    override func defaultDraftName() -> String { oldName ?? T("Презентация") }

    override func makeWindowControllers() {
        if foreign, let u = fileURL {
            oldName = u.deletingPathExtension().lastPathComponent
            foreign = false
            fileURL = nil; fileType = PDoc.pptx; fileModificationDate = nil
            updateChangeCount(.changeDone)
        }
        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1320, height: 860), styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
        w.contentView = NSHostingView(rootView: EditorView(e: editor))
        w.tabbingMode = .preferred
        w.center()
        let c = NSWindowController(window: w)
        c.windowFrameAutosaveName = "PresentationWindow"
        addWindowController(c)
    }

    private var foreign = false                      // открыт прежний .ppt: сохраняться он будет как .pptx, сам файл не меняется

    override func read(from data: Data, ofType t: String) throws {
        // Новый формат — архив, он начинается с букв PK. Прежний .ppt устроен иначе
        guard data.prefix(4) == Data([0xD0, 0xCF, 0x11, 0xE0]) else { attach(try Deck(data: data)); return }
        let old = try OldSlides(data)
        guard let d = Res.data("blank", "pptx") else { throw PptxError(T("Не удалось прочитать файл. Возможно, он защищён паролем или повреждён")) }
        let deck = try Deck(data: d)
        deck.sign()
        old.deck(deck)
        attach(deck); foreign = true
    }
    override func data(ofType t: String) throws -> Data { try editor.deck.serialize() }

    /// Незаконченный ввод попадает в файл: текст на слайде и заметки сначала фиксируются
    func finishInput() {
        editor.commit()
        if let n = editor.notesView, n.window?.firstResponder === n, let p = editor.part { editor.setNotes(n.string, slide: p) }
    }
    override func save(withDelegate d: Any?, didSave s: Selector?, contextInfo c: UnsafeMutableRawPointer?) {
        finishInput()
        if let u = fileURL, held(u) {
            let q = NSAlert()
            q.alertStyle = .warning
            q.messageText = T("Файл занят другой программой")
            q.informativeText = Tf("Презентацию «%@» держит другая программа, например PowerPoint, в котором файл открыт или который ждёт ответа на вопрос. Закройте файл там и сохраните ещё раз. Ваши изменения на месте.", u.lastPathComponent)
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
    override func runModalSavePanel(for op: NSDocument.SaveOperationType, delegate d: Any?, didSave s: Selector?, contextInfo c: UnsafeMutableRawPointer?) {
        finishInput(); super.runModalSavePanel(for: op, delegate: d, didSave: s, contextInfo: c)
    }
    override func canClose(withDelegate d: Any, shouldClose s: Selector?, contextInfo c: UnsafeMutableRawPointer?) { finishInput(); super.canClose(withDelegate: d, shouldClose: s, contextInfo: c) }

    /// Файл действительно записан: об этом говорит нижняя строка. После ошибки или отмены надписи нет
    override func save(to url: URL, ofType t: String, for op: NSDocument.SaveOperationType, completionHandler done: @escaping (Error?) -> Void) {
        super.save(to: url, ofType: t, for: op) { [weak self] err in
            if err == nil, op == .saveOperation || op == .saveAsOperation { self?.editor.noteSaved() }
            done(err)
        }
    }

    override func write(to url: URL, ofType t: String, for op: NSDocument.SaveOperationType, originalContentsURL o: URL?) throws {
        if op == .saveOperation, !backedUp, let u = fileURL { Backup.keep(u); backedUp = true }
        try super.write(to: url, ofType: t, for: op, originalContentsURL: o)
    }

    override func printOperation(withSettings s: [NSPrintInfo.AttributeKey: Any]) throws -> NSPrintOperation {
        finishInput()
        guard let d = Renderer.pdf(editor.deck), let p = PDFDocument(data: d) else { throw PptxError(T("Не удалось подготовить печать")) }
        let info = printInfo
        info.orientation = editor.deck.size.width > editor.deck.size.height ? .landscape : .portrait
        for (k, v) in s { info.dictionary()[k.rawValue] = v }
        guard let op = p.printOperation(for: info, scalingMode: .pageScaleToFit, autoRotate: true) else { throw PptxError(T("Не удалось подготовить печать")) }
        return op
    }

    /// Закрыта последняя презентация: открытое окно настроек не должно держать программу
    override func close() {
        super.close()
        if NSDocumentController.shared.documents.isEmpty { SettingsWindow.shared.close() }
    }

    /// Совсем нетронутый новый документ: его окно закрывается, когда открывают настоящий файл
    var pristine: Bool { fileURL == nil && !isDocumentEdited && !editor.textMode }
}

/// Копии файлов до первой перезаписи: на случай, если после правки что-то окажется не так
enum Backup {
    static var folder: URL { FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("Presentation/Backups", isDirectory: true) }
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
        a.informativeText = Tf("Будут удалены копии всех презентаций, сделанные до изменений: %@ (%@). Сами презентации останутся на месте. Вернуть копии будет нельзя.", String(sum.count), sum.size)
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
    override var defaultType: String? { PDoc.pptx }
    override func documentClass(forType t: String) -> AnyClass? { PDoc.self }
    override func openDocument(withContentsOf u: URL, display: Bool, completionHandler done: @escaping (NSDocument?, Bool, Error?) -> Void) {
        let empty = documents.compactMap { $0 as? PDoc }.filter { $0.pristine }
        super.openDocument(withContentsOf: u, display: display) { d, was, err in
            if d != nil { for x in empty where x !== d && x.pristine { x.close() } }
            done(d, was, err)
        }
    }
}

// MARK: - Действия, общие для меню и ленты

enum Actions {
    static var editor: Editor? { (NSDocumentController.shared.currentDocument as? PDoc)?.editor }
    private static var field: NSTextView? { NSApp.keyWindow?.firstResponder as? NSTextView }

    static func undo(_ e: Editor) { if let t = e.canvas?.textView, t.undoManager?.canUndo == true { t.undoManager?.undo() } else { e.commit(); e.document?.undoManager?.undo() } }
    static func redo(_ e: Editor) { if let t = e.canvas?.textView, t.undoManager?.canRedo == true { t.undoManager?.redo() } else { e.commit(); e.document?.undoManager?.redo() } }
    static func cut(_ e: Editor) { if let t = field { t.cut(nil) } else if let t = e.canvas?.textView { t.cut(nil) } else { e.cut() } }
    static func copy(_ e: Editor) { if let t = field { t.copy(nil) } else if let t = e.canvas?.textView { t.copy(nil) } else { e.copy() } }
    static func paste(_ e: Editor) { if let t = field { t.paste(nil) } else if let t = e.canvas?.textView { t.paste(nil) } else { e.paste() } }
    static func selectAll(_ e: Editor) { if let t = field { t.selectAll(nil) } else { e.selectAll() } }

    /// presenter: true — с экраном докладчика даже на одном мониторе
    static func show(_ e: Editor, from i: Int, presenter: Bool? = nil) {
        e.document?.finishInput()
        let was = e.masterMode
        e.setMaster(false)
        let first = was && i > 0 ? e.index : i
        guard e.slides.contains(where: { !e.deck.isHidden($0) }) else { NSSound.beep(); return }
        let eyes = e.slides.contains { p in Cameo.on(e.deck.tree(p)).flatMap { e.deck.tree(p)?.at("cSld/spTree")?.kids[$0] }.map { !Cameo.isTaken($0) } ?? false }
        // Без разрешения показ всё равно идёт, просто на месте камео пусто
        Cam.ready(camera: eyes, mic: false) { _ in Show.start(e, from: first, presenter: presenter) }
    }

    static func exportPDF(_ e: Editor) {
        e.document?.finishInput()
        let p = NSSavePanel()
        p.allowedContentTypes = [.pdf]
        p.nameFieldStringValue = (e.document?.fileURL?.deletingPathExtension().lastPathComponent ?? T("Презентация")) + ".pdf"
        guard p.runModal() == .OK, let u = p.url else { return }
        do {
            guard let d = Renderer.pdf(e.deck) else { throw PptxError(T("Не удалось создать PDF")) }
            try d.write(to: u, options: .atomic)
        } catch { NSAlert(error: error).runModal() }
    }

    static func exportImage(_ e: Editor) {
        e.document?.finishInput()
        guard let part = e.part else { return }
        let p = NSSavePanel()
        p.allowedContentTypes = [.png]
        p.nameFieldStringValue = T("Слайд") + " \(e.index + 1).png"
        guard p.runModal() == .OK, let u = p.url else { return }
        do {
            guard let i = Renderer.image(e.deck, part, number: e.index + 1, width: 1920, scale: 1), let t = i.tiffRepresentation, let d = NSBitmapImageRep(data: t)?.representation(using: .png, properties: [:]) else { throw PptxError(T("Не удалось создать картинку")) }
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
    @State private var spell = Spelling.live
    @State private var fixes = Spelling.fixes
    @State private var points = Punctuation.on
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
            Text(T("Орфография")).font(.headline)
            Toggle(T("Подчёркивать ошибки"), isOn: Binding(get: { spell }, set: { spell = $0; Spelling.live = $0 }))
            Toggle(T("Проверять пунктуацию"), isOn: Binding(get: { points }, set: { points = $0; Punctuation.on = $0 }))
            Toggle(T("Исправлять опечатки при наборе"), isOn: Binding(get: { fixes }, set: { fixes = $0; Spelling.fixes = $0 }))
            Spacer().frame(height: 8)
            Text(T("Шрифты")).font(.headline)
            Toggle(T("Использовать шрифты установленного Microsoft Office"), isOn: Binding(get: { office }, set: { office = $0; UserDefaults.standard.set(!$0, forKey: "noOfficeFonts") }))
            Text(T("Если Office установлен на этом Mac, Calibri и другие его шрифты отображаются точно. Действует после перезапуска.")).font(.caption).foregroundColor(.secondary).fixedSize(horizontal: false, vertical: true)
            Spacer().frame(height: 8)
            BackupSettings()
            Spacer().frame(height: 8)
            MindSettings()
        }
        .padding(24)
        .frame(width: 380, alignment: .leading)
    }
}

// MARK: - Меню и запуск

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private var recent = NSMenu()
    private var presenterMark: NSObjectProtocol?

    func applicationWillFinishLaunching(_ n: Notification) {
        setupMenu()
        NSDocumentController.shared.autosavingDelay = 60   // черновик на случай сбоя, сам файл не трогается
    }
    func applicationDidFinishLaunching(_ n: Notification) {
        Quiet.restore()          // прошлый показ мог оборваться вместе с программой
        AppTheme.apply()
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) { Backup.tidy() }      // копии старше срока
        Spelling.watchMenus()
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { MindLink.shared.wake() }       // помощник ИИ готов без захода в настройки
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { _ = FontList.all() }      // чтобы список шрифтов открывался сразу
        if !UserDefaults.standard.bool(forKey: "noOfficeFonts") { Fonts.useOffice(); Fonts.useOfficeDownloaded() }
        NotificationCenter.default.addObserver(forName: .languageChanged, object: nil, queue: .main) { [weak self] _ in self?.setupMenu() }
        NSApp.activate(ignoringOtherApps: true)
    }
    func applicationShouldOpenUntitledFile(_ s: NSApplication) -> Bool { true }   // без начального экрана: сразу чистый слайд
    func applicationWillTerminate(_ n: Notification) { Quiet.quit() }
    func applicationShouldTerminateAfterLastWindowClosed(_ s: NSApplication) -> Bool { true }   // красная кнопка закрывает программу совсем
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
        for t in ["Удалить", "Удалить слайд"] { Keys.note(T(t), "\u{8}", []) }
        main.autoenablesItems = true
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

        let app = menu("Презентация")
        std(app, "О программе «Презентация»", #selector(NSApplication.orderFrontStandardAboutPanel(_:)))
        app.addItem(.separator())
        app.addItem(ActionItem(T("Настройки…"), key: ",") { SettingsWindow.shared.show() })
        app.addItem(.separator())
        std(app, "Скрыть «Презентацию»", #selector(NSApplication.hide(_:)), "h")
        std(app, "Скрыть остальные", #selector(NSApplication.hideOtherApplications(_:)), "h", [.command, .option])
        app.addItem(.separator())
        std(app, "Завершить «Презентацию»", #selector(NSApplication.terminate(_:)), "q")

        let file = menu("Файл")
        std(file, "Создать", #selector(NSDocumentController.newDocument(_:)), "n")
        // Не напрямую через openDocument(_:): увидев это действие, macOS добавляет в меню второй список недавних
        file.addItem(ActionItem(T("Открыть…"), key: "o") { NSDocumentController.shared.openDocument(nil) })
        let r = NSMenuItem(title: T("Открыть недавние"), action: nil, keyEquivalent: "")
        recent = NSMenu(title: T("Открыть недавние"))   // при смене языка меню строится заново
        recent.delegate = self
        r.submenu = recent
        file.addItem(r)
        file.addItem(.separator())
        std(file, "Закрыть", #selector(NSWindow.performClose(_:)), "w")
        std(file, "Сохранить", #selector(NSDocument.save(_:)), "s")
        std(file, "Сохранить как…", #selector(NSDocument.saveAs(_:)), "s", [.command, .shift])
        file.addItem(.separator())
        act(file, "Сведения о файле…", "i", [.command, .option]) { $0.editInfo() }
        act(file, "Сжать презентацию…") { $0.compress() }
        act(file, "Экспорт в PDF…", "e", [.command, .shift]) { Actions.exportPDF($0) }
        act(file, "Сохранить слайд картинкой…") { Actions.exportImage($0) }
        act(file, "Сохранить все слайды картинками…") { $0.exportImages() }
        act(file, "Сохранить показ как видео…") { $0.exportMovie() }
        file.addItem(.separator())
        std(file, "Печать…", #selector(NSDocument.printDocument(_:)), "p")

        let edit = menu("Правка")
        act(edit, "Отменить", "z") { Actions.undo($0) }
        act(edit, "Вернуть", "z", [.command, .shift]) { Actions.redo($0) }
        edit.addItem(.separator())
        act(edit, "Вырезать", "x") { Actions.cut($0) }
        act(edit, "Копировать", "c") { Actions.copy($0) }
        act(edit, "Вставить", "v") { Actions.paste($0) }
        act(edit, "Дублировать", "d") { $0.commit(); $0.duplicate() }
        act(edit, "Выбрать всё", "a") { Actions.selectAll($0) }
        edit.addItem(.separator())
        act(edit, "Найти и заменить…", "f") { FindPanel.open($0) }
        act(edit, "Найти следующее", "g") { FindPanel.step($0, 1) }
        act(edit, "Найти предыдущее", "g", [.command, .shift]) { FindPanel.step($0, -1) }
        act(edit, "Ссылка…", "k") { $0.editLink() }
        act(edit, "Формула…", "=", [.command, .option]) { $0.editFormula() }
        edit.addItem(.separator())
        let f7 = String(UnicodeScalar(UInt16(NSF7FunctionKey)).map { Character($0) } ?? " ")
        act(edit, "Проверить орфографию…", f7, []) { SpellPanel.open($0) }
        act(edit, "Проверить презентацию", f7, [.shift]) { $0.side = .check }
        edit.addItem(.separator())
        act(edit, "Сравнить с файлом…") { $0.compare() }
        act(edit, "Создать примечание", "m", [.command, .shift]) { $0.startRemark() }
        act(edit, "Предыдущее примечание", "[", [.command, .option]) { $0.nextRemark(-1) }
        act(edit, "Следующее примечание", "]", [.command, .option]) { $0.nextRemark(1) }
        for t in ["Воспроизвести", "Пауза"] { Keys.note(T(t), " ", []) }
        for t in ["Орфография", "Проверить всю презентацию…"] { Keys.note(T(t), f7, []) }

        let slide = menu("Слайд")
        act(slide, "Создать слайд", "n", [.command, .shift]) { $0.newSlide() }
        act(slide, "Загрузить слайды из файла…", "o", [.command, .shift]) { $0.loadSlides() }
        act(slide, "Дублировать слайд", "d", [.command, .shift]) { $0.commit(); $0.duplicateSlide() }
        act(slide, "Удалить слайд") { $0.deleteSlide() }
        act(slide, "Скрыть слайд") { $0.toggleHidden() }
        act(slide, "Новый раздел…") { $0.addChapter() }
        act(slide, "Номер, дата и колонтитул…") { $0.editFooters() }
        act(slide, "Размер слайда…") { $0.editSlideSize() }

        let fmt = menu("Формат")
        act(fmt, "Полужирный", "b") { e in let s = e.textState; e.run(.bold(!s.bold)) }
        act(fmt, "Курсив", "i") { e in let s = e.textState; e.run(.italic(!s.italic)) }
        act(fmt, "Подчёркнутый", "u") { e in let s = e.textState; e.run(.underline(!s.underline)) }
        act(fmt, "Тень букв") { e in
            var s = e.textState.shadow
            if s.on { s.on = false } else { s = ShadowSpec.letters[0].spec }
            if let c = e.canvas, c.isEditing { c.selectWordIfNeeded() }
            e.run(.shadow(s, nil))
        }
        act(fmt, "Увеличить размер шрифта", ">", [.command, .shift]) { $0.run(.grow(1)) }
        act(fmt, "Уменьшить размер шрифта", "<", [.command, .shift]) { $0.run(.grow(-1)) }
        fmt.addItem(.separator())
        act(fmt, "Скопировать стиль", "c", [.command, .shift]) { $0.copyStyle() }
        // ⇧⌘V занята буфером обмена «Пуска»
        act(fmt, "Применить стиль", "v", [.command, .option]) { $0.pasteStyle() }
        fmt.addItem(.separator())
        act(fmt, "По левому краю", "l") { $0.para(.align("l")) }
        act(fmt, "По центру", "e") { $0.para(.align("ctr")) }
        act(fmt, "По правому краю", "r") { $0.para(.align("r")) }
        fmt.addItem(.separator())
        act(fmt, "Формат объекта", "1", [.command, .shift]) { if $0.kind == .none || $0.sorting { NSSound.beep() } else { $0.formatOpen = true } }
        act(fmt, "Группировать", "g", [.command, .option]) { $0.group() }
        act(fmt, "Разгруппировать", "g", [.command, .option, .shift]) { $0.ungroup() }
        act(fmt, "На передний план", "f", [.command, .shift]) { $0.order("front") }
        act(fmt, "Переместить вперёд", "f", [.command, .option, .shift]) { $0.order("up") }
        act(fmt, "Переместить назад", "b", [.command, .option, .shift]) { $0.order("down") }
        act(fmt, "На задний план", "b", [.command, .shift]) { $0.order("back") }

        let show = menu("Показ слайдов")
        let f5 = String(UnicodeScalar(UInt16(NSF5FunctionKey)).map { Character($0) } ?? " ")
        act(show, "С начала", f5, []) { Actions.show($0, from: 0) }
        act(show, "С текущего слайда", f5, [.shift]) { Actions.show($0, from: $0.index) }
        act(show, "С экраном докладчика", f5, [.option]) { Actions.show($0, from: $0.index, presenter: true) }
        // Сочетания PowerPoint для Mac работают тоже, но в меню не показываются
        act(show, "С начала", "\r", [.command, .shift]) { Actions.show($0, from: 0) }
        act(show, "С текущего слайда", "\r") { Actions.show($0, from: $0.index) }
        for i in show.items.suffix(2) { i.isHidden = true; i.allowsKeyEquivalentWhenHidden = true }
        show.addItem(.separator())
        act(show, "Записать показ", "r", [.command, .option]) { Rec.open($0, from: $0.index) }
        show.addItem(.separator())
        let pair = ActionItem(T("Открывать экран докладчика, если мониторов два")) { Show.usesPresenter.toggle(); NotificationCenter.default.post(name: .presenterChanged, object: nil) }
        pair.state = Show.usesPresenter ? .on : .off
        let quiet = ActionItem(T("Включать «Не беспокоить» во время показа")) { Quiet.turn(!Quiet.enabled) }
        quiet.state = Quiet.enabled ? .on : .off
        presenterMark.map { NotificationCenter.default.removeObserver($0) }
        presenterMark = NotificationCenter.default.addObserver(forName: .presenterChanged, object: nil, queue: .main) { [weak pair, weak quiet] _ in
            pair?.state = Show.usesPresenter ? .on : .off
            quiet?.state = Quiet.enabled ? .on : .off
        }
        show.addItem(pair)
        show.addItem(quiet)

        let view = menu("Вид")
        act(view, "Обычный режим", "1") { $0.setSorting(false) }
        act(view, "Сортировщик слайдов", "2") { $0.setSorting(true) }
        view.addItem(.separator())
        act(view, "Увеличить", "=") { e in e.scroll?.zoom(e.zoom * 1.2) }
        act(view, "Уменьшить", "-") { e in e.scroll?.zoom(e.zoom / 1.2) }
        act(view, "Вписать в окно", "0") { $0.scroll?.fit() }
        view.addItem(.separator())
        act(view, "Заметки") { $0.showNotes.toggle() }
        act(view, "Образец слайдов") { $0.setMaster(!$0.masterMode) }

        let win = menu("Окно")
        std(win, "Свернуть в Dock", #selector(NSWindow.performMiniaturize(_:)), "m")
        std(win, "Изменить масштаб окна", #selector(NSWindow.performZoom(_:)))
        NSApp.windowsMenu = win
        NSApp.mainMenu = main
    }
}
