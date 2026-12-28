import Cocoa

// MARK: - Lode Runner: рисование поля, предметов и фигур
//
// Пять видов подземелья по кругу: шахта, джунгли, лёд, пустыня, лава. Всё рисуется кодом, без картинок.
// Фон и плитки складываются в готовое изображение (LodeView.sceneImage) и перерисовываются, только когда поле изменилось.
// Обманный кирпич «X» обязан выглядеть в точности как обычный, а скрытая лестница «S» — ничем себя не выдавать.

struct LodeRGB {
    let r: CGFloat, g: CGFloat, b: CGFloat
    init(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat) { self.r = r; self.g = g; self.b = b }
    func mul(_ m: CGFloat) -> LodeRGB { return LodeRGB(min(1, r * m), min(1, g * m), min(1, b * m)) }
    func mix(_ o: LodeRGB, _ t: CGFloat) -> LodeRGB { return LodeRGB(r + (o.r - r) * t, g + (o.g - g) * t, b + (o.b - b) * t) }
    func cg(_ a: CGFloat = 1) -> CGColor { return CGColor(srgbRed: r, green: g, blue: b, alpha: a) }
    static let white = LodeRGB(1, 1, 1), black = LodeRGB(0, 0, 0), gold = LodeRGB(1, 0.82, 0.30)
}

struct LodeTheme {
    enum Edge { case sand, grass, snow, lava }
    let top: LodeRGB, bot: LodeRGB, rock: LodeRGB       // воздух пещеры и глыбы вдали
    let brick: LodeRGB, mortar: LodeRGB, stone: LodeRGB
    let edge: LodeRGB, kind: Edge                        // верхняя кромка площадок
    let wood: LodeRGB, rope: LodeRGB, lamp: LodeRGB

    static let all: [LodeTheme] = [
        LodeTheme(top: LodeRGB(0.13, 0.11, 0.20), bot: LodeRGB(0.05, 0.04, 0.09), rock: LodeRGB(0.24, 0.19, 0.32),
                  brick: LodeRGB(0.78, 0.36, 0.20), mortar: LodeRGB(0.25, 0.09, 0.07), stone: LodeRGB(0.50, 0.52, 0.60),
                  edge: LodeRGB(0.98, 0.70, 0.42), kind: .sand,
                  wood: LodeRGB(0.80, 0.56, 0.30), rope: LodeRGB(0.90, 0.76, 0.48), lamp: LodeRGB(1, 0.74, 0.35)),
        LodeTheme(top: LodeRGB(0.05, 0.17, 0.15), bot: LodeRGB(0.02, 0.06, 0.07), rock: LodeRGB(0.10, 0.29, 0.23),
                  brick: LodeRGB(0.47, 0.50, 0.36), mortar: LodeRGB(0.13, 0.16, 0.11), stone: LodeRGB(0.42, 0.48, 0.50),
                  edge: LodeRGB(0.42, 0.78, 0.28), kind: .grass,
                  wood: LodeRGB(0.66, 0.50, 0.28), rope: LodeRGB(0.50, 0.72, 0.32), lamp: LodeRGB(0.75, 1, 0.55)),
        LodeTheme(top: LodeRGB(0.10, 0.22, 0.40), bot: LodeRGB(0.03, 0.07, 0.17), rock: LodeRGB(0.20, 0.38, 0.60),
                  brick: LodeRGB(0.36, 0.62, 0.86), mortar: LodeRGB(0.10, 0.22, 0.42), stone: LodeRGB(0.56, 0.64, 0.76),
                  edge: LodeRGB(0.95, 0.98, 1), kind: .snow,
                  wood: LodeRGB(0.72, 0.60, 0.50), rope: LodeRGB(0.80, 0.90, 1), lamp: LodeRGB(0.60, 0.88, 1)),
        LodeTheme(top: LodeRGB(0.30, 0.19, 0.12), bot: LodeRGB(0.11, 0.06, 0.05), rock: LodeRGB(0.44, 0.29, 0.17),
                  brick: LodeRGB(0.87, 0.66, 0.36), mortar: LodeRGB(0.36, 0.22, 0.10), stone: LodeRGB(0.60, 0.50, 0.42),
                  edge: LodeRGB(1, 0.88, 0.58), kind: .sand,
                  wood: LodeRGB(0.62, 0.38, 0.22), rope: LodeRGB(0.95, 0.85, 0.60), lamp: LodeRGB(1, 0.80, 0.40)),
        LodeTheme(top: LodeRGB(0.13, 0.04, 0.06), bot: LodeRGB(0.30, 0.07, 0.03), rock: LodeRGB(0.30, 0.10, 0.09),
                  brick: LodeRGB(0.40, 0.27, 0.31), mortar: LodeRGB(0.80, 0.27, 0.05), stone: LodeRGB(0.36, 0.36, 0.42),
                  edge: LodeRGB(1, 0.50, 0.15), kind: .lava,
                  wood: LodeRGB(0.62, 0.62, 0.68), rope: LodeRGB(0.80, 0.78, 0.75), lamp: LodeRGB(1, 0.50, 0.20))
    ]
}

/// Одежда бегуна и охранников
struct LodeLook {
    let suit: LodeRGB, pants: LodeRGB, skin: LodeRGB, hat: LodeRGB, boots: LodeRGB
    static let runner = LodeLook(suit: LodeRGB(0.20, 0.52, 0.95), pants: LodeRGB(0.16, 0.22, 0.44), skin: LodeRGB(1, 0.80, 0.62),
                                 hat: LodeRGB(1, 0.80, 0.20), boots: LodeRGB(0.36, 0.20, 0.12))
    static let demon = LodeLook(suit: LodeRGB(0.55, 0.20, 0.80), pants: LodeRGB(0.24, 0.08, 0.36), skin: LodeRGB(0.80, 0.50, 0.50),
                                hat: LodeRGB(0.12, 0.05, 0.16), boots: LodeRGB(0.08, 0.05, 0.10))
    static let guardian = LodeLook(suit: LodeRGB(0.86, 0.20, 0.26), pants: LodeRGB(0.34, 0.10, 0.20), skin: LodeRGB(0.93, 0.76, 0.62),
                                   hat: LodeRGB(0.26, 0.14, 0.30), boots: LodeRGB(0.12, 0.10, 0.14))
}

/// Поза: точки суставов. Руки и ноги — (кисть или стопа, локоть или колено)
struct LodePose {
    var head: CGPoint, shoulder: CGPoint, hip: CGPoint
    var legA: (CGPoint, CGPoint), legB: (CGPoint, CGPoint)
    var handA: (CGPoint, CGPoint), handB: (CGPoint, CGPoint)
    var back = false                                    // спиной к нам (на лестнице)
}

/// Частица: осколок, искра или всплывающие очки
struct LodeSpark {
    var x: CGFloat, y: CGFloat, vx: CGFloat, vy: CGFloat
    var life: CGFloat
    let full: CGFloat, size: CGFloat, color: LodeRGB, gravity: CGFloat
    var text: String?
}

/// Кисть одного кадра (или одной картинки фона)
struct LodeArt {
    let c: CGContext
    let T: LodeTheme
    let seed: Int
    let cols: Int, rows: Int
    let ts: CGFloat = 28
    private static let space = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()

    /// Готовая картинка размером с поле
    static func image(width: CGFloat, height: CGFloat, scale: CGFloat, _ body: (CGContext) -> Void) -> CGImage? {
        guard let c = CGContext(data: nil, width: Int(width * scale), height: Int(height * scale), bitsPerComponent: 8, bytesPerRow: 0,
                                space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        c.translateBy(x: 0, y: height * scale)
        c.scaleBy(x: scale, y: -scale)
        body(c)
        return c.makeImage()
    }

    func put(_ img: CGImage, width: CGFloat, height: CGFloat) {
        c.saveGState()
        c.translateBy(x: 0, y: height)
        c.scaleBy(x: 1, y: -1)
        c.draw(img, in: CGRect(x: 0, y: 0, width: width, height: height))
        c.restoreGState()
    }

    // MARK: Простые фигуры

    func box(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat, _ k: LodeRGB, _ a: CGFloat = 1) {
        c.setFillColor(k.cg(a))
        c.fill(CGRect(x: x, y: y, width: w, height: h))
    }

    private func rounded(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat, _ r: CGFloat) -> CGPath {
        let q = max(0, min(r, min(w, h) / 2))
        return CGPath(roundedRect: CGRect(x: x, y: y, width: max(0, w), height: max(0, h)), cornerWidth: q, cornerHeight: q, transform: nil)
    }

    func rbox(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat, _ r: CGFloat, _ k: LodeRGB, _ a: CGFloat = 1) {
        c.setFillColor(k.cg(a))
        c.addPath(rounded(x, y, w, h, r))
        c.fillPath()
    }

    func frame(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat, _ r: CGFloat, _ width: CGFloat, _ k: LodeRGB, _ a: CGFloat = 1) {
        c.setStrokeColor(k.cg(a))
        c.setLineWidth(width)
        c.addPath(rounded(x, y, w, h, r))
        c.strokePath()
    }

    func grad(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat, _ r: CGFloat, _ k1: LodeRGB, _ a1: CGFloat, _ k2: LodeRGB, _ a2: CGFloat) {
        guard let g = CGGradient(colorsSpace: LodeArt.space, colors: [k1.cg(a1), k2.cg(a2)] as CFArray, locations: nil) else { return }
        c.saveGState()
        if r > 0 { c.addPath(rounded(x, y, w, h, r)); c.clip() } else { c.clip(to: CGRect(x: x, y: y, width: w, height: h)) }
        c.drawLinearGradient(g, start: CGPoint(x: x, y: y), end: CGPoint(x: x, y: y + h), options: [])
        c.restoreGState()
    }

    func oval(_ x: CGFloat, _ y: CGFloat, _ rx: CGFloat, _ ry: CGFloat, _ k: LodeRGB, _ a: CGFloat = 1) {
        c.setFillColor(k.cg(a))
        c.fillEllipse(in: CGRect(x: x - rx, y: y - ry, width: rx * 2, height: ry * 2))
    }

    func poly(_ p: [CGPoint], _ k: LodeRGB, _ a: CGFloat = 1) {
        c.setFillColor(k.cg(a))
        c.beginPath()
        c.addLines(between: p)
        c.closePath()
        c.fillPath()
    }

    func line(_ p: [CGPoint], _ w: CGFloat, _ k: LodeRGB, _ a: CGFloat = 1) {
        c.setStrokeColor(k.cg(a))
        c.setLineWidth(w)
        c.setLineCap(.round)
        c.setLineJoin(.round)
        c.beginPath()
        c.addLines(between: p)
        c.strokePath()
    }

    func glow(_ x: CGFloat, _ y: CGFloat, _ r: CGFloat, _ k: LodeRGB, _ a: CGFloat) {
        guard let g = CGGradient(colorsSpace: LodeArt.space, colors: [k.cg(a), k.cg(0)] as CFArray, locations: nil) else { return }
        let o = CGPoint(x: x, y: y)
        c.drawRadialGradient(g, startCenter: o, startRadius: 0, endCenter: o, endRadius: r, options: [])
    }

    /// Постоянная «случайность» 0…1: одна и та же клетка всегда выглядит одинаково
    static func hash(_ a: Int, _ b: Int, _ s: Int) -> CGFloat {
        var h = (UInt32(truncatingIfNeeded: a) &* 73856093) ^ (UInt32(truncatingIfNeeded: b) &* 19349663) ^ (UInt32(truncatingIfNeeded: s) &* 83492791)
        h = h ^ (h >> 13)
        h = h &* 1274126177
        h = h ^ (h >> 16)
        return CGFloat(h % 1000) / 1000
    }

    private func pt(_ x: CGFloat, _ y: CGFloat) -> CGPoint { return CGPoint(x: x, y: y) }

    // MARK: Фон

    func background(kind: Int) {
        let W = CGFloat(cols) * ts, H = CGFloat(rows) * ts
        func R(_ i: Int, _ s: Int) -> CGFloat { return LodeArt.hash(i, s, seed + 7) }
        grad(0, 0, W, H, 0, T.top, 1, T.bot, 1)
        // глыбы породы вдали
        for i in 0..<46 {
            let x = R(i, 1) * W, y = R(i, 2) * H, r = 26 + R(i, 3) * 62
            var p: [CGPoint] = []
            for j in 0..<7 {
                let a = CGFloat(j) / 7 * 2 * .pi
                let q = r * (0.7 + 0.45 * R(i * 10 + j, 4))
                p.append(pt(x + cos(a) * q * 1.25, y + sin(a) * q * 0.8))
            }
            if i % 3 == 0 { poly(p, T.bot, 0.28) } else { poly(p, T.rock, 0.16) }
        }
        switch kind {
        case 0: beams(W, H, R)
        case 1: vines(W, R)
        case 2: crystals(W, H, R)
        case 3: columns(H, R)
        default: cracks(W, H, R)
        }
        for i in 0..<70 {
            let q = 0.6 + R(i, 22) * 0.8
            oval(R(i, 20) * W, R(i, 21) * H, q, q, T.lamp, 0.10 + 0.25 * R(i, 23))
        }
    }

    private func beams(_ W: CGFloat, _ H: CGFloat, _ R: (Int, Int) -> CGFloat) {
        for i in 0..<4 {
            let x = 70 + CGFloat(i) * 205 + R(i, 9) * 50
            grad(x, 0, 15, H, 0, T.wood, 0.20, T.wood, 0.10)
            line([pt(x + 15, 60), pt(x + 62, 8)], 9, T.wood, 0.13)
            line([pt(x, 60), pt(x - 47, 8)], 9, T.wood, 0.13)
        }
        box(0, 0, W, 12, T.wood, 0.14)
    }

    private func vines(_ W: CGFloat, _ R: (Int, Int) -> CGFloat) {
        for i in 0..<20 {
            let x = R(i, 9) * W, l = 60 + R(i, 10) * 230
            var p: [CGPoint] = []
            for j in 0...12 { p.append(pt(x + sin(CGFloat(j) * 0.7 + CGFloat(i)) * 7, l * CGFloat(j) / 12)) }
            line(p, 2.5, T.edge, 0.20)
            for j in stride(from: 2, to: 12, by: 2) { oval(p[j].x + (j % 4 != 0 ? 6 : -6), p[j].y, 6, 3, T.edge, 0.20) }
        }
    }

    private func crystals(_ W: CGFloat, _ H: CGFloat, _ R: (Int, Int) -> CGFloat) {
        for i in 0..<16 {
            let x = R(i, 9) * W, h = 50 + R(i, 10) * 120, w = 11 + R(i, 11) * 17
            let down = R(i, 12) > 0.5
            let y: CGFloat = down ? 0 : H, s: CGFloat = down ? 1 : -1
            let t = (R(i, 13) - 0.5) * 40
            poly([pt(x - w, y), pt(x + t - w * 0.3, y + s * h * 0.86), pt(x + t, y + s * h), pt(x + w, y)], T.lamp, 0.13)
            poly([pt(x, y), pt(x + t, y + s * h), pt(x + w, y)], T.lamp, 0.10)
        }
    }

    private func columns(_ H: CGFloat, _ R: (Int, Int) -> CGFloat) {
        for i in 0..<5 {
            let x = 40 + CGFloat(i) * 165 + R(i, 9) * 30
            box(x, 0, 46, H, T.rock, 0.38)
            for j in 0..<4 { box(x + 5 + CGFloat(j) * 11, 0, 4, H, T.bot, 0.26) }
            box(x - 8, 34, 62, 12, T.rock, 0.55)
            box(x - 5, 46, 56, 5, T.bot, 0.3)
            box(x - 8, H - 60, 62, 14, T.rock, 0.55)
        }
    }

    private func cracks(_ W: CGFloat, _ H: CGFloat, _ R: (Int, Int) -> CGFloat) {
        for i in 0..<12 {
            var x = R(i, 9) * W, y = R(i, 10) * H
            var p = [pt(x, y)]
            for j in 0..<5 {
                x += (R(i * 9 + j, 11) - 0.5) * 50
                y += 16 + R(i * 9 + j, 12) * 18
                p.append(pt(x, y))
            }
            line(p, 5, T.edge, 0.10)
            line(p, 1.6, T.edge, 0.42)
        }
        grad(0, H * 0.5, W, H * 0.5, 0, T.edge, 0, T.edge, 0.22)
    }

    // MARK: Плитки

    /// Всё неподвижное на поле. `wall` — стена ли это (за краем поля — тоже стена)
    func scene(tile: (Int, Int) -> Character, skip: Set<Int>) {
        func wall(_ x: Int, _ y: Int) -> Bool { let t = tile(x, y); return t == "#" || t == "@" || t == "X" }
        for y in 1..<rows { for x in 0..<cols where !wall(x, y) && wall(x, y - 1) {
            grad(CGFloat(x) * ts, CGFloat(y) * ts, ts, 13, 0, .black, 0.5, .black, 0)          // тень под площадкой
        } }
        for y in 0..<rows { for x in 0..<cols {
            let px = CGFloat(x) * ts, py = CGFloat(y) * ts
            switch tile(x, y) {
            case "#", "X": brick(x, y)
            case "@": stone(x, y)
            case "H": if !skip.contains(y * cols + x) { ladder(px, py, golden: false) }
            case "-": if !skip.contains(y * cols + x) { rope(px, py) }
            default: break
            }
        } }
        for y in 0..<rows { for x in 0..<cols where wall(x, y) {
            let px = CGFloat(x) * ts, py = CGFloat(y) * ts
            if x > 0 && !wall(x - 1, y) { box(px, py, 1.2, ts, .black, 0.4) }
            if x < cols - 1 && !wall(x + 1, y) { box(px + ts - 1.2, py, 1.2, ts, .black, 0.4) }
            if !wall(x, y - 1) { edge(x, y) }
        } }
    }

    private func oneBrick(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, id: Int, row: Int, cutL: Bool = false, cutR: Bool = false) {
        let h = ts / 2
        let k = T.brick.mul(0.86 + 0.26 * LodeArt.hash(id, row, 3))
        let x0 = x + (cutL ? 0 : 0.8), x1 = x + w - (cutR ? 0 : 0.8)
        grad(x0, y + 0.8, x1 - x0, h - 1.6, cutL || cutR ? 0 : 1.6, k.mul(1.14), 1, k.mul(0.80), 1)
        box(x0 + (cutL ? 0 : 1), y + 1, x1 - x0 - (cutL ? 0 : 1) - (cutR ? 0 : 1), 1, k.mix(.white, 0.45), 0.75)
        if LodeArt.hash(id, row, 8) > 0.72 { oval(x + w * 0.5, y + h * 0.6, 1.3, 0.9, T.mortar, 0.45) }
    }

    func brick(_ gx: Int, _ gy: Int) {
        let x = CGFloat(gx) * ts, y = CGFloat(gy) * ts, h = ts / 2
        box(x, y, ts, ts, T.mortar)
        oneBrick(x, y, 14, id: gx * 2, row: gy * 2)
        oneBrick(x + 14, y, 14, id: gx * 2 + 1, row: gy * 2)
        // нижний ряд сдвинут на полкирпича; половинки у краёв клетки стыкуются с соседними
        oneBrick(x, y + h, 7, id: gx * 2 + 100, row: gy * 2 + 1, cutL: true)
        oneBrick(x + 7, y + h, 14, id: gx * 2 + 101, row: gy * 2 + 1)
        oneBrick(x + 21, y + h, 7, id: gx * 2 + 102, row: gy * 2 + 1, cutR: true)
    }

    /// Яма зарастает: кирпич поднимается снизу
    func growingBrick(_ gx: Int, _ gy: Int, part: CGFloat) {
        c.saveGState()
        c.clip(to: CGRect(x: CGFloat(gx) * ts, y: CGFloat(gy + 1) * ts - ts * part, width: ts, height: ts * part))
        brick(gx, gy)
        c.restoreGState()
    }

    private func stone(_ gx: Int, _ gy: Int) {
        let x = CGFloat(gx) * ts, y = CGFloat(gy) * ts
        let k = T.stone.mul(0.92 + 0.14 * LodeArt.hash(gx, gy, 5))
        box(x, y, ts, ts, T.stone.mul(0.34))
        grad(x + 0.7, y + 0.7, ts - 1.4, ts - 1.4, 3, k.mul(1.12), 1, k.mul(0.70), 1)
        grad(x + 4, y + 4, ts - 8, ts - 8, 2, k.mul(0.82), 1, k.mul(0.98), 1)
        box(x + 3, y + 1.4, ts - 6, 1.2, .white, 0.38)
        for a in [CGFloat(3.6), 24.4] { for b in [CGFloat(3.6), 24.4] {
            oval(x + a, y + b, 1.5, 1.5, k.mul(0.42))
            oval(x + a - 0.3, y + b - 0.4, 0.8, 0.8, .white, 0.5)
        } }
        if LodeArt.hash(gx, gy, 6) > 0.84 {
            let q = LodeArt.hash(gx, gy, 7) * 8
            line([pt(x + 7 + q, y + 8), pt(x + 10 + q * 0.6, y + 13), pt(x + 8 + q, y + 17), pt(x + 11 + q * 0.7, y + 21)], 1, k.mul(0.42), 0.8)
        }
    }

    /// Кромка там, где над плиткой пусто: песок, трава, снег или раскалённый край
    private func edge(_ gx: Int, _ gy: Int) {
        let x = CGFloat(gx) * ts, y = CGFloat(gy) * ts, e = T.edge
        switch T.kind {
        case .sand:
            grad(x, y, ts, 3, 0, e, 0.95, e, 0.45)
        case .lava:
            box(x, y, ts, 2, e, 0.95)
            grad(x, y + 2, ts, 8, 0, e, 0.38, e, 0)
        case .grass, .snow:
            let grass = T.kind == .grass
            for i in 0..<5 {
                let d = (grass ? 4 : 3.4) + LodeArt.hash(gx * 5 + i, gy, 31) * (grass ? 6 : 4.5)
                rbox(x + CGFloat(i) * 5.6, y, 5.7, d, 2.6, e.mul(0.80))
            }
            for i in 0..<5 {
                let d = 3.6 + LodeArt.hash(gx * 5 + i, gy, 31) * 3
                rbox(x + CGFloat(i) * 5.6 - 0.1, y - 1.2, 5.9, d, 2.2, e)
            }
            if grass {
                for i in 0..<3 {
                    let a = x + 3 + LodeArt.hash(gx * 3 + i, gy, 32) * 22
                    line([pt(a, y), pt(a + (LodeArt.hash(gx + i, gy, 33) - 0.5) * 5, y - 4)], 1.2, e.mul(1.12))
                }
            }
        }
    }

    func ladder(_ x: CGFloat, _ y: CGFloat, golden: Bool) {
        let w = golden ? LodeRGB.gold : T.wood
        for i in 0..<4 {
            let yy = y + 1.6 + CGFloat(i) * 7
            rbox(x + 6, yy + 1.4, 16, 2.6, 1, .black, 0.35)
            grad(x + 6, yy, 16, 2.8, 1.2, w.mul(1.18), 1, w.mul(0.72), 1)
        }
        for a in [CGFloat(4.6), 19.8] {
            box(x + a + 0.9, y, 3.6, ts, .black, 0.28)
            box(x + a, y, 3.6, ts, w.mul(0.62))
            box(x + a + 0.3, y, 2.2, ts, w)
            box(x + a + 0.5, y, 0.9, ts, w.mix(.white, 0.5))
        }
    }

    func rope(_ x: CGFloat, _ y: CGFloat) {
        box(x, y + 7.6, ts, 1.4, .black, 0.3)
        box(x, y + 4.6, ts, 3, T.rope.mul(0.66))
        box(x, y + 4.6, ts, 1.6, T.rope)
        for i in 0..<7 {
            let q = x + CGFloat(i) * 4
            line([pt(q + 0.6, y + 7.2), pt(q + 2.8, y + 4.9)], 1, T.rope.mul(0.48))
        }
    }

    /// Временный блок «Строителя»
    func crate(_ x: CGFloat, _ y: CGFloat) {
        let w = T.wood
        grad(x + 0.5, y + 0.5, ts - 1, ts - 1, 3, w.mul(1.1), 1, w.mul(0.7), 1)
        for i in 1..<4 { box(x + 2, y + CGFloat(i) * 7, ts - 4, 1.2, w.mul(0.4), 0.8) }
        line([pt(x + 5, y + 5), pt(x + ts - 5, y + ts - 5)], 3.4, w.mul(0.55))
        frame(x + 2, y + 2, ts - 4, ts - 4, 2, 3, w.mul(0.85))
        frame(x + 0.6, y + 0.6, ts - 1.2, ts - 1.2, 3, 1, .black, 0.6)
    }

    // MARK: Живые предметы

    func lamp(_ gx: Int, _ gy: Int, time: Double) {
        let t = CGFloat(time.truncatingRemainder(dividingBy: 1000))
        let f = 0.85 + 0.1 * sin(t * 7 + CGFloat(gx)) + 0.05 * sin(t * 17 + CGFloat(gy))
        let x = CGFloat(gx) * ts + 14, y = CGFloat(gy) * ts + 10
        let dark = LodeRGB(0.16, 0.14, 0.16)
        glow(x, y, 74, T.lamp, 0.26 * f)
        line([pt(x, y - 10), pt(x, y - 5)], 1.2, .black, 0.7)
        rbox(x - 4.5, y - 5, 9, 2.4, 1, dark)
        rbox(x - 3.6, y - 3, 7.2, 8, 2, T.lamp, 0.9)
        oval(x, y + 1, 1.8, 2.8 * f, LodeRGB(1, 1, 0.88))
        rbox(x - 4.5, y + 4.4, 9, 2.2, 1, dark)
    }

    func ingot(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat) {
        poly([pt(x + 2.4, y), pt(x + w - 2.4, y), pt(x + w, y + h), pt(x, y + h)], LodeRGB(0.52, 0.30, 0.02))
        poly([pt(x + 2.8, y + 0.6), pt(x + w - 2.8, y + 0.6), pt(x + w - 1, y + h - 0.8), pt(x + 1, y + h - 0.8)], LodeRGB(1, 0.76, 0.12))
        poly([pt(x + 2.8, y + 0.6), pt(x + w - 2.8, y + 0.6), pt(x + w - 3.6, y + h * 0.42), pt(x + 3.4, y + h * 0.42)], LodeRGB(1, 0.95, 0.62))
    }

    func gold(_ gx: Int, _ gy: Int, time: Double) {
        let x = CGFloat(gx) * ts, y = CGFloat(gy) * ts
        glow(x + 14, y + 20, 17, LodeRGB(1, 0.8, 0.2), 0.30 + 0.08 * CGFloat(sin(time * 3 + Double(gx))))
        oval(x + 14, y + 27, 11, 1.8, .black, 0.4)
        ingot(x + 3, y + 20, 11, 7.4)
        ingot(x + 14, y + 20, 11, 7.4)
        ingot(x + 8.5, y + 12.8, 11, 7.4)
        // изредка пробегает блик
        let u = CGFloat((time * 0.45 + Double(LodeArt.hash(gx, gy, 9))).truncatingRemainder(dividingBy: 1))
        if u < 0.16 {
            let s = sin(u / 0.16 * .pi) * 5, a = x + 18, b = y + 14, k = LodeRGB(1, 1, 0.92)
            line([pt(a - s, b), pt(a + s, b)], 1.1, k, 0.95)
            line([pt(a, b - s), pt(a, b + s)], 1.1, k, 0.95)
        }
    }

    func heart(_ x: CGFloat, _ y: CGFloat, _ k: LodeRGB, _ a: CGFloat) {
        c.setFillColor(k.cg(a))
        c.beginPath()
        c.move(to: pt(x, y + 10))
        c.addCurve(to: pt(x, y - 3), control1: pt(x - 13, y + 1), control2: pt(x - 7, y - 9))
        c.addCurve(to: pt(x, y + 10), control1: pt(x + 7, y - 9), control2: pt(x + 13, y + 1))
        c.fillPath()
    }

    // MARK: Бегун и охранники

    func figure(_ P: LodePose, _ L: LodeLook, face f: CGFloat, isRunner: Bool) {
        let dark = LodeRGB(0.05, 0.04, 0.08)
        func limb(_ from: CGPoint, _ l: (CGPoint, CGPoint), _ w: CGFloat, _ k: LodeRGB) { line([from, l.1, l.0], w, k) }
        let h = P.head
        // тёмный контур, чтобы фигура читалась на любом фоне
        limb(P.hip, P.legA, 6, dark)
        limb(P.hip, P.legB, 6, dark)
        limb(P.shoulder, P.handA, 5, dark)
        limb(P.shoulder, P.handB, 5, dark)
        line([P.shoulder, P.hip], 10.4, dark)
        oval(h.x, h.y, 6.1, 6.1, dark)
        // дальние рука и нога темнее ближних
        limb(P.shoulder, P.handB, 3, L.suit.mul(0.62))
        limb(P.hip, P.legB, 3.9, L.pants.mul(0.72))
        oval(P.legB.0.x + f * 0.9, P.legB.0.y - 0.6, 2.9, 1.9, L.boots.mul(0.75))
        limb(P.hip, P.legA, 3.9, L.pants)
        oval(P.legA.0.x + f * 0.9, P.legA.0.y - 0.6, 2.9, 1.9, L.boots)
        line([P.shoulder, P.hip], 7.8, L.suit)
        line([pt(P.shoulder.x - f * 1.6, P.shoulder.y), pt(P.hip.x - f * 1.6, P.hip.y - 1)], 2, L.suit.mix(.white, 0.35), 0.7)
        box(P.hip.x - 3.9, P.hip.y - 1, 7.8, 1.8, L.boots.mul(0.8))
        limb(P.shoulder, P.handA, 3, L.suit.mix(.white, 0.12))
        oval(P.handA.0.x, P.handA.0.y, 1.8, 1.8, L.skin)
        oval(P.handB.0.x, P.handB.0.y, 1.6, 1.6, L.skin.mul(0.85))
        oval(h.x, h.y, 4.9, 4.9, L.skin)
        if P.back {
            oval(h.x, h.y - 0.4, 4.9, 4.7, L.hat.mul(0.9))
        } else {
            oval(h.x + f * 2, h.y + 0.6, 0.95, 1.2, LodeRGB(0.08, 0.06, 0.1))
            if !isRunner { line([pt(h.x + f * 0.4, h.y - 1.6), pt(h.x + f * 3.6, h.y - 0.7)], 1.1, dark) }      // сердитая бровь
        }
        // каска с фонариком у бегуна, кепка у охранника
        c.saveGState()
        c.clip(to: CGRect(x: h.x - 9, y: h.y - 9, width: 18, height: 8.2))
        oval(h.x, h.y - 0.5, 5.6, 5.5, L.hat)
        oval(h.x - 1.4, h.y - 3.2, 2, 1.2, .white, 0.45)
        c.restoreGState()
        if !P.back {
            rbox(h.x + (f > 0 ? -1 : -7.4), h.y - 1.9, 8.4, 1.7, 0.8, L.hat.mul(0.8))
            if isRunner { oval(h.x + f * 4.6, h.y - 3, 1.5, 1.5, LodeRGB(1, 1, 0.85)) }
        }
    }
}
