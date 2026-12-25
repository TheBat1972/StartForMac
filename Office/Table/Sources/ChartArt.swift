// Рисование диаграммы. Числа берутся из ячеек, вид — из файла. Единица — точка экрана при масштабе 100%, ось y вниз.
import AppKit

enum DrawInk {
    static func color(_ n: XNode?, _ s: Styles) -> RGBA? {
        guard let c = n?.elements.first(where: { $0.local.hasSuffix("Clr") }) else { return nil }
        var x: RGBA
        switch c.local {
        case "schemeClr": x = s.theme(c["val"] ?? "tx1")
        case "sysClr": x = RGBA(hex: c["lastClr"]) ?? .black
        default: guard let q = RGBA(hex: c["val"]) else { return nil }; x = q
        }
        for m in c.elements {
            let v = (m.dbl("val") ?? 100_000) / 100_000, k = x.hsl
            switch m.local {
            case "lumMod": x = RGBA(h: k.h, s: k.s, l: k.l * v, a: x.a)
            case "lumOff": x = RGBA(h: k.h, s: k.s, l: min(1, k.l + v), a: x.a)
            case "tint": x = RGBA(r: 1 - (1 - x.r) * v, g: 1 - (1 - x.g) * v, b: 1 - (1 - x.b) * v, a: x.a)
            case "shade": x = RGBA(r: x.r * v, g: x.g * v, b: x.b * v, a: x.a)
            case "alpha": x.a = v
            default: break
            }
        }
        return x
    }
    /// Заливка: nil — не задана, прозрачная — убрана нарочно
    static func fill(_ p: XNode?, _ s: Styles) -> RGBA? {
        if p?.first("noFill") != nil { return RGBA(r: 0, g: 0, b: 0, a: 0) }
        if let c = color(p?.first("solidFill"), s) { return c }
        if let g = p?.first("gradFill")?.first("gsLst")?.elements { return color(g.first, s) }
        if let q = p?.first("pattFill") { return color(q.first("fgClr"), s) }
        return nil
    }
}

struct ChartArt {
    struct Row { var name = "", cats: [String] = [], xs: [Double?] = [], vals: [Double?] = [], color = RGBA.black, points: [Int: RGBA] = [:], code = "General", line = 2.25, dots = 0.0, labels = false, share = false, smooth = false, sizes: [Double?] = [], ball = false, dash = false, id = 0, texts: [Int: String] = [:], mute: Set<Int> = [], moved: [Int: CGPoint] = [:] }
    struct Plot { var kind = "", group = "standard", flat = false, gap = 1.5, lap = 0.0, hole = 0.0, turn = 0.0, axis = 0, list: [Row] = [], solid = false, wire = false, filled = false, split: Int? = nil, second = 0.75, zoom = 1.0, up: RGBA? = nil, down: RGBA? = nil, bars = false }
    var plots: [Plot] = [], title = "", titleSize = 18.0, legend = "", back: RGBA? = nil, rim: RGBA? = nil, ink = RGBA(hex: "595959")!, size = 12.0, font = "Calibri"
    var grid = true, xGrid = false, xTitle = "", yTitle = "", bare = [false, false], codes = ["", ""], lows: [Double?] = [nil, nil], highs: [Double?] = [nil, nil], steps: [Double?] = [nil, nil], units = ["", ""], xLow: Double? = nil, xHigh: Double? = nil, xStep: Double? = nil, wide2 = "", catBare = false, upside = false, good = true
    var depth = 1.0                                    // толщина объёмных: 1 — бруски квадратные в основании
    let spots = ChartSpots()
    var looks: [String: TextLook] = [:], gone: Set<Int> = [], titleAt: ChartPlace? = nil, legendAt: ChartPlace? = nil, plotAt: ChartPlace? = nil, ground: RGBA? = nil
    var groups: [[String]] = []                        // крупные уровни подписей, от самого крупного
    var extra: ChartX? = nil, tones: [RGBA] = []       // диаграмма нового образца
    private static let px = 4.0 / 3

    init(_ t: XNode, _ feed: ChartFeed) {
        if ChartX.own(t) { readX(t, feed); return }
        let st = feed.book.styles, chart = t.first("chart"), area = chart?.first("plotArea")
        font = st.minor
        func words(_ n: XNode?) -> String { var s = ""; n?.first("tx")?.walk { if $0.local == "t" { s += $0.innerText } }; return s }
        title = words(chart?.first("title"))
        titleSize = min(40, ((chart?.first("title")?.descend("rPr") ?? chart?.first("title")?.descend("defRPr"))?.dbl("sz") ?? 1400) / 100 * ChartArt.px)
        depth = min(5, max(0.1, (chart?.at("view3D/depthPercent")?.dbl("val") ?? 100) / 100))
        legend = chart?.first("legend").map { $0.first("legendPos")?["val"] ?? "r" } ?? ""
        back = DrawInk.fill(t.first("spPr"), st) ?? .white
        rim = DrawInk.fill(t.first("spPr")?.first("ln"), st) ?? (t.first("spPr")?.first("ln") == nil ? RGBA(hex: "D9D9D9") : nil)
        let axes = area?.elements.filter { $0.local.hasSuffix("Ax") } ?? [], look = axes.first { $0.first("txPr") != nil }?.first("txPr")?.descend("defRPr") ?? t.first("txPr")?.descend("defRPr")
        ink = DrawInk.color(look?.first("solidFill"), st) ?? ink
        size = (look?.dbl("sz") ?? 1000) / 100 * ChartArt.px
        let all = ChartSpec.plotsOf(t)
        good = !all.isEmpty && all.allSatisfy { ChartSpec.plots.contains($0.local) }
        // Оси значений: первая слева, вторая справа
        var vals: [String] = []
        func own(_ p: XNode) -> XNode? { let ids = p.all("axId").compactMap { $0["val"] }; return axes.last { $0.local == "valAx" && ids.contains($0.first("axId")?["val"] ?? "") } }
        var n = 0
        for p in all {
            var q = Plot()
            q.kind = p.local.replacingOccurrences(of: "3D", with: "").replacingOccurrences(of: "Chart", with: "")
            q.solid = p.local.contains("3D"); q.wire = p.first("wireframe")?.flag("val") == true
            q.filled = p.first("radarStyle")?["val"] == "filled"; if q.kind == "ofPie" { q.wire = p.first("ofPieType")?["val"] == "bar"; q.second = (p.first("secondPieSize")?.dbl("val") ?? 75) / 100; if p.first("splitType")?["val"] == "pos" { q.split = p.first("splitPos")?.int("val") } }
            q.zoom = (p.first("bubbleScale")?.dbl("val") ?? 100) / 100
            if let u = p.first("upDownBars") { q.bars = true; q.up = DrawInk.fill(u.at("upBars/spPr"), st); q.down = DrawInk.fill(u.at("downBars/spPr"), st) }
            q.group = p.first("grouping")?["val"] ?? "standard"; q.flat = p.first("barDir")?["val"] == "bar"
            q.gap = (p.first("gapWidth")?.dbl("val") ?? 150) / 100; q.lap = (p.first("overlap")?.dbl("val") ?? 0) / 100
            q.hole = q.kind == "doughnut" ? (p.first("holeSize")?.dbl("val") ?? 50) / 100 : 0; q.turn = p.first("firstSliceAng")?.dbl("val") ?? 0
            if let a = own(p), let id = a.first("axId")?["val"] {
                if !vals.contains(id) {
                    vals.append(id)
                    if vals.count <= 2 {
                        let i = vals.count - 1
                        bare[i] = a.first("delete")?.flag("val") == true
                        if let f = a.first("numFmt"), f.flag("sourceLinked") == false { codes[i] = f["formatCode"] ?? "" }
                        lows[i] = a.at("scaling/min")?.dbl("val"); highs[i] = a.at("scaling/max")?.dbl("val"); steps[i] = a.first("majorUnit")?.dbl("val")
                        units[i] = a.at("dispUnits/builtInUnit")?["val"] ?? ""
                        if i == 0 { grid = a.first("majorGridlines") != nil; yTitle = words(a.first("title")) } else { wide2 = words(a.first("title")) }
                    }
                }
                q.axis = min(1, vals.firstIndex(of: id) ?? 0)
            }
            let round = ChartSpec.isRound(p.local), line = p.local == "lineChart" || q.kind == "scatter" || q.kind == "stock" || (q.kind == "radar" && !q.filled)
            for s in p.all("ser") {
                var r = Row()
                r.name = feed.name(s)
                let v = s.first("val") ?? s.first("yVal"), c = s.first("cat") ?? s.first("xVal")
                r.vals = feed.nums(v); r.code = v?.descend("f").flatMap { feed.code($0.innerText) } ?? v?.descend("formatCode")?.innerText ?? "General"
                if q.kind == "bubble" { r.sizes = feed.nums(s.first("bubbleSize")); r.ball = s.first("bubble3D")?.flag("val") == true }
                r.dash = s.at("marker/symbol")?["val"] == "dash"
                if q.kind == "scatter" || q.kind == "bubble" { r.xs = feed.nums(c) } else if let f = c?.first("multiLvlStrRef")?.first("f")?.innerText, case let lv = feed.levels(f), lv.count > 1 {
                    // Пустая подпись крупного уровня повторяет верхнюю
                    let up = lv.dropLast().map { l -> [String] in var last = ""; return l.map { if !$0.isEmpty { last = $0 }; return last } }
                    let leaf = lv[lv.count - 1]
                    if q.flat || round || q.kind == "radar" { r.cats = leaf.indices.map { i in (up.map { i < $0.count ? $0[i] : "" } + [leaf[i]]).filter { !$0.isEmpty }.joined(separator: " · ") } } else { r.cats = leaf; groups = Array(up) }
                } else { r.cats = feed.words(c) }
                let own = st.theme("accent\(n % 6 + 1)"), look = s.first("spPr"), dot = DrawInk.fill(s.first("marker")?.first("spPr"), st)
                r.color = (line ? DrawInk.fill(look?.first("ln"), st) ?? DrawInk.fill(look, st) : DrawInk.fill(look, st)) ?? own
                r.line = (look?.first("ln")?.dbl("w") ?? 28575) / 12700 * ChartArt.px
                if line, r.color.a == 0 { r.line = 0; r.color = dot ?? own }
                let shape = s.at("marker/symbol")?["val"] ?? (q.kind == "scatter" || p.first("marker")?.flag("val") == true || (q.kind == "radar" && p.first("radarStyle")?["val"] == "marker") ? "auto" : "none")
                r.dots = shape == "none" ? 0 : (s.at("marker/size")?.dbl("val") ?? 5) * ChartArt.px
                r.smooth = s.first("smooth")?.flag("val") == true
                for d in s.all("dPt") { if let i = d.first("idx")?.int("val"), let c = DrawInk.fill(d.first("spPr"), st) { r.points[i] = c } }
                if round { for i in r.vals.indices where r.points[i] == nil { r.points[i] = st.theme("accent\(i % 6 + 1)") } }
                let l = s.first("dLbls") ?? p.first("dLbls")
                r.id = n; looks["labels\(n)"] = ChartArt.readLabels(l, &r, st)
                r.share = l?.first("showPercent")?.flag("val") == true; r.labels = r.share || l?.first("showVal")?.flag("val") == true
                q.list.append(r); n += 1
            }
            plots.append(q)
        }
        readParts(t, st)
        ground = DrawInk.fill(area?.first("spPr"), st)
        // Заголовок без своего текста — это имя единственного ряда
        if title.isEmpty, chart?.first("title") != nil, n == 1 { title = plots.first?.list.first?.name ?? "" }
        if let c = axes.first(where: { $0.local == "catAx" || $0.local == "dateAx" }) ?? (plots.first?.kind == "scatter" || plots.first?.kind == "bubble" ? axes.first : nil) {
            xTitle = words(c.first("title")); catBare = c.first("delete")?.flag("val") == true
            upside = c.at("scaling/orientation")?["val"] == "maxMin"
            xLow = c.at("scaling/min")?.dbl("val"); xHigh = c.at("scaling/max")?.dbl("val"); xStep = c.first("majorUnit")?.dbl("val"); xGrid = c.first("majorGridlines") != nil
        }
    }

    // MARK: Рисование

    struct Note { let s: String, x: Double, y: Double, c: RGBA, row: Row, i: Int }

    func face(_ z: Double, _ bold: Bool = false) -> NSFont { Fonts.font(font, z, bold: bold, italic: false) }
    func wide(_ s: String, _ z: Double) -> Double { Double((s as NSString).size(withAttributes: [.font: face(z)]).width) }
    /// k — где у точки край надписи: 0 — слева, 0,5 — середина, 1 — справа
    func text(_ s: String, _ x: Double, _ y: Double, _ k: Double, _ z: Double, _ c: RGBA? = nil, bold: Bool = false, turn: Double = 0, part: ChartPart? = nil, on g: CGContext) {
        let l = part.flatMap { looks[$0.key] }
        let a = NSAttributedString(string: s, attributes: [.font: face(z, bold || l?.bold == true), .foregroundColor: (l?.color ?? c ?? ink).ns]), q = a.size()
        if let p = part {
            let m = CGAffineTransform(translationX: CGFloat(x), y: CGFloat(y)).rotated(by: CGFloat(turn))
            spots.add(p, CGRect(x: -Double(q.width) * k, y: -Double(q.height) / 2, width: Double(q.width), height: Double(q.height)).applying(m), nil, s)
        }
        g.saveGState()
        g.translateBy(x: CGFloat(x), y: CGFloat(y)); g.rotate(by: CGFloat(turn))
        a.draw(at: NSPoint(x: -Double(q.width) * k, y: -Double(q.height) / 2))
        g.restoreGState()
    }
    func cut(_ s: String, _ room: Double, _ z: Double) -> String {
        if wide(s, z) <= room { return s }
        var t = s
        while t.count > 1, wide(t + "…", z) > room { t.removeLast(max(1, t.count / 12)) }
        return t + "…"
    }
    static func dark(_ c: RGBA) -> Bool { let l: Double = 0.3 * c.r + 0.59 * c.g + 0.11 * c.b; return l < 0.62 }
    static func box(_ x: Double, _ y: Double, _ w: Double, _ h: Double) -> CGRect { CGRect(x: x, y: y, width: max(0, w), height: max(0, h)) }
    /// Ровные деления шкалы
    static func scale(_ lo0: Double, _ hi0: Double, _ low: Double?, _ high: Double?, _ unit: Double?, _ count: Double) -> (lo: Double, hi: Double, step: Double) {
        var lo = lo0, hi = hi0
        if hi <= lo { hi = lo + 1 }
        let raw = ((high ?? hi) - (low ?? lo)) / max(2, count)
        guard raw > 0, raw.isFinite else { return (0, 1, 0.2) }
        let mag = pow(10, floor(log10(raw)))
        let step = unit.flatMap { $0 > 0 && raw / $0 < 40 ? $0 : nil } ?? ([1.0, 2, 5, 10].first { $0 * mag >= raw - mag * 1e-9 } ?? 10) * mag
        hi = high ?? (hi / step - 1e-9).rounded(.up) * step
        lo = low ?? (lo / step + 1e-9).rounded(.down) * step
        // Столбик не должен упираться в потолок
        if high == nil, hi0 > 0, hi - hi0 < step * 0.05 { hi += step }
        return (lo, max(hi, lo + step), step)
    }
    func value(_ v: Double, _ code: String) -> String {
        if code.isEmpty || code == "General" { return NumFmt.general(v, 10) }
        return NumFmt.of(code).show(.num(v)).text.trimmingCharacters(in: .whitespaces)
    }

    func draw(_ g: CGContext, _ W: Double, _ H: Double) {
        spots.list = []; spots.W = W; spots.H = H
        if let b = back, b.a > 0 { g.setFillColor(b.cg); g.fill(ChartArt.box(0, 0, W, H)) }
        if let r = rim, r.a > 0 { g.setStrokeColor(r.cg); g.setLineWidth(1); g.stroke(ChartArt.box(0.5, 0.5, W - 1, H - 1)) }
        guard W > 40, H > 40 else { return }
        var l = 12.0, t = 10.0, r = W - 14, b = H - 10
        let z = min(size, H / 9)
        if !title.isEmpty {
            let q = min(titleSize, H / 6), s = cut(title, W - 24, q)
            if let p = titleAt { text(s, p.x * W, p.y * H + Double(face(q).ascender - face(q).descender) / 2, 0, q, part: .title, on: g) } else { text(s, W / 2, t + q * 0.65, 0.5, q, part: .title, on: g) }
            t += q * 1.55
        }
        if good, let x = extra { drawX(g, x, z, l, t, r, b); return }
        guard good, let first = plots.first, !first.list.isEmpty else { text(T(good ? "В диаграмме нет данных" : "Такой вид диаграммы пока не показывается, в файле он сохранится"), W / 2, H / 2, 0.5, min(13, W / 28), RGBA(hex: "8A8A8A"), on: g); return }
        let round = ["pie", "doughnut", "ofPie"].contains(first.kind)
        if !legend.isEmpty { drawLegend(g, z, round, &l, &t, &r, &b) }
        if let p = plotAt, let w = p.w, let h = p.h {
            let q = CGRect(x: p.x * W, y: p.y * H, width: w * W, height: h * H)
            spots.add(.plot, q)
            // Внутренняя область — без подписей осей: её учитывает сама разметка осей
            if !p.inner || round || ["radar", "surface"].contains(first.kind) { l = Double(q.minX); t = Double(q.minY); r = Double(q.maxX); b = Double(q.maxY) }
        } else { spots.add(.plot, ChartArt.box(l, t, r - l, b - t)) }
        switch first.kind {
        case "ofPie": drawTwin(g, first, z, l, t, r, b)
        case "pie" where first.solid: drawCake(g, first, z, l, t, r, b)
        case "pie", "doughnut": drawRound(g, first, z, l, t, r, b)
        case "radar": drawRadar(g, z, l, t, r, b)
        case "surface": drawSurface(g, first, z, l, t, r, b)
        default: drawAxes(g, z, l, t, r, b)
        }
    }

    private func drawLegend(_ g: CGContext, _ z: Double, _ round: Bool, _ l: inout Double, _ t: inout Double, _ r: inout Double, _ b: inout Double) {
        var names: [(s: String, c: RGBA)] = []
        if round { if let q = plots[0].list.first { for i in q.vals.indices { names.append((s: i < q.cats.count ? q.cats[i] : String(i + 1), c: q.points[i] ?? q.color)) } } } else if plots[0].kind == "surface" { let a = heights(plots[0], 6); names = bands(a).map { (s: $0.name, c: $0.color) }.reversed() } else { for p in plots { for q in p.list { names.append((s: q.name, c: q.color)) } } }
        legendBox(g, z, names, &l, &t, &r, &b)
    }
    func legendBox(_ g: CGContext, _ z0: Double, _ all: [(s: String, c: RGBA)], _ l: inout Double, _ t: inout Double, _ r: inout Double, _ b: inout Double) {
        let names = all.enumerated().filter { !$0.element.s.isEmpty && !gone.contains($0.offset) }.map { (s: $0.element.s, c: $0.element.c, i: $0.offset) }
        guard !names.isEmpty else { return }
        let z = looks["legend"]?.size.map { min($0, spots.H / 6) } ?? z0
        func mark(_ c: RGBA, _ x: Double, _ y: Double, _ z: Double) { let k = z * 0.72; g.setFillColor(c.cg); g.addPath(CGPath(roundedRect: ChartArt.box(x, y - k / 2, k, k), cornerWidth: 1.5, cornerHeight: 1.5, transform: nil)); g.fillPath() }
        /// Столбиком: если строк много, они встают теснее и мельче, чтобы поместились все
        func column(_ x: Double, _ y0: Double, _ w: Double, _ h: Double) {
            let hh = min(z * 1.6, h / Double(names.count)), q = max(min(z, 6.5), min(z, hh / 1.12)), n = min(names.count, max(1, Int(h / (q * 1.05))))
            let step = min(hh, h / Double(n)) < q * 1.05 ? q * 1.05 : hh
            var y = y0 + h / 2 - step * Double(n - 1) / 2
            for e in names.prefix(n) { mark(e.c, x, y, q); text(cut(e.s, w - q * 1.25, q), x + q * 1.17, y, 0, q, part: .entry(e.i), on: g); y += step }
        }
        /// Строками: слова идут одно за другим
        func rows(_ x0: Double, _ y0: Double, _ w: Double, _ most: Int, _ put: Bool) -> (n: Int, wide: Double) {
            var lines: [[(s: String, w: Double, c: RGBA, i: Int)]] = [[]], at = 0.0
            for n in names {
                let s = cut(n.s, w * 0.6, z), k = wide(s, z) + z * 2.32
                if at + k > w, at > 0 { if lines.count == most { break }; lines.append([]); at = 0 }
                lines[lines.count - 1].append((s: s, w: k, c: n.c, i: n.i)); at += k
            }
            var y = y0 + z * 0.775
            if put { for q in lines {
                var x = x0 + w / 2 - q.reduce(0) { $0 + $1.w } / 2 + z * 0.4
                for n in q { mark(n.c, x, y, z); text(n.s, x + z * 1.12, y, 0, z, part: .entry(n.i), on: g); x += n.w }
                y += z * 1.55
            } }
            return (n: lines.count, wide: lines.map { $0.reduce(0) { $0 + $1.w } }.max() ?? 0)
        }
        let lying = legend == "t" || legend == "b", hh = z * 1.55
        let need = (names.map { wide($0.s, z) }.max() ?? 0) + z * 1.32
        // Место, которое легенда занимает сама, если её не двигали
        var own: CGRect
        if lying {
            let q = rows(l, 0, r - l, 3, false), h = hh * Double(q.n)
            own = ChartArt.box((l + r) / 2 - q.wide / 2, legend == "t" ? t : b - h, q.wide, h)
        } else {
            let w = min((r - l) * 0.36, need), h = min(b - t, z * 1.6 * Double(names.count))
            own = ChartArt.box(legend == "l" ? l : r - w, (t + b) / 2 - h / 2, w, h)
        }
        if let p = legendAt {
            own = CGRect(x: p.x * spots.W, y: p.y * spots.H, width: (p.w ?? Double(own.width) / spots.W) * spots.W, height: (p.h ?? Double(own.height) / spots.H) * spots.H)
        }
        spots.add(.legend, own)
        let w = Double(own.width), h = Double(own.height), x = Double(own.minX), y = Double(own.minY)
        if legendAt == nil ? lying : (w > need * 1.9 && h < z * 1.6 * Double(names.count)) {
            let n = rows(x, y, w + 1, 99, false).n
            _ = rows(x, legendAt == nil ? y : y + max(0, h - hh * Double(n)) / 2, w + 1, max(1, Int((h + 1) / hh)), true)
        } else { column(x, y, w, h) }
        if legend == "t" { t += hh * Double(rows(l, 0, r - l, 3, false).n) + 4 } else if legend == "b" { b -= hh * Double(rows(l, 0, r - l, 3, false).n) + 4 } else {
            let k = min((r - l) * 0.36, need)
            if legend == "l" { l += k + z } else { r -= k + z }
        }
    }

    func drawRound(_ g: CGContext, _ p: Plot, _ z: Double, _ l: Double, _ t: Double, _ r: Double, _ b: Double) {
        let R0 = min(r - l, b - t) / 2 - 2, c = CGPoint(x: (l + r) / 2, y: (t + b) / 2)
        guard R0 > 6 else { return }
        let rings = p.kind == "doughnut" ? p.list : Array(p.list.prefix(1)), inner = R0 * p.hole, thick = (R0 - inner) / Double(max(1, rings.count))
        for (k, s) in rings.enumerated() {
            let v = s.vals.map { max(0, $0 ?? 0) }, sum = v.reduce(0, +)
            guard sum > 0 else { continue }
            let small = inner + thick * Double(k), big = small + thick
            var a = -Double.pi / 2 + p.turn * .pi / 180
            for (i, x) in v.enumerated() where x > 0 {
                let e = a + x / sum * 2 * .pi, q = s.points[i] ?? s.color
                g.beginPath()
                if small > 0 { g.addArc(center: c, radius: CGFloat(big), startAngle: CGFloat(a), endAngle: CGFloat(e), clockwise: false); g.addArc(center: c, radius: CGFloat(small), startAngle: CGFloat(e), endAngle: CGFloat(a), clockwise: true) } else { g.move(to: c); g.addArc(center: c, radius: CGFloat(big), startAngle: CGFloat(a), endAngle: CGFloat(e), clockwise: false) }
                g.closePath()
                if let f = g.path { spots.add(.point(s.id, i), f.boundingBoxOfPath, f) }
                g.setFillColor(q.cg); g.setStrokeColor((back?.a ?? 0) > 0 ? back!.cg : RGBA.white.cg); g.setLineWidth(v.count > 1 ? 1.5 : 0)
                g.drawPath(using: v.count > 1 ? .fillStroke : .fill)
                if s.labels {
                    let m = (a + e) / 2, d = small > 0 ? (small + big) / 2 : big * 0.68, w = s.share ? String(Int((x / sum * 100).rounded())) + "%" : value(x, s.code)
                    // На тонкой дольке подпись не читается
                    if (e - a) * d > z * 1.1 { caption(w, s, i, Double(c.x) + cos(m) * d, Double(c.y) + sin(m) * d, 0.5, z, ChartArt.dark(q) ? .white : RGBA(hex: "262626"), on: g) }
                }
                a = e
            }
        }
    }

    private func drawAxes(_ g: CGContext, _ z: Double, _ l0: Double, _ t0: Double, _ r0: Double, _ b0: Double) {
        var l = l0, t = t0, r = r0, b = b0
        let flat = plots.contains { $0.flat }, dotsOnly = plots[0].kind == "scatter" || plots[0].kind == "bubble", solid = plots.contains { $0.solid }, lanes = plots.count == 1 && solid && plots[0].group == "standard" ? max(1, plots[0].list.count) : 1
        let n = plots.flatMap { $0.list.map { max($0.vals.count, $0.cats.count) } }.max() ?? 0
        guard n > 0 else { return }
        let named = plots.flatMap { $0.list }.first { $0.cats.contains { !$0.isEmpty } }?.cats ?? []
        let cats = (0..<n).map { $0 < named.count ? named[$0] : (named.isEmpty ? String($0 + 1) : "") }
        // Размах по каждой оси
        var span = [(lo: 0.0, hi: 0.0), (lo: 0.0, hi: 0.0)], xs = (lo: Double.infinity, hi: -Double.infinity), full = [false, false], used = [false, false], code = codes
        for p in plots {
            let a = p.axis
            used[a] = true
            if code[a].isEmpty, let c = p.list.first?.code { code[a] = c }
            if p.group == "percentStacked" { span[a].hi = 1; full[a] = true; continue }
            if p.group == "stacked" {
                for i in 0..<n {
                    var up = 0.0, down = 0.0
                    for s in p.list where i < s.vals.count { let v = s.vals[i] ?? 0; if v > 0 { up += v } else { down += v } }
                    span[a].hi = max(span[a].hi, up); span[a].lo = min(span[a].lo, down)
                }
                continue
            }
            for s in p.list { for v in s.vals { if let x = v { span[a].hi = max(span[a].hi, x); span[a].lo = min(span[a].lo, x) } } }
            if dotsOnly { for s in p.list { for i in s.vals.indices where s.vals[i] != nil { let x = i < s.xs.count ? s.xs[i] ?? Double(i + 1) : Double(i + 1); xs.lo = min(xs.lo, x); xs.hi = max(xs.hi, x) } } }
        }
        // Линии и точки с близкими значениями не прижимаются к верху: шкала начинается не с нуля
        for a in 0...1 where used[a] && !full[a] && !plots.contains(where: { $0.axis == a && ($0.kind == "bar" || $0.kind == "area") }) {
            let v = plots.filter { $0.axis == a }.flatMap { $0.list.flatMap { $0.vals.compactMap { $0 } } }
            if let lo = v.min(), let hi = v.max(), lo > 0, hi > lo, (hi - lo) / hi < 0.1667 { span[a].lo = lo - (hi - lo) * 0.2 }
        }
        // Пузырькам у края нужно место
        if plots[0].kind == "bubble", xs.hi >= xs.lo {
            let d = max(1e-9, xs.hi - xs.lo) * 0.08, v = plots[0].list.flatMap { $0.vals.compactMap { $0 } }
            xs.lo -= d; xs.hi += d
            if let lo = v.min(), let hi = v.max() { let k = max(1e-9, hi - lo) * 0.08; span[0].hi = hi + k; if lo - k < 0 || span[0].lo > 0 { span[0].lo = lo - k } }
        }
        let room = (flat ? r - l : b - t) / (z * (flat ? 7 : 3.2)), count = min(8, max(2, room))
        var ax: [(lo: Double, hi: Double, step: Double)] = []
        for a in 0...1 { if full[a] { ax.append((lo: 0, hi: 1, step: 0.2)) } else { ax.append(ChartArt.scale(span[a].lo, span[a].hi, lows[a], highs[a], steps[a], count)) } }
        let factor = units.map { u in AxisLook.units.first { $0.id == u }?.k ?? 1 }, brief = units.map { u in T(AxisLook.units.first { $0.id == u }?.short ?? "") }
        func ticks(_ a: (lo: Double, hi: Double, step: Double)) -> [Double] { var q: [Double] = [], v = (a.lo / a.step - 1e-9).rounded(.up) * a.step; while v <= a.hi + a.step * 0.001, q.count < 60 { q.append(abs(v) < a.step * 1e-9 ? 0 : v); v += a.step }; return q }
        func mark(_ v: Double, _ a: Int) -> String { full[a] ? String(Int((v * 100).rounded())) + "%" : value(v / factor[a], code[a]) }
        var xa: (lo: Double, hi: Double, step: Double) = (lo: 0, hi: 1, step: 1)
        if dotsOnly, xs.hi >= xs.lo {
            let far = xs.lo > 0 && (xs.hi - xs.lo) / max(xs.hi, 1e-9) < 0.1667
            xa = ChartArt.scale(far ? xs.lo : min(0, xs.lo), xs.hi, xLow, xHigh, xStep, min(8, max(2, (r - l) / (z * 6))))
        }
        let xcode = plots[0].list.first?.xs.isEmpty == false ? "General" : ""

        // У полос ось значений снизу, а ось подписей слева
        let valTitle = yTitle.isEmpty ? brief[0] : (brief[0].isEmpty ? yTitle : yTitle + ", " + brief[0]), low = flat ? valTitle : xTitle, side = flat ? xTitle : valTitle, right = wide2.isEmpty ? brief[1] : (brief[1].isEmpty ? wide2 : wide2 + ", " + brief[1])
        if !low.isEmpty { text(cut(low, W2(l, r), z), (l + r) / 2, b - z * 0.6, 0.5, z, part: .axisTitle(flat ? 0 : 2), on: g); b -= z * 1.6 }
        if !side.isEmpty { text(cut(side, b - t, z), l + z * 0.6, (t + b) / 2, 0.5, z, turn: -.pi / 2, part: .axisTitle(flat ? 2 : 0), on: g); l += z * 1.6 }
        if used[1], !flat, !right.isEmpty { text(cut(right, b - t, z), r - z * 0.6, (t + b) / 2, 0.5, z, turn: -.pi / 2, part: .axisTitle(1), on: g); r -= z * 1.6 }
        // Слева ровно столько места, сколько нужно подписям
        let left = ticks(ax[0]).map { mark($0, 0) }
        if flat { if !catBare { l += min((r - l) * 0.4, (cats.prefix(400).map { wide($0, z) }.max() ?? 0) + z * 0.8) } } else if !bare[0] { l += (left.map { wide($0, z) }.max() ?? 0) + z * 0.6 }
        // Крайнее число снизу наполовину выступает за шкалу
        if flat, !bare[0], let q = left.last { r -= max(0, wide(q, z) / 2 - 8) }
        if used[1], !bare[1], !flat { r -= (ticks(ax[1]).map { wide(mark($0, 1), z) }.max() ?? 0) + z * 0.6 }
        t += z * 0.6
        var fixed = false
        if let p = plotAt, p.inner, let w = p.w, let h = p.h { fixed = true; l = p.x * spots.W; t = p.y * spots.H; r = l + w * spots.W; b = t + h * spots.H }
        // Глубина объёмной диаграммы: задняя стенка сдвинута вправо и вверх
        let side3 = min(r - l, b - t)
        var deep3 = 0.0
        if solid {
            if let p = plots.first(where: { $0.kind == "bar" }) {
                // Брусок квадратный: глубина идёт от его ширины
                let units = p.group == "clustered" ? Double(max(1, p.list.count)) : 1, bw = (flat ? b - t : r - l) / Double(n) / (units + p.gap)
                deep3 = bw * 0.7 * depth * Double(lanes)
            } else { deep3 = side3 * (lanes > 1 ? 0.07 * Double(lanes) : 0.07) * depth }
            deep3 = min(side3 * 0.45, max(4, deep3))
        }
        let dx = deep3, dy = deep3 * 0.55
        if lanes > 1 { r -= min((r - l) * 0.25, (plots[0].list.map { wide($0.name, z) }.max() ?? 0) + z * 0.6) }
        r -= dx; t += dy
        var lean = false, every = 1, deep = z * 1.7
        let tag = flat || dotsOnly ? cats : cats.map { cut($0, (b - t) * 0.5, z) }, slot0 = (r - l) / Double(n)
        if !flat, !dotsOnly, !catBare {
            let most = tag.prefix(400).map { wide($0, z) }.max() ?? 0
            if most > slot0 * 0.95 {
                if slot0 > z * 1.25, most > slot0 * 1.6 || n < 12 { lean = true; deep = min((b - t) * 0.42, most * 0.71 + z * 1.2) } else { every = max(1, Int(((most + z * 0.8) / slot0).rounded(.up))) }
            }
        }
        if !fixed, flat ? !bare[0] : !catBare { b -= deep }
        let shelf = fixed ? spots.H : b0
        if !fixed, !groups.isEmpty, !flat, !dotsOnly, !catBare { b -= z * 1.55 * Double(groups.count) }
        guard r - l > 12, b - t > 12 else { return }
        let w = r - l, h = b - t
        func along(_ v: Double, _ a: Int) -> Double { let k = (min(max(v, ax[a].lo), ax[a].hi) - ax[a].lo) / (ax[a].hi - ax[a].lo); return flat ? l + k * w : b - k * h }
        let hair = RGBA(r: ink.r, g: ink.g, b: ink.b, a: 0.18)
        func rule(_ x0: Double, _ y0: Double, _ x1: Double, _ y1: Double, _ c: RGBA) { g.setStrokeColor(c.cg); g.setLineWidth(0.8); g.strokeLineSegments(between: [CGPoint(x: x0, y: y0), CGPoint(x: x1, y: y1)]) }
        if let f = ground, f.a > 0, !solid { g.setFillColor(f.cg); g.fill(ChartArt.box(l, t, w, h)) }
        if solid {
            func wall(_ q: [(Double, Double)], _ a: Double) { g.setFillColor(RGBA(r: ink.r, g: ink.g, b: ink.b, a: a).cg); g.beginPath(); g.addLines(between: q.map { CGPoint(x: $0.0, y: $0.1) }); g.closePath(); g.fillPath() }
            wall([(l + dx, t - dy), (r + dx, t - dy), (r + dx, b - dy), (l + dx, b - dy)], 0.03); wall([(l, t), (l + dx, t - dy), (l + dx, b - dy), (l, b)], 0.07); wall([(l, b), (l + dx, b - dy), (r + dx, b - dy), (r, b)], 0.11)
        }
        for (i, v) in ticks(ax[0]).enumerated() {
            let q = along(v, 0)
            if solid {
                if grid { if flat { rule(q, b, q + dx, b - dy, hair); rule(q + dx, b - dy, q + dx, t - dy, hair) } else { rule(l, q, l + dx, q - dy, hair); rule(l + dx, q - dy, r + dx, q - dy, hair) } }
                if !bare[0] { if flat { text(left[i], q, b + z * 0.9, 0.5, z, part: .values(0), on: g) } else { text(left[i], l - z * 0.45, q, 1, z, part: .values(0), on: g) } }
                continue
            }
            if flat { if grid { rule(q, t, q, b, hair) }; if !bare[0] { text(left[i], q, b + z * 0.9, 0.5, z, part: .values(0), on: g) } } else { if grid { rule(l, q, r, q, hair) }; if !bare[0] { text(left[i], l - z * 0.45, q, 1, z, part: .values(0), on: g) } }
        }
        if used[1], !bare[1], !flat { for v in ticks(ax[1]) { text(mark(v, 1), r + z * 0.45, along(v, 1), 0, z, part: .values(1), on: g) } }
        let zero = along(max(ax[0].lo, min(0, ax[0].hi)), 0), base = RGBA(r: ink.r, g: ink.g, b: ink.b, a: 0.4)
        if flat { rule(zero, t, zero, b, base) } else { rule(l, zero, r, zero, base) }
        if lanes > 1 { for (k, s) in plots[0].list.enumerated() { let o = (Double(k) + 0.5) / Double(lanes); text(cut(s.name, r0 - r - dx * o, z), r + dx * o + z * 0.4, b - dy * o, 0, z, on: g) } }
        // Подписи категорий или шкала x
        let slot = (flat ? h : w) / Double(n)
        /// Середина места категории; у горизонтальных полос счёт снизу вверх
        func mid(_ i: Int) -> Double { flat ? (upside ? t + slot * (Double(i) + 0.5) : b - slot * (Double(i) + 0.5)) : l + slot * (Double(upside ? n - 1 - i : i) + 0.5) }
        if xGrid, !dotsOnly { for i in 0...n { let q = (flat ? t : l) + slot * Double(i); if flat { rule(l, q, r, q, hair) } else { rule(q, t, q, b, hair) } } }
        if dotsOnly {
            for v in ticks(xa) { let q = l + (v - xa.lo) / (xa.hi - xa.lo) * w; if xGrid { rule(q, t, q, b, hair) }; if !catBare { text(value(v, xcode), q, b + z * 0.95, 0.5, z, part: .cats, on: g) } }
        } else if !catBare {
            if flat { every = max(1, Int((z * 1.2 / slot).rounded(.up))) }
            for i in stride(from: 0, to: n, by: every) {
                if flat { text(cut(tag[i], l - l0 - z * 0.4, z), l - z * 0.45, mid(i), 1, z, part: .cat(i), on: g) } else if lean { text(cut(tag[i], (deep - z * 0.7) / 0.71, z), mid(i) + z * 0.3, b + z * 0.6, 1, z, turn: -.pi / 4, part: .cat(i), on: g) } else { text(tag[i], mid(i), b + z * 0.95, 0.5, z, part: .cat(i), on: g) }
            }
        }

        if !groups.isEmpty, !flat, !dotsOnly, !catBare {
            // Под мелкими подписями — скобки крупных
            for (k, l0) in groups.reversed().enumerated() {
                let y = b + deep + z * (0.75 + 1.55 * Double(k))
                var i = 0
                while i < min(n, l0.count) {
                    var e = i
                    while e + 1 < min(n, l0.count), l0[e + 1] == l0[i], groups.prefix(groups.count - 1 - k).allSatisfy({ $0[e + 1] == $0[i] }) { e += 1 }
                    let x0 = min(mid(i), mid(e)) - slot / 2, x1 = max(mid(i), mid(e)) + slot / 2
                    rule(x0, b, x0, min(shelf, y + z * 0.75), base); rule(x1, b, x1, min(shelf, y + z * 0.75), base)
                    text(cut(l0[i], x1 - x0 - 4, z), (x0 + x1) / 2, y, 0.5, z, on: g)
                    i = e + 1
                }
            }
        }
        var notes: [Note] = []
        let order = plots.sorted { rank($0.kind) < rank($1.kind) }
        for p in order {
            if p.kind == "stock" { drawStock(g, p, n, slot, mid) { along($0, p.axis) }; continue }
            if p.kind == "scatter" || p.kind == "bubble" { drawDots(g, p, xa, l, w, z, &notes) { along($0, p.axis) }; continue }
            let piled = p.group == "stacked" || p.group == "percentStacked", m = Double(max(1, p.list.count))
            let lap = piled ? 1 : max(-1, min(1, p.lap)), units = piled || lanes > 1 ? 1 : m - (m - 1) * lap, bw = slot / (units + p.gap)
            var up = [Double](repeating: 0, count: n), down = up
            let sums = (0..<n).map { i in max(1e-12, p.list.reduce(0.0) { $0 + abs(i < $1.vals.count ? $1.vals[i] ?? 0 : 0) }) }
            // Объёмные столбцы рисуются в конце, от дальних к ближним
            var blocks: [(lane: Int, at: Double, base: Double, r: CGRect, c: RGBA)] = []
            for k in lanes > 1 ? Array(p.list.indices.reversed()) : Array(p.list.indices) {
                let s = p.list[k]
                var runs: [[(top: CGPoint, low: CGPoint)]] = [[]]
                for i in 0..<n {
                    guard i < s.vals.count, let raw = s.vals[i] else { if p.kind != "area", !(runs.last?.isEmpty ?? true) { runs.append([]) }; continue }
                    let v = p.group == "percentStacked" ? raw / sums[i] : raw
                    var a = 0.0, e = v
                    if piled { if v >= 0 { a = up[i]; up[i] += v; e = up[i] } else { a = down[i]; down[i] += v; e = down[i] } }
                    let y0 = along(a, p.axis), y1 = along(e, p.axis), c = s.points[i] ?? s.color
                    if p.kind == "bar" {
                        let side = (piled || lanes > 1 ? 0 : Double(k) * bw * (1 - lap)) - units * bw / 2, at = flat ? (upside ? mid(i) + side : mid(i) - side - bw) : mid(i) + side
                        let q = flat ? ChartArt.box(min(y0, y1), at, abs(y1 - y0), bw) : ChartArt.box(at, min(y0, y1), bw, abs(y1 - y0))
                        spots.add(.point(s.id, i), q, CGPath(rect: q, transform: nil))
                        if p.solid { blocks.append((lane: lanes > 1 ? k : 0, at: at, base: flat ? min(y0, y1) : -max(y0, y1), r: q, c: c)) } else { g.setFillColor(c.cg); g.fill(q) }
                        if s.labels {
                            let q = value(raw, s.code), way = raw >= 0 ? 1.0 : -1.0, tone = piled && ChartArt.dark(c) ? RGBA.white : ink
                            if piled { if abs(y1 - y0) > (flat ? wide(q, z) : z) { notes.append(Note(s: q, x: flat ? (y0 + y1) / 2 : at + bw / 2, y: flat ? at + bw / 2 : (y0 + y1) / 2, c: tone, row: s, i: i)) } }
                            else if flat { notes.append(Note(s: q, x: y1 + way * (wide(q, z) / 2 + z * 0.35), y: at + bw / 2, c: tone, row: s, i: i)) } else { notes.append(Note(s: q, x: at + bw / 2, y: y1 - way * z * 0.75, c: tone, row: s, i: i)) }
                        }
                    } else {
                        let x = p.kind == "area" && n > 1 && !plots.contains { $0.kind == "bar" } ? l + w * Double(i) / Double(n - 1) : mid(i)
                        runs[runs.count - 1].append((top: CGPoint(x: x, y: y1), low: CGPoint(x: x, y: y0)))
                        if s.labels { notes.append(Note(s: value(raw, s.code), x: x, y: y1 - z * 0.9, c: ink, row: s, i: i)) }
                    }
                }
                if p.kind == "bar" { continue }
                if p.solid {
                    let o0 = lanes > 1 ? (Double(k) + 0.2) / Double(lanes) : 0.1, o1 = lanes > 1 ? (Double(k) + 0.8) / Double(lanes) : 0.9
                    for q in runs where !q.isEmpty { slab(g, q, s.color, p.kind == "area", dx, dy, o0, o1) }
                    continue
                }
                for q in runs where !q.isEmpty {
                    if p.kind == "area" { g.beginPath(); g.addLines(between: q.map { $0.top } + q.reversed().map { $0.low }); g.closePath(); if let f = g.path { spots.add(.series(s.id), f.boundingBoxOfPath, f) }; g.setFillColor(s.color.cg); g.fillPath() } else { stroke(g, q.map { $0.top }, s) }
                }
            }
            if !blocks.isEmpty {
                blocks.sort { a, b in
                    if a.lane != b.lane { return a.lane > b.lane }
                    if a.at != b.at { return flat ? a.at > b.at : a.at < b.at }
                    return a.base < b.base
                }
                for q in blocks { block(g, q.r, q.c, dx, dy, lanes > 1 ? (Double(q.lane) + 0.15) / Double(lanes) : 0.1, lanes > 1 ? (Double(q.lane) + 0.85) / Double(lanes) : 0.9) }
            }
        }
        // Подписи реже, чем точки: иначе они сольются в полосу
        let skip = max(1, Int((Double(notes.count) / max(1, Double(plots.reduce(0) { $0 + $1.list.count })) * z * 2.2 / (flat ? h * 1.6 : w)).rounded(.up)))
        for (i, q) in notes.enumerated() where skip == 1 || i % skip == 0 { caption(q.s, q.row, q.i, q.x, q.y, 0.5, z, q.c, on: g) }
    }
    private func W2(_ a: Double, _ b: Double) -> Double { b - a }
    private func rank(_ k: String) -> Int { ["area", "bar", "line", "stock", "scatter"].firstIndex(of: k) ?? 1 }
    private func stroke(_ g: CGContext, _ q: [CGPoint], _ s: Row) {
        if q.count > 1 {
            // Щелчок рядом с линией тоже попадает в неё
            let f = CGMutablePath(); f.addLines(between: q)
            spots.add(.series(s.id), f.boundingBoxOfPath, f.copy(strokingWithWidth: 9, lineCap: .round, lineJoin: .round, miterLimit: 2))
        }
        if s.line > 0, q.count > 1 {
            g.beginPath(); g.move(to: q[0])
            if s.smooth, q.count > 2 {
                for i in 1..<q.count {
                    let a = q[max(0, i - 2)], b = q[i - 1], c = q[i], d = q[min(q.count - 1, i + 1)]
                    g.addCurve(to: c, control1: CGPoint(x: b.x + (c.x - a.x) / 6, y: b.y + (c.y - a.y) / 6), control2: CGPoint(x: c.x - (d.x - b.x) / 6, y: c.y - (d.y - b.y) / 6))
                }
            } else { for k in q.dropFirst() { g.addLine(to: k) } }
            g.setStrokeColor(s.color.cg); g.setLineWidth(CGFloat(s.line)); g.setLineJoin(.round); g.setLineCap(.round); g.strokePath()
        }
        let d = s.dots > 0 ? s.dots : (q.count == 1 ? 5 : 0)
        if d > 0 { g.setFillColor(s.color.cg); for k in q { g.fillEllipse(in: CGRect(x: Double(k.x) - d / 2, y: Double(k.y) - d / 2, width: d, height: d)) } }
    }
    private func drawDots(_ g: CGContext, _ p: Plot, _ xa: (lo: Double, hi: Double, step: Double), _ l: Double, _ w: Double, _ z: Double, _ notes: inout [Note], _ y: (Double) -> Double) {
        let top = max(1e-12, p.list.flatMap { $0.sizes.compactMap { $0 } }.max() ?? 1), big = w * 0.07 * p.zoom
        for s in p.list {
            if p.kind == "bubble" {
                // Крупные снизу, чтобы не закрывали мелкие
                func weight(_ i: Int) -> Double { i < s.sizes.count ? s.sizes[i] ?? 0 : (s.sizes.isEmpty ? top : 0) }
                for i in s.vals.indices.sorted(by: { weight($0) > weight($1) }) {
                    guard let v = s.vals[i] else { continue }
                    let m = weight(i), x = i < s.xs.count ? s.xs[i] ?? Double(i + 1) : Double(i + 1)
                    guard m > 0 else { continue }
                    let d = max(2, big * (m / top).squareRoot()), c = CGPoint(x: l + (x - xa.lo) / (xa.hi - xa.lo) * w, y: y(v)), q = CGRect(x: Double(c.x) - d, y: Double(c.y) - d, width: d * 2, height: d * 2), tone = s.points[i] ?? s.color
                    if s.ball, let f = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB), colors: [ChartArt.tone(tone, 1.75).cg, tone.cg, ChartArt.tone(tone, 0.6).cg] as CFArray, locations: [0, 0.55, 1]) {
                        g.saveGState(); g.addEllipse(in: q); g.clip()
                        g.drawRadialGradient(f, startCenter: CGPoint(x: Double(c.x) - d * 0.35, y: Double(c.y) - d * 0.35), startRadius: 0, endCenter: c, endRadius: CGFloat(d * 1.05), options: .drawsAfterEndLocation)
                        g.restoreGState()
                    } else { g.setFillColor(tone.cg); g.fillEllipse(in: q); g.setStrokeColor(RGBA.white.cg); g.setLineWidth(0.8); g.strokeEllipse(in: q) }
                    if s.labels { notes.append(Note(s: value(v, s.code), x: Double(c.x), y: Double(c.y), c: ChartArt.dark(tone) ? .white : ink, row: s, i: i)) }
                }
                continue
            }
            var q: [CGPoint] = []
            for (i, v) in s.vals.enumerated() {
                guard let b = v else { continue }
                let x = i < s.xs.count ? s.xs[i] ?? Double(i + 1) : Double(i + 1), c = CGPoint(x: l + (x - xa.lo) / (xa.hi - xa.lo) * w, y: y(b))
                q.append(c)
                if s.labels { notes.append(Note(s: value(b, s.code), x: Double(c.x), y: Double(c.y) - z * 0.9, c: ink, row: s, i: i)) }
            }
            stroke(g, q, s)
        }
    }
}
