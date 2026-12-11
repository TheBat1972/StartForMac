import Foundation
import AppKit
import Vision
import CoreGraphics

/// Помощник: «размыть лица» и «размыть номера». Кадры выбранных клипов (а без выбора — всего стола) просматриваются через Vision:
/// лица — детектором лиц, номера — распознаванием текста с отбором строк, похожих на автомобильный номер. Найденное связывается
/// по кадрам в дорожки, и на каждую дорожку встаёт слой «Скрытие области» с движущейся рамкой (размытие или мозаика).
struct AIHideBox { var x: Double, y: Double, w: Double, h: Double }      // центр и размер в долях кадра, y — сверху вниз

/// Что скрывать: лица, автомобильные номера, текст (вывески, экраны, документы), штрихкоды и QR-коды, животные
enum AIHideKind {
    case faces, plates, text, codes, animals
    init(_ what: String?) {
        switch (what ?? "faces").lowercased() {
        case "plates", "plate", "number", "numbers": self = .plates
        case "text", "texts", "sign", "signs", "screen", "screens", "document", "documents": self = .text
        case "codes", "code", "barcode", "barcodes", "qr": self = .codes
        case "animals", "animal", "pets", "pet", "dogs", "cats": self = .animals
        default: self = .faces
        }
    }
    /// мелкие цели: кадры крупнее и реже, дорожки терпят больше пропусков
    var small: Bool { self != .faces && self != .animals }
    var ellipse: Bool { self == .faces }
    var power: Double { self == .faces ? 0.91 : 0.7 }      // лица скрываются на 30% сильнее остального (0,7 × 1,3)
    var feather: Double { self == .faces ? 0.3 : (self == .animals ? 0.2 : 0.1) }
    var searchTitle: String {
        switch self {
        case .faces: return T("Ищу лица…")
        case .plates: return T("Ищу автомобильные номера…")
        case .text: return T("Ищу текст…")
        case .codes: return T("Ищу штрихкоды…")
        case .animals: return T("Ищу животных…")
        }
    }
    var notFound: String {
        switch self {
        case .faces: return T("Лица не найдены")
        case .plates: return T("Автомобильные номера не найдены")
        case .text: return T("Текст не найден")
        case .codes: return T("Штрихкоды не найдены")
        case .animals: return T("Животные не найдены")
        }
    }
    var placedFormat: String {
        switch self {
        case .faces: return T("Скрыто лиц: %d")
        case .plates: return T("Скрыто номеров: %d")
        case .text: return T("Скрыто участков с текстом: %d")
        case .codes: return T("Скрыто штрихкодов: %d")
        case .animals: return T("Скрыто животных: %d")
        }
    }
    var describeFormat: String {
        switch self {
        case .faces: return T("Скрыть лица на клипах: %d")
        case .plates: return T("Скрыть автомобильные номера на клипах: %d")
        case .text: return T("Скрыть текст на клипах: %d")
        case .codes: return T("Скрыть штрихкоды на клипах: %d")
        case .animals: return T("Скрыть животных на клипах: %d")
        }
    }
    func detect(_ cg: CGImage) -> [AIHideBox] {
        switch self {
        case .faces: return AIHideDetect.faces(cg)
        case .plates: return AIHideDetect.plates(cg)
        case .text: return AIHideDetect.text(cg)
        case .codes: return AIHideDetect.codes(cg)
        case .animals: return AIHideDetect.animals(cg)
        }
    }
}

enum AIHideDetect {
    private static let plateLetters = "АВЕКМНОРСТУХABEKMHOPCTYX"

    /// Подходит ли строка под номер: (да, не хватает региона справа)
    static func plateText(_ raw: String) -> (ok: Bool, regionMissing: Bool) {
        let s = raw.uppercased().filter { $0.isLetter || $0.isNumber }
        let L = "[" + plateLetters + "]"
        func match(_ p: String) -> Bool { s.range(of: p, options: .regularExpression) != nil }
        if match("^" + L + "\\d{3}" + L + "{2}\\d{2,3}$") { return (true, false) }
        if match("^" + L + "\\d{3}" + L + "{2}$") { return (true, true) }
        guard (6...8).contains(s.count) else { return (false, false) }
        let digits = s.filter { $0.isNumber }.count, letters = s.filter { $0.isLetter }.count
        return (digits >= 2 && letters >= 2, false)
    }

    static func faces(_ cg: CGImage) -> [AIHideBox] {
        let req = VNDetectFaceRectanglesRequest()
        try? VNImageRequestHandler(cgImage: cg, options: [:]).perform([req])
        return (req.results ?? []).compactMap { r in
            let b = r.boundingBox
            guard b.width > 0.012 else { return nil }
            // рамка чуть больше лица: лоб, подбородок, уши
            return AIHideBox(x: Double(b.midX), y: Double(1 - b.midY - b.height * 0.04), w: Double(b.width) * 1.4, h: Double(b.height) * 1.5)
        }
    }

    /// Вывески, экраны, документы: строки текста сливаются в участки (соседние и перекрывающиеся строки — в один блок)
    static func text(_ cg: CGImage) -> [AIHideBox] {
        let req = VNRecognizeTextRequest()
        req.recognitionLevel = .accurate
        req.usesLanguageCorrection = false
        req.minimumTextHeight = 0.015
        if #available(macOS 13.0, *) {
            req.revision = VNRecognizeTextRequestRevision3
            req.recognitionLanguages = ["ru-RU", "en-US"]
        }
        try? VNImageRequestHandler(cgImage: cg, options: [:]).perform([req])
        var rects: [CGRect] = []
        for o in req.results ?? [] {
            guard let c = o.topCandidates(1).first, c.confidence > 0.3, c.string.filter({ $0.isLetter || $0.isNumber }).count >= 2 else { continue }
            let b = o.boundingBox
            rects.append(CGRect(x: b.minX, y: 1 - b.maxY, width: b.width, height: b.height))      // y сверху вниз
        }
        var merged = true
        while merged {
            merged = false
            outer: for i in 0..<rects.count {
                for j in (i + 1)..<max(i + 1, rects.count) {
                    let a = rects[i], b = rects[j]
                    let gap = max(a.height, b.height) * 0.9
                    if a.insetBy(dx: -gap, dy: -gap).intersects(b) {
                        rects[i] = a.union(b); rects.remove(at: j); merged = true; break outer
                    }
                }
            }
        }
        return rects.map { r in AIHideBox(x: Double(r.midX), y: Double(r.midY), w: Double(r.width) * 1.12 + 0.01, h: Double(r.height) * 1.2 + 0.01) }
    }

    static func codes(_ cg: CGImage) -> [AIHideBox] {
        let req = VNDetectBarcodesRequest()
        try? VNImageRequestHandler(cgImage: cg, options: [:]).perform([req])
        return (req.results ?? []).map { r in
            let b = r.boundingBox
            return AIHideBox(x: Double(b.midX), y: Double(1 - b.midY), w: Double(b.width) * 1.2, h: Double(b.height) * 1.2)
        }
    }

    /// Кошки и собаки (так умеет Vision)
    static func animals(_ cg: CGImage) -> [AIHideBox] {
        let req = VNRecognizeAnimalsRequest()
        try? VNImageRequestHandler(cgImage: cg, options: [:]).perform([req])
        return (req.results ?? []).filter { $0.confidence > 0.5 }.map { r in
            let b = r.boundingBox
            return AIHideBox(x: Double(b.midX), y: Double(1 - b.midY), w: Double(b.width) * 1.08, h: Double(b.height) * 1.08)
        }
    }

    static func plates(_ cg: CGImage) -> [AIHideBox] {
        let req = VNRecognizeTextRequest()
        req.recognitionLevel = .accurate
        req.usesLanguageCorrection = false
        req.minimumTextHeight = 0.012
        if #available(macOS 13.0, *) {
            req.revision = VNRecognizeTextRequestRevision3
            req.recognitionLanguages = ["ru-RU", "en-US"]
        }
        try? VNImageRequestHandler(cgImage: cg, options: [:]).perform([req])
        let ratio = Double(cg.width) / Double(max(1, cg.height))
        var out: [AIHideBox] = []
        for o in req.results ?? [] {
            guard let text = o.topCandidates(1).first?.string else { continue }
            let m = plateText(text)
            guard m.ok else { continue }
            let b = o.boundingBox
            // номер — вытянутая табличка: отсекаем вывески и субтитры
            guard Double(b.width) * ratio / max(0.001, Double(b.height)) >= 2.0 else { continue }
            var w = Double(b.width) * 1.25, cx = Double(b.midX)
            if m.regionMissing { w += Double(b.width) * 0.4; cx += Double(b.width) * 0.2 }       // регион обычно мельче и распознаётся отдельно
            out.append(AIHideBox(x: cx, y: Double(1 - b.midY), w: w, h: max(Double(b.height) * 1.8, 0.02)))
        }
        return out
    }
}

private struct AIHideTrack {
    var pts: [(i: Int, b: AIHideBox)] = []
}

private struct AIHideLayer {
    var clipID: UUID
    var start: Double, end: Double
    var keys: [MKey]
}

extension MontageModel {
    func aiHideDescribe(_ op: AIOp) -> String? {
        let n = aiVisualSelection.count
        guard n > 0, let w = op.data["what"] as? String else { return nil }
        return String(format: AIHideKind(w).describeFormat, n)
    }

    /// Ищет лица или номера и ставит слои скрытия. done(true), если слои появились
    func aiHide(_ op: AIOp, done: @escaping (Bool) -> Void) {
        guard busyText == nil || busyCancellable, let tools = ToolsManager.shared.tools else { done(false); return }
        let kind = AIHideKind(op.data["what"] as? String)
        let plates = kind.small
        let mode = ((op.data["mode"] as? String) ?? "").lowercased().hasPrefix("mos") ? 1 : 0
        let power = min(1, max(0.2, aiNum(op.data["power"]) ?? kind.power))
        let targets = aiVisualSelection.filter { $0.reversed != true && $0.hide == nil }.sorted { $0.start < $1.start }
        guard !targets.isEmpty else { message = T("Нет видео и картинок для просмотра"); done(false); return }
        if targets.contains(where: { isLocked($0) }) { warnLocked(); done(false); return }
        struct Job {
            var id: UUID, path: String, image: Bool, start: Double, end: Double, track: Int, inPoint: Double, speed: Double
            var fx0: Double, fy0: Double, fw: Double, fh: Double, crL: Double, crT: Double, cw: Double, ch: Double
        }
        let PW = Double(project.width), PH = Double(project.height)
        var jobs: [Job] = []
        for v in targets.prefix(12) {
            let fr = frameRect(v) ?? CGRect(x: 0, y: 0, width: PW, height: PH)
            let cr = (v.crop?.isActive == true) ? v.crop! : MCrop()
            jobs.append(Job(id: v.id, path: v.path, image: v.kind == .image, start: v.start, end: v.end, track: v.track, inPoint: v.inPoint, speed: v.speed,
                            fx0: Double(fr.minX) / PW, fy0: Double(fr.minY) / PH, fw: max(0.001, Double(fr.width) / PW), fh: max(0.001, Double(fr.height) / PH),
                            crL: cr.l, crT: cr.t, cw: max(0.01, 1 - cr.l - cr.r), ch: max(0.01, 1 - cr.t - cr.b)))
        }
        // в фоне: ход и отмена слева внизу, монтаж не останавливается
        let title = kind.searchTitle
        guard !bgBusy(title: title) else { message = T("Этот поиск уже идёт — ход слева внизу"); done(false); return }
        let task = startBg(title)
        task.progress = 0
        let t0 = Date()
        let ffmpeg = tools.ffmpeg
        let total = Double(jobs.count)
        let jobList = jobs
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            guard let model = self else { return }
            func cancelled() -> Bool {
                let c = task.cancelled
                if c { DispatchQueue.main.async { model.finishBg(task); done(false) } }
                return c
            }
            var layers: [AIHideLayer] = []
            for (ji, j) in jobList.enumerated() {
                if cancelled() { return }
                let span = max(0.05, j.end - j.start)
                let step = plates ? 0.25 : 0.2
                var frames: [CGImage] = []
                if j.image {
                    if let s = CGImageSourceCreateWithURL(URL(fileURLWithPath: j.path) as CFURL, nil),
                       let img = CGImageSourceCreateImageAtIndex(s, 0, nil) { frames = [img] }
                } else {
                    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("montage-hide-\(UUID().uuidString)")
                    try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
                    defer { try? FileManager.default.removeItem(at: dir) }
                    let p = Process()
                    p.executableURL = ffmpeg
                    p.arguments = ["-v", "error", "-ss", String(format: "%.3f", j.inPoint), "-t", String(format: "%.3f", span * j.speed), "-i", j.path,
                                   "-vf", String(format: "fps=%.4f,scale=%d:-2", 1 / (step * j.speed), plates ? 1920 : 960), "-q:v", "3", dir.appendingPathComponent("%05d.jpg").path]
                    p.standardInput = FileHandle.nullDevice
                    p.standardOutput = FileHandle.nullDevice
                    p.standardError = FileHandle.nullDevice
                    try? p.run(); p.waitUntilExit()
                    let files = ((try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? []).filter { $0.hasSuffix(".jpg") }.sorted()
                    for (i, f) in files.enumerated() {
                        if i % 6 == 0 {
                            if cancelled() { return }
                            let pr = (Double(ji) + Double(i) / Double(max(1, files.count))) / total
                            DispatchQueue.main.async {
                                task.progress = pr
                                task.detail = [String(format: T("клип %d из %d"), ji + 1, Int(total)), MontageModel.eta(since: t0, done: pr)].filter { !$0.isEmpty }.joined(separator: " · ")
                            }
                        }
                        guard let s = CGImageSourceCreateWithURL(dir.appendingPathComponent(f) as CFURL, nil),
                              let img = CGImageSourceCreateImageAtIndex(s, 0, nil) else { continue }
                        frames.append(img)
                        // распознавание сразу: кадры не копятся в памяти
                        if frames.count > 1 { frames.removeFirst(frames.count - 1) }
                        let found = kind.detect(img)
                        AIHideStore.add(job: j.id, frame: i, boxes: found)
                    }
                    frames = []
                }
                if j.image, let img = frames.first {
                    AIHideStore.add(job: j.id, frame: 0, boxes: kind.detect(img))
                }
                // кадры → дорожки (одно лицо или номер во времени)
                let seq = AIHideStore.take(job: j.id)
                var tracks: [AIHideTrack] = []
                var open: [Int] = []
                let maxGap = plates ? 6 : 4
                for (i, boxes) in seq {
                    var used = Set<Int>()
                    for b in boxes {
                        var best = -1, bd = Double.infinity
                        for ti in open where !used.contains(ti) {
                            guard let l = tracks[ti].pts.last, i - l.i <= maxGap else { continue }
                            let d = hypot(l.b.x - b.x, l.b.y - b.y)
                            if d < max(0.12, 1.3 * max(l.b.w, b.w)), d < bd { bd = d; best = ti }
                        }
                        if best < 0 { tracks.append(AIHideTrack(pts: [(i, b)])); best = tracks.count - 1; open.append(best) }
                        else { tracks[best].pts.append((i, b)) }
                        used.insert(best)
                    }
                    open.removeAll { guard let l = tracks[$0].pts.last else { return true }; return i - l.i > maxGap }
                }
                for tr in tracks {
                    // одиночное срабатывание на видео — чаще ложное; на фото и очень коротком клипе годится
                    guard tr.pts.count >= 2 || j.image || span < 0.8 else { continue }
                    // сглаживание рамки по трём соседним кадрам
                    var sm = tr.pts
                    if sm.count >= 3 {
                        for k in 1..<(sm.count - 1) {
                            let a = tr.pts[k - 1].b, b = tr.pts[k].b, c = tr.pts[k + 1].b
                            sm[k].b = AIHideBox(x: (a.x + b.x + c.x) / 3, y: (a.y + b.y + c.y) / 3, w: max(a.w, b.w, c.w), h: max(a.h, b.h, c.h))
                        }
                    }
                    let t0 = j.image ? 0 : max(0, Double(sm[0].i) * step - 0.05)
                    let t1 = j.image ? span : min(span, Double(sm[sm.count - 1].i) * step + step * 1.5)
                    guard t1 - t0 > 0.1 else { continue }
                    var keys: [MKey] = []
                    for p in sm {
                        let b = p.b
                        // доли кадра ролика → доли кадра монтажа (место ролика в кадре и обрезка)
                        let px = j.fx0 + (b.x - j.crL) / j.cw * j.fw, py = j.fy0 + (b.y - j.crT) / j.ch * j.fh
                        let pw = b.w / j.cw * j.fw, ph = b.h / j.ch * j.fh
                        let t = j.image ? 0 : max(0, Double(p.i) * step - t0)
                        keys.append(MKey(t: t, x: min(1, max(0, px)), y: min(1, max(0, py)), w: min(1, max(0.02, pw)), h: min(1, max(0.02, ph))))
                    }
                    // лишние ключи на прямой убираем
                    if keys.count > 2 {
                        var out = [keys[0]]
                        var anchor = 0
                        for i in 1..<(keys.count - 1) {
                            let a = keys[anchor], b = keys[i + 1]
                            let ok = (anchor + 1...i).allSatisfy { m in
                                let u = (keys[m].t - a.t) / max(0.0001, b.t - a.t)
                                return abs(a.x + (b.x - a.x) * u - keys[m].x) < 0.004 && abs(a.y + (b.y - a.y) * u - keys[m].y) < 0.004
                                    && abs(a.w + (b.w - a.w) * u - keys[m].w) < 0.006
                            }
                            if !ok { out.append(keys[i]); anchor = i }
                        }
                        out.append(keys[keys.count - 1])
                        keys = out
                    }
                    layers.append(AIHideLayer(clipID: j.id, start: j.start + t0, end: j.start + t1, keys: keys))
                }
            }
            let allLayers = layers
            DispatchQueue.main.async {
                model.finishBg(task)
                if task.cancelled { done(false); return }
                // клипы, которые за время поиска удалили или сдвинули, пропускаем
                let found = allLayers.filter { l in
                    guard let c = model.clip(l.clipID), let j = jobList.first(where: { $0.id == l.clipID }) else { return false }
                    return abs(c.start - j.start) < 0.001 && abs(c.end - j.end) < 0.001
                }
                guard !found.isEmpty else {
                    model.message = kind.notFound
                    done(false); return
                }
                done(model.aiPlaceHide(found, jobsTracks: jobList.reduce(into: [UUID: Int]()) { $0[$1.id] = $1.track }, mode: mode, power: power, kind: kind))
            }
        }
    }

    private func aiPlaceHide(_ layers: [AIHideLayer], jobsTracks: [UUID: Int], mode: Int, power: Double, kind: AIHideKind) -> Bool {
        checkpoint()
        var placed = 0, skipped = 0
        for l in layers.sorted(by: { $0.start < $1.start }) {
            let base = jobsTracks[l.clipID] ?? 0
            func free() -> Int? {
                MTracks.videoTracks.filter { $0 > base && !trackLocked($0) }.first { tr in
                    !project.clips.contains { $0.track == tr && $0.start < l.end - 0.01 && $0.end > l.start + 0.01 }
                }
            }
            var tr = free()
            if tr == nil, MTracks.video < MTracks.maxVideo { insertVideoTrack(); tr = free() }
            guard let track = tr else { skipped += 1; continue }
            var c = MClip(kind: .title, track: track)
            c.name = T("Скрытие области")
            c.text = T("Скрытие области")
            c.start = l.start
            c.outPoint = max(0.2, l.end - l.start)
            c.adj = true
            c.hide = MHide(mode: mode, ellipse: kind.ellipse, power: power, feather: kind.feather)
            c.keys = l.keys
            project.clips.append(c)
            placed += 1
        }
        guard placed > 0 else { message = T("Нет свободной дорожки для слоёв скрытия"); return false }
        message = String(format: kind.placedFormat, placed) + (skipped > 0 ? String(format: T(", не хватило дорожек: %d"), skipped) : "")
        return true
    }
}

/// Результаты распознавания кадров по клипам (между фоновым потоком и сборкой дорожек)
enum AIHideStore {
    private static let lock = NSLock()
    private static var data: [UUID: [(Int, [AIHideBox])]] = [:]
    static func add(job: UUID, frame: Int, boxes: [AIHideBox]) {
        lock.lock(); defer { lock.unlock() }
        data[job, default: []].append((frame, boxes))
    }
    static func take(job: UUID) -> [(Int, [AIHideBox])] {
        lock.lock(); defer { lock.unlock() }
        return data.removeValue(forKey: job) ?? []
    }
}
