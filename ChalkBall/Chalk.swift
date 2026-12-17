#if canImport(UIKit)
import UIKit
#else
import AppKit
#endif
import SpriteKit

/// Детерминированный генератор случайных чисел — чтобы «меловая» фактура не дрожала при перерисовке.
struct SeededRNG: RandomNumberGenerator {
    private var state: UInt64
    init(seed: UInt64) { state = seed &* 0x9E3779B97F4A7C15 &+ 1 }
    mutating func next() -> UInt64 {
        state &+= 0x9E3779B97F4A7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9
        z = (z ^ (z >> 27)) &* 0x94D049BB133111EB
        return z ^ (z >> 31)
    }
    mutating func r(_ a: CGFloat, _ b: CGFloat) -> CGFloat { CGFloat.random(in: a...b, using: &self) }
}

/// Всё, что рисуется «мелом», плюс цветные мячик и корзинка.
enum Chalk {

    static let board = UIColor(red: 0.105, green: 0.12, blue: 0.115, alpha: 1)

    /// Рисование в картинку. flipped = true — система координат как в SpriteKit (y вверх).
    static func render(size: CGSize, opaque: Bool = false, flipped: Bool = true,
                       _ draw: (CGContext) -> Void) -> UIImage {
        return ChalkPlatform.image(size: size, opaque: opaque) { ctx in
            if flipped {
                ctx.translateBy(x: 0, y: size.height)
                ctx.scaleBy(x: 1, y: -1)
            }
            draw(ctx)
        }
    }

    // MARK: - Меловой штрих

    static func chalkLine(_ pts: [CGPoint], closed: Bool, width: CGFloat, in ctx: CGContext,
                          rng: inout SeededRNG, strength: CGFloat = 1) {
        guard pts.count >= 2 else { return }
        let path = CGMutablePath()
        path.addLines(between: pts)
        if closed { path.closeSubpath() }

        ctx.saveGState()
        ctx.setLineCap(.round)
        ctx.setLineJoin(.round)

        ctx.addPath(path)
        ctx.setStrokeColor(UIColor.white.withAlphaComponent(0.72 * strength).cgColor)
        ctx.setLineWidth(width)
        ctx.strokePath()

        for _ in 0..<2 {
            ctx.saveGState()
            ctx.translateBy(x: rng.r(-0.9, 0.9), y: rng.r(-0.9, 0.9))
            ctx.addPath(path)
            ctx.setStrokeColor(UIColor.white.withAlphaComponent(0.28 * strength).cgColor)
            ctx.setLineWidth(width * 0.55)
            ctx.strokePath()
            ctx.restoreGState()
        }

        // «поры» мела и пыль по краям
        let pore = board.withAlphaComponent(0.6).cgColor
        let dust = UIColor.white.withAlphaComponent(0.22 * strength).cgColor
        let seq = closed ? pts + [pts[0]] : pts
        for i in 0..<(seq.count - 1) {
            let a = seq[i], b = seq[i + 1]
            let len = hypot(b.x - a.x, b.y - a.y)
            if len < 0.01 { continue }
            let nx = -(b.y - a.y) / len, ny = (b.x - a.x) / len
            var d: CGFloat = 0
            while d < len {
                let t = d / len
                let px = a.x + (b.x - a.x) * t, py = a.y + (b.y - a.y) * t
                let roll = rng.r(0, 1)
                if roll < 0.45 {
                    let o = rng.r(-0.45, 0.45) * width
                    let s = rng.r(0.5, 1.3)
                    ctx.setFillColor(pore)
                    ctx.fillEllipse(in: CGRect(x: px + nx * o - s / 2, y: py + ny * o - s / 2, width: s, height: s))
                } else if roll < 0.6 {
                    let o = rng.r(-1.4, 1.4) * width
                    let s = rng.r(0.4, 1.1)
                    ctx.setFillColor(dust)
                    ctx.fillEllipse(in: CGRect(x: px + nx * o - s / 2, y: py + ny * o - s / 2, width: s, height: s))
                }
                d += 1.6
            }
        }
        ctx.restoreGState()
    }

    /// Чуть «рукотворная» прямая: разбита на кусочки с лёгким дрожанием.
    static func wobbly(from a: CGPoint, to b: CGPoint, rng: inout SeededRNG, amp: CGFloat = 0.8) -> [CGPoint] {
        let len = Geo.dist(a, b)
        let n = max(2, Int(len / 18))
        return (0...n).map { i in
            let t = CGFloat(i) / CGFloat(n)
            let j: CGFloat = (i == 0 || i == n) ? 0 : 1
            return CGPoint(x: a.x + (b.x - a.x) * t + rng.r(-amp, amp) * j,
                           y: a.y + (b.y - a.y) * t + rng.r(-amp, amp) * j)
        }
    }

    // MARK: - Доска

    static func boardTexture(size: CGSize) -> SKTexture {
        var rng = SeededRNG(seed: 42)
        let img = render(size: size, opaque: true) { ctx in
            ctx.setFillColor(board.cgColor)
            ctx.fill(CGRect(origin: .zero, size: size))

            // следы от тряпки
            ctx.setLineCap(.round)
            for _ in 0..<14 {
                let p = CGMutablePath()
                let c = CGPoint(x: rng.r(0, size.width), y: rng.r(0, size.height))
                let s = rng.r(0, .pi * 2)
                p.addArc(center: c, radius: rng.r(60, 220), startAngle: s, endAngle: s + rng.r(0.6, 1.8), clockwise: false)
                ctx.addPath(p)
                ctx.setStrokeColor(UIColor.white.withAlphaComponent(rng.r(0.012, 0.03)).cgColor)
                ctx.setLineWidth(rng.r(30, 70))
                ctx.strokePath()
            }

            // меловая пыль
            let n = Int(size.width * size.height / 120)
            for _ in 0..<n {
                let s = rng.r(0.5, 1.6)
                ctx.setFillColor(UIColor.white.withAlphaComponent(rng.r(0.02, 0.07)).cgColor)
                ctx.fillEllipse(in: CGRect(x: rng.r(0, size.width), y: rng.r(0, size.height), width: s, height: s))
            }

            // виньетка
            let colors = [UIColor.clear.cgColor, UIColor.black.withAlphaComponent(0.35).cgColor] as CFArray
            if let g = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors, locations: [0, 1]) {
                let c = CGPoint(x: size.width / 2, y: size.height / 2)
                ctx.drawRadialGradient(g, startCenter: c, startRadius: min(size.width, size.height) * 0.3,
                                       endCenter: c, endRadius: max(size.width, size.height) * 0.75,
                                       options: [.drawsAfterEndLocation])
            }
        }
        return SKTexture(image: img)
    }

    /// Пол и боковые стенки, нарисованные мелом.
    static func frameTexture(size: CGSize, floorY: CGFloat, inset: CGFloat) -> SKTexture {
        var rng = SeededRNG(seed: 7)
        let img = render(size: size) { ctx in
            let floor = wobbly(from: CGPoint(x: 0, y: floorY), to: CGPoint(x: size.width, y: floorY), rng: &rng)
            chalkLine(floor, closed: false, width: 4, in: ctx, rng: &rng)
            let l = wobbly(from: CGPoint(x: inset, y: floorY), to: CGPoint(x: inset, y: size.height), rng: &rng)
            chalkLine(l, closed: false, width: 2.5, in: ctx, rng: &rng, strength: 0.55)
            let r = wobbly(from: CGPoint(x: size.width - inset, y: floorY), to: CGPoint(x: size.width - inset, y: size.height), rng: &rng)
            chalkLine(r, closed: false, width: 2.5, in: ctx, rng: &rng, strength: 0.55)
        }
        return SKTexture(image: img)
    }

    // MARK: - Нарисованная фигура

    /// Текстура фигуры: меловой контур + штриховка. Возвращает anchorPoint, совпадающий с (0,0) контура.
    static func shapeTexture(outline pts: [CGPoint], seed: UInt64) -> (SKTexture, CGPoint) {
        var rng = SeededRNG(seed: seed)
        let minX = pts.map(\.x).min() ?? 0, maxX = pts.map(\.x).max() ?? 1
        let minY = pts.map(\.y).min() ?? 0, maxY = pts.map(\.y).max() ?? 1
        let pad: CGFloat = 6
        let size = CGSize(width: maxX - minX + 2 * pad, height: maxY - minY + 2 * pad)

        let img = render(size: size) { ctx in
            ctx.translateBy(x: -minX + pad, y: -minY + pad)
            let path = CGMutablePath()
            path.addLines(between: pts)
            path.closeSubpath()

            ctx.addPath(path)
            ctx.setFillColor(UIColor.white.withAlphaComponent(0.04).cgColor)
            ctx.fillPath()

            // штриховка под 45°
            ctx.saveGState()
            ctx.addPath(path)
            ctx.clip()
            ctx.setLineCap(.round)
            let h = maxY - minY
            var d: CGFloat = -h
            while d < maxX - minX {
                let j = rng.r(-1.5, 1.5)
                ctx.move(to: CGPoint(x: minX + d + j, y: minY))
                ctx.addLine(to: CGPoint(x: minX + d + h + j, y: maxY))
                ctx.setStrokeColor(UIColor.white.withAlphaComponent(rng.r(0.07, 0.14)).cgColor)
                ctx.setLineWidth(rng.r(1.0, 1.8))
                ctx.strokePath()
                d += 9
            }
            ctx.restoreGState()

            chalkLine(pts, closed: true, width: 4, in: ctx, rng: &rng)
        }
        let anchor = CGPoint(x: (-minX + pad) / size.width, y: (-minY + pad) / size.height)
        return (SKTexture(image: img), anchor)
    }

    /// Маятник: «верёвка» от точки подвеса (0,0) вниз и брусок на конце. anchorPoint — точка подвеса.
    static func pendulumTexture(rope: CGFloat, bar: [CGPoint], seed: UInt64) -> (SKTexture, CGPoint) {
        var rng = SeededRNG(seed: seed)
        let all = bar + [CGPoint(x: 0, y: 0)]
        let minX = all.map(\.x).min()! - 8, maxX = all.map(\.x).max()! + 8
        let minY = all.map(\.y).min()! - 8, maxY: CGFloat = 8
        let size = CGSize(width: maxX - minX, height: maxY - minY)
        let img = render(size: size) { ctx in
            ctx.translateBy(x: -minX, y: -minY)
            let r = wobbly(from: CGPoint(x: 0, y: 0), to: CGPoint(x: 0, y: bar[2].y), rng: &rng, amp: 0.6)
            chalkLine(r, closed: false, width: 2, in: ctx, rng: &rng, strength: 0.7)
            let ring = (0..<12).map { i -> CGPoint in
                let a = CGFloat(i) / 12 * 2 * .pi
                return CGPoint(x: 4 * cos(a), y: 4 * sin(a))
            }
            chalkLine(ring, closed: true, width: 2.5, in: ctx, rng: &rng)
            let path = CGMutablePath(); path.addLines(between: bar); path.closeSubpath()
            ctx.addPath(path)
            ctx.setFillColor(UIColor.white.withAlphaComponent(0.06).cgColor)
            ctx.fillPath()
            chalkLine(bar, closed: true, width: 4, in: ctx, rng: &rng)
        }
        return (SKTexture(image: img), CGPoint(x: -minX / size.width, y: -minY / size.height))
    }

    /// Батут длиной L: мат сверху, под ним пружины-зигзаги, рама и ножки.
    /// Возвращает текстуру и anchorPoint, совпадающий с центром мата.
    static func trampolineTexture(length L: CGFloat, seed: UInt64) -> (SKTexture, CGPoint) {
        var rng = SeededRNG(seed: seed)
        let pad: CGFloat = 8
        let size = CGSize(width: L + 2 * pad, height: 58)
        let matY: CGFloat = 44, matH: CGFloat = 8, frameY: CGFloat = 24
        let img = render(size: size) { ctx in
            let x0 = pad, x1 = pad + L
            // мат
            let mat = [CGPoint(x: x0, y: matY - matH / 2), CGPoint(x: x1, y: matY - matH / 2),
                       CGPoint(x: x1, y: matY + matH / 2), CGPoint(x: x0, y: matY + matH / 2)]
            let path = CGMutablePath(); path.addLines(between: mat); path.closeSubpath()
            ctx.addPath(path)
            ctx.setFillColor(UIColor.white.withAlphaComponent(0.18).cgColor)
            ctx.fillPath()
            chalkLine(mat, closed: true, width: 3, in: ctx, rng: &rng)
            // рама и ножки
            chalkLine(wobbly(from: CGPoint(x: x0 + 2, y: frameY), to: CGPoint(x: x1 - 2, y: frameY), rng: &rng, amp: 0.5),
                      closed: false, width: 2.5, in: ctx, rng: &rng)
            chalkLine([CGPoint(x: x0 + 4, y: frameY), CGPoint(x: x0 - 2, y: 4)], closed: false, width: 2.5, in: ctx, rng: &rng)
            chalkLine([CGPoint(x: x1 - 4, y: frameY), CGPoint(x: x1 + 2, y: 4)], closed: false, width: 2.5, in: ctx, rng: &rng)
            // пружины
            for k in [0.2, 0.5, 0.8] as [CGFloat] {
                let x = x0 + L * k
                var z: [CGPoint] = []
                let top = matY - matH / 2, steps = 6
                for i in 0...steps {
                    let y = frameY + (top - frameY) * CGFloat(i) / CGFloat(steps)
                    z.append(CGPoint(x: x + (i == 0 || i == steps ? 0 : (i % 2 == 0 ? -4 : 4)), y: y))
                }
                chalkLine(z, closed: false, width: 2, in: ctx, rng: &rng, strength: 0.85)
            }
        }
        return (SKTexture(image: img), CGPoint(x: (pad + L / 2) / size.width, y: matY / size.height))
    }

    // MARK: - Пылинка для эффекта осыпания

    static func dotTexture() -> SKTexture {
        let s: CGFloat = 8
        let img = render(size: CGSize(width: s, height: s), flipped: false) { ctx in
            let colors = [UIColor.white.cgColor, UIColor.white.withAlphaComponent(0).cgColor] as CFArray
            if let g = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors, locations: [0.2, 1]) {
                let c = CGPoint(x: s / 2, y: s / 2)
                ctx.drawRadialGradient(g, startCenter: c, startRadius: 0, endCenter: c, endRadius: s / 2, options: [])
            }
        }
        return SKTexture(image: img)
    }

    // MARK: - Мячик (цветной)

    static func ballTexture(radius r: CGFloat) -> SKTexture {
        let s = 2 * r + 2
        let img = render(size: CGSize(width: s, height: s), flipped: false) { ctx in
            let rect = CGRect(x: 1, y: 1, width: 2 * r, height: 2 * r)
            ctx.saveGState()
            ctx.addEllipse(in: rect)
            ctx.clip()
            let colors = [UIColor(red: 1, green: 0.38, blue: 0.3, alpha: 1).cgColor,
                          UIColor(red: 0.7, green: 0.07, blue: 0.1, alpha: 1).cgColor] as CFArray
            if let g = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors, locations: [0, 1]) {
                ctx.drawRadialGradient(g, startCenter: CGPoint(x: 1 + r * 0.7, y: 1 + r * 0.65), startRadius: 0,
                                       endCenter: CGPoint(x: 1 + r, y: 1 + r), endRadius: r * 1.05,
                                       options: [.drawsAfterEndLocation])
            }
            // жёлтая полоса — чтобы было видно вращение
            ctx.translateBy(x: 1 + r, y: 1 + r)
            ctx.rotate(by: -0.5)
            ctx.setFillColor(UIColor(red: 1, green: 0.84, blue: 0.2, alpha: 1).cgColor)
            ctx.fill(CGRect(x: -r * 1.2, y: -r * 0.22, width: r * 2.4, height: r * 0.44))
            ctx.setFillColor(UIColor.white.withAlphaComponent(0.9).cgColor)
            ctx.fill(CGRect(x: -r * 1.2, y: -r * 0.28, width: r * 2.4, height: r * 0.07))
            ctx.fill(CGRect(x: -r * 1.2, y: r * 0.21, width: r * 2.4, height: r * 0.07))
            ctx.restoreGState()

            ctx.setFillColor(UIColor.white.withAlphaComponent(0.35).cgColor)
            ctx.fillEllipse(in: CGRect(x: 1 + r * 0.45, y: 1 + r * 0.35, width: r * 0.55, height: r * 0.38))
            ctx.setStrokeColor(UIColor(red: 0.45, green: 0.03, blue: 0.05, alpha: 0.8).cgColor)
            ctx.setLineWidth(1)
            ctx.strokeEllipse(in: rect.insetBy(dx: 0.5, dy: 0.5))
        }
        return SKTexture(image: img)
    }

    /// Пунктирный меловой силуэт мячика на месте старта.
    static func ballOutlineTexture(radius r: CGFloat) -> SKTexture {
        var rng = SeededRNG(seed: 77)
        let s = 2 * r + 10
        let img = render(size: CGSize(width: s, height: s)) { ctx in
            let c = CGPoint(x: s / 2, y: s / 2)
            let dashes = 12
            for i in 0..<dashes {
                let a0 = CGFloat(i) / CGFloat(dashes) * 2 * .pi
                let pts = (0...4).map { k -> CGPoint in
                    let a = a0 + CGFloat(k) / 4 * (.pi * 2 / CGFloat(dashes)) * 0.6
                    return CGPoint(x: c.x + cos(a) * r, y: c.y + sin(a) * r)
                }
                chalkLine(pts, closed: false, width: 2.5, in: ctx, rng: &rng)
            }
            // внутри — круговая стрелка «вернуть мячик»
            let k = r / 11 * 0.6
            for st in iconStrokes(.undo) {
                chalkLine(st.pts.map { CGPoint(x: c.x + $0.x * k, y: c.y + $0.y * k) },
                          closed: st.closed, width: 2, in: ctx, rng: &rng, strength: 0.85)
            }
        }
        return SKTexture(image: img)
    }

    // MARK: - Титульный экран

    /// Надпись «Мелок», нарисованная мелом (буквы — ломаные в долях высоты буквы).
    static func titleTexture(height h: CGFloat) -> SKTexture {
        typealias Glyph = (width: CGFloat, strokes: [[(CGFloat, CGFloat)]], closed: [Bool])
        let ellipse: [(CGFloat, CGFloat)] = (0..<28).map { i in
            let a = CGFloat(i) / 28 * 2 * .pi
            return (0.27 + 0.25 * cos(a), 0.3 + 0.3 * sin(a))
        }
        let glyphs: [Glyph] = [
            (0.82, [[(0, 0), (0.02, 1), (0.41, 0.36), (0.8, 1), (0.82, 0)]], [false]),                        // М
            (0.55, [[(0.04, 0.3), (0.51, 0.31), (0.5, 0.43), (0.42, 0.56), (0.27, 0.61), (0.12, 0.55),
                     (0.03, 0.4), (0.03, 0.2), (0.12, 0.05), (0.27, 0), (0.42, 0.03), (0.52, 0.11)]], [false]), // е
            (0.56, [[(0, 0.01), (0.09, 0.05), (0.15, 0.25), (0.18, 0.6), (0.53, 0.6), (0.54, 0)]], [false]),   // л
            (0.55, [ellipse], [true]),                                                                        // о
            (0.5, [[(0.02, 0), (0.02, 0.61)], [(0.47, 0.61), (0.05, 0.3), (0.5, 0)]], [false, false]),          // к
        ]
        let gap: CGFloat = 0.16, w: CGFloat = 6
        let totalW = glyphs.reduce(0) { $0 + $1.width } + gap * CGFloat(glyphs.count - 1)
        let pad: CGFloat = 10
        let size = CGSize(width: totalW * h + 2 * pad, height: h + 2 * pad)
        var rng = SeededRNG(seed: 2024)
        let img = render(size: size) { ctx in
            var x0 = pad
            for g in glyphs {
                for (i, stroke) in g.strokes.enumerated() {
                    let pts = stroke.map { CGPoint(x: x0 + $0.0 * h, y: pad + $0.1 * h) }
                    chalkLine(pts, closed: g.closed[i], width: w, in: ctx, rng: &rng)
                }
                x0 += (g.width + gap) * h
            }
        }
        return SKTexture(image: img)
    }

    /// Меловая стрелка-уголок «‹» или «›» для листания страниц.
    static func chevronTexture(left: Bool) -> SKTexture {
        var rng = SeededRNG(seed: left ? 61 : 62)
        let w: CGFloat = 20, h: CGFloat = 44
        let img = render(size: CGSize(width: w, height: h)) { ctx in
            let pts = left
                ? [CGPoint(x: w - 5, y: h - 6), CGPoint(x: 5, y: h / 2), CGPoint(x: w - 5, y: 6)]
                : [CGPoint(x: 5, y: h - 6), CGPoint(x: w - 5, y: h / 2), CGPoint(x: 5, y: 6)]
            chalkLine(pts, closed: false, width: 3.5, in: ctx, rng: &rng)
        }
        return SKTexture(image: img)
    }

    /// Меловая рамка плитки уровня.
    static func tileTexture(size s: CGFloat, seed: UInt64) -> SKTexture {
        var rng = SeededRNG(seed: seed)
        let pad: CGFloat = 6
        let img = render(size: CGSize(width: s + 2 * pad, height: s + 2 * pad)) { ctx in
            let r: CGFloat = min(14, s * 0.22)
            var pts: [CGPoint] = []
            let corners = [(s - r, s - r, 0.0), (r, s - r, 90.0), (r, r, 180.0), (s - r, r, 270.0)]
            for (cx, cy, start) in corners {
                for k in 0...6 {
                    let a = CGFloat(start + Double(k) * 15) * .pi / 180
                    pts.append(CGPoint(x: pad + cx + r * cos(a) + rng.r(-0.6, 0.6), y: pad + cy + r * sin(a) + rng.r(-0.6, 0.6)))
                }
            }
            chalkLine(pts, closed: true, width: 3.5, in: ctx, rng: &rng)
        }
        return SKTexture(image: img)
    }

    /// Текст «мелом»: обычный шрифт (с кириллицей) + меловые поры и пыль.
    static func textTexture(_ text: String, fontSize: CGFloat) -> SKTexture {
        let font = ChalkPlatform.font(size: fontSize)
        let attrs: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: UIColor.white.withAlphaComponent(0.85)]
        let ts = (text as NSString).size(withAttributes: attrs)
        let pad: CGFloat = 6
        let size = CGSize(width: ceil(ts.width) + 2 * pad, height: ceil(ts.height) + 2 * pad)
        var rng = SeededRNG(seed: UInt64(text.unicodeScalars.reduce(7) { $0 &* 31 &+ UInt64($1.value) }))
        let img = render(size: size, flipped: false) { ctx in
            (text as NSString).draw(at: CGPoint(x: pad, y: pad), withAttributes: attrs)
            // поры: выбиваем мелкие точки из букв
            ctx.setBlendMode(.destinationOut)
            let n = Int(size.width * size.height / 6)
            for _ in 0..<n {
                let d = rng.r(0.5, 1.4)
                ctx.setFillColor(UIColor.black.withAlphaComponent(rng.r(0.3, 0.9)).cgColor)
                ctx.fillEllipse(in: CGRect(x: rng.r(0, size.width), y: rng.r(0, size.height), width: d, height: d))
            }
        }
        return SKTexture(image: img)
    }

    /// Точки, из которых «нарисованы» буквы надписи (для эффекта осыпания), относительно центра надписи.
    /// Идут слева направо, чтобы осыпание бежало волной, как у линий в игре.
    static func textDustPoints(_ text: String, fontSize: CGFloat, fontName: String? = nil, step: CGFloat = 2.5) -> [CGPoint] {
        let font = ChalkPlatform.font(size: fontSize, name: fontName)
        let attrs: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: UIColor.white]
        let ts = (text as NSString).size(withAttributes: attrs)
        let pad: CGFloat = 6
        let w = Int(ceil(ts.width + 2 * pad)), h = Int(ceil(ts.height + 2 * pad))
        guard w > 0, h > 0,
              let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w,
                                  space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.alphaOnly.rawValue)
        else { return [] }
        ChalkPlatform.pushContext(ctx)
        ctx.translateBy(x: 0, y: CGFloat(h)); ctx.scaleBy(x: 1, y: -1)
        (text as NSString).draw(at: CGPoint(x: pad, y: pad), withAttributes: attrs)
        ChalkPlatform.popContext()
        guard let data = ctx.data?.assumingMemoryBound(to: UInt8.self) else { return [] }
        var pts: [CGPoint] = []
        var x: CGFloat = 0
        while x < CGFloat(w) {
            var y: CGFloat = 0
            while y < CGFloat(h) {
                // строки буфера идут сверху вниз
                if data[Int(y) * w + Int(x)] > 128 {
                    pts.append(CGPoint(x: x - CGFloat(w) / 2, y: CGFloat(h) / 2 - y))
                }
                y += step
            }
            x += step
        }
        return pts
    }

    /// Контур прямоугольника со скруглёнными углами (точки, центр в (0,0)).
    static func roundedRectOutline(size s: CGSize, radius r: CGFloat) -> [CGPoint] {
        var pts: [CGPoint] = []
        let corners: [(CGFloat, CGFloat, CGFloat)] = [(s.width / 2 - r, s.height / 2 - r, 0), (-s.width / 2 + r, s.height / 2 - r, 90),
                                                      (-s.width / 2 + r, -s.height / 2 + r, 180), (s.width / 2 - r, -s.height / 2 + r, 270)]
        for (cx, cy, start) in corners {
            for k in 0...6 {
                let a = (start + CGFloat(k) * 15) * .pi / 180
                pts.append(CGPoint(x: cx + r * cos(a), y: cy + r * sin(a)))
            }
        }
        return pts
    }

    /// Меловая рамка-прямоугольник со скруглёнными углами (окно).
    static func roundedRectTexture(size s: CGSize, radius r: CGFloat, seed: UInt64) -> SKTexture {
        var rng = SeededRNG(seed: seed)
        let pad: CGFloat = 6
        let img = render(size: CGSize(width: s.width + 2 * pad, height: s.height + 2 * pad)) { ctx in
            var pts: [CGPoint] = []
            let corners: [(CGFloat, CGFloat, CGFloat)] = [(s.width - r, s.height - r, 0), (r, s.height - r, 90), (r, r, 180), (s.width - r, r, 270)]
            for (cx, cy, start) in corners {
                for k in 0...6 {
                    let a = (start + CGFloat(k) * 15) * .pi / 180
                    pts.append(CGPoint(x: pad + cx + r * cos(a) + rng.r(-0.6, 0.6), y: pad + cy + r * sin(a) + rng.r(-0.6, 0.6)))
                }
            }
            chalkLine(pts, closed: true, width: 3.5, in: ctx, rng: &rng)
        }
        return SKTexture(image: img)
    }

    /// Меловая рамка горизонтальной кнопки.
    static func buttonTexture(size s: CGSize, seed: UInt64) -> SKTexture {
        var rng = SeededRNG(seed: seed)
        let pad: CGFloat = 6
        let img = render(size: CGSize(width: s.width + 2 * pad, height: s.height + 2 * pad)) { ctx in
            let r = s.height / 2
            var pts: [CGPoint] = []
            for k in 0...12 {   // правый полукруг
                let a = -CGFloat.pi / 2 + CGFloat(k) / 12 * .pi
                pts.append(CGPoint(x: pad + s.width - r + r * cos(a), y: pad + r + r * sin(a)))
            }
            for k in 0...12 {   // левый полукруг
                let a = CGFloat.pi / 2 + CGFloat(k) / 12 * .pi
                pts.append(CGPoint(x: pad + r + r * cos(a), y: pad + r + r * sin(a)))
            }
            chalkLine(pts.map { CGPoint(x: $0.x + rng.r(-0.5, 0.5), y: $0.y + rng.r(-0.5, 0.5)) },
                      closed: true, width: 3.5, in: ctx, rng: &rng)
        }
        return SKTexture(image: img)
    }

    // MARK: - Корзинка (цветная, плетёная)

    static let basketPad: CGFloat = 3

    /// back — тёмная внутренность (рисуется за мячиком), front — плетёная стенка (перед мячиком).
    static func basketTexture(w: CGFloat, h: CGFloat, bottom bb: CGFloat, front: Bool) -> SKTexture {
        let pad = basketPad
        let size = CGSize(width: w + 2 * pad, height: h + 2 * pad)
        let img = render(size: size) { ctx in
            ctx.translateBy(x: size.width / 2, y: pad)
            let trap = CGMutablePath()
            trap.addLines(between: [CGPoint(x: -bb / 2, y: 0), CGPoint(x: bb / 2, y: 0),
                                    CGPoint(x: w / 2, y: h), CGPoint(x: -w / 2, y: h)])
            trap.closeSubpath()

            if !front {
                ctx.addPath(trap)
                ctx.setFillColor(UIColor(red: 0.2, green: 0.12, blue: 0.06, alpha: 1).cgColor)
                ctx.fillPath()
                return
            }

            ctx.saveGState()
            ctx.addPath(trap)
            ctx.clip()
            // стойки
            ctx.setFillColor(UIColor(red: 0.42, green: 0.26, blue: 0.11, alpha: 1).cgColor)
            var x = -w / 2 + 4
            while x < w / 2 {
                ctx.fill(CGRect(x: x, y: 0, width: 3, height: h))
                x += 11
            }
            // плетение
            var y: CGFloat = 2
            var row = 0
            while y < h - 6 {
                var sx = -w / 2 - 11 + (row % 2 == 0 ? 0 : 5.5)
                while sx < w / 2 {
                    let c = 0.72 + 0.08 * sin(sx * 0.7 + y)
                    ctx.setFillColor(UIColor(red: c, green: c * 0.72, blue: c * 0.4, alpha: 1).cgColor)
                    let seg = CGPath(roundedRect: CGRect(x: sx + 1, y: y, width: 9.5, height: 5.5), cornerWidth: 2.5, cornerHeight: 2.5, transform: nil)
                    ctx.addPath(seg)
                    ctx.fillPath()
                    sx += 11
                }
                y += 7.5
                row += 1
            }
            ctx.restoreGState()

            // ободок и дно
            let rim = CGPath(roundedRect: CGRect(x: -w / 2 - 2, y: h - 6, width: w + 4, height: 7), cornerWidth: 3.5, cornerHeight: 3.5, transform: nil)
            ctx.addPath(rim)
            ctx.setFillColor(UIColor(red: 0.55, green: 0.34, blue: 0.14, alpha: 1).cgColor)
            ctx.fillPath()
            ctx.setFillColor(UIColor(red: 0.85, green: 0.62, blue: 0.35, alpha: 1).cgColor)
            ctx.fill(CGRect(x: -w / 2 + 1, y: h - 1.5, width: w - 2, height: 1))
            ctx.setFillColor(UIColor(red: 0.38, green: 0.22, blue: 0.09, alpha: 1).cgColor)
            ctx.fill(CGRect(x: -bb / 2, y: 0, width: bb, height: 4))
        }
        return SKTexture(image: img)
    }

    // MARK: - Значки (мелом)

    enum Icon { case drop, undo, reset, check, cross, eraser, restart, gear }

    /// Линии значка (центр в (0,0), y вверх) — по ним он и рисуется, и осыпается.
    static func iconStrokes(_ icon: Icon) -> [(pts: [CGPoint], closed: Bool, width: CGFloat)] {
        var out: [(pts: [CGPoint], closed: Bool, width: CGFloat)] = []
        func line(_ p: [(CGFloat, CGFloat)], w: CGFloat = 3, closed: Bool = false) {
            out.append((p.map { CGPoint(x: $0.0, y: $0.1) }, closed, w))
        }
        switch icon {
        case .drop:   // стрелка вниз
            line([(0, 13), (0, -11)])
            line([(-8, -3), (0, -12), (8, -3)])
        case .undo:   // круговая стрелка против часовой ↺
            let r: CGFloat = 11
            let arc = stride(from: 60.0, through: 330.0, by: 10.0).map { deg -> (CGFloat, CGFloat) in
                let a = CGFloat(deg) * .pi / 180
                return (r * cos(a), r * sin(a))
            }
            line(arc)
            let a = CGFloat(330) * .pi / 180
            let tip = (r * cos(a), r * sin(a))
            let d = (-sin(a), cos(a)), n = (-d.1, d.0)
            line([(tip.0 - 7 * d.0 + 5 * n.0, tip.1 - 7 * d.1 + 5 * n.1),
                  tip,
                  (tip.0 - 7 * d.0 - 5 * n.0, tip.1 - 7 * d.1 - 5 * n.1)])
        case .reset:  // мусорная корзина — стереть всё
            line([(-12, 8), (12, 8)])
            line([(-4, 8), (-4, 12), (4, 12), (4, 8)], w: 2.5)
            line([(-9, 5), (-7, -13), (7, -13), (9, 5)])
            line([(-3, 1), (-2.5, -9)], w: 2)
            line([(3, 1), (2.5, -9)], w: 2)
        case .eraser:  // ластик (отменить последнюю фигуру): наклонный брусок с «рукавом» и след стирания
            let ang: CGFloat = 25 * .pi / 180
            func rot(_ x: CGFloat, _ y: CGFloat) -> (CGFloat, CGFloat) {
                (x * cos(ang) - y * sin(ang) + 2, x * sin(ang) + y * cos(ang) + 4)
            }
            line([rot(-12, -6), rot(12, -6), rot(12, 6), rot(-12, 6)], closed: true)
            line([rot(-3, -6), rot(-3, 6)], w: 2.5)
            line([(-16, -13), (-11, -10), (-6, -13), (-1, -10), (4, -13)], w: 2)
        case .restart:  // начать уровень заново: круг и две круговые стрелки
            let ring = (0..<24).map { i -> (CGFloat, CGFloat) in
                let a = CGFloat(i) / 24 * 2 * .pi
                return (16 * cos(a), 16 * sin(a))
            }
            line(ring, closed: true)
            func arrowArc(from: CGFloat, to: CGFloat) {
                let r: CGFloat = 8.5
                let arc = stride(from: from, through: to, by: 10).map { deg -> (CGFloat, CGFloat) in
                    let a = deg * .pi / 180
                    return (r * cos(a), r * sin(a))
                }
                line(arc, w: 2.5)
                let a = to * .pi / 180
                let tip = (r * cos(a), r * sin(a))
                let d = (-sin(a), cos(a)), n = (cos(a), sin(a))
                line([(tip.0 - 5 * d.0 + 4 * n.0, tip.1 - 5 * d.1 + 4 * n.1), tip,
                      (tip.0 - 5 * d.0 - 4 * n.0, tip.1 - 5 * d.1 - 4 * n.1)], w: 2.5)
            }
            arrowArc(from: 30, to: 150)
            arrowArc(from: 210, to: 330)
        case .gear:   // шестерёнка — настройки (выбор иконки)
            let ring = (0..<20).map { i -> (CGFloat, CGFloat) in
                let a = CGFloat(i) / 20 * 2 * .pi
                return (10 * cos(a), 10 * sin(a))
            }
            line(ring, w: 3, closed: true)
            let hub = (0..<12).map { i -> (CGFloat, CGFloat) in
                let a = CGFloat(i) / 12 * 2 * .pi
                return (4 * cos(a), 4 * sin(a))
            }
            line(hub, w: 2.5, closed: true)
            for k in 0..<8 {       // зубцы
                let a = CGFloat(k) / 8 * 2 * .pi
                line([(11 * cos(a), 11 * sin(a)), (16 * cos(a), 16 * sin(a))], w: 4.5)
            }
        case .check:
            line([(-13, 0), (-4, -10), (14, 12)], w: 4.5)
        case .cross:
            line([(-11, -11), (11, 11)], w: 4.5)
            line([(-11, 11), (11, -11)], w: 4.5)
        }
        return out
    }

    static func iconTexture(_ icon: Icon, size: CGFloat = 44) -> SKTexture {
        var rng = SeededRNG(seed: 100)
        let img = render(size: CGSize(width: size, height: size)) { ctx in
            ctx.translateBy(x: size / 2, y: size / 2)
            for st in iconStrokes(icon) {
                chalkLine(st.pts, closed: st.closed, width: st.width, in: ctx, rng: &rng)
            }
        }
        return SKTexture(image: img)
    }
}
