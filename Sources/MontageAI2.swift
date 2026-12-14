import Foundation
import AppKit
import SwiftUI

/// «Монтаж»: помощник ИИ, вторая часть. Главы и описание, пересказ, поиск по смыслу, разбивка субтитров, чистка речи,
/// титры по настроению клипов, замечания по проекту и расширенные команды словами.
/// Помощнику уходит только текст; всё, что он предлагает, показывается списком и выполняется после подтверждения.

private func ai2Num(_ v: Any?) -> Double? {
    if let d = v as? Double { return d }
    if let i = v as? Int { return Double(i) }
    if let s = v as? String { return Double(s.replacingOccurrences(of: ",", with: ".")) }
    return nil
}

/// Свойства клипа, которые команда словами может менять: имя → (наименьшее, наибольшее, что сделать)
private struct AIProp {
    let name: String
    let lo: Double
    let hi: Double
    let note: String
    let set: (inout MClip, Double) -> Void
}

private func aiColor(_ m: inout MClip, _ f: (inout MColorAdj) -> Void) {
    var c = m.color ?? MColorAdj()
    f(&c)
    m.color = c
}

private let aiNumProps: [AIProp] = [
    AIProp(name: "brightness", lo: -1, hi: 1, note: "яркость, 0 — без изменений") { m, v in aiColor(&m) { $0.brightness = v } },
    AIProp(name: "contrast", lo: 0.2, hi: 2, note: "контраст, 1 — без изменений") { m, v in aiColor(&m) { $0.contrast = v } },
    AIProp(name: "saturation", lo: 0, hi: 3, note: "насыщенность, 1 — без изменений, 0 — чёрно-белое") { m, v in aiColor(&m) { $0.saturation = v } },
    AIProp(name: "gamma", lo: 0.5, hi: 2, note: "гамма, 1 — без изменений") { m, v in aiColor(&m) { $0.gamma = v } },
    AIProp(name: "hue", lo: -180, hi: 180, note: "оттенок, градусы") { m, v in aiColor(&m) { $0.hue = v } },
    AIProp(name: "warmth", lo: -1, hi: 1, note: "теплота: минус холоднее, плюс теплее") { m, v in aiColor(&m) { $0.warmth = v } },
    AIProp(name: "tint", lo: -1, hi: 1, note: "тон баланса белого: минус зеленее, плюс пурпурнее") { m, v in aiColor(&m) { $0.tint = v } },
    AIProp(name: "exposure", lo: -3, hi: 3, note: "экспозиция, ступени") { m, v in aiColor(&m) { $0.exposure = v } },
    AIProp(name: "sharpness", lo: 0, hi: 2, note: "резкость") { m, v in aiColor(&m) { $0.sharpness = v } },
    AIProp(name: "blur", lo: 0, hi: 20, note: "размытие") { m, v in aiColor(&m) { $0.blur = v } },
    AIProp(name: "mosaic", lo: 0, hi: 1, note: "мозаика") { m, v in aiColor(&m) { $0.mosaic = v } },
    AIProp(name: "denoise", lo: 0, hi: 1, note: "шумоподавление") { m, v in aiColor(&m) { $0.denoiseS = v; $0.denoiseT = v } },
    AIProp(name: "grain", lo: 0, hi: 1, note: "плёночное зерно") { m, v in aiColor(&m) { $0.grain = v } },
    AIProp(name: "glow", lo: 0, hi: 1, note: "свечение светов") { m, v in aiColor(&m) { $0.glow = v } },
    AIProp(name: "bloom", lo: 0, hi: 1, note: "мягкое рассеивание света") { m, v in aiColor(&m) { $0.bloom = v } },
    AIProp(name: "neon", lo: 0, hi: 1, note: "неоновое свечение контуров") { m, v in aiColor(&m) { $0.neon = v } },
    AIProp(name: "strobe", lo: 0, hi: 1, note: "стробоскоп") { m, v in aiColor(&m) { $0.strobe = v } },
    AIProp(name: "vignette", lo: 0, hi: 1, note: "виньетка (у корректирующего слоя)") { m, v in m.vignette = v },
    AIProp(name: "opacity", lo: 0, hi: 1, note: "непрозрачность") { m, v in m.opacity = v },
    AIProp(name: "scale", lo: 0.1, hi: 4, note: "размер картинки в кадре, 1 — как есть") { m, v in m.scale = v },
    AIProp(name: "posX", lo: -1, hi: 1, note: "положение по горизонтали (картинка в картинке)") { m, v in m.posX = v },
    AIProp(name: "posY", lo: -1, hi: 1, note: "положение по вертикали (картинка в картинке)") { m, v in m.posY = v },
    AIProp(name: "angle", lo: -360, hi: 360, note: "поворот, градусы") { m, v in m.angle = v },
    AIProp(name: "volume", lo: 0, hi: 1, note: "громкость, 1 — как есть (максимум)") { m, v in m.volume = min(1, v) },
    AIProp(name: "pan", lo: -1, hi: 1, note: "панорама: минус влево, плюс вправо") { m, v in m.pan = v },
    AIProp(name: "eqLow", lo: -12, hi: 12, note: "низкие частоты, дБ") { m, v in m.eqLow = v },
    AIProp(name: "eqMid", lo: -12, hi: 12, note: "средние частоты, дБ") { m, v in m.eqMid = v },
    AIProp(name: "eqHigh", lo: -12, hi: 12, note: "высокие частоты, дБ") { m, v in m.eqHigh = v },
    AIProp(name: "gainDB", lo: -24, hi: 12, note: "усиление звука, дБ") { m, v in m.gainDB = v },
    AIProp(name: "speed", lo: 0.25, hi: 4, note: "скорость (только у клипа без связанных)") { m, v in m.speed = v },
    AIProp(name: "fadeIn", lo: 0, hi: 10, note: "появление, секунды") { m, v in m.fadeIn = v },
    AIProp(name: "fadeOut", lo: 0, hi: 10, note: "затухание, секунды") { m, v in m.fadeOut = v },
    AIProp(name: "stabilize", lo: 0, hi: 3, note: "стабилизация: 0 нет, 1 слабая, 2 средняя, 3 сильная") { m, v in m.stab = v < 0.5 ? nil : Int(v.rounded()) },
    AIProp(name: "textSize", lo: 0.02, hi: 0.4, note: "размер текста титра, доля высоты кадра") { m, v in m.textSize = v },
    AIProp(name: "outline", lo: 0, hi: 0.3, note: "контур букв титра") { m, v in m.outline = v },
]

private let aiBoolProps: [(name: String, note: String, set: (inout MClip, Bool) -> Void)] = [
    ("muted", "выключить звук", { m, v in m.muted = v }),
    ("flipH", "отразить слева направо", { m, v in m.flipH = v ? true : nil }),
    ("flipV", "отразить сверху вниз", { m, v in m.flipV = v ? true : nil }),
    ("bold", "жирный текст титра", { m, v in m.bold = v }),
    ("italic", "курсив текста титра", { m, v in m.italic = v }),
    ("shadow", "тень у титра", { m, v in m.shadow = v }),
    ("normalize", "выровнять громкость клипа", { m, v in m.normalize = v ? true : nil }),
    ("off", "выключить клип (не виден, не слышен)", { m, v in m.off = v ? true : nil }),
]

extension MontageModel {

    // MARK: общие помощники

    /// Запрос к помощнику с ответом JSON; busy — подпись на табличке
    func aiAsk(system: String, user: String, busy: String, maxTokens: Int = 4000, images: [Data] = [], onFail: (() -> Void)? = nil,
               bg: MBgTask? = nil, done: @escaping ([String: Any]) -> Void) {
        if let task = bg {
            // фоновое дело: табличку не трогаем, отмена — крестиком у дела
            AIClient.chat(system: system, user: user, json: true, maxTokens: maxTokens, images: images) { [weak self] r in
                guard let self = self else { return }
                if task.cancelled { onFail?(); return }
                switch r {
                case .failure(let e): self.message = e.text; onFail?()
                case .success(let s):
                    guard let obj = AIClient.parseJSON(s) else { self.message = T("Не удалось разобрать ответ помощника"); onFail?(); return }
                    done(obj)
                }
            }
            return
        }
        busyText = (AISel.stepPrefix ?? "") + busy; busyCancellable = true
        let tok = self.busyEpoch
        AIClient.chat(system: system, user: user, json: true, maxTokens: maxTokens, images: images) { [weak self] r in
            guard let self = self else { return }
            guard tok == self.busyEpoch else { if self.message == nil { self.message = T("Запрос отменён") }; onFail?(); return }
            self.busyText = nil
            switch r {
            case .failure(let e): self.message = e.text; onFail?()
            case .success(let s):
                guard let obj = AIClient.parseJSON(s) else { self.message = T("Не удалось разобрать ответ помощника"); onFail?(); return }
                done(obj)
            }
        }
    }

    /// Окно с длинным текстом. Кнопки по порядку; возвращает номер нажатой (с нуля)
    @discardableResult
    func aiShowText(_ title: String, _ text: String, buttons: [String]) -> Int {
        let al = NSAlert()
        al.messageText = title
        // прокрутка SwiftUI идёт плавно (колесо, жесты, инерция), в отличие от текстового поля внутри окна-вопроса
        let sv = NSHostingView(rootView: ScrollView {
            Text(text).font(.system(size: 12)).textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading).padding(8)
        })
        sv.frame = NSRect(x: 0, y: 0, width: 520, height: 320)
        al.accessoryView = sv
        for b in buttons { al.addButton(withTitle: b) }
        let r = al.runModal()
        return r.rawValue - NSApplication.ModalResponse.alertFirstButtonReturn.rawValue
    }

    func aiCopy(_ s: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(s, forType: .string)
        message = T("Скопировано")
    }

    /// Выбранный клип со звуком; иначе подсказка
    private func aiSpeechClip() -> MClip? {
        guard let c = selected, c.kind == .video || c.kind == .audio else { message = T("Выберите клип с речью"); return nil }
        return c
    }

    /// Расшифровка не пуста и не слишком длинная (у локальной модели окно памяти короче)
    private func aiTextOK(_ text: String) -> Bool {
        guard !text.isEmpty else { message = T("В клипе не найдена речь"); return false }
        let limit = AICfg.isLocalMode ? 30000 : 90000
        if text.count > limit {
            message = AICfg.isLocalMode ? T("Запись слишком длинная для локальной модели: выберите клип покороче или включите сервис в сети")
                                        : T("Запись слишком длинная: выберите клип покороче")
            return false
        }
        return true
    }

    private func aiNearestStart(_ t: Double, _ cues: [MSubs.Cue]) -> Double {
        cues.min { abs($0.start - t) < abs($1.start - t) }?.start ?? t
    }

    /// Подробный разбор этого файла уже сделан в «Каталоге материала» этого проекта (обзор: заголовок, главы, пересказ) — заново не расшифровываем
    private func aiSavedOverview(_ c: MClip) -> VRSavedOverview? {
        guard let id = project.reviewID, let r = VRStore.load(c.path, "VideoReviewMontage/" + id), let o = r.overview,
              abs(r.mtime - vrMTime(URL(fileURLWithPath: c.path))) < 1 else { return nil }
        return o
    }

    // MARK: 1. главы и описание

    func aiChapters() {
        if AIAssistant.needSetup() { return }
        guard let c = aiSpeechClip() else { return }
        if let o = aiSavedOverview(c), !o.chapters.isEmpty {
            // готовые главы из каталога: файловое время переводится во время на столе, берутся только главы той части файла, что лежит на столе
            let sp = c.speed > 0 ? c.speed : 1
            var chapters: [(at: Double, title: String)] = []
            for ch in o.chapters where ch.at >= c.inPoint - 0.5 && ch.at <= c.outPoint {
                chapters.append((c.start + max(0, ch.at - c.inPoint) / sp, ch.title))
            }
            chapters.sort { $0.at < $1.at }
            if !chapters.isEmpty {
                chapters[0].at = c.start
                var out = o.title + "\n\n" + o.description
                if !o.tags.isEmpty { out += "\n\n" + o.tags.map { "#" + $0.replacingOccurrences(of: " ", with: "") }.joined(separator: " ") }
                out += "\n\n" + chapters.map { aiClock($0.at - c.start) + " " + $0.title }.joined(separator: "\n")
                let r = aiShowText(T("Главы и описание"), out, buttons: [T("Поставить главы закладками"), T("Копировать текст"), T("Закрыть")])
                if r == 0 {
                    for ch in chapters { addTimelineMark(at: ch.at, text: ch.title, color: 3) }
                    message = String(format: T("Закладок поставлено: %d"), chapters.count)
                } else if r == 1 { aiCopy(out) }
                return
            }
        }
        guard let out = aiLanguageDialog(T("Главы и описание"), info: T("Укажите язык речи в клипе и язык, на котором написать результат."), button: T("Составить"), result: true) else { return }
        let origin = c.start
        aiTranscribe(c) { [weak self] words in
            guard let self = self else { return }
            let cues = MSubs.group(words)
            let text = self.aiTranscriptText(words)
            guard self.aiTextOK(text) else { return }
            let system = """
            Ты редактор видео. Тебе дают расшифровку речи в строках «[от–до] текст» (секунды стола). Составь материалы для публикации на языке расшифровки. \
            Верни ТОЛЬКО JSON вида {"title":"цепляющий заголовок до 80 знаков","description":"описание из 2–4 предложений","tags":["тег","тег"],"chapters":[{"at":12.0,"title":"название главы до 50 знаков"}]}. \
            Глав от 3 до 12, по порядку времени, не чаще чем раз в 10 секунд; at — начало фразы из расшифровки; первая глава в самом начале речи. Тегов от 5 до 10, без знака решётки.
            """
            self.aiAsk(system: system + " " + self.aiLangRule(out), user: "Расшифровка:\n" + text, busy: T("Составляю главы и описание…")) { [weak self] obj in
                guard let self = self else { return }
                let title = (obj["title"] as? String) ?? ""
                let desc = (obj["description"] as? String) ?? ""
                let tags = ((obj["tags"] as? [Any]) ?? []).compactMap { $0 as? String }
                var chapters: [(at: Double, title: String)] = []
                for ch in (obj["chapters"] as? [[String: Any]]) ?? [] {
                    guard let a = ai2Num(ch["at"]), let t = ch["title"] as? String, !t.isEmpty else { continue }
                    chapters.append((max(origin, self.aiNearestStart(a, cues)), t))
                }
                chapters.sort { $0.at < $1.at }
                if chapters.isEmpty { self.message = T("Помощник не вернул главы"); return }
                chapters[0].at = origin            // главы для публикации начинаются с 0:00
                var out = title + "\n\n" + desc
                if !tags.isEmpty { out += "\n\n" + tags.map { "#" + $0.replacingOccurrences(of: " ", with: "") }.joined(separator: " ") }
                out += "\n\n" + chapters.map { aiClock($0.at - origin) + " " + $0.title }.joined(separator: "\n")
                let r = self.aiShowText(T("Главы и описание"), out, buttons: [T("Поставить главы закладками"), T("Копировать текст"), T("Закрыть")])
                if r == 0 {
                    for ch in chapters { self.addTimelineMark(at: ch.at, text: ch.title, color: 3) }   // зелёный
                    self.message = String(format: T("Закладок поставлено: %d"), chapters.count)
                } else if r == 1 {
                    self.aiCopy(out)
                }
            }
        }
    }

    // MARK: 7. пересказ

    func aiSummary() {
        if AIAssistant.needSetup() { return }
        guard let c = aiSpeechClip() else { return }
        if let o = aiSavedOverview(c), !o.summary.isEmpty {
            // пересказ уже сделан в каталоге: показываем его
            let out = o.summary + (o.points.isEmpty ? "" : "\n\n" + o.points.map { "• " + $0 }.joined(separator: "\n"))
            if aiShowText(T("Пересказ"), out, buttons: [T("Копировать текст"), T("Закрыть")]) == 0 { aiCopy(out) }
            return
        }
        guard let out = aiLanguageDialog(T("Пересказ"), info: T("Укажите язык речи в клипе и язык, на котором написать результат."), button: T("Пересказать"), result: true) else { return }
        aiTranscribe(c) { [weak self] words in
            guard let self = self else { return }
            let text = self.aiTranscriptText(words)
            guard self.aiTextOK(text) else { return }
            let system = """
            Ты редактор. Тебе дают расшифровку речи в строках «[от–до] текст». Кратко перескажи, о чём говорится, на языке расшифровки. \
            Верни ТОЛЬКО JSON вида {"summary":"пересказ из 3–6 предложений","points":["главная мысль","главная мысль"]}. Главных мыслей от 3 до 8.
            """
            self.aiAsk(system: system + " " + self.aiLangRule(out), user: "Расшифровка:\n" + text, busy: T("Пересказываю…")) { [weak self] obj in
                guard let self = self else { return }
                let summary = (obj["summary"] as? String) ?? ""
                let points = ((obj["points"] as? [Any]) ?? []).compactMap { $0 as? String }
                guard !summary.isEmpty else { self.message = T("Помощник не вернул текст"); return }
                let out = summary + (points.isEmpty ? "" : "\n\n" + points.map { "• " + $0 }.joined(separator: "\n"))
                if self.aiShowText(T("Пересказ"), out, buttons: [T("Копировать текст"), T("Закрыть")]) == 0 { self.aiCopy(out) }
            }
        }
    }

    // MARK: 3. поиск по смыслу

    func aiSearch() {
        if AIAssistant.needSetup() { return }
        guard let c = aiSpeechClip() else { return }
        let al = NSAlert()
        al.messageText = T("Найти по смыслу")
        al.informativeText = T("Опишите, что искать в речи выбранного клипа: помощник найдёт места по смыслу, а не только по словам.")
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 440, height: 24))
        field.placeholderString = T("Например: где говорят про цену")
        let sbox = NSView(frame: NSRect(x: 0, y: 0, width: 440, height: 24))
        sbox.addSubview(field)
        let spick = aiAddLangRows(to: sbox, result: false)
        al.accessoryView = sbox
        al.addButton(withTitle: T("Найти"))
        al.addButton(withTitle: T("Отмена"))
        al.window.initialFirstResponder = field
        guard al.runModal() == .alertFirstButtonReturn else { return }
        let q = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return }
        _ = aiReadLangs(spick)
        aiTranscribe(c) { [weak self] words in
            guard let self = self else { return }
            let cues = MSubs.group(words)
            let text = self.aiTranscriptText(words)
            guard self.aiTextOK(text) else { return }
            let system = """
            Ты помощник видеомонтажёра. Тебе дают расшифровку речи в строках «[от–до] текст» (секунды стола) и запрос. Найди места, где говорится о запросе, по смыслу, а не только по словам. \
            Верни ТОЛЬКО JSON вида {"hits":[{"at":12.4,"text":"коротко, что сказано"}]}. Не больше 15 мест, по порядку времени; at — начало фразы из расшифровки. Если ничего нет, верни пустой список.
            """
            self.aiAsk(system: system, user: "Расшифровка:\n" + text + "\n\nЗапрос: " + q, busy: T("Ищу по смыслу…")) { [weak self] obj in
                guard let self = self else { return }
                var hits: [(at: Double, text: String)] = []
                for h in (obj["hits"] as? [[String: Any]]) ?? [] {
                    guard let a = ai2Num(h["at"]) else { continue }
                    hits.append((self.aiNearestStart(a, cues), (h["text"] as? String) ?? ""))
                }
                hits.sort { $0.at < $1.at }
                guard !hits.isEmpty else { self.message = T("Ничего подходящего не найдено"); return }
                let lines = hits.map { aiClock($0.at) + (($0.text.isEmpty) ? "" : " — " + $0.text) }.joined(separator: "\n")
                let r = self.aiShowText(String(format: T("Найдено мест: %d"), hits.count), lines,
                                        buttons: [T("Поставить закладки"), T("Перейти к первому"), T("Закрыть")])
                if r == 0 {
                    for h in hits { self.addTimelineMark(at: h.at, text: h.text.isEmpty ? q : h.text, color: 9) }   // серый
                    self.message = String(format: T("Закладок поставлено: %d"), hits.count)
                } else if r == 1 {
                    self.playhead = hits[0].at
                }
            }
        }
    }

    // MARK: 2. субтитры по смыслу

    func aiResplitSubtitles() {
        if AIAssistant.needSetup() { return }
        guard let c = aiSpeechClip() else { return }
        guard aiLanguageDialog(T("Субтитры по смыслу"), info: T("Укажите язык речи в клипе."), button: T("Продолжить")) != nil else { return }
        // в фоне: распознавание и разбивка — ход и отмена слева внизу
        guard !bgBusy(clip: c.id) else { message = T("Для этого клипа уже идёт работа — ход слева внизу"); return }
        let task = startBg(Tf("Субтитры по смыслу: %@", c.name), clip: c.id)
        task.detail = T("распознаю речь")
        aiTranscribe(c, bg: task, done: { [weak self] words in
            guard let self = self else { return }
            guard !words.isEmpty else { self.finishBg(task); return }
            let size = 220
            let chunks = stride(from: 0, to: words.count, by: size).map { Array($0..<min($0 + size, words.count)) }
            var starts = Set<Int>([0])
            let system = """
            Ты редактор субтитров. Тебе дают слова речи с номерами в виде «0:слово 1:слово …». Раздели их на реплики субтитров: каждая реплика — законченная мысль или её часть, \
            не длиннее 42 знаков (допустимо две короткие строки), не отрывай предлог, союз и частицу от следующего слова, не рви устойчивые сочетания. \
            Верни ТОЛЬКО JSON вида {"starts":[0,5,11]} — номера слов, с которых начинается каждая реплика, по возрастанию, первый номер обязательно входит.
            """
            func step(_ k: Int) {
                if task.cancelled { self.finishBg(task); return }
                if k >= chunks.count {
                    self.finishBg(task)
                    let order = starts.sorted()
                    var cues: [MSubs.Cue] = []
                    for (j, s) in order.enumerated() {
                        let e = (j + 1 < order.count ? order[j + 1] : words.count) - 1
                        guard s <= e, s < words.count else { continue }
                        let part = Array(words[s...min(e, words.count - 1)])
                        let line = part.map { $0.text }.joined(separator: " ")
                        // слишком длинную реплику добиваем обычным разбиением
                        if line.count > 80 || (part.last!.end - part[0].start) > 7 {
                            cues.append(contentsOf: MSubs.group(part))
                        } else {
                            cues.append(MSubs.Cue(text: line, start: part[0].start, end: max(part.last!.end, part[0].start + 0.4)))
                        }
                    }
                    for i in cues.indices.dropLast() where cues[i].end > cues[i + 1].start { cues[i].end = max(cues[i].start + 0.2, cues[i + 1].start) }
                    self.placeSubtitles(cues)
                    return
                }
                task.detail = T("разбиваю по смыслу") + " · " + String(format: T("часть %d из %d"), k + 1, chunks.count)
                task.progress = Double(k) / Double(chunks.count)
                let user = chunks[k].map { "\($0):\(words[$0].text)" }.joined(separator: " ")
                AIClient.chat(system: system, user: user, json: true, maxTokens: 2000) { [weak self] r in
                    guard let self = self else { return }
                    if task.cancelled { self.finishBg(task); return }
                    switch r {
                    case .failure(let e):
                        self.finishBg(task)
                        self.message = e.text
                    case .success(let s):
                        starts.insert(chunks[k].first ?? 0)
                        for v in ((AIClient.parseJSON(s)?["starts"] as? [Any]) ?? []) {
                            if let n = ai2Num(v).map({ Int($0) }), chunks[k].contains(n) { starts.insert(n) }
                        }
                        step(k + 1)
                    }
                }
            }
            step(0)
        }, failed: { [weak self] in self?.finishBg(task) })
    }

    // MARK: 4. чистка речи

    func aiCleanSpeech() {
        if AIAssistant.needSetup() { return }
        guard let c = aiSpeechClip() else { return }
        let al = NSAlert()
        al.messageText = T("Почистить речь")
        al.informativeText = T("Помощник найдёт лишнее в речи выбранного клипа и покажет список: ничего не вырежется, пока вы не подтвердите.")
        let box = NSView(frame: NSRect(x: 0, y: 0, width: 440, height: 78))
        let b1 = NSButton(checkboxWithTitle: T("Запинки (э-э, м-м)"), target: nil, action: nil)
        b1.frame = NSRect(x: 0, y: 52, width: 440, height: 20); b1.state = .on
        let b2 = NSButton(checkboxWithTitle: T("Слова-паразиты (ну, типа, короче)"), target: nil, action: nil)
        b2.frame = NSRect(x: 0, y: 28, width: 440, height: 20)
        let b3 = NSButton(checkboxWithTitle: T("Повторы фраз: оставить последний дубль"), target: nil, action: nil)
        b3.frame = NSRect(x: 0, y: 4, width: 440, height: 20); b3.state = .on
        for b in [b1, b2, b3] { box.addSubview(b) }
        let cpick = aiAddLangRows(to: box, result: false)
        al.accessoryView = box
        al.addButton(withTitle: T("Найти"))
        al.addButton(withTitle: T("Отмена"))
        guard al.runModal() == .alertFirstButtonReturn else { return }
        let doHesit = b1.state == .on, doFiller = b2.state == .on, doRepeat = b3.state == .on
        guard doHesit || doFiller || doRepeat else { return }
        _ = aiReadLangs(cpick)
        let cid = c.id
        aiTranscribe(c) { [weak self] words in
            guard let self = self else { return }
            let hesit: Set<String> = ["э", "ээ", "эээ", "эм", "эмм", "мм", "ммм", "м", "гм", "хм", "uh", "um", "umm", "er", "erm", "hmm"]
            let filler: Set<String> = ["ну", "типа", "короче", "like"]
            func norm(_ s: String) -> String { s.lowercased().trimmingCharacters(in: CharacterSet.letters.inverted) }
            var ranges: [(Double, Double)] = []
            var nHesit = 0
            for w in words {
                let n = norm(w.text)
                if (doHesit && hesit.contains(n)) || (doFiller && filler.contains(n)) {
                    ranges.append((max(c.start, w.start - 0.03), w.end + 0.03)); nHesit += 1
                }
            }
            func finish(_ dropped: [MSubs.Cue]) {
                for q in dropped { ranges.append((q.start, q.end)) }
                ranges.sort { $0.0 < $1.0 }
                var merged: [(Double, Double)] = []
                for r in ranges {
                    if let l = merged.last, r.0 <= l.1 + 0.05 { merged[merged.count - 1].1 = max(l.1, r.1) } else { merged.append(r) }
                }
                guard !merged.isEmpty else { self.message = T("Лишнего в речи не найдено"); return }
                let note = String(format: T("Запинок и слов-паразитов: %d, повторов фраз: %d"), nHesit, dropped.count)
                let op = AIOp(kind: "cut", clip: cid, data: ["ranges": merged.map { [$0.0, $0.1] }])
                self.aiConfirm([op], note: note)
            }
            guard doRepeat else { finish([]); return }
            let cues = MSubs.group(words)
            let text = cues.enumerated().map { "[\($0.offset)] \($0.element.text)" }.joined(separator: "\n")
            guard self.aiTextOK(text) else { return }
            let system = """
            Ты монтажёр. Тебе дают реплики речи с номерами «[номер] текст». Говорящий иногда повторяет одну и ту же фразу несколько раз, пока не получится удачно (дубли). \
            Найди ранние неудачные дубли, которые надо убрать, оставив последний (лучший) дубль. Не убирай реплики, которые просто похожи по теме, и не убирай обычные повторы для выразительности. \
            Верни ТОЛЬКО JSON вида {"drop":[3,4]} — номера реплик, которые убрать. Если дублей нет, верни пустой список.
            """
            self.aiAsk(system: system, user: text, busy: T("Ищу повторы фраз…")) { obj in
                let ids = ((obj["drop"] as? [Any]) ?? []).compactMap { ai2Num($0).map { Int($0) } }
                finish(ids.filter { $0 >= 0 && $0 < cues.count && $0 < cues.count - 1 }.map { cues[$0] })
            }
        }
    }

    // MARK: 8. титры по настроению клипов

    /// Каталог шаблонов титров для помощника. Локальной модели — коротко (id и название): у неё маленькое окно запроса
    private var aiTemplateCatalog: String {
        let local = AICfg.isLocalMode
        return MTitleTemplates.all.map { local ? "\($0.id)|\($0.name)" : "\($0.id)|\($0.name)|\($0.cat.title)|\(String($0.blurb.prefix(60)))" }.joined(separator: "\n")
    }

    func aiMoodTitles() {
        if AIAssistant.needSetup() { return }
        guard let outLang = aiLanguageDialog(T("Титры по настроению"), info: T("Укажите язык речи в клипах и язык, на котором написать тексты титров."), button: T("Продолжить"), result: true) else { return }
        let list = Array(selectedClips.filter { $0.kind == .video || $0.kind == .image || $0.kind == .audio }.sorted { $0.start < $1.start }.prefix(8))
        guard !list.isEmpty else { message = T("Выберите один или несколько клипов"); return }
        guard AICfg.canSee else { message = AICfg.cannotSeeHint; return }
        // локальная модель держит маленький запрос (обычно 16 тысяч токенов): клипы идут частями по два,
        // по одному маленькому кадру на клип и с коротким отрывком речи; в сети — все сразу, как раньше
        let local = AICfg.isLocalMode
        let batchSize = local ? 2 : 8
        let per = local ? 1 : (list.count > 4 ? 2 : 3)
        let side = local ? 448 : 768
        let speechLen = local ? 400 : 1500
        var speech: [UUID: String] = [:]
        final class OpsBox: @unchecked Sendable { var list: [AIOp] = [] }
        let ops = OpsBox()          // общий список частей: дописывается из ответа помощника
        let batches = stride(from: 0, to: list.count, by: batchSize).map { Array(list[$0..<min($0 + batchSize, list.count)]) }
        func finish() {
            guard !ops.list.isEmpty else { message = T("Помощник не подобрал титры"); return }
            aiConfirm(ops.list, note: T("Титры встанут у начала клипов; их можно править как любые другие."))
        }
        func batch(_ k: Int) {
            if k >= batches.count { finish(); return }
            let part = batches[k]
            busyText = T("Смотрю кадры…"); busyCancellable = true
            let tok = busyEpoch
            let speechNow = speech
            let infos = part.map { (path: $0.path, kind: $0.kind, a: $0.inPoint, b: $0.outPoint) }
            DispatchQueue.global(qos: .userInitiated).async {
                var frames: [Data] = []
                var counts: [Int] = []
                for i in infos {
                    guard !i.path.isEmpty, i.kind != .audio else { counts.append(0); continue }
                    let ts = i.kind == .image ? [0.0] : AIFrames.evenTimes(from: i.a, to: i.b, count: per)
                    let f = AIFrames.extract(path: i.path, times: ts, side: side)
                    frames += f
                    counts.append(f.count)
                }
                DispatchQueue.main.async {
                    guard tok == self.busyEpoch else { return }
                    self.busyText = nil
                    if frames.isEmpty && speechNow.isEmpty { batch(k + 1); return }
                    send(part, frames, counts, speechNow, k)
                }
            }
        }
        func send(_ part: [MClip], _ frames: [Data], _ counts: [Int], _ speech: [UUID: String], _ k: Int) {
            var tags: [String: UUID] = [:]
            var desc: [[String: Any]] = []
            for (n, c) in part.enumerated() {
                let tag = "c\(n + 1)"
                tags[tag] = c.id
                var d: [String: Any] = ["id": tag, "kind": c.kind.rawValue, "name": String(c.name.prefix(60)), "length": aiRound1(c.duration)]
                if let s = speech[c.id] { d["speech"] = String(s.prefix(speechLen)) }
                d["frames"] = counts[n]
                desc.append(d)
            }
            let system = """
            Ты художник по титрам в видеомонтаже. Для каждого клипа выбери из каталога один шаблон титра, подходящий по настроению клипа (по названию файла и речи), и придумай короткий текст титра (до 5 слов) и необязательный подзаголовок. \
            Каталог — строки «id|название|набор|описание». \(self.aiLangRule(outLang)) \
            Верни ТОЛЬКО JSON вида {"titles":[{"clip":"c1","template":"id шаблона из каталога","text":"Заголовок","sub":"Подзаголовок"}]}. К запросу приложены кадры клипов по порядку (сколько кадров у каждого клипа — поле frames): настроение определяй по картинке и по речи, а не по названию файла. Используй только id из каталога.
            """
            let user = "Каталог:\n" + aiTemplateCatalog + "\n\nКлипы:\n" + AIClient.jsonString(["clips": desc])
            let busy = batches.count > 1 ? T("Подбираю титры…") + " " + String(format: T("часть %d из %d"), k + 1, batches.count) : T("Подбираю титры…")
            aiAsk(system: system, user: user, busy: busy, maxTokens: local ? 1200 : 3000, images: frames) { [weak self] obj in
                guard self != nil else { return }
                for t in (obj["titles"] as? [[String: Any]]) ?? [] {
                    guard let tag = t["clip"] as? String, let id = tags[tag], let tid = t["template"] as? String, MTitleTemplates.byID[tid] != nil,
                          let text = t["text"] as? String, !text.isEmpty else { continue }
                    ops.list.append(AIOp(kind: "tpl", clip: id, data: ["template": tid, "text": text, "sub": (t["sub"] as? String) ?? ""]))
                }
                batch(k + 1)
            }
        }
        func gather(_ i: Int) {
            if i >= list.count { batch(0); return }
            let c = list[i]
            guard (c.kind == .video && c.hasAudio) || c.kind == .audio, c.duration <= 600 else { gather(i + 1); return }
            aiTranscribe(c, quiet: true, done: { [weak self] words in
                guard let self = self else { return }
                speech[c.id] = String(self.aiTranscriptText(words).prefix(1500))
                gather(i + 1)
            }, failed: { gather(i + 1) })
        }
        gather(0)
    }

    // MARK: 10. замечания по проекту

    func aiReview() {
        var notes: [String] = []
        let clips = project.clips
        // дыры на видеодорожках
        for t in MTracks.videoTracks {
            let row = clips.filter { $0.track == t && $0.kind != .title }.sorted { $0.start < $1.start }
            for (a, b) in zip(row, row.dropFirst()) where b.start - a.end > 0.5 {
                notes.append(String(format: T("Пустое место %.1f с на дорожке %@ после %@"), b.start - a.end, MTracks.name(t), aiClock(a.end)))
            }
        }
        // короткие клипы, переходы без соседа, длинные появления и затухания, потерянные файлы, звук
        for c in clips {
            let nm = c.name.isEmpty ? c.kind.rawValue : c.name
            if c.kind != .title && c.duration < 0.3 { notes.append(String(format: T("Очень короткий клип «%@» (%.2f с) на %@"), nm, c.duration, aiClock(c.start))) }
            if c.isVisual, c.transition != .none,
               !clips.contains(where: { $0.id != c.id && $0.track == c.track && $0.isVisual && $0.start < c.start && $0.end > c.start - 0.05 }) {
                notes.append(String(format: T("Переход у клипа «%@» не работает: слева нет соседнего клипа"), nm))
            }
            if c.fadeIn + c.fadeOut > c.duration + 0.01 { notes.append(String(format: T("Появление и затухание клипа «%@» длиннее самого клипа"), nm)) }
            if c.kind == .video, c.hasAudio, c.muted { notes.append(String(format: T("У клипа «%@» выключен звук"), nm)) }
            if c.kind != .title, c.volume < 0.05, !c.muted, c.hasAudio || c.kind == .audio { notes.append(String(format: T("Громкость клипа «%@» почти ноль"), nm)) }
            if c.off == true { notes.append(String(format: T("Клип «%@» выключен"), nm)) }
            if c.kind != .title, !c.path.isEmpty, missingPaths.contains(c.path) { notes.append(String(format: T("Не найден файл клипа «%@»"), nm)) }
        }
        // начало проекта
        if let first = clips.map({ $0.start }).min(), first > 0.5 { notes.append(String(format: T("Проект начинается не с нуля: первый клип на %@"), aiClock(first))) }
        // кадры стола смотрит помощник, если он настроен и видит картинки; иначе — только проверка структуры
        func show(_ issues: [(at: Double, text: String)], checked: Int) {
            var parts: [String] = []
            if !notes.isEmpty { parts.append(notes.prefix(40).map { "• " + $0 }.joined(separator: "\n")) }
            if !issues.isEmpty {
                parts.append(T("По кадрам") + "\n" + issues.prefix(16).map { "• \(aiClock($0.at)) — \($0.text)" }.joined(separator: "\n")
                             + (issues.count > 16 ? "\n" + String(format: T("…и ещё %d"), issues.count - 16) : ""))
            }
            if parts.isEmpty { parts.append(T("Замечаний нет: пустых мест, сломанных переходов и потерянных файлов не найдено.")) }
            if checked > 0 { parts.append(String(format: T("Проверено кадров: %d. Помощник смотрит выборку кадров, а не каждый кадр."), checked)) }
            let canAsk = !notes.isEmpty || !issues.isEmpty
            var buttons: [String] = []
            if canAsk { buttons.append(T("Совет помощника")) }
            if !issues.isEmpty { buttons.append(T("Поставить закладки")) }
            buttons.append(T("Закрыть"))
            let r = aiShowText(T("Проверка проекта"), parts.joined(separator: "\n\n"), buttons: buttons)
            let label = r >= 0 && r < buttons.count ? buttons[r] : ""
            if label == T("Поставить закладки") {
                for i in issues { addTimelineMark(at: i.at, text: i.text, color: MMarkPalette.problem) }
                message = String(format: T("Закладок на столе: %d"), issues.count)
                return
            }
            guard label == T("Совет помощника"), !AIAssistant.needSetup() else { return }
            let system = "Ты опытный видеомонтажёр. Тебе дают список замечаний по проекту. Коротко, по пунктам, посоветуй, что исправить в первую очередь и как. Верни ТОЛЬКО JSON вида {\"advice\":\"текст совета\"}."
            let all = notes.prefix(40).map { String($0) } + issues.prefix(30).map { "\(aiClock($0.at)): \($0.text)" }
            aiAsk(system: system, user: all.joined(separator: "\n"), busy: T("Помощник думает…")) { [weak self] obj in
                guard let self = self, let a = obj["advice"] as? String, !a.isEmpty else { return }
                self.aiShowText(T("Совет помощника"), a, buttons: [T("Закрыть")])
            }
        }
        if AIClient.ready, AICfg.canSee, clips.contains(where: { ($0.kind == .video || $0.kind == .image) && $0.off != true }) {
            aiFrameCheck { issues, checked in show(issues, checked: checked) }
        } else {
            show([], checked: 0)
        }
    }

    // MARK: 9. расширенные команды

    /// Дополнение к описанию операций для команды словами
    func aiExtraOpsPrompt(_ request: String) -> String {
        let low = request.lowercased()
        func has(_ keys: [String]) -> Bool { keys.contains { low.contains($0) } }
        var s = "\nДополнительные операции (тоже допустимы):\n"
        s += "{\"op\":\"split\",\"clip\":\"c1\",\"at\":12.0} — разрезать клип на двух в этот момент (секунды стола);\n"
        s += "{\"op\":\"dup\",\"clip\":\"c1\"} — дублировать клип;\n"
        s += "{\"op\":\"reverse\",\"clip\":\"c1\",\"on\":true} — играть клип задом наперёд;\n"
        let tr = MTransition.allCases.filter { $0 != .none && $0 != .liquid }.map { $0.rawValue + " (" + $0.title + ")" }.joined(separator: ", ")
        if has(["переход","transition","склей","стык"]) { s += "{\"op\":\"transition\",\"clip\":\"c1\",\"type\":\"dissolve\",\"dur\":0.8} — переход в начале клипа; type из списка: none (убрать), \(tr); dur — секунды, необязательно; чтобы поставить переходы на все клипы рабочего набора или на только что собранные операцией assemble, пиши \"clip\":\"all\" (id не нужен; у первого клипа перехода нет); type \"random\" — у каждого клипа свой;\n" }
        if has(["кен","бёрнс","бернс","burns","наезд","отъезд","панорам","зум","приближ","отдал","оживи","параллакс","анимир","движение фото"]) { s += "{\"op\":\"kenburns\",\"kind\":\"random\",\"amount\":0.12} — эффект Кена Бёрнса (наезд, отъезд, панорама; так же просят словами «зум», «приближение/отдаление», «оживи фото», «движение фото», «плавный наезд», «эффект параллакса», «анимируй фотографии») на все клипы с \"selected\":true, видео и картинки; kind: random (у каждого клипа свой), in (наезд), out (отъезд), right, left, up, down (панорама); amount необязателен; ставь одну такую операцию на всех, id клипов не нужны;\n" }
        if has(["коллаж","collage","сетк","рядом"]) { s += "{\"op\":\"collage\"} — коллаж: все клипы с \"selected\":true (два и больше) раскладываются по кадру внахлёст, с поворотами, и играют одновременно; одна операция на всех, id клипов не нужны;\n" }
        if has(["размы","заблюр","замути","мозаик","лиц","номер","скрой","скрыть","blur","пикселиз","текст","вывеск","экран","документ","штрихкод","qr","животн","собак","кошк","кот "]) { s += "{\"op\":\"hide\",\"what\":\"faces\",\"mode\":\"blur\"} — скрыть лица (what: faces), автомобильные номера (what: plates), текст на экранах, документах и вывесках (what: text), штрихкоды и QR-коды (what: codes) или кошек и собак (what: animals) на клипах с \"selected\":true: помощник сам находит их по кадрам и ставит слои размытия, которые следуют за лицом или номером; mode: blur (размытие, по умолчанию) или mosaic (мозаика); одна операция на каждый вид, id клипов не нужны; кроме размытия ничего не добавляй (ни субтитров, ни титров, ни других операций), если об этом не просили;\n" }
        if has(["выровн","одинаков","единый вид","подгон","цвет","яркост","теплот","картинк"]) { s += "{\"op\":\"matchlook\"} — выровнять картинку клипов с \"selected\":true между собой: яркость, цветность и теплота подгоняются под среднее; одна операция на всех;\n" }
        if has(["вертикал","квадрат","горизонт","9:16","16:9","1:1","формат","кадр","reels","shorts","tiktok","сторис","stories"]) { s += "{\"op\":\"reframe\",\"format\":\"vertical\",\"focus\":\"center\"} — сменить кадр проекта (vertical 9:16, square 1:1, horizontal 16:9) и заполнить его клипами с \"selected\":true; focus: left, center или right — какую часть широкого кадра оставить;\n" }
        if has(["тише","дакинг","duck","под голос","приглуш","музык"]) { s += "{\"op\":\"duck\",\"clip\":\"c3\",\"voice\":\"c1\",\"level\":0.25} — музыка (звуковой клип c3) становится тише там, где говорит клип с голосом c1; level — во сколько раз тише (0,05–0,9);\n" }
        if has(["субтитр","глав","разметь","разметк","дубль","провер","стабилиз"]) { s += "{\"op\":\"run\",\"tool\":\"subtitles\"} — запустить готовую функцию на клипах с \"selected\":true, только если пользователь прямо попросил именно её (субтитры, главы, разметку, лучший дубль, проверку), и никогда по своей инициативе в придачу к другим просьбам (размыть лица, поставить переход и т. п.); tool: subtitles (субтитры из речи), chapters (главы и описание), label (разметка кадров закладками), take (выбор лучшего дубля), review (проверка проекта); ставь последней операцией, после неё других быть не должно;\n" }
        s += "{\"op\":\"lock\",\"track\":\"V1\",\"on\":true} — закрыть замком дорожку или открыть;\n"
        s += "{\"op\":\"prop\",\"clip\":\"c1\",\"name\":\"brightness\",\"value\":0.2} — изменить одно свойство клипа. Числовые name (значение — число, в скобках пределы):\n"
        s += aiNumProps.map { "\($0.name) [\($0.lo)…\($0.hi)] — \($0.note)" }.joined(separator: "; ") + ".\n"
        s += "Логические name (value true или false): " + aiBoolProps.map { "\($0.name) — \($0.note)" }.joined(separator: "; ") + ".\n"
        s += "Текстовые name (value — строка): text — текст титра; textColor — цвет текста (white, black, red, yellow, blue, green и т. п.); fontName — шрифт титра.\n"
        s += "Одну просьбу можно выполнить несколькими prop по очереди. Для титра можно указать шаблон: {\"op\":\"tpl\",\"clip\":\"c1\",\"template\":\"id\",\"text\":\"Заголовок\",\"sub\":\"Подзаголовок\",\"at\":0} — титр из каталога у клипа c1 (at — секунды стола, необязательно).\n"
        if ["собери", "собрать", "черновик", "из материал", "смонтируй", "подбери", "ролик", "видео из", "слайд", "библиотек", "фото", "картинк", "сделай фильм", "монтаж"].contains(where: { low.contains($0) }) {
            let cat = aiCatalogForPrompt()
            if !cat.isEmpty {
                s += "{\"op\":\"assemble\",\"files\":[\"f3\",\"f1\",\"f7\"]} — собрать ролик из файлов библиотеки: файлы (по id из списка) кладутся подряд на первую дорожку видео в этом порядке. Пустой стол — обычный случай для такой просьбы: клипы появятся после этой операции, выделять ничего не нужно. Если просят «ролик из фото» — бери фото, «из видео» — видео, иначе по смыслу просьбы; без указаний бери все подходящие файлы по порядку списка; если файлы разобраны (есть план и описание), учитывай план (общий, средний, крупный, деталь) и чередуй их, если не сказано иное. Операции после assemble (transition с \"clip\":\"all\", kenburns, collage) относятся к собранным клипам: ставь их в плане после assemble.\n"
                s += "Файлы библиотеки (строки «id|файл|секунд|план|что в кадре|теги»; у неразобранных файлов описания нет):\n" + cat + "\n"
            } else {
                s += "В библиотеке нет видео и фото, поэтому собрать ролик не из чего. Если просят собрать ролик, верни пустой ops, а в note напиши: «В библиотеке нет видео и фото: добавьте файлы в библиотеку».\n"
            }
        }
        if has(["фото", "картинк", "иллюстр", "перебив", "поверх", "к ролик", "для ролик", "к выбран"]) && !project.media.filter({ $0.isImage }).isEmpty {
            s += "{\"op\":\"photos\",\"topic\":\"море, отдых\",\"count\":6,\"kenburns\":false} — подобрать фото из библиотеки к выбранному ролику (клипу с видео) и положить их поверх него на свободную дорожку, поровну по его времени; topic — о чём фото, как сказал пользователь (необязателен: тогда по описанию ролика); count — сколько фото, если пользователь назвал число (иначе возьмутся все фото библиотеки); each — секунд на фото, если пользователь назвал время (необязателен); kenburns true, если просили эффект Кена Бёрнса на них; одна операция. Используй её, когда просят подобрать фото К выбранному ролику, под него или поверх; а когда просят собрать из фото отдельный новый ролик, используй assemble.\n"
        }
        if ["музык", "мелоди", "саундтрек", "трек", "звуков", "фонов"].contains(where: { low.contains($0) }) {
            if aiMusicAvailable() {
                s += "{\"op\":\"music\",\"mood\":\"спокойная, тёплая\"} — подобрать из звуковых файлов библиотеки музыку или звук по настроению (по записям каталога); mood — как просил пользователь, своими словами; помощник сам покажет варианты и спросит, что положить на стол; одна операция;\n"
            } else {
                s += "Звуковые файлы библиотеки не разобраны в каталоге материала, поэтому подобрать музыку по настроению нельзя. Если просят подобрать музыку или звук из библиотеки, верни пустой ops, а в note напиши дословно: «Сначала нужно разобрать звуковые файлы библиотеки: откройте «Помощник ИИ → Каталог материала…» и нажмите «Разобрать новое»».\n"
            }
        }
        if ["титр", "плашк", "заголов", "подпис", "title", "caption"].contains(where: { low.contains($0) }) {
            s += "Каталог шаблонов титров (строки «id|название|набор|описание»), используй только эти id:\n" + aiTemplateCatalog + "\n"
        }
        return s
    }

    private func aiTrackIndex(_ name: String) -> Int? {
        MTracks.order.first { MTracks.name($0).lowercased() == name.lowercased() }
    }

    func aiDescribeExtra(_ op: AIOp) -> String? {
        let name = op.clip.flatMap { clip($0) }.map { "«" + ($0.name.isEmpty ? $0.kind.rawValue : $0.name) + "»" } ?? ""
        switch op.kind {
        case "split":
            guard op.clip != nil, let at = ai2Num(op.data["at"]) else { return nil }
            return String(format: T("Разрезать %@ на %@"), name, aiClock(at))
        case "dup":
            guard op.clip != nil else { return nil }
            return String(format: T("Дублировать %@"), name)
        case "reverse":
            guard op.clip != nil else { return nil }
            return String(format: (op.data["on"] as? Bool) == false ? T("Играть %@ вперёд") : T("Играть %@ задом наперёд"), name)
        case "transition":
            let tk = Self.aiTransitionKind(op.data["type"])
            if op.clip == nil {
                return tk.map { String(format: T("Переход «%@» на клипах рабочего набора"), $0.title) } ?? T("Разные переходы на клипах рабочего набора")
            }
            guard let tt = tk else { return nil }
            return String(format: T("Переход «%@» у %@"), tt.title, name)
        case "kenburns":
            let n = aiKenBurnsCount()
            guard n > 0 else { return nil }
            return String(format: T("Эффект Кена Бёрнса (наезд, отъезд, панорама) на выбранных клипах: %d"), n)
        case "collage":
            guard aiKenBurnsCount() >= 2 else { return nil }
            return String(format: T("Коллаж из выбранных клипов: %d"), aiKenBurnsCount())
        case "hide":
            return aiHideDescribe(op)
        case "photos":
            guard aiPhotosTarget() != nil, !project.media.filter({ $0.isImage }).isEmpty else { return nil }
            return String(format: T("Подобрать фото из библиотеки к ролику «%@»"), aiPhotosTarget()?.name ?? "")
        case "fadelast":
            return T("Затемнение в конце последнего клипа")
        case "music":
            guard aiMusicAvailable() else { return nil }
            return String(format: T("Подобрать музыку по настроению: «%@»"), (op.data["mood"] as? String) ?? "")
        case "matchlook":
            guard aiKenBurnsCount() >= 2 else { return nil }
            return String(format: T("Выровнять картинку между клипами: %d"), aiKenBurnsCount())
        case "beatcut":
            return T("Подогнать склейки клипов под биты музыки")
        case "cutmarks":
            return T("Разрезать клипы по закладкам «кто и где» в местах смены плана")
        case "smartfit":
            return T("Вписать клипы в кадр 9:16 по главному объекту")
        case "reframe":
            guard let f = op.data["format"] as? String, ["vertical", "square", "horizontal"].contains(f.lowercased()), aiKenBurnsCount() > 0 else { return nil }
            return String(format: T("Кадр проекта: %@, клипы заполняют его"), f == "vertical" ? T("вертикальный 9:16") : (f == "square" ? T("квадрат 1:1") : T("горизонтальный 16:9")))
        case "duck":
            guard op.clip != nil, op.data["voice"] is String else { return nil }
            return String(format: T("Музыка %@ тише под голосом"), name)
        case "run":
            guard let t = op.data["tool"] as? String, ["subtitles", "chapters", "label", "take", "review"].contains(t) else { return nil }
            let n = ["subtitles": T("Субтитры из речи"), "chapters": T("Главы и описание"), "label": T("Разметка кадров"), "take": T("Выбор лучшего дубля"), "review": T("Проверка проекта")]
            return String(format: T("Запустить: %@"), n[t] ?? t)
        case "assemble":
            guard let f = op.data["files"] as? [String], !f.isEmpty else { return nil }
            return String(format: T("Собрать черновик из файлов каталога: %d"), f.count)
        case "lock":
            guard let t = op.data["track"] as? String, aiTrackIndex(t) != nil else { return nil }
            return String(format: (op.data["on"] as? Bool) == false ? T("Открыть дорожку %@") : T("Закрыть замком дорожку %@"), t)
        case "prop":
            guard op.clip != nil, let n = op.data["name"] as? String else { return nil }
            let v = op.data["value"]
            if aiNumProps.contains(where: { $0.name == n }), let x = ai2Num(v) { return String(format: T("%@: %@ = %@"), name, n, String(format: "%g", x)) }
            if aiBoolProps.contains(where: { $0.name == n }), v is Bool { return String(format: T("%@: %@ = %@"), name, n, (v as? Bool) == true ? T("да") : T("нет")) }
            if ["text", "textColor", "fontName"].contains(n), let s = v as? String { return String(format: T("%@: %@ = %@"), name, n, s) }
            return nil
        case "tpl":
            guard op.clip != nil, let id = op.data["template"] as? String, let tpl = MTitleTemplates.byID[id], let text = op.data["text"] as? String, !text.isEmpty else { return nil }
            return String(format: T("Титр «%@» (шаблон «%@») у %@"), text, tpl.name, name)
        default:
            return nil
        }
    }

    func aiApplyExtra(_ op: AIOp, dead: inout Set<UUID>) -> Bool {
        switch op.kind {
        case "split":
            guard let id = op.clip, let c = clip(id), let at = ai2Num(op.data["at"]), at > c.start + 0.05, at < c.end - 0.05 else { return false }
            let keep = playhead
            selection = id; extra.removeAll()
            playhead = at
            split()
            playhead = keep
            dead.insert(id)
            return true
        case "dup":
            guard let id = op.clip, clip(id) != nil else { return false }
            selection = id; extra.removeAll()
            duplicate()
            return true
        case "reverse":
            guard let id = op.clip, clip(id) != nil else { return false }
            selection = id; extra.removeAll()
            setReversed((op.data["on"] as? Bool) != false)
            return true
        case "transition":
            if op.clip == nil { return aiTransitionSet(op) }
            guard let id = op.clip, clip(id) != nil, let tr = Self.aiTransitionKind(op.data["type"]) ?? Self.aiTransitionKind("dissolve") else { return false }
            selection = id; extra.removeAll()
            setTransition(tr)
            if tr != .none, let d = ai2Num(op.data["dur"]) { setTransitionDur(min(3, max(0.1, d))) }
            return true
        case "reframe":
            return aiReframe(format: (op.data["format"] as? String) ?? "", focus: op.data["focus"] as? String)
        case "assemble":
            return aiAssemble(op)
        case "kenburns":
            return aiKenBurns(kind: op.data["kind"] as? String, amount: ai2Num(op.data["amount"]))
        case "collage":
            return aiCollage()
        case "lock":
            guard let t = op.data["track"] as? String, let i = aiTrackIndex(t) else { return false }
            setTrackLock(i, (op.data["on"] as? Bool) != false)
            return true
        case "prop":
            guard let id = op.clip, clip(id) != nil, let n = op.data["name"] as? String else { return false }
            let v = op.data["value"]
            if let p = aiNumProps.first(where: { $0.name == n }), let x = ai2Num(v) {
                if n == "speed", (clip(id)?.linkID != nil) { return false }
                editClip(id) { m in p.set(&m, min(p.hi, max(p.lo, x))) }
                return true
            }
            if let p = aiBoolProps.first(where: { $0.name == n }), let b = v as? Bool {
                editClip(id) { m in p.set(&m, b) }
                return true
            }
            if let s = v as? String, !s.isEmpty {
                switch n {
                case "text": editClip(id) { $0.text = s }
                case "textColor": editClip(id) { $0.textColor = s }
                case "fontName": editClip(id) { $0.fontName = s }
                default: return false
                }
                return true
            }
            return false
        case "tpl":
            guard let id = op.clip, let c = clip(id), let tid = op.data["template"] as? String, let tpl = MTitleTemplates.byID[tid],
                  let text = op.data["text"] as? String, !text.isEmpty else { return false }
            let sub = (op.data["sub"] as? String).flatMap { $0.isEmpty ? nil : $0 }
            let at = ai2Num(op.data["at"]) ?? (c.start + 0.3)
            let before = project.clips.count
            addTitleTemplate(tpl, at: max(0, at), track: nil, text: text, sub: sub)
            return project.clips.count > before
        default:
            return false
        }
    }
}
