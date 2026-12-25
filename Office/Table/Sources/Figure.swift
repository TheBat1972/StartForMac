// Фигуры и картинки поверх ячеек: чтение, рисование, текст внутри. Контуры берутся из каталога (Shapes.swift, Geometry.swift).
import AppKit

struct Figure {
    let line: RGBA?, width: Double, dash: [CGFloat], fill: RGBA?, head: Bool, tail: Bool, open: Bool
    private let spPr: XNode

    /// Фигура внутри якоря. Формула завёрнута в обёртку для старых версий
    static func node(_ n: XNode) -> XNode? { n.first("sp") ?? n.first("cxnSp") ?? n.first("AlternateContent")?.first("Choice")?.elements.first { ["sp", "cxnSp"].contains($0.local) } }
    static func fits(_ n: XNode) -> Bool {
        guard let p = node(n)?.first("spPr"), p.first("prstGeom") != nil || p.first("custGeom") != nil else { return false }
        return p.first("blipFill") == nil && p.first("pattFill") == nil
    }
    init(_ p: XNode, _ style: XNode?, _ s: Styles) {
        spPr = p
        let prst = p.first("prstGeom")?["prst"] ?? "", l = p.first("ln")
        open = Geometry.openShapes.contains(prst)
        func ref(_ k: String) -> (Int, RGBA?) { let r = style?.first(k); return (r?.int("idx") ?? 0, r.flatMap { DrawInk.color($0, s) }) }
        let lr = ref("lnRef"), fr = ref("fillRef")
        if p.first("noFill") != nil { fill = nil } else if let f = p.first("solidFill") { fill = DrawInk.color(f, s) } else if let g = p.first("gradFill")?.first("gsLst")?.all("gs"), !g.isEmpty { fill = DrawInk.color(g[g.count / 2], s) } else { fill = fr.0 > 0 ? fr.1 : nil }
        if l?.first("noFill") != nil { line = nil } else if let f = l?.first("solidFill") { line = DrawInk.color(f, s) } else if lr.0 > 0 { line = lr.1 } else { line = l?["w"] != nil ? .black : nil }
        width = max(0.25, (l?.dbl("w") ?? [0, 6350, 12700, 19050][min(3, max(0, lr.0))]) / 12700)
        dash = Figure.dashes[l?.first("prstDash")?["val"] ?? ""] ?? []
        head = (l?.first("headEnd")?["type"] ?? "none") != "none"; tail = (l?.first("tailEnd")?["type"] ?? "none") != "none"
    }
    static let dashes: [String: [CGFloat]] = ["sysDot": [1, 1], "sysDash": [3, 1], "dot": [1, 3], "dash": [4, 3], "lgDash": [8, 3], "dashDot": [4, 3, 1, 3], "lgDashDot": [8, 3, 1, 3], "lgDashDotDot": [8, 3, 1, 3, 1, 3], "sysDashDot": [3, 1, 1, 1]]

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
        let off = XNode("a:off", [(k: "x", v: "0"), (k: "y", v: "0")]), ext = XNode("a:ext", [(k: "cx", v: String(emu(w))), (k: "cy", v: String(emu(h)))])
        let p = XNode("xdr:spPr", [], [XNode("a:xfrm", [], [off, ext]), Shapes.geometry(note ? "rect" : l?.prst ?? id)])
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
}

/// Текст внутри фигуры
enum ShapeText {
    static func plain(_ sp: XNode?) -> String {
        (sp?.first("txBody")?.all("p") ?? []).map { p in p.elements.map { k in ["r", "fld"].contains(k.local) ? k.first("t")?.innerText ?? "" : (k.local == "br" ? "\n" : "") }.joined() }.joined(separator: "\n")
    }
    /// Вид первых букв: он общий для всего текста фигуры
    static func look(_ sp: XNode?) -> XNode? {
        for p in sp?.first("txBody")?.all("p") ?? [] { for k in p.elements { if k.local == "r", let r = k.first("rPr") { return r } }; if let e = p.first("endParaRPr") { return e } }
        return nil
    }
    static func side(_ sp: XNode?) -> String { sp?.first("txBody")?.first("p")?.first("pPr")?["algn"] ?? "l" }
    static func ink(_ r: XNode?, _ sp: XNode?, _ s: Styles) -> RGBA { DrawInk.color(r?.first("solidFill"), s) ?? sp?.first("style")?.first("fontRef").flatMap { DrawInk.color($0, s) } ?? s.theme("tx1") }
    static func attributed(_ sp: XNode, _ s: Styles) -> NSAttributedString {
        let out = NSMutableAttributedString(), l = sp.first("txBody")?.all("p") ?? []
        for (i, p) in l.enumerated() {
            let ps = NSMutableParagraphStyle()
            switch p.first("pPr")?["algn"] ?? "l" { case "ctr": ps.alignment = .center; case "r": ps.alignment = .right; case "just": ps.alignment = .justified; default: ps.alignment = .left }
            func add(_ t: String, _ r: XNode?) {
                let size = (r?.dbl("sz") ?? 1100) / 100, name = r?.first("latin")?["typeface"] ?? "+mn-lt", face = name.hasPrefix("+mj") ? s.major : (name.hasPrefix("+") ? s.minor : name)
                var a: [NSAttributedString.Key: Any] = [.font: Fonts.font(face, size, bold: r?.flag("b") == true, italic: r?.flag("i") == true), .foregroundColor: ink(r, sp, s).ns, .paragraphStyle: ps]
                if let u = r?["u"], u != "none" { a[.underlineStyle] = NSUnderlineStyle.single.rawValue }
                out.append(NSAttributedString(string: t, attributes: a))
            }
            for k in p.elements {
                if ["r", "fld"].contains(k.local) { add(k.first("t")?.innerText ?? "", k.first("rPr")) } else if k.local == "br" { add("\n", k.first("rPr")) }
            }
            if i < l.count - 1 { add("\n", p.first("endParaRPr")) }
        }
        return out
    }
    static func room(_ sp: XNode, _ w: Double, _ h: Double) -> CGRect {
        let b = sp.first("txBody")?.first("bodyPr")
        func v(_ k: String, _ d: Double) -> Double { (b?.dbl(k) ?? d) / 12700 }
        let l = v("lIns", 91440), t = v("tIns", 45720)
        return R(l, t, max(1, w - l - v("rIns", 91440)), max(1, h - t - v("bIns", 45720)))
    }
    static func draw(_ g: CGContext, _ sp: XNode, _ w: Double, _ h: Double, _ s: Styles) {
        if let m = Equation.sole(sp) {
            let r = Equation.plain(m), size = (r.dbl("sz") ?? 1400) / 100, x = Maths.image(Equation.root(m), CGFloat(size), big: Equation.alone(m), ink: ink(r, sp, s).ns), z = x.image.size
            let at = NSRect(x: (CGFloat(w) - z.width) / 2, y: (CGFloat(h) - z.height) / 2, width: z.width, height: z.height)
            x.image.draw(in: at, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
            return
        }
        let t = attributed(sp, s)
        guard t.length > 0 else { return }
        let r = room(sp, w, h), need = t.boundingRect(with: NSSize(width: r.width, height: 100_000), options: [.usesLineFragmentOrigin, .usesFontLeading]).height
        var y = r.minY
        switch sp.first("txBody")?.first("bodyPr")?["anchor"] ?? "t" { case "ctr": y = r.midY - need / 2; case "b": y = r.maxY - need; default: break }
        t.draw(with: NSRect(x: r.minX, y: y, width: r.width, height: need + 2), options: [.usesLineFragmentOrigin, .usesFontLeading])
    }
    /// Новый текст с прежним видом букв
    static func body(_ t: String, _ look: XNode?, _ side: String, _ anchor: String) -> XNode {
        let r = look?.copy() ?? XNode("a:rPr", [(k: "lang", v: "ru-RU"), (k: "sz", v: "1100")])
        r.name = "a:rPr"
        let b = XNode("xdr:txBody", [], [XNode("a:bodyPr", [(k: "vertOverflow", v: "clip"), (k: "horzOverflow", v: "clip"), (k: "wrap", v: "square"), (k: "rtlCol", v: "0"), (k: "anchor", v: anchor)]), XNode("a:lstStyle")])
        for l in t.components(separatedBy: "\n") {
            let p = XNode("a:p", [], [XNode("a:pPr", [(k: "algn", v: side)])])
            if l.isEmpty { let e = r.copy(); e.name = "a:endParaRPr"; p.kids.append(e) } else { p.kids.append(XNode("a:r", [], [r.copy(), XNode("a:t", [], [.textNode(l)])])) }
            b.kids.append(p)
        }
        return b
    }
}

/// Формула в надписи: в файле она лежит так, как её пишет Excel
enum Equation {
    static let ns14 = "http://schemas.microsoft.com/office/drawing/2010/main", mc = "http://schemas.openxmlformats.org/markup-compatibility/2006"
    static func isMath(_ n: XNode) -> Bool { n.local == "m" && n.descend("oMath") != nil }
    private static func core(_ n: XNode) -> XNode? { n.elements.first { ["oMathPara", "oMath"].contains($0.local) } }
    static func root(_ n: XNode) -> MRow { core(n).map { Maths.root($0) } ?? MRow() }
    static func alone(_ n: XNode) -> Bool { core(n)?.local == "oMathPara" }
    private static func look(_ n: XNode) -> XNode? {
        for k in n.kids { if k.local == "rPr", k.name.hasPrefix("a:") { return k }; if let r = look(k) { return r } }
        return nil
    }
    static func plain(_ n: XNode) -> XNode {
        let l = look(n)?.copy() ?? XNode("a:rPr", [(k: "lang", v: "ru-RU")])
        l.name = "a:rPr"
        l.attrs.removeAll { ["i", "b", "u"].contains($0.k) }
        l.kids.removeAll { ["latin", "ea", "cs", "sym", "hlinkClick", "hlinkMouseOver"].contains($0.local) }
        return l
    }
    static func node(_ r: MRow, _ look: XNode?, alone: Bool) -> XNode {
        let l = look?.copy() ?? XNode("a:rPr", [(k: "lang", v: "ru-RU"), (k: "sz", v: "1600")])
        l.name = "a:rPr"
        l["i"] = "1"
        l.kids.removeAll { ["latin", "ea", "cs", "sym", "effectLst", "extLst"].contains($0.local) }
        l.kids.append(XNode("a:latin", [(k: "typeface", v: "Cambria Math"), (k: "panose", v: "02040503050406030204"), (k: "pitchFamily", v: "18"), (k: "charset", v: "0")]))
        return XNode("a14:m", [(k: "xmlns:a14", v: ns14)], [OMML.node(r, l, alone: alone)])
    }
    /// Единственная формула надписи
    static func sole(_ sp: XNode?) -> XNode? {
        guard let b = sp?.first("txBody") else { return nil }
        for p in b.all("p") { for k in p.elements where isMath(k) { return k } }
        return nil
    }
    /// Обёртка: новым версиям — формула, старым — та же надпись с формулой обычным текстом
    static func wrap(_ sp: XNode) -> XNode {
        let old = sp.copy()
        for p in old.first("txBody")?.all("p") ?? [] { for (i, k) in p.kids.enumerated() where isMath(k) { p.kids[i] = XNode("a:r", [], [plain(k), XNode("a:t", [], [.textNode(MText.latex(root(k)))])]) } }
        return XNode("mc:AlternateContent", [(k: "xmlns:mc", v: mc)], [XNode("mc:Choice", [(k: "xmlns:a14", v: ns14), (k: "Requires", v: "a14")], [sp]), XNode("mc:Fallback", [(k: "xmlns", v: "")], [old])])
    }
}
