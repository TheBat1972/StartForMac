import SwiftUI

/// Как точки кадра клипа ложатся в окне просмотра: прямоугольник клипа → четырёхугольник «Геометрии» → поворот.
/// Рамки масок и областей рисуются через это, чтобы идти вслед за кадром.
struct MViewWarp {
    let area: CGRect                 // прямоугольник клипа в точках окна (без геометрии и поворота)
    private let h: [Double]          // перспектива: доли прямоугольника → точки окна (3×3 по строкам)
    private let inv: [Double]
    private let ang: Double

    init(area: CGRect, quad: [Double]?, angle: Double) {
        self.area = area
        let q = quad?.count == 8 ? quad! : [Double](repeating: 0, count: 8)
        func corner(_ i: Int) -> (Double, Double) {
            (Double(area.minX) + (Double(i % 2) + q[i * 2]) * Double(area.width), Double(area.minY) + (Double(i / 2) + q[i * 2 + 1]) * Double(area.height))
        }
        // порядок по кругу: левый верхний, правый верхний, правый нижний, левый нижний
        let p0 = corner(0), p1 = corner(1), p2 = corner(3), p3 = corner(2)
        let dx1 = p1.0 - p2.0, dx2 = p3.0 - p2.0, sx = p0.0 - p1.0 + p2.0 - p3.0
        let dy1 = p1.1 - p2.1, dy2 = p3.1 - p2.1, sy = p0.1 - p1.1 + p2.1 - p3.1
        let den = dx1 * dy2 - dx2 * dy1
        let g = abs(den) > 1e-9 ? (sx * dy2 - dx2 * sy) / den : 0
        let k = abs(den) > 1e-9 ? (dx1 * sy - sx * dy1) / den : 0
        let m = [p1.0 - p0.0 + g * p1.0, p3.0 - p0.0 + k * p3.0, p0.0,
                 p1.1 - p0.1 + g * p1.1, p3.1 - p0.1 + k * p3.1, p0.1,
                 g, k, 1]
        h = m
        // обратная — присоединённая матрица (общий множитель в проективных координатах не важен)
        inv = [m[4] * m[8] - m[5] * m[7], m[2] * m[7] - m[1] * m[8], m[1] * m[5] - m[2] * m[4],
               m[5] * m[6] - m[3] * m[8], m[0] * m[8] - m[2] * m[6], m[2] * m[3] - m[0] * m[5],
               m[3] * m[7] - m[4] * m[6], m[1] * m[6] - m[0] * m[7], m[0] * m[4] - m[1] * m[3]]
        ang = angle * .pi / 180
    }

    private func rotate(_ p: CGPoint, _ a: Double) -> CGPoint {
        guard abs(a) > 1e-6 else { return p }
        let dx = Double(p.x - area.midX), dy = Double(p.y - area.midY)
        return CGPoint(x: Double(area.midX) + dx * cos(a) - dy * sin(a), y: Double(area.midY) + dx * sin(a) + dy * cos(a))
    }

    private static func apply(_ m: [Double], _ x: Double, _ y: Double) -> (Double, Double) {
        let w = m[6] * x + m[7] * y + m[8]
        let d = abs(w) > 1e-9 ? w : 1e-9
        return ((m[0] * x + m[1] * y + m[2]) / d, (m[3] * x + m[4] * y + m[5]) / d)
    }

    /// Точка прямоугольника клипа (в точках окна) → где она видна на самом деле
    func map(_ p: CGPoint) -> CGPoint {
        let q = Self.apply(h, Double((p.x - area.minX) / area.width), Double((p.y - area.minY) / area.height))
        return rotate(CGPoint(x: q.0, y: q.1), ang)
    }

    /// Обратно: точка окна (например, мышь) → точка прямоугольника клипа
    func unmap(_ p: CGPoint) -> CGPoint {
        let r = rotate(p, -ang)
        let q = Self.apply(inv, Double(r.x), Double(r.y))
        return CGPoint(x: area.minX + CGFloat(q.0) * area.width, y: area.minY + CGFloat(q.1) * area.height)
    }

    /// Замкнутый контур по точкам прямоугольника клипа; стороны дробятся заранее там, где это кривые
    func outline(_ pts: [CGPoint]) -> Path {
        var p = Path()
        for (i, q) in pts.enumerated() { if i == 0 { p.move(to: map(q)) } else { p.addLine(to: map(q)) } }
        p.closeSubpath()
        return p
    }

    /// Контур из кривых (точки прямоугольника клипа), перенесённый на видимый кадр: кривые разбиваются на отрезки
    func path(_ src: CGPath) -> Path {
        var out = Path()
        var last = CGPoint.zero, start = CGPoint.zero
        src.applyWithBlock { e in
            let el = e.pointee
            func mix(_ a: CGPoint, _ b: CGPoint, _ t: CGFloat) -> CGPoint { CGPoint(x: a.x + (b.x - a.x) * t, y: a.y + (b.y - a.y) * t) }
            switch el.type {
            case .moveToPoint: last = el.points[0]; start = last; out.move(to: map(last))
            case .addLineToPoint: last = el.points[0]; out.addLine(to: map(last))
            case .addQuadCurveToPoint, .addCurveToPoint:
                let cubic = el.type == .addCurveToPoint
                let c1 = el.points[0], c2 = el.points[1], end = cubic ? el.points[2] : el.points[1]
                for i in 1...12 {
                    let t = CGFloat(i) / 12
                    let a = mix(last, c1, t), b = mix(c1, c2, t)
                    var pt = mix(a, b, t)
                    if cubic { pt = mix(pt, mix(b, mix(c2, end, t), t), t) }
                    out.addLine(to: map(pt))
                }
                last = end
            case .closeSubpath: out.closeSubpath(); last = start
            @unknown default: break
            }
        }
        return out
    }
}

extension MontageModel {
    /// Перенос рамок клипа в окне просмотра: area — его прямоугольник там
    func viewWarp(_ c: MClip, area: CGRect, local: Double? = nil) -> MViewWarp {
        guard c.adj != true else { return MViewWarp(area: area, quad: nil, angle: 0) }
        return MViewWarp(area: area, quad: c.hasQuad ? c.quadAt(c.keys ?? [], local ?? keyLocal(c)) : nil, angle: angleAt(c, local: local))
    }
}

/// Какой момент сейчас показан в окне просмотра. При просмотре наведением маркер стоит, а кадр другой —
/// рамкам масок и областей нужно перерисоваться вместе с ним.
final class MViewTime: ObservableObject {
    static let shared = MViewTime()
    @Published var t: Double = 0
    func set(_ v: Double) {
        DispatchQueue.main.async { if abs(self.t - v) > 0.001 { self.t = v } }
    }
}

extension MontageModel {
    /// Время от начала клипа в показанном кадре; nil — в кадре сейчас не этот клип
    func shownLocal(_ c: MClip) -> Double? {
        let t = frameTime
        guard t >= c.start - 0.001, t < c.end - 0.001 || (c.end >= total - 0.01 && t <= c.end + 0.001) else { return nil }
        return min(max(0, t - c.start), c.duration)
    }
}
