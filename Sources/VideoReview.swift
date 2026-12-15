import SwiftUI
import AppKit
import Combine
import UniformTypeIdentifiers
import AVFoundation

// MARK: - Разборка медиафайлов (ИИ)
// Отдельный инструмент «Пуска»: закинули ролик — получили заголовок, описание, теги, главы с тайм-кодами и пересказ.
// Речь распознаёт Apple, а текст разбирает помощник ИИ (сервис в сети или локальная модель). В сервис уходит только текст.

struct VRChapter: Identifiable {
    let id = UUID()
    let at: Double
    let title: String
}

struct VRResult {
    var title = ""
    var description = ""
    var tags: [String] = []
    var chapters: [VRChapter] = []
    var summary = ""
    var points: [String] = []

    var tagsLine: String { tags.map { "#" + $0.replacingOccurrences(of: " ", with: "") }.joined(separator: " ") }
    var chaptersText: String { chapters.map { vrClock($0.at) + " " + $0.title }.joined(separator: "\n") }
    var summaryText: String { summary + (points.isEmpty ? "" : "\n\n" + points.map { "• " + $0 }.joined(separator: "\n")) }

    /// Всё сразу — для вставки в описание ролика
    var fullText: String {
        var parts: [String] = []
        if !title.isEmpty { parts.append(title) }
        if !description.isEmpty { parts.append(description) }
        if !tags.isEmpty { parts.append(tagsLine) }
        if !chapters.isEmpty { parts.append(chaptersText) }
        if !summary.isEmpty { parts.append(T("Пересказ") + "\n" + summaryText) }
        return parts.joined(separator: "\n\n")
    }
}

/// Время главы: м:сс, а для длинных роликов ч:мм:сс
func vrClock(_ t: Double) -> String {
    let s = Int(max(0, t).rounded())
    return s >= 3600 ? String(format: "%d:%02d:%02d", s / 3600, (s % 3600) / 60, s % 60) : String(format: "%d:%02d", s / 60, s % 60)
}

final class VRModel: ObservableObject {
    static let shared = VRModel()
    /// Разбор внутри каталога «Монтажа»: своё хранилище и свои закладки
    static let montage = VRModel(scope: "")
    /// Папка хранилища; у «Монтажа» своя на каждый проект, пустая — проект ещё ничего не сохранял
    var scope: String
    weak var montageModel: MontageModel?
    init(scope: String = "VideoReview") {
        self.scope = scope
        openTabs = VRStore.list(scope).sorted { $0.savedAt < $1.savedAt }.map { $0.path }
    }

    static let langs: [(name: String, locale: String)] = [
        ("Русский", "ru-RU"), ("English", "en-US"), ("Deutsch", "de-DE"), ("Français", "fr-FR"),
        ("Español", "es-ES"), ("Italiano", "it-IT"), ("Українська", "uk-UA"), ("Polski", "pl-PL"),
        ("Türkçe", "tr-TR"), ("中文", "zh-CN"), ("日本語", "ja-JP"), ("한국어", "ko-KR")
    ]

    /// 0 — один ролик, 1 — каталог папки (открывается первым)
    @Published var mode = 1
    @Published var url: URL?
    @Published var busy = false
    @Published var status = ""
    @Published var progress: Double?
    @Published var error: String?
    @Published var result: VRResult?
    @Published var speech: String = {
        let c = AICfg.speechLocale
        return VRModel.langs.contains { $0.locale == c } ? c : "ru-RU"
    }()
    /// Язык результата: пусто — как в видео, иначе название языка
    @Published var output: String = ""
    private var cancelled = false

    // расшифровка и работа с текстом (см. VideoReviewText.swift)
    /// 0 — обзор, 1 — расшифровка, 2 — разделы, 3 — протокол
    @Published var tab = 0
    @Published var cues: [MSubs.Cue] = []
    var words: [MSubs.Word] = []
    @Published var paras: [VRPara] = []
    @Published var showClean = false
    @Published var translated: [MSubs.Cue] = []
    @Published var trLang = ""
    @Published var trTarget = ""
    /// 0 — оригинал, 1 — перевод, 2 — оба
    @Published var trMode = 0
    @Published var sections: [VRSection] = []
    @Published var minutes: VRMinutes?
    @Published var aiBusy: String?
    @Published var aiProgress: Double?
    @Published var aiError: String?
    @Published var query = ""
    @Published var withTimes = true
    @Published var activeAt = -1.0
    @Published var hasVideo = false
    @Published var visual: VRVisual?
    /// Раздел внутри «Визуального анализа» (0 — сцены … 6 — ключевые кадры) и подробность (0 быстро, 1 обычно, 2 подробно)
    @Published var visTab = 0
    @Published var visDetail = 1
    /// Закладки разобранных файлов (пути): появляются после разбора, пропадают при очистке
    @Published var openTabs: [String] = []
    let player = AVPlayer()
    var timeObs: Any?
    var aiToken = 0

    /// Новый файл или новый запуск: всё, что было получено из текста, сбрасывается
    func resetText() {
        aiCancel()
        player.pause()
        cues = []; words = []; paras = []; showClean = false
        translated = []; trLang = ""; trMode = 0
        sections = []; minutes = nil; visual = nil; visTab = 0
        aiError = nil; query = ""; activeAt = -1; tab = 0
    }

    /// Перейти к закладке разобранного файла
    func showFile(_ path: String) {
        mode = 0
        guard !busy, url?.path != path else { return }
        guard FileManager.default.fileExists(atPath: path) else { error = T("Файл не найден: ") + path; return }
        load(URL(fileURLWithPath: path))
    }

    /// Закладка «Один ролик»: новый файл (сохранённое по прежнему файлу остаётся в его закладке)
    func newClip() {
        mode = 0
        guard !busy, let u = url, openTabs.contains(u.path) else { return }
        url = nil
        result = nil
        error = nil
        resetText()
        player.replaceCurrentItem(with: nil)
        hasVideo = false
    }

    /// Убрать файл и всё полученное по нему
    func clear() {
        guard !busy else { return }
        if let u = url, VRStore.exists(u.path, scope) {
            let al = NSAlert()
            al.messageText = T("Очистить результаты по этому файлу?")
            al.informativeText = T("Расшифровка, чистка, перевод, разделы, протокол и обзор, сохранённые для этого файла, будут удалены. Сам файл не затрагивается.")
            al.addButton(withTitle: T("Очистить"))
            al.addButton(withTitle: T("Отмена"))
            guard al.runModal() == .alertFirstButtonReturn else { return }
            VRStore.remove(u.path, scope)
        }
        if let u = url { openTabs.removeAll { $0 == u.path } }
        url = nil
        result = nil
        error = nil
        resetText()
        player.replaceCurrentItem(with: nil)
        hasVideo = false
    }

    /// Из каталога: открыть файл в режиме «Один ролик» для подробного разбора
    func openDetailed(_ u: URL) {
        guard !busy else { return }
        mode = 0
        load(u)
    }

    /// Только расшифровка: помощник ИИ не нужен, текст появляется сразу после распознавания речи
    func startTextOnly() {
        guard !busy, let u = url else { return }
        error = nil
        result = nil
        resetText()
        preparePlayer(u)
        guard let t = ToolsManager.shared.tools else {
            ToolsManager.shared.prepare()
            error = T("Подождите: загружаются нужные программы (ffmpeg). Затем повторите.")
            return
        }
        AICfg.speechLocale = speech
        cancelled = false
        busy = true
        progress = 0
        status = T("Распознаю речь…")
        recognize(t, u, locale: speech, outLang: "", name: speechName, analyzeAfter: false)
    }

    /// Описание, главы и пересказ по уже готовой расшифровке
    func makeOverview() {
        guard !busy, !words.isEmpty else { return }
        if AIAssistant.needSetup() { return }
        cancelled = false
        busy = true
        progress = nil
        error = nil
        status = T("Проверяю связь с помощником…")
        let name = speechName, out = output
        AIClient.check { [weak self] okAI, msg in
            guard let self = self else { return }
            guard okAI else { self.fail(T("Нет связи с помощником ИИ:") + " " + msg + "\n" + T("Проверьте интернет, ключ и настройки помощника.")); return }
            if self.cancelled { self.finish(); return }
            self.analyze(self.words, speechName: name, outLang: out, frames: [], times: [])
        }
    }

    func setSpeech(_ v: String) { speech = v }

    var speechName: String { Self.langs.first { $0.locale == speech }?.name ?? "" }

    func pick() {
        let p = NSOpenPanel()
        p.canChooseFiles = true
        p.canChooseDirectories = false
        p.allowsMultipleSelection = false
        p.message = T("Выберите видео или аудио с речью")
        if p.runModal() == .OK, let u = p.url { load(u) }
    }

    func stop() { cancelled = true; aiCancel(); status = T("Останавливаю…") }

    func again() {
        guard let u = url, !busy else { return }
        // речь уже распознана (например, только расшифровка): повторно её не распознаём
        if result == nil, !words.isEmpty { makeOverview() } else { start(u) }
    }

    /// Только выбирает файл: разбор запускается кнопкой «Начать», чтобы можно было выставить языки
    func load(_ u: URL) {
        guard !busy else { return }
        LocalAIWarmUp.run(vision: AICfg.canSee)      // локальная модель грузится, пока выбираются языки
        url = u
        error = nil
        result = nil
        resetText()
        preparePlayer(u)
        restoreSaved(u)        // файл уже разбирался и не менялся: всё сохранённое на месте
    }

    func start(_ u: URL) {
        guard !busy else { return }
        url = u
        error = nil
        result = nil
        resetText()
        preparePlayer(u)
        if AIAssistant.needSetup() { return }
        guard let t = ToolsManager.shared.tools else {
            ToolsManager.shared.prepare()
            error = T("Подождите: загружаются нужные программы (ffmpeg). Затем повторите.")
            return
        }
        AICfg.speechLocale = speech
        cancelled = false
        busy = true
        progress = nil
        status = T("Проверяю связь с помощником…")
        let locale = speech
        let outLang = output
        let name = speechName
        // связь проверяется до распознавания: на длинном ролике оно идёт минуты, и узнать об обрыве после было бы обидно
        AIClient.check { [weak self] okAI, msg in
            guard let self = self else { return }
            guard okAI else { self.fail(T("Нет связи с помощником ИИ:") + " " + msg + "\n" + T("Проверьте интернет, ключ и настройки помощника.")); return }
            if self.cancelled { self.finish(); return }
            self.progress = 0
            self.status = T("Распознаю речь…")
            self.recognize(t, u, locale: locale, outLang: outLang, name: name, analyzeAfter: true)
        }
    }

    private func recognize(_ t: FFTools, _ u: URL, locale: String, outLang: String, name: String, analyzeAfter: Bool = true) {
        MSpeech.requestAuth { [weak self] ok in
            guard let self = self else { return }
            guard ok else {
                self.fail(T("Нет доступа к распознаванию речи: разрешите его в «Системных настройках» → «Конфиденциальность и безопасность» → «Распознавание речи»"))
                return
            }
            DispatchQueue.global(qos: .userInitiated).async {
                let probe = capture(t.ffprobe, ["-v", "error", "-show_entries", "format=duration", "-of", "default=nw=1:nk=1", u.path]).text
                let dur = Double(probe.trimmingCharacters(in: .whitespacesAndNewlines)) ?? 0
                guard dur > 0.5 else {
                    DispatchQueue.main.async { self.fail(T("Не удалось определить длительность файла")) }
                    return
                }
                let r = MSpeech.transcribe(path: u.path, from: 0, to: dur, locale: locale) { p in
                    DispatchQueue.main.async { self.progress = p }
                }
                // помощник, который видит картинки, получает ещё и кадры; тогда годится и ролик без речи
                var frames: [Data] = []
                var times: [Double] = []
                if analyzeAfter, AICfg.canSee, !self.cancelled, t.ffprobe.path.count > 0, !(r.words.isEmpty && !self.hasPicture(u, t)) {
                    DispatchQueue.main.async { self.status = T("Смотрю кадры…"); self.progress = nil }
                    times = AIFrames.evenTimes(from: 0, to: dur, count: min(8, max(3, Int(dur / 30))))
                    frames = AIFrames.extract(path: u.path, times: times)
                }
                DispatchQueue.main.async {
                    if self.cancelled { self.finish(); return }
                    if r.words.isEmpty && frames.isEmpty { self.fail(r.words.isEmpty ? String(format: T("Речь не распознана. Сейчас выбран язык речи: %@. Если в ролике другой язык, выберите его в списке «Язык речи в видео» и нажмите «Начать»."), name) : (r.error ?? T("В файле не найдена речь"))); return }
                    self.words = r.words
                    self.cues = MSubs.group(r.words)
                    self.persist()
                    if !analyzeAfter { self.finish(); self.tab = 1; return }
                    self.analyze(r.words, speechName: name, outLang: outLang, frames: frames, times: times)
                }
            }
        }
    }

    /// Есть ли в файле картинка (не только звук)
    private func hasPicture(_ u: URL, _ t: FFTools) -> Bool {
        let o = capture(t.ffprobe, ["-v", "error", "-select_streams", "v:0", "-show_entries", "stream=codec_type", "-of", "default=nw=1:nk=1", u.path]).text
        return o.contains("video")
    }

    private func finish() {
        busy = false
        progress = nil
        status = ""
    }

    private func fail(_ s: String) {
        finish()
        error = s
    }

    private func analyze(_ words: [MSubs.Word], speechName: String, outLang: String, frames: [Data], times: [Double]) {
        let cues = MSubs.group(words)
        var text = cues.map { String(format: "[%.1f–%.1f] %@", $0.start, $0.end, $0.text) }.joined(separator: "\n")
        let limit = AICfg.isLocalMode ? 30000 : 90000
        if text.isEmpty { text = "(речи в файле нет — опирайся на кадры)" }
        if text.count > limit {
            fail(AICfg.isLocalMode ? T("Запись слишком длинная для локальной модели: выберите клип покороче или включите сервис в сети")
                                   : T("Запись слишком длинная: выберите клип покороче"))
            return
        }
        progress = nil
        status = T("Составляю описание, главы и пересказ…")
        let langRule = outLang.isEmpty ? "Пиши на том же языке, на котором звучит речь (\(speechName))."
                                       : "Пиши на языке: \(outLang) (переведи названия глав и текст на него)."
        // длина пересказа растёт с длиной речи
        let n = words.count
        let sentences = n < 150 ? "7–10 предложений" : n < 700 ? "10–16 предложений" : n < 2500 ? "16–28 предложений" : "30–45 предложений"
        let points = n < 150 ? "от 4 до 7" : "от 6 до 12"
        let system = """
        Ты редактор видео. Тебе дают расшифровку речи в строках «[от–до] текст» (секунды от начала файла). Составь материалы для публикации ролика. \
        Верни ТОЛЬКО JSON вида {"title":"цепляющий заголовок до 80 знаков","description":"описание из 2–4 предложений","tags":["тег","тег"],\
        "chapters":[{"at":секунда,"title":"название главы до 50 знаков"}],"summary":"подробный пересказ","points":["главная мысль","главная мысль"]}. \
        Тегов от 5 до 10, без решётки. Глав от 3 до 12, по порядку времени, не чаще чем раз в 10 секунд; at — начало фразы из расшифровки; первая глава начинается с 0. \
        Главных мыслей \(points). Описание из 3–5 предложений. \
        Пересказ подробный, \(sentences): рассказывай по порядку, что происходит или о чём говорят, этап за этапом; сохраняй конкретику — названия, числа, термины, имена, причины и выводы; не повторяйся и не ограничивайся общими фразами вроде «рассказывается о…». Если пересказ длинный, раздели его на абзацы пустой строкой (\\n\\n). \
        Ничего не выдумывай, опирайся только на расшифровку\(frames.isEmpty ? "" : " и кадры"). \(langRule)
        """
        var userText = "Расшифровка:\n" + text
        if !frames.isEmpty {
            userText += "\n\nК запросу приложены кадры ролика по порядку; моменты кадров (секунды от начала): " +
                times.prefix(frames.count).map { String(format: "%.0f", $0) }.joined(separator: ", ") +
                ". Учитывай, что в кадре происходит, где это снято, есть ли текст на экране."
        }
        AIClient.chat(system: system, user: userText, json: true, maxTokens: 8000, images: frames) { [weak self] r in
            guard let self = self else { return }
            if self.cancelled { self.finish(); return }
            switch r {
            case .failure(let e): self.fail(e.text)
            case .success(let s):
                guard let obj = AIClient.parseJSON(s) else { self.fail(T("Не удалось разобрать ответ помощника")); return }
                var res = VRResult()
                res.title = (obj["title"] as? String) ?? ""
                res.description = (obj["description"] as? String) ?? ""
                res.tags = ((obj["tags"] as? [Any]) ?? []).compactMap { $0 as? String }
                res.summary = (obj["summary"] as? String) ?? ""
                res.points = ((obj["points"] as? [Any]) ?? []).compactMap { $0 as? String }
                for ch in (obj["chapters"] as? [[String: Any]]) ?? [] {
                    let at: Double? = (ch["at"] as? Double) ?? (ch["at"] as? Int).map { Double($0) } ?? (ch["at"] as? String).flatMap { Double($0) }
                    guard let a = at, let t = ch["title"] as? String, !t.isEmpty else { continue }
                    let snapped = cues.isEmpty ? a : cues.min { abs($0.start - a) < abs($1.start - a) }?.start ?? a
                    res.chapters.append(VRChapter(at: snapped, title: t))
                }
                res.chapters.sort { $0.at < $1.at }
                if !res.chapters.isEmpty {
                    let first = res.chapters[0]
                    res.chapters[0] = VRChapter(at: 0, title: first.title)      // главы для публикации начинаются с 0:00
                }
                if res.title.isEmpty && res.summary.isEmpty && res.chapters.isEmpty { self.fail(T("Помощник не вернул текст")); return }
                self.result = res
                self.persist()
                self.finish()
            }
        }
    }

    func copy(_ s: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(s, forType: .string)
    }

    func save() {
        guard let r = result, let u = url else { return }
        let sp = NSSavePanel()
        sp.allowedContentTypes = [.plainText]
        sp.nameFieldStringValue = u.deletingPathExtension().lastPathComponent + ".txt"
        guard sp.runModal() == .OK, let dst = sp.url else { return }
        try? r.fullText.write(to: dst, atomically: true, encoding: .utf8)
    }
}

struct VRPanel: View {
    @ObservedObject var m: VRModel
    /// Внутри каталога «Монтажа»: вкладка каталога показывает файлы библиотеки проекта
    var montage: MontageModel? = nil
    /// Меняется, когда меняется библиотека проекта: подписывает каталог на её обновления
    var libraryRev = 0
    @State private var dropTargeted = false

    private func card<V: View>(_ title: String, _ symbol: String, copy: String?, @ViewBuilder _ content: () -> V) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                MZoneTitle(title: title, symbol: symbol)
                Spacer()
                if let c = copy {
                    Button(T("Копировать")) { m.copy(c) }.buttonStyle(.link)
                }
            }
            content()
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .mZone()
    }

    private func para(_ s: String) -> some View {
        Text(s).font(.system(size: 13)).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
    }

    var content: some View {
        Group {
            if let r = m.result {
                ScrollView {
                    VStack(alignment: .leading, spacing: 10) {
                        card(T("Заголовок и описание"), "text.alignleft", copy: [r.title, r.description].filter { !$0.isEmpty }.joined(separator: "\n\n")) {
                            if !r.title.isEmpty { Text(r.title).font(.system(size: 15, weight: .semibold)).textSelection(.enabled) }
                            if !r.description.isEmpty { para(r.description) }
                        }
                        if !r.tags.isEmpty {
                            card(T("Теги"), "number", copy: r.tagsLine) { para(r.tagsLine) }
                        }
                        if !r.chapters.isEmpty {
                            card(T("Главы"), "list.number", copy: r.chaptersText) {
                                VStack(alignment: .leading, spacing: 4) {
                                    ForEach(r.chapters) { ch in
                                        HStack(alignment: .top, spacing: 10) {
                                            Text(vrClock(ch.at)).font(.system(size: 13, design: .monospaced)).foregroundColor(.accentColor).frame(width: 64, alignment: .leading)
                                            Text(ch.title).font(.system(size: 13)).textSelection(.enabled)
                                            Spacer()
                                        }
                                        .contentShape(Rectangle())
                                        .vrStage(m, montage, from: ch.at, to: m.segEnd(ch.at, r.chapters.map { $0.at }), onlyMontage: true)
                                    }
                                }
                            }
                        }
                        if !r.summary.isEmpty {
                            card(T("Пересказ"), "text.quote", copy: r.summaryText) {
                                para(r.summary)
                                if !r.points.isEmpty {
                                    VStack(alignment: .leading, spacing: 3) {
                                        ForEach(Array(r.points.enumerated()), id: \.offset) { _, p in
                                            HStack(alignment: .top, spacing: 6) { Text("•"); Text(p).textSelection(.enabled) }.font(.system(size: 13))
                                        }
                                    }
                                }
                            }
                        }
                    }
                    .padding(2)
                }
            } else if let e = m.error {
                VStack { Spacer(); Text(e).foregroundColor(.red).multilineTextAlignment(.center).padding(); Spacer() }
                    .frame(maxWidth: .infinity).mZone()
            } else if m.busy {
                VStack(spacing: 10) {
                    Spacer()
                    if let p = m.progress { ProgressView(value: p).frame(width: 280) } else { ProgressView() }
                    Text(m.status).foregroundColor(.secondary)
                    Spacer()
                }
                .frame(maxWidth: .infinity).mZone()
            } else if let u = m.url {
                VStack(spacing: 8) {
                    Spacer()
                    Image(systemName: "text.badge.checkmark").font(.system(size: 34)).foregroundColor(.secondary)
                    Text(u.lastPathComponent).font(.headline)
                    Text(T("Выберите язык речи в видео и язык результата, затем нажмите «Начать».")).foregroundColor(.secondary)
                    Spacer()
                }
                .frame(maxWidth: .infinity).mZone()
            } else {
                VStack(spacing: 8) {
                    Spacer()
                    Image(systemName: "text.badge.checkmark").font(.system(size: 34)).foregroundColor(.secondary)
                    Text(T("Перетащите сюда видео или аудио с речью — или нажмите «Выбрать файл…»")).foregroundColor(.secondary)
                    Text(T("Получите заголовок, описание, теги, главы с тайм-кодами и пересказ.")).font(.caption).foregroundColor(.secondary)
                    Text(T("Или только расшифровку: текст с тайм-кодами, чистка, разделы с оглавлением, протокол, перевод; сохранение в TXT, Word, PDF, SRT и другие форматы.")).font(.caption).foregroundColor(.secondary)
                    Text(AICfg.canSee ? T("Помощник смотрит и кадры ролика, поэтому годится и видео без речи.")
                                      : T("Анализ только по речи. Чтобы помощник смотрел и кадры, подключите модель, которая читает картинки (настройки помощника)."))
                        .font(.caption).foregroundColor(.secondary)
                    Spacer()
                }
                .frame(maxWidth: .infinity).mZone()
            }
        }
    }

    /// Пока идёт работа или речь ещё не распознана — обычная область; после распознавания появляются вкладки
    var resultArea: some View {
        Group {
            if m.busy || m.url == nil {
                content
            } else {
                VStack(spacing: 8) {
                    VRTextHeader(m: m, marks: montage != nil)
                    switch m.tab {
                    case 4: VRVisualView(m: m, montage: montage)
                    case 5: if let mt = montage { VRMarksView(m: m, mt: mt) }
                    case 1: if m.cues.isEmpty { VRNeedSpeech(m: m) } else { VRTranscriptView(m: m, montage: montage) }
                    case 2: if m.cues.isEmpty { VRNeedSpeech(m: m) } else { VRSectionsView(m: m, montage: montage) }
                    case 3: if m.cues.isEmpty { VRNeedSpeech(m: m) } else { VRMinutesView(m: m) }
                    default:
                        if m.result != nil || m.cues.isEmpty { content } else { VROverviewEmpty(m: m) }
                    }
                }
            }
        }
    }

    /// Язык речи в ролике и язык результата — отдельной строкой над результатом, чтобы подписи не обрезались
    var langRow: some View {
        HStack(spacing: 8) {
            Text(T("Язык речи в видео")).foregroundColor(.secondary)
            Picker("", selection: Binding(get: { m.speech }, set: { m.setSpeech($0) })) {
                ForEach(VRModel.langs, id: \.locale) { Text($0.name).tag($0.locale) }
            }.labelsHidden().fixedSize().disabled(m.busy)
            Spacer().frame(width: 14)
            Text(T("Язык результата")).foregroundColor(.secondary)
            Picker("", selection: $m.output) {
                Text(T("Как в видео")).tag("")
                ForEach(VRModel.langs, id: \.locale) { Text($0.name).tag($0.name) }
            }.labelsHidden().fixedSize().disabled(m.busy)
        }
    }

    var panel: some View {
        MButtonPanel(status: m.url.map { $0.lastPathComponent } ?? "", busy: m.busy) {
            mPanelButton(T("Выбрать файл…")) { m.pick() }.disabled(m.busy)
            if m.busy {
                mPanelButton(T("Остановить")) { m.stop() }
            } else {
                mPanelButton(m.result == nil ? T("Начать") : T("Заново")) { m.again() }.disabled(m.url == nil)
                mPanelButton(T("Только расшифровка")) { m.startTextOnly() }.disabled(m.url == nil)
            }
            mPanelButton(T("Сохранить и копировать…")) { m.saveMenu() }.disabled(!m.hasContent)
            mPanelButton(T("Очистить")) { m.clear() }.disabled(m.busy || m.url == nil)
        }
    }

    /// Закладки сверху: каталог, затем разобранные файлы (по одной на файл) и «Один ролик» для нового
    private var tabs: [VRTab] {
        var l = [VRTab(id: "catalog", title: T("Каталог материала"), symbol: "square.grid.3x3.square", selected: m.mode == 1, action: { m.mode = 1 })]
        for p in m.openTabs {
            l.append(VRTab(id: p, title: (p as NSString).lastPathComponent, symbol: "doc.text",
                           selected: m.mode == 0 && m.url?.path == p, action: { m.showFile(p) }))
        }
        let onSaved = m.url.map { m.openTabs.contains($0.path) } ?? false
        l.append(VRTab(id: "new", title: T("Один ролик"), symbol: "text.badge.checkmark", selected: m.mode == 0 && !onSaved, action: { m.newClip() }))
        return l
    }

    var body: some View {
        VStack(spacing: 10) {
            VRTabBar(tabs: tabs)
            if m.mode == 0 {
                langRow
                resultArea
                panel
            } else {
                VCPanel(m: VCModel.shared, montage: montage, review: m, libraryRev: libraryRev)
            }
        }
        .padding(10)
        .frame(minWidth: montage != nil ? 560 : 760, minHeight: montage != nil ? 460 : 520)
        .background(MTheme.window)
        .onDrop(of: [UTType.fileURL], isTargeted: $dropTargeted) { providers in
            if m.mode == 1 {
                if montage != nil { return false }
                var urls: [URL] = []
                let g = DispatchGroup()
                for p in providers { g.enter(); loadDroppedFile(p) { u in DispatchQueue.main.async { urls.append(u); g.leave() } } }
                g.notify(queue: .main) { VCModel.shared.add(urls) }
            } else if let p = providers.first { loadDroppedFile(p) { u in DispatchQueue.main.async { m.load(u) } } }
            return true
        }
        .overlay {
            if dropTargeted {
                RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Color.accentColor, style: StrokeStyle(lineWidth: 2, dash: [8, 5]))
            }
        }
    }
}

struct VRWindowRoot: View {
    @ObservedObject var store: Store
    var body: some View { VRPanel(m: VRModel.shared).id(store.language) }
}

final class VRWindowController: NSObject, NSWindowDelegate {
    static let shared = VRWindowController()
    private var window: NSWindow?

    func show(store: Store? = nil, urls: [URL] = []) {
        if window == nil {
            let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 900, height: 720),
                             styleMask: [.titled, .closable, .miniaturizable, .resizable],
                             backing: .buffered, defer: false)
            w.title = T("Разборка медиафайлов (ИИ)")
            w.isReleasedWhenClosed = false
            w.minSize = NSSize(width: 760, height: 520)
            w.contentView = NSHostingView(rootView: LangRefresh { VRPanel(m: VRModel.shared) }.mToolStyle())
            w.delegate = self
            if !w.setFrameUsingName("VideoReviewWindow") { w.center() }
            w.setFrameAutosaveName("VideoReviewWindow")
            window = w
            NotificationCenter.default.addObserver(self, selector: #selector(languageChanged), name: .languageChanged, object: nil)
        }
        NSApp.windows.compactMap { $0 as? PopupWindow }.forEach { $0.orderOut(nil) }
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
        if ToolsManager.shared.tools == nil { ToolsManager.shared.prepare() }
        if urls.count > 1 {
            // несколько файлов: ставятся в очередь «Каталога материала»
            VRModel.shared.mode = 1
            VCModel.shared.add(urls)
        } else if let u = urls.first { VRModel.shared.mode = 0; VRModel.shared.load(u) }
    }

    @objc private func languageChanged() { window?.title = T("Разборка медиафайлов (ИИ)") }

    func windowWillClose(_ notification: Notification) {
        VRModel.shared.stop()
        VRModel.shared.player.pause()
        NotificationCenter.default.removeObserver(self, name: .languageChanged, object: nil)
        let w = window
        window = nil
        unloadClosedWindow(w)
    }
}
