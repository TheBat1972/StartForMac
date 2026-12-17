import CoreGraphics

// ════════════════════════════════════════════════════════════════════════════════
//  РАСПОЗНАВАНИЕ ФИГУР
// ════════════════════════════════════════════════════════════════════════════════
//
//  Нарисованный контур сравнивается с идеальными фигурами. Если какая-то подходит
//  достаточно близко — вместо наброска ставится ровная фигура ТОГО ЖЕ размера и на том же месте
//  (та же площадь, тот же центр). Не подошла ни одна — рисунок «дотягивается» до ровной фигуры
//  из прямых отрезков и дуг: углы остаются углами, прямые стороны выпрямляются, изгибы
//  становятся дугами окружности (горки, крюки, «чашки», кляксы). От руки фигуры не остаются.
//
//  Выключить фигуру — уберите её из `enabled`. Например, без звезды и капсулы:
//      static var enabled: Set<Kind> = Set(Kind.allCases).subtracting([.star, .capsule])
//  Выключенная фигура не подставляется — рисунок «дотягивается» до прямых и дуг.
//
//  Пороги:
//   • maxMeanError — насколько в среднем рисунок может отклоняться от фигуры (доля её размера).
//     Больше — распознаётся охотнее (и чаще ошибочно), меньше — строже.
//   • maxDeviation — наибольшее отклонение в одной точке. Не даёт выпрямить настоящую дугу.

enum ShapeRecognizer {

    enum Kind: CaseIterable {
        case circle, oval, capsule, semicircle
        case equilateral, rightTriangle, isosceles, triangle
        case square, rectangle, rhombus, parallelogram, trapezoid, quad
        case pentagon, hexagon, star
        case orthogonal          // «Г», «П», «Т» и другие многоугольники с прямыми углами
        case custom              // любая другая: прямые стороны и дуги
    }

    // капсула выключена: «палка с круглыми концами» вела себя в физике непредсказуемо
    static var enabled: Set<Kind> = Set(Kind.allCases).subtracting([.capsule])
    static let maxMeanError: CGFloat = 0.05
    static let maxDeviation: CGFloat = 0.13

    struct Result {
        let kind: Kind
        let outline: [CGPoint]   // в координатах сцены, обход против часовой
        /// Гладкая фигура (круг, овал, капсула, полукруг) — физика собирается «веером» из центра.
        var isRound: Bool { [.circle, .oval, .capsule, .semicircle].contains(kind) }
    }

    // MARK: - Главная функция

    static func recognize(_ raw: [CGPoint]) -> Result? {
        guard raw.count >= 8 else { return nil }
        var rs = resample(raw, count: 64)
        if Geo.signedArea(rs) < 0 { rs.reverse() }
        let area = Geo.signedArea(rs)
        guard area > 100 else { return nil }
        let L = sqrt(area)
        let C = Geo.centroid(rs)

        var best: (score: CGFloat, kind: Kind, outline: [CGPoint])?
        func add(_ kind: Kind?, _ outline: [CGPoint]?, penalty: CGFloat = 0) {
            guard let kind, var o = outline, enabled.contains(kind), o.count >= 3,
                  abs(Geo.signedArea(o)) > 1 else { return }
            let round: Set<Kind> = [.circle, .oval, .capsule]
            if !round.contains(kind) { o = snapEdges(fitArea(o, area: area, center: C)) }
            o = fitArea(o, area: area, center: C)
            let e = error(rs, o, L) + penalty
            if e < (best?.score ?? .infinity) { best = (e, kind, o) }
        }

        // круг / овал / капсула — по главным осям (PCA)
        let n = CGFloat(rs.count)
        let mx = rs.reduce(0) { $0 + $1.x } / n, my = rs.reduce(0) { $0 + $1.y } / n
        var cxx: CGFloat = 0, cyy: CGFloat = 0, cxy: CGFloat = 0
        for q in rs { cxx += (q.x - mx) * (q.x - mx); cyy += (q.y - my) * (q.y - my); cxy += (q.x - mx) * (q.y - my) }
        cxx /= n; cyy /= n; cxy /= n
        let th = 0.5 * atan2(2 * cxy, cxx - cyy)
        let co = cos(th), si = sin(th)
        var su: CGFloat = 0, sv: CGFloat = 0
        for q in rs {
            let u = (q.x - mx) * co + (q.y - my) * si, v = -(q.x - mx) * si + (q.y - my) * co
            su += u * u; sv += v * v
        }
        let a = sqrt(2 * su / n), b = max(sqrt(2 * sv / n), 0.001)
        if a / b < 1.15 {
            add(.circle, ellipse(C, 1, 1, 0))
        } else {
            let th2 = snapAngle(th)
            for f in [0.8, 0.85, 0.9, 0.95, 1.0, 1.05, 1.1, 1.15, 1.2] as [CGFloat] {
                add(.oval, ellipse(C, a, b * f, th2))
            }
        }
        add(.capsule, capsule(rs, mx, my, th), penalty: 0.004)

        // многоугольники — упрощаем контур с разной точностью
        var seen = Set<Int>()
        for k in [0.03, 0.045, 0.06, 0.09, 0.13] as [CGFloat] {
            let p = dropFlat(Geo.simplifyClosed(rs, eps: k * L))
            guard !seen.contains(p.count) else { continue }
            seen.insert(p.count)
            switch p.count {
            case 3:
                let t = triangle(p); add(t.0, t.1)
            case 4:
                let q = quad(p); add(q?.0, q?.1)
                for i in 0..<4 {
                    var t3 = p; t3.remove(at: i)
                    let t = triangle(t3); add(t.0, t.1, penalty: 0.004)
                }
            case 5, 6:
                let r = regular(p); add(r?.0, r?.1, penalty: 0.003)
            default: break
            }
            if p.count == 10 { let s = star(p); add(s?.0, s?.1) }
            if p.count >= 6 && p.count <= 12 && p.count % 2 == 0 { let o = orthogonal(p); add(o?.0, o?.1) }
            if p.count >= 4 { let s = semicircle(rs, p, L); add(s?.0, s?.1, penalty: 0.002) }
        }

        // контур нарисованной линии — ровная фигура не должна выходить за него
        let drawn = Geo.simplifyClosed(raw, eps: 1.5)
        // известная фигура — только если влезает в линию почти без уменьшения (иначе она «не та»)
        if let b0 = best, b0.score < maxMeanError, let o = fitInside(b0.outline, drawn: drawn, minScale: 0.9) {
            return Result(kind: b0.kind, outline: o)
        }
        // ни одна известная фигура не подошла — выпрямляем и скругляем то, что нарисовано
        // там, где она выступает за линию, точки подтягиваются к линии — размер остаётся прежним
        if let b = beautify(raw, L: L, area: area, center: C), let o = pullInside(b, drawn: drawn) {
            return Result(kind: .custom, outline: o)
        }
        // крайний случай — только прямые стороны точно по рисунку
        var p = dropFlat(Geo.simplifyClosed(rs, eps: 0.02 * L))
        if Geo.signedArea(p) < 0 { p.reverse() }
        guard p.count >= 3, Geo.isSimple(p), let o = pullInside(p, drawn: drawn) else { return nil }
        return Result(kind: .custom, outline: o)
    }

    // MARK: - Не выходить за нарисованную линию

    /// Допуск: насколько ровная фигура может выступить за линию игрока (толщина мелового штриха).
    static let outsideTolerance: CGFloat = 3

    /// Если фигура где-то выступает за нарисованную линию — уменьшаем её вокруг центра, пока не поместится.
    private static func fitInside(_ raw: [CGPoint], drawn: [CGPoint], minScale: CGFloat) -> [CGPoint]? {
        var o = raw
        if Geo.signedArea(o) < 0 { o.reverse() }
        guard drawn.count >= 3 else { return o }
        if inside(o, drawn) { return o }
        let c = Geo.centroid(o)
        func scaled(_ k: CGFloat) -> [CGPoint] { o.map { CGPoint(x: c.x + ($0.x - c.x) * k, y: c.y + ($0.y - c.y) * k) } }
        var lo: CGFloat = minScale, hi: CGFloat = 1
        guard inside(scaled(lo), drawn) else { return nil }
        for _ in 0..<10 {
            let m = (lo + hi) / 2
            if inside(scaled(m), drawn) { lo = m } else { hi = m }
        }
        return scaled(lo)
    }

    /// Выступающие за линию участки подтягиваем к самой линии (только там, где выступают).
    private static func pullInside(_ raw: [CGPoint], drawn: [CGPoint]) -> [CGPoint]? {
        var o = raw
        if Geo.signedArea(o) < 0 { o.reverse() }
        guard drawn.count >= 3 else { return o }
        if inside(o, drawn) { return o }
        var out: [CGPoint] = []
        for i in o.indices {
            let a = o[i], b = o[(i + 1) % o.count]
            let steps = max(1, Int(Geo.dist(a, b) / 5))
            for k in 0..<steps {
                let t = CGFloat(k) / CGFloat(steps)
                var q = CGPoint(x: a.x + (b.x - a.x) * t, y: a.y + (b.y - a.y) * t)
                if !Geo.pointInPolygon(q, drawn) {
                    // ближайшая точка нарисованной линии
                    var best = CGFloat.infinity, proj = q
                    for j in drawn.indices {
                        let s0 = drawn[j], s1 = drawn[(j + 1) % drawn.count]
                        let dx = s1.x - s0.x, dy = s1.y - s0.y, l2 = dx * dx + dy * dy
                        let u = l2 > 1e-6 ? max(0, min(1, ((q.x - s0.x) * dx + (q.y - s0.y) * dy) / l2)) : 0
                        let pr = CGPoint(x: s0.x + dx * u, y: s0.y + dy * u)
                        let d = Geo.dist(q, pr)
                        if d < best { best = d; proj = pr }
                    }
                    if best > outsideTolerance { q = proj }
                }
                if let l = out.last, Geo.dist(l, q) < 0.8 { continue }
                out.append(q)
            }
        }
        if out.count > 2, let f = out.first, let l = out.last, Geo.dist(f, l) < 0.8 { out.removeLast() }
        // упрощаем лишние точки на прямых участках, не уходя от результата дальше 0.7 pt
        var res = Geo.simplifyClosed(out, eps: 0.7)
        if Geo.signedArea(res) < 0 { res.reverse() }
        if res.count >= 3, Geo.isSimple(res), abs(Geo.signedArea(res)) > 100 { return res }
        return fitInside(o, drawn: drawn, minScale: 0.85)     // не вышло — немного уменьшаем целиком
    }

    /// Все точки контура (и промежуточные на сторонах) — внутри линии или не дальше допуска от неё.
    private static func inside(_ o: [CGPoint], _ drawn: [CGPoint]) -> Bool {
        for i in o.indices {
            let a = o[i], b = o[(i + 1) % o.count]
            let steps = max(1, Int(Geo.dist(a, b) / 6))
            for k in 0..<steps {
                let t = CGFloat(k) / CGFloat(steps)
                let q = CGPoint(x: a.x + (b.x - a.x) * t, y: a.y + (b.y - a.y) * t)
                if Geo.pointInPolygon(q, drawn) { continue }
                var d = CGFloat.infinity
                for j in drawn.indices { d = min(d, Geo.segmentDistance(q, drawn[j], drawn[(j + 1) % drawn.count])) }
                if d > outsideTolerance { return false }
            }
        }
        return true
    }

    // MARK: - «Дотягивание» любой фигуры: прямые отрезки и дуги

    private enum Piece { case line(CGPoint, CGPoint), arc(CGPoint, CGPoint, CGPoint) }   // arc: начало, середина, конец

    private static func beautify(_ raw: [CGPoint], L: CGFloat, area: CGFloat, center C: CGPoint) -> [CGPoint]? {
        var rs = resample(raw, count: 96)
        if Geo.signedArea(rs) < 0 { rs.reverse() }
        let n = rs.count
        var cs = corners(rs)
        if cs.count < 2 {        // углов нет — гладкая фигура, режем на дуги равными кусками
            let s0 = cs.first ?? 0
            cs = cs.isEmpty ? [0, n / 4, n / 2, 3 * n / 4] : [s0, (s0 + n / 3) % n, (s0 + 2 * n / 3) % n].sorted()
        }
        var pieces: [Piece] = []
        for j in cs.indices {
            let i0 = cs[j], i1 = cs[(j + 1) % cs.count]
            let end = i1 > i0 ? i1 : i1 + n
            let seg = (i0...end).map { rs[$0 % n] }
            pieces += fitPiece(seg, L: L, depth: 0)
        }
        var o = snapPieces(pieces)
        guard o.count >= 3 else { return nil }
        o = fitArea(o, area: area, center: C)
        if !Geo.isSimple(o) {
            // запасной вариант — только прямые стороны
            var p = dropFlat(Geo.simplifyClosed(rs, eps: 0.04 * L))
            guard p.count >= 3 else { return nil }
            p = fitArea(snapEdges(p), area: area, center: C)
            guard Geo.isSimple(p) else { return nil }
            o = p
        }
        return o
    }

    /// Углы — места резкого поворота линии (больше 40° на коротком отрезке).
    private static func corners(_ rs: [CGPoint], k: Int = 3, threshold: CGFloat = 40) -> [Int] {
        let n = rs.count
        let t: [CGFloat] = (0..<n).map { i in
            let a = rs[(i - k + n) % n], b = rs[i], c = rs[(i + k) % n]
            let v1 = b - a, v2 = c - b
            return abs(atan2(v1.x * v2.y - v1.y * v2.x, v1.x * v2.x + v1.y * v2.y) * 180 / .pi)
        }
        var out: [Int] = []
        for i in 0..<n where t[i] > threshold && (-k...k).allSatisfy({ t[i] >= t[(i + $0 + n) % n] }) {
            if let l = out.last, (i - l + n) % n <= k { continue }
            out.append(i)
        }
        if out.count > 1, let f = out.first, let l = out.last, (f - l + n) % n <= k { out.removeLast() }
        return out
    }

    /// Кусок от угла до угла: прямая, дуга или (если изгиб сложный) два куска поменьше.
    private static func fitPiece(_ seg: [CGPoint], L: CGFloat, depth: Int) -> [Piece] {
        guard let a = seg.first, let b = seg.last else { return [] }
        let ch = Geo.dist(a, b)
        guard seg.count >= 3, ch >= 1 else { return [.line(a, b)] }
        let devs = seg.dropFirst().dropLast().map { q in ((b.x - a.x) * (q.y - a.y) - (b.y - a.y) * (q.x - a.x)) / ch }
        guard let mi = devs.indices.max(by: { abs(devs[$0]) < abs(devs[$1]) }) else { return [.line(a, b)] }
        let s = devs[mi]
        if abs(s) < max(0.08 * ch, 0.03 * L) { return [.line(a, b)] }
        // дуга: подбираем глубину изгиба, при которой дуга ближе всего к рисунку
        let nrm = CGPoint(x: -(b.y - a.y) / ch, y: (b.x - a.x) / ch), mid = (a + b) * 0.5
        var bestE = CGFloat.infinity, bestM = mid
        for f in [0.5, 0.6, 0.7, 0.8, 0.9, 1.0, 1.1, 1.25, 1.4] as [CGFloat] {
            let m = mid + nrm * (s * f)
            let arc = arcPoints(a, m, b, count: 16)
            var e: CGFloat = 0
            for q in seg {
                var d = CGFloat.infinity
                for i in 0..<(arc.count - 1) { d = min(d, Geo.segmentDistance(q, arc[i], arc[i + 1])) }
                e += d
            }
            e /= CGFloat(seg.count)
            if e < bestE { bestE = e; bestM = m }
        }
        let sameSide = devs.allSatisfy { $0 * s >= -0.03 * L }
        if bestE < max(0.03 * L, 0.02 * ch) && sameSide { return [.arc(a, bestM, b)] }
        if depth < 2 {
            let k = mi + 1
            return fitPiece(Array(seg[0...k]), L: L, depth: depth + 1) + fitPiece(Array(seg[k...]), L: L, depth: depth + 1)
        }
        return [.line(a, b)]
    }

    /// Почти горизонтальные и вертикальные стороны — ровно; затем контур по точкам.
    private static func snapPieces(_ pieces: [Piece]) -> [CGPoint] {
        let n = pieces.count
        var P: [CGPoint] = pieces.map { piece -> CGPoint in
            switch piece {
            case let .line(a, _): return a
            case let .arc(a, _, _): return a
            }
        }
        for i in 0..<n {
            guard case .line = pieces[i] else { continue }
            let a = P[i], b = P[(i + 1) % n]
            let ang = mod(atan2(b.y - a.y, b.x - a.x) * 180 / .pi, 180)
            if min(ang, 180 - ang) < 7 {
                let y = (a.y + b.y) / 2; P[i].y = y; P[(i + 1) % n].y = y
            } else if abs(ang - 90) < 7 {
                let x = (a.x + b.x) / 2; P[i].x = x; P[(i + 1) % n].x = x
            }
        }
        var out: [CGPoint] = []
        for i in 0..<n {
            let a = P[i], b = P[(i + 1) % n]
            switch pieces[i] {
            case .line:
                out.append(a)
            case let .arc(oa, om, ob):
                // та же глубина изгиба относительно новой хорды
                let ch = max(Geo.dist(oa, ob), 1)
                let sag = ((ob.x - oa.x) * (om.y - oa.y) - (ob.y - oa.y) * (om.x - oa.x)) / ch
                let t = ((om.x - oa.x) * (ob.x - oa.x) + (om.y - oa.y) * (ob.y - oa.y)) / (ch * ch)
                let nch = max(Geo.dist(a, b), 1)
                let u = CGPoint(x: (b.x - a.x) / nch, y: (b.y - a.y) / nch)
                let m = CGPoint(x: a.x + u.x * nch * t - u.y * sag * nch / ch, y: a.y + u.y * nch * t + u.x * sag * nch / ch)
                out += arcPoints(a, m, b, count: 10).dropLast()
            }
        }
        // убрать совпадающие соседние точки
        var clean: [CGPoint] = []
        for p in out where clean.last.map({ Geo.dist($0, p) >= 0.5 }) ?? true { clean.append(p) }
        if clean.count > 2, let f = clean.first, let l = clean.last, Geo.dist(f, l) < 0.5 { clean.removeLast() }
        return clean
    }

    /// Дуга окружности через три точки (начало, точка на дуге, конец).
    private static func arcPoints(_ a: CGPoint, _ m: CGPoint, _ b: CGPoint, count n: Int) -> [CGPoint] {
        let d = 2 * (a.x * (m.y - b.y) + m.x * (b.y - a.y) + b.x * (a.y - m.y))
        guard abs(d) > 1e-6 else { return [a, b] }
        let a2 = a.x * a.x + a.y * a.y, m2 = m.x * m.x + m.y * m.y, b2 = b.x * b.x + b.y * b.y
        let c = CGPoint(x: (a2 * (m.y - b.y) + m2 * (b.y - a.y) + b2 * (a.y - m.y)) / d,
                        y: (a2 * (b.x - m.x) + m2 * (a.x - b.x) + b2 * (m.x - a.x)) / d)
        let R = Geo.dist(a, c)
        let a0 = atan2(a.y - c.y, a.x - c.x), am = atan2(m.y - c.y, m.x - c.x), a1 = atan2(b.y - c.y, b.x - c.x)
        let d1 = mod(a1 - a0, 2 * .pi), dm = mod(am - a0, 2 * .pi)
        let sweep = dm < d1 ? d1 : d1 - 2 * .pi
        return (0...n).map { i in
            let t = a0 + sweep * CGFloat(i) / CGFloat(n)
            return CGPoint(x: c.x + R * cos(t), y: c.y + R * sin(t))
        }
    }

    // MARK: - Оценка и подгонка

    /// Среднее расстояние точек рисунка до контура фигуры (доля размера); +1, если где-то отклонение велико.
    private static func error(_ rs: [CGPoint], _ o: [CGPoint], _ L: CGFloat) -> CGFloat {
        var sum: CGFloat = 0, mx: CGFloat = 0
        for q in rs {
            var d = CGFloat.infinity
            for i in o.indices { d = min(d, Geo.segmentDistance(q, o[i], o[(i + 1) % o.count])) }
            sum += d; mx = max(mx, d)
        }
        let m = sum / CGFloat(rs.count) / L
        return mx / L < maxDeviation ? m : m + 1
    }

    /// Та же площадь и тот же центр, что у рисунка.
    private static func fitArea(_ raw: [CGPoint], area: CGFloat, center C: CGPoint) -> [CGPoint] {
        var o = raw
        if Geo.signedArea(o) < 0 { o.reverse() }
        let c = Geo.centroid(o)
        let s = sqrt(abs(area) / max(abs(Geo.signedArea(o)), 0.001))
        return o.map { CGPoint(x: C.x + ($0.x - c.x) * s, y: C.y + ($0.y - c.y) * s) }
    }

    /// Сторона почти горизонтальна или вертикальна (±7°) — доворачиваем ровно.
    private static func snapEdges(_ o: [CGPoint], tol: CGFloat = 7) -> [CGPoint] {
        var bestD: CGFloat?
        for i in o.indices {
            let a = o[i], b = o[(i + 1) % o.count]
            let ang = atan2(b.y - a.y, b.x - a.x) * 180 / .pi
            let d = mod(ang + 45, 90) - 45
            if abs(d) < tol && (bestD == nil || abs(d) < abs(bestD!)) { bestD = d }
        }
        guard let d = bestD else { return o }
        return rotate(o, around: Geo.centroid(o), by: -d * .pi / 180)
    }

    private static func snapAngle(_ th: CGFloat, tol: CGFloat = 8) -> CGFloat {
        let d = mod(th * 180 / .pi + 45, 90) - 45
        return abs(d) < tol ? th - d * .pi / 180 : th
    }

    // MARK: - Фигуры

    private static func ellipse(_ c: CGPoint, _ a: CGFloat, _ b: CGFloat, _ th: CGFloat, n: Int = 48) -> [CGPoint] {
        (0..<n).map { i in
            let t = 2 * CGFloat.pi * CGFloat(i) / CGFloat(n)
            return CGPoint(x: c.x + a * cos(t) * cos(th) - b * sin(t) * sin(th),
                           y: c.y + a * cos(t) * sin(th) + b * sin(t) * cos(th))
        }
    }

    private static func triangle(_ raw: [CGPoint]) -> (Kind, [CGPoint]) {
        let p = ccw(raw)
        let A = interiorAngles(p)
        if A.allSatisfy({ abs($0 - 60) < 12 }) {
            let c = Geo.centroid(p)
            let R = p.reduce(0) { $0 + Geo.dist($1, c) } / 3
            let a0 = atan2(p[0].y - c.y, p[0].x - c.x)
            return (.equilateral, (0..<3).map { k in
                let a = a0 + 2 * .pi * CGFloat(k) / 3
                return CGPoint(x: c.x + R * cos(a), y: c.y + R * sin(a))
            })
        }
        for i in 0..<3 where abs(A[i] - 90) < 10 {
            let R = p[i], P = p[(i + 1) % 3], Q = p[(i + 2) % 3]
            let d1 = norm(P - R), d2 = norm(Q - R)
            let bs = norm(d1 + d2)
            let ba = atan2(bs.y, bs.x), a1 = atan2(d1.y, d1.x)
            let s: CGFloat = sin(a1 - ba) > 0 ? 1 : -1
            let n1 = CGPoint(x: cos(ba + s * .pi / 4), y: sin(ba + s * .pi / 4))
            let n2 = CGPoint(x: cos(ba - s * .pi / 4), y: sin(ba - s * .pi / 4))
            return (.rightTriangle, [R, R + n1 * Geo.dist(P, R), R + n2 * Geo.dist(Q, R)])
        }
        for i in 0..<3 {
            let j = (i + 1) % 3, k = (i + 2) % 3
            guard abs(A[j] - A[k]) < 8 else { continue }
            let ap = p[i], B = p[j], C = p[k]
            let M = (B + C) * 0.5
            let d = norm(M - ap), H = Geo.dist(M, ap), h = Geo.dist(B, C) / 2
            let pr = CGPoint(x: -d.y, y: d.x)
            return (.isosceles, [ap, ap + d * H + pr * h, ap + d * H - pr * h])
        }
        return (.triangle, p)
    }

    private static func quad(_ raw: [CGPoint]) -> (Kind, [CGPoint])? {
        var p = ccw(raw)
        guard isConvex(p) else { return nil }
        let A = interiorAngles(p)
        if A.allSatisfy({ abs($0 - 90) < 15 }) {
            let phi = dominantOrientation(p)
            let c = Geo.centroid(p)
            var w = (Geo.dist(p[0], p[1]) + Geo.dist(p[2], p[3])) / 2
            var h = (Geo.dist(p[1], p[2]) + Geo.dist(p[3], p[0])) / 2
            let e0 = atan2(p[1].y - p[0].y, p[1].x - p[0].x)
            let ang = phi + (((e0 - phi) / (.pi / 2)).rounded()) * .pi / 2
            var kind = Kind.rectangle
            if abs(w - h) / max(w, h) < 0.12 { w = (w + h) / 2; h = w; kind = .square }
            let box = [CGPoint(x: -w / 2, y: -h / 2), CGPoint(x: w / 2, y: -h / 2),
                       CGPoint(x: w / 2, y: h / 2), CGPoint(x: -w / 2, y: h / 2)]
            return (kind, box.map { CGPoint(x: c.x + $0.x * cos(ang) - $0.y * sin(ang),
                                            y: c.y + $0.x * sin(ang) + $0.y * cos(ang)) })
        }
        let e = (0..<4).map { i in direction(p[i], p[(i + 1) % 4]) }
        let par02 = angleDiff180(e[0], e[2]) < 10, par13 = angleDiff180(e[1], e[3]) < 10
        if par02 && par13 {
            let c = (p[0] + p[1] + p[2] + p[3]) * 0.25
            var a = ((p[1] - p[0]) + (p[2] - p[3])) * 0.5
            var b = ((p[3] - p[0]) + (p[2] - p[1])) * 0.5
            let la = len(a), lb = len(b)
            var kind = Kind.parallelogram
            if abs(la - lb) / max(la, lb) < 0.12 {
                let m = (la + lb) / 2; a = a * (m / la); b = b * (m / lb); kind = .rhombus
            }
            let v0 = c - (a + b) * 0.5
            return (kind, [v0, v0 + a, v0 + a + b, v0 + b])
        }
        if par02 || par13 {
            if par13 { p = Array(p[1...]) + [p[0]] }       // параллельная пара — стороны 0 и 2
            let d = norm(norm(p[1] - p[0]) + norm(p[2] - p[3]))
            let m0 = (p[0] + p[1]) * 0.5, m2 = (p[2] + p[3]) * 0.5
            let s1 = p[2] - p[1], s3 = p[0] - p[3]
            guard let v0 = intersect(m0, d, p[3], s3), let v1 = intersect(m0, d, p[1], s1),
                  let v2 = intersect(m2, d, p[1], s1), let v3 = intersect(m2, d, p[3], s3) else { return (.quad, p) }
            return (.trapezoid, [v0, v1, v2, v3])
        }
        return (.quad, p)
    }

    private static func regular(_ raw: [CGPoint]) -> (Kind, [CGPoint])? {
        let p = ccw(raw), n = p.count
        guard isConvex(p) else { return nil }
        let target = CGFloat(n - 2) * 180 / CGFloat(n)
        let sides = (0..<n).map { Geo.dist(p[$0], p[($0 + 1) % n]) }
        let m = sides.reduce(0, +) / CGFloat(n)
        guard interiorAngles(p).allSatisfy({ abs($0 - target) < 15 }),
              sides.allSatisfy({ abs($0 - m) / m < 0.3 }) else { return nil }
        let c = Geo.centroid(p)
        let R = p.reduce(0) { $0 + Geo.dist($1, c) } / CGFloat(n)
        let a0 = atan2(p[0].y - c.y, p[0].x - c.x)
        return (n == 5 ? .pentagon : .hexagon, (0..<n).map { k in
            let a = a0 + 2 * .pi * CGFloat(k) / CGFloat(n)
            return CGPoint(x: c.x + R * cos(a), y: c.y + R * sin(a))
        })
    }

    private static func star(_ raw: [CGPoint]) -> (Kind, [CGPoint])? {
        let p = ccw(raw)
        guard p.count == 10 else { return nil }
        let sg = turnSigns(p)
        let st = sg[0] > 0 ? 0 : 1
        guard (0..<10).allSatisfy({ (sg[$0] > 0) == (($0 - st) % 2 == 0) }) else { return nil }
        let c = Geo.centroid(p)
        let r = p.map { Geo.dist($0, c) }
        let outer = stride(from: st, to: 10, by: 2).map { r[$0] }
        let inner = stride(from: 1 - st, to: 10, by: 2).map { r[$0] }
        let ro = outer.reduce(0, +) / 5, ri = inner.reduce(0, +) / 5
        let k = ri / ro
        guard k > 0.25, k < 0.75, outer.allSatisfy({ abs($0 - ro) / ro < 0.3 }) else { return nil }
        var a0 = atan2(p[st].y - c.y, p[st].x - c.x)
        let d = mod(a0 * 180 / .pi - 90 + 36, 72) - 36
        if abs(d) < 10 { a0 = .pi / 2 }                     // почти «лучом вверх» — ровно вверх
        return (.star, (0..<10).map { i in
            let R = i % 2 == 0 ? ro : ri, a = a0 + .pi * CGFloat(i) / 5
            return CGPoint(x: c.x + R * cos(a), y: c.y + R * sin(a))
        })
    }

    private static func orthogonal(_ raw: [CGPoint]) -> (Kind, [CGPoint])? {
        let p = ccw(raw), n = p.count
        guard n >= 6, n <= 12, n % 2 == 0,
              interiorAngles(p).allSatisfy({ min(abs($0 - 90), abs($0 - 270)) < 15 }) else { return nil }
        var phi = dominantOrientation(p)
        if abs(phi * 180 / .pi) < 7 { phi = 0 }
        let c = Geo.centroid(p)
        let q = rotate(p, around: c, by: -phi)
        let horiz = (0..<n).map { i -> Bool in
            let a = q[i], b = q[(i + 1) % n]; return abs(b.x - a.x) >= abs(b.y - a.y)
        }
        guard (0..<n).allSatisfy({ horiz[$0] != horiz[($0 + 1) % n] }) else { return nil }
        let val = (0..<n).map { i -> CGFloat in
            let a = q[i], b = q[(i + 1) % n]; return horiz[i] ? (a.y + b.y) / 2 : (a.x + b.x) / 2
        }
        let o = (0..<n).map { i -> CGPoint in
            let pv = (i - 1 + n) % n
            return horiz[i] ? CGPoint(x: val[pv], y: val[i]) : CGPoint(x: val[i], y: val[pv])
        }
        guard Geo.isSimple(o) else { return nil }
        return (.orthogonal, rotate(o, around: c, by: phi))
    }

    private static func semicircle(_ rs: [CGPoint], _ p: [CGPoint], _ L: CGFloat) -> (Kind, [CGPoint])? {
        let n = p.count
        guard let i = (0..<n).max(by: { Geo.dist(p[$0], p[($0 + 1) % n]) < Geo.dist(p[$1], p[($1 + 1) % n]) }) else { return nil }
        let a = p[i], b = p[(i + 1) % n], D = Geo.dist(a, b)
        guard D > 1.3 * L else { return nil }
        let m = (a + b) * 0.5, r = D / 2
        let th = snapAngle(atan2(b.y - a.y, b.x - a.x))
        let side = rs.reduce(CGFloat(0)) { $0 + cos(th) * ($1.y - m.y) - sin(th) * ($1.x - m.x) }
        let sgn: CGFloat = side > 0 ? 1 : -1
        return (.semicircle, (0...24).map { k in
            let t = th + sgn * .pi * CGFloat(k) / 24
            return CGPoint(x: m.x + r * cos(t), y: m.y + r * sin(t))
        })
    }

    private static func capsule(_ rs: [CGPoint], _ mx: CGFloat, _ my: CGFloat, _ th0: CGFloat) -> [CGPoint]? {
        var co = cos(th0), si = sin(th0)
        let us = rs.map { ($0.x - mx) * co + ($0.y - my) * si }
        let vs = rs.map { -($0.x - mx) * si + ($0.y - my) * co }
        let sortedU = us.map(abs).sorted()
        let Au = sortedU[Int(0.95 * CGFloat(sortedU.count - 1))]
        let mids = zip(us, vs).filter { abs($0.0) < 0.4 * Au }.map { abs($0.1) }.sorted()
        guard !mids.isEmpty else { return nil }
        let w = mids[mids.count / 2]
        guard w > 1, Au > 1.6 * w else { return nil }
        let k = Au - w
        let th = snapAngle(th0); co = cos(th); si = sin(th)
        var o: [CGPoint] = []
        for (s, base) in [(CGFloat(1), -CGFloat.pi / 2), (CGFloat(-1), CGFloat.pi / 2)] {
            for j in 0...12 {
                let t = base + .pi * CGFloat(j) / 12
                let x = s * k + w * cos(t), y = w * sin(t)
                o.append(CGPoint(x: mx + x * co - y * si, y: my + x * si + y * co))
            }
        }
        return o
    }

    // MARK: - Вспомогательное

    /// Точки через равные промежутки вдоль замкнутого контура.
    private static func resample(_ pts: [CGPoint], count n: Int) -> [CGPoint] {
        let seq = pts + [pts[0]]
        var total: CGFloat = 0
        for i in 1..<seq.count { total += Geo.dist(seq[i - 1], seq[i]) }
        guard total > 0 else { return pts }
        let step = total / CGFloat(n)
        var out = [seq[0]], acc: CGFloat = 0, cur = seq[0], i = 0
        while out.count < n && i < seq.count - 1 {
            let nxt = seq[i + 1], d = Geo.dist(cur, nxt)
            if acc + d >= step, d > 0 {
                let t = (step - acc) / d
                cur = CGPoint(x: cur.x + (nxt.x - cur.x) * t, y: cur.y + (nxt.y - cur.y) * t)
                out.append(cur); acc = 0
            } else { acc += d; cur = nxt; i += 1 }
        }
        return out
    }

    /// Убрать почти прямые «углы» (больше 155°).
    private static func dropFlat(_ raw: [CGPoint]) -> [CGPoint] {
        var p = raw, changed = true
        while changed && p.count > 3 {
            changed = false
            for i in p.indices where vertexAngle(p, i) > 155 { p.remove(at: i); changed = true; break }
        }
        return p
    }

    private static func vertexAngle(_ p: [CGPoint], _ i: Int) -> CGFloat {
        let a = p[(i - 1 + p.count) % p.count], b = p[i], c = p[(i + 1) % p.count]
        let v1 = a - b, v2 = c - b
        let cosA = (v1.x * v2.x + v1.y * v2.y) / max(len(v1) * len(v2), 1e-9)
        return acos(max(-1, min(1, cosA))) * 180 / .pi
    }

    private static func turnSigns(_ p: [CGPoint]) -> [CGFloat] {
        p.indices.map { i in
            let a = p[(i - 1 + p.count) % p.count], b = p[i], c = p[(i + 1) % p.count]
            return (b.x - a.x) * (c.y - b.y) - (b.y - a.y) * (c.x - b.x)
        }
    }

    /// Внутренние углы многоугольника (обход против часовой), градусы; вогнутые — больше 180.
    private static func interiorAngles(_ p: [CGPoint]) -> [CGFloat] {
        let sg = turnSigns(p)
        return p.indices.map { sg[$0] > 0 ? vertexAngle(p, $0) : 360 - vertexAngle(p, $0) }
    }

    private static func isConvex(_ p: [CGPoint]) -> Bool { turnSigns(p).allSatisfy { $0 > 0 } }
    private static func ccw(_ p: [CGPoint]) -> [CGPoint] { Geo.signedArea(p) < 0 ? p.reversed() : p }

    /// Основное направление сторон (по модулю 90°), с учётом длины сторон.
    private static func dominantOrientation(_ p: [CGPoint]) -> CGFloat {
        var vx: CGFloat = 0, vy: CGFloat = 0
        for i in p.indices {
            let a = p[i], b = p[(i + 1) % p.count]
            let t = 4 * atan2(b.y - a.y, b.x - a.x), l = Geo.dist(a, b)
            vx += l * cos(t); vy += l * sin(t)
        }
        return atan2(vy, vx) / 4
    }

    private static func rotate(_ p: [CGPoint], around c: CGPoint, by a: CGFloat) -> [CGPoint] {
        let co = cos(a), si = sin(a)
        return p.map { CGPoint(x: c.x + ($0.x - c.x) * co - ($0.y - c.y) * si,
                               y: c.y + ($0.x - c.x) * si + ($0.y - c.y) * co) }
    }

    private static func intersect(_ p1: CGPoint, _ d1: CGPoint, _ p2: CGPoint, _ d2: CGPoint) -> CGPoint? {
        let den = d1.x * d2.y - d1.y * d2.x
        guard abs(den) > 1e-9 else { return nil }
        let t = ((p2.x - p1.x) * d2.y - (p2.y - p1.y) * d2.x) / den
        return p1 + d1 * t
    }

    private static func direction(_ a: CGPoint, _ b: CGPoint) -> CGFloat { atan2(b.y - a.y, b.x - a.x) * 180 / .pi }
    private static func angleDiff180(_ a: CGFloat, _ b: CGFloat) -> CGFloat { let d = mod(a - b, 180); return min(d, 180 - d) }
    private static func mod(_ a: CGFloat, _ m: CGFloat) -> CGFloat { let r = a.truncatingRemainder(dividingBy: m); return r < 0 ? r + m : r }
    private static func len(_ v: CGPoint) -> CGFloat { hypot(v.x, v.y) }
    private static func norm(_ v: CGPoint) -> CGPoint { let l = max(len(v), 1e-9); return CGPoint(x: v.x / l, y: v.y / l) }
}

// Векторная арифметика для точек — только внутри этого файла
private func + (a: CGPoint, b: CGPoint) -> CGPoint { CGPoint(x: a.x + b.x, y: a.y + b.y) }
private func - (a: CGPoint, b: CGPoint) -> CGPoint { CGPoint(x: a.x - b.x, y: a.y - b.y) }
private func * (a: CGPoint, k: CGFloat) -> CGPoint { CGPoint(x: a.x * k, y: a.y * k) }
