// Рисование объёмных, лепестковых, биржевых диаграмм и поверхностей.
import AppKit

extension ChartArt {
    static func tone(_ c: RGBA, _ k: Double) -> RGBA {
        if k <= 1 { return RGBA(r: c.r * k, g: c.g * k, b: c.b * k, a: c.a) }
        let m = min(1, k - 1)
        return RGBA(r: c.r + (1 - c.r) * m, g: c.g + (1 - c.g) * m, b: c.b + (1 - c.b) * m, a: c.a)
    }
    private func area(_ g: CGContext, _ q: [CGPoint], _ c: RGBA, rim: RGBA? = nil) {
        guard q.count > 2 else { return }
        g.beginPath(); g.addLines(between: q); g.closePath(); g.setFillColor(c.cg)
        if let r = rim { g.setStrokeColor(r.cg); g.setLineWidth(0.6); g.setLineJoin(.round); g.drawPath(using: .fillStroke) } else { g.fillPath() }
    }
    /// Брусок: лицо, верх светлее, бок темнее. a и b — от передней стенки до задней, в долях глубины
    func block(_ g: CGContext, _ r: CGRect, _ c: RGBA, _ dx: Double, _ dy: Double, _ a: Double, _ b: Double) {
        let q = r.offsetBy(dx: CGFloat(dx * a), dy: CGFloat(-dy * a)), ex = CGFloat(dx * (b - a)), ey = CGFloat(-dy * (b - a))
        let side = ChartArt.tone(c, 0.72), roof = ChartArt.tone(c, 1.22)
        area(g, [CGPoint(x: q.maxX, y: q.minY), CGPoint(x: q.maxX + ex, y: q.minY + ey), CGPoint(x: q.maxX + ex, y: q.maxY + ey), CGPoint(x: q.maxX, y: q.maxY)], side, rim: side)
        area(g, [CGPoint(x: q.minX, y: q.minY), CGPoint(x: q.minX + ex, y: q.minY + ey), CGPoint(x: q.maxX + ex, y: q.minY + ey), CGPoint(x: q.maxX, y: q.minY)], roof, rim: roof)
        g.setFillColor(c.cg); g.fill(q)
    }
    /// Лента (линия) или пласт (область) с толщиной
    func slab(_ g: CGContext, _ q: [(top: CGPoint, low: CGPoint)], _ c: RGBA, _ full: Bool, _ dx: Double, _ dy: Double, _ a: Double, _ b: Double) {
        func at(_ p: CGPoint, _ k: Double) -> CGPoint { CGPoint(x: Double(p.x) + dx * k, y: Double(p.y) - dy * k) }
        if full, let e = q.last { let s = ChartArt.tone(c, 0.7); area(g, [at(e.top, a), at(e.top, b), at(e.low, b), at(e.low, a)], s, rim: s) }
        for i in 1..<max(1, q.count) {
            let u = q[i - 1].top, v = q[i].top, s = ChartArt.tone(c, v.y > u.y ? (full ? 1.05 : 0.8) : 1.2)
            area(g, [at(u, a), at(v, a), at(v, b), at(u, b)], s, rim: full ? s : ChartArt.tone(c, 0.65))
        }
        if full { area(g, q.map { at($0.top, a) } + q.reversed().map { at($0.low, a) }, c) }
        if q.count == 1, !full { let p = at(q[0].top, (a + b) / 2); g.setFillColor(c.cg); g.fillEllipse(in: CGRect(x: p.x - 3, y: p.y - 3, width: 6, height: 6)) }
    }

    // MARK: Круговые

    /// Круг лежит на боку: у ближних долей виден бок
    func drawCake(_ g: CGContext, _ p: Plot, _ z: Double, _ l: Double, _ t: Double, _ r: Double, _ b: Double) {
        guard let s = p.list.first else { return }
        let flat = 0.56, R = min((r - l) / 2, (b - t) / (2 * flat + 0.24 * min(2, depth))) - 2, deep = R * 0.22 * min(2, depth), cx = (l + r) / 2, cy = (t + b) / 2 - deep / 2
        let v = s.vals.map { max(0, $0 ?? 0) }, sum = v.reduce(0, +)
        guard R > 8, sum > 0 else { return }
        func at(_ a: Double, _ d: Double, _ k: Double = 1) -> CGPoint { CGPoint(x: cx + cos(a) * R * k, y: cy + sin(a) * R * flat * k + d) }
        func arc(_ a: Double, _ e: Double, _ d: Double) -> [CGPoint] { let n = max(2, Int((e - a) * 24)); return (0...n).map { at(a + (e - a) * Double($0) / Double(n), d) } }
        var a = -Double.pi / 2 + p.turn * .pi / 180, parts: [(a: Double, e: Double, i: Int)] = []
        for (i, x) in v.enumerated() where x > 0 { let e = a + x / sum * 2 * .pi; parts.append((a: a, e: e, i: i)); a = e }
        // Бок виден там, где край обращён к нам: углы от 0 до π
        for q in parts { for turn in [-2.0, 0, 2] {
            let u = max(q.a, turn * .pi), w = min(q.e, turn * .pi + .pi)
            if w > u { let c = ChartArt.tone(s.points[q.i] ?? s.color, 0.7); area(g, arc(u, w, 0) + arc(u, w, deep).reversed(), c, rim: c) }
        } }
        for q in parts { let f = CGMutablePath(); f.addLines(between: [CGPoint(x: cx, y: cy)] + arc(q.a, q.e, 0)); f.closeSubpath(); spots.add(.point(s.id, q.i), f.boundingBoxOfPath, f); area(g, [CGPoint(x: cx, y: cy)] + arc(q.a, q.e, 0), s.points[q.i] ?? s.color, rim: parts.count > 1 ? RGBA(r: 1, g: 1, b: 1, a: 0.8) : nil) }
        if s.labels { for q in parts where (q.e - q.a) * R * 0.6 > z * 1.3 {
            let c = s.points[q.i] ?? s.color, w = at((q.a + q.e) / 2, 0, 0.66)
            note(g, s.share ? String(Int((v[q.i] / sum * 100).rounded())) + "%" : value(v[q.i], s.code), s, q.i, Double(w.x), Double(w.y), z, c)
        } }
    }
    private func note(_ g: CGContext, _ w: String, _ s: Row, _ i: Int, _ x: Double, _ y: Double, _ z: Double, _ c: RGBA) { caption(w, s, i, x, y, 0.5, z, ChartArt.dark(c) ? .white : RGBA(hex: "262626"), on: g) }

    /// Мелкие доли вынесены во второй круг или столбик
    func drawTwin(_ g: CGContext, _ p: Plot, _ z: Double, _ l: Double, _ t: Double, _ r: Double, _ b: Double) {
        guard let s = p.list.first else { return }
        let v = s.vals.map { max(0, $0 ?? 0) }, sum = v.reduce(0, +), n = v.count
        let k = min(max(1, p.split ?? max(1, Int((Double(n) / 3).rounded()))), max(1, n - 1)), small = v.suffix(k).reduce(0, +)
        guard sum > 0, n > 1 else { drawRound(g, p, z, l, t, r, b); return }
        let R = min((r - l) / (2 + 0.9 + 2 * p.second), (b - t) / 2) - 2, R2 = R * p.second, all = 2 * R + 0.9 * R + 2 * R2
        guard R > 8 else { return }
        let c1 = CGPoint(x: (l + r) / 2 - all / 2 + R, y: (t + b) / 2), c2 = CGPoint(x: (l + r) / 2 + all / 2 - R2, y: (t + b) / 2), half = small / sum * .pi, other = RGBA(hex: "A6A6A6")!
        func share(_ x: Double) -> String { s.share ? String(Int((x / sum * 100).rounded())) + "%" : value(x, s.code) }
        func slice(_ c: CGPoint, _ R: Double, _ a: Double, _ e: Double, _ q: RGBA, _ w: String, _ i: Int) {
            g.beginPath(); g.move(to: c); g.addArc(center: c, radius: CGFloat(R), startAngle: CGFloat(a), endAngle: CGFloat(e), clockwise: false); g.closePath()
            if i >= 0, let f = g.path { spots.add(.point(s.id, i), f.boundingBoxOfPath, f) }
            g.setFillColor(q.cg); g.setStrokeColor(RGBA.white.cg); g.setLineWidth(1.2); g.drawPath(using: .fillStroke)
            if s.labels, (e - a) * R * 0.66 > z * 1.1 { note(g, w, s, i < 0 ? n : i, Double(c.x) + cos((a + e) / 2) * R * 0.66, Double(c.y) + sin((a + e) / 2) * R * 0.66, z, q) }
        }
        // Вынесенные доли смотрят вправо, на свой круг
        var a = half
        for i in 0..<(n - k) where v[i] > 0 { let e = a + v[i] / sum * 2 * .pi; slice(c1, R, a, e, s.points[i] ?? s.color, share(v[i]), i); a = e }
        if small > 0 { slice(c1, R, -half, half, other, share(small), -1) }
        let col = R2 * 0.8, x0 = Double(c2.x) - (p.wire ? col / 2 : 0), line = RGBA(r: ink.r, g: ink.g, b: ink.b, a: 0.45)
        g.setStrokeColor(line.cg); g.setLineWidth(0.9)
        for d in [-1.0, 1.0] { g.strokeLineSegments(between: [CGPoint(x: Double(c1.x) + cos(half) * R, y: Double(c1.y) + sin(half) * R * d), CGPoint(x: x0, y: Double(c2.y) + R2 * d)]) }
        if small <= 0 { return }
        var y = Double(c2.y) - R2; a = -.pi / 2
        for i in (n - k)..<n where v[i] > 0 {
            let q = s.points[i] ?? s.color
            if p.wire {
                let h = 2 * R2 * v[i] / small, f = CGRect(x: x0, y: y, width: col, height: h)
                spots.add(.point(s.id, i), f, CGPath(rect: f, transform: nil)); g.setFillColor(q.cg); g.fill(f); g.setStrokeColor(RGBA.white.cg); g.setLineWidth(1.2); g.stroke(f)
                if s.labels, h > z * 1.1 { note(g, share(v[i]), s, i, x0 + col / 2, y + h / 2, z, q) }
                y += h
            } else { let e = a + v[i] / small * 2 * .pi; slice(c2, R2, a, e, q, share(v[i]), i); a = e }
        }
    }

    // MARK: Лепестковая

    func drawRadar(_ g: CGContext, _ z: Double, _ l: Double, _ t: Double, _ r: Double, _ b: Double) {
        let all = plots.filter { $0.kind == "radar" }.flatMap { p in p.list.map { (s: $0, filled: p.filled) } }, n = all.map { max($0.s.vals.count, $0.s.cats.count) }.max() ?? 0
        guard n > 0 else { return }
        let cats = all.first { $0.s.cats.contains { !$0.isEmpty } }?.s.cats ?? [], v = all.flatMap { $0.s.vals.compactMap { $0 } }
        let names = (0..<n).map { cut($0 < cats.count ? cats[$0] : String($0 + 1), (r - l) * 0.24, z) }, side = (names.map { wide($0, z) }.max() ?? 0) + z
        let R = min((r - l) / 2 - side * 0.8, (b - t) / 2 - z * 1.7), cx = (l + r) / 2, cy = (t + b) / 2
        guard R > 10 else { return }
        let a = ChartArt.scale(min(0, v.min() ?? 0), v.max() ?? 1, lows[0], highs[0], steps[0], min(6, max(2, R / (z * 1.8))))
        func at(_ i: Int, _ k: Double) -> CGPoint { let w = -Double.pi / 2 + Double(i) / Double(n) * 2 * .pi; return CGPoint(x: cx + cos(w) * R * k, y: cy + sin(w) * R * k) }
        let hair = RGBA(r: ink.r, g: ink.g, b: ink.b, a: 0.2)
        var marks: [(y: Double, s: String)] = []
        g.setStrokeColor(hair.cg); g.setLineWidth(0.8)
        var x = a.lo
        while x <= a.hi + a.step * 0.001, marks.count < 40 {
            let k = (x - a.lo) / (a.hi - a.lo)
            if k > 0, grid { g.beginPath(); g.addLines(between: (0..<n).map { at($0, k) }); g.closePath(); g.strokePath() }
            marks.append((y: cy - R * k, s: value(x, codes[0].isEmpty ? all[0].s.code : codes[0])))
            x += a.step
        }
        for i in 0..<n { g.strokeLineSegments(between: [CGPoint(x: cx, y: cy), at(i, 1)]) }
        for q in all {
            let l = (0..<n).map { i -> CGPoint in let v = i < q.s.vals.count ? q.s.vals[i] ?? a.lo : a.lo; return at(i, min(1, max(0, (v - a.lo) / (a.hi - a.lo)))) }
            do { let f = CGMutablePath(); f.addLines(between: l); f.closeSubpath(); spots.add(.series(q.s.id), f.boundingBoxOfPath, q.filled ? f : f.copy(strokingWithWidth: 9, lineCap: .round, lineJoin: .round, miterLimit: 2)) }
            if q.filled { var c = q.s.color; c.a = min(c.a, 0.55); area(g, l, c, rim: q.s.color) } else {
                g.beginPath(); g.addLines(between: l); g.closePath(); g.setStrokeColor(q.s.color.cg); g.setLineWidth(CGFloat(max(1, q.s.line * 0.8))); g.setLineJoin(.round); g.strokePath()
                if q.s.dots > 0 { g.setFillColor(q.s.color.cg); for p in l { g.fillEllipse(in: CGRect(x: Double(p.x) - q.s.dots / 2, y: Double(p.y) - q.s.dots / 2, width: q.s.dots, height: q.s.dots)) } }
            }
            if q.s.labels { for (i, p) in l.enumerated() where i < q.s.vals.count { if let v = q.s.vals[i] { caption(value(v, q.s.code), q.s, i, Double(p.x), Double(p.y) - z * 0.8, 0.5, z, nil, on: g) } } }
        }
        if !bare[0] { for m in marks { text(m.s, cx - z * 0.35, m.y, 1, z * 0.92, part: .values(0), on: g) } }
        if !catBare { for i in 0..<n {
            let w = -Double.pi / 2 + Double(i) / Double(n) * 2 * .pi, k = cos(w) > 0.15 ? 0.0 : (cos(w) < -0.15 ? 1.0 : 0.5)
            text(names[i], cx + cos(w) * (R + z * 0.6), cy + sin(w) * (R + z * 0.95), k, z, part: .cat(i), on: g)
        } }
    }

    // MARK: Биржевая

    /// Черта от наименьшего до наибольшего; столбик от открытия до закрытия или засечка закрытия
    func drawStock(_ g: CGContext, _ p: Plot, _ n: Int, _ slot: Double, _ mid: (Int) -> Double, _ y: (Double) -> Double) {
        let bw = min(slot * 0.6, 26)
        for i in 0..<n {
            let v = p.list.map { i < $0.vals.count ? $0.vals[i] : nil }, l = v.compactMap { $0 }
            guard let hi = l.max(), let lo = l.min() else { continue }
            let x = mid(i)
            g.setStrokeColor(ink.cg); g.setLineWidth(1.3); g.strokeLineSegments(between: [CGPoint(x: x, y: y(hi)), CGPoint(x: x, y: y(lo))])
            if p.bars, let a = v.first ?? nil, let e = v.last ?? nil {
                let c = e >= a ? p.up ?? .white : p.down ?? RGBA(hex: "404040")!, q = CGRect(x: x - bw / 2, y: min(y(a), y(e)), width: bw, height: max(1, abs(y(a) - y(e))))
                g.setFillColor(c.cg); g.fill(q); g.setStrokeColor(ink.cg); g.setLineWidth(0.8); g.stroke(q)
            } else {
                for (k, s) in p.list.enumerated() where s.dash || s.dots > 0 {
                    guard let e = v[k] else { continue }
                    g.setStrokeColor(s.color.cg); g.setLineWidth(2.2); g.strokeLineSegments(between: [CGPoint(x: x - bw * 0.3, y: y(e)), CGPoint(x: x + bw * 0.3, y: y(e))])
                }
            }
        }
    }

    // MARK: Поверхность

    typealias Scale = (lo: Double, hi: Double, step: Double)
    func heights(_ p: Plot, _ count: Double) -> Scale {
        let v = p.list.flatMap { $0.vals.compactMap { $0 } }
        return ChartArt.scale(min(0, v.min() ?? 0), v.max() ?? 1, lows[0], highs[0], steps[0], count)
    }
    /// Пояса высот: у каждого свой цвет
    func bands(_ a: Scale) -> [(name: String, color: RGBA)] {
        let n = min(24, max(1, Int(((a.hi - a.lo) / a.step).rounded()))), code = codes[0].isEmpty ? plots[0].list.first?.code ?? "" : codes[0]
        return (0..<n).map { i in
            let base = i < plots[0].list.count ? plots[0].list[i].color : ChartArt.tone(plots[0].list[i % plots[0].list.count].color, i / plots[0].list.count % 2 == 0 ? 1.3 : 0.75)
            return (name: value(a.lo + a.step * Double(i), code) + " – " + value(a.lo + a.step * Double(i + 1), code), color: base)
        }
    }
    func drawSurface(_ g: CGContext, _ p: Plot, _ z: Double, _ l0: Double, _ t0: Double, _ r0: Double, _ b0: Double) {
        let m = p.list.count, n = p.list.map { $0.vals.count }.max() ?? 0
        guard m > 1, n > 1 else { text(T("В диаграмме нет данных"), (l0 + r0) / 2, (t0 + b0) / 2, 0.5, z, on: g); return }
        let a = heights(p, 6), tones = bands(a).map { $0.color }, cats = p.list.first { !$0.cats.isEmpty }?.cats ?? []
        func v(_ i: Int, _ k: Int) -> Double { i < p.list[k].vals.count ? p.list[k].vals[i] ?? 0 : 0 }
        /// Высота между узлами сетки
        func mix(_ x: Double, _ y: Double) -> Double {
            let i = min(n - 2, max(0, Int(x))), k = min(m - 2, max(0, Int(y))), u = x - Double(i), w = y - Double(k)
            let near = v(i, k) * (1 - u) + v(i + 1, k) * u, far = v(i, k + 1) * (1 - u) + v(i + 1, k + 1) * u
            return near * (1 - w) + far * w
        }
        func tone(_ h: Double) -> RGBA { tones[min(tones.count - 1, max(0, Int(((h - a.lo) / a.step + 1e-9).rounded(.down))))] }
        let rows = (p.list.map { wide($0.name, z) }.max() ?? 0) + z * 0.7, hair = RGBA(r: ink.r, g: ink.g, b: ink.b, a: 0.22)
        let left = p.solid ? (stride(from: a.lo, through: a.hi + a.step * 0.001, by: a.step).map { wide(value($0, p.list[0].code), z) }.max() ?? 0) + z * 0.8 : z * 0.6
        let l = l0 + left, b = b0 - z * 1.7, r = r0 - min((r0 - l0) * 0.25, rows), t = t0 + z * 0.6
        guard r - l > 20, b - t > 20 else { return }
        let dx = p.solid ? (r - l) * 0.3 : 0, dy = p.solid ? (b - t) * 0.32 : b - t, w = r - l - dx, h = p.solid ? b - t - dy : 0
        func at(_ x: Double, _ y: Double, _ q: Double) -> CGPoint { let u = x / Double(n - 1), k = y / Double(m - 1); return CGPoint(x: l + u * w + k * dx, y: b - k * dy - (q - a.lo) / (a.hi - a.lo) * h) }
        func rule(_ p: CGPoint, _ q: CGPoint, _ c: RGBA, _ w: Double = 0.8) { g.setStrokeColor(c.cg); g.setLineWidth(CGFloat(w)); g.strokeLineSegments(between: [p, q]) }
        if p.solid {
            var x = a.lo
            while x <= a.hi + a.step * 0.001 {
                rule(at(0, 0, x), at(0, Double(m - 1), x), hair); rule(at(0, Double(m - 1), x), at(Double(n - 1), Double(m - 1), x), hair)
                if !bare[0] { text(value(x, codes[0].isEmpty ? p.list[0].code : codes[0]), l - z * 0.45, Double(at(0, 0, x).y), 1, z, on: g) }
                x += a.step
            }
        }
        // Клетка делится мельче, чтобы граница поясов шла ровно; больших таблиц хватает и крупных
        let part = max(1, min(p.solid ? 8 : 12, Int((26_000 / Double(n * m)).squareRoot())))
        if p.wire {
            if p.solid {
                func path(_ f: (Double) -> CGPoint, _ q: (Double) -> Double, _ end: Int) {
                    let k = end * part
                    for i in 0..<k { let u = Double(i) / Double(part), w = Double(i + 1) / Double(part); rule(f(u), f(w), tone((q(u) + q(w)) / 2), 1.3) }
                }
                for k in 0..<m { path({ at($0, Double(k), mix($0, Double(k))) }, { mix($0, Double(k)) }, n - 1) }
                for i in 0..<n { path({ at(Double(i), $0, mix(Double(i), $0)) }, { mix(Double(i), $0) }, m - 1) }
            } else {
                for i in 0..<n { rule(at(Double(i), 0, a.lo), at(Double(i), Double(m - 1), a.lo), hair) }
                for k in 0..<m { rule(at(0, Double(k), a.lo), at(Double(n - 1), Double(k), a.lo), hair) }
                // Линии равной высоты
                for (o, c) in tones.enumerated() where o > 0 {
                    let q = a.lo + a.step * Double(o)
                    for i in 0..<((n - 1) * part) { for k in 0..<((m - 1) * part) {
                        let s = 1 / Double(part), x = Double(i) * s, y = Double(k) * s
                        let e = [(x, y), (x + s, y), (x + s, y + s), (x, y + s)].map { (x: $0.0, y: $0.1, h: mix($0.0, $0.1)) }
                        var hit: [CGPoint] = []
                        for j in 0..<4 { let f = e[j], t = e[(j + 1) % 4]; if (f.h < q) != (t.h < q) { let d = (q - f.h) / (t.h - f.h); hit.append(at(f.x + (t.x - f.x) * d, f.y + (t.y - f.y) * d, a.lo)) } }
                        if hit.count >= 2 { rule(hit[0], hit[1], c, 1.6) }
                        if hit.count == 4 { rule(hit[2], hit[3], c, 1.6) }
                    } }
                }
            }
        } else {
            let s = 1 / Double(part)
            for k in (0..<((m - 1) * part)).reversed() { for i in 0..<((n - 1) * part) {
                let x = Double(i) * s, y = Double(k) * s, q = [mix(x, y), mix(x + s, y), mix(x + s, y + s), mix(x, y + s)], mean = (q[0] + q[1] + q[2] + q[3]) / 4
                // Склон, обращённый от света, темнее
                let lean = p.solid ? max(-0.16, min(0.16, (q[0] - q[1]) / max(1e-12, a.hi - a.lo) / s * 0.25)) : 0, c = ChartArt.tone(tone(mean), 1 + lean)
                area(g, [at(x, y, q[0]), at(x + s, y, q[1]), at(x + s, y + s, q[2]), at(x, y + s, q[3])], c, rim: c)
            } }
            let mesh = RGBA(r: 0, g: 0, b: 0, a: 0.25)
            for k in 0..<m { for i in 0..<(n - 1) { rule(at(Double(i), Double(k), v(i, k)), at(Double(i + 1), Double(k), v(i + 1, k)), mesh, 0.6) } }
            for i in 0..<n { for k in 0..<(m - 1) { rule(at(Double(i), Double(k), v(i, k)), at(Double(i), Double(k + 1), v(i, k + 1)), mesh, 0.6) } }
        }
        if !catBare {
            let names = (0..<n).map { $0 < cats.count ? cats[$0] : String($0 + 1) }, step = w / Double(n - 1), every = max(1, Int((((names.map { wide($0, z) }.max() ?? 0) + z * 0.6) / max(1, step)).rounded(.up)))
            for i in stride(from: 0, to: n, by: every) { text(names[i], Double(at(Double(i), 0, a.lo).x), b + z * 0.95, 0.5, z, part: .cat(i), on: g) }
        }
        let skip = max(1, Int((z * 1.25 / max(1, dy / Double(m - 1))).rounded(.up)))
        for k in stride(from: 0, to: m, by: skip) { let q = at(Double(n - 1), Double(k), a.lo); text(cut(p.list[k].name, r0 - Double(q.x) - z * 0.5, z), Double(q.x) + z * 0.45, Double(q.y), 0, z, on: g) }
    }
}
