import CoreGraphics

/// Геометрия для превращения нарисованного пальцем контура в физическое тело.
enum Geo {

    static func dist(_ a: CGPoint, _ b: CGPoint) -> CGFloat { hypot(a.x - b.x, a.y - b.y) }

    /// Векторное произведение (a - o) × (b - o). > 0 — поворот против часовой.
    static func cross(_ o: CGPoint, _ a: CGPoint, _ b: CGPoint) -> CGFloat {
        (a.x - o.x) * (b.y - o.y) - (a.y - o.y) * (b.x - o.x)
    }

    /// Площадь со знаком: > 0 — обход против часовой (в системе SpriteKit, y вверх).
    static func signedArea(_ p: [CGPoint]) -> CGFloat {
        guard p.count >= 3 else { return 0 }
        var s: CGFloat = 0
        for i in p.indices {
            let a = p[i], b = p[(i + 1) % p.count]
            s += a.x * b.y - b.x * a.y
        }
        return s / 2
    }

    static func centroid(_ p: [CGPoint]) -> CGPoint {
        let area = signedArea(p)
        guard abs(area) > 0.001 else {
            let sx = p.reduce(0) { $0 + $1.x }, sy = p.reduce(0) { $0 + $1.y }
            return CGPoint(x: sx / CGFloat(max(p.count, 1)), y: sy / CGFloat(max(p.count, 1)))
        }
        var cx: CGFloat = 0, cy: CGFloat = 0
        for i in p.indices {
            let a = p[i], b = p[(i + 1) % p.count]
            let f = a.x * b.y - b.x * a.y
            cx += (a.x + b.x) * f
            cy += (a.y + b.y) * f
        }
        return CGPoint(x: cx / (6 * area), y: cy / (6 * area))
    }

    // MARK: - Упрощение линии (Ramer–Douglas–Peucker)

    static func segmentDistance(_ p: CGPoint, _ a: CGPoint, _ b: CGPoint) -> CGFloat {
        let dx = b.x - a.x, dy = b.y - a.y
        let l2 = dx * dx + dy * dy
        if l2 < 1e-6 { return dist(p, a) }
        let t = max(0, min(1, ((p.x - a.x) * dx + (p.y - a.y) * dy) / l2))
        return dist(p, CGPoint(x: a.x + t * dx, y: a.y + t * dy))
    }

    static func rdp(_ pts: [CGPoint], eps: CGFloat) -> [CGPoint] {
        guard pts.count > 2, let a = pts.first, let b = pts.last else { return pts }
        var maxD: CGFloat = 0
        var idx = 0
        for i in 1..<(pts.count - 1) {
            let d = segmentDistance(pts[i], a, b)
            if d > maxD { maxD = d; idx = i }
        }
        if maxD > eps {
            let left = rdp(Array(pts[0...idx]), eps: eps)
            let right = rdp(Array(pts[idx...]), eps: eps)
            return Array(left.dropLast()) + right
        }
        return [a, b]
    }

    /// Упрощение замкнутого контура (последняя точка неявно соединяется с первой).
    static func simplifyClosed(_ pts: [CGPoint], eps: CGFloat) -> [CGPoint] {
        guard pts.count > 3 else { return pts }
        let p0 = pts[0]
        var far = 0
        var farD: CGFloat = 0
        for (i, p) in pts.enumerated() {
            let d = dist(p, p0)
            if d > farD { farD = d; far = i }
        }
        guard far > 0 else { return pts }
        let a = rdp(Array(pts[0...far]), eps: eps)
        let b = rdp(Array(pts[far...]) + [p0], eps: eps)
        let merged = Array(a.dropLast()) + Array(b.dropLast())
        var res: [CGPoint] = []
        for p in merged {
            if let l = res.last, dist(l, p) < 1 { continue }
            res.append(p)
        }
        if res.count > 2, let f = res.first, let l = res.last, dist(f, l) < 1 { res.removeLast() }
        return res
    }

    /// Сглаживание замкнутого контура (алгоритм Чайкина).
    static func chaikin(_ p: [CGPoint], iterations: Int) -> [CGPoint] {
        var pts = p
        guard pts.count >= 3 else { return pts }
        for _ in 0..<iterations {
            var out: [CGPoint] = []
            out.reserveCapacity(pts.count * 2)
            for i in pts.indices {
                let a = pts[i], b = pts[(i + 1) % pts.count]
                out.append(CGPoint(x: 0.75 * a.x + 0.25 * b.x, y: 0.75 * a.y + 0.25 * b.y))
                out.append(CGPoint(x: 0.25 * a.x + 0.75 * b.x, y: 0.25 * a.y + 0.75 * b.y))
            }
            pts = out
        }
        return pts
    }

    /// Сглаживание незамкнутой линии (Чайкин), концы остаются на месте.
    static func chaikinOpen(_ p: [CGPoint], iterations: Int) -> [CGPoint] {
        var pts = p
        guard pts.count >= 3 else { return pts }
        for _ in 0..<iterations {
            var out: [CGPoint] = [pts[0]]
            for i in 0..<(pts.count - 1) {
                let a = pts[i], b = pts[i + 1]
                out.append(CGPoint(x: 0.75 * a.x + 0.25 * b.x, y: 0.75 * a.y + 0.25 * b.y))
                out.append(CGPoint(x: 0.25 * a.x + 0.75 * b.x, y: 0.25 * a.y + 0.75 * b.y))
            }
            out.append(pts[pts.count - 1])
            pts = out
        }
        return pts
    }

    // MARK: - Проверки

    static func pointInPolygon(_ pt: CGPoint, _ poly: [CGPoint]) -> Bool {
        guard poly.count >= 3 else { return false }
        var inside = false
        var j = poly.count - 1
        for i in poly.indices {
            let a = poly[i], b = poly[j]
            if (a.y > pt.y) != (b.y > pt.y) {
                let x = (b.x - a.x) * (pt.y - a.y) / (b.y - a.y) + a.x
                if pt.x < x { inside.toggle() }
            }
            j = i
        }
        return inside
    }

    static func segmentsCross(_ a: CGPoint, _ b: CGPoint, _ c: CGPoint, _ d: CGPoint) -> Bool {
        let d1 = cross(c, d, a), d2 = cross(c, d, b)
        let d3 = cross(a, b, c), d4 = cross(a, b, d)
        guard d1 != 0, d2 != 0, d3 != 0, d4 != 0 else { return false }
        return (d1 > 0) != (d2 > 0) && (d3 > 0) != (d4 > 0)
    }

    /// Контур без самопересечений?
    static func isSimple(_ p: [CGPoint]) -> Bool {
        let n = p.count
        guard n > 3 else { return true }
        for i in 0..<n {
            let a = p[i], b = p[(i + 1) % n]
            for j in stride(from: i + 2, to: n, by: 1) {
                if i == 0 && j == n - 1 { continue } // соседние рёбра
                if segmentsCross(a, b, p[j], p[(j + 1) % n]) { return false }
            }
        }
        return true
    }

    // MARK: - Разбиение на выпуклые части

    static func convexHull(_ pts: [CGPoint]) -> [CGPoint] {
        let s = pts.sorted { $0.x == $1.x ? $0.y < $1.y : $0.x < $1.x }
        guard s.count >= 3 else { return s }
        var lower: [CGPoint] = []
        for p in s {
            while lower.count >= 2 && cross(lower[lower.count - 2], lower[lower.count - 1], p) <= 0 { lower.removeLast() }
            lower.append(p)
        }
        var upper: [CGPoint] = []
        for p in s.reversed() {
            while upper.count >= 2 && cross(upper[upper.count - 2], upper[upper.count - 1], p) <= 0 { upper.removeLast() }
            upper.append(p)
        }
        return Array(lower.dropLast()) + Array(upper.dropLast()) // против часовой
    }

    static func fan(_ convex: [CGPoint]) -> [[CGPoint]] {
        guard convex.count >= 3 else { return [] }
        return (1..<(convex.count - 1)).map { [convex[0], convex[$0], convex[$0 + 1]] }
    }

    private static func pointInTriangle(_ p: CGPoint, _ a: CGPoint, _ b: CGPoint, _ c: CGPoint) -> Bool {
        cross(a, b, p) >= 0 && cross(b, c, p) >= 0 && cross(c, a, p) >= 0
    }

    /// Триангуляция «отрезанием ушей». Полигон — простой, против часовой.
    static func triangulate(_ poly: [CGPoint]) -> [[CGPoint]]? {
        guard poly.count >= 3 else { return nil }
        var idx = Array(poly.indices)
        var tris: [[CGPoint]] = []
        var safety = 0
        while idx.count > 3 {
            safety += 1
            if safety > 5000 { return nil }
            let n = idx.count
            var found = false
            for i in 0..<n {
                let ia = idx[(i + n - 1) % n], ib = idx[i], ic = idx[(i + 1) % n]
                let a = poly[ia], b = poly[ib], c = poly[ic]
                if cross(a, b, c) <= 1e-6 { continue } // вогнутая или прямая вершина
                var blocked = false
                for j in idx where j != ia && j != ib && j != ic {
                    if pointInTriangle(poly[j], a, b, c) { blocked = true; break }
                }
                if blocked { continue }
                tris.append([a, b, c])
                idx.remove(at: i)
                found = true
                break
            }
            if !found {
                // убираем вершину, лежащую на прямой, и пробуем снова
                if let k = (0..<n).first(where: {
                    abs(cross(poly[idx[($0 + n - 1) % n]], poly[idx[$0]], poly[idx[($0 + 1) % n]])) < 1e-6
                }) {
                    idx.remove(at: k)
                } else {
                    return nil
                }
            }
        }
        if idx.count == 3 { tris.append(idx.map { poly[$0] }) }
        return tris
    }
}
