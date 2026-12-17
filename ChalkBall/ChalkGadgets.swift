#if canImport(UIKit)
import UIKit
#else
import AppKit
#endif
import SpriteKit

/// Меловые картинки для кнопки с дверью, крошащегося бруска и телепорта.
extension Chalk {

    private static func bounds(_ pts: [CGPoint], pad: CGFloat) -> (minX: CGFloat, minY: CGFloat, maxX: CGFloat, maxY: CGFloat, size: CGSize) {
        let minX = pts.map(\.x).min() ?? 0, maxX = pts.map(\.x).max() ?? 1
        let minY = pts.map(\.y).min() ?? 0, maxY = pts.map(\.y).max() ?? 1
        return (minX, minY, maxX, maxY, CGSize(width: maxX - minX + 2 * pad, height: maxY - minY + 2 * pad))
    }

    private static func lerp(_ a: CGPoint, _ b: CGPoint, _ t: CGFloat) -> CGPoint {
        CGPoint(x: a.x + (b.x - a.x) * t, y: a.y + (b.y - a.y) * t)
    }

    /// ДВЕРЬ: брусок с частой «решёткой» (штриховка в обе стороны) — сразу видно, что это не обычная палка.
    static func doorTexture(outline pts: [CGPoint], seed: UInt64) -> (SKTexture, CGPoint) {
        var rng = SeededRNG(seed: seed)
        let pad: CGFloat = 6
        let bx = bounds(pts, pad: pad)
        let img = render(size: bx.size) { ctx in
            ctx.translateBy(x: -bx.minX + pad, y: -bx.minY + pad)
            let path = CGMutablePath()
            path.addLines(between: pts)
            path.closeSubpath()
            ctx.addPath(path)
            ctx.setFillColor(UIColor.white.withAlphaComponent(0.10).cgColor)
            ctx.fillPath()

            ctx.saveGState()
            ctx.addPath(path)
            ctx.clip()
            ctx.setLineCap(.round)
            let h = bx.maxY - bx.minY, w = bx.maxX - bx.minX
            var d: CGFloat = -h
            while d < w {
                for flip in [false, true] {
                    let j = rng.r(-1, 1)
                    if flip {
                        ctx.move(to: CGPoint(x: bx.minX + d + h + j, y: bx.minY))
                        ctx.addLine(to: CGPoint(x: bx.minX + d + j, y: bx.maxY))
                    } else {
                        ctx.move(to: CGPoint(x: bx.minX + d + j, y: bx.minY))
                        ctx.addLine(to: CGPoint(x: bx.minX + d + h + j, y: bx.maxY))
                    }
                    ctx.setStrokeColor(UIColor.white.withAlphaComponent(rng.r(0.2, 0.32)).cgColor)
                    ctx.setLineWidth(rng.r(1.2, 1.8))
                    ctx.strokePath()
                }
                d += 7
            }
            ctx.restoreGState()
            chalkLine(pts, closed: true, width: 4, in: ctx, rng: &rng)
        }
        return (SKTexture(image: img), CGPoint(x: (-bx.minX + pad) / bx.size.width, y: (-bx.minY + pad) / bx.size.height))
    }

    /// КРОШАЩИЙСЯ БРУСОК: контур рваными кусочками и трещины поперёк.
    /// outline — четырёхугольник [a−n, b−n, b+n, a+n] (как строятся бруски уровня).
    static func crumbleTexture(outline pts: [CGPoint], seed: UInt64) -> (SKTexture, CGPoint) {
        var rng = SeededRNG(seed: seed)
        let pad: CGFloat = 6
        let bx = bounds(pts, pad: pad)
        let img = render(size: bx.size) { ctx in
            ctx.translateBy(x: -bx.minX + pad, y: -bx.minY + pad)
            let path = CGMutablePath()
            path.addLines(between: pts)
            path.closeSubpath()
            ctx.addPath(path)
            ctx.setFillColor(UIColor.white.withAlphaComponent(0.05).cgColor)
            ctx.fillPath()

            // контур — кусочками с щелями
            let seq = pts + [pts[0]]
            for i in 0..<(seq.count - 1) {
                let a = seq[i], b = seq[i + 1]
                let len = Geo.dist(a, b)
                guard len > 0.5 else { continue }
                var d: CGFloat = 0
                while d < len {
                    let e = min(len, d + rng.r(6, 13))
                    let strength = rng.r(0.6, 1)
                    chalkLine([lerp(a, b, d / len), lerp(a, b, e / len)], closed: false, width: 3.5,
                              in: ctx, rng: &rng, strength: strength)
                    d = e + rng.r(2.5, 5)
                }
            }
            // трещины поперёк бруска
            if pts.count == 4 {
                let axis = Geo.dist(pts[0], pts[1])
                let n = max(1, Int(axis / 26))
                for k in 0..<n {
                    let t = (CGFloat(k) + rng.r(0.3, 0.7)) / CGFloat(n)
                    let p0 = lerp(pts[0], pts[1], t)
                    let p2 = lerp(pts[3], pts[2], min(1, max(0, t + rng.r(-0.03, 0.03))))
                    var mid = lerp(p0, p2, 0.5)
                    let ax = (pts[1].x - pts[0].x) / max(axis, 1), ay = (pts[1].y - pts[0].y) / max(axis, 1)
                    let o = rng.r(-4, 4)
                    mid = CGPoint(x: mid.x + ax * o, y: mid.y + ay * o)
                    chalkLine([p0, mid, p2], closed: false, width: 1.6, in: ctx, rng: &rng, strength: 0.6)
                }
            }
        }
        return (SKTexture(image: img), CGPoint(x: (-bx.minX + pad) / bx.size.width, y: (-bx.minY + pad) / bx.size.height))
    }

    /// Нажимная часть кнопки — плотно закрашена мелом.
    static func buttonCapTexture(outline pts: [CGPoint], seed: UInt64) -> (SKTexture, CGPoint) {
        var rng = SeededRNG(seed: seed)
        let pad: CGFloat = 5
        let bx = bounds(pts, pad: pad)
        let img = render(size: bx.size) { ctx in
            ctx.translateBy(x: -bx.minX + pad, y: -bx.minY + pad)
            let path = CGMutablePath()
            path.addLines(between: pts)
            path.closeSubpath()
            ctx.addPath(path)
            ctx.setFillColor(UIColor.white.withAlphaComponent(0.42).cgColor)
            ctx.fillPath()
            chalkLine(pts, closed: true, width: 3, in: ctx, rng: &rng)
        }
        return (SKTexture(image: img), CGPoint(x: (-bx.minX + pad) / bx.size.width, y: (-bx.minY + pad) / bx.size.height))
    }

    /// ПОРТАЛ радиусом R. Вход — спираль внутрь, выход — лучи наружу. Центр картинки — центр портала.
    static func portalTexture(radius R: CGFloat, exit: Bool, seed: UInt64) -> SKTexture {
        var rng = SeededRNG(seed: seed)
        let side = 2 * R + 14
        let c = CGPoint(x: side / 2, y: side / 2)
        let img = render(size: CGSize(width: side, height: side)) { ctx in
            let ring = (0..<44).map { i -> CGPoint in
                let a = CGFloat(i) / 44 * 2 * .pi
                let r = R + rng.r(-0.6, 0.6)
                return CGPoint(x: c.x + cos(a) * r, y: c.y + sin(a) * r)
            }
            chalkLine(ring, closed: true, width: 3, in: ctx, rng: &rng)
            // пунктирное внутреннее кольцо
            for k in 0..<8 {
                let a0 = CGFloat(k) / 8 * 2 * .pi, a1 = a0 + 0.5
                let arc = (0...5).map { i -> CGPoint in
                    let a = a0 + (a1 - a0) * CGFloat(i) / 5
                    return CGPoint(x: c.x + cos(a) * R * 0.72, y: c.y + sin(a) * R * 0.72)
                }
                chalkLine(arc, closed: false, width: 1.8, in: ctx, rng: &rng, strength: 0.6)
            }
            if exit {
                for k in 0..<8 {
                    let a = CGFloat(k) / 8 * 2 * .pi + 0.2
                    chalkLine([CGPoint(x: c.x + cos(a) * R * 0.18, y: c.y + sin(a) * R * 0.18),
                               CGPoint(x: c.x + cos(a) * R * 0.5, y: c.y + sin(a) * R * 0.5)],
                              closed: false, width: 2, in: ctx, rng: &rng, strength: 0.8)
                }
            } else {
                for arm in 0..<3 {
                    let base = CGFloat(arm) / 3 * 2 * .pi
                    let sp = (0...14).map { i -> CGPoint in
                        let t = CGFloat(i) / 14
                        let a = base + t * 2.6
                        let r = R * (0.55 - 0.45 * t)
                        return CGPoint(x: c.x + cos(a) * r, y: c.y + sin(a) * r)
                    }
                    chalkLine(sp, closed: false, width: 2, in: ctx, rng: &rng, strength: 0.8)
                }
            }
        }
        return SKTexture(image: img)
    }
}

extension Chalk {
    /// Пятиконечная звезда мелом: закрашенная — заработана, контур — нет.
    static func starTexture(radius R: CGFloat, filled: Bool, seed: UInt64) -> SKTexture {
        var rng = SeededRNG(seed: seed)
        let side = 2 * R + 8
        let c = CGPoint(x: side / 2, y: side / 2)
        let pts = (0..<10).map { i -> CGPoint in
            let a = CGFloat.pi / 2 + CGFloat(i) * .pi / 5
            let r = i % 2 == 0 ? R : R * 0.45
            return CGPoint(x: c.x + cos(a) * r, y: c.y + sin(a) * r)
        }
        let img = render(size: CGSize(width: side, height: side)) { ctx in
            if filled {
                let path = CGMutablePath(); path.addLines(between: pts); path.closeSubpath()
                ctx.addPath(path)
                ctx.setFillColor(UIColor.white.withAlphaComponent(0.75).cgColor)
                ctx.fillPath()
            }
            chalkLine(pts, closed: true, width: max(1.5, R * 0.16), in: ctx, rng: &rng, strength: filled ? 1 : 0.55)
        }
        return SKTexture(image: img)
    }

    /// Ряд из maxStars звёзд, earned из них закрашены. Центр узла — центр ряда.
    static func starRow(earned: Int, of total: Int = 3, radius R: CGFloat, spacing: CGFloat, seed: UInt64) -> SKNode {
        let row = SKNode()
        for i in 0..<total {
            let s = SKSpriteNode(texture: starTexture(radius: R, filled: i < earned, seed: seed &+ UInt64(i)))
            s.position = CGPoint(x: (CGFloat(i) - CGFloat(total - 1) / 2) * spacing, y: 0)
            row.addChild(s)
        }
        return row
    }
}

extension Chalk {
    /// ЛЁД: тонкий ровный контур, почти прозрачная заливка и косые «блики».
    static func iceTexture(outline pts: [CGPoint], seed: UInt64) -> (SKTexture, CGPoint) {
        var rng = SeededRNG(seed: seed)
        let pad: CGFloat = 6
        let minX = pts.map(\.x).min() ?? 0, maxX = pts.map(\.x).max() ?? 1
        let minY = pts.map(\.y).min() ?? 0, maxY = pts.map(\.y).max() ?? 1
        let size = CGSize(width: maxX - minX + 2 * pad, height: maxY - minY + 2 * pad)
        let img = render(size: size) { ctx in
            ctx.translateBy(x: -minX + pad, y: -minY + pad)
            let path = CGMutablePath(); path.addLines(between: pts); path.closeSubpath()
            ctx.addPath(path)
            ctx.setFillColor(UIColor(red: 0.8, green: 0.92, blue: 1, alpha: 0.16).cgColor)
            ctx.fillPath()
            // блики: редкие длинные косые штрихи
            ctx.saveGState()
            ctx.addPath(path); ctx.clip()
            ctx.setLineCap(.round)
            let h = maxY - minY
            var d: CGFloat = -h + rng.r(0, 10)
            while d < maxX - minX {
                ctx.move(to: CGPoint(x: minX + d, y: minY))
                ctx.addLine(to: CGPoint(x: minX + d + h * 0.6, y: maxY))
                ctx.setStrokeColor(UIColor.white.withAlphaComponent(rng.r(0.35, 0.6)).cgColor)
                ctx.setLineWidth(rng.r(1.2, 2))
                ctx.strokePath()
                d += rng.r(16, 26)
            }
            ctx.restoreGState()
            chalkLine(pts, closed: true, width: 2.5, in: ctx, rng: &rng, strength: 0.85)
        }
        return (SKTexture(image: img), CGPoint(x: (-minX + pad) / size.width, y: (-minY + pad) / size.height))
    }

    /// ПЛАСТИЛИН: плотная «лепная» заливка мелом и волнистый край.
    static func plasticineTexture(outline pts: [CGPoint], seed: UInt64) -> (SKTexture, CGPoint) {
        var rng = SeededRNG(seed: seed)
        let pad: CGFloat = 7
        let minX = pts.map(\.x).min() ?? 0, maxX = pts.map(\.x).max() ?? 1
        let minY = pts.map(\.y).min() ?? 0, maxY = pts.map(\.y).max() ?? 1
        let size = CGSize(width: maxX - minX + 2 * pad, height: maxY - minY + 2 * pad)
        let img = render(size: size) { ctx in
            ctx.translateBy(x: -minX + pad, y: -minY + pad)
            let path = CGMutablePath(); path.addLines(between: pts); path.closeSubpath()
            ctx.addPath(path)
            ctx.setFillColor(UIColor.white.withAlphaComponent(0.38).cgColor)
            ctx.fillPath()
            // комочки
            ctx.saveGState()
            ctx.addPath(path); ctx.clip()
            let n = Int((maxX - minX) * (maxY - minY) / 18)
            for _ in 0..<n {
                let r = rng.r(1.5, 3.5)
                let x = rng.r(minX, maxX), y = rng.r(minY, maxY)
                ctx.setFillColor((rng.r(0, 1) < 0.5 ? board.withAlphaComponent(0.35) : UIColor.white.withAlphaComponent(0.35)).cgColor)
                ctx.fillEllipse(in: CGRect(x: x - r, y: y - r, width: 2 * r, height: 2 * r))
            }
            ctx.restoreGState()
            // волнистый край
            var wavy: [CGPoint] = []
            let seq = pts + [pts[0]]
            for i in 0..<(seq.count - 1) {
                let a = seq[i], b = seq[i + 1], len = max(Geo.dist(a, b), 0.01)
                let nx = -(b.y - a.y) / len, ny = (b.x - a.x) / len
                let steps = max(2, Int(len / 5))
                for k in 0..<steps {
                    let t = CGFloat(k) / CGFloat(steps), w = sin(t * len / 5) * 1.3
                    wavy.append(CGPoint(x: a.x + (b.x - a.x) * t + nx * w, y: a.y + (b.y - a.y) * t + ny * w))
                }
            }
            chalkLine(wavy, closed: true, width: 4, in: ctx, rng: &rng)
        }
        return (SKTexture(image: img), CGPoint(x: (-minX + pad) / size.width, y: (-minY + pad) / size.height))
    }
}

extension Chalk {
    /// Корпус вентилятора «анфас»: обод, решётка-лучи, ступица. Центр картинки — центр вентилятора.
    static func fanTexture(radius R: CGFloat, seed: UInt64) -> SKTexture {
        var rng = SeededRNG(seed: seed)
        let side = 2 * R + 12
        let c = CGPoint(x: side / 2, y: side / 2)
        let img = render(size: CGSize(width: side, height: side)) { ctx in
            let ring = (0..<40).map { i -> CGPoint in
                let a = CGFloat(i) / 40 * 2 * .pi
                return CGPoint(x: c.x + cos(a) * R, y: c.y + sin(a) * R)
            }
            ctx.addPath({ let p = CGMutablePath(); p.addLines(between: ring); p.closeSubpath(); return p }())
            ctx.setFillColor(UIColor.white.withAlphaComponent(0.07).cgColor)
            ctx.fillPath()
            chalkLine(ring, closed: true, width: 3.5, in: ctx, rng: &rng)
            let inner = ring.map { CGPoint(x: c.x + ($0.x - c.x) * 0.82, y: c.y + ($0.y - c.y) * 0.82) }
            chalkLine(inner, closed: true, width: 1.6, in: ctx, rng: &rng, strength: 0.5)
            for k in 0..<8 {                       // решётка
                let a = CGFloat(k) / 8 * 2 * .pi
                chalkLine([CGPoint(x: c.x + cos(a) * R * 0.2, y: c.y + sin(a) * R * 0.2),
                           CGPoint(x: c.x + cos(a) * R * 0.95, y: c.y + sin(a) * R * 0.95)],
                          closed: false, width: 1.2, in: ctx, rng: &rng, strength: 0.4)
            }
            let hub = (0..<14).map { i -> CGPoint in
                let a = CGFloat(i) / 14 * 2 * .pi
                return CGPoint(x: c.x + cos(a) * R * 0.17, y: c.y + sin(a) * R * 0.17)
            }
            ctx.addPath({ let p = CGMutablePath(); p.addLines(between: hub); p.closeSubpath(); return p }())
            ctx.setFillColor(UIColor.white.withAlphaComponent(0.55).cgColor)
            ctx.fillPath()
            chalkLine(hub, closed: true, width: 2, in: ctx, rng: &rng)
        }
        return SKTexture(image: img)
    }

    /// Три лопасти вентилятора (крутятся отдельно от корпуса).
    static func fanBladesTexture(radius R: CGFloat, seed: UInt64) -> SKTexture {
        var rng = SeededRNG(seed: seed)
        let side = 2 * R + 8
        let c = CGPoint(x: side / 2, y: side / 2)
        let img = render(size: CGSize(width: side, height: side)) { ctx in
            for k in 0..<3 {
                let a0 = CGFloat(k) * 2 * .pi / 3
                var blade: [CGPoint] = []
                for i in 0...10 {                  // одна сторона лопасти
                    let t = CGFloat(i) / 10, a = a0 + t * 0.55, r = R * (0.2 + 0.75 * t)
                    blade.append(CGPoint(x: c.x + cos(a) * r, y: c.y + sin(a) * r))
                }
                for i in (0...10).reversed() {     // другая сторона
                    let t = CGFloat(i) / 10, a = a0 + 0.55 + t * 0.35 - 0.35 * (1 - t), r = R * (0.2 + 0.75 * t)
                    blade.append(CGPoint(x: c.x + cos(a + 0.35) * r, y: c.y + sin(a + 0.35) * r))
                }
                ctx.addPath({ let p = CGMutablePath(); p.addLines(between: blade); p.closeSubpath(); return p }())
                ctx.setFillColor(UIColor.white.withAlphaComponent(0.22).cgColor)
                ctx.fillPath()
                chalkLine(blade, closed: true, width: 2, in: ctx, rng: &rng, strength: 0.85)
            }
        }
        return SKTexture(image: img)
    }
}

extension Chalk {
    /// ЧЁРНАЯ ДЫРА: тёмный диск, меловые спиральные рукава, затягивающиеся к центру, и пунктирный край.
    static func blackHoleTexture(radius R: CGFloat, seed: UInt64) -> SKTexture {
        var rng = SeededRNG(seed: seed)
        let side = 2 * R + 14
        let c = CGPoint(x: side / 2, y: side / 2)
        let img = render(size: CGSize(width: side, height: side)) { ctx in
            // тёмный диск с размытым краем
            for k in 0..<6 {
                let r = R * (1 - CGFloat(k) * 0.12)
                ctx.setFillColor(UIColor.black.withAlphaComponent(0.22).cgColor)
                ctx.fillEllipse(in: CGRect(x: c.x - r, y: c.y - r, width: 2 * r, height: 2 * r))
            }
            // спиральные рукава
            for arm in 0..<4 {
                let base = CGFloat(arm) / 4 * 2 * .pi
                let sp = (0...24).map { i -> CGPoint in
                    let t = CGFloat(i) / 24
                    let a = base + t * 3.4
                    let r = R * (0.98 - 0.85 * t)
                    return CGPoint(x: c.x + cos(a) * r, y: c.y + sin(a) * r)
                }
                chalkLine(sp, closed: false, width: 1.8, in: ctx, rng: &rng, strength: 0.55)
            }
            // пунктирный край
            for k in 0..<18 {
                let a0 = CGFloat(k) / 18 * 2 * .pi, a1 = a0 + 0.2
                let arc = (0...3).map { i -> CGPoint in
                    let a = a0 + (a1 - a0) * CGFloat(i) / 3
                    return CGPoint(x: c.x + cos(a) * R, y: c.y + sin(a) * R)
                }
                chalkLine(arc, closed: false, width: 2.2, in: ctx, rng: &rng, strength: 0.8)
            }
            // совсем чёрная середина
            let r0 = R * 0.22
            ctx.setFillColor(UIColor.black.withAlphaComponent(0.9).cgColor)
            ctx.fillEllipse(in: CGRect(x: c.x - r0, y: c.y - r0, width: 2 * r0, height: 2 * r0))
        }
        return SKTexture(image: img)
    }
}


/// Лазер: меловой корпус-излучатель с красной линзой.
extension Chalk {
    /// outline — четырёхугольник корпуса [задний−n, перёд−n, перёд+n, задний+n]; front — центр линзы (точка a).
    static func laserEmitterTexture(outline pts: [CGPoint], front: CGPoint, dir: CGVector, seed: UInt64) -> (SKTexture, CGPoint) {
        var rng = SeededRNG(seed: seed)
        let pad: CGFloat = 8
        let all = pts + [CGPoint(x: front.x + 7, y: front.y + 7), CGPoint(x: front.x - 7, y: front.y - 7)]
        let bx = bounds(all, pad: pad)
        let img = render(size: bx.size) { ctx in
            ctx.translateBy(x: -bx.minX + pad, y: -bx.minY + pad)
            let path = CGMutablePath()
            path.addLines(between: pts)
            path.closeSubpath()
            ctx.addPath(path)
            ctx.setFillColor(UIColor.white.withAlphaComponent(0.14).cgColor)
            ctx.fillPath()
            // рёбра-охладители поперёк корпуса
            let back = lerp(pts[0], pts[3], 0.5)
            for k in [0.25, 0.45] as [CGFloat] {
                let c = lerp(back, front, k)
                let n = CGVector(dx: -dir.dy * 6, dy: dir.dx * 6)
                chalkLine([CGPoint(x: c.x - n.dx, y: c.y - n.dy), CGPoint(x: c.x + n.dx, y: c.y + n.dy)],
                          closed: false, width: 2, in: ctx, rng: &rng, strength: 0.7)
            }
            chalkLine(pts, closed: true, width: 3.5, in: ctx, rng: &rng)
            // красная линза
            ctx.setFillColor(UIColor(red: 1, green: 0.2, blue: 0.15, alpha: 0.95).cgColor)
            ctx.fillEllipse(in: CGRect(x: front.x - 4.5, y: front.y - 4.5, width: 9, height: 9))
            ctx.setFillColor(UIColor(red: 1, green: 0.85, blue: 0.8, alpha: 0.9).cgColor)
            ctx.fillEllipse(in: CGRect(x: front.x - 1.6, y: front.y - 1.6, width: 3.2, height: 3.2))
        }
        return (SKTexture(image: img), CGPoint(x: (-bx.minX + pad) / bx.size.width, y: (-bx.minY + pad) / bx.size.height))
    }
}
