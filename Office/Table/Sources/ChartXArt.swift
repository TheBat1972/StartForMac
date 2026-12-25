// Рисование каскада, воронки, дерева, солнечных лучей и статистических диаграмм.
import AppKit

private final class Branch {
    let name: String, tone: Int
    var sum = 0.0, kids: [Branch] = []
    init(_ n: String, _ t: Int) { name = n; tone = t }
    func kid(_ n: String, _ t: Int) -> Branch { if let k = kids.first(where: { $0.name == n }) { return k }; let k = Branch(n, t); kids.append(k); return k }
    func settle() { for k in kids { k.settle() }; if !kids.isEmpty { kids.sort { $0.sum > $1.sum } } }
}

extension ChartArt {
    mutating func readX(_ t: XNode, _ feed: ChartFeed) {
        let st = feed.book.styles, chart = t.first("chart")
        font = st.minor
        title = ChartX.text(chart?.at("title/tx"))
        looks["title"] = ChartArt.textLook(chart?.first("title"), st); looks["legend"] = ChartArt.textLook(chart?.at("legend/txPr"), st)
        titleSize = min(40, (chart?.first("title")?.descend("rPr")?.dbl("sz") ?? 1400) / 100 * 4 / 3)
        legend = chart?.first("legend").map { $0["pos"] ?? "r" } ?? ""
        back = DrawInk.fill(t.first("spPr"), st) ?? .white
        rim = DrawInk.fill(t.first("spPr")?.first("ln"), st) ?? (t.first("spPr")?.first("ln") == nil ? RGBA(hex: "D9D9D9") : nil)
        size = (t.first("txPr")?.descend("defRPr")?.dbl("sz") ?? 900) / 100 * 4 / 3
        guard let k = ChartX.kind(t) else { good = false; return }
        let spec = ChartSpec.readX(t).spec
        var x = ChartX()
        x.kind = k; x.totals = spec.totals; x.bins = spec.bins; x.step = spec.step; grid = spec.grid
        for (i, s) in ChartX.series(t).enumerated() where s["layoutId"] != "paretoLine" {
            var r = Row()
            let d = ChartX.data(t, s), v = d?.first("numDim"), c = d?.first("strDim"), tx = s.at("tx/txData")
            /// Запомненное в файле — если ячеек не прочитать
            func cache(_ n: XNode?) -> [[String]] {
                (n?.all("lvl") ?? []).map { q in var l = [String](repeating: "", count: min(ChartFeed.most, q.int("ptCount") ?? 0)); for p in q.all("pt") { if let i = p.int("idx"), l.indices.contains(i) { l[i] = p.innerText } }; return l }
            }
            r.name = tx?.first("f").flatMap { feed.words($0.innerText)?.first } ?? tx?.first("v")?.innerText ?? ""
            r.vals = v?.first("f").flatMap { feed.nums($0.innerText) } ?? (cache(v).first ?? []).map { Double($0) }
            r.code = v?.first("f").flatMap { feed.code($0.innerText) } ?? v?.first("lvl")?["formatCode"] ?? "General"
            r.color = DrawInk.fill(s.first("spPr"), st) ?? st.theme("accent\(i % 6 + 1)")
            for p in s.all("dataPt") { if let i = p.int("idx"), let c = DrawInk.fill(p.first("spPr"), st) { r.points[i] = c } }
            r.labels = s.first("dataLabels") != nil
            if x.levels.isEmpty { let l = c?.first("f").map { feed.levels($0.innerText) } ?? []; x.levels = l.isEmpty ? cache(c).reversed() : l }
            x.rows.append(r)
        }
        tones = (0..<12).map { i in x.rows.first?.points[i] ?? ChartArt.tone(st.theme("accent\(i % 6 + 1)"), i < 6 ? 1 : 1.35) }
        if k == .waterfall { tones = [st.theme("accent1"), st.theme("accent2"), st.theme("accent3")]; for (i, c) in x.rows.first?.points ?? [:] { let v = i < x.rows[0].vals.count ? x.rows[0].vals[i] ?? 0 : 0; tones[x.totals.contains(i) ? 2 : (v < 0 ? 1 : 0)] = c } }
        if k == .map {
            let s = ChartX.series(t).first
            x.area = s?.at("layoutPr/geography")?["viewedRegionType"] ?? ""
            tones = [DrawInk.color(s?.at("valueColors/maxColor"), st) ?? x.rows.first?.color ?? .black]
            if let q = DrawInk.color(s?.at("valueColors/minColor"), st) { tones.append(q) }
        }
        extra = x
        good = x.rows.contains { $0.vals.contains { $0 != nil } }
    }

    /// Крупные ветви дерева: у каждой свой цвет
    var branches: [String] { extra.map { x in tree(x).kids.sorted { $0.tone < $1.tone }.map { $0.name } } ?? [] }
    private func label(_ x: ChartX, _ i: Int) -> String { let l = x.levels.last ?? []; return i < l.count ? l[i] : String(i + 1) }

    func drawX(_ g: CGContext, _ x: ChartX, _ z: Double, _ l0: Double, _ t0: Double, _ r0: Double, _ b0: Double) {
        var l = l0, t = t0, r = r0, b = b0
        if !legend.isEmpty {
            var names: [(s: String, c: RGBA)] = []
            switch x.kind {
            case .waterfall: names = [(s: T("Рост"), c: tones[0]), (s: T("Снижение"), c: tones[1])]; if !x.totals.isEmpty { names.append((s: T("Итог"), c: tones[2])) }
            case .treemap, .sunburst: names = tree(x).kids.map { (s: $0.name, c: tones[$0.tone % 12]) }
            case .box: names = x.rows.map { (s: $0.name, c: $0.color) }
            case .map: break
            default: names = x.rows.map { (s: $0.name, c: $0.color) }
            }
            legendBox(g, z, names, &l, &t, &r, &b)
        }
        switch x.kind {
        case .waterfall: drawFall(g, x, z, l, t, r, b)
        case .funnel: drawFunnel(g, x, z, l, t, r, b)
        case .treemap: tiles(g, tree(x), z, CGRect(x: l, y: t, width: max(0, r - l), height: max(0, b - t)), 0, x.rows[0].labels)
        case .sunburst: drawSun(g, x, z, l, t, r, b)
        case .histogram: drawBins(g, x, z, l, t, r, b)
        case .pareto: drawPareto(g, x, z, l, t, r, b)
        case .map: drawMap(g, x, z, l, t, r, b)
        default: drawBox(g, x, z, l, t, r, b)
        }
    }

    // MARK: Поле с осями

    private struct Field {
        var l: Double, t: Double, r: Double, b: Double, lo: Double, hi: Double, n: Int
        var slot: Double { (r - l) / Double(max(1, n)) }
        func x(_ i: Int) -> Double { l + slot * (Double(i) + 0.5) }
        func y(_ v: Double) -> Double { b - (min(hi, max(lo, v)) - lo) / (hi - lo) * (b - t) }
    }
    private func field(_ g: CGContext, _ z: Double, _ l0: Double, _ t0: Double, _ r0: Double, _ b0: Double, _ lo: Double, _ hi: Double, _ cats: [String], _ code: String, right: Bool = false) -> Field? {
        let a = ChartArt.scale(lo, hi, nil, nil, nil, min(8, max(2, (b0 - t0) / (z * 3.2)))), n = cats.count
        var f = Field(l: l0, t: t0 + z * 0.6, r: right ? r0 - z * 3.2 : r0, b: b0, lo: a.lo, hi: a.hi, n: n), marks: [(v: Double, s: String)] = [], v = a.lo
        while v <= a.hi + a.step * 0.001, marks.count < 40 { let q = abs(v) < a.step * 1e-9 ? 0 : v; marks.append((v: q, s: value(q, code))); v += a.step }
        f.l += (marks.map { wide($0.s, z) }.max() ?? 0) + z * 0.6
        let tag = cats.map { cut($0, (b0 - t0) * 0.5, z) }, most = tag.prefix(400).map { wide($0, z) }.max() ?? 0
        var lean = false, every = 1, deep = z * 1.7
        if most > f.slot * 0.95 { if f.slot > z * 1.25 { lean = true; deep = min((b0 - t0) * 0.42, most * 0.71 + z * 1.2) } else { every = max(1, Int(((most + z * 0.8) / f.slot).rounded(.up))) } }
        f.b -= deep
        guard f.r - f.l > 12, f.b - f.t > 12, n > 0 else { return nil }
        let hair = RGBA(r: ink.r, g: ink.g, b: ink.b, a: 0.18), base = RGBA(r: ink.r, g: ink.g, b: ink.b, a: 0.4)
        for m in marks { let y = f.y(m.v); if grid { line(g, f.l, y, f.r, y, hair) }; text(m.s, f.l - z * 0.45, y, 1, z, on: g) }
        let zero = f.y(max(f.lo, 0)); line(g, f.l, zero, f.r, zero, base)
        for i in stride(from: 0, to: n, by: every) {
            if lean { text(cut(tag[i], (deep - z * 0.7) / 0.71, z), f.x(i) + z * 0.3, f.b + z * 0.6, 1, z, turn: -.pi / 4, on: g) } else { text(tag[i], f.x(i), f.b + z * 0.95, 0.5, z, on: g) }
        }
        return f
    }
    private func line(_ g: CGContext, _ x0: Double, _ y0: Double, _ x1: Double, _ y1: Double, _ c: RGBA, _ w: Double = 0.8) {
        g.setStrokeColor(c.cg); g.setLineWidth(CGFloat(w)); g.strokeLineSegments(between: [CGPoint(x: x0, y: y0), CGPoint(x: x1, y: y1)])
    }

    private func drawFall(_ g: CGContext, _ x: ChartX, _ z: Double, _ l: Double, _ t: Double, _ r: Double, _ b: Double) {
        let s = x.rows[0], n = s.vals.count
        var bars: [(a: Double, e: Double, c: Int)] = [], now = 0.0
        for i in 0..<n { let v = s.vals[i] ?? 0; if x.totals.contains(i) { bars.append((a: 0, e: v, c: 2)); now = v } else { bars.append((a: now, e: now + v, c: v < 0 ? 1 : 0)); now += v } }
        let lo = bars.map { min($0.a, $0.e) }.min() ?? 0, hi = bars.map { max($0.a, $0.e) }.max() ?? 1
        guard let f = field(g, z, l, t, r, b, min(0, lo), max(0, hi), (0..<n).map { label(x, $0) }, s.code) else { return }
        let w = f.slot / 1.5
        for (i, q) in bars.enumerated() {
            let y0 = f.y(q.a), y1 = f.y(q.e), c = s.points[i] ?? tones[q.c]
            // Ниточка ведёт к следующему столбцу
            if i + 1 < n { line(g, f.x(i) + w / 2, y1, f.x(i + 1) - w / 2, y1, RGBA(r: ink.r, g: ink.g, b: ink.b, a: 0.45)) }
            g.setFillColor(c.cg); g.fill(ChartArt.box(f.x(i) - w / 2, min(y0, y1), w, max(1, abs(y1 - y0))))
            if s.labels, f.slot > z * 1.6, let v = s.vals[i] { text(value(v, s.code), f.x(i), v < 0 ? max(y0, y1) + z * 0.75 : min(y0, y1) - z * 0.75, 0.5, z, on: g) }
        }
    }
    private func drawFunnel(_ g: CGContext, _ x: ChartX, _ z: Double, _ l0: Double, _ t: Double, _ r: Double, _ b: Double) {
        let s = x.rows[0], n = s.vals.count, top = s.vals.compactMap { $0.map { abs($0) } }.max() ?? 1, names = (0..<n).map { label(x, $0) }
        guard n > 0, top > 0 else { return }
        let l = l0 + min((r - l0) * 0.35, (names.map { wide($0, z) }.max() ?? 0) + z * 0.8), h = (b - t) / Double(n), cx = (l + r) / 2
        for i in 0..<n {
            let v = abs(s.vals[i] ?? 0), w = (r - l) * v / top, y = t + h * Double(i), c = s.points[i] ?? s.color
            g.setFillColor(c.cg); g.fill(ChartArt.box(cx - w / 2, y + h * 0.03, max(1, w), h * 0.94))
            text(cut(names[i], l - l0 - z * 0.4, z), l - z * 0.5, y + h / 2, 1, z, on: g)
            if s.labels, h > z { let q = value(s.vals[i] ?? 0, s.code), fits = wide(q, z) < w - 4; text(q, fits ? cx : cx + w / 2 + z * 0.3, y + h / 2, fits ? 0.5 : 0, z, fits && ChartArt.dark(c) ? .white : ink, on: g) }
        }
    }

    // MARK: Дерево

    private func tree(_ x: ChartX) -> Branch {
        let root = Branch("", 0), s = x.rows[0], L = x.levels.count
        // Пустая ячейка верхнего уровня значит «то же, что строкой выше»
        var last = [String](repeating: "", count: L)
        for (i, q) in s.vals.enumerated() {
            guard let v = q, v > 0 else { continue }
            var at = root
            root.sum += v
            for k in 0..<L {
                var w = i < x.levels[k].count ? x.levels[k][i] : ""
                if w.isEmpty { if k == L - 1 { break }; w = last[k]; if w.isEmpty { continue } } else { last[k] = w; for j in (k + 1)..<max(k + 1, L) { last[j] = "" } }
                at = at.kid(w, k == 0 || at === root ? root.kids.count : at.tone)
                at.sum += v
            }
            if L == 0 { at.kid(String(i + 1), i).sum += v }
        }
        root.settle()
        return root
    }
    /// Плитки, близкие к квадратам: крупные раньше
    private func tiles(_ g: CGContext, _ n: Branch, _ z: Double, _ f: CGRect, _ deep: Int, _ names: Bool) {
        var q = f, i = 0
        let area = Double(f.width * f.height)
        guard area > 4, n.sum > 0 else { return }
        while i < n.kids.count {
            let side = Double(min(q.width, q.height))
            guard side > 0.5 else { return }
            var row: [Branch] = [], sum = 0.0, best = Double.infinity
            while i + row.count < n.kids.count {
                let k = n.kids[i + row.count], s = sum + k.sum, thick = s / n.sum * area / side
                let worst = (row + [k]).map { e -> Double in let w = e.sum / s * side; return max(w / thick, thick / max(1e-9, w)) }.max() ?? 0
                if worst > best { break }
                row.append(k); sum = s; best = worst
            }
            let thick = CGFloat(sum / n.sum * area / side), tall = q.width >= q.height
            var at = tall ? q.minY : q.minX
            for k in row {
                let w = CGFloat(k.sum / sum * side), e = tall ? CGRect(x: q.minX, y: at, width: thick, height: w) : CGRect(x: at, y: q.minY, width: w, height: thick)
                at += w
                tile(g, k, z, e, deep, names)
            }
            if tall { q.origin.x += thick; q.size.width -= thick } else { q.origin.y += thick; q.size.height -= thick }
            i += row.count
        }
    }
    private func tile(_ g: CGContext, _ k: Branch, _ z: Double, _ e: CGRect, _ deep: Int, _ names: Bool) {
        let c = ChartArt.tone(tones[k.tone % 12], deep < 2 ? 1 : 1.15), paper = back?.a ?? 0 > 0 ? back! : RGBA.white, ink = ChartArt.dark(c) ? RGBA.white : RGBA(hex: "262626")!
        g.setFillColor(c.cg); g.fill(e)
        g.setStrokeColor(paper.cg); g.setLineWidth(deep == 0 ? 2.5 : 1); g.stroke(e)
        let w = Double(e.width) - 8
        if !k.kids.isEmpty {
            // Имя ветви — полоской сверху
            let head = deep == 0 && Double(e.height) > z * 3 && w > z * 2 ? z * 1.6 : 0
            if head > 0 { g.setFillColor(ChartArt.tone(c, 0.82).cg); g.fill(CGRect(x: e.minX + 1, y: e.minY + 1, width: e.width - 2, height: CGFloat(head))); text(cut(k.name, w, z), Double(e.minX) + 5, Double(e.minY) + head / 2 + 1, 0, z, ink, bold: true, on: g) }
            tiles(g, k, z, CGRect(x: e.minX + 1, y: e.minY + 1 + CGFloat(head), width: max(0, e.width - 2), height: max(0, e.height - 2 - CGFloat(head))), deep + 1, names)
            return
        }
        guard names, w > z * 1.4, Double(e.height) > z * 1.4 else { return }
        text(cut(k.name, w, z), Double(e.minX) + 5, Double(e.minY) + z * 0.9, 0, z, ink, on: g)
        if Double(e.height) > z * 3 { let q = value(k.sum, extra?.rows.first?.code ?? ""); if wide(q, z * 0.9) < w { text(q, Double(e.minX) + 5, Double(e.minY) + z * 2.1, 0, z * 0.9, RGBA(r: ink.r, g: ink.g, b: ink.b, a: 0.8), on: g) } }
    }
    private func drawSun(_ g: CGContext, _ x: ChartX, _ z: Double, _ l: Double, _ t: Double, _ r: Double, _ b: Double) {
        let root = tree(x), rings = max(1, x.levels.count), R = min(r - l, b - t) / 2 - 2, hole = R * (rings == 1 ? 0.35 : 0.2), thick = (R - hole) / Double(rings), c = CGPoint(x: (l + r) / 2, y: (t + b) / 2), names = x.rows[0].labels
        guard R > 10, root.sum > 0 else { return }
        func ring(_ n: Branch, _ deep: Int, _ from: Double, _ to: Double) {
            var a = from
            for k in n.kids {
                let e = a + (to - from) * k.sum / n.sum, r1 = hole + thick * Double(deep), r2 = r1 + thick, q = ChartArt.tone(tones[k.tone % 12], 1 + Double(deep) * 0.14)
                g.beginPath(); g.addArc(center: c, radius: CGFloat(r2), startAngle: CGFloat(a), endAngle: CGFloat(e), clockwise: false); g.addArc(center: c, radius: CGFloat(r1), startAngle: CGFloat(e), endAngle: CGFloat(a), clockwise: true); g.closePath()
                g.setFillColor(q.cg); g.setStrokeColor(RGBA.white.cg); g.setLineWidth(1.2); g.drawPath(using: .fillStroke)
                if names, (e - a) * (r1 + r2) / 2 > z * 1.15 {
                    // Надпись вдоль луча, слева — перевёрнута, чтобы читалась
                    let m = (a + e) / 2, d = (r1 + r2) / 2, left = cos(m) < 0
                    text(cut(k.name, thick - 6, z), Double(c.x) + cos(m) * d, Double(c.y) + sin(m) * d, 0.5, z, ChartArt.dark(q) ? .white : RGBA(hex: "262626"), turn: left ? m + .pi : m, on: g)
                }
                ring(k, deep + 1, a, e)
                a = e
            }
        }
        ring(root, 0, -.pi / 2, 1.5 * .pi)
    }

    // MARK: Статистика

    /// Границы интервалов, как их выбирает Excel
    static func bins(_ v: [Double], _ x: ChartX) -> [(lo: Double, hi: Double, n: Int)] {
        guard let lo = v.min(), let hi = v.max() else { return [] }
        let n = Double(v.count), mean = v.reduce(0, +) / n, sd = v.count > 1 ? (v.reduce(0) { $0 + ($1 - mean) * ($1 - mean) } / (n - 1)).squareRoot() : 0
        var w = x.step ?? (x.bins.map { (hi - lo) / Double($0) } ?? (sd > 0 ? 3.5 * sd / pow(n, 1.0 / 3) : 5))
        if x.step == nil, x.bins == nil, w > 0 { let m = pow(10, floor(log10(w)) - 1); w = (w / m).rounded() * m }
        if w <= 0 { w = 5 }
        let k = min(400, max(1, Int(((hi - lo) / w - 1e-9).rounded(.up))))
        var out = (0..<k).map { (lo: lo + w * Double($0), hi: lo + w * Double($0 + 1), n: 0) }
        for q in v { out[min(k - 1, max(0, Int(((q - lo) / w - 1e-9).rounded(.up)) - 1))].n += 1 }
        return out
    }
    private func columns(_ g: CGContext, _ f: Field, _ v: [Double], _ s: Row, _ z: Double, _ show: (Double) -> String) {
        for (i, q) in v.enumerated() {
            let y = f.y(q), zero = f.y(max(0, f.lo)), e = ChartArt.box(f.l + f.slot * Double(i), min(y, zero), f.slot, abs(zero - y))
            g.setFillColor((s.points[i] ?? s.color).cg); g.fill(e); g.setStrokeColor(RGBA.white.cg); g.setLineWidth(1); g.stroke(e)
            if s.labels, wide(show(q), z) < f.slot * 1.3, q != 0 { text(show(q), f.x(i), y - z * 0.75, 0.5, z, on: g) }
        }
    }
    private func drawBins(_ g: CGContext, _ x: ChartX, _ z: Double, _ l: Double, _ t: Double, _ r: Double, _ b: Double) {
        let s = x.rows[0], q = ChartArt.bins(s.vals.compactMap { $0 }, x)
        let names = q.enumerated().map { (i, e) in (i == 0 ? "[" : "(") + value(e.lo, s.code) + "; " + value(e.hi, s.code) + "]" }
        guard let f = field(g, z, l, t, r, b, 0, Double(q.map { $0.n }.max() ?? 1), names, "0") else { return }
        columns(g, f, q.map { Double($0.n) }, s, z) { String(Int($0)) }
    }
    private func drawPareto(_ g: CGContext, _ x: ChartX, _ z: Double, _ l: Double, _ t: Double, _ r: Double, _ b: Double) {
        let s = x.rows[0]
        var sums: [String: Double] = [:]
        for (i, v) in s.vals.enumerated() { if let q = v { sums[label(x, i), default: 0] += q } }
        let q = sums.sorted { $0.value == $1.value ? $0.key < $1.key : $0.value > $1.value }, all = q.reduce(0) { $0 + $1.value }
        guard all > 0, let f = field(g, z, l, t, r, b, 0, q.first?.value ?? 1, q.map { $0.key }, s.code, right: true) else { return }
        columns(g, f, q.map { $0.value }, s, z) { value($0, s.code) }
        var now = 0.0, p: [CGPoint] = []
        for (i, e) in q.enumerated() { now += e.value; p.append(CGPoint(x: f.x(i), y: f.b - now / all * (f.b - f.t))) }
        for k in 0...5 { text(String(k * 20) + "%", f.r + z * 0.45, f.b - Double(k) / 5 * (f.b - f.t), 0, z, on: g) }
        g.setStrokeColor(tones[1].cg); g.setLineWidth(2.5); g.setLineJoin(.round); g.setLineCap(.round); g.addLines(between: p); g.strokePath()
        g.setFillColor(tones[1].cg); if p.count < 40 { for e in p { g.fillEllipse(in: CGRect(x: e.x - 3, y: e.y - 3, width: 6, height: 6)) } }
    }
    /// Ящик от четверти до трёх четвертей, черта посередине, усы и выбросы
    private func drawBox(_ g: CGContext, _ x: ChartX, _ z: Double, _ l: Double, _ t: Double, _ r: Double, _ b: Double) {
        let all = x.rows.flatMap { $0.vals.compactMap { $0 } }, names = x.levels.last ?? []
        var cats: [String] = []
        var at: [String: Int] = [:]
        for q in names where at[q] == nil { at[q] = cats.count; cats.append(q) }
        if cats.isEmpty { cats = [""] }
        guard let lo = all.min(), let hi = all.max(), let f = field(g, z, l, t, r, b, lo > 0 && (hi - lo) / hi > 0.5 ? 0 : lo - (hi - lo) * 0.05, hi, cats, x.rows[0].code) else { return }
        let m = Double(x.rows.count), w = min(60, f.slot * 0.7 / m)
        for (k, s) in x.rows.enumerated() {
            var sets = [[Double]](repeating: [], count: cats.count)
            for (i, v) in s.vals.enumerated() { if let q = v { sets[names.isEmpty ? 0 : at[i < names.count ? names[i] : ""] ?? 0].append(q) } }
            for (i, raw) in sets.enumerated() where !raw.isEmpty {
                let v = raw.sorted(), n = v.count, cx = f.x(i) + (Double(k) - (m - 1) / 2) * w * 1.15
                func part(_ p: Double) -> Double { let q = min(Double(n), max(1, p * Double(n + 1))), a = Int(q), u = q - Double(a); return v[a - 1] + (a < n ? (v[a] - v[a - 1]) * u : 0) }
                let q1 = part(0.25), mid = part(0.5), q3 = part(0.75), reach = 1.5 * (q3 - q1), low = v.first { $0 >= q1 - reach } ?? q1, top = v.last { $0 <= q3 + reach } ?? q3
                let dark = ChartArt.tone(s.color, 0.65)
                line(g, cx, f.y(low), cx, f.y(q1), dark, 1.3); line(g, cx, f.y(q3), cx, f.y(top), dark, 1.3)
                line(g, cx - w * 0.25, f.y(low), cx + w * 0.25, f.y(low), dark, 1.3); line(g, cx - w * 0.25, f.y(top), cx + w * 0.25, f.y(top), dark, 1.3)
                let e = ChartArt.box(cx - w / 2, f.y(q3), w, max(1, f.y(q1) - f.y(q3)))
                g.setFillColor(s.color.cg); g.fill(e); g.setStrokeColor(dark.cg); g.setLineWidth(1.2); g.stroke(e)
                line(g, cx - w / 2, f.y(mid), cx + w / 2, f.y(mid), dark, 1.8)
                let mean = f.y(v.reduce(0, +) / Double(n)), d = min(4, w * 0.12)
                line(g, cx - d, mean - d, cx + d, mean + d, dark, 1.4); line(g, cx - d, mean + d, cx + d, mean - d, dark, 1.4)
                g.setFillColor(s.color.cg)
                for o in v where o < low || o > top { g.fillEllipse(in: CGRect(x: cx - 2.5, y: f.y(o) - 2.5, width: 5, height: 5)) }
                if s.labels { text(value(mid, s.code), cx + w / 2 + z * 0.3, f.y(mid), 0, z, on: g) }
            }
        }
    }
}
