// Узнаёт в нарисованном от руки фигуру и проводит её ровно.
import AppKit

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
        for i in 1..<(p.count - 1) { let d = InkKit.distance(p[i], p[0], p[p.count - 1]); if d > far { far = d; k = i } }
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
        let bend = p.map { InkKit.distance($0, p[0], p[n - 1]) }.max() ?? 0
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
        guard l > 4, let tip = p.max(by: { InkKit.distance($0, a, b) < InkKit.distance($1, a, b) }) else { return nil }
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

    /// Та же фигура ровными линиями
    static func ideal(_ f: Found, _ b: InkBrush) -> [InkTrace] {
        func line(_ l: [CGPoint]) -> InkTrace { InkTrace(pts: l.map { InkPoint($0) }, brush: b) }
        /// Углы остаются острыми: у повторённой точки кривая пера не скругляется
        func sharp(_ v: [CGPoint]) -> InkTrace { line(v.flatMap { [$0, $0] }) }
        switch f {
        case .line(let a0, let z0, let arrow):
            let (a, z) = level(a0, z0), long = gap(a, z)
            guard arrow, long > 1 else { return [line([a, z])] }
            let back = atan2(Double(a.y - z.y), Double(a.x - z.x)), k = min(long * 0.35, max(9, b.width * 5))
            func whisker(_ s: Double) -> CGPoint { P(Double(z.x) + cos(back + s) * k, Double(z.y) + sin(back + s) * k) }
            return [line([a, z]), sharp([whisker(0.45), z, whisker(-0.45)])]
        case .polygon(let v): return [sharp(v + [v[0]])]
        case .preset(let name, let q, let adj):
            let m = q.transform(flip: true)
            func at(_ x: Double, _ y: Double) -> CGPoint { P(q.x + q.w * x, q.y + q.h * y).applying(m) }
            switch name {
            case "ellipse": return [line((0...72).map { (i: Int) -> CGPoint in let a = Double(i) / 36 * .pi; return at(0.5 + cos(a) / 2, 0.5 + sin(a) / 2) })]
            case "diamond": return [sharp([at(0.5, 0), at(1, 0.5), at(0.5, 1), at(0, 0.5), at(0.5, 0)])]
            case "triangle": let k = Double(adj ?? 50000) / 100000; return [sharp([at(k, 0), at(1, 1), at(0, 1), at(k, 0)])]
            default: return [sharp([at(0, 0), at(1, 0), at(1, 1), at(0, 1), at(0, 0)])]
            }
        }
    }
}
