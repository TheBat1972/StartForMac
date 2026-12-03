import Foundation
import AppKit
import Vision
import CoreImage

/// Маска по человеку и предмету. Vision находит главное в каждом кадре и пишет серые кадры маски (белое — главное).
/// Эффект (убрать, размыть, чёрно-белый, затемнить фон), сила, край и инверсия применяются при сборке и меняются сразу, без пересчёта.
/// Пересчёт нужен, только если меняется выбор: кого искать, какой объект и какая область
struct MAutoMask: Codable, Equatable {
    var dir = ""             // папка с кадрами маски m00000.png …
    var from = 0.0           // с какого места исходника сделана маска
    var to = 0.0             // по какое
    var fps = 25             // частота кадров маски
    var w = 0, h = 0         // размер, к которому приводится клип перед маской
    var mode = 1             // 0 убрать фон (прозрачный), 1 размыть, 2 чёрно-белый, 3 затемнить
    var amount = 0.7         // сила размытия, обесцвечивания или затемнения
    var grow = 0             // край: −6 сжать … +6 расширить
    var feather = 0.3        // мягкость края
    var invert = false       // эффект на самом объекте, а не на фоне
    var people = false       // искать только людей
    var picked = false       // выбран один объект
    var area = false         // маска только внутри рамки
    static let names = ["Убрать фон", "Размыть фон", "Фон чёрно-белый", "Затемнить фон"]

    init() {}
    enum CodingKeys: String, CodingKey { case dir, from, to, fps, w, h, mode, amount, grow, feather, invert, people, picked, area }
    /// Проекты, сохранённые раньше, читаются без ошибок: чего нет — берётся по умолчанию
    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        dir = try c.decodeIfPresent(String.self, forKey: .dir) ?? ""
        from = try c.decodeIfPresent(Double.self, forKey: .from) ?? 0
        to = try c.decodeIfPresent(Double.self, forKey: .to) ?? 0
        fps = try c.decodeIfPresent(Int.self, forKey: .fps) ?? 25
        w = try c.decodeIfPresent(Int.self, forKey: .w) ?? 0
        h = try c.decodeIfPresent(Int.self, forKey: .h) ?? 0
        mode = try c.decodeIfPresent(Int.self, forKey: .mode) ?? 1
        amount = try c.decodeIfPresent(Double.self, forKey: .amount) ?? 0.7
        grow = try c.decodeIfPresent(Int.self, forKey: .grow) ?? 0
        feather = try c.decodeIfPresent(Double.self, forKey: .feather) ?? 0.3
        invert = try c.decodeIfPresent(Bool.self, forKey: .invert) ?? false
        people = try c.decodeIfPresent(Bool.self, forKey: .people) ?? false
        picked = try c.decodeIfPresent(Bool.self, forKey: .picked) ?? false
        area = try c.decodeIfPresent(Bool.self, forKey: .area) ?? false
    }
}

extension MClip {
    /// Маска, которая сейчас действует: кадры на месте и клип не вышел за пределы обработанного куска
    var activeMask: MAutoMask? {
        guard kind == .video, let m = amask, freeze != true, !isRev, !m.dir.isEmpty, m.w > 0, m.h > 0,
              inPoint >= m.from - 0.02, outPoint <= m.to + 0.02,
              FileManager.default.fileExists(atPath: m.dir + "/m00000.png") else { return nil }
        return m
    }
    /// Маска есть, но не действует: клип растянули за обработанный кусок, клип развернули или файлы удалены
    var maskStale: Bool { amask != nil && activeMask == nil }
}

struct MMaskRequest {
    var path: String
    var from: Double, to: Double
    var fps: Int
    var people: Bool
    var pick: (x: Double, y: Double, time: Double)?     // точка на кадре (доли, от левого верхнего угла) и время исходника, где её поставили
    var area: CGRect?                                   // рамка (доли кадра, от левого верхнего угла)
    var longSide: Int
}

enum MAutoMaskMaker {
    static var dir: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("StartForMac/MontageMask", isDirectory: true)
        try? FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        return base
    }

    static func clear() {
        let fm = FileManager.default
        for u in (try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? [] { try? fm.removeItem(at: u) }
    }

    private static func key(_ r: MMaskRequest) -> String {
        let a = try? FileManager.default.attributesOfItem(atPath: r.path)
        let size = (a?[.size] as? NSNumber)?.int64Value ?? 0
        let mt = (a?[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0
        var s = "\(r.path)|\(size)|\(Int(mt))|\(Int(r.from * 1000))|\(Int(r.to * 1000))|\(r.fps)|\(r.people)|v2"
        if let p = r.pick { s += String(format: "|p%.3f,%.3f,%.3f", p.x, p.y, p.time) }
        if let q = r.area { s += String(format: "|a%.3f,%.3f,%.3f,%.3f", q.minX, q.minY, q.width, q.height) }
        var h: UInt64 = 0xcbf29ce484222325
        for b in s.utf8 { h = (h ^ UInt64(b)) &* 0x100000001b3 }
        return String(h, radix: 16)
    }

    /// Размер кадра файла так, как его покажет ffmpeg (с учётом поворота съёмки)
    private static func nativeSize(_ t: FFTools, _ path: String, at: Double) -> (Int, Int)? {
        let p = Process()
        p.executableURL = t.ffmpeg
        p.arguments = ["-hide_banner", "-loglevel", "error", "-ss", String(format: "%.3f", max(0, at)), "-i", path, "-an", "-frames:v", "1", "-f", "image2pipe", "-vcodec", "png", "pipe:1"]
        let pipe = Pipe()
        p.standardOutput = pipe
        p.standardError = FileHandle.nullDevice
        p.standardInput = FileHandle.nullDevice
        guard (try? p.run()) != nil else { return nil }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        guard let rep = NSBitmapImageRep(data: data), rep.pixelsWide > 0, rep.pixelsHigh > 0 else { return nil }
        return (rep.pixelsWide, rep.pixelsHigh)
    }

    // MARK: Vision

    private final class State {
        var prevSel: [UInt8]?          // пиксели выбранного объекта в прошлом кадре (для слежения)
        var prevImage: CGImage?        // прошлая маска: если в кадре ничего не нашли, держим её
    }

    private static func labels(_ pb: CVPixelBuffer) -> (px: [UInt8], w: Int, h: Int)? {
        CVPixelBufferLockBaseAddress(pb, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(pb, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddress(pb) else { return nil }
        let w = CVPixelBufferGetWidth(pb), h = CVPixelBufferGetHeight(pb), bpr = CVPixelBufferGetBytesPerRow(pb)
        var out = [UInt8](repeating: 0, count: w * h)
        for y in 0..<h {
            let row = base.advanced(by: y * bpr).assumingMemoryBound(to: UInt8.self)
            for x in 0..<w { out[y * w + x] = row[x] }
        }
        return (out, w, h)
    }

    /// Маска кадра. nil — ничего подходящего не нашли
    private static func frameMask(_ cg: CGImage, _ ci: CIContext, people: Bool, pick: (x: Double, y: Double)?, anchor: Bool, state: State) -> CGImage? {
        let handler = VNImageRequestHandler(cgImage: cg, options: [:])
        var buffer: CVPixelBuffer?
        if #available(macOS 14.0, *) {
            let obs: VNInstanceMaskObservation?
            if people {
                let r = VNGeneratePersonInstanceMaskRequest()
                try? handler.perform([r])
                obs = r.results?.first
            } else {
                let r = VNGenerateForegroundInstanceMaskRequest()
                try? handler.perform([r])
                obs = r.results?.first
            }
            guard let o = obs, !o.allInstances.isEmpty else { return nil }
            var chosen = o.allInstances
            if let pk = pick {
                guard let lb = labels(o.instanceMask) else { return nil }
                var label = 0
                if anchor {
                    let px = min(lb.w - 1, max(0, Int(pk.x * Double(lb.w)))), py = min(lb.h - 1, max(0, Int(pk.y * Double(lb.h))))
                    label = Int(lb.px[py * lb.w + px])
                    if label == 0 {                                           // попали в фон: берём ближайший объект
                        var best = Int.max
                        for y in 0..<lb.h { for x in 0..<lb.w where lb.px[y * lb.w + x] != 0 {
                            let d = (x - px) * (x - px) + (y - py) * (y - py)
                            if d < best { best = d; label = Int(lb.px[y * lb.w + x]) }
                        } }
                    }
                } else if let prev = state.prevSel, prev.count == lb.px.count {
                    var inter = [Int](repeating: 0, count: 256), cnt = [Int](repeating: 0, count: 256)
                    var prevCount = 0
                    for i in 0..<lb.px.count {
                        let l = Int(lb.px[i])
                        if prev[i] != 0 { prevCount += 1; if l != 0 { inter[l] += 1 } }
                        if l != 0 { cnt[l] += 1 }
                    }
                    var bestIoU = 0.02
                    for l in 1..<256 where cnt[l] > 0 {
                        let iou = Double(inter[l]) / Double(max(1, cnt[l] + prevCount - inter[l]))
                        if iou > bestIoU { bestIoU = iou; label = l }
                    }
                }
                guard label != 0 else { return nil }
                state.prevSel = lb.px.map { Int($0) == label ? 1 : 0 }
                chosen = IndexSet(integer: label)
            }
            buffer = try? o.generateScaledMaskForImage(forInstances: chosen, from: handler)
        } else {
            let req = VNGeneratePersonSegmentationRequest()
            req.qualityLevel = .balanced
            guard (try? handler.perform([req])) != nil else { return nil }
            buffer = req.results?.first?.pixelBuffer
        }
        guard let pb = buffer else { return nil }
        let img = CIImage(cvPixelBuffer: pb)
        return ci.createCGImage(img, from: img.extent, format: .L8, colorSpace: CGColorSpaceCreateDeviceGray())
    }

    /// Всё вне рамки (доли кадра от левого верхнего угла) становится чёрным
    private static func limited(_ m: CGImage, to r: CGRect) -> CGImage? {
        let w = m.width, h = m.height
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return nil }
        ctx.setFillColor(gray: 0, alpha: 1)
        ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
        ctx.clip(to: CGRect(x: r.minX * Double(w), y: (1 - r.maxY) * Double(h), width: r.width * Double(w), height: r.height * Double(h)))
        ctx.draw(m, in: CGRect(x: 0, y: 0, width: w, height: h))
        return ctx.makeImage()
    }

    private static func black(_ w: Int, _ h: Int) -> CGImage? {
        let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue)
        ctx?.setFillColor(gray: 0, alpha: 1)
        ctx?.fill(CGRect(x: 0, y: 0, width: w, height: h))
        return ctx?.makeImage()
    }

    /// Делает кадры маски. Блокирует поток — вызывать не из главного
    static func make(tools: FFTools, req: MMaskRequest, progress: @escaping (Double) -> Void) -> (mask: MAutoMask?, error: String?) {
        let fm = FileManager.default
        guard let native = nativeSize(tools, req.path, at: req.from) else { return (nil, T("Не удалось прочитать кадры клипа")) }
        let long = max(native.0, native.1), k = min(1.0, Double(req.longSide) / Double(max(1, long)))
        let w = max(2, Int(Double(native.0) * k) / 2 * 2), h = max(2, Int(Double(native.1) * k) / 2 * 2)
        var result = MAutoMask()
        result.from = req.from; result.to = req.to; result.fps = req.fps; result.w = w; result.h = h
        result.people = req.people; result.picked = req.pick != nil; result.area = req.area != nil
        let name = key(req)
        let out = dir.appendingPathComponent(name, isDirectory: true)
        result.dir = out.path
        if fm.fileExists(atPath: out.appendingPathComponent(".done").path) { return (result, nil) }
        let work = dir.appendingPathComponent("work-" + name, isDirectory: true)
        let frames = work.appendingPathComponent("f", isDirectory: true), masks = work.appendingPathComponent("m", isDirectory: true)
        try? fm.removeItem(at: work)
        try? fm.createDirectory(at: masks, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: work) }
        let n = MVision.extractFrames(ffmpeg: tools.ffmpeg, path: req.path, from: req.from, span: req.to - req.from, fps: Double(req.fps), width: 960, dir: frames)
        guard n > 0 else { return (nil, T("Не удалось прочитать кадры клипа")) }
        // порядок: от кадра, где выбран объект, вперёд, потом назад (слежение идёт в обе стороны)
        var order = Array(0..<n)
        var anchorIdx = 0
        if let p = req.pick {
            anchorIdx = min(n - 1, max(0, Int(((p.time - req.from) * Double(req.fps)).rounded())))
            order = Array(anchorIdx..<n) + Array((0..<anchorIdx).reversed())
        }
        let ci = CIContext()
        let state = State()
        var anchorSel: [UInt8]?
        var anchorImage: CGImage?
        var done = 0
        for idx in order {
            if req.pick != nil && idx == anchorIdx - 1 && anchorIdx > 0 && order.firstIndex(of: idx) == n - anchorIdx {   // начало обратного прохода
                state.prevSel = anchorSel; state.prevImage = anchorImage
            }
            autoreleasepool {
                var img: CGImage?
                if let cg = MVision.image(frames.appendingPathComponent(String(format: "f%05d.jpg", idx))) {
                    img = frameMask(cg, ci, people: req.people, pick: req.pick.map { (x: $0.x, y: $0.y) }, anchor: idx == anchorIdx && req.pick != nil, state: state)
                    if img == nil { img = state.prevImage ?? black(cg.width, cg.height) }
                    if let a = req.area, let i = img { img = limited(i, to: a) }
                }
                if let i = img {
                    state.prevImage = i
                    if idx == anchorIdx { anchorSel = state.prevSel; anchorImage = state.prevImage }
                    if let png = NSBitmapImageRep(cgImage: i).representation(using: .png, properties: [:]) {
                        try? png.write(to: masks.appendingPathComponent(String(format: "m%05d.png", idx)))
                    }
                }
            }
            done += 1
            if done % 4 == 0 { progress(Double(done) / Double(n)) }
        }
        guard fm.fileExists(atPath: masks.appendingPathComponent("m00000.png").path) else { return (nil, T("Маска не получилась")) }
        try? fm.removeItem(at: out)
        guard (try? fm.moveItem(at: masks, to: out)) != nil else { return (nil, T("Маска не получилась")) }
        fm.createFile(atPath: out.appendingPathComponent(".done").path, contents: Data())
        return (result, nil)
    }
}

// MARK: Окно выбора объекта и области

/// Кадр клипа: щелчок — выбрать объект, протяжка — рамка области
final class MMaskPickView: NSView {
    let image: NSImage
    var point: CGPoint?            // доли кадра, от левого верхнего угла
    var rect: CGRect?
    private var start: CGPoint?
    private var dragged = false
    override var isFlipped: Bool { true }

    init(image: NSImage, size: NSSize) {
        self.image = image
        super.init(frame: NSRect(origin: .zero, size: size))
    }
    required init?(coder: NSCoder) { nil }

    private func norm(_ p: NSPoint) -> CGPoint {
        CGPoint(x: min(1, max(0, p.x / max(1, bounds.width))), y: min(1, max(0, p.y / max(1, bounds.height))))
    }

    override func draw(_ dirtyRect: NSRect) {
        image.draw(in: bounds, from: .zero, operation: .copy, fraction: 1, respectFlipped: true, hints: nil)
        if let r = rect {
            let rr = NSRect(x: r.minX * bounds.width, y: r.minY * bounds.height, width: r.width * bounds.width, height: r.height * bounds.height)
            NSColor.systemYellow.withAlphaComponent(0.12).setFill(); rr.fill()
            let p = NSBezierPath(rect: rr); p.lineWidth = 2; p.setLineDash([6, 4], count: 2, phase: 0)
            NSColor.systemYellow.setStroke(); p.stroke()
        }
        if let pt = point {
            let c = NSPoint(x: pt.x * bounds.width, y: pt.y * bounds.height)
            let o = NSBezierPath(ovalIn: NSRect(x: c.x - 9, y: c.y - 9, width: 18, height: 18)); o.lineWidth = 3
            NSColor.white.setStroke(); o.stroke()
            let i = NSBezierPath(ovalIn: NSRect(x: c.x - 9, y: c.y - 9, width: 18, height: 18)); i.lineWidth = 1.2
            NSColor.systemGreen.setStroke(); i.stroke()
        }
    }

    override func mouseDown(with e: NSEvent) { start = convert(e.locationInWindow, from: nil); dragged = false }
    override func mouseDragged(with e: NSEvent) {
        guard let s = start else { return }
        let p = convert(e.locationInWindow, from: nil)
        if hypot(p.x - s.x, p.y - s.y) > 5 { dragged = true }
        if dragged {
            let a = norm(s), b = norm(p)
            rect = CGRect(x: min(a.x, b.x), y: min(a.y, b.y), width: abs(a.x - b.x), height: abs(a.y - b.y))
            needsDisplay = true
        }
    }
    override func mouseUp(with e: NSEvent) {
        if !dragged { point = norm(convert(e.locationInWindow, from: nil)) }
        else if let r = rect, r.width < 0.03 || r.height < 0.03 { rect = nil }
        start = nil
        needsDisplay = true
    }
}

/// Кнопка с замыканием (цель для NSButton)
final class Reset: NSObject {
    let f: () -> Void
    init(_ f: @escaping () -> Void) { self.f = f }
    @objc func go() { f() }
}

extension MontageModel {
    var canAutoMask: Bool { if let c = selected, c.kind == .video, c.freeze != true, !c.isRev { return true } else { return false } }

    /// Окно: кадр клипа, где можно щёлкнуть по нужному человеку или предмету и протянуть рамку области; потом считается маска
    func openAutoMaskPanel() {
        guard busyText == nil, let tools = ToolsManager.shared.tools, let c = selected, c.kind == .video else { return }
        if isLocked(c) { warnLocked(); return }
        if c.isRev { message = T("В развёрнутом клипе маска не делается"); return }
        if c.outPoint - c.inPoint > 180 { message = T("Маска делается для клипов до 3 минут — разрежьте клип"); return }
        let t = playhead
        let u = (t > c.start && t < c.end) ? t - c.start : c.duration / 2
        let src = c.srcTime(at: u)
        guard let img = Self.rawFrame(c, at: c.start + u, ffmpeg: tools.ffmpeg, width: 720) else { message = T("Не удалось прочитать кадры клипа"); return }
        let asp = max(0.2, img.size.width / max(1, img.size.height))
        let vw = min(560, 340 * asp), vh = vw / asp
        let pickView = MMaskPickView(image: img, size: NSSize(width: vw, height: vh))
        let box = NSView(frame: NSRect(x: 0, y: 0, width: 560, height: vh + 78))
        pickView.frame.origin = NSPoint(x: (560 - vw) / 2, y: 78)
        pickView.autoresizingMask = []
        let hint = NSTextField(wrappingLabelWithString: T("Щёлкните по человеку или предмету, который нужно выделить. Протяните рамку, чтобы ограничить область. Ничего не выбрано — маска по всем найденным."))
        hint.font = .systemFont(ofSize: 11); hint.textColor = .secondaryLabelColor
        hint.frame = NSRect(x: 0, y: 40, width: 560, height: 34)
        let l = NSTextField(labelWithString: T("Искать"))
        l.frame = NSRect(x: 0, y: 10, width: 56, height: 20)
        let pop = NSPopUpButton(frame: NSRect(x: 58, y: 6, width: 190, height: 26), pullsDown: false)
        pop.addItems(withTitles: [T("Люди и предметы"), T("Только люди")])
        pop.selectItem(at: (c.amask?.people ?? false) ? 1 : 0)
        let b1 = NSButton(title: T("Сбросить объект"), target: nil, action: nil)
        b1.frame = NSRect(x: 262, y: 6, width: 140, height: 26); b1.bezelStyle = .rounded
        let b2 = NSButton(title: T("Сбросить область"), target: nil, action: nil)
        b2.frame = NSRect(x: 408, y: 6, width: 150, height: 26); b2.bezelStyle = .rounded
        let r1 = Reset { pickView.point = nil; pickView.needsDisplay = true }
        let r2 = Reset { pickView.rect = nil; pickView.needsDisplay = true }
        b1.target = r1; b1.action = #selector(Reset.go)
        b2.target = r2; b2.action = #selector(Reset.go)
        [pickView, hint, l, pop, b1, b2].forEach { box.addSubview($0) }
        let alert = NSAlert()
        alert.messageText = T("Маска по человеку и предмету")
        alert.informativeText = ""
        alert.accessoryView = box
        alert.addButton(withTitle: T("Сделать маску"))
        alert.addButton(withTitle: T("Отмена"))
        let ok = alert.runModal() == .alertFirstButtonReturn
        withExtendedLifetime([r1, r2]) {}
        guard ok else { return }
        let people = pop.indexOfSelectedItem == 1
        let req = MMaskRequest(path: c.path, from: c.inPoint, to: c.outPoint, fps: min(30, max(12, project.fps)), people: people,
                               pick: pickView.point.map { (x: Double($0.x), y: Double($0.y), time: src) }, area: pickView.rect,
                               longSide: min(1920, max(960, max(project.width, project.height))))
        let id = c.id, old = c.amask
        busyText = T("Ищу человека и предметы в кадрах…")
        busyProgress = 0
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let r = MAutoMaskMaker.make(tools: tools, req: req) { p in DispatchQueue.main.async { self?.busyProgress = p } }
            DispatchQueue.main.async {
                guard let self = self else { return }
                self.busyText = nil
                self.busyProgress = nil
                guard var m = r.mask else { self.message = r.error ?? T("Маска не получилась"); return }
                if let o = old { m.mode = o.mode; m.amount = o.amount; m.grow = o.grow; m.feather = o.feather; m.invert = o.invert }
                self.editClip(id) { $0.amask = m }
            }
        }
    }

    func removeAutoMask() {
        guard let c = selected else { return }
        editClip(c.id) { $0.amask = nil }
    }
}
