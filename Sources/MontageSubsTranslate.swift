import Cocoa

/// Субтитры одним действием: язык речи в клипе и язык субтитров → распознавание, перевод, разбивка по смыслу и готовые титры на столе
extension MontageModel {
    private static let subLangs: [(name: String, locale: String)] = [
        ("Русский", "ru-RU"), ("English", "en-US"), ("Deutsch", "de-DE"), ("Français", "fr-FR"),
        ("Español", "es-ES"), ("Italiano", "it-IT"), ("Українська", "uk-UA"), ("Polski", "pl-PL"),
        ("Türkçe", "tr-TR"), ("中文", "zh-CN"), ("日本語", "ja-JP"), ("한국어", "ko-KR")
    ]

    func aiSubtitlesInLanguage() {
        guard let c = selected, c.kind == .video || c.kind == .audio else { message = T("Выберите клип с речью"); return }
        if AIAssistant.needSetup() { return }
        let langs = Self.subLangs
        let al = NSAlert()
        al.messageText = T("Субтитры на другом языке")
        al.informativeText = T("Речь выбранного клипа будет распознана, переведена и разбита по смыслу; субтитры сразу лягут на стол. Вернуть как было можно через ⌘Z.")
        let box = NSView(frame: NSRect(x: 0, y: 0, width: 280, height: 62))
        let l1 = NSTextField(labelWithString: T("Язык речи в видео"))
        l1.frame = NSRect(x: 0, y: 38, width: 130, height: 20)
        let from = NSPopUpButton(frame: NSRect(x: 135, y: 34, width: 145, height: 26), pullsDown: false)
        let l2 = NSTextField(labelWithString: T("Язык субтитров"))
        l2.frame = NSRect(x: 0, y: 6, width: 130, height: 20)
        let to = NSPopUpButton(frame: NSRect(x: 135, y: 2, width: 145, height: 26), pullsDown: false)
        for l in langs { from.addItem(withTitle: l.name); to.addItem(withTitle: l.name) }
        let cur = AICfg.speechLocale
        from.selectItem(at: langs.firstIndex { $0.locale == cur } ?? langs.firstIndex { cur.hasPrefix(String($0.locale.prefix(2))) } ?? 0)
        let en = langs.firstIndex { $0.locale == "en-US" } ?? 0
        to.selectItem(at: from.indexOfSelectedItem == en ? 0 : en)
        for v in [l1, from, l2, to] as [NSView] { box.addSubview(v) }
        al.accessoryView = box
        al.addButton(withTitle: T("Сделать субтитры"))
        al.addButton(withTitle: T("Отмена"))
        guard al.runModal() == .alertFirstButtonReturn else { return }
        let src = langs[max(0, from.indexOfSelectedItem)], dst = langs[max(0, to.indexOfSelectedItem)]
        // в фоне: распознавание, перевод и разбивка — ход и отмена слева внизу, окно не закрывается
        guard !bgBusy(clip: c.id) else { message = T("Для этого клипа уже идёт работа — ход слева внизу"); return }
        let task = startBg(Tf("Субтитры на языке %@: %@", dst.name, c.name), clip: c.id)
        task.detail = T("распознаю речь")
        aiTranscribe(c, locale: src.locale, bg: task, done: { [weak self] words in
            guard let self = self else { return }
            guard !words.isEmpty else { self.finishBg(task); return }
            self.aiTranslateAndSplit(MSubs.group(words), from: src.name, to: dst.name, task: task)
        }, failed: { [weak self] in self?.finishBg(task) })
    }

    /// Делит текст на ровные строки не длиннее width по границам слов; предлог, союз и частица не остаются в конце строки
    static func wrapLines(_ text: String, width: Int) -> [String] {
        let words = text.split(separator: " ").map(String.init)
        let n = max(1, Int((Double(text.count) / Double(width)).rounded(.up)))
        guard n > 1, words.count > 1 else { return [text] }
        let target = Double(text.count) / Double(n)
        let weak: Set<String> = ["в", "на", "с", "к", "у", "о", "и", "а", "но", "по", "за", "из", "от", "до", "не", "что", "как", "для", "the", "a", "an", "of", "to", "in", "on", "and"]
        var lines: [String] = [], cur = ""
        for (k, w) in words.enumerated() {
            let cand = cur.isEmpty ? w : cur + " " + w
            let last = k == words.count - 1
            if !cur.isEmpty, Double(cand.count) > target * 1.15 || cand.count > width, lines.count < n - 1 {
                var carry: String? = nil
                if let lw = cur.split(separator: " ").last, cur.contains(" "), weak.contains(lw.lowercased()) {
                    carry = String(lw); cur = String(cur.dropLast(lw.count + 1))
                }
                lines.append(cur); cur = (carry.map { $0 + " " } ?? "") + w
            } else { cur = cand }
            if last { lines.append(cur) }
        }
        return lines.filter { !$0.isEmpty }
    }

    static func hasMixedScript(_ s: String) -> Bool {
        s.split(whereSeparator: { !$0.isLetter }).contains { w in
            var cyr = false, lat = false
            for u in w.unicodeScalars {
                if (0x0400...0x04FF).contains(u.value) { cyr = true } else if (0x41...0x7A).contains(u.value) { lat = true }
            }
            return cyr && lat
        }
    }

    private static func norm(_ s: String) -> String {
        s.lowercased().components(separatedBy: CharacterSet.alphanumerics.inverted).filter { !$0.isEmpty }.joined(separator: " ")
    }

    /// Переводит реплики пачками и сразу делит перевод на короткие строки по смыслу; время строки — доля времени реплики по числу знаков
    private func aiTranslateAndSplit(_ cues: [MSubs.Cue], from: String, to language: String, task: MBgTask) {
        let same = from == language
        var system = "Ты переводчик и редактор субтитров. Тебе дают JSON {\"items\":[{\"i\":номер,\"t\":\"текст реплики на языке \(from)\"}]}. "
        system += same ? "Язык не меняй. " : "Переведи каждую реплику на язык: \(language); перевод естественный, имена и названия сохраняй. "
        system += "Раздели результат на строки субтитров по смыслу: каждая строка не длиннее 42 знаков, законченная мысль или её часть, не отрывай предлог, союз и частицу от следующего слова, не рви устойчивые сочетания. Короткую реплику оставь одной строкой. Не меняй номера. Верни ТОЛЬКО JSON вида {\"items\":[{\"i\":номер,\"t\":[\"строка\",\"строка\"]}]} с теми же номерами."
        // локальная модель: окно небольшое (16 тысяч токенов, а у запущенного отдельно Ollama бывает и 4 тысячи), а в режиме JSON
        // она иногда «досыпает» пробелы до самого предела ответа — поэтому пачки мельче и предел ответа по размеру пачки
        let local = AIClient.isLocal
        // локальная модель (по журналу запросов) двойную задачу «перевести и разбить на строки» не тянет: возвращала английский с номерами,
        // путала поля и уходила в китайский. Ей — только перевод, по одной строке на реплику; на строки по 42 знака текст делит сама программа
        if local && !same {
            system = "Ты переводчик субтитров. Переводи с языка \(from) на язык \(language). Пиши ТОЛЬКО на языке \(language): никаких иероглифов, никакого другого языка, без пояснений и без номеров в тексте. Имена и названия сохраняй. Реплики — обрывки живой речи: переводи каждую по смыслу, но не склеивай и не добавляй лишнего. Тебе дают JSON {\"items\":[{\"i\":номер,\"t\":\"реплика\"}]}. Верни ТОЛЬКО JSON вида {\"items\":[{\"i\":номер,\"t\":\"перевод\"}]} — столько же элементов, с теми же номерами."
        }
        let size = local ? 8 : 30
        var lastError: String?
        var failsInRow = 0
        let batches = stride(from: 0, to: cues.count, by: size).map { Array($0..<min($0 + size, cues.count)) }
        var parts: [Int: [String]] = [:]

        var missed = 0

        func finish() {
            finishBg(task)
            guard !parts.isEmpty else { message = T("Помощник не вернул текст"); return }
            var out: [MSubs.Cue] = []
            for (i, c) in cues.enumerated() {
                let lines = (parts[i] ?? []).map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
                if lines.isEmpty { out.append(c); continue }
                let total = Double(max(lines.reduce(0) { $0 + $1.count }, 1))
                let span = max(c.end - c.start, 0.4)
                var t = c.start
                for l in lines {
                    let d = span * Double(l.count) / total
                    out.append(MSubs.Cue(text: l, start: t, end: t + d))
                    t += d
                }
            }
            placeSubtitles(out)
            if missed > 0 {
                message = String(format: T("Не удалось перевести реплик: %d. Они остались на исходном языке."), missed) + (lastError.map { " (" + $0 + ")" } ?? "")
            }
        }

        func step(_ k: Int) {
            if task.cancelled { finishBg(task); return }
            if k >= batches.count { finish(); return }
            task.detail = (same ? T("разбиваю по смыслу") : T("перевожу")) + " · " + String(format: T("часть %d из %d"), k + 1, batches.count)
            task.progress = Double(k) / Double(batches.count)
            send(batches[k], attempt: 0) { step(k + 1) }
        }

        /// Отправляет пачку; реплики, которые помощник не вернул, запрашивает ещё раз, иначе они остались бы на исходном языке
        func send(_ idx: [Int], attempt: Int, next: @escaping () -> Void) {
            // номера в пачке — с 1 по порядку: локальная модель на второй пачке (номера 30, 31…) часто начинала счёт заново,
            // и такие ответы отбрасывались — реплики оставались непереведёнными
            let items: [[String: Any]] = idx.enumerated().map { ["i": $0.offset + 1, "t": cues[$0.element].text] }
            let payload: [String: Any] = (same || local) ? ["items": items] : ["from": from, "to": language, "items": items]
            let maxTok = local ? min(4000, 400 + idx.count * 160) : 8000
            // просьба повторяется и в самом сообщении: маленькая локальная модель иначе нередко возвращает реплики без перевода
            let user = (same ? "" : "Переведи с языка \(from) на язык \(language).\n") + AIClient.jsonString(payload)
            AIClient.chat(system: system, user: user, json: true, maxTokens: maxTok) { [weak self] r in
                guard let self = self else { return }
                if task.cancelled { self.finishBg(task); return }
                switch r {
                case .failure(let e):
                    // пачка не прошла (например, не влезла в окно модели): делим пополам и пробуем ещё; одну реплику — пропускаем
                    lastError = e.text
                    failsInRow += 1
                    if failsInRow >= 4 {          // модель не отвечает совсем (сервер не запущен, ждали до упора) — дальше не мучаем
                        self.finishBg(task)
                        self.message = e.text
                        return
                    }
                    if idx.count > 1 {
                        let h = idx.count / 2
                        send(Array(idx[..<h]), attempt: attempt) { send(Array(idx[h...]), attempt: attempt, next: next) }
                    } else {
                        missed += 1
                        next()
                    }
                case .success(let s):
                    failsInRow = 0
                    // локальная модель сливает обрывки фраз и возвращает меньше реплик, чем получила: по номерам такой ответ ложится на соседние
                    // реплики со сдвигом — не принимаем, пачка делится пополам (одна реплика всегда возвращается одна)
                    if local, idx.count > 1, let n = (AIClient.parseJSON(s)?["items"] as? [[String: Any]])?.count, n != idx.count {
                        let h = idx.count / 2
                        send(Array(idx[..<h]), attempt: attempt) { send(Array(idx[h...]), attempt: attempt, next: next) }
                        return
                    }
                    if let arr = AIClient.parseJSON(s)?["items"] as? [[String: Any]] {
                        let nums = arr.map { aiNum($0["i"]).map { Int($0) } }
                        // номера не те (или их нет), но реплик ровно столько, сколько отправили, — берём по порядку
                        let byOrder = arr.count == idx.count && !nums.allSatisfy { n in n.map { $0 >= 1 && $0 <= idx.count } ?? false }
                        for (k, it) in arr.enumerated() {
                            let pos = byOrder ? k : ((nums[k] ?? 0) - 1)
                            guard pos >= 0, pos < idx.count else { continue }
                            let i = idx[pos]
                            var got: [String]? = nil
                            if let a = it["t"] as? [String] { got = a } else if let t = it["t"] as? String { got = [t] }
                            // «1. текст» и «1 текст» → «текст»; строка из одних цифр — не перевод
                            got = got?.map { $0.replacingOccurrences(of: #"^\s*\d+[\.\):]?\s+"#, with: "", options: .regularExpression) }.filter { !$0.trimmingCharacters(in: CharacterSet.decimalDigits.union(.whitespaces)).isEmpty }
                            if got?.isEmpty == true { got = nil }
                            // иероглифы в переводе на язык без иероглифов — модель сбилась: реплика запрашивается ещё раз
                            if let g = got, !["中文", "日本語", "한국어"].contains(language), g.joined().unicodeScalars.contains(where: { (0x3040...0x30FF).contains($0.value) || (0x3400...0x9FFF).contains($0.value) || (0xAC00...0xD7AF).contains($0.value) }) { got = nil }
                            // слово из русских и латинских букв вперемешку («фixture») — модель сбилась: реплика запрашивается ещё раз
                            if let g = got, !["中文", "日本語", "한국어"].contains(language), Self.hasMixedScript(g.joined(separator: " ")) { got = nil }
                            // один элемент — делим длинную строку на строки по 42 знака сами, по границам слов
                            if let g = got, g.count == 1, local || same == false, g[0].count > 42 { got = Self.wrapLines(g[0], width: 42) }
                            // перевод, совпавший с исходной репликой слово в слово, — это не перевод: реплика запрашивается ещё раз
                            if let g = got, !same, Self.norm(g.joined(separator: " ")) == Self.norm(cues[i].text), cues[i].text.count > 3 { got = nil }
                            if let g = got { parts[i] = g }
                        }
                    }
                    let left = idx.filter { parts[$0] == nil }
                    if !left.isEmpty, attempt < 1 { send(left, attempt: attempt + 1, next: next); return }
                    if left.count > 1 {
                        // и повтор не помог — оставшиеся по половинкам, вплоть до одной реплики
                        let h = left.count / 2
                        send(Array(left[..<h]), attempt: attempt) { send(Array(left[h...]), attempt: attempt, next: next) }
                        return
                    }
                    missed += left.count
                    next()
                }
            }
        }
        step(0)
    }
}
