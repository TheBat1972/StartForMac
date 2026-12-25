// Фигуры Word: чтение, рисование, вставка и настройка. Контуры берутся из каталога (Shapes.swift, Geometry.swift).
import AppKit

struct Figure {
    let line: RGBA?, width: Double, dash: [CGFloat], fill: RGBA?, head: Bool, tail: Bool, open: Bool
    private let spPr: XNode

    /// Запись фигуры внутри w:r. Фигуры из групп и холстов сюда не попадают
    static func wsp(_ n: XNode) -> XNode? {
        let a = n.local == "AlternateContent" ? n : n.first("AlternateContent"), d = a?.first("Choice")?.first("drawing") ?? n.first("drawing")
        return (d?.first("anchor") ?? d?.first("inline"))?.at("graphic/graphicData/wsp")
    }
    /// Программа рисует её сама
    static func fits(_ n: XNode) -> Bool {
        guard let w = wsp(n), let p = w.first("spPr"), p.first("prstGeom") != nil || p.first("custGeom") != nil, p.first("blipFill") == nil, p.first("pattFill") == nil else { return false }
        return w.first("linkedTxbx") == nil          // продолжение надписи, начатой в другой фигуре
    }
    init?(_ n: XNode, _ b: Book) {
        guard Figure.fits(n), let w = Figure.wsp(n), let p = w.first("spPr") else { return nil }
        self.init(p, w.first("style"), b)
    }
    init(_ p: XNode, _ style: XNode?, _ b: Book) {
        spPr = p
        let prst = p.first("prstGeom")?["prst"] ?? "", l = p.first("ln")
        open = Geometry.openShapes.contains(prst)
        func ref(_ k: String) -> (Int, RGBA?) { let r = style?.first(k); return (r?.int("idx") ?? 0, r.flatMap { Figure.color($0, b) }) }
        let lr = ref("lnRef"), fr = ref("fillRef")
        if p.first("noFill") != nil { fill = nil } else if let f = p.first("solidFill") { fill = Figure.color(f, b) } else if let g = p.first("gradFill") {
            // Переход цвета показывается своим средним цветом
            let s = g.first("gsLst")?.all("gs") ?? []
            fill = s.isEmpty ? nil : Figure.color(s[s.count / 2], b)
        } else { fill = fr.0 > 0 ? fr.1 : nil }
        if l?.first("noFill") != nil { line = nil } else if let f = l?.first("solidFill") { line = Figure.color(f, b) } else if lr.0 > 0 { line = lr.1 } else { line = l?["w"] != nil ? .black : nil }
        width = max(0.25, (l?.dbl("w") ?? [0, 6350, 12700, 19050][min(3, max(0, lr.0))]) / 12700)
        dash = (Figure.dashes[l?.first("prstDash")?["val"] ?? ""] ?? [])
        head = (l?.first("headEnd")?["type"] ?? "none") != "none"; tail = (l?.first("tailEnd")?["type"] ?? "none") != "none"
    }
    static let dashes: [String: [CGFloat]] = ["sysDot": [1, 1], "sysDash": [3, 1], "dot": [1, 3], "dash": [4, 3], "lgDash": [8, 3], "dashDot": [4, 3, 1, 3], "lgDashDot": [8, 3, 1, 3], "lgDashDotDot": [8, 3, 1, 3, 1, 3], "sysDashDot": [3, 1, 1, 1], "sysDashDotDot": [3, 1, 1, 1, 1, 1]]

    /// Цвет из записи: точный или из темы, со всеми поправками
    static func color(_ n: XNode, _ b: Book) -> RGBA? {
        for c in n.elements {
            var r: RGBA
            switch c.local {
            case "srgbClr": guard let x = RGBA(hex: c["val"]) else { continue }; r = x
            case "schemeClr": r = b.themeColor(c["val"] ?? "tx1")
            case "sysClr": r = RGBA(hex: c["lastClr"]) ?? .black
            case "prstClr": r = ["white": RGBA.white, "red": RGBA(r: 1), "green": RGBA(g: 0.5), "blue": RGBA(b: 1), "yellow": RGBA(r: 1, g: 1)][c["val"] ?? ""] ?? .black
            default: continue
            }
            for m in c.elements {
                let v = (m.dbl("val") ?? 100000) / 100000, h = r.hsl
                switch m.local {
                case "lumMod": r = RGBA(h: h.h, s: h.s, l: h.l * v, a: r.a)
                case "lumOff": r = RGBA(h: h.h, s: h.s, l: h.l + v, a: r.a)
                case "satMod": r = RGBA(h: h.h, s: h.s * v, l: h.l, a: r.a)
                case "shade": r = r.linear { $0 * v }
                case "tint": r = r.linear { $0 * v + 1 - v }
                case "alpha": r.a = v
                default: break
                }
            }
            return r
        }
        return nil
    }

    // MARK: Рисование

    var reach: CGFloat { CGFloat(line == nil ? 0 : width * (head || tail ? 2.5 : 1)) + 2 }
    func draw(_ cg: CGContext, _ w: Double, _ h: Double) {
        for p in Geometry.of(spPr, w, h).parts {
            if p.fill, !open, var f = fill {
                if p.shade != 0 { let a = f.a, k = abs(p.shade), to = p.shade > 0 ? 1.0 : 0.0; f = RGBA(r: f.r + (to - f.r) * k, g: f.g + (to - f.g) * k, b: f.b + (to - f.b) * k, a: a) }
                cg.setFillColor(f.cg); cg.addPath(p.path); cg.fillPath(using: .evenOdd)
            }
            guard p.stroke, let l = line else { continue }
            cg.setStrokeColor(l.cg); cg.setFillColor(l.cg); cg.setLineWidth(CGFloat(width)); cg.setLineJoin(open ? .round : .miter); cg.setLineCap(.butt)
            let path = open && (head || tail) ? tips(cg, p.path) : p.path
            if !dash.isEmpty { cg.setLineDash(phase: 0, lengths: dash.map { $0 * CGFloat(max(0.5, width)) }) }
            cg.addPath(path); cg.strokePath()
            cg.setLineDash(phase: 0, lengths: [])
        }
    }
    /// Рисует наконечники и возвращает линию, укороченную до их основания: иначе её тупой край торчал бы из острия
    private func tips(_ cg: CGContext, _ path: CGPath) -> CGPath {
        var l: [(kind: CGPathElementType, pts: [CGPoint])] = []
        path.applyWithBlock { e in
            let n: Int
            switch e.pointee.type { case .moveToPoint, .addLineToPoint: n = 1; case .addQuadCurveToPoint: n = 2; case .addCurveToPoint: n = 3; default: n = 0 }
            l.append((kind: e.pointee.type, pts: (0..<n).map { e.pointee.points[$0] }))
        }
        guard l.count > 1, let start = l[0].pts.last, let end = l[l.count - 1].pts.last else { return path }
        let size = max(width, 1.5) * 3
        func arrow(_ tip: CGPoint, from: [CGPoint]) -> CGPoint? {
            guard let q = from.first(where: { hypot($0.x - tip.x, $0.y - tip.y) > 0.01 }) else { return nil }
            let d = Double(hypot(tip.x - q.x, tip.y - q.y)), ux = Double(tip.x - q.x) / d, uy = Double(tip.y - q.y) / d
            let b = P(Double(tip.x) - ux * size, Double(tip.y) - uy * size)
            cg.addLines(between: [tip, P(Double(b.x) - uy * size / 2, Double(b.y) + ux * size / 2), P(Double(b.x) + uy * size / 2, Double(b.y) - ux * size / 2)])
            cg.closePath(); cg.fillPath()
            return b
        }
        let k = l.count - 1
        if tail, let b = arrow(end, from: Array(l[k].pts.dropLast().reversed()) + (l[k - 1].pts.last.map { [$0] } ?? [])) { l[k].pts[l[k].pts.count - 1] = b }
        if head, let b = arrow(start, from: l[1].pts) { l[0].pts[0] = b }
        let m = CGMutablePath()
        for e in l {
            switch e.kind {
            case .moveToPoint: m.move(to: e.pts[0])
            case .addLineToPoint: m.addLine(to: e.pts[0])
            case .addQuadCurveToPoint: m.addQuadCurve(to: e.pts[1], control: e.pts[0])
            case .addCurveToPoint: m.addCurve(to: e.pts[2], control1: e.pts[0], control2: e.pts[1])
            default: m.closeSubpath()
            }
        }
        return m
    }
    func near(_ q: CGPoint, _ w: Double, _ h: Double, _ far: Double) -> Bool {
        Geometry.of(spPr, w, h).parts.contains { p in
            (fill != nil && !open && p.fill && p.path.contains(q, using: .evenOdd)) || p.path.copy(strokingWithWidth: CGFloat(width + 2 * far), lineCap: .round, lineJoin: .round, miterLimit: 2).contains(q)
        }
    }
    /// Контур для обтекания, в долях размера
    static func outline(_ n: XNode) -> [CGPoint] {
        guard let p = wsp(n)?.first("spPr"), let z = Art.size(n), z.width > 1, z.height > 1 else { return [] }
        var out: [CGPoint] = [], last = CGPoint.zero
        guard let path = Geometry.of(p, Double(z.width), Double(z.height)).parts.max(by: { $0.path.boundingBox.width * $0.path.boundingBox.height < $1.path.boundingBox.width * $1.path.boundingBox.height })?.path else { return [] }
        func add(_ q: CGPoint) { out.append(CGPoint(x: min(1, max(0, q.x / z.width)), y: min(1, max(0, q.y / z.height)))); last = q }
        path.applyWithBlock { e in
            let q = e.pointee.points
            switch e.pointee.type {
            case .moveToPoint, .addLineToPoint: add(q[0])
            case .addQuadCurveToPoint:
                let a = last, c = q[0], b = q[1]
                for i in 1...6 { let t = CGFloat(i) / 6, s = 1 - t; add(CGPoint(x: s * s * a.x + 2 * s * t * c.x + t * t * b.x, y: s * s * a.y + 2 * s * t * c.y + t * t * b.y)) }
            case .addCurveToPoint:
                let a = last, c = q[0], d = q[1], b = q[2]
                for i in 1...6 {
                    let t = CGFloat(i) / 6, s = 1 - t, k0: CGFloat = s * s * s, k1: CGFloat = 3 * s * s * t, k2: CGFloat = 3 * s * t * t, k3: CGFloat = t * t * t
                    add(CGPoint(x: k0 * a.x + k1 * c.x + k2 * d.x + k3 * b.x, y: k0 * a.y + k1 * c.y + k2 * d.y + k3 * b.y))
                }
            default: break
            }
        }
        return out.count < 400 ? out : []
    }

    // MARK: Запись

    static func paint(_ c: ColorSpec) -> XNode {
        let n: XNode
        switch c {
        case .rgb(let h): n = XNode("a:srgbClr", [(k: "val", v: h)])
        case .theme(let name, let mod, let off):
            n = XNode("a:schemeClr", [(k: "val", v: name)])
            if mod != 100 { n.kids.append(XNode("a:lumMod", [(k: "val", v: String(mod * 1000))])) }
            if off != 0 { n.kids.append(XNode("a:lumOff", [(k: "val", v: String(off * 1000))])) }
        }
        return XNode("a:solidFill", [], [n])
    }
    static let afterFill = ["ln", "effectLst", "effectDag", "scene3d", "sp3d", "extLst"], fills = ["noFill", "solidFill", "gradFill", "blipFill", "pattFill", "grpFill"]
    /// Новая фигура выглядит как последняя, которую настраивали
    static func fresh(_ id: String, _ w: Double, _ h: Double) -> XNode {
        let l = Shapes.line(id), bare = l != nil || Geometry.openShapes.contains(id), plain = Shapes.own[id] != nil, note = id == "note", k = note ? "note." : (l != nil ? "line." : "shape.")
        let p = XNode("wps:spPr", [], [XNode("a:xfrm", [], [XNode("a:off", [(k: "x", v: "0"), (k: "y", v: "0")]), XNode("a:ext", [(k: "cx", v: String(emu(w))), (k: "cy", v: String(emu(h)))])]), Shapes.geometry(note ? "rect" : l?.prst ?? id)])
        let filled = note ? "note.fill" : "shape.fill", empty = Habit.isNone(filled), noLine = plain || (!bare && Habit.isNone(k + "line") && (note || !empty))          // без заливки и без контура фигуры не было бы видно
        p.kids.append(bare || (empty && !plain) ? XNode("a:noFill") : paint(Habit.color(filled) ?? .theme(note ? "bg1" : "accent1", mod: 100, off: 0)))
        let ln = XNode("a:ln", [(k: "w", v: String(emu(Habit.number(k + "wide", bare ? 1.5 : (note ? 0.5 : 1)))))])
        ln.kids.append(noLine ? XNode("a:noFill") : paint(Habit.color(k + "line") ?? .theme(note ? "tx1" : "accent1", mod: bare || note ? 100 : 75, off: 0)))
        if !noLine, let d = Habit.text(k + "dash"), d != "solid" { ln.kids.append(XNode("a:prstDash", [(k: "val", v: d)])) }
        if l?.head == true { ln.kids.append(XNode("a:headEnd", [(k: "type", v: "triangle")])) }
        if l?.tail == true { ln.kids.append(XNode("a:tailEnd", [(k: "type", v: "triangle")])) }
        p.kids.append(ln)
        return p
    }
    /// w:r с фигурой
    static func node(_ id: Int, _ p: XNode, _ w: Double, _ h: Double, line: Bool) -> XNode {
        var s = "<w:r><w:rPr><w:noProof/></w:rPr><mc:AlternateContent xmlns:mc=\"http://schemas.openxmlformats.org/markup-compatibility/2006\" xmlns:wp=\"http://schemas.openxmlformats.org/drawingml/2006/wordprocessingDrawing\" xmlns:a=\"http://schemas.openxmlformats.org/drawingml/2006/main\">"
        s += "<mc:Choice xmlns:wps=\"http://schemas.microsoft.com/office/word/2010/wordprocessingShape\" Requires=\"wps\"><w:drawing><wp:anchor distT=\"0\" distB=\"0\" distL=\"114300\" distR=\"114300\" simplePos=\"0\" relativeHeight=\"0\" behindDoc=\"0\" locked=\"0\" layoutInCell=\"1\" allowOverlap=\"1\"><wp:simplePos x=\"0\" y=\"0\"/><wp:positionH relativeFrom=\"column\"><wp:posOffset>0</wp:posOffset></wp:positionH><wp:positionV relativeFrom=\"paragraph\"><wp:posOffset>0</wp:posOffset></wp:positionV>"
        s += "<wp:extent cx=\"\(emu(w))\" cy=\"\(emu(h))\"/><wp:effectExtent l=\"0\" t=\"0\" r=\"0\" b=\"0\"/><wp:wrapNone/><wp:docPr id=\"\(id)\" name=\"Shape \(id)\"/><wp:cNvGraphicFramePr/>"
        s += "<a:graphic><a:graphicData uri=\"http://schemas.microsoft.com/office/word/2010/wordprocessingShape\"><wps:wsp>\(line ? "<wps:cNvCnPr/>" : "<wps:cNvSpPr/>")<wps:bodyPr/></wps:wsp></a:graphicData></a:graphic></wp:anchor></w:drawing></mc:Choice></mc:AlternateContent></w:r>"
        let n = XNode.make(s)
        n.descend("wsp")?.insert(p, before: ["bodyPr"])
        return n
    }
}

extension Editor {
    /// Нарисованная мышью фигура встаёт на лист
    func addFigure(_ id: String, _ f: Frame, _ sheet: Int) {
        if id == "note" { addNote(f, sheet); return }
        let l = Shapes.line(id) != nil
        let n = Figure.node(FBox.fresh(), Figure.fresh(id, f.w, f.h), f.w, f.h, line: l), b = settle(n, f, sheet, like: nil, wrap: !(l || Geometry.openShapes.contains(id)))
        let u = undo
        u?.beginUndoGrouping()
        swapBoxes(l ? "Линия" : "Фигура", [], [b])
        pick(b.0.uid)
        // Фигура с обтеканием не ложится на таблицы и рисунки
        if let s = spot, s.solid { land("Фигура", s, sheet: s.sheet, rect: NSRect(x: f.x, y: f.y, width: f.w, height: f.h), angle: 0) }
        u?.endUndoGrouping()
    }
    /// Правка вида выбранной фигуры. Старая запасная запись Word для программ до 2010 года при этом устарела и убирается
    private func figure(_ name: String, _ f: (XNode) -> Void) {
        guard let s = aim, s.box.shape, !s.place.locked else { NSSound.beep(); return }
        setFloat(name, s) { n, p in
            n.first("AlternateContent")?.remove("Fallback")
            if let pr = Figure.wsp(n)?.first("spPr") { f(pr) }
            if p.wrap == .shape { p.poly = self.contour(n) }
        }
    }
    private var kind: String { state.figure == "line" ? "line." : (state.figure == "note" ? "note." : "shape.") }
    private func ln(_ p: XNode) -> XNode { p.ensure("a:ln", before: Array(Figure.afterFill.dropFirst())) }
    func figureFill(_ c: ColorSpec?) {
        Habit.set(state.figure == "note" ? "note.fill" : "shape.fill", c)
        figure("Заливка фигуры") { p in for k in Figure.fills { p.remove(k) }; p.insert(c.map { Figure.paint($0) } ?? XNode("a:noFill"), before: Figure.afterFill) }
    }
    func figureLine(_ c: ColorSpec?) {
        Habit.set(kind + "line", c)
        figure("Контур фигуры") { p in let l = self.ln(p); for k in Figure.fills { l.remove(k) }; l.kids.insert(c.map { Figure.paint($0) } ?? XNode("a:noFill"), at: 0) }
    }
    func figureWidth(_ v: Double) { Habit.set(kind + "wide", v); figure("Толщина контура") { p in self.ln(p)["w"] = String(emu(v)) } }
    func figureDash(_ k: String) {
        Habit.set(kind + "dash", k as String?)
        figure("Вид линии") { p in let l = self.ln(p); l.remove("prstDash"); l.remove("custDash"); if k != "solid" { l.insert(XNode("a:prstDash", [(k: "val", v: k)]), before: ["round", "bevel", "miter", "headEnd", "tailEnd", "extLst"]) } }
    }
    func figureArrows(_ head: Bool, _ tail: Bool) {
        figure("Стрелки") { p in
            let l = self.ln(p)
            l.remove("headEnd"); l.remove("tailEnd")
            if head { l.insert(XNode("a:headEnd", [(k: "type", v: "triangle")]), before: ["extLst"]) }
            if tail { l.insert(XNode("a:tailEnd", [(k: "type", v: "triangle")]), before: ["extLst"]) }
        }
    }
    func changeFigure(_ id: String) {
        figure("Изменить фигуру") { p in
            let at = p.kids.firstIndex { ["prstGeom", "custGeom"].contains($0.local) } ?? min(1, p.kids.count)
            p.remove("prstGeom"); p.remove("custGeom")
            p.kids.insert(Shapes.geometry(id), at: min(at, p.kids.count))
        }
    }
}
