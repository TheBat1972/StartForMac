// Соединительные линии: конец прилипает к стороне фигуры и ходит вместе с ней. В файле — та же запись, что у PowerPoint.
import AppKit

enum Wires {
    /// Точка на фигуре, к которой крепится линия
    struct Site { let index: Int, id: String, no: Int, p: CGPoint, side: Int }      // side: 0 верх, 1 лево, 2 низ, 3 право

    static func isBent(_ n: XNode) -> Bool { let p = n.at("spPr/prstGeom")?["prst"] ?? ""; return p.hasPrefix("bent") || p.hasPrefix("curved") }
    /// Номера точек у круга и треугольника свои, у остальных фигур — верх, лево, низ, право
    private static func numbers(_ n: XNode) -> [Int] {
        switch n.at("spPr/prstGeom")?["prst"] ?? "rect" {
        case "ellipse": return [0, 2, 4, 6]
        case "triangle": return [0, 1, 3, 5]
        default: return [0, 1, 2, 3]
        }
    }
    static func sites(_ n: XNode, _ f: Frame, _ i: Int) -> [Site] {
        guard ["sp", "pic"].contains(n.local) else { return [] }
        let tri = n.at("spPr/prstGeom")?["prst"] == "triangle", t = f.transform(flip: true), no = numbers(n), id = Editor.animID(n)
        let l = tri ? [P(0.5, 0), P(0.25, 0.5), P(0.5, 1), P(0.75, 0.5)] : [P(0.5, 0), P(0, 0.5), P(0.5, 1), P(1, 0.5)]
        return l.enumerated().map { k, q in Site(index: i, id: id, no: no[k], p: P(f.x + Double(q.x) * f.w, f.y + Double(q.y) * f.h).applying(t), side: k) }
    }
    /// Концы линии на слайде
    static func ends(_ f: Frame) -> (a: CGPoint, z: CGPoint) {
        let t = f.transform(flip: false)
        return (P(f.flipH ? f.x + f.w : f.x, f.flipV ? f.y + f.h : f.y).applying(t), P(f.flipH ? f.x : f.x + f.w, f.flipV ? f.y : f.y + f.h).applying(t))
    }
    /// Рамка линии по её концам. У ломаной поворот на четверть решает, с какой стороны она выходит
    static func frame(_ a: CGPoint, _ z: CGPoint, rot: Double = 0) -> Frame {
        let q = (rot / 90).rounded() * 90, r = -q * .pi / 180
        let dx = Double(z.x - a.x), dy = Double(z.y - a.y), x = dx * cos(r) - dy * sin(r), y = dx * sin(r) + dy * cos(r)
        let w = abs(x), h = abs(y)
        return Frame(x: Double(a.x + z.x) / 2 - w / 2, y: Double(a.y + z.y) / 2 - h / 2, w: w, h: h, rot: q, flipH: x < -0.01, flipV: y < -0.01)
    }
    /// Точка, которая сидела на фигуре, после её перемены
    static func carry(_ p: CGPoint, _ was: Frame, _ now: Frame) -> CGPoint {
        let q = p.applying(was.transform(flip: true).inverted())
        let u = was.w > 0.01 ? (Double(q.x) - was.x) / was.w : 0.5, v = was.h > 0.01 ? (Double(q.y) - was.y) / was.h : 0.5
        return P(now.x + u * now.w, now.y + v * now.h).applying(now.transform(flip: true))
    }
    static func holder(_ n: XNode) -> XNode? { n.local == "cxnSp" ? n.at("nvCxnSpPr/cNvCxnSpPr") : nil }
    static func bind(_ n: XNode, _ end: Bool, _ s: Site?) {
        guard let h = holder(n) else { return }
        h.remove(end ? "endCxn" : "stCxn")
        if let s = s { h.insert(XNode(end ? "a:endCxn" : "a:stCxn", [(k: "id", v: s.id), (k: "idx", v: String(s.no))]), before: end ? ["extLst"] : ["endCxn", "extLst"]) }
    }
}

extension Editor {
    /// Новые рамки линий, прикреплённых к фигурам, которые меняют место
    func wires(_ fs: [Int: Frame]) -> [Int: Frame] {
        guard let kids = spTree?.kids, !fs.isEmpty, kids.contains(where: { $0.local == "cxnSp" }), let r = renderer else { return [:] }
        var ids: [String: Int] = [:], out: [Int: Frame] = [:]
        for i in fs.keys where i < kids.count { ids[Editor.animID(kids[i])] = i }
        for (i, n) in kids.enumerated() where n.local == "cxnSp" && fs[i] == nil {
            guard let h = Wires.holder(n), let f = r.topFrame(i) else { continue }
            var e = Wires.ends(f), moved = false
            if let k = h.first("stCxn")?["id"].flatMap({ ids[$0] }), let was = r.topFrame(k), let now = fs[k] { e.a = Wires.carry(e.a, was, now); moved = true }
            if let k = h.first("endCxn")?["id"].flatMap({ ids[$0] }), let was = r.topFrame(k), let now = fs[k] { e.z = Wires.carry(e.z, was, now); moved = true }
            if moved { out[i] = Wires.frame(e.a, e.z, rot: Wires.isBent(n) ? f.rot : 0) }
        }
        return out
    }
    /// Ближайшая точка крепления под мышью
    func site(_ p: CGPoint, _ tol: CGFloat, except: Int?) -> Wires.Site? {
        guard let kids = spTree?.kids, let r = renderer else { return nil }
        var best: (d: CGFloat, s: Wires.Site)?
        for (i, n) in kids.enumerated() where i != except {
            guard let f = r.topFrame(i) else { continue }
            for s in Wires.sites(n, f, i) { let d = hypot(s.p.x - p.x, s.p.y - p.y); if d < tol, d <= best?.d ?? tol { best = (d, s) } }
        }
        return best?.s
    }
    /// Точки фигуры, над которой сейчас мышь
    func sites(_ p: CGPoint, _ tol: CGFloat, except: Int?) -> [Wires.Site] {
        guard let kids = spTree?.kids, let r = renderer else { return [] }
        for (i, n) in kids.enumerated().reversed() where i != except {
            guard let f = r.topFrame(i), f.rect.insetBy(dx: -tol, dy: -tol).contains(p.applying(f.transform(flip: false).inverted())) else { continue }
            let s = Wires.sites(n, f, i)
            if !s.isEmpty { return s }
        }
        return []
    }
    /// Линия встаёт на место и запоминает, к чему прикреплена
    func attach(_ i: Int, _ a: CGPoint, _ z: CGPoint, from: Wires.Site?, to: Wires.Site?, keep: (a: Bool, z: Bool) = (false, false)) {
        guard let p = part, let t = deck.edit(p).at("cSld/spTree"), i < t.kids.count, t.kids[i].local == "cxnSp" else { return }
        let n = t.kids[i], old = Ctx(deck, p).frame(n, p)?.rot ?? 0
        if !keep.a { Wires.bind(n, false, from) }
        if !keep.z { Wires.bind(n, true, to) }
        // Из верхней и нижней стороны ломаная выходит вертикально
        var rot = 0.0
        if Wires.isBent(n) { 
            func out(_ s: Wires.Site) -> Double { s.side == 0 || s.side == 2 ? 90 : 0 }
            if let s = from { rot = out(s) } else if keep.a || keep.z { rot = old } else if let s = to { rot = out(s) }
        }
        Editor.setFrame(n, Wires.frame(a, z, rot: rot))
    }
}
