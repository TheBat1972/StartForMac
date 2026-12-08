// «Монтаж»: сценарий «Найти объекты и поставить закладки». В выбранных видеоклипах (или во всех на столе) просматриваются кадры
// средствами macOS (Vision), и там, где появляется выбранное — люди, лица, кошки и собаки, текст, штрихкоды, номера машин, транспорт,
// вода, деревья, небо, здания, еда — ставятся жёлтые закладки файла. Нейросеть не нужна.
import Foundation
import AppKit
import Vision

enum AIObjKind: String, CaseIterable {
    case people, faces, animals, text, codes, plates, vehicles, water, plants, sky, buildings, food

    var title: String {
        switch self {
        case .people: return T("Люди")
        case .faces: return T("Лица крупно")
        case .animals: return T("Кошки и собаки")
        case .text: return T("Текст (вывески, экраны, документы)")
        case .codes: return T("Штрихкоды и QR-коды")
        case .plates: return T("Номера машин")
        case .vehicles: return T("Транспорт")
        case .water: return T("Вода (море, река, озеро)")
        case .plants: return T("Деревья и растения")
        case .sky: return T("Небо")
        case .buildings: return T("Здания")
        case .food: return T("Еда")
        }
    }
    /// Короткое название для закладки
    var mark: String {
        switch self {
        case .people: return T("Люди")
        case .faces: return T("Лицо")
        case .animals: return T("Животное")
        case .text: return T("Текст")
        case .codes: return T("Штрихкод")
        case .plates: return T("Номер машины")
        case .vehicles: return T("Транспорт")
        case .water: return T("Вода")
        case .plants: return T("Растения")
        case .sky: return T("Небо")
        case .buildings: return T("Здания")
        case .food: return T("Еда")
        }
    }
    /// Слова в названии класса Vision (VNClassifyImageRequest) для видов, которые находятся по классификации кадра
    var classTokens: [String] {
        switch self {
        case .vehicles: return ["car", "vehicle", "truck", "bus", "motorcycle", "bicycle", "train", "airplane", "aircraft", "boat", "ship"]
        case .water: return ["water", "sea", "ocean", "lake", "river", "beach", "waterfall"]
        case .plants: return ["tree", "plant", "flower", "forest", "grass", "garden"]
        case .sky: return ["sky", "cloud", "sunset", "sunrise"]
        case .buildings: return ["building", "house", "skyscraper", "church", "castle", "tower"]
        case .food: return ["food", "meal", "dish", "fruit", "vegetable", "drink"]
        default: return []
        }
    }
    var heavy: Bool { self == .text || self == .plates }

    /// Основы слов, по которым вид узнаётся в написанном запросе
    var stems: [String] {
        switch self {
        case .people: return ["люди", "людей", "человек", "прохож", "фигур", "персон", "people", "person", "human"]
        case .faces: return ["лиц", "face"]
        case .animals: return ["собак", "собач", "кошк", "кот ", "коты", "котов", "кошач", "животн", "питом", "пёс", "пса", "псы", "щенк", "котен", "котён", "dog", "cat", "animal", "pet"]
        case .text: return ["текст", "надпис", "вывеск", "экран", "документ", "букв", "титр", "text", "sign", "screen"]
        case .codes: return ["штрих", "qr", "кюар", "barcode"]
        case .plates: return ["номер", "госномер", "plate"]
        case .vehicles: return ["машин", "авто", "транспорт", "грузов", "автобус", "велосипед", "мотоцикл", "поезд", "самолёт", "самолет", "лодк", "корабл", "катер", "car", "vehicle", "truck", "bus", "bike"]
        case .water: return ["вод", "мор", "рек", "озер", "озёр", "пляж", "океан", "водопад", "water", "sea", "river", "lake", "beach"]
        case .plants: return ["дерев", "растен", "цвет", "лес", "трав", "сад", "куст", "tree", "plant", "flower", "forest"]
        case .sky: return ["неб", "облак", "закат", "рассвет", "sky", "cloud", "sunset"]
        case .buildings: return ["здани", "дом", "небоскр", "церков", "храм", "замок", "башн", "building", "house"]
        case .food: return ["еда", "еды", "блюд", "фрукт", "овощ", "напит", "food", "meal", "dish"]
        }
    }

    /// Какие виды узнаются в одной фразе запроса
    static func parse(_ phrase: String) -> [AIObjKind] {
        let p = " " + phrase.lowercased().trimmingCharacters(in: .whitespaces) + " "
        return AIObjKind.allCases.filter { k in k.stems.contains { p.contains($0) } }
    }

    /// По этим видам можно построить маску (человек, животное)
    var maskable: Bool { self == .people || self == .faces || self == .animals }

    /// Сколько таких объектов в кадре (0 — нет) и центр самого крупного из них (доли кадра, от левого верхнего угла)
    func count(_ cg: CGImage, classes: [(String, Float)]) -> (n: Int, pt: [Double]?) {
        let handler = VNImageRequestHandler(cgImage: cg, options: [:])
        func biggest(_ b: [AIHideBox]) -> [Double]? {
            b.max { $0.w * $0.h < $1.w * $1.h }.map { [$0.x, $0.y] }
        }
        switch self {
        case .people:
            let r = VNDetectHumanRectanglesRequest()
            try? handler.perform([r])
            let list = (r.results ?? []).filter { $0.boundingBox.height > 0.15 }
            let big = list.max { $0.boundingBox.width * $0.boundingBox.height < $1.boundingBox.width * $1.boundingBox.height }
            return (list.count, big.map { [Double($0.boundingBox.midX), Double(1 - $0.boundingBox.midY)] })
        case .faces:
            let f = AIHideDetect.faces(cg).filter { $0.w > 0.06 }
            return (f.count, biggest(f))
        case .animals:
            let a = AIHideDetect.animals(cg)
            return (a.count, biggest(a))
        case .text:
            return (AIHideDetect.text(cg).count, nil)
        case .codes:
            return (AIHideDetect.codes(cg).count, nil)
        case .plates:
            return (AIHideDetect.plates(cg).count, nil)
        default:
            let toks = classTokens
            return (classes.contains { c in c.1 > 0.5 && toks.contains { c.0.lowercased().contains($0) } } ? 1 : 0, nil)
        }
    }
}

extension MontageModel {
    /// Окно запроса: человек пишет словами, что искать («собаки, люди, текст, море»)
    private func aiObjectsDialog() -> String? {
        let al = NSAlert()
        al.messageText = T("Найти объекты и поставить закладки")
        al.informativeText = T("Напишите, что искать в кадрах выбранных клипов (или всех клипов стола), через запятую. Там, где это появляется, встанет жёлтая закладка файла.\n\nБез нейросети находятся: люди, лица, кошки и собаки, текст и вывески, штрихкоды и QR-коды, номера машин, транспорт, вода, деревья и растения, небо, здания, еда. Всё остальное («красная машина», «человек в куртке») ищет помощник ИИ, если он видит картинки.")
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 380, height: 24))
        field.placeholderString = T("например: собаки, люди, текст, море")
        field.stringValue = UserDefaults.standard.string(forKey: "mt.objects.query") ?? ""
        al.accessoryView = field
        al.addButton(withTitle: T("Найти"))
        al.addButton(withTitle: T("Отмена"))
        al.window.initialFirstResponder = field
        al.layout()
        al.window.makeFirstResponder(field)
        field.currentEditor()?.selectAll(nil)      // прошлый запрос выделен: новый ввод заменяет его, а не дописывается
        guard al.runModal() == .alertFirstButtonReturn else { return nil }
        let q = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        UserDefaults.standard.set(q, forKey: "mt.objects.query")
        if q.isEmpty { message = T("Ничего не написано"); return nil }
        return q
    }

    /// Запрос → (виды для Vision, фразы для помощника)
    private func aiObjectsSplit(_ q: String) -> (kinds: [AIObjKind], rest: [String]) {
        var kinds: [AIObjKind] = [], rest: [String] = []
        let parts = q.replacingOccurrences(of: " и ", with: ",").replacingOccurrences(of: " а также ", with: ",")
            .components(separatedBy: CharacterSet(charactersIn: ",;\n/"))
            .map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        for p in parts {
            let k = AIObjKind.parse(p)
            // «красная машина»: слово из запроса узнано, но есть уточнение — оставляем помощнику; простая фраза идёт в Vision
            let words = p.split(separator: " ").count
            if !k.isEmpty && words <= 2 { for x in k where !kinds.contains(x) { kinds.append(x) } }
            else { rest.append(p) }
        }
        return (kinds, rest)
    }

    func aiObjectsScenario() {
        let sel = selectedClips.filter { $0.kind == .video && $0.off != true && $0.outPoint > $0.inPoint }
        let clips = sel.isEmpty ? project.clips.filter { $0.kind == .video && $0.off != true && $0.outPoint > $0.inPoint } : sel
        guard !clips.isEmpty else { message = T("Выберите видеоклипы"); return }
        guard let tools = ToolsManager.shared.tools else { message = T("Нужен ffmpeg: он ещё не найден"); return }
        let title = T("Ищу объекты…")
        guard !bgBusy(title: title) else { message = T("Этот поиск уже идёт — ход слева внизу"); return }
        guard let query = aiObjectsDialog() else { return }
        let split = aiObjectsSplit(query)
        let kinds = split.kinds
        var rest = split.rest
        if !rest.isEmpty, !(AICfg.canSee && AIClient.ready) {
            if kinds.isEmpty { message = AICfg.canSee ? T("Для такого запроса нужен помощник ИИ: настройте его") : AICfg.cannotSeeHint; return }
            message = String(format: T("Без помощника ИИ не поняты запросы: %@"), rest.joined(separator: ", "))
            rest = []
        }
        let ask = rest
        let askClips = clips.sorted { $0.start < $1.start }.map { (path: $0.path, name: $0.name.isEmpty ? URL(fileURLWithPath: $0.path).lastPathComponent : $0.name, lo: $0.inPoint, hi: $0.outPoint) }
        if kinds.isEmpty {
            let task = startBg(title)
            task.progress = 0
            task.detail = T("помощник") + ": " + ask.joined(separator: ", ")
            aiObjectsAssistant(askClips, phrases: ask, already: 0, task: task, base: 0)
            return
        }
        struct Job { var path: String, name: String, inPoint: Double, outPoint: Double, speed: Double }
        let jobs = clips.sorted { $0.start < $1.start }.prefix(12).map {
            Job(path: $0.path, name: $0.name.isEmpty ? URL(fileURLWithPath: $0.path).lastPathComponent : $0.name, inPoint: $0.inPoint, outPoint: $0.outPoint, speed: $0.speed)
        }
        // в фоне: ход и отмена слева внизу, монтаж не останавливается; ход общий на оба этапа (кадры Vision и помощник)
        let task = startBg(title)
        task.progress = 0
        let vw = ask.isEmpty ? 1.0 : 0.3          // доля хода на этап Vision: помощник медленнее, ему остаётся больше
        let t0 = Date()
        // что ищет Vision и что отдано помощнику: видно в строке хода
        let plan = ([kinds.isEmpty ? "" : "Vision: " + kinds.map { $0.mark }.joined(separator: ", "), ask.isEmpty ? "" : T("помощник") + ": " + ask.joined(separator: ", ")]).filter { !$0.isEmpty }.joined(separator: " · ")
        let ffmpeg = tools.ffmpeg
        let needClasses = kinds.contains { !$0.classTokens.isEmpty }
        let width = kinds.contains { $0.heavy } ? 1600 : 960
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            guard let model = self else { return }
            var found: [(path: String, time: Double, text: String, obj: String?, pt: [Double]?)] = []
            for (ji, j) in jobs.enumerated() {
                if task.cancelled { DispatchQueue.main.async { model.finishBg(task) }; return }
                let span = j.outPoint - j.inPoint
                // шаг между кадрами: не чаще секунды и не больше ~120 кадров на клип
                let step = max(1.0, span / 120)
                let dir = FileManager.default.temporaryDirectory.appendingPathComponent("montage-objects-\(UUID().uuidString)")
                defer { try? FileManager.default.removeItem(at: dir) }
                let n = MVision.extractFrames(ffmpeg: ffmpeg, path: j.path, from: j.inPoint, span: span, fps: 1 / step, width: width, dir: dir)
                var counts: [AIObjKind: [Int]] = [:]
                var points: [AIObjKind: [[Double]?]] = [:]
                for i in 0..<n {
                    if i % 4 == 0 {
                        if task.cancelled { DispatchQueue.main.async { model.finishBg(task) }; return }
                        let pr = (Double(ji) + Double(i) / Double(max(1, n))) / Double(jobs.count)
                        DispatchQueue.main.async {
                            task.progress = pr * vw
                            task.detail = [plan, String(format: T("клип %d из %d"), ji + 1, jobs.count), MontageModel.eta(since: t0, done: pr * vw)].filter { !$0.isEmpty }.joined(separator: " · ")
                        }
                    }
                    guard let img = MVision.image(dir.appendingPathComponent(String(format: "f%05d.jpg", i))) else {
                        for k in kinds { counts[k, default: []].append(0); points[k, default: []].append(nil) }
                        continue
                    }
                    var classes: [(String, Float)] = []
                    if needClasses {
                        let r = VNClassifyImageRequest()
                        try? VNImageRequestHandler(cgImage: img, options: [:]).perform([r])
                        classes = (r.results ?? []).map { ($0.identifier, $0.confidence) }
                    }
                    for k in kinds { let r = k.count(img, classes: classes); counts[k, default: []].append(r.n); points[k, default: []].append(r.pt) }
                }
                // ряды кадров, где вид есть (один пропуск прощается); закладка — в начале ряда; одиночное срабатывание годится только в коротком клипе
                for k in kinds {
                    let c = counts[k] ?? []
                    var i = 0
                    while i < c.count {
                        if c[i] == 0 { i += 1; continue }
                        var e = i, mx = c[i], miss = 0
                        var j2 = i + 1
                        while j2 < c.count {
                            if c[j2] > 0 { e = j2; mx = max(mx, c[j2]); miss = 0 } else { miss += 1; if miss > 1 { break } }
                            j2 += 1
                        }
                        if e > i || span < 3 * step || n <= 2 {
                            let t = j.inPoint + Double(i) * step
                            let label = (k == .people || k == .animals || k == .text) && mx > 1 ? "\(k.mark) (\(mx))" : k.mark
                            found.append((j.path, t, label, k.maskable ? k.rawValue : nil, k.maskable ? (points[k]?[i] ?? nil) : nil))
                        }
                        i = e + 1
                    }
                }
            }
            let result = found
            DispatchQueue.main.async {
                if task.cancelled { model.finishBg(task); return }
                guard !result.isEmpty else {
                    if !ask.isEmpty { model.aiObjectsAssistant(askClips, phrases: ask, already: 0, task: task, base: vw) }
                    else { model.finishBg(task); model.message = T("Выбранное в кадрах не найдено") }
                    return
                }
                model.checkpoint()
                var added = 0
                for f in result {
                    guard let idx = model.project.media.firstIndex(where: { $0.path == f.path }) else { continue }
                    var arr = model.project.media[idx].marks ?? []
                    if arr.contains(where: { abs($0.time - f.time) < 0.5 && $0.text == f.text }) { continue }
                    var mk = MMark(time: max(0, f.time), text: f.text)
                    if f.pt != nil { mk.obj = f.obj; mk.pt = f.pt }      // голубая закладка: по ней можно построить маску
                    arr.append(mk)
                    arr.sort { $0.time < $1.time }
                    model.project.media[idx].marks = arr
                    added += 1
                }
                if !ask.isEmpty { model.aiObjectsAssistant(askClips, phrases: ask, already: added, task: task, base: vw); return }
                model.finishBg(task)
                model.message = added > 0 ? String(format: T("Закладок файла поставлено: %d"), added) : T("Эти закладки уже стоят")
            }
        }
    }

    /// То, что Vision не умеет («красная машина», «человек в куртке»): помощник, который видит картинки, смотрит кадры клипов
    private func aiObjectsAssistant(_ clips: [(path: String, name: String, lo: Double, hi: Double)], phrases: [String], already: Int, task: MBgTask, base: Double) {
        var seen = Set<String>()
        let list = clips.filter { seen.insert($0.path).inserted }.prefix(4)
        let want = phrases.joined(separator: "; ")
        var total = already
        let t1 = Date()
        func finish() {
            finishBg(task)
            if task.cancelled { return }
            message = total > 0 ? String(format: T("Закладок файла поставлено: %d"), total) : T("Выбранное в кадрах не найдено")
        }
        let items = Array(list)
        func next(_ i: Int) {
            if i >= items.count { finish(); return }
            let c = items[i]
            guard let mid = media(path: c.path)?.id else { next(i + 1); return }
            let n = AICfg.visionIsLocal ? min(8, max(3, Int((c.hi - c.lo) / 6))) : min(12, max(4, Int((c.hi - c.lo) / 4)))
            let times = AIFrames.evenTimes(from: c.lo, to: c.hi, count: n)
            if task.cancelled { finishBg(task); return }
            task.detail = T("помощник") + ": " + want + " · " + String(format: T("клип %d из %d"), i + 1, items.count)
            DispatchQueue.global(qos: .userInitiated).async { [weak self] in
                var frames: [Data] = [], used: [Double] = []
                for t in times { if let d = AIFrames.extract(path: c.path, times: [t], side: AICfg.visionIsLocal ? 512 : 768).first { frames.append(d); used.append(t) } }
                DispatchQueue.main.async {
                    guard let self = self else { return }
                    if task.cancelled { self.finishBg(task); return }
                    guard !frames.isEmpty else { next(i + 1); return }
                    let system = """
                    Ты ищешь в видео то, что просит монтажёр. К запросу приложены кадры одного ролика по порядку. Найди кадры, где есть: \(want). \
                    Для каждого такого кадра коротко (до 8 слов) напиши, что именно найдено и где. Если искомого в кадре нет, этот кадр пропусти. Ничего не выдумывай. \
                    Верни ТОЛЬКО JSON вида {"marks":[{"n":номер кадра с единицы,"text":"что найдено"}]}; если нигде нет — {"marks":[]}.
                    """
                    let per = AICfg.visionIsLocal ? 3 : max(1, frames.count)
                    var checkpointed = false
                    func step(_ st: Int) {
                        if st >= frames.count { next(i + 1); return }
                        if task.cancelled { self.finishBg(task); return }
                        // честный ход: доля растёт только по мере ответов помощника, а не заранее
                        let pr = base + (1 - base) * (Double(i) + Double(st) / Double(frames.count)) / Double(items.count)
                        task.progress = min(0.99, pr)
                        task.detail = [T("помощник") + ": " + want, String(format: T("клип %d из %d, кадры %d из %d"), i + 1, items.count, st, frames.count), MontageModel.eta(since: t1, done: max(0, (pr - base) / max(0.01, 1 - base)))].filter { !$0.isEmpty }.joined(separator: " · ")
                        let en = min(st + per, frames.count)
                        let part = Array(frames[st..<en]), partTimes = Array(used[st..<en])
                        let user = "Файл: \(URL(fileURLWithPath: c.path).lastPathComponent)\nМоменты кадров (секунды от начала файла): " + partTimes.map { String(format: "%.1f", $0) }.joined(separator: ", ")
                        self.aiAsk(system: system, user: user, busy: String(format: T("Ищу в кадрах: %@…"), c.name), maxTokens: AICfg.visionIsLocal ? 500 : 2000, images: part, onFail: { [weak self] in self?.finishBg(task) }, bg: task) { [weak self] obj in
                            guard let self = self, let idx = self.project.media.firstIndex(where: { $0.id == mid }) else { return }
                            var add: [MMark] = []
                            for m in (obj["marks"] as? [[String: Any]]) ?? [] {
                                guard let k = aiNum(m["n"]).map({ Int($0) }), k >= 1, k <= partTimes.count,
                                      let text = m["text"] as? String, !text.trimmingCharacters(in: .whitespaces).isEmpty else { continue }
                                add.append(MMark(time: max(0, partTimes[k - 1]), text: text.trimmingCharacters(in: .whitespacesAndNewlines)))
                            }
                            if !add.isEmpty {
                                if !checkpointed { self.checkpoint(); checkpointed = true }
                                var arr = self.project.media[idx].marks ?? []
                                arr += add
                                arr.sort { $0.time < $1.time }
                                self.project.media[idx].marks = arr
                                total += add.count
                            }
                            step(en)
                        }
                    }
                    step(0)
                }
            }
        }
        next(0)
    }
}
