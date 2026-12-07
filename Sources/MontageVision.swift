import Foundation
import AppKit
import Vision

/// Общие помощники для разбора кадров средствами macOS (Vision): кадры из файла и поиск главного объекта
enum MVision {
    /// Кадры клипа в папку dir (f00000.jpg …) с частотой fps; span 0 — один кадр. Возвращает число кадров
    @discardableResult
    static func extractFrames(ffmpeg: URL, path: String, from: Double, span: Double, fps: Double, width: Int, dir: URL, png: Bool = false) -> Int {
        try? FileManager.default.removeItem(at: dir)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let ext = png ? "png" : "jpg"
        var args = ["-y", "-hide_banner", "-loglevel", "error"]
        if from > 0.001 { args += ["-ss", String(format: "%.3f", from)] }
        if span > 0 { args += ["-t", String(format: "%.3f", span)] }
        args += ["-i", path, "-an", "-sn"]
        if span > 0 {
            args += ["-vf", "fps=\(String(format: "%.5f", fps)),scale=\(width):-2"]
        } else {
            args += ["-frames:v", "1", "-vf", "scale=\(width):-2"]
        }
        if !png { args += ["-q:v", "4"] }
        args += ["-start_number", "0", dir.appendingPathComponent("f%05d.\(ext)").path]
        let p = Process()
        p.executableURL = ffmpeg
        p.arguments = args
        p.standardOutput = FileHandle.nullDevice
        p.standardError = FileHandle.nullDevice
        p.standardInput = FileHandle.nullDevice
        guard (try? p.run()) != nil else { return 0 }
        p.waitUntilExit()
        let names = (try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? []
        return names.filter { $0.hasSuffix("." + ext) }.count
    }

    static func image(_ url: URL) -> CGImage? {
        guard let s = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        return CGImageSourceCreateImageAtIndex(s, 0, nil)
    }

    /// Главный объект кадра: центр по горизонтали и «точка интереса» по вертикали, доли кадра от левого верхнего угла (nil — не нашли)
    static func subject(_ cg: CGImage) -> (x: Double, y: Double)? {
        let handler = VNImageRequestHandler(cgImage: cg, options: [:])
        let humans = VNDetectHumanRectanglesRequest()
        let faces = VNDetectFaceRectanglesRequest()
        try? handler.perform([humans, faces])
        var boxes = (humans.results ?? []).map { $0.boundingBox }
        if !boxes.isEmpty {
            let u = boxes.dropFirst().reduce(boxes[0]) { $0.union($1) }
            return (Double(u.midX), Double(1 - u.maxY + 0.25 * u.height))
        }
        boxes = (faces.results ?? []).map { $0.boundingBox }
        if !boxes.isEmpty {
            let u = boxes.dropFirst().reduce(boxes[0]) { $0.union($1) }
            return (Double(u.midX), Double(1 - u.midY))
        }
        let sal = VNGenerateAttentionBasedSaliencyImageRequest()
        try? handler.perform([sal])
        let objs = (sal.results?.first?.salientObjects ?? []).map { $0.boundingBox }
        if !objs.isEmpty {
            let u = objs.dropFirst().reduce(objs[0]) { $0.union($1) }
            return (Double(u.midX), Double(1 - u.midY))
        }
        return nil
    }
}

/// Умное вписывание: кадр проекта меняется (например, на вертикальный), а клипы заполняют его целиком, держа в кадре главного человека или предмет
extension MontageModel {
    /// Клипы, которые вписываются: на весь кадр, без своей рамки, масштаба и движения (наложения и анимированные клипы свои)
    func conformable(_ c: MClip) -> Bool {
        (c.kind == .video || c.kind == .image) && c.box == nil && c.scale >= 0.999 && (c.keys ?? []).isEmpty && c.adj != true && c.hide == nil
    }

    /// only — вписать только эти клипы (сценарии); finished — вызвать по окончании (true, если что-то вписано)
    func smartConform(size: (Int, Int)?, only: Set<UUID>? = nil, finished: ((Bool) -> Void)? = nil) {
        guard busyText == nil || finished != nil, let tools = ToolsManager.shared.tools else { finished?(false); return }
        let targets = project.clips.filter { conformable($0) && (only?.contains($0.id) ?? true) }
        guard !targets.isEmpty else { message = T("Нет клипов на весь кадр, которые можно вписать"); finished?(false); return }
        if targets.contains(where: { isLocked($0) }) { warnLocked(); finished?(false); return }
        let W = Double(size?.0 ?? project.width), H = Double(size?.1 ?? project.height)
        let dir = Self.projectDir.appendingPathComponent("conform-" + String(UUID().uuidString.prefix(6)), isDirectory: true)
        let jobs = targets.map { (c: $0, rev: $0.isRev, still: $0.kind == .image || $0.freeze == true) }
        // вызов из сценария ждёт результата — там окно ожидания; ручной вызов идёт в фоне (ход и отмена слева внизу)
        let task: MBgTask? = finished == nil ? startBg(T("Умное вписывание по объекту")) : nil
        if finished == nil, bgTasks.filter({ $0.title == T("Умное вписывание по объекту") }).count > 1 {
            finishBg(task!); message = T("Умное вписывание уже идёт — ход слева внизу"); return
        }
        if task == nil {
            busyText = (AISel.stepPrefix ?? "") + T("Ищу главный объект в кадре…")
            busyProgress = 0
        } else { task?.progress = 0; task?.detail = T("Ищу главный объект в кадре…") }
        let durs = Dictionary(uniqueKeysWithValues: targets.map { ($0.id, $0.duration) })
        let t0 = Date()
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            var found: [UUID: [(x: Double, y: Double)?]] = [:]
            var steps: [UUID: Double] = [:]
            for (n, j) in jobs.enumerated() {
                if task?.cancelled == true { break }
                let c = j.c
                var pts: [(x: Double, y: Double)?] = []
                if j.still {
                    let at = c.freeze == true ? (c.freezeAt ?? c.inPoint) : 0
                    if MVision.extractFrames(ffmpeg: tools.ffmpeg, path: c.path, from: at, span: 0, fps: 1, width: 480, dir: dir) > 0,
                       let cg = MVision.image(dir.appendingPathComponent("f00000.jpg")) { pts = [MVision.subject(cg)] }
                } else {
                    let step = max(0.5, c.duration / 240)                    // не больше 240 отсчётов на клип
                    let srcStep = step * c.speed
                    let span = max(0.1, c.outPoint - c.inPoint)
                    let cnt = MVision.extractFrames(ffmpeg: tools.ffmpeg, path: c.path, from: c.inPoint, span: span, fps: 1 / srcStep, width: 480, dir: dir)
                    for i in 0..<cnt {
                        let u = dir.appendingPathComponent(String(format: "f%05d.jpg", i))
                        pts.append(MVision.image(u).flatMap { MVision.subject($0) })
                    }
                    if j.rev { pts.reverse() }
                    steps[c.id] = step
                }
                try? FileManager.default.removeItem(at: dir)
                found[c.id] = pts
                let done = Double(n + 1) / Double(jobs.count)
                DispatchQueue.main.async {
                    if let task = task {
                        task.progress = done
                        task.detail = [String(format: T("клип %d из %d"), n + 1, jobs.count), MontageModel.eta(since: t0, done: done)].filter { !$0.isEmpty }.joined(separator: " · ")
                    } else { self?.busyProgress = done }
                }
            }
            let foundAll = found, stepsF = steps
            DispatchQueue.main.async {
                guard let self = self else { return }
                var foundF = foundAll
                if let task = task {
                    self.finishBg(task)
                    if task.cancelled { return }
                    // клипы, которые за время поиска удалили, переделали или изменили по длине, не трогаем
                    foundF = foundF.filter { id, _ in
                        guard let c = self.clip(id), self.conformable(c), let d = durs[id] else { return false }
                        return abs(c.duration - d) < 0.001
                    }
                    guard !foundF.isEmpty else { self.message = T("Клипы изменились, пока шёл поиск — вписывание не применено"); return }
                } else {
                    self.busyText = nil
                    self.busyProgress = nil
                }
                self.applyConform(foundF, steps: stepsF, size: size, W: W, H: H)
                finished?(true)
            }
        }
    }

    private func applyConform(_ found: [UUID: [(x: Double, y: Double)?]], steps: [UUID: Double], size: (Int, Int)?, W: Double, H: Double) {
        checkpoint()
        if let s = size { project.width = s.0; project.height = s.1 }
        let frameA = W / H
        var done = 0
        for (id, pts) in found {
            guard let c0 = clip(id) else { continue }
            var a = aspect(of: c0)
            if let k = c0.crop, k.isActive { a *= max(0.1, 1 - k.l - k.r) / max(0.1, 1 - k.t - k.b) }
            let wide = a >= frameA
            // размер клипа в долях кадра: заполняет кадр целиком
            let bw = wide ? a / frameA : 1.0, bh = wide ? 1.0 : frameA / a
            let zoom = wide ? bw : bh                                  // во сколько раз клип больше кадра по оси движения
            let half = 0.5 / zoom                                      // половина видимой части клипа (доля клипа)
            // центр объекта по оси движения; где объект не найден, держим прежний
            var cs: [Double] = []
            var last = 0.5
            for p in pts { if let p = p { last = wide ? p.x : p.y }; cs.append(last) }
            if cs.isEmpty { cs = [0.5] }
            // «камера»: стоит, пока объект в мёртвой зоне, и догоняет, когда он выходит из неё; потом сглаживание
            let dead = half * 0.3
            var cam = cs[0]
            var path: [Double] = []
            for v in cs {
                if v - cam > dead { cam = v - dead } else if cam - v > dead { cam = v + dead }
                path.append(min(1 - half, max(half, cam)))
            }
            for _ in 0..<2 where path.count > 2 {
                var sm = path
                for i in 1..<(path.count - 1) { sm[i] = (path[i - 1] + path[i] + path[i + 1]) / 3 }
                path = sm
            }
            func box(_ p: Double) -> MBox {
                if wide { return MBox(x: min(0, max(1 - bw, 0.5 - p * bw)), y: 0, w: bw, h: bh) }
                return MBox(x: 0, y: min(0, max(1 - bh, 0.5 - p * bh)), w: bw, h: bh)
            }
            editClip(id) { c in
                if path.count <= 1 || c.kind == .image || c.freeze == true {
                    c.box = box(path.first ?? 0.5)
                    c.keys = nil; c.animKind = nil
                } else {
                    let step = steps[id] ?? 0.5
                    var ks: [MKey] = []
                    for (i, p) in path.enumerated() {
                        let b = box(p)
                        ks.append(MKey(t: min(c.duration, Double(i) * step), x: b.x, y: b.y, w: b.w, h: b.h, ease: 0))
                    }
                    if let l = ks.last, c.duration - l.t > 0.02 { var e = l; e.id = UUID(); e.t = c.duration; ks.append(e) }
                    // лишние ключи (ровный ход) убираем
                    var kept: [MKey] = [ks[0]]
                    for i in 1..<(ks.count - 1) {
                        let p = kept.last!, n = ks[i + 1]
                        let f = (ks[i].t - p.t) / max(0.001, n.t - p.t)
                        let ex = p.x + (n.x - p.x) * f, ey = p.y + (n.y - p.y) * f
                        if abs(ks[i].x - ex) > 0.006 || abs(ks[i].y - ey) > 0.006 { kept.append(ks[i]) }
                    }
                    kept.append(ks[ks.count - 1])
                    c.box = nil
                    c.keys = kept
                    c.animKind = 3
                }
            }
            done += 1
        }
        message = String(format: T("Вписано клипов: %d"), done)
    }
}
