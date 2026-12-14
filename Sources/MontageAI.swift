import Foundation
import AppKit

/// «Монтаж»: помощник ИИ. Исправление и перевод субтитров, субтитры из речи, монтаж командой и поиск лучших моментов по расшифровке.
/// Помощнику уходит только текст. Всё, что он предлагает, показывается списком и выполняется после подтверждения; отменяется ⌘Z.

func aiNum(_ v: Any?) -> Double? {
    if let d = v as? Double { return d }
    if let i = v as? Int { return Double(i) }
    if let s = v as? String { return Double(s.replacingOccurrences(of: ",", with: ".")) }
    return nil
}

func aiRound1(_ x: Double) -> Double { (x * 10).rounded() / 10 }

func aiClock(_ t: Double) -> String {
    let s = Int(max(0, t).rounded())
    return String(format: "%d:%02d", s / 60, s % 60)
}

/// Ответы помощника по репликам (номер → текст), общие для шагов по пачкам
final class AIResultBox { var items: [Int: String] = [:] }

/// Состояние выполнения списка действий (общее для шагов, которые идут по очереди в главном потоке)
final class AIRunState {
    var index = 0, done = 0, skipped = 0
    var dead = Set<UUID>()
    var skippedKinds: [String] = []
    var setTransitions = false      // переходы на рабочий набор уже поставлены (модель могла написать их по одному на каждый клип)
}

/// Одна операция из ответа помощника
struct AIOp {
    var kind: String
    var clip: UUID?
    var data: [String: Any]
}

/// Примеры команд для окна «Команда монтажёру»: подсказывают, что помощник умеет
final class AIExamples: NSObject {
    weak var field: NSTextField?
    init(field: NSTextField) { self.field = field }
    static var list: [String] {
        [T("Убери паузы длиннее полсекунды"),
         T("Вырежи всё после 2:30"),
         T("Разрежь выбранный клип на 12 секунде"),
         T("Сделай выбранный клип чёрно-белым и добавь виньетку"),
         T("Подними яркость и тёплые тона у выбранного клипа"),
         T("Сделай звук тише в два раза и выровняй громкость"),
         T("Замедли выбранный клип вдвое и добавь плавное появление"),
         T("Добавь плавный переход в начале выбранного клипа"),
         T("Добавь титр «Интервью» в стиле кино на 4 секунды в начале"),
         T("Закрой замком дорожку V1"),
         T("Поставь закладки там, где начинаются новые клипы"),
         T("Расставь эффект Кена Бёрнса на выбранных картинках"),
         T("Сделай коллаж из выбранных клипов"),
         T("Сделай слайд-шоу из фото библиотеки")]
    }
    @objc func pick(_ sender: NSPopUpButton) {
        guard sender.indexOfSelectedItem > 0 else { return }
        field?.stringValue = AIExamples.list[sender.indexOfSelectedItem - 1]
    }
}

extension MontageModel {
    private static var aiTranscripts: [String: [MSubs.Word]] = [:]

    // MARK: расшифровка

    /// Слова клипа с метками времени в секундах стола. Расшифровка запоминается до выхода из программы
    /// Спрашивает язык речи в клипе; nil — отмена. Выбранный язык запоминается как общий для помощника
    func askSpeechLanguage(current: String) -> String? {
        let al = NSAlert()
        al.messageText = T("Речь не найдена")
        al.informativeText = String(format: T("Сейчас выбран язык речи: %@. Если в клипе говорят на другом языке, выберите его и повторите."), VRModel.langs.first { $0.locale == current }?.name ?? current)
        let pop = NSPopUpButton(frame: NSRect(x: 0, y: 0, width: 220, height: 26), pullsDown: false)
        for l in VRModel.langs { pop.addItem(withTitle: l.name) }
        pop.selectItem(at: VRModel.langs.firstIndex { $0.locale == current } ?? 0)
        al.accessoryView = pop
        al.addButton(withTitle: T("Повторить"))
        al.addButton(withTitle: T("Отмена"))
        guard al.runModal() == .alertFirstButtonReturn else { return nil }
        return VRModel.langs[max(0, pop.indexOfSelectedItem)].locale
    }

    func aiTranscribe(_ c: MClip, quiet: Bool = false, locale: String? = nil, bg: MBgTask? = nil, done: @escaping ([MSubs.Word]) -> Void, failed: (() -> Void)? = nil) {
        guard c.kind == .video || c.kind == .audio, c.freeze != true, c.reversed != true, !c.path.isEmpty else {
            if !quiet { message = T("Для расшифровки нужен клип со звуком") }; failed?(); return
        }
        let lang = locale ?? AICfg.speechLocale
        let key = "\(c.path)|\(c.inPoint)|\(c.outPoint)|\(lang)"
        let start = c.start, inPoint = c.inPoint, speed = c.speed
        let toStol: ([MSubs.Word]) -> [MSubs.Word] = { ws in
            ws.map { MSubs.Word(text: $0.text, start: start + ($0.start - inPoint) / speed, end: start + ($0.end - inPoint) / speed) }
        }
        if let w = Self.aiTranscripts[key] { done(toStol(w)); return }
        // речь этого файла уже распознана в «Каталоге материала» проекта на том же языке: берём готовые слова нужной части файла
        if let id = project.reviewID, let r = VRStore.load(c.path, "VideoReviewMontage/" + id), r.speech == lang, !r.words.isEmpty,
           abs(r.mtime - vrMTime(URL(fileURLWithPath: c.path))) < 1 {
            let ws = r.words.filter { $0.e > c.inPoint && $0.s < c.outPoint }.map { MSubs.Word(text: $0.t, start: $0.s, end: $0.e) }
            if !ws.isEmpty { Self.aiTranscripts[key] = ws; done(toStol(ws)); return }
        }
        MSpeech.requestAuth { [weak self] ok in
            guard let self = self else { return }
            guard ok else {
                if !quiet { self.message = T("Нет доступа к распознаванию речи: разрешите его в «Системных настройках» → «Конфиденциальность и безопасность» → «Распознавание речи»") }
                failed?()
                return
            }
            if bg == nil { self.busyText = T("Распознаю речь…"); self.busyCancellable = true; self.busyProgress = 0 }
            bg?.progress = 0
            let tok = self.busyEpoch
            let path = c.path, lo = c.inPoint, hi = c.outPoint
            DispatchQueue.global(qos: .userInitiated).async {
                let r = MSpeech.transcribe(path: path, from: lo, to: hi, locale: lang) { p in
                    DispatchQueue.main.async { if let t = bg { t.progress = p } else { self.busyProgress = p } }
                }
                DispatchQueue.main.async {
                    if let t = bg {
                        if t.cancelled { failed?(); return }
                    } else {
                        guard tok == self.busyEpoch else { return }
                        self.busyText = nil
                        self.busyProgress = nil
                    }
                    if r.words.isEmpty {
                        // речь не найдена: возможно, в клипе другой язык — предлагаем выбрать и повторить
                        if !quiet, locale == nil, let other = self.askSpeechLanguage(current: lang) {
                            AICfg.speechLocale = other
                            self.aiTranscribe(c, quiet: quiet, locale: nil, bg: bg, done: done, failed: failed)
                            return
                        }
                        if !quiet { self.message = String(format: T("Речь не распознана. Язык речи: %@."), VRModel.langs.first { $0.locale == lang }?.name ?? lang) }
                        failed?(); return
                    }
                    Self.aiTranscripts[key] = r.words
                    if bg != nil, let cur = self.clip(c.id) {
                        // в фоне клип могли сдвинуть или обрезать: слова ставятся по тому, где он сейчас
                        let ws = r.words.filter { $0.end > cur.inPoint && $0.start < cur.outPoint }
                        done(ws.map { MSubs.Word(text: $0.text, start: cur.start + ($0.start - cur.inPoint) / cur.speed, end: cur.start + ($0.end - cur.inPoint) / cur.speed) })
                        return
                    }
                    done(toStol(r.words))
                }
            }
        }
    }

    /// Расшифровка для запроса: строки «[от–до] текст», секунды стола
    func aiTranscriptText(_ words: [MSubs.Word]) -> String {
        MSubs.group(words).map { String(format: "[%.1f–%.1f] %@", $0.start, $0.end, $0.text) }.joined(separator: "\n")
    }

    // MARK: субтитры из речи

    func aiSubtitlesFromSpeech() {
        var clips = selectedClips.filter { $0.kind == .video || $0.kind == .audio }
        if clips.isEmpty, let c = selected, c.kind == .video || c.kind == .audio { clips = [c] }
        clips.sort { $0.start < $1.start }
        guard !clips.isEmpty else { message = T("Выберите клип с речью"); return }
        guard aiLanguageDialog(T("Субтитры из речи"), info: T("Укажите язык речи в клипе."), button: T("Продолжить")) != nil else { return }
        // распознавание идёт в фоне: окно не закрывается, ход и отмена — слева внизу
        let task = startBg(Tf("Субтитры из речи: %@", clips.count > 1 ? "\(clips.count)" : clips[0].name), clip: clips[0].id)
        var cues: [MSubs.Cue] = []
        func next(_ i: Int) {
            if i >= clips.count {
                finishBg(task)
                placeSubtitles(cues)
                return
            }
            aiTranscribe(clips[i], quiet: clips.count > 1, bg: task, done: { words in
                cues += MSubs.group(words)      // реплики каждого клипа группируются отдельно
                next(i + 1)
            }, failed: {
                if task.cancelled { self.finishBg(task); return }
                next(i + 1)
            })
        }
        next(0)
    }

    // MARK: исправление и перевод субтитров

    func aiFixSubtitles() {
        aiProcessSubtitles(task: "fix", language: nil)
    }

    func aiTranslateSubtitles() {
        let langs = ["Русский", "English", "Deutsch", "Français", "Español", "Italiano", "Українська", "Polski", "Türkçe", "中文", "日本語", "한국어"]
        let al = NSAlert()
        al.messageText = T("Перевести субтитры")
        al.informativeText = T("Текст реплик на столе заменится переводом; время не меняется. Вернуть как было можно через ⌘Z.")
        let pop = NSPopUpButton(frame: NSRect(x: 0, y: 0, width: 240, height: 26), pullsDown: false)
        for l in langs { pop.addItem(withTitle: l) }
        al.accessoryView = pop
        al.addButton(withTitle: T("Перевести"))
        al.addButton(withTitle: T("Отмена"))
        guard al.runModal() == .alertFirstButtonReturn else { return }
        aiProcessSubtitles(task: "translate", language: langs[max(0, pop.indexOfSelectedItem)])
    }

    private func aiProcessSubtitles(task: String, language: String?) {
        if AIAssistant.needSetup() { return }
        let subs = subtitleClips
        guard !subs.isEmpty else { message = T("На столе нет субтитров"); return }
        var system = "Ты редактор субтитров. Тебе дают JSON {\"items\":[{\"i\":номер,\"t\":\"текст реплики\"}]}. "
        if task == "translate", let l = language {
            system += "Переведи каждую реплику на язык: \(l). Перевод естественный и короткий, чтобы успевали читать; имена и названия сохраняй. "
        } else {
            system += "Исправь каждую реплику: орфографию, пунктуацию, регистр букв и очевидные ошибки распознавания речи; уберь явные слова-паразиты и случайные повторы. Смысл и язык не меняй. "
        }
        system += "Не склеивай и не дели реплики, не меняй номера, сохраняй переносы строк. Верни ТОЛЬКО JSON вида {\"items\":[{\"i\":номер,\"t\":\"новый текст\"}]} с теми же номерами."
        let ids = subs.map { $0.id }
        let texts = subs.map { $0.text }
        let local = AIClient.isLocal          // локальной модели — пачки мельче и предел ответа по размеру пачки (окно модели небольшое)
        let size = local ? 10 : 40
        let batches = stride(from: 0, to: texts.count, by: size).map { Array($0..<min($0 + size, texts.count)) }
        let results = AIResultBox()
        let bgt = startBg(task == "translate" ? T("Перевожу субтитры") : T("Исправляю субтитры"))

        func step(_ k: Int) {
            if bgt.cancelled { finishBg(bgt); return }
            if k >= batches.count {
                finishBg(bgt)
                guard !results.items.isEmpty else { message = T("Помощник не вернул текст"); return }
                checkpoint()
                var n = 0
                for (i, id) in ids.enumerated() {
                    guard let t = results.items[i]?.trimmingCharacters(in: .whitespacesAndNewlines), !t.isEmpty, t != texts[i],
                          let ix = project.clips.firstIndex(where: { $0.id == id }) else { continue }
                    project.clips[ix].text = t
                    n += 1
                }
                message = String(format: T("Изменено реплик: %d"), n)
                return
            }
            bgt.progress = Double(k) / Double(batches.count)
            bgt.detail = String(format: T("часть %d из %d"), k + 1, batches.count)
            let idx = batches[k]
            // номера в пачке — с 1 по порядку (локальная модель на следующих пачках начинала счёт заново, и ответы терялись)
            let items: [[String: Any]] = idx.enumerated().map { ["i": $0.offset + 1, "t": texts[$0.element]] }
            AIClient.chat(system: system, user: AIClient.jsonString(["items": items]), json: true, maxTokens: local ? min(4000, 400 + items.count * 120) : 8000) { [weak self] r in
                guard let self = self else { return }
                if bgt.cancelled { self.finishBg(bgt); return }
                switch r {
                case .failure(let e):
                    self.finishBg(bgt)
                    self.message = e.text
                case .success(let s):
                    if let arr = AIClient.parseJSON(s)?["items"] as? [[String: Any]] {
                        let nums = arr.map { aiNum($0["i"]).map { Int($0) } }
                        let byOrder = arr.count == idx.count && !nums.allSatisfy { n in n.map { $0 >= 1 && $0 <= idx.count } ?? false }
                        for (j, it) in arr.enumerated() {
                            let pos = byOrder ? j : ((nums[j] ?? 0) - 1)
                            guard pos >= 0, pos < idx.count else { continue }
                            if let t = it["t"] as? String { results.items[idx[pos]] = t }
                            else if let a = it["t"] as? [String] { results.items[idx[pos]] = a.joined(separator: " ") }
                        }
                    }
                    step(k + 1)
                }
            }
        }
        step(0)
    }

    // MARK: монтаж командой

    func aiCommand() {
        if AIAssistant.needSetup() { return }
        let al = NSAlert()
        al.messageText = T("Команда монтажёру")
        al.informativeText = T("Опишите, что сделать со столом: убрать паузы, вырезать участок, добавить титр, поставить закладки. Помощник составит список действий, и вы подтвердите его.")
        let box = NSView(frame: NSRect(x: 0, y: 0, width: 440, height: 140))
        let field = NSTextField(frame: NSRect(x: 0, y: 36, width: 440, height: 74))
        field.placeholderString = T("Например: убери паузы длиннее полсекунды и добавь титр «Интервью» на 4 секунды в начале")
        field.cell?.wraps = true
        field.cell?.isScrollable = false
        box.addSubview(field)
        let examples = AIExamples(field: field)
        let pop = NSPopUpButton(frame: NSRect(x: 0, y: 112, width: 440, height: 24), pullsDown: false)
        pop.addItem(withTitle: T("Подставить пример…"))
        for e in AIExamples.list { pop.addItem(withTitle: e) }
        pop.target = examples
        pop.action = #selector(AIExamples.pick(_:))
        box.addSubview(pop)
        let speech = NSButton(checkboxWithTitle: T("Учесть речь выбранного клипа (будет распознана)"), target: nil, action: nil)
        speech.frame = NSRect(x: 0, y: 6, width: 440, height: 22)
        speech.isEnabled = selected.map { $0.kind == .video || $0.kind == .audio } ?? false
        box.addSubview(speech)
        al.accessoryView = box
        al.addButton(withTitle: T("Составить"))
        al.addButton(withTitle: T("Отмена"))
        al.window.initialFirstResponder = field
        guard al.runModal() == .alertFirstButtonReturn else { return }
        let request = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !request.isEmpty else { return }
        if speech.state == .on, let c = selected {
            aiTranscribe(c) { [weak self] words in self?.aiAskCommand(request, transcript: self?.aiTranscriptText(words)) }
        } else {
            aiAskCommand(request, transcript: nil)
        }
    }

    /// Описание стола для помощника: клипы под короткими номерами c1, c2… (время — секунды стола)
    private func aiContext(tags: inout [String: UUID]) -> String {
        let all = project.clips.sorted { ($0.track, $0.start) < ($1.track, $1.start) }.prefix(250)
        let scopeAll = selectedIDs.isEmpty      // ничего не выделено: рабочий набор — весь стол, у всех клипов стоит selected
        var arr: [[String: Any]] = []
        for (n, c) in all.enumerated() {
            let tag = "c\(n + 1)"
            tags[tag] = c.id
            var d: [String: Any] = ["id": tag, "kind": c.kind.rawValue, "track": MTracks.name(c.track),
                                    "start": aiRound1(c.start), "end": aiRound1(c.end)]
            if !c.name.isEmpty { d["name"] = String(c.name.prefix(40)) }
            if c.kind == .title, !c.text.isEmpty { d["text"] = String(c.text.prefix(60)) }
            if c.speed != 1 { d["speed"] = c.speed }
            if abs(c.volume - 1) > 0.001 { d["volume"] = aiRound1(c.volume * 100) / 100 }
            if c.muted { d["muted"] = true }
            if scopeAll || selectedIDs.contains(c.id) { d["selected"] = true }
            arr.append(d)
        }
        let end = project.clips.map { $0.end }.max() ?? 0
        return AIClient.jsonString(["playhead": aiRound1(playhead), "duration": aiRound1(end), "scope": scopeAll ? "all" : "selection", "clips": arr])
    }

    private func aiAskCommand(_ request: String, transcript: String?) {
        if Self.aiIsSlideshow(request) { aiSlideshow(); return }      // готовый сценарий, модель не нужна
        AISel.ids = selectedIDs.isEmpty ? project.clips.map { $0.id } : selectedIDs      // рабочий набор: выделенное, а если ничего не выделено — весь стол
        var tags: [String: UUID] = [:]
        let ctx = aiContext(tags: &tags)
        let tagMap = tags
        AISel.tags = tags
        var system = """
        Ты помощник видеомонтажёра в программе «Монтаж». Тебе дают описание стола (клипы и время в секундах), иногда расшифровку речи выбранного клипа, и просьбу пользователя. \
        Делай только то, что просил пользователь: никаких лишних операций «в придачу» (субтитры, титры, переходы, музыка), если о них не сказано. Рабочий набор: клипы с "selected":true. Если пользователь выделил клипы, это только они ("scope":"selection"); если ничего не выделено, selected стоит у всех клипов стола ("scope":"all"), и просьба относится ко всему столу, если в ней не названы другие клипы, время или дорожки.
        Верни ТОЛЬКО JSON вида {"note":"короткое пояснение по-русски","ops":[ ... ]}.
        Допустимые операции (поле op):
        {"op":"cut","clip":"c1","ranges":[[от,до],...]} — вырезать участки (секунды стола) из клипа, остальное сдвигается вплотную;
        {"op":"keep","clip":"c1","ranges":[[от,до],...]} — оставить в клипе только эти участки, остальное вырезать;
        {"op":"pauses","clip":"c1","min":0.6} — вырезать паузы (тишину) длиннее min секунд;
        {"op":"delete","clip":"c1","close":true} — удалить клип (close — сдвинуть правые клипы дорожки);
        {"op":"set","clip":"c1","volume":1.0,"muted":false,"opacity":1.0,"fadeIn":0.5,"fadeOut":0.5,"speed":1.5} — изменить свойства, указывай только нужные (speed — только у клипа без связанных);
        {"op":"move","clip":"c1","to":12.0} — перенести клип на другое время стола;
        {"op":"title","text":"Текст","at":0,"dur":4,"pos":"bottom"} — добавить титр (pos: top, center, bottom);
        {"op":"marker","at":12.0,"text":"Название"} — закладка на столе.
        Правила: ссылайся только на id из описания стола; времена — секунды стола; не придумывай операций вне списка; \
        если просьбу выполнить нельзя, верни пустой список ops и объясни в note. Операции выполняются по порядку; после cut, keep, pauses и delete клип заменяется, и ссылаться на него дальше нельзя.
        """
        system += aiExtraOpsPrompt(request)
        var user = "Стол:\n\(ctx)\n"
        if let t = transcript { user += "\nРасшифровка выбранного клипа:\n\(String(t.prefix(60000)))\n" }
        user += "\nПросьба: \(request)"
        busyText = T("Помощник думает…"); busyCancellable = true
        let tok = self.busyEpoch
        AIClient.chat(system: system, user: user, json: true) { [weak self] r in
            guard let self = self else { return }
            guard tok == self.busyEpoch else { return }
            self.busyText = nil
            switch r {
            case .failure(let e): self.message = e.text
            case .success(let s):
                guard let obj = AIClient.parseJSON(s) else { self.message = T("Не удалось разобрать ответ помощника"); return }
                var ops: [AIOp] = []
                for o in (obj["ops"] as? [[String: Any]]) ?? [] {
                    guard let k = o["op"] as? String else { continue }
                    ops.append(AIOp(kind: k, clip: (o["clip"] as? String).flatMap { tagMap[$0] }, data: o))
                }
                var note = obj["note"] as? String ?? ""
                // сборка берёт все подходящие файлы библиотеки, если пользователь не ограничил число: модель любит выбрать только часть
                for i in ops.indices where ops[i].kind == "assemble" {
                    if let f = ops[i].data["files"] as? [String] { ops[i].data["files"] = self.aiAssembleFiles(f, request: request) }
                }
                // страховка: просьба «сделай ролик из фото/видео библиотеки» с пустого стола ясна и без модели, а маленькие модели иногда отвечают «нет выделенных клипов»
                if !ops.contains(where: { $0.kind == "assemble" }), let files = self.aiAssembleIntent(request) {
                    if ops.isEmpty { note = "" }
                    ops.insert(AIOp(kind: "assemble", clip: nil, data: ["op": "assemble", "files": files]), at: 0)
                }
                self.aiConfirm(ops, note: note)
            }
        }
    }

    private func aiDescribe(_ op: AIOp) -> String? {
        let name = op.clip.flatMap { clip($0) }.map { "«" + ($0.name.isEmpty ? $0.kind.rawValue : $0.name) + "»" } ?? ""
        func ranges() -> [(Double, Double)] { aiRanges(op.data["ranges"]) }
        switch op.kind {
        case "cut":
            guard op.clip != nil, !ranges().isEmpty else { return nil }
            let total = ranges().reduce(0) { $0 + max(0, $1.1 - $1.0) }
            return String(format: T("Вырезать из %@ участков: %d (%.1f с)"), name, ranges().count, total)
        case "keep":
            guard op.clip != nil, !ranges().isEmpty else { return nil }
            return String(format: T("Оставить в %@ участков: %d, остальное вырезать"), name, ranges().count)
        case "pauses":
            guard op.clip != nil else { return nil }
            return String(format: T("Убрать паузы длиннее %.1f с в %@"), aiNum(op.data["min"]) ?? 0.6, name)
        case "delete":
            guard op.clip != nil else { return nil }
            return String(format: T("Удалить %@"), name)
        case "set":
            guard op.clip != nil else { return nil }
            var parts: [String] = []
            if let v = aiNum(op.data["volume"]) { parts.append(String(format: T("громкость %d%%"), Int((v * 100).rounded()))) }
            if let m = op.data["muted"] as? Bool { parts.append(m ? T("без звука") : T("со звуком")) }
            if let v = aiNum(op.data["opacity"]) { parts.append(String(format: T("непрозрачность %d%%"), Int((v * 100).rounded()))) }
            if let v = aiNum(op.data["fadeIn"]) { parts.append(String(format: T("появление %.1f с"), v)) }
            if let v = aiNum(op.data["fadeOut"]) { parts.append(String(format: T("затухание %.1f с"), v)) }
            if let v = aiNum(op.data["speed"]) { parts.append(String(format: T("скорость ×%.2f"), v)) }
            guard !parts.isEmpty else { return nil }
            return String(format: T("Изменить %@: %@"), name, parts.joined(separator: ", "))
        case "move":
            guard op.clip != nil, let to = aiNum(op.data["to"]) else { return nil }
            return String(format: T("Перенести %@ на %@"), name, aiClock(to))
        case "title":
            guard let text = op.data["text"] as? String, !text.isEmpty else { return nil }
            return String(format: T("Добавить титр «%@» на %@"), text, aiClock(aiNum(op.data["at"]) ?? 0))
        case "marker":
            guard let at = aiNum(op.data["at"]) else { return nil }
            return String(format: T("Закладка «%@» на %@"), (op.data["text"] as? String) ?? "", aiClock(at))
        default:
            return aiDescribeExtra(op)
        }
    }

    private func aiRanges(_ v: Any?) -> [(Double, Double)] {
        var out: [(Double, Double)] = []
        for r in (v as? [[Any]]) ?? [] {
            if r.count >= 2, let a = aiNum(r[0]), let b = aiNum(r[1]), b > a { out.append((a, b)) }
        }
        return out.sorted { $0.0 < $1.0 }
    }

    func aiConfirm(_ ops: [AIOp], note: String) {
        let lines = ops.compactMap { aiDescribe($0) }
        let al = NSAlert()
        al.messageText = T("Команда монтажёру")
        if lines.isEmpty {
            al.informativeText = note.isEmpty ? T("Помощник не предложил действий.") : note
            al.addButton(withTitle: T("Закрыть"))
            al.runModal()
            return
        }
        al.informativeText = (note.isEmpty ? "" : note + "\n\n") + lines.map { "• " + $0 }.joined(separator: "\n")
        al.addButton(withTitle: T("Выполнить"))
        al.addButton(withTitle: T("Отмена"))
        guard al.runModal() == .alertFirstButtonReturn else { return }
        aiRun(ops)
    }

    /// Пункт меню «Видео обработка»: та же операция, что и по команде словами, без списка на подтверждение; рабочий набор — выделенное или весь стол
    func aiQuick(_ kind: String, _ data: [String: Any] = [:]) {
        guard busyText == nil else { return }
        var d = data
        d["op"] = kind
        AISel.ids = selectedIDs.isEmpty ? project.clips.map { $0.id } : selectedIDs
        aiRun([AIOp(kind: kind, clip: nil, data: d)])
    }

    func aiRun(_ ops: [AIOp]) {
        let st = AIRunState()
        AISel.reason = nil
        let scenario = AISel.scenario, epoch = busyEpoch
        func finish() {
            busyText = nil
            busyProgress = nil
            AISel.scenario = nil; AISel.stepPrefix = nil
            // что именно не выполнилось, названо в итоге: видно, на каком шаге плана остановилось
            let names: [String: String] = ["assemble": T("сборка"), "transition": T("переход"), "kenburns": T("Кен Бёрнс"), "music": T("музыка"), "fadelast": T("затемнение"), "photos": T("фото к ролику"), "hide": T("размытие"),
                                           "collage": T("коллаж"), "matchlook": T("выравнивание"), "reframe": T("кадр"), "smartfit": T("вписывание по объекту"), "cutmarks": T("резка по закладкам"), "beatcut": T("склейки под ритм"), "duck": T("дакинг"), "run": T("функция")]
            let what = st.skippedKinds.map { names[$0] ?? $0 }.joined(separator: ", ")
            // всё выполнено — результат и так виден на столе, окно об успехе не нужно; окно — только если что-то пропущено или не получилось (с причиной)
            if st.skipped == 0, st.done > 0, AISel.reason == nil { return }
            message = st.skipped == 0 ? String(format: T("Выполнено действий: %d"), st.done) + (AISel.reason.map { " (" + $0 + ")" } ?? "")
                                      : String(format: T("Выполнено действий: %d, пропущено: %d"), st.done, st.skipped) + " (" + what + ")" + (AISel.reason.map { ": " + $0 } ?? "")
            AISel.reason = nil
        }
        func next() {
            // сценарий отменили кнопкой «Отмена»: дальше не идём
            if scenario != nil, epoch != busyEpoch { AISel.scenario = nil; AISel.stepPrefix = nil; return }
            guard st.index < ops.count else { finish(); return }
            let op = ops[st.index]
            st.index += 1
            if let sc = scenario {
                // ход сценария: «шаг N из M», полоса хода и «Отмена»; подписи шагов не переписывают этот префикс
                AISel.stepPrefix = String(format: T("«%@» · шаг %d из %d · "), sc, st.index, ops.count)
                busyText = AISel.stepPrefix! + T(Self.aiStepNames[op.kind] ?? op.kind)
                busyProgress = Double(st.index - 1) / Double(ops.count)
                busyCancellable = true
            }
            guard aiDescribe(op) != nil else { st.skipped += 1; st.skippedKinds.append(op.kind); next(); return }
            if let id = op.clip, st.dead.contains(id) || clip(id) == nil { st.skipped += 1; st.skippedKinds.append(op.kind); next(); return }
            if op.kind == "pauses", let id = op.clip, let c = clip(id) {
                let minLen = min(5, max(0.1, aiNum(op.data["min"]) ?? 0.6))
                busyText = (AISel.stepPrefix ?? "") + T("Ищу паузы…")
                busyCancellable = true
                let path = c.path, lo = c.inPoint, hi = c.outPoint
                let ptok = busyEpoch
                DispatchQueue.global(qos: .userInitiated).async { [weak self] in
                    let found = MSilence.detect(path: path, from: lo, to: hi, db: -35, minLen: minLen)
                    DispatchQueue.main.async {
                        guard let self = self else { return }
                        if ptok != self.busyEpoch { next(); return }      // «Отмена»: ход сценария остановится на следующем шаге
                        self.busyText = nil
                        if let found = found, !found.isEmpty {
                            self.selection = id
                            self.extra.removeAll()
                            self.applySilence(id, found, padding: 0.1)
                            st.dead.insert(id)
                            st.done += 1
                        } else { st.skipped += 1; st.skippedKinds.append(op.kind) }
                        next()
                    }
                }
                return
            }
            if op.kind == "matchlook" { aiMatchLook { ok in if ok { st.done += 1 } else { st.skipped += 1; st.skippedKinds.append(op.kind) }; next() }; return }
            if op.kind == "transition", op.clip == nil {
                if st.setTransitions { next(); return }
                st.setTransitions = true
            }
            if op.kind == "photos" { aiPhotosForClip(topic: op.data["topic"] as? String, each: aiNum(op.data["each"]), count: aiNum(op.data["count"]).map { Int($0) }, kenburns: (op.data["kenburns"] as? Bool) == true) { ok in if ok { st.done += 1 } else { st.skipped += 1; st.skippedKinds.append(op.kind) }; next() }; return }
            if op.kind == "beatcut" { aiBeatCut(op) { ok in if ok { st.done += 1 } else { st.skipped += 1; st.skippedKinds.append(op.kind) }; next() }; return }
            if op.kind == "cutmarks" { aiCutByMarks { ok in if ok { st.done += 1 } else { st.skipped += 1; st.skippedKinds.append(op.kind) }; next() }; return }
            if op.kind == "smartfit" { aiSmartFit(op) { ok in if ok { st.done += 1 } else { st.skipped += 1; st.skippedKinds.append(op.kind) }; next() }; return }
            if op.kind == "fadelast" { if aiFadeLast() { st.done += 1 } else { st.skipped += 1; st.skippedKinds.append(op.kind) }; next(); return }
            if op.kind == "music" { aiPickMusic(mood: op.data["mood"] as? String, fromCommand: true, auto: (op.data["auto"] as? Bool) == true) { ok in if ok { st.done += 1 } else { st.skipped += 1; st.skippedKinds.append(op.kind) }; next() }; return }
            if op.kind == "hide" { aiHide(op) { ok in if ok { st.done += 1 } else { st.skipped += 1; st.skippedKinds.append(op.kind) }; next() }; return }
            if op.kind == "duck" { aiDuck(op) { ok in if ok { st.done += 1 } else { st.skipped += 1; st.skippedKinds.append(op.kind) }; next() }; return }
            if op.kind == "run" { AISel.scenario = nil; AISel.stepPrefix = nil; busyProgress = nil; st.done += 1; busyText = nil; aiRunTool(op.data["tool"] as? String); return }      // готовая функция сама ведёт дальше
            if aiApply(op, dead: &st.dead) { st.done += 1 } else { st.skipped += 1; st.skippedKinds.append(op.kind) }
            next()
        }
        next()
    }

    /// Простая операция без ожидания. true — выполнена
    private func aiApply(_ op: AIOp, dead: inout Set<UUID>) -> Bool {
        switch op.kind {
        case "cut", "keep":
            guard let id = op.clip, let c = clip(id) else { return false }
            let given = aiRanges(op.data["ranges"])
            var cuts: [(Double, Double)] = []
            if op.kind == "cut" {
                cuts = given
            } else {
                var cur = c.start
                var merged: [(Double, Double)] = []
                for r in given {
                    let a = max(r.0, c.start), b = min(r.1, c.end)
                    guard b - a > 0.04 else { continue }
                    if let l = merged.last, a <= l.1 + 0.02 { merged[merged.count - 1].1 = max(l.1, b) } else { merged.append((a, b)) }
                }
                for r in merged { if r.0 - cur > 0.04 { cuts.append((cur, r.0)) }; cur = r.1 }
                if c.end - cur > 0.04 { cuts.append((cur, c.end)) }
                if merged.isEmpty { return false }
            }
            var found: [(Double, Double)] = []
            for (a, b) in cuts {
                let s = max(a, c.start), e = min(b, c.end)
                if e - s > 0.04 { found.append(((s - c.start) * c.speed, (e - c.start) * c.speed)) }
            }
            guard !found.isEmpty else { return false }
            selection = id
            extra.removeAll()
            applySilence(id, found, padding: 0)
            dead.insert(id)
            return true
        case "delete":
            guard let id = op.clip, clip(id) != nil else { return false }
            selection = id
            extra.removeAll()
            let ids = Set(expandedSelection().map { $0.id })
            if op.data["close"] as? Bool == true { deleteAndClose() } else { deleteSelected(ripple: false) }
            dead.formUnion(ids)
            return true
        case "set":
            guard let id = op.clip, let c = clip(id) else { return false }
            let linked = c.linkID != nil
            editClip(id) { m in
                if let v = aiNum(op.data["volume"]) { m.volume = min(1, max(0, v)) }
                if let b = op.data["muted"] as? Bool { m.muted = b }
                if let v = aiNum(op.data["opacity"]), m.kind == .video || m.kind == .image { m.opacity = min(1, max(0, v)) }
                if let v = aiNum(op.data["fadeIn"]) { m.fadeIn = min(10, max(0, v)) }
                if let v = aiNum(op.data["fadeOut"]) { m.fadeOut = min(10, max(0, v)) }
                if let v = aiNum(op.data["speed"]), !linked, m.kind == .video || m.kind == .audio {
                    m.speed = min(4, max(0.25, v))
                }
            }
            return true
        case "move":
            guard let id = op.clip, let c = clip(id), let to = aiNum(op.data["to"]) else { return false }
            let delta = max(0, to) - c.start
            let members = group(of: id)
            if members.contains(where: { isLocked($0) }) { warnLocked(); return false }
            checkpoint()
            let mids = Set(members.map { $0.id })
            let shift = max(delta, -(members.map { $0.start }.min() ?? 0))
            for i in project.clips.indices where mids.contains(project.clips[i].id) { project.clips[i].start += shift }
            return true
        case "title":
            guard let text = op.data["text"] as? String, !text.isEmpty else { return false }
            let at = max(0, aiNum(op.data["at"]) ?? playhead)
            let dur = min(60, max(0.5, aiNum(op.data["dur"]) ?? 4))
            let pos = (op.data["pos"] as? String) ?? "bottom"
            addTitle(at: at)
            guard let id = selection, let c = clip(id), c.kind == .title, c.text == T("Текст титра") else { return false }
            editClip(id) { m in
                m.text = text
                m.outPoint = dur
                m.textPos = pos == "top" ? 1 : (pos == "center" ? 4 : 7)
            }
            return true
        case "marker":
            guard let at = aiNum(op.data["at"]) else { return false }
            addTimelineMark(at: at, text: (op.data["text"] as? String) ?? "")
            return true
        default:
            return aiApplyExtra(op, dead: &dead)
        }
    }

    // MARK: лучшие моменты

    func aiHighlights() {
        if AIAssistant.needSetup() { return }
        guard let c = selected, c.kind == .video || c.kind == .audio else { message = T("Выберите клип с речью"); return }
        let al = NSAlert()
        al.messageText = T("Найти лучшие моменты")
        al.informativeText = T("Помощник прочитает расшифровку речи выбранного клипа и отметит самые яркие и важные моменты.")
        let box = NSView(frame: NSRect(x: 0, y: 0, width: 440, height: 84))
        let l1 = NSTextField(labelWithString: T("Итоговая длина, секунд"))
        l1.frame = NSRect(x: 0, y: 58, width: 230, height: 17)
        box.addSubview(l1)
        let fLen = NSTextField(frame: NSRect(x: 234, y: 55, width: 80, height: 22))
        fLen.stringValue = "60"
        box.addSubview(fLen)
        let l2 = NSTextField(labelWithString: T("О чём ролик, что важно (необязательно)"))
        l2.frame = NSRect(x: 0, y: 30, width: 440, height: 17)
        box.addSubview(l2)
        let fAbout = NSTextField(frame: NSRect(x: 0, y: 4, width: 440, height: 22))
        box.addSubview(fAbout)
        let hpick = aiAddLangRows(to: box, result: true)
        al.accessoryView = box
        al.addButton(withTitle: T("Найти"))
        al.addButton(withTitle: T("Отмена"))
        guard al.runModal() == .alertFirstButtonReturn else { return }
        let outLang = aiReadLangs(hpick)
        let target = min(900, max(10, Double(fLen.stringValue.replacingOccurrences(of: ",", with: ".")) ?? 60))
        let about = fAbout.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        let cid = c.id
        aiTranscribe(c) { [weak self] words in
            guard let self = self else { return }
            let cues = MSubs.group(words)
            let text = self.aiTranscriptText(words)
            guard !text.isEmpty else { self.message = T("В клипе не найдена речь"); return }
            if text.count > 90000 { self.message = T("Запись слишком длинная: выберите клип покороче"); return }
            let system = """
            Ты монтажёр. Тебе дают расшифровку речи с временем в секундах стола в строках вида «[от–до] текст». \
            Выбери самые яркие, важные и законченные по смыслу моменты так, чтобы вместе они составили примерно \(Int(target)) секунд. \
            Каждый момент 4–45 секунд, начинается с начала фразы и заканчивается концом фразы, моменты идут по порядку времени и не пересекаются. \
            Верни ТОЛЬКО JSON вида {"moments":[{"start":12.4,"end":31.0,"title":"коротко, о чём момент"}]}.
            """
            var user = "Расшифровка:\n\(text)"
            if !about.isEmpty { user += "\n\nО чём ролик и что важно: \(about)" }
            self.busyText = T("Ищу лучшие моменты…"); self.busyCancellable = true
            let tok = self.busyEpoch
            AIClient.chat(system: system + " " + self.aiLangRule(outLang), user: user, json: true) { [weak self] r in
                guard let self = self else { return }
                guard tok == self.busyEpoch else { return }
                self.busyText = nil
                switch r {
                case .failure(let e): self.message = e.text
                case .success(let s):
                    let arr = (AIClient.parseJSON(s)?["moments"] as? [[String: Any]]) ?? []
                    var moments: [(a: Double, b: Double, title: String)] = []
                    for m in arr {
                        guard let a0 = aiNum(m["start"]), let b0 = aiNum(m["end"]), b0 > a0, !cues.isEmpty else { continue }
                        // границы подтягиваем к границам реплик: момент не обрывает фразу
                        let a = cues.min { abs($0.start - a0) < abs($1.start - a0) }?.start ?? a0
                        let b = cues.min { abs($0.end - b0) < abs($1.end - b0) }?.end ?? b0
                        if b - a > 1 { moments.append((a, b, (m["title"] as? String) ?? "")) }
                    }
                    moments.sort { $0.a < $1.a }
                    var merged: [(a: Double, b: Double, title: String)] = []
                    for m in moments {
                        if let l = merged.last, m.a <= l.b + 0.3 { merged[merged.count - 1].b = max(l.b, m.b) } else { merged.append(m) }
                    }
                    guard !merged.isEmpty else { self.message = T("Помощник не нашёл подходящих моментов"); return }
                    self.aiShowMoments(merged, clipID: cid)
                }
            }
        }
    }

    private func aiShowMoments(_ moments: [(a: Double, b: Double, title: String)], clipID: UUID) {
        let total = moments.reduce(0) { $0 + ($1.b - $1.a) }
        let al = NSAlert()
        al.messageText = String(format: T("Найдено моментов: %d (%.0f с)"), moments.count, total)
        var lines = moments.prefix(14).map { "• \(aiClock($0.a))–\(aiClock($0.b))" + ($0.title.isEmpty ? "" : " — " + $0.title) }
        if moments.count > 14 { lines.append(String(format: T("…и ещё %d"), moments.count - 14)) }
        al.informativeText = lines.joined(separator: "\n")
        al.addButton(withTitle: T("Поставить закладки"))
        al.addButton(withTitle: T("Оставить только их"))
        al.addButton(withTitle: T("Отмена"))
        let r = al.runModal()
        if r == .alertFirstButtonReturn {
            for m in moments { addTimelineMark(at: m.a, text: m.title.isEmpty ? T("Момент") : m.title, color: 0) }   // голубой
            message = String(format: T("Закладок поставлено: %d"), moments.count)
        } else if r == .alertSecondButtonReturn {
            var dead = Set<UUID>()
            let op = AIOp(kind: "keep", clip: clipID, data: ["ranges": moments.map { [$0.a, $0.b] }])
            if aiApply(op, dead: &dead) { message = String(format: T("Оставлено моментов: %d"), moments.count) }
            else { message = T("Не удалось оставить моменты") }
        }
    }
}
