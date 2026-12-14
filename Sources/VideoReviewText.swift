import SwiftUI
import AppKit
import AVKit
import AVFoundation
import UniformTypeIdentifiers

// MARK: - «Разборка медиафайлов (ИИ)»: расшифровка, чистка, разделы, протокол, перевод, сохранение в разные форматы
// Дополнение к режиму «Один ролик»: речь распознаётся один раз, дальше с текстом можно работать по отдельности.

struct VRPara: Identifiable {
    let id = UUID()
    var at: Double
    var text: String
}

struct VRSection: Identifiable {
    let id = UUID()
    var at: Double
    var title: String
    var annotation: String
}

struct VRTask: Identifiable {
    let id = UUID()
    var who: String
    var what: String
    var due: String
    var line: String {
        var s = what
        if !who.isEmpty { s = who + " — " + s }
        if !due.isEmpty { s += " (" + due + ")" }
        return s
    }
}

struct VRMinutes {
    var summary = ""
    var decisions: [String] = []
    var tasks: [VRTask] = []
    var questions: [String] = []
    var terms: [String] = []

    var text: String {
        var parts: [String] = []
        if !summary.isEmpty { parts.append(summary) }
        if !decisions.isEmpty { parts.append(T("Решения") + "\n" + decisions.map { "• " + $0 }.joined(separator: "\n")) }
        if !tasks.isEmpty { parts.append(T("Задачи") + "\n" + tasks.map { "• " + $0.line }.joined(separator: "\n")) }
        if !questions.isEmpty { parts.append(T("Открытые вопросы") + "\n" + questions.map { "• " + $0 }.joined(separator: "\n")) }
        if !terms.isEmpty { parts.append(T("Термины") + "\n" + terms.map { "• " + $0 }.joined(separator: "\n")) }
        return parts.joined(separator: "\n\n")
    }
}

enum VRFormat {
    case txt, md, html, rtf, docx, pdf, srt, srtTr, srtBi, vtt, vttTr, json

    var ext: String {
        switch self {
        case .txt: return "txt"
        case .md: return "md"
        case .html: return "html"
        case .rtf: return "rtf"
        case .docx: return "docx"
        case .pdf: return "pdf"
        case .srt, .srtTr, .srtBi: return "srt"
        case .vtt, .vttTr: return "vtt"
        case .json: return "json"
        }
    }
}

enum VRBlock {
    case title(String)
    case h(String)
    case h2(String, Double?)
    case para(String, Double?)
    case note(String)
    case bullets([String])
    case toc([(Double, String)])
}

private func vrNum(_ v: Any?) -> Double? {
    if let d = v as? Double { return d }
    if let i = v as? Int { return Double(i) }
    if let s = v as? String { return Double(s.trimmingCharacters(in: .whitespaces)) }
    return nil
}

private func vrStrings(_ v: Any?) -> [String] {
    ((v as? [Any]) ?? []).compactMap { $0 as? String }.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
}

/// Реплики → абзацы: новый абзац после паузы, при длине больше ~500 знаков или после конца предложения в длинном куске
func vrRawParas(_ cues: [MSubs.Cue]) -> [VRPara] {
    var out: [VRPara] = []
    var cur = ""
    var at = 0.0
    var lastEnd = 0.0
    for c in cues {
        if !cur.isEmpty {
            let ended = ".!?…".contains(cur.last ?? " ")
            if c.start - lastEnd > 1.6 || cur.count > 520 || (ended && cur.count > 320) {
                out.append(VRPara(at: at, text: cur)); cur = ""
            }
        }
        if cur.isEmpty { at = c.start; cur = c.text } else { cur += " " + c.text }
        lastEnd = c.end
    }
    if !cur.isEmpty { out.append(VRPara(at: at, text: cur)) }
    return out
}

// MARK: Работа с текстом: помощник ИИ

extension VRModel {
    var hasContent: Bool { result != nil || !cues.isEmpty || visual != nil }
    var baseName: String { url?.deletingPathExtension().lastPathComponent ?? "transcript" }
    /// Язык, на котором писать результат помощника: выбранный или язык речи
    var outName: String { output.isEmpty ? speechName : output }

    func currentParas() -> [VRPara] { paras.isEmpty ? vrRawParas(cues) : paras }

    // — плеер

    func preparePlayer(_ u: URL) {
        player.pause()
        player.replaceCurrentItem(with: AVPlayerItem(url: u))
        hasVideo = !AVURLAsset(url: u).tracks(withMediaType: .video).isEmpty
        if timeObs == nil {
            timeObs = player.addPeriodicTimeObserver(forInterval: CMTime(seconds: 0.25, preferredTimescale: 600), queue: .main) { [weak self] t in
                self?.tick(t.seconds)
            }
        }
    }

    func tick(_ t: Double) {
        let starts: [Double] = (showClean && !paras.isEmpty && trMode == 0) ? paras.map { $0.at } : cues.map { $0.start }
        guard !starts.isEmpty else { return }
        var lo = 0, hi = starts.count - 1, idx = -1
        while lo <= hi {
            let mid = (lo + hi) / 2
            if starts[mid] <= t + 0.05 { idx = mid; lo = mid + 1 } else { hi = mid - 1 }
        }
        let a = idx >= 0 ? starts[idx] : -1
        if a != activeAt { activeAt = a }
    }

    /// Перейти к месту в записи и играть оттуда
    func jump(_ t: Double, stay: Bool = false) {
        if !stay { tab = 1 }
        player.seek(to: CMTime(seconds: max(0, t), preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero)
        player.play()
    }

    // — общая обвязка запросов

    private func aiStart(_ label: String) -> Int? {
        if aiBusy != nil || busy { return nil }
        if AIAssistant.needSetup() { return nil }
        aiToken += 1
        aiBusy = label
        aiProgress = nil
        aiError = nil
        return aiToken
    }

    private func aiEnd(_ tok: Int) {
        if tok == aiToken { aiBusy = nil; aiProgress = nil }
    }

    func aiCancel() {
        aiToken += 1
        aiBusy = nil
        aiProgress = nil
    }

    /// Расшифровка для запроса: «[секунда] текст»; для слишком длинной записи — nil и сообщение
    private func compactTranscript() -> String? {
        let text = cues.map { String(format: "[%.0f] %@", $0.start, $0.text) }.joined(separator: "\n")
        let limit = AICfg.isLocalMode ? 30000 : 90000
        if text.count > limit {
            aiError = AICfg.isLocalMode ? T("Запись слишком длинная для локальной модели: выберите клип покороче или включите сервис в сети")
                                        : T("Запись слишком длинная: выберите клип покороче")
            return nil
        }
        return text
    }

    private func runJSON(_ label: String, system: String, user: String, maxTokens: Int = 6000, handle: @escaping ([String: Any]) -> Bool) {
        guard let tok = aiStart(label) else { return }
        AIClient.chat(system: system, user: user, json: true, maxTokens: maxTokens) { [weak self] r in
            guard let self = self, tok == self.aiToken else { return }
            switch r {
            case .failure(let e): self.aiError = e.text
            case .success(let s):
                if let o = AIClient.parseJSON(s), handle(o) { } else { self.aiError = T("Не удалось разобрать ответ помощника") }
            }
            self.aiEnd(tok)
        }
    }

    // — чистка

    func cleanText() {
        guard !cues.isEmpty, let tok = aiStart(T("Чищу текст…")) else { return }
        let local = AICfg.isLocalMode
        let cap = local ? 3500 : 9000
        var chunks: [[Int]] = []
        var cur: [Int] = []
        var n = 0
        for (i, c) in cues.enumerated() {
            if n + c.text.count > cap && !cur.isEmpty { chunks.append(cur); cur = []; n = 0 }
            cur.append(i); n += c.text.count + 8
        }
        if !cur.isEmpty { chunks.append(cur) }
        let name = speechName
        let system = """
        Ты редактор расшифровок речи. Тебе дают реплики в строках «номер: текст». Верни ТОЛЬКО JSON вида {"paragraphs":[{"from":номер первой реплики абзаца,"text":"текст абзаца"}]}. \
        Приведи текст в порядок: убери слова-паразиты, запинки и повторы («э-э», «ну», «типа», «как бы», «значит»), расставь знаки препинания и заглавные буквы, исправь очевидные ошибки распознавания, \
        раздели на абзацы по смыслу (по 3–7 предложений). Не пересказывай, не сокращай смысл и ничего не добавляй; сохраняй язык (\(name)), термины, числа и имена. \
        Абзацы идут по порядку и вместе покрывают весь текст; номера в from возрастают.
        """
        var out: [VRPara] = []
        var fallback = 0
        func step(_ k: Int) {
            if tok != aiToken { return }
            if k >= chunks.count {
                if out.isEmpty { aiError = T("Помощник не вернул текст") } else {
                    paras = out
                    showClean = true
                    persist()
                    if fallback > 0 { aiError = String(format: T("Частей текста, оставшихся как есть: %d"), fallback) }
                }
                aiEnd(tok)
                return
            }
            aiProgress = Double(k) / Double(chunks.count)
            let idx = chunks[k]
            let user = idx.map { "\($0): \(cues[$0].text)" }.joined(separator: "\n")
            AIClient.chat(system: system, user: user, json: true, maxTokens: local ? 3000 : 6000) { [weak self] r in
                guard let self = self, tok == self.aiToken else { return }
                var got: [VRPara] = []
                if case .success(let s) = r, let o = AIClient.parseJSON(s), let arr = o["paragraphs"] as? [[String: Any]] {
                    for p in arr {
                        guard let t = (p["text"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !t.isEmpty else { continue }
                        let f = Int(vrNum(p["from"]) ?? Double(idx[0]))
                        let i = min(max(f, idx[0]), idx[idx.count - 1])
                        got.append(VRPara(at: self.cues[i].start, text: t))
                    }
                }
                if got.isEmpty {
                    fallback += 1
                    got = vrRawParas(idx.map { self.cues[$0] })
                }
                out.append(contentsOf: got)
                step(k + 1)
            }
        }
        step(0)
    }

    // — перевод

    func translate(to lang: String) {
        guard !cues.isEmpty, lang != speechName, let tok = aiStart(Tf("Перевожу на язык: %@…", lang)) else { return }
        let local = AICfg.isLocalMode
        let size = local ? 8 : 30
        let src = speechName
        let system = "Ты переводчик субтитров. Переводи с языка \(src) на язык \(lang). Пиши ТОЛЬКО на языке \(lang), без пояснений и без номеров в тексте; имена и названия сохраняй. Реплики — обрывки живой речи: переводи каждую по смыслу, не склеивай и не добавляй лишнего. Тебе дают JSON {\"items\":[{\"i\":номер,\"t\":\"реплика\"}]}. Верни ТОЛЬКО JSON вида {\"items\":[{\"i\":номер,\"t\":\"перевод\"}]} — столько же элементов, с теми же номерами."
        let batches = stride(from: 0, to: cues.count, by: size).map { Array($0..<min($0 + size, cues.count)) }
        var out = cues
        var missed = 0
        func step(_ k: Int) {
            if tok != aiToken { return }
            if k >= batches.count {
                translated = out
                trLang = lang
                trMode = 1
                persist()
                if missed > 0 { aiError = String(format: T("Не удалось перевести реплик: %d. Они остались на исходном языке."), missed) }
                aiEnd(tok)
                return
            }
            aiProgress = Double(k) / Double(batches.count)
            let idx = batches[k]
            let items: [[String: Any]] = idx.enumerated().map { ["i": $0.offset + 1, "t": cues[$0.element].text] }
            guard let d = try? JSONSerialization.data(withJSONObject: ["items": items]), let user = String(data: d, encoding: .utf8) else { step(k + 1); return }
            AIClient.chat(system: system, user: user, json: true, maxTokens: local ? 2500 : 6000) { [weak self] r in
                guard let self = self, tok == self.aiToken else { return }
                var done = 0
                if case .success(let s) = r, let o = AIClient.parseJSON(s), let arr = o["items"] as? [[String: Any]] {
                    for it in arr {
                        guard let n = vrNum(it["i"]).map({ Int($0) }), n >= 1, n <= idx.count,
                              let t = (it["t"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !t.isEmpty else { continue }
                        out[idx[n - 1]].text = t
                        done += 1
                    }
                }
                missed += idx.count - done
                step(k + 1)
            }
        }
        step(0)
    }

    // — разделы с оглавлением и аннотациями

    func makeSections() {
        guard !cues.isEmpty, !busy, aiBusy == nil, let text = compactTranscript() else { return }
        let dur = cues.last?.end ?? 0
        let maxN = dur < 300 ? 5 : dur < 1200 ? 10 : dur < 3600 ? 18 : 30
        let system = """
        Ты редактор. Тебе дают расшифровку речи в строках «[секунда от начала] текст». Раздели её на смысловые разделы для оглавления. \
        Верни ТОЛЬКО JSON вида {"sections":[{"at":секунда,"title":"название раздела до 60 знаков","annotation":"аннотация: 1–2 предложения о том, что в разделе"}]}. \
        Разделов от 3 до \(maxN), по порядку времени, не чаще чем раз в 30 секунд; at — начало фразы из расшифровки; первый раздел начинается с 0. \
        Ничего не выдумывай. Пиши на языке: \(outName).
        """
        let cs = cues
        runJSON(T("Делю на разделы…"), system: system, user: "Расшифровка:\n" + text, maxTokens: 6000) { [weak self] o in
            guard let self = self else { return false }
            var res: [VRSection] = []
            for s in (o["sections"] as? [[String: Any]]) ?? [] {
                guard let t = (s["title"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !t.isEmpty, let a = vrNum(s["at"]) else { continue }
                let snapped = cs.min { abs($0.start - a) < abs($1.start - a) }?.start ?? a
                res.append(VRSection(at: snapped, title: t, annotation: ((s["annotation"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)))
            }
            res.sort { $0.at < $1.at }
            guard !res.isEmpty else { return false }
            res[0].at = 0
            self.sections = res
            self.persist()
            return true
        }
    }

    func sectionText(_ i: Int) -> String {
        guard sections.indices.contains(i) else { return "" }
        let a = sections[i].at
        let b = i + 1 < sections.count ? sections[i + 1].at : Double.greatestFiniteMagnitude
        return currentParas().filter { $0.at >= a - 0.01 && $0.at < b - 0.01 }.map { $0.text }.joined(separator: "\n\n")
    }

    var sectionsTocText: String { sections.map { vrClock($0.at) + " " + $0.title }.joined(separator: "\n") }

    // — протокол и задачи

    func makeMinutes() {
        guard !cues.isEmpty, !busy, aiBusy == nil, let text = compactTranscript() else { return }
        let system = """
        Ты секретарь встречи. Тебе дают расшифровку речи в строках «[секунда от начала] текст». Составь протокол. \
        Верни ТОЛЬКО JSON вида {"summary":"краткое содержание: 2–4 предложения","decisions":["принятое решение"],"tasks":[{"who":"кто отвечает","what":"что сделать","due":"срок"}],\
        "questions":["открытый вопрос"],"terms":["термин — что это значит"]}. \
        Решения и задачи только те, что прозвучали; кто и срок — только если названы, иначе пустая строка. Пустой список — если ничего нет. Ничего не выдумывай. Пиши на языке: \(outName).
        """
        runJSON(T("Составляю протокол…"), system: system, user: "Расшифровка:\n" + text, maxTokens: 5000) { [weak self] o in
            guard let self = self else { return false }
            var m = VRMinutes()
            m.summary = ((o["summary"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            m.decisions = vrStrings(o["decisions"])
            m.questions = vrStrings(o["questions"])
            m.terms = vrStrings(o["terms"])
            for t in (o["tasks"] as? [[String: Any]]) ?? [] {
                let what = ((t["what"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                if what.isEmpty { continue }
                m.tasks.append(VRTask(who: ((t["who"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines), what: what,
                                      due: ((t["due"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)))
            }
            guard !m.text.isEmpty else { return false }
            self.minutes = m
            self.persist()
            return true
        }
    }

    // MARK: Сохранение

    func exportBlocks() -> [VRBlock] {
        var b: [VRBlock] = [.title(baseName)]
        if let r = result {
            b.append(.h(T("Обзор")))
            if !r.title.isEmpty { b.append(.h2(r.title, nil)) }
            if !r.description.isEmpty { b.append(.para(r.description, nil)) }
            if !r.tags.isEmpty { b.append(.note(r.tagsLine)) }
            if !r.chapters.isEmpty { b.append(.h2(T("Главы"), nil)); b.append(.toc(r.chapters.map { ($0.at, $0.title) })) }
            if !r.summary.isEmpty {
                b.append(.h2(T("Пересказ"), nil))
                for p in r.summary.components(separatedBy: "\n\n") where !p.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { b.append(.para(p, nil)) }
                if !r.points.isEmpty { b.append(.bullets(r.points)) }
            }
        }
        b.append(contentsOf: visualBlocks())
        if let m = minutes {
            b.append(.h(T("Протокол")))
            if !m.summary.isEmpty { b.append(.para(m.summary, nil)) }
            if !m.decisions.isEmpty { b.append(.h2(T("Решения"), nil)); b.append(.bullets(m.decisions)) }
            if !m.tasks.isEmpty { b.append(.h2(T("Задачи"), nil)); b.append(.bullets(m.tasks.map { $0.line })) }
            if !m.questions.isEmpty { b.append(.h2(T("Открытые вопросы"), nil)); b.append(.bullets(m.questions)) }
            if !m.terms.isEmpty { b.append(.h2(T("Термины"), nil)); b.append(.bullets(m.terms)) }
        }
        if !sections.isEmpty {
            b.append(.h(T("Оглавление")))
            b.append(.toc(sections.map { ($0.at, $0.title) }))
            for (i, s) in sections.enumerated() {
                b.append(.h2(s.title, s.at))
                if !s.annotation.isEmpty { b.append(.note(s.annotation)) }
                for p in sectionText(i).components(separatedBy: "\n\n") where !p.isEmpty { b.append(.para(p, nil)) }
            }
        } else if !cues.isEmpty {
            b.append(.h(T("Расшифровка")))
            for p in currentParas() { b.append(.para(p.text, p.at)) }
        }
        if !translated.isEmpty {
            b.append(.h(Tf("Перевод: %@", trLang)))
            for p in vrRawParas(translated) { b.append(.para(p.text, p.at)) }
        }
        return b
    }

    private func stamp(_ t: Double?) -> String { (withTimes && t != nil) ? "[" + vrClock(t!) + "] " : "" }

    func plainText(_ blocks: [VRBlock]) -> String {
        var s = ""
        for bl in blocks {
            switch bl {
            case .title(let t): s += t + "\n" + String(repeating: "=", count: min(60, max(3, t.count))) + "\n"
            case .h(let t): s += "\n" + t.uppercased() + "\n"
            case .h2(let t, let at): s += "\n" + stamp(at) + t + "\n"
            case .para(let t, let at): s += stamp(at) + t + "\n\n"
            case .note(let t): s += t + "\n"
            case .bullets(let l): s += l.map { "• " + $0 }.joined(separator: "\n") + "\n"
            case .toc(let l): s += l.map { vrClock($0.0) + "  " + $0.1 }.joined(separator: "\n") + "\n"
            }
        }
        return s.trimmingCharacters(in: .whitespacesAndNewlines) + "\n"
    }

    func exportText() -> String { plainText(exportBlocks()) }

    func markdown(_ blocks: [VRBlock]) -> String {
        var s = ""
        for bl in blocks {
            switch bl {
            case .title(let t): s += "# " + t + "\n\n"
            case .h(let t): s += "## " + t + "\n\n"
            case .h2(let t, let at): s += "### " + (withTimes && at != nil ? "`" + vrClock(at!) + "` " : "") + t + "\n\n"
            case .para(let t, let at): s += (withTimes && at != nil ? "**" + vrClock(at!) + "** " : "") + t + "\n\n"
            case .note(let t): s += "*" + t + "*\n\n"
            case .bullets(let l): s += l.map { "- " + $0 }.joined(separator: "\n") + "\n\n"
            case .toc(let l): s += l.map { "- `" + vrClock($0.0) + "` " + $0.1 }.joined(separator: "\n") + "\n\n"
            }
        }
        return s
    }

    func html(_ blocks: [VRBlock]) -> String {
        func e(_ s: String) -> String {
            s.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;").replacingOccurrences(of: ">", with: "&gt;")
        }
        var body = ""
        for bl in blocks {
            switch bl {
            case .title(let t): body += "<h1>\(e(t))</h1>\n"
            case .h(let t): body += "<h2>\(e(t))</h2>\n"
            case .h2(let t, let at): body += "<h3>" + (withTimes && at != nil ? "<span class=\"t\">\(vrClock(at!))</span> " : "") + e(t) + "</h3>\n"
            case .para(let t, let at): body += "<p>" + (withTimes && at != nil ? "<span class=\"t\">\(vrClock(at!))</span> " : "") + e(t).replacingOccurrences(of: "\n", with: "<br>") + "</p>\n"
            case .note(let t): body += "<p><em>\(e(t))</em></p>\n"
            case .bullets(let l): body += "<ul>" + l.map { "<li>\(e($0))</li>" }.joined() + "</ul>\n"
            case .toc(let l): body += "<ul class=\"toc\">" + l.map { "<li><span class=\"t\">\(vrClock($0.0))</span> \(e($0.1))</li>" }.joined() + "</ul>\n"
            }
        }
        return """
        <!DOCTYPE html>
        <html><head><meta charset="utf-8"><title>\(e(baseName))</title>
        <style>body{font-family:-apple-system,Helvetica,Arial,sans-serif;max-width:760px;margin:40px auto;padding:0 16px;line-height:1.55;color:#222}
        h1{font-size:26px}h2{margin-top:32px;border-bottom:1px solid #ddd;padding-bottom:4px}h3{margin-bottom:4px}
        .t{font-family:Menlo,monospace;font-size:12px;color:#0a6cf0}.toc{list-style:none;padding-left:0}</style></head>
        <body>
        \(body)</body></html>
        """
    }

    func attributed(_ blocks: [VRBlock]) -> NSAttributedString {
        let out = NSMutableAttributedString()
        func add(_ s: String, size: CGFloat, bold: Bool = false, italic: Bool = false, color: NSColor = .black, before: CGFloat = 0, after: CGFloat = 6) {
            let ps = NSMutableParagraphStyle()
            ps.paragraphSpacingBefore = before
            ps.paragraphSpacing = after
            var f = bold ? NSFont.boldSystemFont(ofSize: size) : NSFont.systemFont(ofSize: size)
            if italic { f = NSFontManager.shared.convert(f, toHaveTrait: .italicFontMask) }
            out.append(NSAttributedString(string: s + "\n", attributes: [.font: f, .foregroundColor: color, .paragraphStyle: ps]))
        }
        for bl in blocks {
            switch bl {
            case .title(let t): add(t, size: 24, bold: true, after: 12)
            case .h(let t): add(t, size: 17, bold: true, before: 14, after: 6)
            case .h2(let t, let at): add(stamp(at) + t, size: 14, bold: true, before: 8, after: 3)
            case .para(let t, let at): add(stamp(at) + t, size: 12, after: 8)
            case .note(let t): add(t, size: 12, italic: true, color: .darkGray, after: 6)
            case .bullets(let l): for x in l { add("•  " + x, size: 12, after: 3) }
            case .toc(let l): for x in l { add(vrClock(x.0) + "   " + x.1, size: 12, after: 2) }
            }
        }
        return out
    }

    private func vtt(_ cs: [MSubs.Cue]) -> String {
        "WEBVTT\n\n" + cs.map { MSubs.stamp($0.start).replacingOccurrences(of: ",", with: ".") + " --> " + MSubs.stamp($0.end).replacingOccurrences(of: ",", with: ".") + "\n" + $0.text + "\n" }.joined(separator: "\n")
    }

    private func data(_ f: VRFormat) -> Data? {
        switch f {
        case .txt: return plainText(exportBlocks()).data(using: .utf8)
        case .md: return markdown(exportBlocks()).data(using: .utf8)
        case .html: return html(exportBlocks()).data(using: .utf8)
        case .srt: return MSubs.srt(cues).data(using: .utf8)
        case .srtTr: return MSubs.srt(translated).data(using: .utf8)
        case .srtBi:
            let bi = zip(cues, translated).map { MSubs.Cue(text: $0.text + "\n" + $1.text, start: $0.start, end: $0.end) }
            return MSubs.srt(bi).data(using: .utf8)
        case .vtt: return vtt(cues).data(using: .utf8)
        case .vttTr: return vtt(translated).data(using: .utf8)
        case .rtf, .docx:
            let a = attributed(exportBlocks())
            let type: NSAttributedString.DocumentType = f == .rtf ? .rtf : .officeOpenXML
            return try? a.data(from: NSRange(location: 0, length: a.length), documentAttributes: [.documentType: type])
        case .pdf: return nil     // пишется через печать прямо в файл
        case .json:
            func cuesJSON(_ cs: [MSubs.Cue]) -> [[String: Any]] {
                cs.map { ["start": (($0.start * 1000).rounded() / 1000), "end": (($0.end * 1000).rounded() / 1000), "text": $0.text] }
            }
            var d: [String: Any] = ["file": url?.lastPathComponent ?? "", "language": speech, "cues": cuesJSON(cues)]
            if !paras.isEmpty { d["cleaned"] = paras.map { ["start": $0.at, "text": $0.text] as [String: Any] } }
            if !translated.isEmpty { d["translation"] = ["language": trLang, "cues": cuesJSON(translated)] as [String: Any] }
            if !sections.isEmpty { d["sections"] = sections.map { ["start": $0.at, "title": $0.title, "annotation": $0.annotation] as [String: Any] } }
            if let m = minutes {
                d["minutes"] = ["summary": m.summary, "decisions": m.decisions,
                                "tasks": m.tasks.map { ["who": $0.who, "what": $0.what, "due": $0.due] },
                                "questions": m.questions, "terms": m.terms] as [String: Any]
            }
            if let v = visual {
                d["visual"] = ["scenes": v.scenes.map { ["start": $0.start, "end": $0.end] as [String: Any] },
                               "frames": v.frames.map { ["at": $0.at, "scene": $0.scene, "description": $0.desc, "shot": $0.shot, "place": $0.place,
                                                         "people": $0.people, "peopleNote": $0.peopleNote, "objects": $0.objects, "text": $0.texts,
                                                         "action": $0.action, "score": $0.score] as [String: Any] }] as [String: Any]
            }
            if let r = result {
                d["overview"] = ["title": r.title, "description": r.description, "tags": r.tags, "summary": r.summary, "points": r.points,
                                 "chapters": r.chapters.map { ["start": $0.at, "title": $0.title] as [String: Any] }] as [String: Any]
            }
            return try? JSONSerialization.data(withJSONObject: d, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
        }
    }

    func export(_ f: VRFormat) {
        guard hasContent else { return }
        let sp = NSSavePanel()
        if let t = UTType(filenameExtension: f.ext) { sp.allowedContentTypes = [t] }
        var suffix = ""
        if f == .srtTr || f == .vttTr { suffix = "." + trLang }
        if f == .srtBi { suffix = ".2lang" }
        sp.nameFieldStringValue = baseName + suffix + "." + f.ext
        guard sp.runModal() == .OK, let dst = sp.url else { return }
        if f == .pdf { writePDF(to: dst); return }
        guard let d = data(f) else { error = T("Не удалось сохранить файл"); return }
        do { try d.write(to: dst, options: .atomic) } catch { self.error = error.localizedDescription }
    }

    private func writePDF(to dst: URL) {
        let a = attributed(exportBlocks())
        let w: CGFloat = 483
        let tv = NSTextView(frame: NSRect(x: 0, y: 0, width: w, height: 100))
        tv.isVerticallyResizable = true
        tv.textContainer?.containerSize = NSSize(width: w, height: .greatestFiniteMagnitude)
        tv.textContainer?.widthTracksTextView = true
        tv.textStorage?.setAttributedString(a)
        if let lm = tv.layoutManager, let tc = tv.textContainer {
            lm.ensureLayout(for: tc)
            tv.frame.size.height = max(100, lm.usedRect(for: tc).height + 8)
        }
        let info = NSPrintInfo()
        info.paperSize = NSSize(width: 595, height: 842)
        info.topMargin = 56; info.bottomMargin = 56; info.leftMargin = 56; info.rightMargin = 56
        info.jobDisposition = .save
        info.dictionary()[NSPrintInfo.AttributeKey.jobSavingURL] = dst
        let op = NSPrintOperation(view: tv, printInfo: info)
        op.showsPrintPanel = false
        op.showsProgressPanel = false
        if !op.run() { error = T("Не удалось сохранить файл") }
    }

    func saveMenu() {
        var items: [(String, () -> Void)] = [
            (T("Копировать всё"), { [weak self] in if let s = self { s.copy(s.exportText()) } }),
            ("-", {}),
            (T("Текст (.txt)"), { [weak self] in self?.export(.txt) }),
            (T("Markdown (.md)"), { [weak self] in self?.export(.md) }),
            (T("Документ Word (.docx)"), { [weak self] in self?.export(.docx) }),
            (T("PDF"), { [weak self] in self?.export(.pdf) }),
            (T("RTF"), { [weak self] in self?.export(.rtf) }),
            (T("Веб-страница (.html)"), { [weak self] in self?.export(.html) })
        ]
        if !cues.isEmpty {
            items.append(("-", {}))
            items.append((T("Субтитры SRT"), { [weak self] in self?.export(.srt) }))
            items.append((T("Субтитры VTT"), { [weak self] in self?.export(.vtt) }))
            if !translated.isEmpty {
                items.append((Tf("Субтитры SRT: перевод (%@)", trLang), { [weak self] in self?.export(.srtTr) }))
                items.append((T("Субтитры SRT: два языка"), { [weak self] in self?.export(.srtBi) }))
                items.append((Tf("Субтитры VTT: перевод (%@)", trLang), { [weak self] in self?.export(.vttTr) }))
            }
        }
        items.append(("-", {}))
        items.append((T("Данные (.json)"), { [weak self] in self?.export(.json) }))
        vrPopUp(items)
    }
}

// MARK: Меню под курсором

final class VRMenuTarget: NSObject {
    var action: () -> Void
    init(_ a: @escaping () -> Void) { action = a }
    @objc func fire() { action() }
}

func vrPopUp(_ items: [(String, () -> Void)]) {
    let menu = NSMenu()
    var targets: [VRMenuTarget] = []
    for (title, a) in items {
        if title == "-" { menu.addItem(.separator()); continue }
        let t = VRMenuTarget(a)
        targets.append(t)
        let it = NSMenuItem(title: title, action: #selector(VRMenuTarget.fire), keyEquivalent: "")
        it.target = t
        menu.addItem(it)
    }
    menu.popUp(positioning: nil, at: NSEvent.mouseLocation, in: nil)
    withExtendedLifetime(targets) {}
}

// MARK: Экран

struct VRPlayerView: NSViewRepresentable {
    let player: AVPlayer
    func makeNSView(context: Context) -> AVPlayerView {
        let v = AVPlayerView()
        v.player = player
        v.controlsStyle = .inline
        v.showsFullScreenToggleButton = false
        return v
    }
    func updateNSView(_ v: AVPlayerView, context: Context) {
        if v.player !== player { v.player = player }
    }
}

private func vrCard<V: View>(_ title: String, _ symbol: String, copy: String? = nil, _ m: VRModel, @ViewBuilder _ content: () -> V) -> some View {
    VStack(alignment: .leading, spacing: 8) {
        HStack {
            MZoneTitle(title: title, symbol: symbol)
            Spacer()
            if let c = copy { Button(T("Копировать")) { m.copy(c) }.buttonStyle(.link) }
        }
        content()
    }
    .padding(12)
    .frame(maxWidth: .infinity, alignment: .leading)
    .mZone()
}

private func vrHighlight(_ s: String, _ q: String) -> Text {
    guard !q.isEmpty else { return Text(s) }
    var a = AttributedString(s)
    var from = s.startIndex
    while let r = s.range(of: q, options: [.caseInsensitive, .diacriticInsensitive], range: from..<s.endIndex) {
        if let ar = Range(r, in: a) { a[ar].backgroundColor = Color.yellow.opacity(0.55) }
        from = r.upperBound
    }
    return Text(a)
}

/// Вкладки над результатом (появляются, когда речь распознана) и строка состояния помощника
struct VRTextHeader: View {
    @ObservedObject var m: VRModel
    /// В «Монтаже» есть ещё раздел «Закладки» файла
    var marks = false
    var body: some View {
        VStack(spacing: 6) {
            Picker("", selection: $m.tab) {
                Text(T("Обзор")).tag(0)
                Text(T("Расшифровка")).tag(1)
                Text(T("Разделы")).tag(2)
                Text(T("Протокол")).tag(3)
                Text(T("Визуальный анализ")).tag(4)
                if marks { Text(T("Закладки")).tag(5) }
            }
            .pickerStyle(.segmented).labelsHidden()
            if let e = m.error ?? m.aiError {
                HStack(alignment: .top) {
                    Text(e).foregroundColor(.red).font(.callout).frame(maxWidth: .infinity, alignment: .leading)
                    Button { m.error = nil; m.aiError = nil } label: { Image(systemName: "xmark.circle.fill") }.buttonStyle(.plain).foregroundColor(.secondary)
                }
            }
            if let b = m.aiBusy {
                HStack(spacing: 8) {
                    if let p = m.aiProgress { ProgressView(value: p).frame(width: 160) } else { ProgressView().scaleEffect(0.6).frame(width: 20, height: 20) }
                    Text(b).foregroundColor(.secondary)
                    Button(T("Остановить")) { m.aiCancel() }.buttonStyle(.link)
                    Spacer()
                }
            }
        }
    }
}

struct VROverviewEmpty: View {
    @ObservedObject var m: VRModel
    var body: some View {
        VStack(spacing: 10) {
            Spacer()
            Image(systemName: "text.badge.checkmark").font(.system(size: 34)).foregroundColor(.secondary)
            Text(T("Речь распознана. Откройте «Расшифровку» или составьте описание, главы и пересказ.")).foregroundColor(.secondary)
            mPanelButton(T("Составить описание, главы и пересказ"), prominent: true) { m.makeOverview() }.frame(width: 320)
            Spacer()
        }
        .frame(maxWidth: .infinity).mZone()
    }
}

struct VRTranscriptView: View {
    @ObservedObject var m: VRModel
    var montage: MontageModel? = nil

    private struct Row: Identifiable { let id: Int; let at: Double; let text: String; let tr: String? }

    private var rows: [Row] {
        if m.showClean && !m.paras.isEmpty && m.trMode == 0 {
            return m.paras.enumerated().map { Row(id: $0.offset, at: $0.element.at, text: $0.element.text, tr: nil) }
        }
        let hasTr = m.translated.count == m.cues.count && !m.translated.isEmpty
        return m.cues.enumerated().map { i, c in
            if hasTr && m.trMode == 1 { return Row(id: i, at: c.start, text: m.translated[i].text, tr: nil) }
            return Row(id: i, at: c.start, text: c.text, tr: hasTr && m.trMode == 2 ? m.translated[i].text : nil)
        }
    }

    var body: some View {
        let q = m.query.trimmingCharacters(in: .whitespaces)
        let all = rows
        let shown = q.isEmpty ? all : all.filter { $0.text.range(of: q, options: [.caseInsensitive, .diacriticInsensitive]) != nil || ($0.tr?.range(of: q, options: [.caseInsensitive, .diacriticInsensitive]) != nil) }
        VStack(spacing: 8) {
            VRPlayerView(player: m.player)
                .frame(height: m.hasVideo ? 190 : 52)
                .cornerRadius(8)
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass").foregroundColor(.secondary)
                TextField(T("Поиск по тексту"), text: $m.query)
                if !q.isEmpty { Text(String(format: T("Найдено: %d"), shown.count)).font(.caption).foregroundColor(.secondary) }
                Spacer(minLength: 6)
                Toggle(T("Таймкоды в файле"), isOn: $m.withTimes).toggleStyle(.checkbox)
            }
            HStack(spacing: 8) {
                mPanelButton(m.paras.isEmpty ? T("Почистить текст") : T("Почистить заново")) { m.cleanText() }.frame(width: 150)
                    .disabled(m.aiBusy != nil)
                if !m.paras.isEmpty {
                    Picker("", selection: $m.showClean) {
                        Text(T("Как сказано")).tag(false)
                        Text(T("Начисто")).tag(true)
                    }.pickerStyle(.segmented).labelsHidden().fixedSize()
                }
                Spacer(minLength: 6)
                Text(T("Перевести на")).foregroundColor(.secondary)
                Picker("", selection: $m.trTarget) {
                    ForEach(VRModel.langs.filter { $0.name != m.speechName }, id: \.name) { Text($0.name).tag($0.name) }
                }.labelsHidden().fixedSize()
                mPanelButton(T("Перевести")) { m.translate(to: m.trTarget) }.frame(width: 100).disabled(m.aiBusy != nil)
                if !m.translated.isEmpty {
                    Picker("", selection: $m.trMode) {
                        Text(T("Оригинал")).tag(0)
                        Text(m.trLang).tag(1)
                        Text(T("Рядом")).tag(2)
                    }.pickerStyle(.segmented).labelsHidden().fixedSize()
                }
            }
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 2) {
                        ForEach(shown) { r in
                            Button { m.jump(r.at) } label: {
                                HStack(alignment: .top, spacing: 10) {
                                    Text(vrClock(r.at)).font(.system(size: 12, design: .monospaced)).foregroundColor(.accentColor).frame(width: 58, alignment: .leading)
                                    VStack(alignment: .leading, spacing: 2) {
                                        vrHighlight(r.text, q).font(.system(size: 13)).frame(maxWidth: .infinity, alignment: .leading)
                                        if let t = r.tr { vrHighlight(t, q).font(.system(size: 13)).foregroundColor(.secondary).frame(maxWidth: .infinity, alignment: .leading) }
                                    }
                                }
                                .padding(.vertical, 3).padding(.horizontal, 6)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .background(RoundedRectangle(cornerRadius: 5).fill(r.at == m.activeAt && q.isEmpty ? Color.accentColor.opacity(0.18) : Color.clear))
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .vrStage(m, montage, from: r.at, to: m.segEnd(r.at, all.map { $0.at }))
                            .id(r.id)
                        }
                    }
                    .padding(6)
                }
                .onChange(of: m.activeAt) { a in
                    guard q.isEmpty, let r = all.first(where: { $0.at == a }) else { return }
                    withAnimation { proxy.scrollTo(r.id, anchor: .center) }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity).mZone()
        }
        .onAppear { if m.trTarget.isEmpty || m.trTarget == m.speechName { m.trTarget = m.speechName == "English" ? "Русский" : "English" } }
    }
}

/// Раскрывающийся блок: щёлкать можно по всей строке заголовка, а не только по стрелке
struct VRExpander<Content: View>: View {
    let title: String
    @ViewBuilder var content: Content
    @State private var open = false
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button { open.toggle() } label: {
                HStack(spacing: 6) {
                    Image(systemName: open ? "chevron.down" : "chevron.right").font(.system(size: 11, weight: .semibold)).foregroundColor(.secondary).frame(width: 14)
                    Text(title).font(.system(size: 13))
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            if open { content }
        }
    }
}

struct VRSectionsView: View {
    @ObservedObject var m: VRModel
    var montage: MontageModel? = nil
    var body: some View {
        if m.sections.isEmpty {
            VStack(spacing: 10) {
                Spacer()
                Image(systemName: "list.number").font(.system(size: 34)).foregroundColor(.secondary)
                Text(T("Текст делится на разделы с названиями: сверху оглавление с тайм-кодами, у каждого раздела короткая аннотация.")).foregroundColor(.secondary)
                    .multilineTextAlignment(.center)
                mPanelButton(T("Разбить на разделы"), prominent: true) { m.makeSections() }.frame(width: 240).disabled(m.aiBusy != nil)
                Spacer()
            }
            .padding().frame(maxWidth: .infinity, maxHeight: .infinity).mZone()
        } else {
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    vrCard(T("Оглавление"), "list.number", copy: m.sectionsTocText, m) {
                        VStack(alignment: .leading, spacing: 4) {
                            ForEach(m.sections) { s in
                                Button { m.jump(s.at) } label: {
                                    HStack(alignment: .top, spacing: 10) {
                                        Text(vrClock(s.at)).font(.system(size: 13, design: .monospaced)).foregroundColor(.accentColor).frame(width: 64, alignment: .leading)
                                        Text(s.title).font(.system(size: 13)).frame(maxWidth: .infinity, alignment: .leading)
                                    }.contentShape(Rectangle())
                                }.buttonStyle(.plain)
                                .vrStage(m, montage, from: s.at, to: m.segEnd(s.at, m.sections.map { $0.at }))
                            }
                        }
                    }
                    ForEach(Array(m.sections.enumerated()), id: \.element.id) { i, s in
                        vrCard(s.title, "text.alignleft", copy: s.title + "\n\n" + s.annotation + "\n\n" + m.sectionText(i), m) {
                            Button { m.jump(s.at) } label: {
                                Text(vrClock(s.at)).font(.system(size: 12, design: .monospaced)).foregroundColor(.accentColor)
                            }.buttonStyle(.plain)
                            .vrStage(m, montage, from: s.at, to: m.segEnd(s.at, m.sections.map { $0.at }))
                            if !s.annotation.isEmpty {
                                Text(s.annotation).font(.system(size: 13)).italic().textSelection(.enabled)
                                    .fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading)
                            }
                            VRExpander(title: T("Текст раздела")) {
                                Text(m.sectionText(i)).font(.system(size: 13)).textSelection(.enabled)
                                    .fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading).padding(.top, 4)
                            }
                        }
                    }
                    HStack {
                        Spacer()
                        Button(T("Разбить заново")) { m.makeSections() }.buttonStyle(.link).disabled(m.aiBusy != nil)
                    }
                }
                .padding(2)
            }
        }
    }
}

struct VRMinutesView: View {
    @ObservedObject var m: VRModel

    private func list(_ items: [String]) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            ForEach(Array(items.enumerated()), id: \.offset) { _, t in
                HStack(alignment: .top, spacing: 6) { Text("•"); Text(t).textSelection(.enabled) }.font(.system(size: 13))
            }
        }
    }

    var body: some View {
        if let mm = m.minutes {
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    if !mm.summary.isEmpty {
                        vrCard(T("Краткое содержание"), "text.quote", copy: mm.summary, m) {
                            Text(mm.summary).font(.system(size: 13)).textSelection(.enabled)
                        }
                    }
                    if !mm.decisions.isEmpty {
                        vrCard(T("Решения"), "checkmark.seal", copy: mm.decisions.map { "• " + $0 }.joined(separator: "\n"), m) { list(mm.decisions) }
                    }
                    if !mm.tasks.isEmpty {
                        vrCard(T("Задачи"), "checklist", copy: mm.tasks.map { "• " + $0.line }.joined(separator: "\n"), m) { list(mm.tasks.map { $0.line }) }
                    }
                    if !mm.questions.isEmpty {
                        vrCard(T("Открытые вопросы"), "questionmark.circle", copy: mm.questions.map { "• " + $0 }.joined(separator: "\n"), m) { list(mm.questions) }
                    }
                    if !mm.terms.isEmpty {
                        vrCard(T("Термины"), "character.book.closed", copy: mm.terms.map { "• " + $0 }.joined(separator: "\n"), m) { list(mm.terms) }
                    }
                    HStack {
                        Button(T("Копировать протокол")) { m.copy(mm.text) }.buttonStyle(.link)
                        Spacer()
                        Button(T("Составить заново")) { m.makeMinutes() }.buttonStyle(.link).disabled(m.aiBusy != nil)
                    }
                }
                .padding(2)
            }
        } else {
            VStack(spacing: 10) {
                Spacer()
                Image(systemName: "checklist").font(.system(size: 34)).foregroundColor(.secondary)
                Text(T("Для встреч и лекций: решения, задачи с ответственными и сроками, открытые вопросы и термины.")).foregroundColor(.secondary)
                    .multilineTextAlignment(.center)
                mPanelButton(T("Составить протокол"), prominent: true) { m.makeMinutes() }.frame(width: 240).disabled(m.aiBusy != nil)
                Spacer()
            }
            .padding().frame(maxWidth: .infinity, maxHeight: .infinity).mZone()
        }
    }
}
