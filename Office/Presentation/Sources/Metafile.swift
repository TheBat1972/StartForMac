// Картинки EMF: старый векторный формат Windows. macOS его не понимает, поэтому команды рисования разбираются здесь
// (описание формата открыто: Microsoft MS-EMF). Картинка остаётся векторной; в файле она хранится как была.
import AppKit

final class Metafile {
    let size: CGSize                                 // в пунктах
    private var ops: [(CGContext) -> Void] = []
    private var frame = CGRect.zero                  // видимая область в точках устройства

    static func image(_ d: Data) -> NSImage? {
        guard let m = Metafile(d) else { return nil }
        let i = NSImage(size: m.size, flipped: true) { r in
            guard let cg = NSGraphicsContext.current?.cgContext else { return false }
            m.draw(cg, r)
            return true
        }
        i.cacheMode = .never                         // иначе при увеличении показывался бы растянутый снимок
        return i
    }

    func draw(_ cg: CGContext, _ r: CGRect) {
        cg.saveGState()
        cg.clip(to: r)
        cg.translateBy(x: r.minX, y: r.minY)
        cg.scaleBy(x: r.width / frame.width, y: r.height / frame.height)
        cg.translateBy(x: -frame.minX, y: -frame.minY)
        for o in ops { o(cg) }
        cg.restoreGState()
    }

    // MARK: Состояние

    private struct Pen { var color: CGColor; var width: Double; var cap = CGLineCap.round; var join = CGLineJoin.round; var dash: [CGFloat] = [] }
    private struct Font { var name = "Arial"; var height = 12.0; var bold = false, italic = false, underline = false; var angle = 0.0 }
    private enum Thing { case brush(CGColor?), pen(Pen?), font(Font) }
    private struct State {
        var windowOrg = CGPoint.zero, windowExt = CGSize(width: 1, height: 1), viewOrg = CGPoint.zero, viewExt = CGSize(width: 1, height: 1)
        var world = CGAffineTransform.identity
        var brush: CGColor? = Metafile.gray(1), pen: Pen? = Pen(color: Metafile.gray(0), width: 0), font = Font()
        var text = Metafile.gray(0), align: UInt32 = 0, evenOdd = true
        var clips: [(path: CGPath, evenOdd: Bool)] = []
        var cur = CGPoint.zero                       // уже в точках устройства

        /// Логические координаты → точки устройства
        var map: CGAffineTransform {
            let sx = windowExt.width == 0 ? 1 : viewExt.width / windowExt.width, sy = windowExt.height == 0 ? 1 : viewExt.height / windowExt.height
            let t = CGAffineTransform(a: sx, b: 0, c: 0, d: sy, tx: viewOrg.x - windowOrg.x * sx, ty: viewOrg.y - windowOrg.y * sy)
            return world.concatenating(t)
        }
        var scale: Double { let m = map; return Double(abs(m.a * m.d - m.b * m.c)).squareRoot() }
    }

    private static func gray(_ v: CGFloat) -> CGColor { CGColor(srgbRed: v, green: v, blue: v, alpha: 1) }
    private static func color(_ c: UInt32) -> CGColor { CGColor(srgbRed: CGFloat(c & 255) / 255, green: CGFloat((c >> 8) & 255) / 255, blue: CGFloat((c >> 16) & 255) / 255, alpha: 1) }

    // MARK: Разбор

    private let b: [UInt8]
    private func u32(_ o: Int) -> UInt32 { o >= 0 && o + 4 <= b.count ? UInt32(b[o]) | UInt32(b[o + 1]) << 8 | UInt32(b[o + 2]) << 16 | UInt32(b[o + 3]) << 24 : 0 }
    private func i32(_ o: Int) -> Int { Int(Int32(bitPattern: u32(o))) }
    private func n32(_ o: Int) -> Int { Int(u32(o)) }
    private func i16(_ o: Int) -> Int { o >= 0 && o + 2 <= b.count ? Int(Int16(bitPattern: UInt16(b[o]) | UInt16(b[o + 1]) << 8)) : 0 }
    private func f32(_ o: Int) -> CGFloat { CGFloat(Float(bitPattern: u32(o))) }
    private func point(_ o: Int) -> CGPoint { CGPoint(x: i32(o), y: i32(o + 4)) }
    private func extent(_ o: Int) -> CGSize { CGSize(width: i32(o), height: i32(o + 4)) }
    private func rect(_ o: Int) -> CGRect { let p = point(o), q = point(o + 8); return CGRect(x: min(p.x, q.x), y: min(p.y, q.y), width: abs(q.x - p.x), height: abs(q.y - p.y)) }

    static func fits(_ d: Data) -> Bool { d.count > 88 && Array(d.prefix(4)) == [1, 0, 0, 0] && Array(d.dropFirst(40).prefix(4)) == [0x20, 0x45, 0x4D, 0x46] }

    private init?(_ d: Data) {
        guard Metafile.fits(d) else { return nil }
        b = [UInt8](d)
        func at(_ o: Int) -> Double { Double(Int32(bitPattern: UInt32(d[d.startIndex + o]) | UInt32(d[d.startIndex + o + 1]) << 8 | UInt32(d[d.startIndex + o + 2]) << 16 | UInt32(d[d.startIndex + o + 3]) << 24)) }
        // Рамка задана в сотых долях миллиметра, рисунок — в точках устройства
        let l = at(24), t = at(28), w = at(32) - l, h = at(36) - t
        guard w > 0, h > 0, at(72) > 0, at(76) > 0, at(80) > 0, at(84) > 0 else { return nil }
        size = CGSize(width: max(1, w / 2540 * 72), height: max(1, h / 2540 * 72))
        let kx = at(72) / (at(80) * 100), ky = at(76) / (at(84) * 100)
        frame = CGRect(x: l * kx, y: t * ky, width: w * kx, height: h * ky)
        parse()
        if ops.isEmpty { return nil }
    }

    private func parse() {
        var s = State(), saved: [State] = [], things: [Int: Thing] = [:]
        var path: CGMutablePath?          // между BeginPath и EndPath, а потом до заливки
        var open = false

        func add(_ f: @escaping (CGContext) -> Void) {
            let clips = s.clips
            ops.append { cg in
                cg.saveGState()
                for c in clips { cg.beginPath(); cg.addPath(c.path); cg.clip(using: c.evenOdd ? .evenOdd : .winding) }
                f(cg)
                cg.restoreGState()
            }
        }
        func fill(_ p: CGPath) {
            guard let c = s.brush, !p.isEmpty else { return }
            let eo = s.evenOdd
            add { cg in cg.setFillColor(c); cg.beginPath(); cg.addPath(p); cg.fillPath(using: eo ? .evenOdd : .winding) }
        }
        func stroke(_ p: CGPath) {
            guard let n = s.pen, !p.isEmpty else { return }
            let w = CGFloat(max(1, n.width * s.scale))       // самая тонкая линия — одна точка
            add { cg in
                cg.setStrokeColor(n.color); cg.setLineWidth(w); cg.setLineCap(n.cap); cg.setLineJoin(n.join)
                if !n.dash.isEmpty { cg.setLineDash(phase: 0, lengths: n.dash.map { $0 * w }) }
                cg.beginPath(); cg.addPath(p); cg.strokePath()
            }
        }
        /// Готовая фигура: внутри пути добавляется к нему, иначе рисуется сразу
        func shape(_ p: CGPath, filled: Bool) { if let m = path, open { m.addPath(p) } else { if filled { fill(p) }; stroke(p) } }
        func points(_ o: Int, _ n: Int, _ small: Bool) -> [CGPoint] {
            let m = s.map, step = small ? 4 : 8
            guard n > 0, o + n * step <= b.count else { return [] }
            return (0..<n).map { (small ? CGPoint(x: i16(o + $0 * 4), y: i16(o + $0 * 4 + 2)) : point(o + $0 * 8)).applying(m) }
        }
        /// Продолжение линии от текущей точки
        func extend(_ q: [CGPoint], curve: Bool) {
            guard let last = q.last else { return }
            let m: CGMutablePath
            if let p = path, open { m = p; if p.isEmpty { p.move(to: s.cur) } } else { m = CGMutablePath(); m.move(to: s.cur) }
            if curve { for i in stride(from: 0, to: q.count - 2, by: 3) { m.addCurve(to: q[i + 2], control1: q[i], control2: q[i + 1]) } } else { for p in q { m.addLine(to: p) } }
            if !(path != nil && open) { stroke(m) }
            s.cur = last
        }
        func poly(_ q: [CGPoint], close: Bool, curve: Bool = false) -> CGPath {
            let m = CGMutablePath()
            guard let a = q.first else { return m }
            m.move(to: a)
            if curve { for i in stride(from: 1, to: q.count - 2, by: 3) { m.addCurve(to: q[i + 2], control1: q[i], control2: q[i + 1]) } } else { for p in q.dropFirst() { m.addLine(to: p) } }
            if close { m.closeSubpath() }
            return m
        }
        func many(_ o: Int, small: Bool, close: Bool) {
            let polys = n32(o + 24), total = n32(o + 28)
            guard polys > 0, polys < 100_000, total < 5_000_000 else { return }
            let m = CGMutablePath()
            var p = o + 32 + polys * 4
            for i in 0..<polys {
                let n = n32(o + 32 + i * 4)
                m.addPath(poly(points(p, n, small), close: close))
                p += n * (small ? 4 : 8)
            }
            shape(m, filled: close)
        }
        func bitmap(_ o: Int, bmi: Int, bmiSize: Int, bits: Int, bitsSize: Int, dest: CGRect, src: CGRect, rop: UInt32, alpha: Bool, fromBottom: Bool = false) {
            guard bmiSize > 0, bitsSize > 0, let i = Metafile.dib(b, o + bmi, bmiSize, o + bits, bitsSize, alpha: alpha) else {
                // Без картинки это заливка прямоугольника кистью, белым или чёрным
                let c: CGColor? = rop == 0x00F00021 ? s.brush : (rop == 0x00FF0062 ? Metafile.gray(1) : (rop == 0x00000042 ? Metafile.gray(0) : nil))
                if let c = c { let m = s.map; add { cg in cg.concatenate(m); cg.setFillColor(c); cg.fill(dest) } }
                return
            }
            let all = CGRect(x: 0, y: 0, width: i.width, height: i.height)
            var cut = src.standardized
            if fromBottom { cut.origin.y = all.height - cut.maxY }       // у растра Windows отсчёт строк снизу
            let part = cut.width > 0 && cut.height > 0 && cut != all ? i.cropping(to: cut.intersection(all)) ?? i : i
            let mode: CGBlendMode = rop == 0x008800C6 ? .multiply : (rop == 0x00EE0086 ? .screen : .normal)
            let m = s.map
            add { cg in
                cg.concatenate(m)
                cg.setBlendMode(mode); cg.interpolationQuality = .high
                // Размер бывает отрицательным, когда ось y направлена вверх: верх картинки всегда в точке dest.origin
                cg.translateBy(x: dest.origin.x, y: dest.origin.y + dest.size.height); cg.scaleBy(x: dest.size.width, y: -dest.size.height)
                cg.draw(part, in: CGRect(x: 0, y: 0, width: 1, height: 1))
            }
        }

        var o = 0
        while o + 8 <= b.count {
            let type = u32(o), n = n32(o + 4), a = o + 8
            guard n >= 8, o + n <= b.count else { break }
            switch type {
            case 9: s.windowExt = extent(a)
            case 10: s.windowOrg = point(a)
            case 11: s.viewExt = extent(a)
            case 12: s.viewOrg = point(a)
            case 19: s.evenOdd = u32(a) != 2
            case 22: s.align = u32(a)
            case 24: s.text = Metafile.color(u32(a))
            case 27:
                s.cur = point(a).applying(s.map)
                if open { path?.move(to: s.cur) }
            case 30: s.clips.append((CGPath(rect: rect(a), transform: nil).copy(using: [s.map]) ?? CGMutablePath(), true))
            case 33: saved.append(s)
            case 34:
                let r = i32(a), k = r < 0 ? saved.count + r : r - 1
                if k >= 0, k < saved.count { s = saved[k]; saved.removeSubrange(k...) }
            case 35, 36:
                let x = CGAffineTransform(a: f32(a), b: f32(a + 4), c: f32(a + 8), d: f32(a + 12), tx: f32(a + 16), ty: f32(a + 20))
                switch type == 35 ? 4 : u32(a + 24) {
                case 1: s.world = .identity
                case 2: s.world = x.concatenating(s.world)
                case 3: s.world = s.world.concatenating(x)
                default: s.world = x
                }

            // Кисти, перья, шрифты
            case 37:
                switch Metafile.stock[u32(a)] ?? things[n32(a)] {
                case .brush(let c)?: s.brush = c
                case .pen(let p)?: s.pen = p
                case .font(let f)?: s.font = f
                case nil: break
                }
            case 38: things[n32(a)] = .pen(pen(u32(a + 4), Double(i32(a + 8)), u32(a + 16)))
            case 39: things[n32(a)] = .brush(u32(a + 4) == 1 ? nil : Metafile.color(u32(a + 8)))
            case 93, 94: things[n32(a)] = .brush(Metafile.gray(0.75))      // узор заменяется ровным серым
            case 95: things[n32(a)] = .pen(pen(u32(a + 20), Double(n32(a + 24)), u32(a + 32)))
            case 40: things[n32(a)] = nil
            case 82:
                var f = Font()
                f.height = Double(i32(a + 4)); f.angle = Double(i32(a + 12)) / 10
                f.bold = i32(a + 20) >= 600
                f.italic = a + 24 < b.count && b[a + 24] != 0; f.underline = a + 25 < b.count && b[a + 25] != 0
                f.name = string(a + 32, 32)
                things[n32(a)] = .font(f)

            // Путь
            case 59: path = CGMutablePath(); open = true
            case 60: open = false
            case 61: if let p = path, !p.isEmpty { p.closeSubpath(); s.cur = p.currentPoint }
            case 62: if let p = path { fill(p) }; path = nil
            case 63: if let p = path { fill(p); stroke(p) }; path = nil
            case 64: if let p = path { stroke(p) }; path = nil
            case 68: path = nil
            case 67:
                if let p = path { if u32(a) == 5 { s.clips = [] }; if [1, 5].contains(u32(a)) { s.clips.append((p, s.evenOdd)) } }
                path = nil
            case 75:
                let mode = u32(a + 4)
                if n32(a) < 32 { if mode == 5 { s.clips = [] } } else if mode == 1 || mode == 5 {
                    // Область из прямоугольников, уже в точках устройства
                    let m = CGMutablePath(), h = a + 8
                    for i in 0..<min(n32(h + 8), 50_000) { m.addRect(rect(h + n32(h) + i * 16)) }
                    if mode == 5 { s.clips = [] }
                    s.clips.append((m, false))
                }

            // Линии и фигуры
            case 54: extend([point(a).applying(s.map)], curve: false)
            case 5, 88: extend(points(a + 20, n32(a + 16), type == 88), curve: true)
            case 6, 89: extend(points(a + 20, n32(a + 16), type == 89), curve: false)
            case 2, 85: shape(poly(points(a + 20, n32(a + 16), type == 85), close: false, curve: true), filled: false)
            case 3, 86: shape(poly(points(a + 20, n32(a + 16), type == 86), close: true), filled: true)
            case 4, 87: shape(poly(points(a + 20, n32(a + 16), type == 87), close: false), filled: false)
            case 7, 90: many(o, small: type == 90, close: false)
            case 8, 91: many(o, small: type == 91, close: true)
            case 42, 43, 44:
                let r = rect(a), q = extent(a + 16)
                let p: CGPath = type == 42 ? CGPath(ellipseIn: r, transform: nil) : (type == 43 ? CGPath(rect: r, transform: nil)
                    : CGPath(roundedRect: r, cornerWidth: min(abs(q.width), r.width) / 2, cornerHeight: min(abs(q.height), r.height) / 2, transform: nil))
                shape(p.copy(using: [s.map]) ?? p, filled: true)

            // Растровые вставки
            case 76, 77:
                let d = CGRect(origin: point(o + 24), size: extent(o + 32)), z = type == 77 ? extent(o + 100) : d.size
                bitmap(o, bmi: n32(o + 84), bmiSize: n32(o + 88), bits: n32(o + 92), bitsSize: n32(o + 96), dest: d, src: CGRect(origin: point(o + 44), size: z), rop: u32(o + 40), alpha: false)
            case 81:
                bitmap(o, bmi: n32(o + 48), bmiSize: n32(o + 52), bits: n32(o + 56), bitsSize: n32(o + 60), dest: CGRect(origin: point(o + 24), size: extent(o + 72)), src: CGRect(origin: point(o + 32), size: extent(o + 40)), rop: u32(o + 68), alpha: false, fromBottom: true)
            case 114:
                bitmap(o, bmi: n32(o + 84), bmiSize: n32(o + 88), bits: n32(o + 92), bitsSize: n32(o + 96), dest: CGRect(origin: point(o + 24), size: extent(o + 32)), src: CGRect(origin: point(o + 44), size: extent(o + 100)), rop: 0x00CC0020, alpha: true)

            case 118:
                let nv = n32(a + 16), nt = n32(a + 20), mode = u32(a + 24), v = a + 28, m = s.map
                guard nv > 0, nt > 0, nv < 100_000, nt < 100_000 else { break }
                func vertex(_ i: Int) -> (p: CGPoint, c: [Double]) {
                    let q = v + i * 16
                    return (point(q).applying(m), [8, 10, 12].map { Double(UInt16(bitPattern: Int16(i16(q + $0)))) / 65280 })
                }
                for i in 0..<nt {
                    let q = v + nv * 16 + i * (mode == 2 ? 12 : 8)
                    let id = (0..<(mode == 2 ? 3 : 2)).map { n32(q + $0 * 4) }
                    guard id.allSatisfy({ $0 < nv }) else { continue }
                    let c = id.map(vertex)
                    if mode == 2 { if let g = Metafile.triangle(c) { add(g) } } else {
                        let r = CGRect(x: min(c[0].p.x, c[1].p.x), y: min(c[0].p.y, c[1].p.y), width: abs(c[0].p.x - c[1].p.x), height: abs(c[0].p.y - c[1].p.y))
                        let z = mode == 0 ? CGPoint(x: c[1].p.x, y: c[0].p.y) : CGPoint(x: c[0].p.x, y: c[1].p.y)
                        if let g = Metafile.gradient(CGPath(rect: r, transform: nil), c[0].p, c[0].c, z, c[1].c) { add(g) }
                    }
                }

            case 84: if let f = text(o, &s) { add(f) }
            case 14: return
            default: break
            }
            o += n
        }
    }

    private static let stock: [UInt32: Thing] = {
        var r: [UInt32: Thing] = [:]
        for (i, v) in [1, 0.75, 0.5, 0.25, 0].enumerated() { r[0x8000_0000 + UInt32(i)] = .brush(gray(CGFloat(v))) }
        r[0x8000_0005] = .brush(nil)
        r[0x8000_0006] = .pen(Pen(color: gray(1), width: 0)); r[0x8000_0007] = .pen(Pen(color: gray(0), width: 0)); r[0x8000_0008] = .pen(nil)
        for i in 10...17 { r[0x8000_0000 + UInt32(i)] = .font(Font()) }
        return r
    }()

    private func pen(_ style: UInt32, _ width: Double, _ color: UInt32) -> Pen? {
        if style & 15 == 5 { return nil }
        var p = Pen(color: Metafile.color(color), width: width)
        switch style & 0xF00 { case 0x100: p.cap = .square; case 0x200: p.cap = .butt; default: p.cap = .round }
        switch style & 0xF000 { case 0x1000: p.join = .bevel; case 0x2000: p.join = .miter; default: p.join = .round }
        switch style & 15 { case 1: p.dash = [4, 2]; case 2: p.dash = [1, 2]; case 3: p.dash = [4, 2, 1, 2]; case 4: p.dash = [4, 2, 1, 2, 1, 2]; default: break }
        if !p.dash.isEmpty { p.cap = .butt }
        return p
    }

    private func string(_ o: Int, _ n: Int) -> String {
        var u: [UInt16] = []
        for i in 0..<n { let c = UInt16(bitPattern: Int16(i16(o + i * 2))); if c == 0 { break }; u.append(c) }
        return String(utf16CodeUnits: u, count: u.count)
    }

    private func text(_ o: Int, _ s: inout State) -> ((CGContext) -> Void)? {
        let t = o + 36, n = n32(t + 8), str = o + n32(t + 12), dx = o + n32(t + 36)
        guard n > 0, n < 20_000, str + n * 2 <= b.count else { return nil }
        let line = string(str, n)
        guard !line.isEmpty else { return nil }
        // Отрицательная высота — кегль, положительная — вся строка с запасом
        let f = s.font, h = f.height < 0 ? -f.height : max(1, f.height * 0.85), m = s.map
        let font = Fonts.font(f.name, h == 0 ? 12 : h, bold: f.bold, italic: f.italic), ink = NSColor(cgColor: s.text) ?? .black
        var width = 0.0
        if dx > o, dx + n * 4 <= b.count { for i in 0..<n { width += Double(i32(dx + i * 4)) } }
        var at: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: ink]
        if f.underline { at[.underlineStyle] = NSUnderlineStyle.single.rawValue }
        let natural = Double(NSAttributedString(string: line, attributes: at).size().width)
        if width > 0, line.count > 0 { at[.kern] = (width - natural) / Double(line.count) } else { width = natural }     // шаг букв из файла
        let a = NSAttributedString(string: line, attributes: at)
        var p = point(t)
        if s.align & 1 != 0 { p = s.cur.applying(m.inverted()) }
        let start = p
        if s.align & 6 == 6 { p.x -= CGFloat(width / 2) } else if s.align & 2 != 0 { p.x -= CGFloat(width) }
        let up = s.align & 24 == 24 ? font.ascender : (s.align & 8 != 0 ? font.ascender - font.descender : 0)
        if s.align & 1 != 0 { s.cur = CGPoint(x: start.x + CGFloat(width), y: start.y).applying(m) }
        return { cg in
            cg.concatenate(m)
            cg.translateBy(x: p.x, y: p.y); cg.rotate(by: CGFloat(-f.angle * .pi / 180))
            if m.d < 0 { cg.scaleBy(x: 1, y: -1) }           // ось y вверх: буквы не переворачиваются
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = NSGraphicsContext(cgContext: cg, flipped: true)
            a.draw(at: NSPoint(x: 0, y: -up))
            NSGraphicsContext.restoreGraphicsState()
        }
    }

    // MARK: Градиенты и растр

    private static func gradient(_ area: CGPath, _ p0: CGPoint, _ c0: [Double], _ p1: CGPoint, _ c1: [Double]) -> ((CGContext) -> Void)? {
        let space = CGColorSpace(name: CGColorSpace.sRGB)!
        let parts = (c0 + [1] + c1 + [1]).map { CGFloat(min(1, max(0, $0))) }
        guard let g = CGGradient(colorSpace: space, colorComponents: parts, locations: [0, 1], count: 2) else { return nil }
        return { cg in
            cg.setShouldAntialias(false)             // соседние куски градиента сходятся без щелей; край сглаживает внешняя обрезка
            cg.beginPath(); cg.addPath(area); cg.clip()
            cg.drawLinearGradient(g, start: p0, end: p1, options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
        }
    }

    /// Цвет в треугольнике меняется линейно: направление находится по каналу, который меняется сильнее всего
    private static func triangle(_ v: [(p: CGPoint, c: [Double])]) -> ((CGContext) -> Void)? {
        let area = CGMutablePath()
        area.addLines(between: v.map { $0.p }); area.closeSubpath()
        func spread(_ k: Int) -> Double { let x = v.map { $0.c[k] }; return x.max()! - x.min()! }
        let k = [0, 1, 2].max { spread($0) < spread($1) } ?? 0
        let x1 = Double(v[1].p.x - v[0].p.x), y1 = Double(v[1].p.y - v[0].p.y), x2 = Double(v[2].p.x - v[0].p.x), y2 = Double(v[2].p.y - v[0].p.y)
        let det = x1 * y2 - x2 * y1
        guard abs(det) > 1e-9 else { return nil }
        let d1 = v[1].c[k] - v[0].c[k], d2 = v[2].c[k] - v[0].c[k]
        let gx = (d1 * y2 - d2 * y1) / det, gy = (x1 * d2 - x2 * d1) / det, len = gx * gx + gy * gy
        guard len > 1e-14 else { return gradient(area, v[0].p, v[0].c, CGPoint(x: v[0].p.x + 1, y: v[0].p.y), v[0].c) }
        let s = v.sorted { $0.c[k] < $1.c[k] }, lo = s[0], hi = s[2], t = (hi.c[k] - lo.c[k]) / len
        return gradient(area, lo.p, lo.c, CGPoint(x: Double(lo.p.x) + gx * t, y: Double(lo.p.y) + gy * t), hi.c)
    }

    /// Растр Windows: добавляем заголовок файла .bmp, дальше его читает macOS
    private static func dib(_ b: [UInt8], _ info: Int, _ infoSize: Int, _ bits: Int, _ bitsSize: Int, alpha: Bool) -> CGImage? {
        guard info >= 0, bits >= 0, info + infoSize <= b.count, bits + bitsSize <= b.count, infoSize >= 40 else { return nil }
        func le(_ o: Int) -> Int { Int(Int32(bitPattern: UInt32(b[o]) | UInt32(b[o + 1]) << 8 | UInt32(b[o + 2]) << 16 | UInt32(b[o + 3]) << 24)) }
        let w = le(info + 4), h0 = le(info + 8), h = abs(h0), depth = Int(b[info + 14]) | Int(b[info + 15]) << 8
        if alpha, depth == 32, w > 0, h > 0, bitsSize >= w * h * 4 {
            var px = Data(capacity: w * h * 4)
            for y in 0..<h { let r = bits + (h0 > 0 ? h - 1 - y : y) * w * 4; px.append(contentsOf: b[r..<(r + w * 4)]) }
            guard let p = CGDataProvider(data: px as CFData) else { return nil }
            return CGImage(width: w, height: h, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: w * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                           bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue), provider: p, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
        }
        var file = Data([0x42, 0x4D])
        for v in [14 + infoSize + bitsSize, 0, 14 + infoSize] { var x = UInt32(v).littleEndian; withUnsafeBytes(of: &x) { file.append(contentsOf: $0) } }
        file.append(contentsOf: b[info..<(info + infoSize)])
        file.append(contentsOf: b[bits..<(bits + bitsSize)])
        guard let s = CGImageSourceCreateWithData(file as CFData, nil) else { return nil }
        return CGImageSourceCreateImageAtIndex(s, 0, nil)
    }
}
