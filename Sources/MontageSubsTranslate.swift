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
        aiTranscribe(c, locale: src.locale) { [weak self] words in
            guard let self = self, !words.isEmpty else { return }
            self.aiTranslateAndSplit(MSubs.group(words), from: src.name, to: dst.name)
        }
    }

    /// Переводит реплики пачками и сразу делит перевод на короткие строки по смыслу; время строки — доля времени реплики по числу знаков
    private func aiTranslateAndSplit(_ cues: [MSubs.Cue], from: String, to language: String) {
        let same = from == language
        var system = "Ты переводчик и редактор субтитров. Тебе дают JSON {\"items\":[{\"i\":номер,\"t\":\"текст реплики на языке \(from)\"}]}. "
        system += same ? "Язык не меняй. " : "Переведи каждую реплику на язык: \(language); перевод естественный, имена и названия сохраняй. "
        system += "Раздели результат на строки субтитров по смыслу: каждая строка не длиннее 42 знаков, законченная мысль или её часть, не отрывай предлог, союз и частицу от следующего слова, не рви устойчивые сочетания. Короткую реплику оставь одной строкой. Не меняй номера. Верни ТОЛЬКО JSON вида {\"items\":[{\"i\":номер,\"t\":[\"строка\",\"строка\"]}]} с теми же номерами."
        let size = 30
        let batches = stride(from: 0, to: cues.count, by: size).map { Array($0..<min($0 + size, cues.count)) }
        var parts: [Int: [String]] = [:]

        var missed = 0

        func finish() {
            busyText = nil
            busyProgress = nil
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
            if missed > 0 { message = String(format: T("Не удалось перевести реплик: %d. Они остались на исходном языке."), missed) }
        }

        func step(_ k: Int) {
            if k >= batches.count { finish(); return }
            busyText = same ? T("Разбиваю субтитры по смыслу…") : T("Перевожу субтитры…"); busyCancellable = true
            busyProgress = Double(k) / Double(batches.count)
            send(batches[k], attempt: 0) { step(k + 1) }
        }

        /// Отправляет пачку; реплики, которые помощник не вернул, запрашивает ещё раз, иначе они остались бы на исходном языке
        func send(_ idx: [Int], attempt: Int, next: @escaping () -> Void) {
            let items: [[String: Any]] = idx.map { ["i": $0, "t": cues[$0].text] }
            let payload: [String: Any] = same ? ["items": items] : ["from": from, "to": language, "items": items]
            let tok = self.busyEpoch
            AIClient.chat(system: system, user: AIClient.jsonString(payload), json: true, maxTokens: 8000) { [weak self] r in
                guard let self = self else { return }
                guard tok == self.busyEpoch else { return }
                switch r {
                case .failure(let e):
                    self.busyText = nil
                    self.busyProgress = nil
                    self.message = e.text
                case .success(let s):
                    if let arr = AIClient.parseJSON(s)?["items"] as? [[String: Any]] {
                        for it in arr {
                            guard let i = aiNum(it["i"]).map({ Int($0) }), idx.contains(i) else { continue }
                            if let a = it["t"] as? [String] { parts[i] = a } else if let t = it["t"] as? String { parts[i] = [t] }
                        }
                    }
                    let left = idx.filter { parts[$0] == nil }
                    if !left.isEmpty, attempt < 1 { send(left, attempt: attempt + 1, next: next); return }
                    missed += left.count
                    next()
                }
            }
        }
        step(0)
    }
}
