// Диктовка. Речь распознаёт служба Apple через интернет: она заметно точнее той, что работает на самом Mac. Без сети включается местная.
import AppKit
import SwiftUI
import Speech
import AVFoundation

final class Dictation: ObservableObject {
    static let shared = Dictation()
    @Published private(set) var on = false
    @Published private(set) var heard = ""             // то, что распознаётся прямо сейчас
    @Published private(set) var level = 0.0
    @Published private(set) var note = ""
    @Published var lang = Habit.text("dictate.lang") ?? (Loc.english ? "en-US" : "ru-RU") { didSet { Habit.set("dictate.lang", lang as String?); if on, lang != oldValue { flush(); begin() } } }
    private(set) weak var e: Editor?

    /// Кусок речи до паузы: свой запрос к службе и свой ответ
    private final class Part { let ask = SFSpeechAudioBufferRecognitionRequest(); var task: SFSpeechRecognitionTask?, text = "", ready = false, since = Date(), changed = Date()
        var kept = ""                                  // сказанное до паузы: после неё служба иногда начинает ответ заново
        var at: Int?, shown = "", lost = false         // где этот кусок стоит в тексте; lost — его уже правят руками
        weak var store: NSTextStorage?
        var all: String { kept.isEmpty ? text : (text.isEmpty ? kept : kept + " " + text) }
        func hear(_ t: String) {
            // Пустой окончательный ответ не должен стирать услышанное
            guard !t.isEmpty, t != text else { return }
            func head(_ s: String) -> String { s.lowercased().components(separatedBy: CharacterSet.alphanumerics.inverted).first { !$0.isEmpty } ?? "" }
            if t.count * 2 < text.count || (t.count < text.count - 4 && head(t) != head(text)) { kept = all }
            text = t; changed = Date()
        }
    }
    private var parts: [Part] = [], engine: AVAudioEngine?, timer: Timer?, local = false, voice: SFSpeechRecognizer?, fails = 0
    private let lock = NSLock()
    private var live: Part?                            // куда сейчас идёт звук: спрашивает поток микрофона

    static let langs = [("ru-RU", "Русский"), ("en-US", "English")]

    func toggle(_ e: Editor) { if on { stop() } else { start(e) } }
    func start(_ e: Editor) {
        self.e = e
        note = ""
        SFSpeechRecognizer.requestAuthorization { s in
            DispatchQueue.main.async {
                guard s == .authorized else { Dictation.sorry("Распознавание речи не разрешено", "Включите «Документ» в Системных настройках: Конфиденциальность и безопасность → Распознавание речи.", "Privacy_SpeechRecognition"); return }
                AVCaptureDevice.requestAccess(for: .audio) { ok in
                    DispatchQueue.main.async {
                        if ok { self.listen() } else { Dictation.sorry("Нет доступа к микрофону", "Включите «Документ» в Системных настройках: Конфиденциальность и безопасность → Микрофон.", "Privacy_Microphone") }
                    }
                }
            }
        }
    }
    private static func sorry(_ t: String, _ info: String, _ page: String) {
        let a = NSAlert()
        a.messageText = T(t); a.informativeText = T(info)
        if !page.isEmpty { a.addButton(withTitle: T("Открыть настройки")); a.addButton(withTitle: T("Отмена")) }
        if a.runModal() == .alertFirstButtonReturn, !page.isEmpty, let u = URL(string: "x-apple.systempreferences:com.apple.preference.security?\(page)") { NSWorkspace.shared.open(u) }
    }

    private func listen() {
        guard !on, e != nil else { return }
        let g = AVAudioEngine(), f = g.inputNode.outputFormat(forBus: 0)
        guard f.sampleRate > 0, f.channelCount > 0 else { Dictation.sorry("Микрофон не найден", "Подключите микрофон или выберите его в Системных настройках → Звук → Вход.", ""); return }
        g.inputNode.installTap(onBus: 0, bufferSize: 2048, format: f) { [weak self] b, _ in
            guard let s = self else { return }
            s.lock.lock(); let p = s.live; s.lock.unlock()
            p?.ask.append(b)
            guard let d = b.floatChannelData?[0], b.frameLength > 0 else { return }
            var q: Float = 0
            for i in 0..<Int(b.frameLength) { q += d[i] * d[i] }
            let db = 10 * log10(Double(q) / Double(b.frameLength) + 1e-9), v = min(1, max(0, (db + 55) / 45))
            DispatchQueue.main.async { if s.on { s.level = s.level * 0.6 + v * 0.4 } }
        }
        do { g.prepare(); try g.start() } catch { Dictation.sorry("Микрофон не включился", error.localizedDescription, ""); return }
        engine = g; on = true; local = false; fails = 0
        begin()
        timer = Timer.scheduledTimer(withTimeInterval: 0.2, repeats: true) { [weak self] _ in self?.watch() }
    }
    private func begin() {
        voice = SFSpeechRecognizer(locale: Locale(identifier: lang))
        guard let v = voice else { note = T("Этот язык не поддерживается"); return }
        let p = Part()
        p.ask.shouldReportPartialResults = true
        p.ask.taskHint = .dictation
        if #available(macOS 13.0, *) { p.ask.addsPunctuation = true }
        p.ask.requiresOnDeviceRecognition = local && v.supportsOnDeviceRecognition
        parts.append(p)
        lock.lock(); live = p; lock.unlock()
        p.task = v.recognitionTask(with: p.ask) { [weak self, weak p] r, err in
            DispatchQueue.main.async {
                guard let s = self, let q = p, !q.ready else { return }
                if let x = r {
                    let t = x.bestTranscription.formattedString
                    if !t.isEmpty { s.fails = 0 }
                    q.hear(t)
                    if x.isFinal { q.ready = true }
                }
                if err != nil {
                    q.ready = true
                    // Служба не ответила: дальше работает распознавание на самом Mac
                    if s.on, q === s.live {
                        if Date().timeIntervalSince(q.since) < 3 { s.fails += 1 }
                        if s.fails > 3 {
                            s.stop()
                            Dictation.sorry("Распознавание речи не отвечает", "Проверьте интернет и включите Диктовку в Системных настройках → Клавиатура: без неё служба распознавания не работает.", "")
                            return
                        }
                        if !s.local, Date().timeIntervalSince(q.since) < 4, q.text.isEmpty, v.supportsOnDeviceRecognition { s.local = true; s.note = T("Нет связи со службой распознавания: слушаю без интернета, точность ниже") }
                        s.begin()
                    }
                }
                s.write(q)
                s.pour()
            }
        }
        show()
    }
    /// Пауза в речи или длинный кусок: служба отдаёт окончательный текст, а запись идёт дальше без перерыва
    private func watch() {
        guard on, let p = live else { return }
        if let v = e?.scroll?.window, !v.isVisible { stop(); return }
        // Курсор переставили: начатый кусок остаётся на месте, дальше текст пойдёт на новое
        if p.lost { flush(); begin(); return }
        if let a = p.at, let x = e, x.store !== p.store || x.sel != NSRange(location: a + (p.shown as NSString).length, length: 0) { flush(); begin(); return }
        let quiet = Date().timeIntervalSince(p.changed), long = Date().timeIntervalSince(p.since)
        if !p.text.isEmpty, quiet > 1.3 || long > 45 { flush(); begin() } else if p.text.isEmpty, long > 50 { p.ready = true; p.ask.endAudio(); p.task?.cancel(); begin(); pour() }
    }
    private func flush() {
        guard let p = live else { return }
        lock.lock(); live = nil; lock.unlock()
        p.ask.endAudio()
        if p.text.isEmpty { p.ready = true; return }
        // Если окончательный ответ задержался, берётся последнее услышанное
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) { [weak self] in if !p.ready { p.ready = true; p.task?.cancel(); self?.write(p); self?.pour() } }
    }
    func stop() {
        guard on else { return }
        on = false; level = 0
        timer?.invalidate(); timer = nil
        engine?.inputNode.removeTap(onBus: 0); engine?.stop(); engine = nil
        flush()
        pour()
    }
    private func show() { heard = parts.filter { !$0.ready }.map { $0.all }.filter { !$0.isEmpty }.joined(separator: " ") }
    /// Услышанное сразу пишется у курсора и поправляется на месте, пока служба уточняет
    private func write(_ p: Part) {
        guard let e = e, e.pane != nil, !p.lost, !p.all.isEmpty else { return }
        if p.at == nil {
            if e.wholeNote { e.unpick() }
            e.open = nil
            p.store = e.store
        } else if p.store !== e.store { p.lost = true; return }
        let caret = e.sel, r = p.at.map { NSRange(location: $0, length: (p.shown as NSString).length) } ?? caret
        if p.at != nil {
            // Кусок уже правят руками или отменили: его больше не трогаем
            guard NSMaxRange(r) <= e.store.length, (e.store.string as NSString).substring(with: r) == p.shown else { p.lost = true; return }
        }
        let s = e.dictated(p.all, lang, at: r.location), n = (s as NSString).length, d = n - r.length, first = p.at == nil
        if s.isEmpty || (!first && s == p.shown) { return }
        e.speak(r, s)
        let q = NSRange(location: r.location, length: n)
        guard NSMaxRange(q) <= e.store.length, (e.store.string as NSString).substring(with: q) == s else { p.at = r.location; p.lost = true; return }
        p.at = r.location; p.shown = s
        for o in parts where o !== p && o.store === p.store { if let a = o.at, a >= NSMaxRange(r) { o.at = a + d } }
        // Курсор стоял дальше — там и остаётся
        let to = first || caret.location == NSMaxRange(r) ? NSRange(location: r.location + n, length: 0) : (caret.location > NSMaxRange(r) ? NSRange(location: caret.location + d, length: caret.length) : caret)
        e.pane?.setSelectedRange(to)
        if p === live, let v = e.pane { v.scrollRangeToVisible(to) }
    }
    private func pour() {
        while let p = parts.first, p.ready { parts.removeFirst() }
        show()
    }
}

extension Editor {
    /// Распознанное, готовое встать на место at: с пробелом, нужной первой буквой и сказанными словами знаками
    func dictated(_ s0: String, _ lang: String, at: Int) -> String {
        var s = " " + s0.trimmingCharacters(in: .whitespacesAndNewlines) + " "
        func change(_ p: String, _ t: String) { s = s.replacingOccurrences(of: p, with: t, options: [.regularExpression, .caseInsensitive]) }
        if lang.hasPrefix("ru") {
            change("[,.]? (с новой строки|новая строка|новый абзац|с красной строки)[,.]?(?= )", "\n")
            for (w, t) in [("точка с запятой", ";"), ("запятая", ","), ("двоеточие", ":"), ("вопросительный знак", "?"), ("восклицательный знак", "!"), ("многоточие", "…")] { change("[,.]? \(w)[,.]?(?= )", t) }
            change(" (открыть|открой) скобку[,.]? ", " ("); change("[,.]? (закрыть|закрой) скобку(?=[ ,.])", ")")
            change(" (открыть|открой) кавычки[,.]? ", " «"); change("[,.]? (закрыть|закрой) кавычки(?=[ ,.])", "»")
            change("[,.]? тире[,.]?(?= )", " —"); change(" точка[.]?(?= $)", ".")
        } else {
            change("[,.]? (new line|new paragraph)[,.]?(?= )", "\n")
        }
        s = s.replacingOccurrences(of: "\n ", with: "\n")
        while s.hasSuffix(" ") { s.removeLast() }
        while s.hasPrefix(" ") { s.removeFirst() }
        guard !s.isEmpty else { return "" }
        let t = store.string as NSString, before = at > 0 ? t.substring(with: NSRange(location: at - 1, length: 1)) : "\n"
        var k = at - 1
        while k >= 0, t.character(at: k) == 32 || t.character(at: k) == 0xA0 { k -= 1 }
        let last = k >= 0 ? t.substring(with: NSRange(location: k, length: 1)) : "\n", fresh = ".!?…\n\u{0C}".contains(last)
        // После паузы посреди фразы служба начинает с прописной: возвращаем строчную, кроме сокращений вроде США
        if let f = s.first, f.isLetter {
            let second = s.dropFirst().first
            if fresh { s = f.uppercased() + s.dropFirst() } else if second?.isUppercase != true { s = f.lowercased() + s.dropFirst() }
        }
        var up = false
        s = String(s.map { c -> Character in
            if c == "\n" { up = true; return c }
            if up, c.isLetter { up = false; return c.uppercased().first ?? c }
            return c
        })
        if !" \n\u{A0}(«\u{2028}\u{0C}\t".contains(before), !",.;:!?…)»\n".contains(s.first ?? " ") { s = " " + s }
        return s
    }
    /// Заменить кусок r на s. Меняется только разошедшийся конец, чтобы текст не мигал
    func speak(_ r: NSRange, _ s: String) {
        guard let p = pane else { return }
        let old = (store.string as NSString).substring(with: r), same = (old.commonPrefix(with: s, options: .literal) as NSString).length
        let part = NSRange(location: r.location + same, length: r.length - same), new = (s as NSString).substring(from: same)
        if part.length == 0, new.isEmpty { return }
        speaking = true; defer { speaking = false }
        p.setSelectedRange(part)
        if new.isEmpty { p.insertText("", replacementRange: part) } else { p.insertText(new, replacementRange: part) }
        if let d = document, !d.isDocumentEdited { d.updateChangeCount(.changeDone) }
    }
}

/// Полоса под лентой, пока идёт диктовка: громкость, услышанное, язык
struct DictationBar: View {
    @ObservedObject var e: Editor
    @ObservedObject private var d = Dictation.shared
    init(e: Editor) { self.e = e }
    var body: some View {
        if d.on, d.e === e {
            HStack(spacing: 10) {
                HStack(alignment: .center, spacing: 2.5) {
                    ForEach(0..<5, id: \.self) { i in Capsule().fill(Tint.red).frame(width: 3, height: 5 + CGFloat(d.level) * CGFloat([9, 15, 19, 14, 8][i])) }
                }.frame(width: 28, height: 24).animation(.easeOut(duration: 0.12), value: d.level)
                Text(d.heard.isEmpty ? (d.note.isEmpty ? T("Говорите. Можно сказать «новый абзац», «запятая», «вопросительный знак»") : d.note) : String(d.heard.suffix(140)))
                    .font(.system(size: 12.5)).foregroundColor(d.heard.isEmpty ? .secondary : .primary).lineLimit(1).truncationMode(.head)
                Spacer()
                Picker("", selection: $d.lang) { ForEach(Dictation.langs, id: \.0) { Text($0.1).tag($0.0) } }.labelsHidden().frame(width: 110).controlSize(.small)
                Button(T("Готово")) { d.stop() }.controlSize(.small)
            }.padding(.horizontal, 14).frame(height: 34).background(Tint.red.opacity(0.10))
        }
    }
}
struct DictationButton: View {
    @ObservedObject var e: Editor
    @ObservedObject private var d = Dictation.shared
    init(e: Editor) { self.e = e }
    var body: some View { Big(icon: d.on ? "mic.fill" : "mic", title: T("Диктовка"), tint: Tint.red, on: d.on) { d.toggle(e) } }
}
