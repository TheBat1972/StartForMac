// Картинка диаграммы по значениям, сохранённым в файле.
import AppKit

/// Цвета и шрифт документа для диаграммы
private struct Ctx {
    let book: Book
    var minor: String { book.minor }
    func themeColor(_ n: String) -> RGBA { book.themeColor(n) }
    /// Заливка: solidFill внутри n. Переход цвета показан своим первым цветом
    func paint(_ n: XNode?) -> RGBA? {
        if let f = n?.first("solidFill") { return Figure.color(f, book) }
        return n?.first("gradFill")?.first("gsLst")?.first("gs").flatMap { Figure.color($0, book) }
    }
    func color(in n: XNode?) -> RGBA? { n.flatMap { Figure.color($0, book) } }
}

struct Chart {
    struct Series { var name: String; var cats: [String]; var vals: [Double?]; var color: RGBA; var points: [Int: RGBA] }
    private let ctx: Ctx, space: XNode

    init(_ b: Book, _ space: XNode) { ctx = Ctx(book: b); self.space = space }
    /// Ссылка на диаграмму внутри w:r
    static func link(_ n: XNode) -> XNode? { n.descend("graphicData").flatMap { ($0["uri"] ?? "").hasSuffix("/chart") ? $0.first("chart") : nil } }
    static func part(_ n: XNode, _ p: Pack, _ part: String) -> String? { p.rel(part, link(n)?.rAttr("id")).flatMap { $0.kind == "chart" && !$0.external ? $0.target : nil } }
    init?(_ n: XNode, _ b: Book, _ part: String) {
        guard let t = Chart.part(n, b.pack, part).flatMap({ b.pack.tree($0) }), t.at("chart/plotArea") != nil else { return nil }
        self.init(b, t)
    }
    /// На месте объекта. Вид, который программа не рисует, показан подписью, в файле он цел
    func show(_ cg: CGContext, _ w: Double, _ h: Double) {
        if draw(cg, CGRect(x: 0, y: 0, width: w, height: h)) { return }
        cg.setFillColor(NSColor(white: 0.96, alpha: 1).cgColor); cg.fill(CGRect(x: 0, y: 0, width: w, height: h))
        let a = NSAttributedString(string: T("Диаграмма (сохранится без изменений)"), attributes: [.font: NSFont.systemFont(ofSize: 10), .foregroundColor: NSColor.darkGray]), z = a.size()
        a.draw(at: NSPoint(x: (w - Double(z.width)) / 2, y: (h - Double(z.height)) / 2))
    }
    func image(_ w: Double, _ h: Double) -> NSImage {
        NSImage(size: NSSize(width: max(1, w), height: max(1, h)), flipped: true) { _ in
            guard let cg = NSGraphicsContext.current?.cgContext else { return false }
            show(cg, w, h); return true
        }
    }

    private func cache(_ n: XNode?) -> [Int: String] { ChartData.words(n) }
    private func count(_ n: XNode?) -> Int { n?.descend("ptCount")?.int("val") ?? 0 }

    private func solid(_ spPr: XNode?, line: Bool) -> RGBA? {
        line ? ctx.paint(spPr?.first("ln")) ?? ctx.paint(spPr) : ctx.paint(spPr)
    }

    private func series(_ p: XNode, from: Int, line: Bool) -> [Series] {
        p.all("ser").enumerated().map { i, s in
            let v = cache(s.first("val") ?? s.first("yVal")), c = cache(s.first("cat") ?? s.first("xVal"))
            let n = max(count(s.first("val") ?? s.first("yVal")), count(s.first("cat")), (v.keys.max() ?? -1) + 1)
            var pts: [Int: RGBA] = [:]
            for d in s.all("dPt") { if let k = d.first("idx")?.int("val"), let q = solid(d.first("spPr"), line: false) { pts[k] = q } }
            return Series(name: cache(s.first("tx"))[0] ?? "", cats: (0..<n).map { c[$0] ?? "" }, vals: (0..<n).map { v[$0].flatMap { Double($0) } },
                          color: solid(s.first("spPr"), line: line) ?? accent(from + i), points: pts)
        }
    }
    private func accent(_ i: Int) -> RGBA { ctx.themeColor("accent\(i % 6 + 1)") }

    /// false — такой вид не поддержан, будет подпись вместо картинки
    func draw(_ cg: CGContext, _ box: CGRect) -> Bool {
        guard let chart = space.first("chart"), let plot = chart.first("plotArea") else { return false }
        let known = plot.elements.filter { ["barChart", "bar3DChart", "lineChart", "line3DChart", "areaChart", "area3DChart", "pieChart", "pie3DChart", "doughnutChart"].contains($0.local) }
        guard !known.isEmpty, !plot.elements.contains(where: { ["scatterChart", "bubbleChart", "radarChart", "stockChart", "surfaceChart"].contains($0.local) }) else { return false }
        // Размер и цвет подписей — из файла, а если их там нет, по высоте диаграммы
        let axis = plot.elements.first { $0.local.hasSuffix("Ax") && $0.first("txPr") != nil }?.first("txPr") ?? chart.first("legend")?.first("txPr") ?? space.first("txPr")
        let ink = ctx.color(in: axis?.descend("defRPr")?.first("solidFill")) ?? ctx.themeColor("tx1")
        let size = axis?.descend("defRPr")?.dbl("sz").map { max(5, min($0 / 100, Double(box.height) / 9)) } ?? max(8, min(14, Double(box.height) / 22))
        func text(_ s: String, _ p: CGPoint, _ align: Double, _ sz: Double, bold: Bool = false) {
            let a = NSAttributedString(string: s, attributes: [.font: Fonts.font(ctx.minor, sz, bold: bold, italic: false), .foregroundColor: ink.ns])
            let z = a.size()
            a.draw(at: NSPoint(x: Double(p.x) - Double(z.width) * align, y: Double(p.y) - Double(z.height) / 2))
        }
        if let c = ctx.paint(space.first("spPr")) { cg.setFillColor(c.cg); cg.fill(box) }
        var area = box.insetBy(dx: box.width * 0.03, dy: box.height * 0.04)
        // Заголовок
        var title = ""
        chart.first("title")?.first("tx")?.walk { if $0.local == "t" { title += $0.innerText } }
        if !title.isEmpty {
            let look = chart.first("title")?.descend("rPr") ?? chart.first("title")?.descend("defRPr"), sz = min(look?.dbl("sz").map { $0 / 100 } ?? size * 1.5, Double(box.height) / 6)
            text(title, CGPoint(x: area.midX, y: area.minY + CGFloat(sz * 0.7)), 0.5, sz, bold: look?.flag("b") ?? true)
            area.origin.y += CGFloat(sz * 1.6); area.size.height -= CGFloat(sz * 1.6)
        }
        var all: [(XNode, [Series])] = [], n = 0
        for p in known { let s = series(p, from: n, line: p.local.hasPrefix("line")); n += s.count; all.append((p, s)) }
        let round = known[0].local.hasPrefix("pie") || known[0].local == "doughnutChart"
        // Легенда
        if chart.first("legend") != nil, let s0 = all.first?.1.first {
            let names: [(String, RGBA)] = round ? s0.cats.enumerated().map { ($0.element, s0.points[$0.offset] ?? accent($0.offset)) } : all.flatMap { $0.1.map { ($0.name, $0.color) } }
            let widths = names.map { Double(($0.0 as NSString).size(withAttributes: [.font: Fonts.font(ctx.minor, size, bold: false, italic: false)]).width) + size * 2.2 }
            let side = chart.first("legend")?.first("legendPos")?["val"] ?? "r"
            if side == "r" || side == "l" || side == "tr" {
                let w = min((widths.max() ?? 0), Double(area.width) * 0.4), left = side == "l", x = left ? Double(area.minX) : Double(area.maxX) - w
                var y = Double(area.midY) - Double(names.count) * size * 0.8 + size * 0.8
                for m in names where y < Double(area.maxY) {
                    cg.setFillColor(m.1.cg); cg.fill(R(x, y - size * 0.35, size * 0.7, size * 0.7))
                    text(m.0, P(x + size, y), 0, size)
                    y += size * 1.6
                }
                if left { area.origin.x += CGFloat(w + size * 0.6) }
                area.size.width -= CGFloat(w + size * 0.6)
            } else {
            var x = Double(area.midX) - min(widths.reduce(0, +), Double(area.width)) / 2
            let y = side == "t" ? Double(area.minY) + size * 0.7 : Double(area.maxY) - size * 0.7
            for (i, m) in names.enumerated() {
                if x + widths[i] > Double(area.maxX) + 1 { break }
                cg.setFillColor(m.1.cg); cg.fill(R(x, y - size * 0.35, size * 0.7, size * 0.7))
                text(m.0, P(x + size, y), 0, size)
                x += widths[i]
            }
            if side == "t" { area.origin.y += CGFloat(size * 2) }
            area.size.height -= CGFloat(size * 2)
            }
        }
        // Подписи у точек
        func labels(_ p: XNode, _ s: Int) -> (on: Bool, share: Bool, ink: RGBA) {
            let sers = p.all("ser"), n = (s < sers.count ? sers[s].first("dLbls") : nil) ?? p.first("dLbls")
            let share = n?.first("showPercent")?.flag("val") == true
            return (share || n?.first("showVal")?.flag("val") == true, share, ctx.color(in: n?.first("txPr")?.descend("defRPr")?.first("solidFill")) ?? ink)
        }
        func mark(_ s: String, _ p: CGPoint, _ c: RGBA) {
            let a = NSAttributedString(string: s, attributes: [.font: Fonts.font(ctx.minor, size, bold: false, italic: false), .foregroundColor: c.ns]), z = a.size()
            a.draw(at: NSPoint(x: p.x - z.width / 2, y: p.y - z.height / 2))
        }
        let nf = NumberFormatter(); nf.numberStyle = .decimal; nf.maximumFractionDigits = 2; nf.locale = Locale(identifier: Loc.english ? "en" : "ru")
        let parts = all.first?.0.all("ser").first?.first("val")?.descend("formatCode")?.innerText.contains("%") == true     // числа записаны долями
        func show(_ v: Double) -> String { parts ? (nf.string(from: NSNumber(value: v * 100)) ?? "") + "%" : nf.string(from: NSNumber(value: v)) ?? "" }
        if round {
            guard let s = all.first?.1.first else { return false }
            let v = s.vals.map { max(0, $0 ?? 0) }, sum = v.reduce(0, +)
            guard sum > 0 else { return true }
            let rad = min(area.width, area.height) / 2, c = CGPoint(x: area.midX, y: area.midY)
            let hole = known[0].local == "doughnutChart" ? rad * CGFloat((known[0].first("holeSize")?.dbl("val") ?? 50) / 100) : 0
            var a = -Double.pi / 2 + (known[0].first("firstSliceAng")?.dbl("val") ?? 0) * .pi / 180
            for (i, x) in v.enumerated() where x > 0 {
                let b = a + x / sum * 2 * .pi
                cg.beginPath()
                if hole > 0 { cg.addArc(center: c, radius: rad, startAngle: CGFloat(a), endAngle: CGFloat(b), clockwise: false); cg.addArc(center: c, radius: hole, startAngle: CGFloat(b), endAngle: CGFloat(a), clockwise: true) }
                else { cg.move(to: c); cg.addArc(center: c, radius: rad, startAngle: CGFloat(a), endAngle: CGFloat(b), clockwise: false) }
                cg.closePath()
                cg.setFillColor((s.points[i] ?? accent(i)).cg); cg.setStrokeColor(ctx.themeColor("bg1").cg); cg.setLineWidth(1)
                cg.drawPath(using: .fillStroke)
                let l = labels(known[0], 0)
                if l.on {
                    let m = (a + b) / 2, d = Double(rad) * (hole > 0 ? 0.5 + Double(hole / rad) / 2 : 0.66)
                    let q = s.points[i] ?? accent(i), light: Double = 0.3 * q.r + 0.59 * q.g + 0.11 * q.b, dim = light < 0.62
                    mark(l.share ? "\(Int((x / sum * 100).rounded()))%" : show(x), P(Double(c.x) + cos(m) * d, Double(c.y) + sin(m) * d), dim ? .white : l.ink)
                }
                a = b
            }
            return true
        }
        // Оси
        let horizontal = known[0].first("barDir")?["val"] == "bar"
        let cats = all.first?.1.first?.cats ?? []
        let nc = all.flatMap { $0.1.map { $0.vals.count } }.max() ?? 0
        guard nc > 0 else { return true }
        func grouping(_ p: XNode) -> String { p.first("grouping")?["val"] ?? "standard" }
        var lo = 0.0, hi = 0.0
        for (p, ss) in all {
            let g = grouping(p)
            for i in 0..<nc {
                let v = ss.map { i < $0.vals.count ? $0.vals[i] ?? 0 : 0 }
                if g == "percentStacked" { hi = max(hi, 1) }
                else if g == "stacked" { hi = max(hi, v.filter { $0 > 0 }.reduce(0, +)); lo = min(lo, v.filter { $0 < 0 }.reduce(0, +)) }
                else { hi = max(hi, v.max() ?? 0); lo = min(lo, v.min() ?? 0) }
            }
        }
        let val = plot.first("valAx")
        if hi <= lo { hi = lo + 1 }
        let rawStep = (hi - lo) / 5, mag = pow(10, floor(log10(rawStep)))
        let step = ([1.0, 2.0, 2.5, 5.0, 10.0].first(where: { $0 * mag >= rawStep - 1e-12 }) ?? 10) * mag
        hi = (hi / step - 1e-9).rounded(.up) * step; lo = (lo / step + 1e-9).rounded(.down) * step
        if let m = val?.at("scaling/max")?.dbl("val") { hi = m }
        if let m = val?.at("scaling/min")?.dbl("val") { lo = m }
        guard hi > lo else { return true }
        let percent = grouping(known[0]) == "percentStacked"
        // Слева ровно столько места, сколько нужно подписям
        func wide(_ l: [String]) -> Double { l.map { Double(NSAttributedString(string: $0, attributes: [.font: Fonts.font(ctx.minor, size * 0.95, bold: false, italic: false)]).size().width) }.max() ?? 0 }
        let left = min(Double(area.width) * 0.4, (horizontal ? wide(cats) : wide([lo, hi, hi - step].map { percent ? "100%" : show($0) })) + size * 0.8)
        let r = R(Double(area.minX) + left, Double(area.minY) + size, Double(area.width) - left - size, Double(area.height) - size * 2.8)
        guard r.width > 10, r.height > 10 else { return true }
        let ox = Double(r.minX), oy = Double(r.minY), W = Double(r.width), H = Double(r.height)
        func y(_ v: Double) -> Double { oy + H - (min(max(v, lo), hi) - lo) / (hi - lo) * H }
        func x(_ v: Double) -> Double { ox + (min(max(v, lo), hi) - lo) / (hi - lo) * W }
        let lines = plot.elements.contains { $0.local == "valAx" && $0.first("majorGridlines") != nil }, bare = val?.first("delete")?.flag("val") == true
        cg.setStrokeColor(RGBA(r: ink.r, g: ink.g, b: ink.b, a: 0.15).cg); cg.setLineWidth(0.75)
        var t = (lo / step).rounded(.up) * step
        while t <= hi + step * 0.001 {
            let s = percent ? "\(Int((t * 100).rounded()))%" : show(t)
            if horizontal { if lines { cg.strokeLineSegments(between: [P(x(t), oy), P(x(t), oy + H)]) }; if !bare { text(s, P(x(t), oy + H + size), 0.5, size * 0.9) } }
            else { if lines { cg.strokeLineSegments(between: [P(ox, y(t)), P(ox + W, y(t))]) }; if !bare { text(s, P(ox - size * 0.4, y(t)), 1, size * 0.9) } }
            t += step
        }
        if !lines { if horizontal { cg.strokeLineSegments(between: [P(ox, oy), P(ox, oy + H)]) } else { cg.strokeLineSegments(between: [P(ox, y(max(lo, min(0, hi)))), P(ox + W, y(max(lo, min(0, hi))))]) } }
        var later: [(String, CGPoint, RGBA)] = []
        let slot = (horizontal ? H : W) / Double(nc)
        let every = max(1, Int((Double(nc) * size * 4 / W).rounded(.up)))
        for i in 0..<nc where i < cats.count {
            if horizontal { text(cats[i], P(ox - size * 0.4, oy + H - slot * (Double(i) + 0.5)), 1, size * 0.9) }
            else if i % every == 0 { text(cats[i], P(ox + slot * (Double(i) + 0.5), oy + H + size), 0.5, size * 0.9) }
        }
        for (p, ss) in all {
            let g = grouping(p), stacked = g == "stacked" || g == "percentStacked"
            var up = [Double](repeating: 0, count: nc), down = up
            let totals = (0..<nc).map { i in max(1e-12, ss.reduce(0) { $0 + abs(i < $1.vals.count ? $1.vals[i] ?? 0 : 0) }) }
            let bar = p.local.hasPrefix("bar")
            let gap = (p.first("gapWidth")?.dbl("val") ?? 150) / 100
            let bw = slot / ((stacked ? 1 : Double(ss.count)) + gap)
            for (k, s) in ss.enumerated() {
                let note = labels(p, k)
                var top: [CGPoint] = [], base: [CGPoint] = []
                for i in 0..<nc {
                    guard i < s.vals.count, var v = s.vals[i] else { continue }
                    if g == "percentStacked" { v /= totals[i] }
                    var a = max(lo, min(0, hi)), b = v
                    if stacked { if v >= 0 { a = up[i]; up[i] += v; b = up[i] } else { a = down[i]; down[i] += v; b = down[i] } }
                    let mid = slot * (Double(i) + 0.5)
                    if bar {
                        let o = slot * Double(i) + bw * gap / 2 + (stacked ? 0 : bw * Double(k))
                        cg.setFillColor((s.points[i] ?? s.color).cg)
                        if horizontal { cg.fill(R(min(x(a), x(b)), oy + H - o - bw, abs(x(b) - x(a)), bw)) }
                        else { cg.fill(R(ox + o, min(y(a), y(b)), bw, abs(y(b) - y(a)))) }
                        if note.on, let raw = s.vals[i] {
                            let w = show(raw), way = raw >= 0 ? 1.0 : -1.0, q = s.points[i] ?? s.color
                            let light: Double = 0.3 * q.r + 0.59 * q.g + 0.11 * q.b
                            let c = stacked && light < 0.62 ? RGBA.white : note.ink
                            var px = ox + o + bw / 2, py = y(b) - way * size * 0.75
                            if horizontal {
                                py = oy + H - o - bw / 2
                                px = x(b) + way * (wide([w]) / 2 + size * 0.4)
                                if stacked { px = (x(a) + x(b)) / 2 }
                            } else if stacked { py = (y(a) + y(b)) / 2 }
                            later.append((w, P(px, py), c))
                        }
                    } else {
                        if note.on, let raw = s.vals[i] { later.append((show(raw), P(ox + mid, y(b) - size * 0.9), note.ink)) }
                        top.append(P(ox + mid, y(b))); base.append(P(ox + mid, y(a)))
                    }
                }
                guard !bar, top.count > 0 else { continue }
                cg.beginPath()
                if p.local.hasPrefix("area") { cg.addLines(between: top + base.reversed()); cg.closePath(); cg.setFillColor(s.color.cg); cg.fillPath() }
                else { cg.addLines(between: top); cg.setStrokeColor(s.color.cg); cg.setLineWidth(2.25); cg.setLineJoin(.round); cg.strokePath()
                    let ser = p.all("ser"), m = k < ser.count ? ser[k].first("marker") : nil
                    if p.first("marker")?.flag("val") == true, (m?.first("symbol")?["val"] ?? "none") != "none" {
                        let r = (m?.first("size")?.dbl("val") ?? 5) / 2
                        cg.setFillColor(s.color.cg)
                        for q in top { cg.fillEllipse(in: R(Double(q.x) - r, Double(q.y) - r, 2 * r, 2 * r)) }
                    }
                }
            }
        }
        for l in later { mark(l.0, l.1, l.2) }
        return true
    }
}
