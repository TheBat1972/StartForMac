import Cocoa

/// Помощник, который работает с закладками файлов и кадрами: поиск по описанию, перебивки, выбор дубля, проверка перед экспортом, сводка по проекту
extension MontageModel {

    // MARK: общее

    private func aiPrompt(_ title: String, _ info: String, placeholder: String, button: String) -> String? {
        let al = NSAlert()
        al.messageText = title
        al.informativeText = info
        let f = NSTextField(frame: NSRect(x: 0, y: 0, width: 340, height: 24))
        f.placeholderString = placeholder
        al.accessoryView = f
        al.addButton(withTitle: button)
        al.addButton(withTitle: T("Отмена"))
        al.window.initialFirstResponder = f
        guard al.runModal() == .alertFirstButtonReturn else { return nil }
        let s = f.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        return s.isEmpty ? nil : s
    }

    /// Все закладки файлов библиотеки (до 500), кроме файла `path`
    private func aiAllMarks(excluding path: String? = nil) -> [(media: MMedia, mark: MMark)] {
        var out: [(media: MMedia, mark: MMark)] = []
        for m in project.media where m.path != path && m.hasVideo && !m.isImage {
            for k in m.marks ?? [] { out.append((m, k)) }
        }
        return Array(out.prefix(500))
    }

    private func aiMarkList(_ all: [(media: MMedia, mark: MMark)]) -> String {
        all.enumerated().map { "\($0.offset + 1)|\($0.element.media.name)|\(aiClock($0.element.mark.time))|\(String($0.element.mark.text.prefix(120)))" }
            .joined(separator: "\n")
    }

    /// Кусок видеофайла как клип на свободной видеодорожке; возвращает длину или nil, если места нет
    @discardableResult
    func aiPlacePiece(_ m: MMedia, from: Double, length: Double, at t0: Double, mute: Bool) -> Double? {
        guard m.hasVideo, !m.isImage, m.duration > 0.5 else { return nil }
        let a = min(max(0, from), max(0, m.duration - 0.5))
        let len = min(length, m.duration - a)
        guard len >= 0.5 else { return nil }
        let tr = freeTrack(true, at: t0, length: len)
        guard !trackLocked(tr), !project.clips.contains(where: { $0.track == tr && $0.start < t0 + len - 0.01 && $0.end > t0 + 0.01 }) else { return nil }
        var c = MClip(kind: .video, track: tr)
        c.path = m.path; c.name = m.name; c.hdr = m.hdr; c.hdrPQ = m.hdrPQ
        c.srcDuration = m.duration
        c.inPoint = a; c.outPoint = a + len
        c.hasAudio = m.hasAudio
        c.muted = mute
        c.start = t0
        project.clips.append(c)
        return len
    }

    // MARK: 1. поиск по описанию

    func aiFindByDescription() {
        if AIAssistant.needSetup() { return }
        let all = aiAllMarks()
        guard !all.isEmpty else {
            message = T("В библиотеке нет закладок файлов. Сначала выполните «Разметка» → «Разметить кадры: кто и где…».")
            return
        }
        guard let q = aiPrompt(T("Найти по описанию"), T("Помощник найдёт места в файлах библиотеки по закладкам файлов."),
                               placeholder: T("например: человек в красной куртке у моря"), button: T("Искать")) else { return }
        let system = """
        Ты помощник монтажёра. Тебе дают запрос и список закладок видеофайлов в строках «номер|файл|время|описание». \
        Выбери закладки, которые по смыслу подходят под запрос, лучшие первыми, не больше 30. Если подходящих нет, верни пустой список. \
        Верни ТОЛЬКО JSON вида {"hits":[номер,номер]}.
        """
        aiAsk(system: system, user: "Запрос: \(q)\n\nЗакладки:\n" + aiMarkList(all), busy: T("Ищу по описанию…"), maxTokens: 1500) { [weak self] obj in
            guard let self = self else { return }
            var hits: [Int] = []
            for v in (obj["hits"] as? [Any]) ?? [] {
                if let n = aiNum(v).map({ Int($0) }), n >= 1, n <= all.count, !hits.contains(n - 1) { hits.append(n - 1) }
            }
            guard !hits.isEmpty else { self.message = T("Ничего подходящего не найдено"); return }
            self.aiShowHits(hits.prefix(30).map { all[$0] })
        }
    }

    private func aiShowHits(_ hits: [(media: MMedia, mark: MMark)]) {
        let al = NSAlert()
        al.messageText = String(format: T("Найдено: %d"), hits.count)
        var lines = hits.prefix(14).map { "• \($0.media.name) · \(aiClock($0.mark.time)) — \($0.mark.text)" }
        if hits.count > 14 { lines.append(String(format: T("…и ещё %d"), hits.count - 14)) }
        al.informativeText = lines.joined(separator: "\n")
        al.addButton(withTitle: T("Положить на стол подряд"))
        al.addButton(withTitle: T("Закладки на столе"))
        al.addButton(withTitle: T("Закрыть"))
        let r = al.runModal()
        if r == .alertFirstButtonReturn {
            checkpoint()
            var t = project.clips.map { $0.end }.max() ?? 0
            var n = 0
            for h in hits {
                if let l = aiPlacePiece(h.media, from: h.mark.time - 0.5, length: 4, at: t, mute: false) { t += l; n += 1 }
            }
            if n == 0 { dropCheckpoint(); message = T("Не удалось положить на стол: нет свободной дорожки") }
            else { message = String(format: T("Положено кусков: %d"), n) }
        } else if r == .alertSecondButtonReturn {
            var n = 0
            for h in hits {
                for c in project.clips where c.path == h.media.path && h.mark.time >= c.inPoint - 0.01 && h.mark.time <= c.outPoint + 0.01 {
                    addTimelineMark(at: c.start + (h.mark.time - c.inPoint) / c.speed, text: h.mark.text, color: 7)   // коричневый
                    n += 1
                }
            }
            message = n > 0 ? String(format: T("Закладок на столе: %d"), n) : T("Этих мест нет на столе: найденное лежит только в библиотеке")
        }
    }

    // MARK: 2. перебивки

    func aiBroll() {
        if AIAssistant.needSetup() { return }
        guard let c = selected, c.kind == .video || c.kind == .audio, !c.path.isEmpty else { message = T("Выберите клип с речью"); return }
        let cands = aiAllMarks(excluding: c.path)
        guard !cands.isEmpty else {
            message = T("В библиотеке нет закладок других файлов. Сначала разметьте их: «Разметка» → «Разметить кадры: кто и где…».")
            return
        }
        guard aiLanguageDialog(T("Подобрать перебивки"), info: T("Укажите язык речи в клипе."), button: T("Продолжить")) != nil else { return }
        aiTranscribe(c) { [weak self] words in
            guard let self = self else { return }
            let cues = Array(MSubs.group(words).prefix(80))
            guard !cues.isEmpty else { return }
            let system = """
            Ты монтажёр. Дана речь основного клипа в строках «номер|от–до|текст» (секунды стола) и список закладок других файлов в строках «номер|файл|время|описание». \
            Выбери до 8 мест, где на реплику стоит положить перебивку (картинка из другого файла поверх речи), и для каждого — закладку, которая по смыслу подходит к тому, о чём говорят. \
            Не ставь перебивки подряд и на самые короткие реплики; не повторяй одну закладку. Длина перебивки len от 1,5 до 5 секунд. \
            Верни ТОЛЬКО JSON вида {"items":[{"cue":номер реплики,"mark":номер закладки,"len":3}]}.
            """
            let speech = cues.enumerated().map { "\($0.offset + 1)|\(aiClock($0.element.start))–\(aiClock($0.element.end))|\($0.element.text)" }.joined(separator: "\n")
            self.aiAsk(system: system, user: "Речь:\n\(speech)\n\nЗакладки:\n" + self.aiMarkList(cands), busy: T("Подбираю перебивки…"), maxTokens: 2000) { [weak self] obj in
                guard let self = self else { return }
                var plan: [(cue: MSubs.Cue, cand: (media: MMedia, mark: MMark), len: Double)] = []
                var usedMarks = Set<Int>()
                for it in (obj["items"] as? [[String: Any]]) ?? [] {
                    guard let ci = aiNum(it["cue"]).map({ Int($0) }), let mi = aiNum(it["mark"]).map({ Int($0) }),
                          ci >= 1, ci <= cues.count, mi >= 1, mi <= cands.count, !usedMarks.contains(mi) else { continue }
                    usedMarks.insert(mi)
                    plan.append((cues[ci - 1], cands[mi - 1], min(5, max(1.5, aiNum(it["len"]) ?? 3))))
                }
                guard !plan.isEmpty else { self.message = T("Помощник не подобрал перебивки"); return }
                plan.sort { $0.cue.start < $1.cue.start }
                let al = NSAlert()
                al.messageText = String(format: T("Перебивок: %d"), plan.count)
                al.informativeText = plan.map { "• \(aiClock($0.cue.start)) «\(String($0.cue.text.prefix(40)))» → \($0.cand.media.name) · \($0.cand.mark.text)" }.joined(separator: "\n")
                    + "\n\n" + T("Перебивки встанут на свободные видеодорожки без звука; их можно двигать и удалять как любые клипы.")
                al.addButton(withTitle: T("Положить"))
                al.addButton(withTitle: T("Отмена"))
                guard al.runModal() == .alertFirstButtonReturn else { return }
                self.checkpoint()
                var n = 0
                for p in plan where self.aiPlacePiece(p.cand.media, from: p.cand.mark.time - 0.3, length: p.len, at: p.cue.start, mute: true) != nil { n += 1 }
                if n == 0 { self.dropCheckpoint(); self.message = T("Не удалось положить: нет свободных дорожек") }
                else { self.message = String(format: T("Перебивок положено: %d"), n) }
            }
        }
    }

    // MARK: 3. лучший дубль

    func aiPickTake() {
        if AIAssistant.needSetup() { return }
        let list = Array(selectedClips.filter { ($0.kind == .video || $0.kind == .audio) && !$0.path.isEmpty }.sorted { $0.start < $1.start }.prefix(8))
        guard list.count >= 2 else { message = T("Выберите два клипа или больше: дубли одной сцены"); return }
        guard aiLanguageDialog(T("Выбор дубля"), info: T("Укажите язык речи в клипах."), button: T("Продолжить")) != nil else { return }
        var speech: [UUID: String] = [:]

        func send(_ frames: [Data], _ counts: [Int]) {
            var tags: [String: UUID] = [:]
            var desc: [[String: Any]] = []
            for (n, c) in list.enumerated() {
                let tag = "c\(n + 1)"
                tags[tag] = c.id
                var d: [String: Any] = ["id": tag, "name": String(c.name.prefix(60)), "length": aiRound1(c.duration)]
                if let s = speech[c.id] { d["speech"] = s }
                if !frames.isEmpty { d["frames"] = counts[n] }
                desc.append(d)
            }
            let system = """
            Ты монтажёр. Перед тобой дубли одной сцены. Выбери лучший: речь чистая, без запинок, лишних слов и повторов, мысль законченная; \
            \(frames.isEmpty ? "" : "кадр резкий и хорошо освещён, глаза открыты, нет случайных предметов; ")Для каждого из остальных коротко (до 12 слов) скажи, чем он хуже. \
            Верни ТОЛЬКО JSON вида {"best":"c2","why":"почему лучший","notes":[{"clip":"c1","note":"чем хуже"}]}.\(frames.isEmpty ? "" : " К запросу приложены кадры клипов по порядку (сколько у каждого — поле frames).")
            """
            aiAsk(system: system, user: AIClient.jsonString(["clips": desc]), busy: T("Сравниваю дубли…"), maxTokens: 2000, images: frames) { [weak self] obj in
                guard let self = self else { return }
                guard let b = obj["best"] as? String, let bestID = tags[b] else { self.message = T("Помощник не выбрал дубль"); return }
                var lines: [String] = []
                let bi = list.firstIndex { $0.id == bestID } ?? 0
                lines.append(String(format: T("Лучший: %@"), list[bi].name) + ((obj["why"] as? String).map { " — " + $0 } ?? ""))
                for n in (obj["notes"] as? [[String: Any]]) ?? [] {
                    if let t = n["clip"] as? String, let id = tags[t], id != bestID, let c = list.first(where: { $0.id == id }), let note = n["note"] as? String {
                        lines.append("• \(c.name): \(note)")
                    }
                }
                let al = NSAlert()
                al.messageText = T("Выбор дубля")
                al.informativeText = lines.joined(separator: "\n")
                al.addButton(withTitle: T("Остальные выключить"))
                al.addButton(withTitle: T("Закрыть"))
                guard al.runModal() == .alertFirstButtonReturn else { return }
                self.checkpoint()
                for c in list where c.id != bestID { self.editClip(c.id) { $0.off = true } }
                self.selection = bestID
                self.message = String(format: T("Выключено дублей: %d"), list.count - 1)
            }
        }

        func ask() {
            guard AICfg.canSee else { send([], []); return }
            busyText = T("Смотрю кадры…"); busyCancellable = true
            let tok = busyEpoch
            let infos = list.map { (path: $0.path, a: $0.inPoint, b: $0.outPoint, video: $0.kind == .video) }
            DispatchQueue.global(qos: .userInitiated).async { [weak self] in
                var frames: [Data] = []
                var counts: [Int] = []
                for i in infos {
                    guard i.video else { counts.append(0); continue }
                    let f = AIFrames.extract(path: i.path, times: AIFrames.evenTimes(from: i.a, to: i.b, count: 2))
                    frames += f
                    counts.append(f.count)
                }
                DispatchQueue.main.async {
                    guard let self = self, tok == self.busyEpoch else { return }
                    self.busyText = nil
                    send(frames, counts)
                }
            }
        }

        func gather(_ i: Int) {
            if i >= list.count { ask(); return }
            let c = list[i]
            guard (c.kind == .video && c.hasAudio) || c.kind == .audio, c.duration <= 600 else { gather(i + 1); return }
            aiTranscribe(c, quiet: true, done: { [weak self] words in
                guard let self = self else { return }
                speech[c.id] = String(self.aiTranscriptText(words).prefix(1200))
                gather(i + 1)
            }, failed: { gather(i + 1) })
        }
        gather(0)
    }

    // MARK: 4. проверка кадров (входит в «Проверить проект»)

    /// Смотрит выборку кадров стола и возвращает замечания (момент стола, текст) и число проверенных кадров.
    /// Вызывающий проверяет, что помощник настроен и видит картинки
    func aiFrameCheck(done: @escaping ([(at: Double, text: String)], Int) -> Void) {
        let vis = project.clips.filter { ($0.kind == .video || $0.kind == .image) && $0.off != true && !$0.path.isEmpty }.sorted { $0.start < $1.start }
        guard !vis.isEmpty else { done([], 0); return }
        var samples: [(path: String, src: Double, table: Double, name: String)] = []
        for c in vis {
            let n = c.kind == .image ? 1 : min(3, max(1, Int(c.duration / 10)))
            let ts = c.kind == .image ? [0.0] : AIFrames.evenTimes(from: c.inPoint, to: c.outPoint, count: n)
            for t in ts { samples.append((c.path, t, c.kind == .image ? c.start : c.start + (t - c.inPoint) / c.speed, c.name)) }
        }
        if samples.count > 24 {
            let k = Double(samples.count) / 24
            samples = (0..<24).map { samples[min(samples.count - 1, Int(Double($0) * k))] }
        }
        let batches = stride(from: 0, to: samples.count, by: 8).map { Array(samples[$0..<min($0 + 8, samples.count)]) }
        var found: [(at: Double, text: String)] = []

        func finish() {
            found.sort { $0.at < $1.at }
            done(found, samples.count)
        }

        func step(_ k: Int) {
            if k >= batches.count { finish(); return }
            busyText = T("Проверяю кадры…"); busyCancellable = true
            busyProgress = Double(k) / Double(batches.count)
            let tok = busyEpoch
            let batch = batches[k]
            DispatchQueue.global(qos: .userInitiated).async { [weak self] in
                var frames: [Data] = []
                var used: [(table: Double, name: String)] = []
                for s in batch {
                    if let d = AIFrames.extract(path: s.path, times: [s.src]).first { frames.append(d); used.append((s.table, s.name)) }
                }
                DispatchQueue.main.async {
                    guard let self = self, tok == self.busyEpoch else { return }
                    self.busyText = nil
                    guard !frames.isEmpty else { step(k + 1); return }
                    let system = """
                    Ты проверяешь видео перед выпуском. К запросу приложены кадры по порядку. Для каждого кадра найди технические и смысловые проблемы: слишком тёмный или пересвеченный, \
                    размытый или не в фокусе, чёрный или пустой кадр, заметные артефакты, случайный посторонний предмет или человек, чужой логотип или водяной знак, обрезанная голова, \
                    заметно кривой горизонт, ошибка в тексте на экране. Если проблем нет, кадр не упоминай. Не придирайся к художественным решениям. \
                    Верни ТОЛЬКО JSON вида {"issues":[{"n":номер кадра с единицы,"problem":"коротко, до 10 слов"}]}.
                    """
                    let user = "Кадры по порядку (клип, момент стола в секундах): " + used.enumerated().map { "\($0.offset + 1) — «\(String($0.element.name.prefix(30)))», \(String(format: "%.1f", $0.element.table))" }.joined(separator: "; ")
                    self.aiAsk(system: system, user: user, busy: T("Проверяю кадры…"), maxTokens: 1500, images: frames) { obj in
                        for it in (obj["issues"] as? [[String: Any]]) ?? [] {
                            guard let n = aiNum(it["n"]).map({ Int($0) }), n >= 1, n <= used.count, let p = it["problem"] as? String, !p.isEmpty else { continue }
                            found.append((used[n - 1].table, p))
                        }
                        step(k + 1)
                    }
                }
            }
        }
        step(0)
    }

    // MARK: 10. сводка по проекту

    func aiProjectSummary() {
        if AIAssistant.needSetup() { return }
        let clips = Array(project.clips.sorted { $0.start < $1.start }.prefix(200))
        guard !clips.isEmpty else { message = T("Стол пуст"); return }
        guard let outLang = aiLanguageDialog(T("Сводка по проекту"), info: T("На каком языке написать сводку?"), button: T("Составить"), clip: false, result: true) else { return }
        var rows: [[String: Any]] = []
        for c in clips {
            var d: [String: Any] = ["kind": c.kind.rawValue, "track": MTracks.name(c.track), "from": aiRound1(c.start), "to": aiRound1(c.end)]
            if !c.name.isEmpty { d["name"] = String(c.name.prefix(50)) }
            if c.kind == .title, !c.text.isEmpty { d["text"] = String(c.text.prefix(80)) }
            if c.off == true { d["off"] = true }
            if c.muted { d["muted"] = true }
            if let m = media(path: c.path), let marks = m.marks, !marks.isEmpty { d["notes"] = marks.prefix(4).map { String($0.text.prefix(60)) } }
            rows.append(d)
        }
        let total = project.clips.map { $0.end }.max() ?? 0
        let system = """
        Ты редактор. Дана структура монтажа: клипы с временем на столе (секунды), дорожками, названиями файлов, текстами титров и пометками файлов. \
        Составь сводку проекта: о чём ролик (по названиям, титрам и пометкам; ничего не выдумывай), из каких частей он состоит по времени, чего не хватает \
        (вступление, финальные титры, звук или музыка на отрезках, пустые места), на что обратить внимание. Пиши на языке названий и титров; если их нет — по-русски. \(outLang.isEmpty ? "" : "Весь текст пиши на языке: \(outLang).") \
        Верни ТОЛЬКО JSON вида {"about":"2–4 предложения","parts":[{"at":секунда,"title":"что в этой части"}],"missing":["чего не хватает"],"advice":["совет"]}.
        """
        aiAsk(system: system, user: AIClient.jsonString(["duration": aiRound1(total), "clips": rows]), busy: T("Составляю сводку…"), maxTokens: 2500) { [weak self] obj in
            guard let self = self else { return }
            var parts: [(Double, String)] = []
            for p in (obj["parts"] as? [[String: Any]]) ?? [] {
                if let t = aiNum(p["at"]), let s = p["title"] as? String, !s.isEmpty { parts.append((t, s)) }
            }
            parts.sort { $0.0 < $1.0 }
            var text = (obj["about"] as? String) ?? ""
            if !parts.isEmpty { text += "\n\n" + T("Части") + "\n" + parts.map { "\(aiClock($0.0)) — \($0.1)" }.joined(separator: "\n") }
            let missing = ((obj["missing"] as? [Any]) ?? []).compactMap { $0 as? String }
            if !missing.isEmpty { text += "\n\n" + T("Чего не хватает") + "\n" + missing.map { "• " + $0 }.joined(separator: "\n") }
            let advice = ((obj["advice"] as? [Any]) ?? []).compactMap { $0 as? String }
            if !advice.isEmpty { text += "\n\n" + T("На что обратить внимание") + "\n" + advice.map { "• " + $0 }.joined(separator: "\n") }
            if let note = AISel.summaryNote { text = note + "\n\n" + text; AISel.summaryNote = nil }      // итог разметки из «Разобрать библиотеку»
            guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { self.message = T("Помощник не вернул текст"); return }
            var buttons = [T("Закрыть"), T("Копировать")]
            if !parts.isEmpty { buttons.append(T("Закладки по частям")) }
            let r = self.aiShowText(T("Сводка по проекту"), text, buttons: buttons)
            if r == 1 {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(text, forType: .string)
            } else if r == 2 {
                for p in parts { self.addTimelineMark(at: p.0, text: p.1, color: 8) }   // жёлтый
                self.message = String(format: T("Закладок на столе: %d"), parts.count)
            }
        }
    }
}
