// Рукописный рисунок. В файле он лежит так же, как в PowerPoint: линии в InkML и запасная картинка для программ, которые их не понимают.
import AppKit

struct InkPoint {
    var x: Double, y: Double
    var f = 0.75                       // нажим, 0…1; у мыши он постоянный
    var p: CGPoint { P(x, y) }
    init(_ p: CGPoint, _ f: Double = 0.75) { x = Double(p.x); y = Double(p.y); self.f = f }
}

struct InkBrush: Codable, Hashable {
    enum Look: String, Codable, CaseIterable {
        case pen, pencil, marker, galaxy, rainbow, gold, silver
        var title: String {
            switch self {
            case .pen: return "Ручка"
            case .pencil: return "Карандаш"
            case .marker: return "Маркер"
            case .galaxy: return "Галактика"
            case .rainbow: return "Радуга"
            case .gold: return "Золото"
            case .silver: return "Серебро"
            }
        }
        /// Рисунок пера вместо цвета
        var own: Bool { [.galaxy, .rainbow, .gold, .silver].contains(self) }
    }
    var look = Look.pen
    var hex = "000000"
    var width = 2.0                    // в пунктах слайда
    var alpha = 1.0
    var nib: CGSize { look == .marker ? CGSize(width: width / 2, height: width) : CGSize(width: width, height: width) }
}

struct InkTrace {
    var pts: [InkPoint]
    var brush: InkBrush

    /// Охват точек без толщины пера
    static func bounds(_ l: [InkTrace]) -> CGRect {
        var x0 = Double.infinity, y0 = Double.infinity, x1 = -Double.infinity, y1 = -Double.infinity
        for t in l { for q in t.pts { x0 = min(x0, q.x); x1 = max(x1, q.x); y0 = min(y0, q.y); y1 = max(y1, q.y) } }
        return x0 <= x1 ? R(x0, y0, x1 - x0, y1 - y0) : .zero
    }
    /// Насколько перо выступает за точки
    static func reach(_ l: [InkTrace]) -> Double { (l.map { $0.brush.width }.max() ?? 1) / 2 }

    /// Проходит ли линия ближе r к отрезку ab
    func near(_ a: CGPoint, _ b: CGPoint, _ r: Double) -> Bool {
        guard let first = pts.first else { return false }
        if pts.count == 1 { return Ink.distance(first.p, a, b) <= r }
        for i in 1..<pts.count where Ink.distance(pts[i - 1].p, pts[i].p, a, b) <= r { return true }
        return false
    }
}

/// Разобранный рисунок из файла
final class InkDrawing {
    let traces: [InkTrace], bounds: CGRect
    private var key = CGSize(width: -1, height: -1), ready: [(path: CGPath, brush: InkBrush)] = []

    init(_ t: [InkTrace]) { traces = t; bounds = InkTrace.bounds(t) }

    /// Линии внутри рамки w×h: точки растягиваются вместе с ней, толщина пера — нет
    private func fitted(_ w: Double, _ h: Double) -> [InkTrace] {
        let bw = Double(bounds.width), bh = Double(bounds.height), ox = Double(bounds.minX), oy = Double(bounds.minY)
        let kx = bw > 0.05 ? w / bw : 1, ky = bh > 0.05 ? h / bh : 1
        return traces.map { t in
            var n = t
            for i in n.pts.indices { n.pts[i].x = (n.pts[i].x - ox) * kx; n.pts[i].y = (n.pts[i].y - oy) * ky }
            return n
        }
    }
    func shapes(_ w: Double, _ h: Double) -> [(path: CGPath, brush: InkBrush)] {
        let k = CGSize(width: w, height: h)
        if k != key { key = k; ready = fitted(w, h).map { (path: Ink.outline($0), brush: $0.brush) } }
        return ready
    }
    /// Линии на слайде: с учётом места, поворота и отражения
    func placed(_ f: Frame) -> [InkTrace] {
        let m = f.transform(flip: true), plain = m.isIdentity
        return fitted(f.w, f.h).map { t in
            var n = t
            for i in n.pts.indices {
                n.pts[i].x += f.x; n.pts[i].y += f.y
                if !plain { let q = n.pts[i].p.applying(m); n.pts[i].x = Double(q.x); n.pts[i].y = Double(q.y) }
            }
            return n
        }
    }
}

enum Ink {
    static let type = "application/inkml+xml"
    static var rubbed = Set<String>()             // рисунки, которых сейчас касается ластик
    private static let cm = 72 / 2.54              // пунктов в сантиметре

    // MARK: Где рисунок в разметке

    /// Объект contentPart и путь к нему внутри объекта верхнего уровня
    static func content(_ n: XNode) -> (node: XNode, path: [Int])? {
        if n.local == "contentPart" { return (n, []) }
        guard n.local == "AlternateContent" else { return nil }
        for (i, c) in n.kids.enumerated() where c.local == "Choice" {
            for (j, k) in c.kids.enumerated() where k.local == "contentPart" { return (k, [i, j]) }
        }
        return nil
    }
    static func isInk(_ n: XNode) -> Bool { content(n) != nil }

    private struct Place: Hashable { let deck: ObjectIdentifier, part: String }
    private static var links: [Place: [String: String]] = [:]
    private static var parsed: [ObjectIdentifier: (Blob, InkDrawing)] = [:]
    /// После правки связи слайда могли измениться
    static func forget() { links = [:] }

    static func drawing(_ deck: Deck, _ part: String, _ c: XNode) -> InkDrawing? {
        guard let id = c.rAttr("id") else { return nil }
        let k = Place(deck: ObjectIdentifier(deck), part: part)
        if links[k]?[id] == nil { links[k] = Dictionary(deck.rels(part).filter { !$0.external }.map { ($0.id, $0.target) }, uniquingKeysWith: { a, _ in a }) }
        guard let b = links[k]?[id].flatMap({ deck.blob($0) }) else { return nil }
        if let d = parsed[ObjectIdentifier(b)] { return d.1.traces.isEmpty ? nil : d.1 }
        if parsed.count > 3000 { parsed = [:] }
        let d = InkDrawing(b.tree.map { read($0) } ?? [])
        parsed[ObjectIdentifier(b)] = (b, d)
        return d.traces.isEmpty ? nil : d
    }

    // MARK: Чтение InkML

    private struct Format { var x = 0, y = 1, f = -1, count = 2, kx = Ink.cm / 1000, ky = Ink.cm / 1000, top = 32767.0 }

    static func read(_ root: XNode) -> [InkTrace] {
        guard root.local == "ink" else { return [] }
        func id(_ n: XNode) -> String { n.rAttr("id") ?? n["id"] ?? "" }
        func ref(_ s: String?) -> String? { s.map { $0.hasPrefix("#") ? String($0.dropFirst()) : $0 } }
        func size(_ v: Double, _ units: String?) -> Double {
            switch units ?? "cm" {
            case "mm": return v * cm / 10
            case "in": return v * 72
            case "pt": return v
            default: return v * cm
            }
        }
        func format(_ n: XNode) -> Format {
            var r = Format()
            guard let list = n.descend("traceFormat")?.all("channel"), !list.isEmpty else { return r }
            r.count = list.count
            for (i, c) in list.enumerated() {
                switch c["name"] ?? "" {
                case "X": r.x = i
                case "Y": r.y = i
                case "F": r.f = i; r.top = max(1, c.dbl("max") ?? 32767)
                default: break
                }
            }
            n.walk { p in
                guard p.local == "channelProperty", p["name"] == "resolution", let v = p.dbl("value"), v > 0 else { return }
                let u = p["units"] ?? "1/cm", k = size(1, u.hasPrefix("1/") ? String(u.dropFirst(2)) : u) / v
                if p["channel"] == "X" { r.kx = k } else if p["channel"] == "Y" { r.ky = k }
            }
            return r
        }
        var formats: [String: Format] = [:], brushes: [String: InkBrush] = [:], steady = Set<String>()
        let common = format(root)
        root.walk { n in
            if n.local == "context" { formats[id(n)] = format(n) }
            guard n.local == "brush" else { return }
            var b = InkBrush(), w = 0.0, h = 0.0
            for p in n.all("brushProperty") {
                let v = p["value"] ?? ""
                switch p["name"] ?? "" {
                case "width": w = size(Double(v) ?? 0, p["units"])
                case "height": h = size(Double(v) ?? 0, p["units"])
                case "color": b.hex = v.replacingOccurrences(of: "#", with: "").uppercased()
                case "transparency": b.alpha = 1 - min(max((Double(v) ?? 0) / 255, 0), 1)
                case "rasterOp": if v == "maskPen" { b.look = .marker }
                case "inkEffects": b.look = InkBrush.Look(rawValue: v) ?? .pen
                case "ignorePressure": if v == "1" || v == "true" { steady.insert(id(n)) }
                default: break
                }
            }
            b.width = max(0.1, max(w, h))
            if w <= 0, h <= 0 { b.width = 1.5 }
            brushes[id(n)] = b
        }
        var out: [InkTrace] = []
        func visit(_ n: XNode, _ context: String?, _ brush: String?) {
            for k in n.elements {
                let c = ref(k["contextRef"]) ?? context, b = ref(k["brushRef"]) ?? brush
                if k.local == "trace" {
                    var p = points(k.innerText, c.flatMap { formats[$0] } ?? common)
                    if let s = b, steady.contains(s) { for i in p.indices { p[i].f = 0.75 } }
                    if !p.isEmpty { out.append(InkTrace(pts: p, brush: b.flatMap { brushes[$0] } ?? InkBrush())) }
                } else if k.local == "traceGroup" { visit(k, c, b) }
            }
        }
        visit(root, nil, nil)
        return out
    }

    /// Точки через запятую. У каждого канала свой способ записи: само число, ' — приращение, " — приращение приращения; он действует, пока не сменится
    private static func points(_ s: String, _ m: Format) -> [InkPoint] {
        var out: [InkPoint] = []
        var mode = [Int](repeating: 0, count: m.count), last = [Double](repeating: 0, count: m.count), speed = last
        let b = Array(s.utf8)
        var i = 0, ch = 0
        func flush() {
            if ch > max(m.x, m.y) {
                var q = InkPoint(P(last[m.x] * m.kx, last[m.y] * m.ky))
                if m.f >= 0, m.f < ch { q.f = min(max(last[m.f] / m.top, 0), 1) }
                out.append(q)
            }
            ch = 0
        }
        while i < b.count {
            let c = b[i]
            switch c {
            case 44: flush(); i += 1                                                          // ,
            case 39: if ch < m.count { mode[ch] = 1 }; i += 1                                 // '
            case 34: if ch < m.count { mode[ch] = 2 }; i += 1                                 // "
            case 33: if ch < m.count { mode[ch] = 0 }; i += 1                                 // !
            case 42, 63: ch += 1; i += 1                                                      // * и ? — прежнее значение
            case 45, 43, 46, 48...57:
                var j = i + 1
                while j < b.count, (b[j] >= 48 && b[j] <= 57) || b[j] == 46 { j += 1 }
                let v = Double(String(decoding: b[i..<j], as: UTF8.self)) ?? 0
                if ch < m.count {
                    switch mode[ch] {
                    case 1: speed[ch] = v; last[ch] += v
                    case 2: speed[ch] += v; last[ch] += speed[ch]
                    default: speed[ch] = v - last[ch]; last[ch] = v
                    }
                }
                ch += 1; i = j
            default: i += 1
            }
        }
        flush()
        return out
    }

    // MARK: Запись InkML

    static func write(_ list: [InkTrace]) -> Data {
        let k = 1000 / cm, box = InkTrace.bounds(list)
        var brushes: [InkBrush] = []
        for t in list where !brushes.contains(t.brush) { brushes.append(t.brush) }
        var s = "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?>\r\n<inkml:ink xmlns:inkml=\"http://www.w3.org/2003/InkML\"><inkml:definitions>"
        s += "<inkml:context xml:id=\"ctx0\"><inkml:inkSource xml:id=\"inkSrc0\"><inkml:traceFormat>"
        s += "<inkml:channel name=\"X\" type=\"integer\" min=\"-2.14748E9\" max=\"2.14748E9\" units=\"cm\"/>"
        s += "<inkml:channel name=\"Y\" type=\"integer\" min=\"-2.14748E9\" max=\"2.14748E9\" units=\"cm\"/>"
        s += "<inkml:channel name=\"F\" type=\"integer\" max=\"32767\" units=\"dev\"/></inkml:traceFormat><inkml:channelProperties>"
        s += "<inkml:channelProperty channel=\"X\" name=\"resolution\" value=\"1000\" units=\"1/cm\"/>"
        s += "<inkml:channelProperty channel=\"Y\" name=\"resolution\" value=\"1000\" units=\"1/cm\"/>"
        s += "<inkml:channelProperty channel=\"F\" name=\"resolution\" value=\"0\" units=\"1/dev\"/></inkml:channelProperties></inkml:inkSource>"
        s += "<inkml:timestamp xml:id=\"ts0\" timeString=\"\(ISO8601DateFormatter().string(from: Date()))\"/></inkml:context>"
        func prop(_ n: String, _ v: String, _ u: String? = nil) {
            s += "<inkml:brushProperty name=\"\(n)\" value=\"\(v)\""
            if let u = u { s += " units=\"\(u)\"" }
            s += "/>"
        }
        for (i, b) in brushes.enumerated() {
            s += "<inkml:brush xml:id=\"br\(i)\">"
            prop("width", String(format: "%.5f", Double(b.nib.width) / cm), "cm")
            prop("height", String(format: "%.5f", Double(b.nib.height) / cm), "cm")
            prop("color", "#" + b.hex)
            if b.look == .marker { prop("tip", "rectangle"); prop("rasterOp", "maskPen") }
            if b.alpha < 0.995 { prop("transparency", String(Int(((1 - b.alpha) * 255).rounded()))) }
            if b.look != .pen, b.look != .marker {
                prop("inkEffects", b.look.rawValue); prop("anchorX", "0"); prop("anchorY", "0"); prop("scaleFactor", "0.5")
            }
            s += "</inkml:brush>"
        }
        s += "</inkml:definitions>"
        for t in list {
            s += "<inkml:trace contextRef=\"#ctx0\" brushRef=\"#br\(brushes.firstIndex(of: t.brush) ?? 0)\">"
            var x0 = 0, y0 = 0, f0 = 0
            for (i, q) in t.pts.enumerated() {
                let x = Int(((q.x - Double(box.minX)) * k).rounded()) + 1, y = Int(((q.y - Double(box.minY)) * k).rounded()) + 1, f = Int((q.f * 32767).rounded())
                if i == 0 { s += "\(x) \(y) \(f)" }
                else if i == 1 { s += ",'\(x - x0)'\(y - y0)'\(f - f0)" }
                else { s += ",\(x - x0) \(y - y0) \(f - f0)" }
                x0 = x; y0 = y; f0 = f
            }
            s += "</inkml:trace>"
        }
        s += "</inkml:ink>"
        return Data(s.utf8)
    }

    /// Рамка объекта: охват точек, но не меньше того, что пишет PowerPoint
    static func frame(_ l: [InkTrace]) -> Frame {
        let b = InkTrace.bounds(l), least = 360.0 / 12700
        return Frame(x: Double(b.minX), y: Double(b.minY), w: max(least, Double(b.width)), h: max(least, Double(b.height)))
    }
    static func wide(_ f: Frame, _ pad: Double) -> Frame { var g = f; g.x -= pad; g.y -= pad; g.w += 2 * pad; g.h += 2 * pad; return g }

    /// Запасная картинка: её видят программы, которые не читают рукописный ввод
    static func picture(_ l: [InkTrace], _ f: Frame) -> Data? {
        let k = min(3, 2400 / max(f.w, f.h, 1)), w = max(1, Int((f.w * k).rounded(.up))), h = max(1, Int((f.h * k).rounded(.up)))
        guard let cg = canvas(w, h) else { return nil }
        cg.translateBy(x: 0, y: CGFloat(h)); cg.scaleBy(x: CGFloat(Double(w) / f.w), y: CGFloat(-Double(h) / f.h))
        cg.translateBy(x: CGFloat(-f.x), y: CGFloat(-f.y))
        for t in l { paint(cg, outline(t), t.brush, alone: true) }
        return cg.makeImage().flatMap { NSBitmapImageRep(cgImage: $0).representation(using: .png, properties: [:]) }
    }

    static func node(id: Int, rid: String, image: String, _ f: Frame, _ pad: Double) -> XNode {
        var s = "<mc:AlternateContent xmlns:mc=\"http://schemas.openxmlformats.org/markup-compatibility/2006\">"
        s += "<mc:Choice xmlns:p14=\"http://schemas.microsoft.com/office/powerpoint/2010/main\" Requires=\"p14\"><p:contentPart p14:bwMode=\"auto\" r:id=\"\(rid)\">"
        s += "<p14:nvContentPartPr><p14:cNvPr id=\"\(id)\" name=\"Ink \(id - 1)\"/><p14:cNvContentPartPr/><p14:nvPr/></p14:nvContentPartPr>"
        s += Snip.xfrm(f, tag: "p14:xfrm")
        s += "</p:contentPart></mc:Choice><mc:Fallback xmlns=\"\"><p:pic><p:nvPicPr><p:cNvPr id=\"\(id)\" name=\"Ink \(id - 1)\"/><p:cNvPicPr/><p:nvPr/></p:nvPicPr>"
        s += "<p:blipFill><a:blip r:embed=\"\(image)\"/><a:stretch><a:fillRect/></a:stretch></p:blipFill><p:spPr>"
        s += Snip.xfrm(wide(f, pad))
        s += "<a:prstGeom prst=\"rect\"><a:avLst/></a:prstGeom></p:spPr></p:pic></mc:Fallback></mc:AlternateContent>"
        return XNode.make(s)
    }

    /// Новое место рисунка: рамка линий и чуть большая рамка запасной картинки
    static func move(_ n: XNode, _ f: Frame, pad given: Double? = nil) {
        guard let c = content(n)?.node else { return }
        let pics = n.all("Fallback").flatMap { $0.all("pic") }
        var pad = 1.0
        if let a = Frame(c.first("xfrm")), let b = Frame(pics.first?.at("spPr/xfrm")) { pad = max(0, (b.w - a.w) / 2) }
        func put(_ h: XNode, _ f: Frame, _ tag: String) {
            let x = XNode.make(Snip.xfrm(f, tag: tag))
            if let i = h.kids.firstIndex(where: { $0.local == "xfrm" }) { x.name = h.kids[i].name; h.kids[i] = x } else { h.insert(x, before: ["extLst"]) }
        }
        put(c, f, "p14:xfrm")
        for p in pics { if let pr = p.first("spPr") { put(pr, wide(f, given ?? pad), "a:xfrm") } }
    }

    // MARK: Рисование

    static func distance(_ p: CGPoint, _ a: CGPoint, _ b: CGPoint) -> Double {
        let dx = Double(b.x - a.x), dy = Double(b.y - a.y), px = Double(p.x - a.x), py = Double(p.y - a.y)
        let l = dx * dx + dy * dy
        let t = l > 0 ? min(max((px * dx + py * dy) / l, 0), 1) : 0
        return hypot(px - t * dx, py - t * dy)
    }
    /// Между двумя отрезками
    static func distance(_ a: CGPoint, _ b: CGPoint, _ c: CGPoint, _ d: CGPoint) -> Double {
        func side(_ p: CGPoint, _ q: CGPoint, _ r: CGPoint) -> CGFloat { (q.x - p.x) * (r.y - p.y) - (q.y - p.y) * (r.x - p.x) }
        let s1 = side(a, b, c), s2 = side(a, b, d), s3 = side(c, d, a), s4 = side(c, d, b)
        if (s1 > 0) != (s2 > 0), (s3 > 0) != (s4 > 0), s1 != 0 || s2 != 0 { return 0 }
        return min(distance(a, c, d), distance(b, c, d), distance(c, a, b), distance(d, a, b))
    }

    /// Всё, что закрашивает перо, пройдя по точкам
    static func outline(_ t: InkTrace) -> CGPath {
        let p = t.pts.map { $0.p }, n = t.brush.nib
        guard let a = p.first else { return CGMutablePath() }
        if t.brush.look == .marker { return chisel(p, n.width / 2, n.height / 2) }
        let r = Double(n.width) / 2
        if p.count == 1 { return CGPath(ellipseIn: R(Double(a.x) - r, Double(a.y) - r, 2 * r, 2 * r), transform: nil) }
        let f = t.pts.map { $0.f }
        if (f.max() ?? 0) - (f.min() ?? 0) > 0.05 { return pressed(t.pts, r) }
        let m = CGMutablePath()
        m.move(to: a)
        if p.count > 2 {
            for i in 1..<(p.count - 1) { m.addQuadCurve(to: CGPoint(x: (p[i].x + p[i + 1].x) / 2, y: (p[i].y + p[i + 1].y) / 2), control: p[i]) }
        }
        m.addLine(to: p[p.count - 1])
        return m.copy(strokingWithWidth: CGFloat(2 * r), lineCap: .round, lineJoin: .round, miterLimit: 2)
    }

    /// Плоское перо маркера: прямоугольник, протянутый по линии. Все куски обходятся в одну сторону, поэтому сливаются без дыр
    private static func chisel(_ p: [CGPoint], _ w: CGFloat, _ h: CGFloat) -> CGPath {
        let m = CGMutablePath()
        if p.count == 1 { m.addRect(CGRect(x: p[0].x - w, y: p[0].y - h, width: 2 * w, height: 2 * h)); return m }
        for i in 1..<p.count {
            var a = p[i - 1], b = p[i]
            if a.x > b.x { Swift.swap(&a, &b) }
            func c(_ q: CGPoint, _ sx: CGFloat, _ sy: CGFloat) -> CGPoint { CGPoint(x: q.x + sx * w, y: q.y + sy * h) }
            if b.y >= a.y { m.addLines(between: [c(a, -1, -1), c(a, 1, -1), c(b, 1, -1), c(b, 1, 1), c(b, -1, 1), c(a, -1, 1)]) }
            else { m.addLines(between: [c(a, -1, -1), c(b, -1, -1), c(b, 1, -1), c(b, 1, 1), c(a, 1, 1), c(a, -1, 1)]) }
            m.closeSubpath()
        }
        return m
    }

    /// Перо планшета: толщина следует за нажимом
    private static func pressed(_ p: [InkPoint], _ r: Double) -> CGPath {
        let m = CGMutablePath()
        let w = p.map { r * (0.3 + 0.7 * $0.f / 0.75) }
        for i in p.indices {
            var c: [CGPoint] = []
            for s in 0..<14 { let a = Double(s) / 14 * 2 * .pi; c.append(P(p[i].x + w[i] * cos(a), p[i].y + w[i] * sin(a))) }
            m.addLines(between: c); m.closeSubpath()
            guard i > 0 else { continue }
            let dx = p[i].x - p[i - 1].x, dy = p[i].y - p[i - 1].y, l = hypot(dx, dy)
            guard l > 0.001 else { continue }
            let nx = dy / l, ny = -dx / l
            let q1 = P(p[i - 1].x + nx * w[i - 1], p[i - 1].y + ny * w[i - 1]), q2 = P(p[i].x + nx * w[i], p[i].y + ny * w[i])
            let q3 = P(p[i].x - nx * w[i], p[i].y - ny * w[i]), q4 = P(p[i - 1].x - nx * w[i - 1], p[i - 1].y - ny * w[i - 1])
            m.addLines(between: [q1, q2, q3, q4]); m.closeSubpath()
        }
        return m
    }

    /// alone — слайда под рисунком нет, поэтому маркер просто полупрозрачен; на слайде он темнит то, что под ним, как настоящий
    static func paint(_ cg: CGContext, _ path: CGPath, _ b: InkBrush, alone: Bool = false) {
        cg.saveGState()
        cg.beginPath(); cg.addPath(path)
        if let t = texture(b) {
            cg.clip()
            cg.setAlpha(CGFloat(b.alpha))
            cg.draw(t.image, in: CGRect(origin: .zero, size: t.size), byTiling: true)
        } else {
            var c = RGBA(hex: b.hex) ?? .black
            c.a = b.alpha
            if b.look == .marker { if alone { c.a *= 0.5 } else { cg.setBlendMode(.multiply) } }
            cg.setFillColor(c.cg)
            cg.fillPath()
        }
        cg.restoreGState()
    }

    private static func canvas(_ w: Int, _ h: Int) -> CGContext? {
        CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
    }

    // MARK: Узоры

    /// Одинаковый узор при каждом запуске
    private struct Dice {
        var s: UInt64
        mutating func next() -> Double { s = s &* 6364136223846793005 &+ 1442695040888963407; return Double((s >> 33) & 0xFFFFFF) / Double(0xFFFFFF) }
    }
    private static var textures: [String: (image: CGImage, size: CGSize)] = [:]
    private static let lock = NSLock()

    private static func texture(_ b: InkBrush) -> (image: CGImage, size: CGSize)? {
        guard b.look != .pen, b.look != .marker else { return nil }
        let k = b.look.rawValue + (b.look == .pencil ? b.hex : "")
        lock.lock(); defer { lock.unlock() }
        if let t = textures[k] { return t }
        let i: CGImage?, side: CGFloat
        switch b.look {
        case .pencil: i = grain(RGBA(hex: b.hex) ?? .black); side = 48
        case .rainbow: i = bands([(1, 0.25, 0.3), (1, 0.62, 0.15), (0.98, 0.88, 0.2), (0.25, 0.78, 0.4), (0.2, 0.6, 0.98), (0.58, 0.36, 0.92), (1, 0.25, 0.3)], sparks: 0); side = 130
        case .gold: i = bands([(0.72, 0.52, 0.14), (0.98, 0.86, 0.46), (0.80, 0.60, 0.18), (1, 0.93, 0.62), (0.72, 0.52, 0.14)], sparks: 150); side = 64
        case .silver: i = bands([(0.52, 0.55, 0.60), (0.90, 0.92, 0.95), (0.62, 0.65, 0.70), (0.97, 0.98, 1), (0.52, 0.55, 0.60)], sparks: 150); side = 64
        default: i = galaxy(); side = 96
        }
        guard let image = i else { return nil }
        let t = (image: image, size: CGSize(width: side, height: side))
        textures[k] = t
        return t
    }

    /// Зерно бумаги под карандашом
    private static func grain(_ c: RGBA) -> CGImage? {
        let n = 96
        var d = Dice(s: 7), px = [UInt8](repeating: 0, count: n * n * 4)
        for i in 0..<(n * n) {
            let v = d.next(), a = v < 0.16 ? 0.12 : 0.45 + 0.5 * d.next()
            px[i * 4] = UInt8(c.r * a * 255); px[i * 4 + 1] = UInt8(c.g * a * 255); px[i * 4 + 2] = UInt8(c.b * a * 255); px[i * 4 + 3] = UInt8(a * 255)
        }
        guard let p = CGDataProvider(data: Data(px) as CFData) else { return nil }
        return CGImage(width: n, height: n, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: n * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                       bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue), provider: p, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
    }

    private static func gradient(_ c: [CGColor]) -> CGGradient? { CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB)!, colors: c as CFArray, locations: nil) }

    /// Полосы, которые сходятся на краях: первый цвет равен последнему
    private static func bands(_ c: [(Double, Double, Double)], sparks: Int) -> CGImage? {
        let n = 256
        guard let cg = canvas(n, n), let g = gradient(c.map { RGBA(r: $0.0, g: $0.1, b: $0.2).cg }) else { return nil }
        cg.drawLinearGradient(g, start: .zero, end: CGPoint(x: n, y: 0), options: [])
        stars(cg, n, sparks, 21)
        return cg.makeImage()
    }

    private static func galaxy() -> CGImage? {
        let n = 256, colors = [RGBA(r: 0.20, g: 0.72, b: 0.74), RGBA(r: 0.44, g: 0.24, b: 0.70), RGBA(r: 0.18, g: 0.42, b: 0.86), RGBA(r: 0.72, g: 0.36, b: 0.72)]
        guard let cg = canvas(n, n) else { return nil }
        cg.setFillColor(RGBA(r: 0.09, g: 0.14, b: 0.38).cg); cg.fill(CGRect(x: 0, y: 0, width: n, height: n))
        var d = Dice(s: 11)
        for i in 0..<16 {
            var c = colors[i % colors.count]
            c.a = 0.75
            var z = c
            z.a = 0
            guard let g = gradient([c.cg, z.cg]) else { continue }
            let x = d.next() * Double(n), y = d.next() * Double(n), r = 26 + d.next() * 52
            // Пятно у края продолжается с другой стороны: швов между плитками не видно
            for dx in [-n, 0, n] { for dy in [-n, 0, n] { let q = P(x + Double(dx), y + Double(dy)); cg.drawRadialGradient(g, startCenter: q, startRadius: 0, endCenter: q, endRadius: CGFloat(r), options: []) } }
        }
        stars(cg, n, 110, 5)
        return cg.makeImage()
    }
    private static func stars(_ cg: CGContext, _ n: Int, _ count: Int, _ seed: UInt64) {
        var d = Dice(s: seed)
        for _ in 0..<count {
            let r = 0.8 + d.next() * 1.9, x = 3 + d.next() * Double(n - 6), y = 3 + d.next() * Double(n - 6)
            cg.setFillColor(NSColor(white: 1, alpha: CGFloat(0.35 + 0.65 * d.next())).cgColor)
            cg.fillEllipse(in: R(x - r, y - r, 2 * r, 2 * r))
        }
    }
}

// MARK: - На слайде

extension Renderer {
    func drawInk(_ cg: CGContext, _ it: Item) {
        guard let d = Ink.drawing(ctx.deck, it.part, it.node) else { return }
        let f = it.frame
        cg.concatenate(f.transform(flip: true))
        cg.translateBy(x: CGFloat(f.x), y: CGFloat(f.y))
        for s in d.shapes(f.w, f.h) { Ink.paint(cg, s.path, s.brush) }
    }
    /// Щелчок рядом с самой линией, а не где-то в её рамке
    func hitInk(_ q: CGPoint, _ it: Item, _ tol: CGFloat) -> Bool {
        guard let d = Ink.drawing(ctx.deck, it.part, it.node) else { return false }
        let far = CGFloat(InkTrace.reach(d.traces)) + max(5, tol)
        guard it.frame.rect.insetBy(dx: -far, dy: -far).contains(q) else { return false }
        var f = it.frame
        f.rot = 0; f.flipH = false; f.flipV = false
        return d.placed(f).contains { $0.near(q, q, $0.brush.width / 2 + Double(max(5, tol))) }
    }
}
