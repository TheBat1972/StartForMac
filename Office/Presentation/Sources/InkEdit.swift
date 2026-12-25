// Действия с рукописным рисунком: добавить, стереть, перекрасить, превратить в фигуру или в текст.
import AppKit
import Vision

/// Распознавание фигур: по набору точек — отрезок, стрелка, овал, треугольник, четырёхугольник или многоугольник
enum InkShape {
    enum Found { case line(CGPoint, CGPoint, arrow: Bool), preset(String, Frame, adj: Int?), polygon([CGPoint]) }

    static func gap(_ a: CGPoint, _ b: CGPoint) -> Double { hypot(Double(a.x - b.x), Double(a.y - b.y)) }
    static func length(_ p: [CGPoint]) -> Double { p.count < 2 ? 0 : (1..<p.count).reduce(0.0) { $0 + gap(p[$1 - 1], p[$1]) } }

    /// n точек через равные промежутки
    private static func even(_ p: [CGPoint], _ n: Int) -> [CGPoint] {
        let l = length(p)
        guard p.count > 1, l > 0 else { return p }
        var out = [p[0]], done = 0.0, want = l / Double(n - 1)
        for i in 1..<p.count {
            let s = gap(p[i - 1], p[i])
            while s > 0, want <= done + s + 1e-9, out.count < n {
                let t = CGFloat((want - done) / s)
                out.append(CGPoint(x: p[i - 1].x + (p[i].x - p[i - 1].x) * t, y: p[i - 1].y + (p[i].y - p[i - 1].y) * t))
                want += l / Double(n - 1)
            }
            done += s
        }
        return out
    }

    /// Дуглас — Пекер: остаются только изломы
    private static func corners(_ p: [CGPoint], _ eps: Double) -> [CGPoint] {
        guard p.count > 2 else { return p }
        var far = 0.0, k = 0
        for i in 1..<(p.count - 1) { let d = Ink.distance(p[i], p[0], p[p.count - 1]); if d > far { far = d; k = i } }
        if far <= eps { return [p[0], p[p.count - 1]] }
        let one = corners(Array(p[...k]), eps), two = corners(Array(p[k...]), eps)
        return Array(one.dropLast()) + two
    }

    /// Угол при b, в градусах
    private static func angle(_ a: CGPoint, _ b: CGPoint, _ c: CGPoint) -> Double {
        let u = atan2(Double(a.y - b.y), Double(a.x - b.x)), v = atan2(Double(c.y - b.y), Double(c.x - b.x))
        var d = abs(u - v) * 180 / .pi
        if d > 180 { d = 360 - d }
        return d
    }

    static func find(_ raw: [CGPoint]) -> Found? {
        let p = even(raw, 96), n = p.count
        guard n > 8 else { return nil }
        let xs = p.map { Double($0.x) }, ys = p.map { Double($0.y) }
        let x0 = xs.min()!, x1 = xs.max()!, y0 = ys.min()!, y1 = ys.max()!
        let w = x1 - x0, h = y1 - y0, d = hypot(w, h), len = length(p)
        guard d > 8 else { return nil }
        let chord = gap(p[0], p[n - 1])
        let bend = p.map { Ink.distance($0, p[0], p[n - 1]) }.max() ?? 0
        if chord > d * 0.8, bend < chord * 0.06 { return .line(p[0], p[n - 1], arrow: false) }
        var area = 0.0
        for i in 0..<n { let j = (i + 1) % n; area += xs[i] * ys[j] - xs[j] * ys[i] }
        area = abs(area / 2)
        guard chord < len * 0.17, area > d * d * 0.05 else { return arrow(p, d) }

        // Овал: расстояние до середины, приведённое к полуосям, везде около единицы
        let cx = (x0 + x1) / 2, cy = (y0 + y1) / 2
        var off = 0.0
        for i in 0..<n { off += abs(hypot((xs[i] - cx) / (w / 2), (ys[i] - cy) / (h / 2)) - 1) }
        off /= Double(n)

        // Изломы считаются от самой дальней от середины точки: она почти наверняка угол
        let s = (0..<n).max { hypot(xs[$0] - cx, ys[$0] - cy) < hypot(xs[$1] - cx, ys[$1] - cy) } ?? 0
        let turned = Array(p[s...] + p[..<s]) + [p[s]]
        var v = Array(corners(turned, d * 0.055).dropLast())
        var i = 0
        while v.count > 3, i < v.count {
            let a = v[(i + v.count - 1) % v.count], b = v[i], c = v[(i + 1) % v.count]
            if gap(b, c) < d * 0.11 || angle(a, b, c) > 153 { v.remove(at: i); i = 0 } else { i += 1 }
        }
        if off < 0.075, v.count > 3 || off < 0.05 { return .preset("ellipse", square(x0, y0, w, h), adj: nil) }
        switch v.count {
        case 3: return triangle(v, x0, y0, w, h)
        case 4: return four(v, x0, y0, w, h)
        case 5...8: return .polygon(v)
        default: return off < 0.1 ? .preset("ellipse", square(x0, y0, w, h), adj: nil) : nil
        }
    }

    /// Почти равные стороны становятся равными
    private static func square(_ x: Double, _ y: Double, _ w: Double, _ h: Double) -> Frame {
        guard abs(w - h) < max(w, h) * 0.12 else { return Frame(x: x, y: y, w: w, h: h) }
        let s = (w + h) / 2
        return Frame(x: x + (w - s) / 2, y: y + (h - s) / 2, w: s, h: s)
    }

    private static func triangle(_ v: [CGPoint], _ x: Double, _ y: Double, _ w: Double, _ h: Double) -> Found {
        for i in 0..<3 {
            let top = v[i], a = v[(i + 1) % 3], b = v[(i + 2) % 3]
            guard abs(Double(a.y - b.y)) < h * 0.15 else { continue }
            var k = (Double(top.x) - x) / max(w, 1)
            if abs(k - 0.5) < 0.12 { k = 0.5 } else if k < 0.08 { k = 0 } else if k > 0.92 { k = 1 }
            return .preset("triangle", Frame(x: x, y: y, w: w, h: h, flipV: top.y > a.y), adj: Int(k * 100000))
        }
        return .polygon(v)
    }

    private static func four(_ v: [CGPoint], _ x: Double, _ y: Double, _ w: Double, _ h: Double) -> Found {
        let mids = [P(x + w / 2, y), P(x + w, y + h / 2), P(x + w / 2, y + h), P(x, y + h / 2)]
        if mids.allSatisfy({ m in v.contains { abs(Double($0.x - m.x)) < w * 0.17 && abs(Double($0.y - m.y)) < h * 0.17 } }) { return .preset("diamond", square(x, y, w, h), adj: nil) }
        // Наклон сторон относительно осей
        let tilt = (0..<4).map { i -> Double in
            let a = v[i], b = v[(i + 1) % 4]
            var t = atan2(Double(b.y - a.y), Double(b.x - a.x)) * 180 / .pi
            t -= (t / 90).rounded() * 90
            return t
        }
        if tilt.allSatisfy({ abs($0) < 12 }) { return .preset("rect", square(x, y, w, h), adj: nil) }
        if (0..<4).allSatisfy({ abs(angle(v[($0 + 3) % 4], v[$0], v[($0 + 1) % 4]) - 90) < 14 }) {
            let r = atan2(Double(v[1].y - v[0].y), Double(v[1].x - v[0].x)) * 180 / .pi
            var a = (gap(v[0], v[1]) + gap(v[2], v[3])) / 2, b = (gap(v[1], v[2]) + gap(v[3], v[0])) / 2, turn = r
            while turn > 45 { turn -= 90; Swift.swap(&a, &b) }
            while turn < -45 { turn += 90; Swift.swap(&a, &b) }
            let mx = v.reduce(0.0) { $0 + Double($1.x) } / 4, my = v.reduce(0.0) { $0 + Double($1.y) } / 4
            return .preset("rect", Frame(x: mx - a / 2, y: my - b / 2, w: a, h: b, rot: turn), adj: nil)
        }
        return .polygon(v)
    }

    /// Стрелка одним движением: длинная прямая, а у её конца — короткие усы
    private static func arrow(_ p: [CGPoint], _ d: Double) -> Found? {
        for q in [p, Array(p.reversed())] {
            let v = corners(q, d * 0.05)
            guard v.count >= 4, v.count <= 6 else { continue }
            let shaft = gap(v[0], v[1])
            if shaft > d * 0.7, v.dropFirst(2).allSatisfy({ gap($0, v[1]) < shaft * 0.45 }) { return .line(v[0], v[1], arrow: true) }
        }
        return nil
    }

    /// Уголок: два коротких уса с вершиной посередине
    static func hook(_ p: [CGPoint]) -> CGPoint? {
        guard let a = p.first, let b = p.last else { return nil }
        let l = length(p)
        guard l > 4, let tip = p.max(by: { Ink.distance($0, a, b) < Ink.distance($1, a, b) }) else { return nil }
        let u = gap(a, tip), v = gap(tip, b)
        return min(u, v) > l * 0.28 && u + v > l * 0.88 && angle(a, tip, b) < 130 ? tip : nil
    }

    /// Почти ровный отрезок становится ровным
    static func level(_ a: CGPoint, _ b: CGPoint) -> (CGPoint, CGPoint) {
        let dx = Double(b.x - a.x), dy = Double(b.y - a.y)
        if abs(dy) < abs(dx) * 0.07 { let y = (a.y + b.y) / 2; return (CGPoint(x: a.x, y: y), CGPoint(x: b.x, y: y)) }
        if abs(dx) < abs(dy) * 0.07 { let x = (a.x + b.x) / 2; return (CGPoint(x: x, y: a.y), CGPoint(x: x, y: b.y)) }
        return (a, b)
    }

    static func node(_ f: Found, id: Int, _ b: InkBrush) -> XNode {
        let fill = "<a:solidFill><a:srgbClr val=\"\(b.look.own ? "404040" : b.hex)\"/></a:solidFill>", w = emu(b.look == .marker ? max(1, b.width / 4) : b.width)
        func shape(_ fr: Frame, _ geo: XNode) -> XNode {
            let n = Snip.shape(id: id, name: "Shape \(id - 1)", prst: "rect", fr)
            if let pr = n.first("spPr") {
                pr.remove("prstGeom")
                pr.kids += [geo, XNode("a:noFill"), XNode("a:ln", [(k: "w", v: String(w))], [XNode.make(fill)])]
            }
            n.at("style/fontRef/schemeClr")?["val"] = "tx1"
            return n
        }
        switch f {
        case .line(let a0, let z0, let arrow):
            let (a, z) = level(a0, z0), n = Snip.line(id: id, name: "Connector \(id - 1)", arrow: arrow, CanvasView.lineFrame(a, z))
            if let ln = n.at("spPr/ln") { ln["w"] = String(w); ln.kids.insert(XNode.make(fill), at: 0) }
            return n
        case .preset(let name, let fr, let adj):
            let g = Shapes.geometry(name)
            if let v = adj, let l = g.first("avLst") { l.kids = [XNode("a:gd", [(k: "name", v: "adj"), (k: "fmla", v: "val \(v)")])] }
            return shape(fr, g)
        case .polygon(let v):
            let box = InkTrace.bounds([InkTrace(pts: v.map { InkPoint($0) }, brush: b)])
            func pt(_ q: CGPoint) -> String { "<a:pt x=\"\(emu(Double(q.x - box.minX)))\" y=\"\(emu(Double(q.y - box.minY)))\"/>" }
            var s = "<a:custGeom><a:avLst/><a:gdLst/><a:ahLst/><a:cxnLst/><a:rect l=\"0\" t=\"0\" r=\"r\" b=\"b\"/><a:pathLst>"
            s += "<a:path w=\"\(emu(Double(box.width)))\" h=\"\(emu(Double(box.height)))\"><a:moveTo>\(pt(v[0]))</a:moveTo>"
            for q in v.dropFirst() { s += "<a:lnTo>\(pt(q))</a:lnTo>" }
            s += "<a:close/></a:path></a:pathLst></a:custGeom>"
            return shape(Frame(x: Double(box.minX), y: Double(box.minY), w: Double(box.width), h: Double(box.height)), XNode.make(s))
        }
    }
}

extension Editor {
    /// Рисунки на слайде: выбранные, а если не выбрано ничего — все
    var inks: [Int] {
        let k = spTree?.kids ?? []
        let s = selection.isEmpty ? Array(k.indices) : selection.sorted()
        return s.filter { $0 < k.count && Ink.isInk(k[$0]) }
    }
    var pickedInk: InkBrush? { selection.isEmpty ? nil : inks.first.flatMap { inkTraces($0)?.first?.brush } }

    /// Линии объекта в координатах слайда
    func inkTraces(_ i: Int) -> [InkTrace]? {
        guard let p = part, let k = spTree?.kids, i < k.count, let c = Ink.content(k[i])?.node, let f = Frame(c.first("xfrm")), let d = Ink.drawing(deck, p, c) else { return nil }
        return d.placed(f)
    }

    func addInk(_ t: [InkTrace]) {
        guard let p = part, !t.isEmpty else { return }
        let f = Ink.frame(t), pad = InkTrace.reach(t) + 1
        guard let png = Ink.picture(t, Ink.wide(f, pad)) else { return }
        edit("Рисование") {
            let ink = deck.freeName(like: Deck.dir(deck.presPart) + "ink/ink1.xml")
            deck.put(ink, Blob(Ink.write(t)), contentType: Ink.type)
            let rid = deck.addRel(p, kind: "customXml", target: ink), image = deck.addRel(p, kind: "image", target: deck.addImage(png, ext: "png"))
            guard let tree = deck.edit(p).at("cSld/spTree") else { return }
            tree.kids.insert(Ink.node(id: nextID(), rid: rid, image: image, f, pad), at: tree.kids.firstIndex(where: { $0.local == "extLst" }) ?? tree.kids.count)
        }
    }

    /// Новые линии в том же объекте. picture: false — пока ведут ластиком; запасная картинка обновится в конце
    func setInk(_ n: XNode, _ t: [InkTrace], picture: Bool = true) {
        guard let p = part, let c = Ink.content(n)?.node, let r = deck.rel(p, id: c.rAttr("id")) else { return }
        let f = Ink.frame(t), pad = InkTrace.reach(t) + 1
        deck.put(r.target, Blob(Ink.write(t)))
        Ink.move(n, f, pad: pad)
        if picture, let b = n.first("Fallback")?.descend("blip"), let png = Ink.picture(t, Ink.wide(f, pad)) {
            b["r:embed"] = deck.addRel(p, kind: "image", target: deck.addImage(png, ext: "png"))
        }
        Ink.forget()
    }

    /// Цвет, толщина или вид уже нарисованного
    func restyleInk(_ f: (inout InkBrush) -> Void) {
        guard let p = part, !selection.isEmpty else { return }
        let list = inks.compactMap { i in inkTraces(i).map { (i, $0) } }
        guard !list.isEmpty else { return }
        edit("Изменить рисунок") {
            guard let t = deck.edit(p).at("cSld/spTree") else { return }
            for (i, old) in list {
                var new = old
                for k in new.indices { f(&new[k].brush) }
                setInk(t.kids[i], new)
            }
            deck.pruneImages(p)
        }
    }

    // MARK: Ластик

    /// Отрезок пути ластика. whole — линия исчезает целиком, иначе только то, чего коснулись. true — что-то стёрто
    func eraseInk(_ a: CGPoint, _ b: CGPoint, _ r: Double, whole: Bool) -> Bool {
        guard let p = part, let k = spTree?.kids else { return false }
        let path = R(Double(min(a.x, b.x)), Double(min(a.y, b.y)), Double(abs(a.x - b.x)), Double(abs(a.y - b.y)))
        var new: [Int: [InkTrace]] = [:]
        for i in k.indices {
            guard let c = Ink.content(k[i])?.node, let f = Frame(c.first("xfrm")) else { continue }
            let far = CGFloat(r + 40), box = f.rect.applying(f.transform(flip: false))
            guard box.insetBy(dx: -far, dy: -far).intersects(path.insetBy(dx: -1, dy: -1)), let list = inkTraces(i) else { continue }
            var out: [InkTrace] = [], hit = false
            for t in list {
                let reach = r + t.brush.width / 2 * (whole ? 1 : 0.6)
                guard t.near(a, b, reach) else { out.append(t); continue }
                hit = true
                if !whole { out += Editor.cut(t, a, b, reach) }
            }
            if hit { new[i] = out }
        }
        guard !new.isEmpty else { return false }
        edit("Стереть") {
            let slide = deck.edit(p)
            guard let t = slide.at("cSld/spTree") else { return }
            var gone = Set<String>()
            for i in new.keys.sorted(by: >) {
                guard let l = new[i] else { continue }
                if l.isEmpty { t.kids[i].walk { if $0.local == "cNvPr", let id = $0["id"] { gone.insert(id) } }; t.kids.remove(at: i) } else {
                    setInk(t.kids[i], l, picture: false)
                    if let id = Ink.content(t.kids[i])?.node.rAttr("id") { Ink.rubbed.insert(id) }
                }
            }
            if !gone.isEmpty { Editor.cleanTiming(slide, gone) }
        }
        return true
    }

    /// Остаток линии: куски, которых ластик не коснулся
    private static func cut(_ t: InkTrace, _ a: CGPoint, _ b: CGPoint, _ r: Double) -> [InkTrace] {
        // Между точками быстрой линии бывает большое расстояние: добавляем промежуточные, чтобы край был ровным
        var dense: [InkPoint] = []
        let step = max(0.5, r / 4)
        for (i, q) in t.pts.enumerated() {
            if i > 0 {
                let o = t.pts[i - 1], n = min(400, Int(hypot(q.x - o.x, q.y - o.y) / step))
                if n > 1 { for s in 1..<n { let u = Double(s) / Double(n); dense.append(InkPoint(P(o.x + (q.x - o.x) * u, o.y + (q.y - o.y) * u), o.f + (q.f - o.f) * u)) } }
            }
            dense.append(q)
        }
        var out: [InkTrace] = [], now: [InkPoint] = []
        func close() { if now.count > 1 { out.append(InkTrace(pts: now, brush: t.brush)) }; now = [] }
        for q in dense { if Ink.distance(q.p, a, b) > r { now.append(q) } else { close() } }
        close()
        return out
    }

    /// Ластик подняли: запасные картинки догоняют рисунок, лишнее уходит из файла
    func finishErasing() {
        guard let p = part else { return }
        let k = spTree?.kids ?? [], rubbed = Ink.rubbed
        Ink.rubbed = []
        let list = k.indices.filter { Ink.content(k[$0])?.node.rAttr("id").map { rubbed.contains($0) } ?? false }.compactMap { i in inkTraces(i).map { (i, $0) } }
        edit("Стереть") {
            guard let t = deck.edit(p).at("cSld/spTree") else { return }
            for (i, l) in list where i < t.kids.count {
                guard let b = t.kids[i].first("Fallback")?.descend("blip"), let f = Frame(Ink.content(t.kids[i])?.node.first("xfrm")) else { continue }
                let pad = InkTrace.reach(l) + 1
                if let png = Ink.picture(l, Ink.wide(f, pad)) { b["r:embed"] = deck.addRel(p, kind: "image", target: deck.addImage(png, ext: "png")) }
            }
            deck.pruneImages(p)
        }
    }

    // MARK: В фигуру

    /// true — линия узнана и вместо неё появилась фигура
    func addShape(from t: InkTrace) -> Bool {
        guard let f = InkShape.find(t.pts.map { $0.p }) else { return false }
        insert("Фигура") { InkShape.node(f, id: $0, t.brush) }
        selection = []
        return true
    }

    /// Рисунки уходят, на их место встают новые объекты
    private func replaceInk(_ name: String, _ gone: Set<Int>, _ make: [(Int) -> XNode], then f: ([XNode]) -> Void = { _ in }) {
        guard let p = part else { return }
        edit(name) {
            let slide = deck.edit(p)
            guard let t = slide.at("cSld/spTree") else { return }
            var ids = Set<String>()
            for i in gone.sorted(by: >) where i < t.kids.count { t.kids[i].walk { if $0.local == "cNvPr", let id = $0["id"] { ids.insert(id) } }; t.kids.remove(at: i) }
            Editor.cleanTiming(slide, ids)
            deck.pruneImages(p)
            let at = t.kids.firstIndex(where: { $0.local == "extLst" }) ?? t.kids.count
            var new: [XNode] = []
            for (k, m) in make.enumerated() { let n = m(nextID()); t.kids.insert(n, at: at + k); new.append(n) }
            f(new)
            selection = Set(at..<(at + new.count))
        }
    }

    func inkToShape() {
        struct Line { var p: [CGPoint]; let ids: Set<Int>, brush: InkBrush }
        var left: [Int: Int] = [:], lines: [Line] = []
        for i in inks { let l = inkTraces(i) ?? []; left[i] = l.count; for t in l { lines.append(Line(p: t.pts.map { $0.p }, ids: [i], brush: t.brush)) } }
        // Стрелка из двух движений: прямая и уголок у её конца. Иначе уголок приклеился бы к прямой как её продолжение
        var found: [(InkShape.Found, InkBrush, [Line])] = [], used = Set<Int>()
        for (h, hook) in lines.enumerated() {
            guard let tip = InkShape.hook(hook.p) else { continue }
            let l = InkShape.length(hook.p)
            let near = lines.indices.filter { !used.contains($0) && $0 != h }.compactMap { s -> (Int, CGPoint, CGPoint)? in
                guard case .line(let a, let b, arrow: false)? = InkShape.find(lines[s].p), InkShape.gap(a, b) > l * 0.6 else { return nil }
                if InkShape.gap(b, tip) < l * 0.3 { return (s, a, b) }
                return InkShape.gap(a, tip) < l * 0.3 ? (s, b, a) : nil
            }
            if let (s, a, _) = near.first { found.append((.line(a, tip, arrow: true), lines[s].brush, [lines[s], hook])); used.insert(s); used.insert(h) }
        }
        // Фигура из нескольких движений: линии, у которых сходятся концы, сшиваются в одну
        var joined: [(line: Line, all: [Line])] = lines.indices.filter { !used.contains($0) }.map { (line: lines[$0], all: [lines[$0]]) }
        var again = true
        while again {
            again = false
            search: for i in joined.indices {
                for j in joined.indices where j > i {
                    let a = joined[i].line.p, b = joined[j].line.p
                    guard let a0 = a.first, let a1 = a.last, let b0 = b.first, let b1 = b.last else { continue }
                    let tol = max(6, 0.14 * min(InkShape.length(a), InkShape.length(b)))
                    var q: [CGPoint]?
                    if InkShape.gap(a1, b0) < tol { q = a + b } else if InkShape.gap(a1, b1) < tol { q = a + b.reversed() }
                    else if InkShape.gap(a0, b0) < tol { q = a.reversed() + b } else if InkShape.gap(a0, b1) < tol { q = b + a }
                    guard let p = q else { continue }
                    joined[i].line.p = p
                    joined[i].all += joined[j].all
                    joined.remove(at: j)
                    again = true
                    break search
                }
            }
        }
        for g in joined {
            if let f = InkShape.find(g.line.p) { found.append((f, g.line.brush, g.all)) }
            else if g.all.count > 1 { for l in g.all { if let f = InkShape.find(l.p) { found.append((f, l.brush, [l])) } } }   // вместе не похоже ни на что — пробуем по одной
        }
        for (_, _, l) in found { for x in l { for i in x.ids { left[i, default: 0] -= 1 } } }
        let gone = Set(left.filter { $0.value <= 0 }.keys)
        // Объект из нескольких линий меняется, только если узнаны все
        let ok = found.filter { $0.2.allSatisfy { $0.ids.isSubset(of: gone) } }
        guard !ok.isEmpty else { Editor.sorry("Фигура не узнана", "Обведите замкнутый контур, прямую или стрелку. Узнаются овал, прямоугольник, ромб, треугольник и многоугольники."); return }
        replaceInk("Преобразовать в фигуру", gone, ok.map { f in { InkShape.node(f.0, id: $0, f.1) } })
    }

    fileprivate static func sorry(_ t: String, _ info: String) {
        let a = NSAlert()
        a.messageText = T(t); a.informativeText = T(info)
        a.runModal()
    }

    // MARK: В текст

    func inkToText() {
        let ids = inks, all = ids.flatMap { inkTraces($0) ?? [] }
        guard !all.isEmpty, let slide = part else { return }
        let old = ids.compactMap { i in spTree.map { $0.kids[i] } }
        let box = InkTrace.bounds(all), pad = Double(max(box.width, box.height)) * 0.06 + 12
        let area = box.insetBy(dx: CGFloat(-pad), dy: CGFloat(-pad))
        // Чёрным по белому и крупно: так почерк читается лучше всего
        let k = min(6, max(1, 2000 / Double(max(area.width, area.height))))
        let w = Int(Double(area.width) * k), h = Int(Double(area.height) * k)
        guard w > 8, h > 8, let cg = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return }
        cg.setFillColor(gray: 1, alpha: 1); cg.fill(CGRect(x: 0, y: 0, width: w, height: h))
        cg.translateBy(x: 0, y: CGFloat(h)); cg.scaleBy(x: CGFloat(k), y: CGFloat(-k)); cg.translateBy(x: -area.minX, y: -area.minY)
        cg.setFillColor(gray: 0, alpha: 1)
        for t in all {
            var b = t
            b.brush.look = .pen; b.brush.width = min(max(b.brush.width, 1.5), 4)
            cg.addPath(Ink.outline(b)); cg.fillPath()
        }
        guard let image = cg.makeImage() else { return }
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let q = VNRecognizeTextRequest()
            q.recognitionLevel = .accurate
            q.usesLanguageCorrection = true
            let can = (try? q.supportedRecognitionLanguages()) ?? []
            let want = ["ru-RU", "en-US"].filter { can.contains($0) }
            if !want.isEmpty { q.recognitionLanguages = want }
            try? VNImageRequestHandler(cgImage: image, options: [:]).perform([q])
            let lines = (q.results ?? []).compactMap { r in r.topCandidates(1).first.map { (text: $0.string, box: r.boundingBox) } }.sorted { $0.box.midY > $1.box.midY }
            DispatchQueue.main.async {
                guard let e = self, e.part == slide, let now = e.spTree?.kids, zip(ids, old).allSatisfy({ $0 < now.count && now[$0] === $1 }) else { return }     // за это время слайд изменили
                guard !lines.isEmpty else {
                    Editor.sorry("Текст не прочитан", can.contains("ru-RU") ? "Попробуйте писать крупнее и разборчивее, печатными буквами." : "Русский рукописный текст эта версия macOS читать не умеет, только латиницу."); return
                }
                let tall = lines.map { Double($0.box.height) }.reduce(0, +) / Double(lines.count) * Double(area.height)
                e.putText(lines.map { $0.text }, Set(ids), box, size: min(96, max(10, (tall * 0.72).rounded())), all[0].brush)
            }
        }
    }

    private func putText(_ lines: [String], _ gone: Set<Int>, _ box: CGRect, size: Double, _ b: InkBrush) {
        commit()
        replaceInk("Преобразовать в текст", gone, [{ id in
            let n = Snip.textBox(id: id, name: "TextBox \(id - 1)", wrap: false, Frame(x: Double(box.minX) - 7, y: Double(box.minY) - 4, w: Double(box.width) + 14, h: Double(box.height) + 8))
            guard let body = n.first("txBody") else { return n }
            body.kids.removeAll { $0.local == "p" }
            let color = b.look.own || b.look == .marker ? "" : "<a:solidFill><a:srgbClr val=\"\(b.hex)\"/></a:solidFill>"
            for l in lines { body.kids.append(XNode.make("<a:p><a:r><a:rPr lang=\"ru-RU\" sz=\"\(Int(size * 100))\">\(color)</a:rPr><a:t>\(Snip.esc(l))</a:t></a:r></a:p>")) }
            return n
        }]) { new in
            if let r = renderer { for n in new { if let t = n.first("txBody") { Editor.fit(r.ctx, n, t) } } }
        }
    }
}
