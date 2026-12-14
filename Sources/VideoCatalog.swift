import SwiftUI
import AppKit
import Combine
import UniformTypeIdentifiers

// MARK: - Каталог материала (ИИ)
// Папка роликов и картинок → таблица: что в кадре, крупность плана, люди, предметы, настроение, замечания по качеству, лучший кадр.
// Помощник смотрит несколько кадров каждого файла (нужна модель, которая читает картинки). Описания хранятся на этом Mac,
// поэтому поиск по каталогу работает сразу и без сети; уже разобранные файлы повторно не отправляются.

struct VCEntry: Codable, Identifiable, Equatable {
    var id: String { path }
    var path: String
    var mtime: Double
    var duration: Double
    var resolution: String
    var scene: String
    var shot: String
    var people: String
    var objects: [String]
    var mood: String
    var quality: String
    var tags: [String]
    var bestTime: Double
    var thumb: Data?

    var name: String { (path as NSString).lastPathComponent }
    /// 0 — видео, 1 — фото, 2 — звук
    var kindRank: Int {
        let e = (path as NSString).pathExtension.lowercased()
        return VCModel.audioExt.contains(e) ? 2 : (VCModel.imageExt.contains(e) ? 1 : 0)
    }
    var isAudio: Bool { VCModel.audioExt.contains((path as NSString).pathExtension.lowercased()) }
    /// Всё, что ищется по словам запроса
    var haystack: String {
        ([name, scene, shot, people, mood, quality] + objects + tags).joined(separator: " ").lowercased()
    }
}

final class VCModel: ObservableObject {
    static let shared = VCModel()

    @Published var entries: [VCEntry] = []
    @Published var query = ""
    @Published var busy = false
    @Published var doneCount = 0
    @Published var totalCount = 0
    @Published var current = ""
    @Published var error: String?
    @Published var failed: [String] = []
    /// Почему файл не разобран: показывается рядом с именем
    @Published var failReasons: [String: String] = [:]
    private var lastReason = ""
    /// Файлы, ждущие разбора: разбор начинается только кнопкой «Начать», после выбора языка результата
    @Published var pending: [URL] = []
    /// Файлы текущего разбора (пока идёт работа) и пояснение, что именно добавили: папка, состав, сколько нового
    @Published var queue: [URL] = []
    @Published var addedNote = ""
    /// Порядок списка: 0 — по имени, 1 — по типу файла (видео, фото, звук), 2 — по длительности
    @Published var sortMode: Int = UserDefaults.standard.integer(forKey: "vc.sort") { didSet { UserDefaults.standard.set(sortMode, forKey: "vc.sort") } }
    /// Язык речи в звуковых файлах (для расшифровки)
    @Published var speech: String = AICfg.speechLocale { didSet { AICfg.speechLocale = speech } }
    @Published var output: String = UserDefaults.standard.string(forKey: "vc.out")
        ?? (Locale.preferredLanguages.first?.hasPrefix("ru") == true ? "Русский" : "English") {
        didSet { UserDefaults.standard.set(output, forKey: "vc.out") }
    }
    private var cancelled = false

    static let videoExt: Set<String> = ["mp4", "mov", "m4v", "mkv", "avi", "webm", "mts", "m2ts", "mxf", "mpg", "mpeg", "3gp", "wmv"]
    static let audioExt: Set<String> = ["mp3", "m4a", "aac", "wav", "aif", "aiff", "flac", "ogg", "opus", "wma", "caf", "mka", "ac3", "mp2", "amr", "aifc", "m4b", "wv", "ape", "oga"]
    static let imageExt: Set<String> = ["jpg", "jpeg", "png", "heic", "tif", "tiff", "bmp", "webp"]

    private static var storeURL: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("StartForMac", isDirectory: true)
        try? FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        return base.appendingPathComponent("VideoCatalog.json")
    }

    init() {
        if let d = try? Data(contentsOf: Self.storeURL) {
            if let e = try? JSONDecoder().decode([VCEntry].self, from: d) { entries = e }
            else {
                // файл есть, но не читается (другая версия, обрыв записи): копия остаётся рядом, каталог не пропадает бесследно при следующем сохранении
                let bak = Self.storeURL.deletingLastPathComponent().appendingPathComponent("VideoCatalog.broken.json")
                try? FileManager.default.removeItem(at: bak)
                try? FileManager.default.copyItem(at: Self.storeURL, to: bak)
            }
        }
    }

    private func save() {
        if let d = try? JSONEncoder().encode(entries) { try? d.write(to: Self.storeURL, options: .atomic) }
    }

    var shown: [VCEntry] {
        let words = query.lowercased().split(separator: " ").map(String.init)
        func byName(_ a: VCEntry, _ b: VCEntry) -> Bool { a.name.localizedStandardCompare(b.name) == .orderedAscending }
        let list: [VCEntry]
        switch sortMode {
        case 1: list = entries.sorted { $0.kindRank != $1.kindRank ? $0.kindRank < $1.kindRank : byName($0, $1) }
        case 2: list = entries.sorted { $0.duration != $1.duration ? $0.duration > $1.duration : byName($0, $1) }
        default: list = entries.sorted { $0.path.localizedStandardCompare($1.path) == .orderedAscending }
        }
        guard !words.isEmpty else { return list }
        return list.filter { e in words.allSatisfy { e.haystack.contains($0) } }
    }

    func pick() {
        let p = NSOpenPanel()
        p.canChooseFiles = true
        p.canChooseDirectories = true
        p.allowsMultipleSelection = true
        p.message = T("Выберите папку с роликами и картинками или отдельные файлы")
        if p.runModal() == .OK { add(p.urls) }
    }

    func clear() {
        guard !busy else { return }
        entries = []
        pending = []
        failed = []
        save()
    }

    func stop() { cancelled = true }

    /// Файлы и папки (с вложенными) → очередь; без изменений с прошлого раза файлы пропускаются
    func add(_ urls: [URL]) {
        guard !busy else { return }      // только ставит файлы в очередь; разбор — кнопка «Начать»
        error = nil
        if AIAssistant.needSetup() { return }
        guard ToolsManager.shared.tools != nil else {
            ToolsManager.shared.prepare()
            error = T("Подождите: загружаются нужные программы (ffmpeg). Затем повторите.")
            return
        }
        var files: [URL] = []
        let fm = FileManager.default
        for u in urls {
            var isDir: ObjCBool = false
            guard fm.fileExists(atPath: u.path, isDirectory: &isDir) else { continue }
            if isDir.boolValue {
                if let en = fm.enumerator(at: u, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles, .skipsPackageDescendants]) {
                    for case let f as URL in en where Self.isMedia(f) { files.append(f) }
                }
            } else if Self.isMedia(u) { files.append(u) }
        }
        let known = Dictionary(entries.map { ($0.path, $0.mtime) }, uniquingKeysWith: { a, _ in a })
        let todo = files.filter { f in
            guard let t = known[f.path] else { return true }
            return abs(t - Self.mtime(f)) > 0.5
        }
        guard !todo.isEmpty else {
            error = files.isEmpty ? T("Подходящих файлов не найдено") : T("Все эти файлы уже есть в каталоге")
            return
        }
        // картинки нужна модель, которая их читает; одним звуковым файлам она не нужна
        if todo.contains(where: { !Self.audioExt.contains($0.pathExtension.lowercased()) }) && !AICfg.canSee { error = AICfg.cannotSeeHint; return }
        var seen = Set(pending.map { $0.path })
        pending += todo.filter { seen.insert($0.path).inserted }
        // что именно бросили: папка или файлы, из чего состоит и сколько из этого новое
        var nv = 0, ni = 0, na = 0
        for f in files {
            let e = f.pathExtension.lowercased()
            if Self.audioExt.contains(e) { na += 1 } else if Self.imageExt.contains(e) { ni += 1 } else { nv += 1 }
        }
        var kinds: [String] = []
        if nv > 0 { kinds.append(String(format: T("видео %d"), nv)) }
        if ni > 0 { kinds.append(String(format: T("фото %d"), ni)) }
        if na > 0 { kinds.append(String(format: T("звук %d"), na)) }
        var src = String(format: T("Выбрано: %d"), urls.count)
        if urls.count == 1 {
            var d: ObjCBool = false
            if fm.fileExists(atPath: urls[0].path, isDirectory: &d), d.boolValue { src = Tf("Папка «%@»", urls[0].lastPathComponent) } else { src = urls[0].lastPathComponent }
        }
        addedNote = src + ": " + String(format: T("найдено файлов: %d"), files.count) + " (" + kinds.joined(separator: ", ") + ")"
            + (todo.count < files.count ? ". " + String(format: T("Новых: %d, остальные уже в каталоге"), todo.count) : "")
    }

    /// Начать разбор очереди
    func start() {
        guard !busy, !pending.isEmpty else { return }
        error = nil
        let todo = pending
        pending = []
        queue = todo
        addedNote = ""
        cancelled = false
        busy = true
        failed = []
        failReasons = [:]
        doneCount = 0
        totalCount = todo.count
        next(todo, 0)
    }

    /// Записи из проекта «Монтажа» попадают в каталог (без миниатюры видео; у фото она делается заново)
    func importEntries(_ list: [VCEntry]) {
        guard !list.isEmpty else { return }
        var add = list
        for i in add.indices where VCModel.imageExt.contains((add[i].path as NSString).pathExtension.lowercased()) {
            if add[i].thumb == nil, let d = try? Data(contentsOf: URL(fileURLWithPath: add[i].path), options: .mappedIfSafe) { add[i].thumb = Self.smallJPEG(d) }
        }
        let paths = Set(add.map { $0.path })
        entries.removeAll { paths.contains($0.path) }
        entries.append(contentsOf: add)
        save()
    }

    func clearPending() { pending = [] }

    /// Сколько файлов из списка ещё не разобрано (нет в каталоге или изменились)
    func todoCount(_ urls: [URL]) -> Int {
        let known = Dictionary(entries.map { ($0.path, $0.mtime) }, uniquingKeysWith: { a, _ in a })
        return urls.filter { u in
            guard FileManager.default.fileExists(atPath: u.path), Self.isMedia(u) else { return false }
            guard let t = known[u.path] else { return true }
            return abs(t - Self.mtime(u)) > 0.5
        }.count
    }

    /// Каталог для библиотеки «Монтажа»: разбирается только новое, готовое остаётся в каталоге, пока его не очистят
    func startLibrary(_ urls: [URL]) {
        guard !busy else { return }
        pending = []
        add(urls)
        start()
    }

    private static func isMedia(_ u: URL) -> Bool {
        let e = u.pathExtension.lowercased()
        return videoExt.contains(e) || imageExt.contains(e) || audioExt.contains(e)
    }

    private static func mtime(_ u: URL) -> Double {
        ((try? FileManager.default.attributesOfItem(atPath: u.path))?[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0
    }

    private func finish() {
        busy = false
        current = ""
        queue = []
        save()
    }

    private func next(_ files: [URL], _ i: Int) {
        if cancelled || i >= files.count { finish(); return }
        let u = files[i]
        current = u.lastPathComponent
        if Self.audioExt.contains(u.pathExtension.lowercased()) {
            describeAudio(u) { [weak self] ok in
                guard let self = self else { return }
                if self.cancelled { self.finish(); return }
                if !ok { self.failed.append(u.lastPathComponent); self.failReasons[u.lastPathComponent] = self.lastReason }
                self.doneCount += 1
                self.next(files, i + 1)
            }
            return
        }
        let isImage = Self.imageExt.contains(u.pathExtension.lowercased())
        DispatchQueue.global(qos: .userInitiated).async {
            guard let t = ToolsManager.shared.tools else { DispatchQueue.main.async { self.finish() }; return }
            var dur = 0.0
            var res = ""
            let probe = capture(t.ffprobe, ["-v", "error", "-select_streams", "v:0", "-show_entries", "stream=width,height:format=duration",
                                            "-of", "default=nw=1", u.path]).text
            var w = "", h = ""
            for line in probe.split(separator: "\n") {
                let kv = line.split(separator: "=", maxSplits: 1).map(String.init)
                guard kv.count == 2 else { continue }
                if kv[0] == "width" { w = kv[1] } else if kv[0] == "height" { h = kv[1] } else if kv[0] == "duration" { dur = Double(kv[1]) ?? dur }
            }
            if !w.isEmpty && !h.isEmpty { res = w + "×" + h }
            let times: [Double] = isImage ? [0] : AIFrames.evenTimes(from: 0, to: max(dur, 0.5), count: AICfg.visionIsLocal ? min(4, max(2, Int(dur / 30))) : min(6, max(3, Int(dur / 20))))      // локальной модели кадров меньше
            let side = AICfg.visionIsLocal ? 512 : 640
            var frames = AIFrames.extract(path: u.path, times: times, side: side)
            var usedTimes = times
            // быстрая перемотка не всегда находит кадр (битый индекс, нестандартный контейнер): второй заход — точная перемотка
            if frames.count < max(1, times.count / 2) {
                let again = AIFrames.extract(path: u.path, times: times, side: side, accurate: true)
                if again.count > frames.count { frames = again }
            }
            if frames.count < times.count && !frames.isEmpty { usedTimes = Array(times.prefix(frames.count)) }
            let readable = FileManager.default.isReadableFile(atPath: u.path)
            DispatchQueue.main.async {
                if self.cancelled { self.finish(); return }
                func fail(_ why: String) {
                    self.failed.append(u.lastPathComponent)
                    self.failReasons[u.lastPathComponent] = why
                    self.doneCount += 1
                    self.next(files, i + 1)
                }
                if frames.isEmpty { fail(readable ? T("кадры не получены") : T("файл недоступен: диск отключён или файл в облаке")); return }
                self.describe(u, frames: frames, times: usedTimes, duration: dur, resolution: res) { ok in
                    if ok { self.doneCount += 1; self.next(files, i + 1); return }
                    let why = self.lastReason
                    // не вышло с полным набором кадров: пробуем ещё раз с половиной (мельче запрос — меньше шансов на сбой)
                    guard frames.count > 2, !self.cancelled else { fail(why); return }
                    let half = stride(from: 0, to: frames.count, by: 2).map { $0 }
                    self.describe(u, frames: half.map { frames[$0] }, times: half.map { usedTimes[min($0, usedTimes.count - 1)] },
                                  duration: dur, resolution: res) { ok2 in
                        if ok2 { self.doneCount += 1; self.next(files, i + 1) } else { fail(self.lastReason.isEmpty ? why : self.lastReason) }
                    }
                }
            }
        }
    }

    private func describe(_ u: URL, frames: [Data], times: [Double], duration: Double, resolution: String, done: @escaping (Bool) -> Void) {
        let langName = output
        let system = """
        Ты помощник монтажёра и ведёшь каталог отснятого материала. Тебе дают кадры одного файла по порядку. \
        Верни ТОЛЬКО JSON вида {"scene":"что происходит и где, 1–2 предложения","shot":"крупность плана: общий, средний, крупный, деталь или смешанный",\
        "people":"сколько людей и что они делают, либо «нет»","objects":["заметные предметы"],"mood":"настроение, 1–3 слова",\
        "quality":"заметные недостатки: резкость, экспозиция, дрожание, шум; если всё хорошо — «без замечаний»","best":номер самого удачного кадра от 1,\
        "tags":["5–8 коротких слов для поиска"]}. Ничего не выдумывай: описывай только то, что видно. Все текстовые поля (scene, shot, people, objects, mood, quality, tags) пиши на языке: \(langName). Не используй иероглифы и слова других языков.
        """
        var user = "Файл: " + u.lastPathComponent + "\nКадров: \(frames.count)"
        if duration > 0 { user += "; моменты (секунды): " + times.map { String(format: "%.0f", $0) }.joined(separator: ", ") }
        AIClient.chat(system: system, user: user, json: true, maxTokens: AICfg.visionIsLocal ? 700 : 1200, images: frames) { [weak self] r in
            guard let self = self else { return }
            switch r {
            case .failure(let e):
                self.lastReason = e.text
                self.error = e.text
                done(false)
            case .success(let s):
                guard let o = AIClient.parseJSON(s) else { self.lastReason = T("ответ помощника не разобран"); done(false); return }
                func str(_ k: String) -> String { Self.clean(((o[k] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines), lang: langName) }
                func arr(_ k: String) -> [String] { ((o[k] as? [Any]) ?? []).compactMap { $0 as? String }.map { Self.clean($0, lang: langName) }.filter { !$0.isEmpty } }
                var best = 1
                if let b = o["best"] as? Int { best = b } else if let b = o["best"] as? Double { best = Int(b) } else if let b = o["best"] as? String, let n = Int(b) { best = n }
                best = min(max(best, 1), frames.count)
                let e = VCEntry(path: u.path, mtime: Self.mtime(u), duration: duration, resolution: resolution,
                                scene: str("scene"), shot: str("shot"), people: str("people"), objects: arr("objects"), mood: str("mood"),
                                quality: str("quality"), tags: arr("tags"), bestTime: times[min(best - 1, times.count - 1)],
                                thumb: Self.smallJPEG(frames[best - 1]))
                self.entries.removeAll { $0.path == e.path }
                self.entries.append(e)
                self.save()
                done(true)
            }
        }
    }

    /// Звуковой файл: речь расшифровывается (начало), по ней и по названию и тегам помощник пишет краткое резюме — о чём речь или какая музыка
    private func describeAudio(_ u: URL, done: @escaping (Bool) -> Void) {
        guard let t = ToolsManager.shared.tools else { done(false); return }
        let locale = speech, langName = output
        MSpeech.requestAuth { [weak self] authOK in
            guard let self = self else { return }
            DispatchQueue.global(qos: .userInitiated).async {
                let probe = capture(t.ffprobe, ["-v", "error", "-show_entries", "format=duration:format_tags=title,artist,album,genre,date",
                                                "-of", "default=nw=1", u.path]).text
                var dur = 0.0
                var tags: [String] = []
                for line in probe.split(separator: "\n") {
                    let kv = line.split(separator: "=", maxSplits: 1).map(String.init)
                    guard kv.count == 2 else { continue }
                    if kv[0] == "duration" { dur = Double(kv[1]) ?? 0 }
                    else { tags.append(kv[0].replacingOccurrences(of: "TAG:", with: "") + ": " + kv[1]) }
                }
                // громкость: тихая запись и перегрузка (клиппинг) — замечания по качеству
                var mean: Double?, peak: Double?
                let vp = Process()
                vp.executableURL = t.ffmpeg
                vp.arguments = ["-hide_banner", "-nostats", "-t", "300", "-i", u.path, "-vn", "-af", "volumedetect", "-f", "null", "-"]
                let errPipe = Pipe()
                vp.standardError = errPipe
                vp.standardOutput = FileHandle.nullDevice
                vp.standardInput = FileHandle.nullDevice
                if (try? vp.run()) != nil {
                    let d = errPipe.fileHandleForReading.readDataToEndOfFile()
                    vp.waitUntilExit()
                    for line in String(decoding: d, as: UTF8.self).split(separator: "\n") {
                        func num(_ key: String) -> Double? {
                            guard let r = line.range(of: key) else { return nil }
                            return Double(line[r.upperBound...].trimmingCharacters(in: .whitespaces).split(separator: " ").first ?? "")
                        }
                        if let v = num("mean_volume:") { mean = v }
                        if let v = num("max_volume:") { peak = v }
                    }
                }
                var quality = T("без замечаний")
                if let pk = peak, pk > -0.5 { quality = T("возможна перегрузка (клиппинг)") }
                else if let mn = mean, mn < -32 { quality = T("тихая запись") }
                var words: [MSubs.Word] = []
                if authOK && dur > 0.5 && !self.cancelled {
                    words = MSpeech.transcribe(path: u.path, from: 0, to: min(dur, 240), locale: locale) { _ in }.words
                }
                let speechText = String(MSubs.group(words).map { $0.text }.joined(separator: " ").prefix(6000))
                DispatchQueue.main.async {
                    if self.cancelled { done(false); return }
                    let system = """
                    Ты помощник монтажёра и ведёшь каталог материала. Тебе дают данные об одном звуковом файле: название, теги, длительность и расшифровку начала, если в нём есть речь. \
                    Верни ТОЛЬКО JSON вида {"kind":"речь, музыка, звук или речь с музыкой","summary":"если речь: о чём, 1–3 предложения; если музыка: жанр, темп, настроение, инструменты, есть ли голос и чем пригодится в монтаже, по названию и тегам; если данных мало, так и скажи",\
                    "mood":"1–3 слова","tags":["5–8 коротких слов для поиска"]}. Музыку ты не слышишь: опирайся только на название, теги и расшифровку, ничего не выдумывай. Все текстовые поля пиши на языке: \(langName). Не используй иероглифы и слова других языков.
                    """
                    var user = "Файл: " + u.lastPathComponent + "\nДлительность: " + String(format: "%.0f", dur) + " с"
                    if !tags.isEmpty { user += "\nТеги: " + tags.joined(separator: "; ") }
                    user += speechText.isEmpty ? "\nРечи в начале файла не распознано." : "\nРасшифровка начала:\n" + speechText
                    AIClient.chat(system: system, user: user, json: true, maxTokens: 700) { r in
                        switch r {
                        case .failure(let e):
                            self.lastReason = e.text
                            self.error = e.text
                            done(false)
                        case .success(let str):
                            guard let o = AIClient.parseJSON(str) else { self.lastReason = T("ответ помощника не разобран"); done(false); return }
                            func s(_ k: String) -> String { Self.clean(((o[k] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines), lang: langName) }
                            let kind = s("kind")
                            var tg = ((o["tags"] as? [Any]) ?? []).compactMap { $0 as? String }.map { Self.clean($0, lang: langName) }.filter { !$0.isEmpty }
                            if !kind.isEmpty && !tg.contains(kind) { tg.insert(kind, at: 0) }
                            let e = VCEntry(path: u.path, mtime: Self.mtime(u), duration: dur, resolution: "",
                                            scene: s("summary"), shot: kind, people: "", objects: [], mood: s("mood"),
                                            quality: quality, tags: tg, bestTime: 0, thumb: nil)
                            self.entries.removeAll { $0.path == e.path }
                            self.entries.append(e)
                            self.save()
                            done(true)
                        }
                    }
                }
            }
        }
    }

    /// Маленькие модели иногда срываются на китайский посреди фразы. Если язык результата не китайский, японский и не корейский,
    /// иероглифы и полноширинные знаки убираются, остальное приводится в порядок
    static func clean(_ s: String, lang: String) -> String {
        let l = lang.lowercased()
        if ["кита", "япон", "корей", "chin", "japan", "korea", "中", "日", "한"].contains(where: { l.contains($0) }) { return s }
        func bad(_ u: Unicode.Scalar) -> Bool {
            switch u.value {
            case 0x3000...0x30FF, 0x3400...0x4DBF, 0x4E00...0x9FFF, 0xAC00...0xD7AF, 0xFF00...0xFFEF: return true
            default: return false
            }
        }
        guard s.unicodeScalars.contains(where: bad) else { return s }
        var out = String(String.UnicodeScalarView(s.unicodeScalars.filter { !bad($0) }))
        while out.contains("  ") { out = out.replacingOccurrences(of: "  ", with: " ") }
        out = out.replacingOccurrences(of: " ,", with: ",").replacingOccurrences(of: " .", with: ".")
        return out.trimmingCharacters(in: CharacterSet(charactersIn: " ,;:-—"))
    }

    private static func smallJPEG(_ d: Data, width: CGFloat = 200) -> Data? {
        guard let img = NSImage(data: d), img.size.width > 0 else { return nil }
        let h = (width * img.size.height / img.size.width).rounded()
        let out = NSImage(size: NSSize(width: width, height: h))
        out.lockFocus()
        img.draw(in: NSRect(x: 0, y: 0, width: width, height: h), from: .zero, operation: .copy, fraction: 1)
        out.unlockFocus()
        guard let tiff = out.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff) else { return nil }
        return rep.representation(using: .jpeg, properties: [.compressionFactor: 0.7])
    }

    func exportCSV() {
        let sp = NSSavePanel()
        sp.allowedContentTypes = [.commaSeparatedText]
        sp.nameFieldStringValue = T("Каталог материала") + ".csv"
        guard sp.runModal() == .OK, let dst = sp.url else { return }
        func q(_ s: String) -> String { "\"" + s.replacingOccurrences(of: "\"", with: "\"\"") + "\"" }
        var out = [[T("Файл"), T("Длительность, с"), T("Кадр"), T("План"), T("Сцена"), T("Люди"), T("Предметы"), T("Настроение"), T("Качество"), T("Лучший кадр, с"), T("Теги")].map(q).joined(separator: ";")]
        for e in shown {
            out.append([e.path, String(format: "%.1f", e.duration), e.resolution, e.shot, e.scene, e.people, e.objects.joined(separator: ", "),
                        e.mood, e.quality, String(format: "%.1f", e.bestTime), e.tags.joined(separator: ", ")].map(q).joined(separator: ";"))
        }
        try? ("\u{FEFF}" + out.joined(separator: "\n")).write(to: dst, atomically: true, encoding: .utf8)
    }
}

struct VCPanel: View {
    @ObservedObject var m: VCModel
    /// Каталог внутри «Монтажа»: только файлы библиотеки проекта; их можно тянуть на стол и класть двойным щелчком
    var montage: MontageModel? = nil
    /// Модель подробного разбора, в которую открываются файлы (у «Монтажа» своя)
    var review: VRModel = .shared
    /// Меняется вместе с библиотекой проекта, чтобы список обновлялся
    var libraryRev = 0

    private func chip(_ s: String, _ color: Color = .secondary) -> some View {
        Text(s).font(.caption).padding(.horizontal, 6).padding(.vertical, 2)
            .background(RoundedRectangle(cornerRadius: 5).fill(color.opacity(0.14)))
    }

    private var libraryURLs: [URL] {
        guard let mt = montage else { return [] }
        return mt.project.media.filter { !$0.path.isEmpty }.map { URL(fileURLWithPath: $0.path) }
    }

    /// Что лежит в библиотеке и сколько разобрано: видно, куда делся звук (не тот тип файла, не разобран и т. п.)
    private var libraryStat: String {
        guard let mt = montage else { return "" }
        var v = 0, p = 0, a = 0, other = 0
        for med in mt.project.media where !med.path.isEmpty {
            let e = (med.path as NSString).pathExtension.lowercased()
            if VCModel.audioExt.contains(e) { a += 1 } else if VCModel.imageExt.contains(e) || med.isImage { p += 1 }
            else if VCModel.videoExt.contains(e) { v += 1 } else { other += 1 }
        }
        let lib = Set(mt.project.media.map { $0.path })
        let doneA = m.entries.filter { $0.isAudio && lib.contains($0.path) }.count
        var s = String(format: T("В библиотеке: видео %d, фото %d, звук %d (разобрано %d)"), v, p, a, doneA)
        if other > 0 { s += String(format: T(", других типов: %d"), other) }
        return s
    }

    private var shownEntries: [VCEntry] {
        guard let mt = montage else { return m.shown }
        let inLibrary = Set(mt.project.media.map { $0.path })
        return m.shown.filter { inLibrary.contains($0.path) }
    }

    @ViewBuilder private func rowView(_ e: VCEntry) -> some View {
        if let mt = montage, let media = mt.media(path: e.path) {
            row(e)
                .contentShape(Rectangle())
                .onTapGesture(count: 2) { mt.add(media, track: nil, at: nil) }
                .onDrag { NSItemProvider(object: media.id.uuidString as NSString) }
                .help(T("Двойной щелчок — добавить на дорожку, перетащите на стол"))
        } else { row(e) }
    }

    /// Файлы, которые ждут разбора (до «Начать») или стоят в очереди (пока идёт работа): имя, тип, папка, состояние
    @ViewBuilder private var queueRows: some View {
        if m.busy || !m.pending.isEmpty {
            let have = Set(m.entries.map { $0.path })
            let list: [URL] = m.busy ? m.queue.filter { !have.contains($0.path) || $0.lastPathComponent == m.current } : m.pending
            ForEach(Array(list.prefix(100).enumerated()), id: \.offset) { _, u in queueRow(u) }
            if list.count > 100 {
                Text(String(format: T("…и ещё %d"), list.count - 100)).font(.caption).foregroundColor(.secondary)
            }
        }
    }

    private func queueRow(_ u: URL) -> some View {
        let ext = u.pathExtension.lowercased()
        let symbol = VCModel.audioExt.contains(ext) ? "waveform" : (VCModel.imageExt.contains(ext) ? "photo" : "film")
        let isCur = m.busy && u.lastPathComponent == m.current
        let isBad = m.busy && m.failed.contains(u.lastPathComponent)
        return HStack(spacing: 8) {
            if isCur { ProgressView().scaleEffect(0.5).frame(width: 18, height: 18) }
            else { Image(systemName: isBad ? "xmark.circle.fill" : (m.busy ? "clock" : symbol)).foregroundColor(isBad ? .red : .secondary).frame(width: 18) }
            Text(u.lastPathComponent).font(.system(size: 13)).lineLimit(1).truncationMode(.middle)
            Text(u.deletingLastPathComponent().lastPathComponent).font(.caption).foregroundColor(.secondary).lineLimit(1)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 10).padding(.vertical, 5)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 6).fill(isCur ? Color.accentColor.opacity(0.15) : Color.secondary.opacity(0.07)))
    }

    /// Подробный разбор одного файла есть у видео и звука в обычном каталоге (не внутри «Монтажа»)
    private func canOpenDetailed(_ e: VCEntry) -> Bool { e.kindRank != 1 }
    /// Внутри «Монтажа» двойной щелчок по строке кладёт файл на стол, поэтому там подробный разбор открывает только кнопка справа
    private func clickOpens(_ e: VCEntry) -> Bool { montage == nil && canOpenDetailed(e) }

    private func openDetailed(_ e: VCEntry) {
        guard canOpenDetailed(e) else { return }
        review.openDetailed(URL(fileURLWithPath: e.path))
    }

    private func row(_ e: VCEntry) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Group {
                if let d = e.thumb, let img = NSImage(data: d) {
                    Image(nsImage: img).resizable().aspectRatio(contentMode: .fill)
                } else {
                    ZStack { Rectangle().fill(Color.secondary.opacity(0.15)); if e.isAudio { Image(systemName: "waveform").font(.system(size: 22)).foregroundColor(.secondary) } }
                }
            }
            .frame(width: 112, height: 63).clipped().cornerRadius(5)
            .contentShape(Rectangle())
            .onTapGesture { if clickOpens(e) { openDetailed(e) } }
            .help(clickOpens(e) ? T("Разобрать подробно: расшифровка, разделы, протокол, перевод") : "")
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text(e.name).font(.system(size: 13, weight: .semibold)).foregroundColor(MReportStyle.color(e.kindRank)).lineLimit(1)
                        .contentShape(Rectangle())
                        .onTapGesture { if clickOpens(e) { openDetailed(e) } }
                        .help(clickOpens(e) ? T("Разобрать подробно: расшифровка, разделы, протокол, перевод") : "")
                    if e.duration > 0 { Text(vrClock(e.duration)).font(.caption).foregroundColor(.secondary).monospacedDigit() }
                    if !e.resolution.isEmpty { Text(e.resolution).font(.caption).foregroundColor(.secondary) }
                }
                Text(e.scene).font(.system(size: 12)).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 5) {
                    if !e.shot.isEmpty { chip(e.shot, .accentColor) }
                    if !e.people.isEmpty { chip(e.people) }
                    if !e.mood.isEmpty { chip(e.mood) }
                    if !e.quality.isEmpty { chip(e.quality, e.quality.lowercased().contains("без") || e.quality.lowercased().contains("no ") ? .green : .orange) }
                    if e.duration > 0 && !e.isAudio { chip(T("лучший кадр") + " " + vrClock(e.bestTime)) }
                }
                if !e.tags.isEmpty { Text(e.tags.map { "#" + $0 }.joined(separator: " ")).font(.caption).foregroundColor(.secondary).lineLimit(2) }
            }
            Spacer(minLength: 0)
            VStack(spacing: 8) {
                Button { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: e.path)]) } label: { Image(systemName: "magnifyingglass") }
                    .buttonStyle(.plain).help(T("Показать в Finder"))
                if canOpenDetailed(e) {
                    Button { openDetailed(e) } label: { Image(systemName: "text.badge.checkmark").font(.system(size: montage != nil ? 24 : 17)).frame(width: 30, height: 30).contentShape(Rectangle()) }
                        .buttonStyle(.plain).foregroundColor(.accentColor)
                        .help(T("Разобрать подробно: расшифровка, разделы, протокол, перевод, визуальный анализ"))
                }
            }
        }
        .padding(8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .mZone()
    }

    var body: some View {
        VStack(spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass").foregroundColor(.secondary)
                TextField(T("Поиск по каталогу: например, «двое у моря крупный»"), text: $m.query)
                Text(String(format: T("Файлов: %d"), shownEntries.count) + (m.query.isEmpty ? "" : " / \(m.entries.count)"))
                    .font(.caption).foregroundColor(.secondary)
            }
            HStack(spacing: 8) {
                Text(T("Язык речи в звуке")).foregroundColor(.secondary)
                Picker("", selection: $m.speech) {
                    ForEach(VRModel.langs, id: \.locale) { Text($0.name).tag($0.locale) }
                }.labelsHidden().fixedSize().disabled(m.busy)
                Spacer().frame(width: 10)
                Text(T("Язык результата")).foregroundColor(.secondary)
                Picker("", selection: $m.output) {
                    ForEach(VRModel.langs, id: \.name) { Text($0.name).tag($0.name) }
                }.labelsHidden().fixedSize().disabled(m.busy)
                Spacer().frame(width: 10)
                Text(T("Порядок")).foregroundColor(.secondary)
                Picker("", selection: $m.sortMode) {
                    Text(T("По имени")).tag(0)
                    Text(T("По типу файла")).tag(1)
                    Text(T("По длительности")).tag(2)
                }.labelsHidden().fixedSize()
                if !m.pending.isEmpty {
                    Text(String(format: T("К разбору: %d"), m.pending.count)).font(.caption).foregroundColor(.secondary)
                }
                Spacer()
            }
            if let e = m.error {
                Text(e).foregroundColor(.red).font(.callout).frame(maxWidth: .infinity, alignment: .leading)
            }
            if shownEntries.isEmpty && !m.busy && m.pending.isEmpty {
                VStack(spacing: 8) {
                    Spacer()
                    Image(systemName: "square.grid.3x3.square").font(.system(size: 34)).foregroundColor(.secondary)
                    Text(montage != nil ? T("Выберите язык результата и нажмите «Разобрать новое»: помощник посмотрит все ролики, фото и звуковые файлы библиотеки. Разобранное запоминается, пока каталог не очищен.") : T("Перетащите сюда папку с роликами и картинками — или нажмите «Добавить папку или файлы…»")).foregroundColor(.secondary)
                    Text(T("Помощник посмотрит кадры и запишет: что в кадре, план, людей, предметы, настроение, замечания по качеству и лучший кадр. Каталог сохраняется, и по нему можно искать.")).font(.caption).foregroundColor(.secondary)
                    Text(AICfg.canSee ? "" : AICfg.cannotSeeHint).font(.caption).foregroundColor(.orange)
                    Spacer()
                }
                .multilineTextAlignment(.center)
                .frame(maxWidth: .infinity).mZone()
            } else {
                if m.busy {
                    VStack(alignment: .leading, spacing: 4) {
                        ProgressView(value: Double(m.doneCount), total: Double(max(1, m.totalCount)))
                        Text(String(format: T("Разобрано %d из %d"), m.doneCount, m.totalCount) + (m.current.isEmpty ? "" : " · " + m.current))
                            .font(.caption).foregroundColor(.secondary).lineLimit(1).truncationMode(.middle)
                    }
                    .padding(10).frame(maxWidth: .infinity, alignment: .leading).mZone()
                } else if !m.pending.isEmpty {
                    VStack(alignment: .leading, spacing: 2) {
                        if !m.addedNote.isEmpty { Text(m.addedNote).font(.system(size: 13, weight: .semibold)) }
                        Text(String(format: T("К разбору: %d. Выберите язык результата и нажмите «Начать»."), m.pending.count))
                            .font(.callout).foregroundColor(.secondary)
                    }
                    .padding(10).frame(maxWidth: .infinity, alignment: .leading).mZone()
                }
                ScrollView {
                    LazyVStack(spacing: 8) {
                        queueRows
                        ForEach(shownEntries) { rowView($0) }
                    }.padding(2)
                }
            }
            MButtonPanel(status: m.busy ? String(format: T("Разбираю %d из %d"), min(m.doneCount + 1, m.totalCount), m.totalCount) + " · " + m.current
                                       : (m.failed.isEmpty ? libraryStat : T("Не удалось разобрать:") + " " + m.failed.prefix(3).map { n in n + (m.failReasons[n].map { " (" + String($0.prefix(60)) + ")" } ?? "") }.joined(separator: ", ")),
                         busy: m.busy) {
                if montage == nil { mPanelButton(T("Добавить папку или файлы…")) { m.pick() }.disabled(m.busy) }
                if m.busy { mPanelButton(T("Остановить")) { m.stop() } }
                else if montage != nil { mPanelButton(String(format: T("Разобрать новое: %d"), m.todoCount(libraryURLs))) { montage?.aiAnalyseLibrary(onlyNew: true) }
                    .disabled(m.todoCount(libraryURLs) == 0) }
                else if !m.pending.isEmpty { mPanelButton(T("Начать")) { m.start() } }
                mPanelButton(T("Экспорт в CSV…")) { m.exportCSV() }.disabled(m.entries.isEmpty)
                mPanelButton(T("Очистить каталог")) { montage?.clearCatalogInfo(); m.clear() }.disabled(m.busy || (m.entries.isEmpty && m.pending.isEmpty))
            }
        }
        .onAppear { montage?.syncCatalog() }
        .onReceive(m.$entries) { _ in montage?.syncCatalog() }
    }
}
