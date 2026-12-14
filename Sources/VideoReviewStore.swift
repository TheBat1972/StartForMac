import SwiftUI
import AppKit

// MARK: - «Разборка медиафайлов (ИИ)»: разобранное запоминается, пока его не очистили
// По каждому файлу хранится расшифровка и всё, что с ней сделали (чистка, перевод, разделы, протокол, обзор): повторно открыть файл —
// всё на месте, ничего не нужно делать заново. Лежит рядом с каталогом материала, в папке программы.

struct VRSavedCue: Codable { var t: String; var s: Double; var e: Double }
struct VRSavedPara: Codable { var at: Double; var text: String }
struct VRSavedSection: Codable { var at: Double; var title: String; var annotation: String }
struct VRSavedTask: Codable { var who: String; var what: String; var due: String }
struct VRSavedMinutes: Codable {
    var summary: String
    var decisions: [String]
    var tasks: [VRSavedTask]
    var questions: [String]
    var terms: [String]
}
struct VRSavedChapter: Codable { var at: Double; var title: String }
struct VRSavedOverview: Codable {
    var title: String
    var description: String
    var tags: [String]
    var chapters: [VRSavedChapter]
    var summary: String
    var points: [String]
}

struct VRSavedFrame: Codable {
    var at: Double
    var scene: Int
    var desc: String
    var shot: String
    var place: String
    var people: Int
    var peopleNote: String
    var objects: [String]
    var texts: [String]
    var action: String
    var score: Int
    var thumb: Data?
}
struct VRSavedScene: Codable { var start: Double; var end: Double }
struct VRSavedVisual: Codable { var frames: [VRSavedFrame]; var scenes: [VRSavedScene] }

struct VRSaved: Codable {
    var path: String
    var mtime: Double
    var savedAt: Double
    var speech: String
    var output: String
    var words: [VRSavedCue]
    var paras: [VRSavedPara]
    var showClean: Bool
    var translated: [VRSavedCue]
    var trLang: String
    var sections: [VRSavedSection]
    var minutes: VRSavedMinutes?
    var overview: VRSavedOverview?
    var visual: VRSavedVisual? = nil
}

struct VRIndexItem: Codable {
    var path: String
    var name: String
    var savedAt: Double
    var file: String
}

enum VRStore {
    private static let lock = NSLock()

    /// scope: папка хранилища — у «Пуска» свой разбор, у каталога «Монтажа» свой
    static func dir(_ scope: String) -> URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("StartForMac", isDirectory: true).appendingPathComponent(scope, isDirectory: true)
        try? FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        return base
    }

    /// Устойчивое имя файла по пути (hashValue у Swift меняется от запуска к запуску, поэтому FNV-1a)
    static func fileName(_ path: String) -> String {
        var h: UInt64 = 0xcbf29ce484222325
        for b in path.utf8 { h ^= UInt64(b); h = h &* 0x100000001b3 }
        return String(format: "%016llx.json", h)
    }

    private static func indexURL(_ scope: String) -> URL { dir(scope).appendingPathComponent("index.json") }

    static func list(_ scope: String) -> [VRIndexItem] {
        if scope.isEmpty { return [] }
        lock.lock(); defer { lock.unlock() }
        return readIndex(scope).sorted { $0.savedAt > $1.savedAt }
    }

    private static func readIndex(_ scope: String) -> [VRIndexItem] {
        guard let d = try? Data(contentsOf: indexURL(scope)), let l = try? JSONDecoder().decode([VRIndexItem].self, from: d) else { return [] }
        return l
    }

    private static func writeIndex(_ l: [VRIndexItem], _ scope: String) {
        if let d = try? JSONEncoder().encode(l) { try? d.write(to: indexURL(scope), options: .atomic) }
    }

    static func exists(_ path: String, _ scope: String) -> Bool {
        if scope.isEmpty { return false }
        return FileManager.default.fileExists(atPath: dir(scope).appendingPathComponent(fileName(path)).path)
    }

    static func save(_ r: VRSaved, _ scope: String) {
        if scope.isEmpty { return }
        lock.lock(); defer { lock.unlock() }
        let f = fileName(r.path)
        guard let d = try? JSONEncoder().encode(r) else { return }
        do { try d.write(to: dir(scope).appendingPathComponent(f), options: .atomic) } catch { return }
        var l = readIndex(scope).filter { $0.path != r.path }
        l.append(VRIndexItem(path: r.path, name: (r.path as NSString).lastPathComponent, savedAt: r.savedAt, file: f))
        writeIndex(l, scope)
    }

    static func load(_ path: String, _ scope: String) -> VRSaved? {
        if scope.isEmpty { return nil }
        lock.lock(); defer { lock.unlock() }
        guard let d = try? Data(contentsOf: dir(scope).appendingPathComponent(fileName(path))) else { return nil }
        return try? JSONDecoder().decode(VRSaved.self, from: d)
    }

    static func remove(_ path: String, _ scope: String) {
        if scope.isEmpty { return }
        lock.lock(); defer { lock.unlock() }
        try? FileManager.default.removeItem(at: dir(scope).appendingPathComponent(fileName(path)))
        writeIndex(readIndex(scope).filter { $0.path != path }, scope)
    }

    static func removeAll(_ scope: String) {
        if scope.isEmpty { return }
        lock.lock(); defer { lock.unlock() }
        for it in readIndex(scope) { try? FileManager.default.removeItem(at: dir(scope).appendingPathComponent(it.file)) }
        writeIndex([], scope)
    }
}

func vrMTime(_ u: URL) -> Double {
    ((try? FileManager.default.attributesOfItem(atPath: u.path))?[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0
}

extension VRModel {
    /// Записать всё, что известно о файле (в фоне)
    func persist() {
        guard let u = url, !words.isEmpty || visual != nil else { return }
        if scope.isEmpty, let mt = montageModel {
            // первый раз в этом проекте: у проекта появляется своё хранилище
            let id = mt.project.reviewID ?? UUID().uuidString
            scope = "VideoReviewMontage/" + id
            if mt.project.reviewID == nil { mt.project.reviewID = id }
        }
        var r = VRSaved(path: u.path, mtime: vrMTime(u), savedAt: Date().timeIntervalSince1970, speech: speech, output: output,
                        words: words.map { VRSavedCue(t: $0.text, s: $0.start, e: $0.end) },
                        paras: paras.map { VRSavedPara(at: $0.at, text: $0.text) }, showClean: showClean,
                        translated: translated.map { VRSavedCue(t: $0.text, s: $0.start, e: $0.end) }, trLang: trLang,
                        sections: sections.map { VRSavedSection(at: $0.at, title: $0.title, annotation: $0.annotation) },
                        minutes: nil, overview: nil)
        if let m = minutes {
            r.minutes = VRSavedMinutes(summary: m.summary, decisions: m.decisions,
                                       tasks: m.tasks.map { VRSavedTask(who: $0.who, what: $0.what, due: $0.due) },
                                       questions: m.questions, terms: m.terms)
        }
        if let v = visual {
            r.visual = VRSavedVisual(frames: v.frames.map {
                VRSavedFrame(at: $0.at, scene: $0.scene, desc: $0.desc, shot: $0.shot, place: $0.place, people: $0.people, peopleNote: $0.peopleNote,
                             objects: $0.objects, texts: $0.texts, action: $0.action, score: $0.score, thumb: $0.thumb)
            }, scenes: v.scenes.map { VRSavedScene(start: $0.start, end: $0.end) })
        }
        if let o = result {
            r.overview = VRSavedOverview(title: o.title, description: o.description, tags: o.tags,
                                         chapters: o.chapters.map { VRSavedChapter(at: $0.at, title: $0.title) },
                                         summary: o.summary, points: o.points)
        }
        if !openTabs.contains(u.path) { openTabs.append(u.path) }
        let sc = scope
        DispatchQueue.global(qos: .utility).async { VRStore.save(r, sc) }
    }

    /// Если файл уже разбирался и не менялся — вернуть всё сохранённое
    @discardableResult
    func restoreSaved(_ u: URL) -> Bool {
        guard let r = VRStore.load(u.path, scope), abs(r.mtime - vrMTime(u)) < 1, !r.words.isEmpty || r.visual != nil else { return false }
        speech = r.speech
        output = r.output
        words = r.words.map { MSubs.Word(text: $0.t, start: $0.s, end: $0.e) }
        cues = MSubs.group(words)
        paras = r.paras.map { VRPara(at: $0.at, text: $0.text) }
        showClean = r.showClean && !paras.isEmpty
        translated = r.translated.map { MSubs.Cue(text: $0.t, start: $0.s, end: $0.e) }
        trLang = r.trLang
        trMode = translated.isEmpty ? 0 : 1
        sections = r.sections.map { VRSection(at: $0.at, title: $0.title, annotation: $0.annotation) }
        if let m = r.minutes {
            var mm = VRMinutes()
            mm.summary = m.summary; mm.decisions = m.decisions; mm.questions = m.questions; mm.terms = m.terms
            mm.tasks = m.tasks.map { VRTask(who: $0.who, what: $0.what, due: $0.due) }
            minutes = mm
        }
        if let o = r.overview {
            var res = VRResult()
            res.title = o.title; res.description = o.description; res.tags = o.tags; res.summary = o.summary; res.points = o.points
            res.chapters = o.chapters.map { VRChapter(at: $0.at, title: $0.title) }
            result = res
        }
        if let sv = r.visual {
            visual = VRVisual(frames: sv.frames.map {
                var f = VRVisFrame(at: $0.at, scene: $0.scene)
                f.desc = $0.desc; f.shot = $0.shot; f.place = $0.place; f.people = $0.people; f.peopleNote = $0.peopleNote
                f.objects = $0.objects; f.texts = $0.texts; f.action = $0.action; f.score = $0.score; f.thumb = $0.thumb
                return f
            }, scenes: sv.scenes.map { VRVisScene(start: $0.start, end: $0.end) })
        }
        tab = result != nil ? 0 : (!cues.isEmpty ? 1 : 4)
        if !openTabs.contains(u.path) { openTabs.append(u.path) }
        return true
    }

    /// Список ранее разобранных файлов: выбрать — открыть с сохранённым результатом
    func historyMenu() {
        let list = VRStore.list(scope)
        let df = DateFormatter()
        df.dateStyle = .short
        df.timeStyle = .short
        var items: [(String, () -> Void)] = []
        if list.isEmpty { items.append((T("Пока ничего не сохранено"), {})) }
        for it in list.prefix(40) {
            let title = it.name + " — " + df.string(from: Date(timeIntervalSince1970: it.savedAt))
            items.append((title, { [weak self] in
                guard let self = self, !self.busy else { return }
                let u = URL(fileURLWithPath: it.path)
                guard FileManager.default.fileExists(atPath: it.path) else { self.error = T("Файл не найден: ") + it.path; return }
                self.mode = 0
                self.load(u)
            }))
        }
        if !list.isEmpty {
            items.append(("-", {}))
            items.append((T("Забыть все сохранённые разборы…"), { [weak self] in
                let al = NSAlert()
                al.messageText = T("Забыть все сохранённые разборы?")
                al.informativeText = T("Расшифровки и результаты по всем файлам будут удалены. Сами файлы не затрагиваются.")
                al.addButton(withTitle: T("Забыть"))
                al.addButton(withTitle: T("Отмена"))
                guard al.runModal() == .alertFirstButtonReturn else { return }
                VRStore.removeAll(self?.scope ?? "VideoReview")
                self?.openTabs = []
            }))
        }
        vrPopUp(items)
    }
}

// MARK: Закладки сверху

private struct VRTabShape: View {
    let selected: Bool
    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 8, style: .continuous)
        shape.fill(selected ? MTheme.panel : Color.secondary.opacity(0.10))
            .overlay(shape.strokeBorder(MTheme.hairline, lineWidth: 0.75))
            .padding(.bottom, -12)
    }
}

/// Страницы-закладки сверху окна (не сегментный переключатель, как в меню): выбранная закладка сливается с областью под ней
struct VRTab: Identifiable {
    let id: String
    let title: String
    let symbol: String
    let selected: Bool
    let action: () -> Void
}

struct VRTabBar: View {
    let tabs: [VRTab]
    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(alignment: .bottom, spacing: 4) {
                ForEach(tabs) { t in
                    Button { t.action() } label: {
                        HStack(spacing: 6) {
                            Image(systemName: t.symbol).foregroundColor(t.selected ? .accentColor : .secondary)
                            Text(t.title).lineLimit(1).truncationMode(.middle).frame(maxWidth: 190)
                        }
                        .font(.system(size: 13, weight: t.selected ? .semibold : .regular))
                        .foregroundColor(t.selected ? .primary : .secondary)
                        .padding(.horizontal, 16).padding(.vertical, t.selected ? 8 : 6)
                        .background(VRTabShape(selected: t.selected))
                        .clipped()
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 6)
        }
        .fixedSize(horizontal: false, vertical: true)
        .overlay(Rectangle().fill(MTheme.hairline).frame(height: 0.75), alignment: .bottom)
    }
}


extension VRModel {
    /// «Монтаж»: окно разбора показывает только то, что разобрано в этом проекте; в новом проекте всё пусто
    func bindProject(_ mt: MontageModel, id: String?) {
        montageModel = mt
        let sc = id.map { "VideoReviewMontage/" + $0 } ?? ""
        if sc == scope {
            // разбор могли удалить снаружи («Очистка мусора»): закладки без сохранённого файла убираем, такие файлы разбираются заново
            let kept = openTabs.filter { VRStore.exists($0, sc) }
            if kept != openTabs { openTabs = kept }
            return
        }
        stop()
        scope = sc
        player.pause()
        player.replaceCurrentItem(with: nil)
        url = nil; result = nil; error = nil; hasVideo = false
        resetText()
        visual = nil
        mode = 1
        openTabs = VRStore.list(sc).sorted { $0.savedAt < $1.savedAt }.map { $0.path }
    }
}

extension VRModel {
    /// «Проект → Очистить → Разбор файлов проекта»: стирается всё сохранённое по файлам этого проекта, окно разбора пустеет
    func clearProjectReview() {
        stop()
        VRStore.removeAll(scope)
        player.pause()
        player.replaceCurrentItem(with: nil)
        url = nil; result = nil; error = nil; hasVideo = false
        resetText()
        visual = nil
        mode = 1
        openTabs = []
    }
}
