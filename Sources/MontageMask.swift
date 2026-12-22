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
    var mode = 1             // 0 убрать фон (прозрачный), 1 размыть, 2 чёрно-белый, 3 затемнить, 4 цвет, 5 ничего (маска для «Панели эффектов»)
    var amount = 0.7         // сила размытия, обесцвечивания или затемнения
    var grow = 0             // край: −6 сжать … +6 расширить
    var feather = 0.3        // мягкость края
    var invert = false       // эффект на самом объекте, а не на фоне
    var people = false       // искать только людей
    var picked = false       // выбран один объект
    var area = false         // маска только внутри рамки
    var cExp = 0.0           // режим «Цвет»: экспозиция, ступени −2 … 2
    var cSat = 1.0           // цветность 0 … 2
    var cWarm = 0.0          // теплота −1 … 1
    var strokes: [MStroke] = []        // мазки, пока есть маска: окно открывается с ними же
    var savedTime: Double? = nil       // кадр (время в исходнике), на котором рисовали
    var pickPt: [Double]? = nil        // точка выбора объекта
    var areaRect: [Double]? = nil      // рамка области: x, y, ширина, высота
    var shapeKind: Int? = nil          // фигура-вырез (овал, звезда …): вместо контура объекта; повторяет его движение
    var shapeRect: [Double]? = nil     // где поставили фигуру: x, y, ширина, высота (доли кадра)
    var shapeTime: Double? = nil       // время исходника кадра, где фигуру поставили
    var shapePts: [Double]? = nil      // своя фигура: пары x, y в её прямоугольнике (−1…1)
    var hand: [MHandShape]? = nil      // ручная маска: фигуры с ключами (кадры не считаются заранее, dir пустой)
    static let names = ["Убрать фон", "Размыть фон", "Фон чёрно-белый", "Затемнить фон", "Поправить цвет фона", "Только для панели эффектов"]

    init() {}
    enum CodingKeys: String, CodingKey { case dir, from, to, fps, w, h, mode, amount, grow, feather, invert, people, picked, area, cExp, cSat, cWarm, strokes, savedTime, pickPt, areaRect, shapeKind, shapeRect, shapeTime, shapePts, hand }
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
        cExp = try c.decodeIfPresent(Double.self, forKey: .cExp) ?? 0
        cSat = try c.decodeIfPresent(Double.self, forKey: .cSat) ?? 1
        cWarm = try c.decodeIfPresent(Double.self, forKey: .cWarm) ?? 0
        strokes = try c.decodeIfPresent([MStroke].self, forKey: .strokes) ?? []
        savedTime = try c.decodeIfPresent(Double.self, forKey: .savedTime)
        pickPt = try c.decodeIfPresent([Double].self, forKey: .pickPt)
        areaRect = try c.decodeIfPresent([Double].self, forKey: .areaRect)
        shapeKind = try c.decodeIfPresent(Int.self, forKey: .shapeKind)
        shapeRect = try c.decodeIfPresent([Double].self, forKey: .shapeRect)
        shapeTime = try c.decodeIfPresent(Double.self, forKey: .shapeTime)
        shapePts = try c.decodeIfPresent([Double].self, forKey: .shapePts)
        hand = try c.decodeIfPresent([MHandShape].self, forKey: .hand)
    }
}

extension MClip {
    /// Маска, которая сейчас действует: кадры на месте и клип не вышел за пределы обработанного куска
    var activeMask: MAutoMask? {
        guard kind == .video, var m = amask, freeze != true, !isRev, m.w > 0, m.h > 0 else { return nil }
        // автоматическая годится, пока клип внутри обработанного куска; ручные фигуры действуют и без неё
        if !(!m.dir.isEmpty && inPoint >= m.from - 0.02 && outPoint <= m.to + 0.02 && FileManager.default.fileExists(atPath: m.dir + "/m00000.png")) { m.dir = "" }
        return m.dir.isEmpty && (m.hand ?? []).isEmpty ? nil : m
    }
    /// Маска есть, но не действует: клип растянули за обработанный кусок, клип развернули или файлы удалены
    var maskStale: Bool { amask != nil && activeMask == nil }
}

/// Мазок кистью по кадру: точки в долях кадра (от левого верхнего угла), радиус в долях ширины; зелёный (plus) — выбрать, красный — не нужно
struct MStroke: Codable, Equatable {
    var pts: [CGPoint]
    var r: Double
    var plus: Bool
    var erase = false          // «Стереть»: закрашенное вырезается из маски по пикселям на всём клипе
}

/// Готовые фигуры-вырезы
enum MShapes {
    static let names = ["Овал", "Прямоугольник", "Скруглённый прямоугольник", "Звезда", "Сердце", "Треугольник", "Ромб", "Шестиугольник"]
    /// Номер своей (нарисованной) фигуры — следующий после готовых
    static var custom: Int { names.count }
    /// Контур фигуры в прямоугольнике r (ось Y вниз); pts — точки своей фигуры в квадрате −1…1
    static func path(_ kind: Int, _ r: CGRect, pts: [Double]? = nil) -> CGPath {
        let u = CGMutablePath()
        if kind == custom, let p = pts, p.count >= 6 {
            for i in stride(from: 0, to: p.count - 1, by: 2) {
                let q = CGPoint(x: (p[i] + 1) / 2, y: (p[i + 1] + 1) / 2)
                if i == 0 { u.move(to: q) } else { u.addLine(to: q) }
            }
            u.closeSubpath()
        } else { switch kind {
        case 0: u.addEllipse(in: CGRect(x: 0, y: 0, width: 1, height: 1))
        case 1: u.addRect(CGRect(x: 0, y: 0, width: 1, height: 1))
        case 2: u.addRoundedRect(in: CGRect(x: 0, y: 0, width: 1, height: 1), cornerWidth: 0.2, cornerHeight: 0.2)
        case 3:
            for k in 0..<10 {
                let a = -Double.pi / 2 + Double(k) * Double.pi / 5, rad = k % 2 == 0 ? 0.5 : 0.21
                let pt = CGPoint(x: 0.5 + rad * cos(a), y: 0.55 + rad * sin(a))
                if k == 0 { u.move(to: pt) } else { u.addLine(to: pt) }
            }
            u.closeSubpath()
        case 4:
            u.move(to: CGPoint(x: 0.5, y: 0.95))
            u.addCurve(to: CGPoint(x: 0.02, y: 0.33), control1: CGPoint(x: 0.25, y: 0.78), control2: CGPoint(x: 0.02, y: 0.55))
            u.addCurve(to: CGPoint(x: 0.5, y: 0.22), control1: CGPoint(x: 0.02, y: 0.05), control2: CGPoint(x: 0.40, y: 0.02))
            u.addCurve(to: CGPoint(x: 0.98, y: 0.33), control1: CGPoint(x: 0.60, y: 0.02), control2: CGPoint(x: 0.98, y: 0.05))
            u.addCurve(to: CGPoint(x: 0.5, y: 0.95), control1: CGPoint(x: 0.98, y: 0.55), control2: CGPoint(x: 0.75, y: 0.78))
            u.closeSubpath()
        case 5: u.move(to: CGPoint(x: 0.5, y: 0)); u.addLine(to: CGPoint(x: 1, y: 1)); u.addLine(to: CGPoint(x: 0, y: 1)); u.closeSubpath()
        case 6: u.move(to: CGPoint(x: 0.5, y: 0)); u.addLine(to: CGPoint(x: 1, y: 0.5)); u.addLine(to: CGPoint(x: 0.5, y: 1)); u.addLine(to: CGPoint(x: 0, y: 0.5)); u.closeSubpath()
        default:
            for k in 0..<6 {
                let a = Double(k) * Double.pi / 3
                let pt = CGPoint(x: 0.5 + 0.5 * cos(a), y: 0.5 + 0.5 * sin(a))
                if k == 0 { u.move(to: pt) } else { u.addLine(to: pt) }
            }
            u.closeSubpath()
        } }
        var t = CGAffineTransform(translationX: r.minX, y: r.minY).scaledBy(x: r.width, y: r.height)
        return u.copy(using: &t) ?? u
    }
}

struct MMaskRequest {
    var path: String
    var from: Double, to: Double
    var fps: Int
    var people: Bool
    var pick: (x: Double, y: Double, time: Double)?     // точка на кадре (доли, от левого верхнего угла) и время исходника, где её поставили
    var area: CGRect?                                   // рамка (доли кадра, от левого верхнего угла)
    var longSide: Int
    var strokes: [MStroke] = []                         // мазки кистью на кадре, где выбирали
    var strokeTime = 0.0                                // время исходника этого кадра
    var shapeKind: Int? = nil                           // фигура-вырез вместо контура объекта
    var shapeRect: CGRect? = nil                        // где она стоит (доли кадра, Y вниз) на кадре shapeTime
    var shapeTime = 0.0
    var shapePts: [Double]? = nil                       // точки своей фигуры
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
        for st in r.strokes { s += (st.erase ? "|e" : (st.plus ? "|+" : "|-")) + String(format: "%.3f", st.r) + st.pts.map { String(format: "%.3f,%.3f", $0.x, $0.y) }.joined(separator: ";") }
        if !r.strokes.isEmpty { s += String(format: "|t%.3f", r.strokeTime) }
        if let k = r.shapeKind, let q = r.shapeRect { s += String(format: "|S%d,%.3f,%.3f,%.3f,%.3f,%.3f", k, q.minX, q.minY, q.width, q.height, r.shapeTime) + (r.shapePts.map { "|P" + $0.map { String(format: "%.3f", $0) }.joined(separator: ",") } ?? "") }
        var h: UInt64 = 0xcbf29ce484222325
        for b in s.utf8 { h = (h ^ UInt64(b)) &* 0x100000001b3 }
        return String(h, radix: 16)
    }

    /// Размер кадра файла так, как его покажет ffmpeg (с учётом поворота съёмки)
    static func nativeSize(_ t: FFTools, _ path: String, at: Double) -> (Int, Int)? {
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
        var miss = false               // кисть не задела ни одного найденного объекта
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
    /// Какие объекты кадра задеты кистью: зелёным — выбраны, красным — исключены (где красного больше, объект не берётся)
    private static func brushLabels(_ lb: (px: [UInt8], w: Int, h: Int), _ strokes: [MStroke]) -> [Int] {
        let w = lb.w, h = lb.h
        func raster(_ plus: Bool) -> [Bool] {
            var out = [Bool](repeating: false, count: w * h)
            guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return out }
            ctx.setStrokeColor(gray: 1, alpha: 1); ctx.setFillColor(gray: 1, alpha: 1)
            ctx.setLineCap(.round); ctx.setLineJoin(.round)
            for s in strokes where s.plus == plus && !s.erase && !s.pts.isEmpty {
                let r = max(1.5, s.r * Double(w))
                ctx.setLineWidth(CGFloat(r * 2))
                let pts = s.pts.map { CGPoint(x: Double($0.x) * Double(w), y: (1 - Double($0.y)) * Double(h)) }
                if pts.count == 1 { ctx.fillEllipse(in: CGRect(x: pts[0].x - r, y: pts[0].y - r, width: r * 2, height: r * 2)) }
                else {
                    ctx.beginPath(); ctx.move(to: pts[0])
                    for p in pts.dropFirst() { ctx.addLine(to: p) }
                    ctx.strokePath()
                }
            }
            guard let d = ctx.data else { return out }
            let b = d.assumingMemoryBound(to: UInt8.self)
            for i in 0..<(w * h) { out[i] = b[i] > 127 }
            return out
        }
        let plusR = raster(true), minusR = raster(false)
        var cnt = [Int](repeating: 0, count: 256), pl = [Int](repeating: 0, count: 256), mi = [Int](repeating: 0, count: 256)
        for i in 0..<lb.px.count {
            let l = Int(lb.px[i])
            if l == 0 { continue }
            cnt[l] += 1
            if plusR[i] { pl[l] += 1 }
            if minusR[i] { mi[l] += 1 }
        }
        var sel: [Int] = []
        if !strokes.contains(where: { $0.plus }) {                      // только красное: берём всех найденных, кроме задетых
            for l in 1..<256 where cnt[l] > 0 && mi[l] == 0 { sel.append(l) }
            return sel
        }
        for l in 1..<256 where cnt[l] > 0 && pl[l] > 0 && pl[l] >= mi[l] { sel.append(l) }
        if sel.isEmpty {                                                // зелёное не попало ни в один объект: берём ближайший к его центру
            let pts = strokes.filter { $0.plus }.flatMap { $0.pts }
            guard !pts.isEmpty else { return [] }
            let cx = Int(pts.map { Double($0.x) }.reduce(0, +) / Double(pts.count) * Double(w)), cy = Int(pts.map { Double($0.y) }.reduce(0, +) / Double(pts.count) * Double(h))
            var best = Int.max, label = 0
            let reach = (strokes.filter { $0.plus }.map { $0.r }.max() ?? 0.02) * Double(w) * 2.5     // дальше этого от мазка объект не берём
            let limit = Int(reach * reach)
            for y in 0..<h { for x in 0..<w {
                let l = Int(lb.px[y * w + x])
                if l != 0 && mi[l] == 0 {
                    let d = (x - cx) * (x - cx) + (y - cy) * (y - cy)
                    if d < best { best = d; label = l }
                }
            } }
            if label != 0 && best <= limit { sel = [label] }
        }
        return sel
    }

    /// Слежение за несколькими объектами: берём те, что в основном лежат там, где было выбранное в прошлом кадре
    private static func trackLabels(_ lb: (px: [UInt8], w: Int, h: Int), _ prev: [UInt8]) -> [Int] {
        var inter = [Int](repeating: 0, count: 256), cnt = [Int](repeating: 0, count: 256)
        for i in 0..<lb.px.count {
            let l = Int(lb.px[i])
            if l != 0 { cnt[l] += 1; if prev[i] != 0 { inter[l] += 1 } }
        }
        var out: [Int] = []
        for l in 1..<256 where cnt[l] > 0 && Double(inter[l]) / Double(cnt[l]) > 0.4 { out.append(l) }
        if out.isEmpty {
            var best = 0, bv = 0.05
            for l in 1..<256 where cnt[l] > 0 {
                let v = Double(inter[l]) / Double(cnt[l])
                if v > bv { bv = v; best = l }
            }
            if best != 0 { out = [best] }
        }
        return out
    }

    private static func frameMask(_ cg: CGImage, _ ci: CIContext, people: Bool, pick: (x: Double, y: Double)?, brush: [MStroke]?, anchor: Bool, state: State) -> CGImage? {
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
            } else if let br = brush {
                guard let lb = labels(o.instanceMask) else { return nil }
                var sel: [Int] = []
                if anchor { sel = brushLabels(lb, br) }
                else if let prev = state.prevSel, prev.count == lb.px.count { sel = trackLabels(lb, prev) }
                guard !sel.isEmpty else { if anchor { state.miss = true }; return nil }
                var table = [Bool](repeating: false, count: 256)
                for l in sel { table[l] = true }
                state.prevSel = lb.px.map { table[Int($0)] ? 1 : 0 }
                chosen = IndexSet(sel)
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

    /// Силуэт людей в кадре (яркость — вероятность человека), подогнанный под размер маски и чуть расширенный
    private static func personMask(_ cg: CGImage, _ ci: CIContext, w: Int, h: Int) -> CIImage? {
        let req = VNGeneratePersonSegmentationRequest()
        req.qualityLevel = .balanced
        guard (try? VNImageRequestHandler(cgImage: cg, options: [:]).perform([req])) != nil, let pb = req.results?.first?.pixelBuffer else { return nil }
        let src = CIImage(cvPixelBuffer: pb)
        let sx = Double(w) / max(1, src.extent.width), sy = Double(h) / max(1, src.extent.height)
        let scaled = src.transformed(by: CGAffineTransform(scaleX: sx, y: sy))
        return scaled.applyingFilter("CIMorphologyMaximum", parameters: [kCIInputRadiusKey: 3.0]).cropped(to: CGRect(x: 0, y: 0, width: w, height: h))
    }

    /// Вырезает мазки «Стереть» из маски; там, где в кадре человек (person), вырез его не трогает
    private static func erased(_ m: CGImage, _ strokes: [MStroke], person: CIImage?, _ ci: CIContext) -> CGImage? {
        let w = m.width, h = m.height
        let gray = CGColorSpaceCreateDeviceGray()
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w, space: gray, bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return nil }
        ctx.setFillColor(gray: 0, alpha: 1); ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
        ctx.setStrokeColor(gray: 1, alpha: 1); ctx.setFillColor(gray: 1, alpha: 1)
        ctx.setLineCap(.round); ctx.setLineJoin(.round)
        for s in strokes where !s.pts.isEmpty {
            let r = max(1.5, s.r * Double(w))
            ctx.setLineWidth(CGFloat(r * 2))
            let pts = s.pts.map { CGPoint(x: Double($0.x) * Double(w), y: (1 - Double($0.y)) * Double(h)) }
            if pts.count == 1 { ctx.fillEllipse(in: CGRect(x: pts[0].x - r, y: pts[0].y - r, width: r * 2, height: r * 2)) }
            else {
                ctx.beginPath(); ctx.move(to: pts[0])
                for p in pts.dropFirst() { ctx.addLine(to: p) }
                ctx.strokePath()
            }
        }
        guard let eImg = ctx.makeImage() else { return nil }
        var cut = CIImage(cgImage: eImg)                                   // белое — что вырезать
        if let p = person {                                                // …кроме людей
            let notPerson = p.applyingFilter("CIColorInvert")
            cut = cut.applyingFilter("CIMultiplyCompositing", parameters: [kCIInputBackgroundImageKey: notPerson])
        }
        let keep = cut.applyingFilter("CIColorInvert")
        let out = CIImage(cgImage: m).applyingFilter("CIMultiplyCompositing", parameters: [kCIInputBackgroundImageKey: keep])
        guard let rgb = ci.createCGImage(out, from: CGRect(x: 0, y: 0, width: w, height: h)),
              let g2 = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w, space: gray, bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return nil }
        g2.draw(rgb, in: CGRect(x: 0, y: 0, width: w, height: h))
        return g2.makeImage()
    }

    private static func black(_ w: Int, _ h: Int) -> CGImage? {
        let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue)
        ctx?.setFillColor(gray: 0, alpha: 1)
        ctx?.fill(CGRect(x: 0, y: 0, width: w, height: h))
        return ctx?.makeImage()
    }

    /// Центр тяжести белого в маске (доли кадра, Y вниз); nil, если маска почти пуста
    private static func centroid(_ g: CGImage) -> (Double, Double, Double)? {
        let w = 64, h = max(1, 64 * g.height / max(1, g.width))
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue),
              let d = ctx.data else { return nil }
        ctx.draw(g, in: CGRect(x: 0, y: 0, width: w, height: h))
        let px = d.bindMemory(to: UInt8.self, capacity: w * h)
        var m = 0.0, sx = 0.0, sy = 0.0
        for y in 0..<h { for x in 0..<w { let v = Double(px[y * w + x]) / 255; m += v; sx += v * Double(x); sy += v * Double(y) } }
        guard m > Double(w * h) * 0.002 else { return nil }
        return ((sx / m + 0.5) / Double(w), (sy / m + 0.5) / Double(h), m / Double(w * h))      // третье — доля кадра, занятая объектом
    }

    /// Кадры маски заменяются фигурой, которая повторяет движение объекта
    private static func applyShape(kind: Int, pts: [Double]?, rect: CGRect, time: Double, req: MMaskRequest, n: Int, cents: [Int: (Double, Double, Double)], size: (Int, Int), masks: URL) {
        let keys = cents.keys.sorted()
        func near(_ idx: Int) -> (Double, Double, Double)? {
            let win = (max(0, idx - 2)...min(n - 1, idx + 2)).compactMap { cents[$0] }
            let k = Double(win.count)
            if !win.isEmpty { return (win.map { $0.0 }.reduce(0, +) / k, win.map { $0.1 }.reduce(0, +) / k, win.map { $0.2 }.reduce(0, +) / k) }
            guard let k = keys.min(by: { abs($0 - idx) < abs($1 - idx) }) else { return nil }
            return cents[k]
        }
        let refIdx = min(n - 1, max(0, Int(((time - req.from) * Double(req.fps)).rounded())))
        let ref = near(refIdx)
        let w = size.0, h = size.1
        for idx in 0..<n {
            var rect2 = rect
            if let r = ref, let c = near(idx) {
                // фигура держит то же место относительно объекта и растёт или уменьшается вместе с ним
                let sc = min(2.5, max(0.4, (c.2 / max(1e-6, r.2)).squareRoot()))
                let cx = c.0 + (rect.midX - r.0) * sc, cy = c.1 + (rect.midY - r.1) * sc
                rect2 = CGRect(x: cx - rect.width * sc / 2, y: cy - rect.height * sc / 2, width: rect.width * sc, height: rect.height * sc)
            }
            guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue) else { continue }
            ctx.setFillColor(gray: 0, alpha: 1); ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
            ctx.translateBy(x: 0, y: CGFloat(h)); ctx.scaleBy(x: 1, y: -1)
            let rr = CGRect(x: rect2.minX * Double(w), y: rect2.minY * Double(h), width: rect2.width * Double(w), height: rect2.height * Double(h))
            ctx.addPath(MShapes.path(kind, rr, pts: pts)); ctx.setFillColor(gray: 1, alpha: 1); ctx.fillPath()
            if let img = ctx.makeImage(), let png = NSBitmapImageRep(cgImage: img).representation(using: .png, properties: [:]) {
                try? png.write(to: masks.appendingPathComponent(String(format: "m%05d.png", idx)))
            }
        }
    }

    /// Делает кадры маски. Блокирует поток — вызывать не из главного
    static func make(tools: FFTools, req: MMaskRequest, cancelled: @escaping () -> Bool = { false }, progress: @escaping (Double) -> Void) -> (mask: MAutoMask?, error: String?) {
        let fm = FileManager.default
        guard let native = nativeSize(tools, req.path, at: req.from) else { return (nil, T("Не удалось прочитать кадры клипа")) }
        let long = max(native.0, native.1), k = min(1.0, Double(req.longSide) / Double(max(1, long)))
        let w = max(2, Int(Double(native.0) * k) / 2 * 2), h = max(2, Int(Double(native.1) * k) / 2 * 2)
        var result = MAutoMask()
        result.from = req.from; result.to = req.to; result.fps = req.fps; result.w = w; result.h = h
        let brushStrokes = req.strokes.filter { !$0.erase }, eraseStrokes = req.strokes.filter { $0.erase }
        let hasBrush = !brushStrokes.isEmpty, anchored = req.pick != nil || hasBrush
        result.people = req.people; result.picked = anchored; result.area = req.area != nil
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
        if anchored {
            let at = req.pick?.time ?? req.strokeTime
            anchorIdx = min(n - 1, max(0, Int(((at - req.from) * Double(req.fps)).rounded())))
            order = Array(anchorIdx..<n) + Array((0..<anchorIdx).reversed())
        }
        let ci = CIContext()
        let state = State()
        var anchorSel: [UInt8]?
        var anchorImage: CGImage?
        var done = 0
        var cents: [Int: (Double, Double, Double)] = [:]
        var msize = (0, 0)
        for idx in order {
            if state.miss { break }
            if cancelled() { return (nil, nil) }          // отменили — недоделанное не сохраняется
            if anchored && idx == anchorIdx - 1 && anchorIdx > 0 && order.firstIndex(of: idx) == n - anchorIdx {   // начало обратного прохода
                state.prevSel = anchorSel; state.prevImage = anchorImage
            }
            autoreleasepool {
                var img: CGImage?
                if let cg = MVision.image(frames.appendingPathComponent(String(format: "f%05d.jpg", idx))) {
                    img = frameMask(cg, ci, people: req.people, pick: req.pick.map { (x: $0.x, y: $0.y) }, brush: hasBrush ? brushStrokes : nil, anchor: idx == anchorIdx && anchored, state: state)
                    if img == nil { img = state.prevImage ?? black(cg.width, cg.height) }
                    if let a = req.area, let i = img { img = limited(i, to: a) }
                    if !eraseStrokes.isEmpty, let i = img {
                        let pm = req.people ? nil : personMask(cg, ci, w: i.width, h: i.height)
                        img = erased(i, eraseStrokes, person: pm, ci) ?? i
                    }
                }
                if let i = img {
                    if req.shapeKind != nil { msize = (i.width, i.height); if let c = centroid(i) { cents[idx] = c } }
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
        if state.miss { return (nil, T("Кисть не задела ни одного найденного объекта. Apple Vision не видит этот предмет (тонкие и мелкие предметы часто не находит). Закрасьте крупнее или выберите другой объект.")) }
        guard fm.fileExists(atPath: masks.appendingPathComponent("m00000.png").path) else { return (nil, T("Маска не получилась")) }
        if let sk = req.shapeKind, let sr = req.shapeRect, msize.0 > 0 {
            applyShape(kind: sk, pts: req.shapePts, rect: sr, time: req.shapeTime, req: req, n: n, cents: cents, size: msize, masks: masks)
        }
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
    var tool = 1 { didSet { guard tool != oldValue else { return }; window?.invalidateCursorRects(for: self); needsDisplay = true } }   // 1 — зелёная кисть, 2 — красная, 4 — ластик мазков, 5 — фигура (выбрана в списке)
    private var hover: NSPoint?
    var brushR = 0.035             // радиус кисти, доля ширины кадра
    var strokes: [MStroke] = []
    var shapeKind: Int?            // фигура-вырез и её прямоугольник (доли кадра, Y вниз)
    var shapeRect: CGRect?
    var shapeChanged = false
    var shapePts: [Double]?                     // своя фигура: точки в её прямоугольнике (−1…1)
    var draft: [CGPoint] = []                   // нарисованное, пока контур не замкнут (доли кадра)
    private var freehand: [CGPoint] = []
    private var drawingShape: Bool { tool == 5 && shapeKind == MShapes.custom && shapeRect == nil }
    /// Замыкает нарисованный контур: прямоугольник — по его краям, точки — внутри него
    func finishDraft() {
        let d = draft + freehand
        draft = []; freehand = []
        needsDisplay = true
        guard d.count >= 3 else { return }
        let x0 = d.map { $0.x }.min()!, x1 = d.map { $0.x }.max()!, y0 = d.map { $0.y }.min()!, y1 = d.map { $0.y }.max()!
        let w = x1 - x0, h = y1 - y0
        guard w > 0.02, h > 0.02 else { return }
        let step = max(1, (d.count + 199) / 200)
        var pts: [Double] = []
        for i in stride(from: 0, to: d.count, by: step) {
            pts.append(Double((d[i].x - x0) / w * 2 - 1))
            pts.append(Double((d[i].y - y0) / h * 2 - 1))
        }
        guard pts.count >= 6 else { return }
        shapePts = pts; shapeRect = CGRect(x: x0, y: y0, width: w, height: h); shapeChanged = true
    }
    private var shapeMode = 0, shapeGrab = CGPoint.zero, shapeFixed = CGPoint.zero      // 1 — двигаем, 2 — тянем за угол
    private var start: CGPoint?
    private var dragged = false
    override var isFlipped: Bool { true }

    init(image: NSImage, size: NSSize) {
        self.image = image
        super.init(frame: NSRect(origin: .zero, size: size))
    }
    required init?(coder: NSCoder) { nil }

    // масштаб: щипок на трекпаде (⌥ + прокрутка на мыши), сдвиг — прокрутка двумя пальцами, двойное касание — приблизить/вернуть
    private(set) var zoom: CGFloat = 1
    private var ox: CGFloat = 0, oy: CGFloat = 0           // сдвиг кадра в точках вида

    private func norm(_ p: NSPoint) -> CGPoint {
        let w = max(1, bounds.width) * zoom, h = max(1, bounds.height) * zoom
        return CGPoint(x: min(1, max(0, (p.x - ox) / w)), y: min(1, max(0, (p.y - oy) / h)))
    }
    /// «Ластик»: убирает мазки, которых коснулась кисть
    private func removeStrokes(at q: CGPoint) {
        let rr = brushR / Double(zoom)
        let before = strokes.count
        strokes.removeAll { st in
            let reach = (st.r + rr) * Double(bounds.width)
            func near(_ a: CGPoint) -> Bool { Double(hypot((a.x - q.x) * bounds.width, (a.y - q.y) * bounds.height)) <= reach }
            for i in 0..<st.pts.count {
                if near(st.pts[i]) { return true }
                if i > 0, near(CGPoint(x: (st.pts[i].x + st.pts[i - 1].x) / 2, y: (st.pts[i].y + st.pts[i - 1].y) / 2)) { return true }
            }
            return false
        }
        if strokes.count != before { needsDisplay = true }
    }
    private func clampPan() {
        ox = min(0, max(bounds.width * (1 - zoom), ox)); oy = min(0, max(bounds.height * (1 - zoom), oy))
    }
    private func setZoom(_ z: CGFloat, at p: NSPoint) {
        let nz = min(6, max(1, z))
        guard abs(nz - zoom) > 0.0005 else { return }
        let ix = (p.x - ox) / zoom, iy = (p.y - oy) / zoom        // точка кадра под курсором остаётся на месте
        zoom = nz
        ox = p.x - ix * zoom; oy = p.y - iy * zoom
        clampPan(); needsDisplay = true
    }
    override func setFrameSize(_ newSize: NSSize) {
        let ow = frame.width, oh = frame.height
        super.setFrameSize(newSize)
        if ow > 1, oh > 1, zoom > 1 { ox *= newSize.width / ow; oy *= newSize.height / oh }
        clampPan(); needsDisplay = true
    }
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        for a in trackingAreas { removeTrackingArea(a) }
        addTrackingArea(NSTrackingArea(rect: bounds, options: [.mouseMoved, .mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self, userInfo: nil))
    }
    override func mouseMoved(with e: NSEvent) { hover = convert(e.locationInWindow, from: nil); needsDisplay = true }
    override func mouseExited(with e: NSEvent) { hover = nil; needsDisplay = true }
    override func resetCursorRects() { addCursorRect(bounds, cursor: tool == 5 ? .arrow : .crosshair) }
    override func magnify(with e: NSEvent) { setZoom(zoom * (1 + e.magnification), at: convert(e.locationInWindow, from: nil)) }
    override func smartMagnify(with e: NSEvent) { setZoom(zoom > 1.01 ? 1 : 3, at: convert(e.locationInWindow, from: nil)) }
    override func scrollWheel(with e: NSEvent) {
        if e.modifierFlags.contains(.option) { setZoom(zoom * (1 + e.scrollingDeltaY * 0.02), at: convert(e.locationInWindow, from: nil)); return }
        guard zoom > 1 else { super.scrollWheel(with: e); return }
        ox += e.scrollingDeltaX; oy += e.scrollingDeltaY
        clampPan(); needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        NSBezierPath(rect: bounds).addClip()
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        let tf = NSAffineTransform(); tf.translateX(by: ox, yBy: oy); tf.scale(by: zoom); tf.concat()
        let z = zoom
        image.draw(in: bounds, from: .zero, operation: .copy, fraction: 1, respectFlipped: true, hints: nil)
        for st in strokes where !st.pts.isEmpty {
            let path = NSBezierPath()
            path.lineWidth = max(3 / z, CGFloat(st.r) * bounds.width * 2)
            path.lineCapStyle = .round; path.lineJoinStyle = .round
            let pts = st.pts.map { NSPoint(x: $0.x * bounds.width, y: $0.y * bounds.height) }
            path.move(to: pts[0])
            if pts.count == 1 { path.line(to: pts[0]) } else { for q in pts.dropFirst() { path.line(to: q) } }
            (st.plus ? NSColor.systemGreen : NSColor.systemRed).withAlphaComponent(0.5).setStroke()
            path.stroke()
        }
        if let k = shapeKind, let sr = shapeRect {
            let rr = CGRect(x: sr.minX * bounds.width, y: sr.minY * bounds.height, width: sr.width * bounds.width, height: sr.height * bounds.height)
            let cg = NSGraphicsContext.current!.cgContext
            cg.addPath(MShapes.path(k, rr, pts: shapePts)); cg.setFillColor(NSColor.systemCyan.withAlphaComponent(0.22).cgColor); cg.fillPath()
            cg.addPath(MShapes.path(k, rr, pts: shapePts)); cg.setStrokeColor(NSColor.systemCyan.cgColor); cg.setLineWidth(2 / z); cg.strokePath()
            if tool == 5 {
                for c in [CGPoint(x: rr.minX, y: rr.minY), CGPoint(x: rr.maxX, y: rr.minY), CGPoint(x: rr.minX, y: rr.maxY), CGPoint(x: rr.maxX, y: rr.maxY)] {
                    let h = CGRect(x: c.x - 5 / z, y: c.y - 5 / z, width: 10 / z, height: 10 / z)
                    cg.setFillColor(NSColor.white.cgColor); cg.fill(h); cg.setStrokeColor(NSColor.systemCyan.cgColor); cg.setLineWidth(1.5 / z); cg.stroke(h)
                }
            }
        }
        if drawingShape {
            let pts = (draft + freehand).map { NSPoint(x: $0.x * bounds.width, y: $0.y * bounds.height) }
            if let first = pts.first {
                let p = NSBezierPath(); p.lineWidth = 2.5 / z; p.lineJoinStyle = .round
                p.move(to: first); for q in pts.dropFirst() { p.line(to: q) }
                NSColor.systemCyan.setStroke(); p.stroke()
                NSColor.systemCyan.setFill(); NSBezierPath(ovalIn: NSRect(x: first.x - 6 / z, y: first.y - 6 / z, width: 12 / z, height: 12 / z)).fill()
            }
            let tip = (" " + T("Обведите фигуру мышкой или щёлкайте по углам; замкнуть — щелчок по первой точке") + " ") as NSString
            tip.draw(at: NSPoint(x: (6 - ox) / z, y: (6 - oy) / z), withAttributes: [.font: NSFont.systemFont(ofSize: 11 / z), .foregroundColor: NSColor.white,
                                                                                     .backgroundColor: NSColor.black.withAlphaComponent(0.65)])
        }
        if let pt = point {                                   // точка объекта из закладки или прежней маски
            let c = NSPoint(x: pt.x * bounds.width, y: pt.y * bounds.height)
            let o = NSBezierPath(ovalIn: NSRect(x: c.x - 9 / z, y: c.y - 9 / z, width: 18 / z, height: 18 / z)); o.lineWidth = 3 / z
            NSColor.white.setStroke(); o.stroke()
            let i = NSBezierPath(ovalIn: NSRect(x: c.x - 9 / z, y: c.y - 9 / z, width: 18 / z, height: 18 / z)); i.lineWidth = 1.2 / z
            NSColor.systemGreen.setStroke(); i.stroke()
        }
        if tool != 5, let hp = hover {                                  // кружок кисти под курсором: видно, что кисть включена и какого она размера
            let c = NSPoint(x: (hp.x - ox) / z, y: (hp.y - oy) / z), r = CGFloat(brushR) * bounds.width / z
            let o = NSBezierPath(ovalIn: NSRect(x: c.x - r, y: c.y - r, width: r * 2, height: r * 2)); o.lineWidth = 1.5 / z
            (tool == 1 ? NSColor.systemGreen : (tool == 4 ? NSColor.labelColor : NSColor.systemRed)).setStroke(); o.stroke()
        }
    }

    override func mouseDown(with e: NSEvent) {
        start = convert(e.locationInWindow, from: nil); dragged = false; hover = start
        if drawingShape { freehand = []; return }
        if tool == 5 {
            let q = norm(start!)
            shapeMode = 0
            if let sr = shapeRect, shapeKind != nil {
                let tol = 12 / zoom
                let corners = [CGPoint(x: sr.minX, y: sr.minY), CGPoint(x: sr.maxX, y: sr.minY), CGPoint(x: sr.minX, y: sr.maxY), CGPoint(x: sr.maxX, y: sr.maxY)]
                for (i, c) in corners.enumerated() where hypot((c.x - q.x) * bounds.width, (c.y - q.y) * bounds.height) < tol {
                    shapeMode = 2; shapeFixed = corners[3 - i]
                }
                if shapeMode == 0, sr.contains(q) { shapeMode = 1; shapeGrab = CGPoint(x: q.x - sr.minX, y: q.y - sr.minY) }
            }
            if shapeMode == 0, shapeKind != nil { shapeMode = 2; shapeFixed = q; shapeRect = CGRect(x: q.x, y: q.y, width: 0.001, height: 0.001) }
        }
        else if tool == 4 { removeStrokes(at: norm(start!)); needsDisplay = true }
        else { strokes.append(MStroke(pts: [norm(start!)], r: brushR / Double(zoom), plus: tool == 1)); needsDisplay = true }
    }
    override func mouseDragged(with e: NSEvent) {
        guard let s = start else { return }
        if drawingShape {
            let p = convert(e.locationInWindow, from: nil)
            if !dragged, hypot(p.x - s.x, p.y - s.y) < 4 { return }
            if !dragged { dragged = true; freehand = [norm(s)] }
            if let l = freehand.last, hypot((norm(p).x - l.x) * bounds.width, (norm(p).y - l.y) * bounds.height) * zoom >= 5 { freehand.append(norm(p)); needsDisplay = true }
            return
        }
        if tool == 5 {
            let q = norm(convert(e.locationInWindow, from: nil))
            if shapeMode == 1, let sr = shapeRect {
                shapeRect = CGRect(x: min(1 - 0.01, max(-0.5, q.x - shapeGrab.x)), y: min(1 - 0.01, max(-0.5, q.y - shapeGrab.y)), width: sr.width, height: sr.height)
                shapeChanged = true
            } else if shapeMode == 2 {
                shapeRect = CGRect(x: min(q.x, shapeFixed.x), y: min(q.y, shapeFixed.y), width: max(0.02, abs(q.x - shapeFixed.x)), height: max(0.02, abs(q.y - shapeFixed.y)))
                shapeChanged = true
            }
            needsDisplay = true
            return
        }
        hover = convert(e.locationInWindow, from: nil); needsDisplay = true
        let q = norm(hover!)
        if tool == 4 { removeStrokes(at: q); return }
        if var last = strokes.last, let lp = last.pts.last, hypot(q.x - lp.x, q.y - lp.y) > 0.004 / zoom {
            last.pts.append(q); strokes[strokes.count - 1] = last
        }
    }
    override func mouseUp(with e: NSEvent) {
        if drawingShape {
            let q = norm(convert(e.locationInWindow, from: nil))
            if dragged {
                // одна линия от руки замыкается сама; начатый щелчками контур — продолжается
                if draft.isEmpty { finishDraft() } else { draft += freehand; freehand = [] }
            } else if draft.count >= 3, let f = draft.first, e.clickCount > 1 || hypot((q.x - f.x) * bounds.width, (q.y - f.y) * bounds.height) * zoom < 10 {
                finishDraft()
            } else {
                draft.append(q)
            }
            start = nil; needsDisplay = true
            return
        }
        start = nil; shapeMode = 0
    }
}

/// Ползунок размера кисти: своя отрисовка и своя обработка мыши (щелчок ставит значение, протяжка двигает в обе стороны)
final class MBrushSlider: NSView {
    var minV = 0.01, maxV = 0.12
    var value = 0.035 { didSet { needsDisplay = true } }
    var onChange: ((Double) -> Void)?
    override var isFlipped: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    private let knobR: CGFloat = 8
    private func knobX(_ v: Double) -> CGFloat {
        knobR + CGFloat((v - minV) / (maxV - minV)) * max(1, bounds.width - 2 * knobR)
    }
    private func set(from p: NSPoint) {
        let t = min(1, max(0, Double((p.x - knobR) / max(1, bounds.width - 2 * knobR))))
        value = minV + t * (maxV - minV)
        onChange?(value)
    }
    override func mouseDown(with e: NSEvent) { set(from: convert(e.locationInWindow, from: nil)) }
    override func mouseDragged(with e: NSEvent) { set(from: convert(e.locationInWindow, from: nil)) }
    override func draw(_ dirtyRect: NSRect) {
        let cy = bounds.midY, kx = knobX(value)
        NSColor.tertiaryLabelColor.withAlphaComponent(0.45).setFill()
        NSBezierPath(roundedRect: NSRect(x: 2, y: cy - 2, width: bounds.width - 4, height: 4), xRadius: 2, yRadius: 2).fill()
        NSColor.controlAccentColor.setFill()
        NSBezierPath(roundedRect: NSRect(x: 2, y: cy - 2, width: max(0, kx - 2), height: 4), xRadius: 2, yRadius: 2).fill()
        let knob = NSBezierPath(ovalIn: NSRect(x: kx - knobR, y: cy - knobR, width: knobR * 2, height: knobR * 2))
        NSGraphicsContext.saveGraphicsState()
        let sh = NSShadow()
        sh.shadowColor = NSColor.black.withAlphaComponent(0.3); sh.shadowBlurRadius = 2; sh.shadowOffset = NSSize(width: 0, height: -1)
        sh.set()
        NSColor.white.setFill(); knob.fill()
        NSGraphicsContext.restoreGraphicsState()
        NSColor.black.withAlphaComponent(0.18).setStroke(); knob.lineWidth = 0.5; knob.stroke()
    }
}

/// Содержимое окна маски: кадр занимает всё свободное место, блок кнопок остаётся своего размера
final class MMaskPanelBox: NSView {
    var relayout: ((NSRect) -> Void)?
    override func resizeSubviews(withOldSize oldSize: NSSize) {
        super.resizeSubviews(withOldSize: oldSize)
        relayout?(bounds)
    }
}

/// Закрытие окна крестиком = «Отмена»
final class MMaskWinDelegate: NSObject, NSWindowDelegate {
    let onClose: () -> Void
    init(_ f: @escaping () -> Void) { onClose = f }
    func windowWillClose(_ notification: Notification) { onClose() }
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
    /// Правая кнопка по голубой закладке найденного объекта: клип выбирается, маркер встаёт на закладку, окно маски открывается с этим объектом
    func maskFromMark(_ clip: MClip, _ mk: MMark) {
        guard let pt = mk.pt, pt.count == 2 else { return }
        guard clip.amask?.dir.isEmpty != false else { message = T("У клипа уже есть маска: удалите её, чтобы выбрать другой объект"); return }
        selection = clip.id
        playhead = clip.start + (clip.isRev ? (clip.outPoint - mk.time) : (mk.time - clip.inPoint)) / clip.speed
        openAutoMaskPanel(preset: (x: pt[0], y: pt[1], people: mk.obj == "people" || mk.obj == "faces"))
    }

    func openAutoMaskPanel(preset: (x: Double, y: Double, people: Bool)? = nil) {
        guard busyText == nil, let tools = ToolsManager.shared.tools, let c = selected, c.kind == .video else { return }
        if isLocked(c) { warnLocked(); return }
        if bgBusy(clip: c.id) { message = T("Для этого клипа маска уже считается — ход слева внизу"); return }
        if c.isRev { message = T("В развёрнутом клипе маска не делается"); return }
        if c.outPoint - c.inPoint > 180 { message = T("Маска делается для клипов до 3 минут — разрежьте клип"); return }
        let t = playhead
        let u = (t > c.start && t < c.end) ? t - c.start : c.duration / 2
        // маска уже есть: окно открывается на том кадре, где рисовали, с теми же мазками (если кадр отрезали — на текущем, без них)
        let editing = c.amask?.savedTime != nil
        var u0 = u, sameFrame = false
        if editing, let a = c.amask?.savedTime, a >= c.inPoint - 0.05, a <= c.outPoint + 0.05 {
            u0 = min(c.duration, max(0, (a - c.inPoint) / c.speed)); sameFrame = true
        }
        let src = c.srcTime(at: u0)
        guard let img = Self.rawFrame(c, at: c.start + u0, ffmpeg: tools.ffmpeg, width: 720) else { message = T("Не удалось прочитать кадры клипа"); return }
        let asp = max(0.2, img.size.width / max(1, img.size.height))
        let vw = min(560, 340 * asp), vh = vw / asp
        let pickView = MMaskPickView(image: img, size: NSSize(width: vw, height: vh))
        if let am = c.amask, editing {
            if sameFrame {
                pickView.strokes = am.strokes.filter { !$0.erase }
                if let p = am.pickPt, p.count == 2 { pickView.point = CGPoint(x: p[0], y: p[1]) }
            }
            pickView.shapeKind = am.shapeKind
            pickView.shapePts = am.shapePts
            if let a = am.shapeRect, a.count == 4 { pickView.shapeRect = CGRect(x: a[0], y: a[1], width: a[2], height: a[3]) }
        }
        pickView.toolTip = T("Щипок — масштаб, прокрутка двумя пальцами — сдвиг, двойное касание — приблизить")
        pickView.autoresizingMask = []
        let ctlH: CGFloat = 240, topY: CGFloat = ctlH + 16
        let cw: CGFloat = 720, ch = topY + 14 + vh
        let hint = NSTextField(wrappingLabelWithString: T("Зелёной кистью закрасьте тех, кто нужен (можно нескольких), красной — тех, кто не нужен. Ничего не закрашено — маска по всем найденным. «Ластик» убирает мазки. Щипок (⌥ + прокрутка на мыши) приближает кадр, два пальца сдвигают; чем крупнее кадр, тем тоньше кисть. «Фигура»: овал, звезда, сердце или своя — она становится маской вместо контура и движется вместе с объектом. Фигуру тянут мышкой, за углы меняют размер; чтобы вернуться к кистям, нажмите кисть, а чтобы снова подвинуть — выберите ту же фигуру в списке."))
        hint.font = .systemFont(ofSize: 11); hint.textColor = .secondaryLabelColor
        hint.frame = NSRect(x: 0, y: 108, width: 680, height: 88)
        let l = NSTextField(labelWithString: T("Искать"))
        l.frame = NSRect(x: 0, y: 10, width: 56, height: 20)
        let pop = NSPopUpButton(frame: NSRect(x: 58, y: 6, width: 190, height: 26), pullsDown: false)
        pop.addItems(withTitles: [T("Люди и предметы"), T("Только люди")])
        pop.selectItem(at: (c.amask?.people ?? preset?.people ?? false) ? 1 : 0)
        if let p = preset, !editing { pickView.point = CGPoint(x: p.x, y: p.y) }
        let segTools = [1, 2, 4]
        let seg = NSSegmentedControl(labels: [T("Кисть +"), T("Кисть −"), T("Ластик")], trackingMode: .selectOne, target: nil, action: nil)
        seg.selectedSegment = 0
        seg.selectedSegmentBezelColor = .controlAccentColor        // выбранный инструмент хорошо виден
        seg.frame = NSRect(x: 0, y: 42, width: 280, height: 24)
        seg.toolTip = T("Ластик убирает отдельные мазки: проведите по ним")
        let sl = NSTextField(labelWithString: T("Размер"))
        sl.frame = NSRect(x: 0, y: 78, width: 46, height: 20)
        let slider = MBrushSlider(frame: NSRect(x: 48, y: 77, width: 110, height: 22))
        let b3 = NSButton(title: T("Сбросить мазки"), target: nil, action: nil)
        b3.frame = NSRect(x: 166, y: 74, width: 130, height: 26); b3.bezelStyle = .rounded
        let r3 = Reset { pickView.strokes = []; pickView.point = nil; pickView.needsDisplay = true }
        let shapePop = NSPopUpButton(frame: NSRect(x: seg.frame.maxX + 6, y: 41, width: 130, height: 26), pullsDown: false)
        shapePop.addItems(withTitles: [T("Без фигуры")] + MShapes.names.map { T($0) } + [T("Своя — нарисовать")])
        shapePop.selectItem(at: (pickView.shapeKind ?? -1) + 1)
        let setShape: (Int) -> Void = { k in
            pickView.shapeKind = k
            pickView.draft = []
            if k == MShapes.custom { pickView.shapeRect = nil; pickView.shapePts = nil }          // рисуется на кадре заново
            else if pickView.shapeRect == nil { pickView.shapeRect = CGRect(x: 0.3, y: 0.25, width: 0.4, height: 0.5) }
            pickView.shapeChanged = true
            shapePop.selectItem(at: k + 1)
            pickView.needsDisplay = true
        }
        let rPop = Reset {
            let i = shapePop.indexOfSelectedItem
            if i <= 0 {
                pickView.shapeKind = nil; pickView.shapeRect = nil; pickView.draft = []; pickView.shapeChanged = true; pickView.needsDisplay = true
                if pickView.tool == 5 { seg.selectedSegment = 0; pickView.tool = 1 }
            }
            else {
                // тот же пункт снова — вернуться к перемещению фигуры, не сбрасывая её
                if pickView.shapeKind != i - 1 || pickView.shapeRect == nil || pickView.tool == 5 { setShape(i - 1) }
                seg.selectedSegment = -1; pickView.tool = 5
            }
        }
        shapePop.target = rPop; shapePop.action = #selector(Reset.go)
        let rSeg = Reset { pickView.tool = segTools[max(0, seg.selectedSegment)] }
        seg.target = rSeg; seg.action = #selector(Reset.go)
        slider.onChange = { v in pickView.brushR = v; pickView.needsDisplay = true }
        b3.target = r3; b3.action = #selector(Reset.go)
        // блок кнопок и ползунков фиксированного размера, внизу по центру; при растягивании окна растёт только кадр
        let ctl = NSView(frame: NSRect(x: (cw - 680) / 2, y: 8, width: 680, height: ctlH))
        ctl.autoresizingMask = [.minXMargin, .maxXMargin]
        let ctlItems: [NSView] = [hint, seg, sl, slider, b3, l, pop, shapePop]
        ctlItems.forEach { $0.frame.origin.y += 40; ctl.addSubview($0) }
        var ok = false
        let okR = Reset { ok = true; NSApp.stopModal() }
        let cancelR = Reset { NSApp.stopModal() }
        let okB = NSButton(title: T("Сделать маску"), target: okR, action: #selector(Reset.go))
        okB.frame = NSRect(x: 550, y: 4, width: 130, height: 30); okB.bezelStyle = .rounded; okB.keyEquivalent = "\r"
        let cancelB = NSButton(title: T("Отмена"), target: cancelR, action: #selector(Reset.go))
        cancelB.frame = NSRect(x: 450, y: 4, width: 90, height: 30); cancelB.bezelStyle = .rounded; cancelB.keyEquivalent = "\u{1b}"
        ctl.addSubview(okB); ctl.addSubview(cancelB)
        let box = MMaskPanelBox(frame: NSRect(x: 0, y: 0, width: cw, height: ch))
        box.addSubview(pickView); box.addSubview(ctl)
        box.relayout = { b in
            let aw = max(100, b.width - 24), ah = max(100, b.height - topY - 14)
            let w = min(aw, ah * asp), h = w / asp
            pickView.frame = NSRect(x: ((b.width - w) / 2).rounded(), y: topY + ((ah - h) / 2).rounded(), width: w.rounded(), height: h.rounded())
        }
        box.relayout?(box.bounds)
        let win = NSWindow(contentRect: NSRect(x: 0, y: 0, width: cw, height: ch), styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
        win.title = T("Маска по человеку и предмету")
        win.isReleasedWhenClosed = false
        win.contentView = box
        win.contentMinSize = NSSize(width: cw, height: ch)         // можно только увеличивать
        let del = MMaskWinDelegate { NSApp.stopModal() }
        win.delegate = del
        // окно помнит свой размер и место
        let frameKey = "MaskWindowFrame"
        if let str = UserDefaults.standard.string(forKey: frameKey) {
            var r = NSRectFromString(str)
            r.size.width = max(r.width, win.frame.width); r.size.height = max(r.height, win.frame.height)
            if NSScreen.screens.contains(where: { $0.visibleFrame.intersects(r) }) { win.setFrame(r, display: false) } else { win.center() }
        } else { win.center() }
        NSApp.runModal(for: win)
        UserDefaults.standard.set(NSStringFromRect(win.frame), forKey: frameKey)
        win.delegate = nil
        win.orderOut(nil)
        withExtendedLifetime([r3, rSeg, rPop, okR, cancelR, del]) {}
        guard ok else { return }
        pickView.finishDraft()                                  // незамкнутый контур замыкается сам
        let people = pop.indexOfSelectedItem == 1
        let allStrokes = pickView.strokes
        let shapeT = (editing && !pickView.shapeChanged) ? (c.amask?.shapeTime ?? src) : src
        let anchor = src
        let hasPlus = allStrokes.contains { !$0.erase }        // красные без зелёных = все найденные, кроме задетых
        let req = MMaskRequest(path: c.path, from: c.inPoint, to: c.outPoint, fps: min(30, max(12, project.fps)), people: people,
                               pick: hasPlus ? nil : pickView.point.map { (x: Double($0.x), y: Double($0.y), time: anchor) }, area: nil,
                               longSide: min(1920, max(960, max(project.width, project.height))),
                               strokes: allStrokes, strokeTime: anchor,
                               shapeKind: pickView.shapeRect == nil ? nil : pickView.shapeKind, shapeRect: pickView.shapeKind == nil ? nil : pickView.shapeRect,
                               shapeTime: shapeT, shapePts: pickView.shapeKind == MShapes.custom ? pickView.shapePts : nil)
        let id = c.id, old = c.amask
        let keepStrokes = allStrokes, keepPt = pickView.point.map { [Double($0.x), Double($0.y)] }
        // в фоне: окно не закрывается, ход и отмена — слева внизу; можно работать дальше
        let task = startBg(Tf("Маска: %@", c.name), clip: id)
        task.progress = 0
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let r = MAutoMaskMaker.make(tools: tools, req: req, cancelled: { task.cancelled }) { p in DispatchQueue.main.async { task.progress = p } }
            DispatchQueue.main.async {
                guard let self = self else { return }
                self.finishBg(task)
                if task.cancelled { return }
                guard var m = r.mask else { self.message = r.error ?? T("Маска не получилась"); return }
                m.strokes = keepStrokes; if let sk = req.shapeKind, let sr = req.shapeRect { m.shapeKind = sk; m.shapeRect = [Double(sr.minX), Double(sr.minY), Double(sr.width), Double(sr.height)]; m.shapeTime = req.shapeTime; m.shapePts = req.shapePts }
                m.savedTime = anchor; m.pickPt = keepPt; m.areaRect = nil
                if let o = old { m.mode = o.mode; m.amount = o.amount; m.grow = o.grow; m.feather = o.feather; m.invert = o.invert; m.cExp = o.cExp; m.cSat = o.cSat; m.cWarm = o.cWarm }
                self.editClip(id) { c in m.hand = c.amask?.hand; c.amask = m }
            }
        }
    }

    func removeAutoMask() {
        guard let c = selected else { return }
        editClip(c.id) { c in
            guard var a = c.amask, !(a.hand ?? []).isEmpty else { c.amask = nil; return }
            // ручные фигуры остаются
            a.dir = ""; a.from = 0; a.to = 0; a.strokes = []; a.savedTime = nil; a.pickPt = nil
            a.shapeKind = nil; a.shapeRect = nil; a.shapeTime = nil; a.shapePts = nil; a.picked = false; a.people = false
            c.amask = a
        }
    }
}
