// Новые раскладки идей дизайна: списки, обложки, фотографии. Цвета и карточки берутся из стиля (IdeaLooks.swift).
import AppKit

extension Idea {
    static func quilt(_ a: Frame, _ n: Int, _ cols: Int, _ gap: Double) -> [Frame] {
        let rows = (n + cols - 1) / cols, h = (a.h - gap * Double(rows - 1)) / Double(rows)
        return (0..<n).map { (i: Int) -> Frame in
            let r = i / cols, k = r == rows - 1 ? n - r * cols : cols          // неполный ряд растягивается
            let w = (a.w - gap * Double(k - 1)) / Double(k)
            return Frame(x: a.x + Double(i % cols) * (w + gap), y: a.y + Double(r) * (h + gap), w: w, h: h)
        }
    }

    // MARK: Списки

    /// Главный пункт крупно, остальные рядом
    static func bento(_ b: Board) -> Bool {
        let n = b.st.items.count, a = b.st.area, u = b.u, g = 10 * u, pad = 14.0, m = min(max(0, b.st.main), n - 1)
        let big = Frame(x: a.x, y: a.y, w: a.w * 0.40, h: a.h), rest = n - 1
        let q = quilt(Frame(x: big.x + big.w + g, y: a.y, w: a.w - big.w - g, h: a.h), rest, rest <= 3 ? 1 : 2, g)
        let others = (0..<n).filter { $0 != m }, r = min(46 * u, q[0].h * 0.55)
        let side = rest <= 3 ? r + 14 * u : 0
        guard let zb = b.size([b.pairs[m]], big.w - 2 * pad * u, big.h - 90 * u, most: 30, least: 15) else { return false }
        guard let z = b.size(others.map { b.pairs[$0] }, q[0].w - 2 * pad * u - side, q[0].h - 16 * u, most: 18) else { return false }
        b.drop(b.st.bodies)
        b.shape(b.look.radius > 0 ? "roundRect" : "rect", big, b.hue(0), adj: b.look.radius > 0 ? "<a:gd name=\"adj\" fmla=\"val 4000\"/>" : "", b.lines(b.st.items[m], zb, b.on(0)), anchor: "b", pad: pad + 4)
        b.shape("ellipse", Frame(x: big.x + (pad + 4) * u, y: big.y + (pad + 4) * u, w: 14 * u, h: 14 * u), b.on(0))
        for (k, i) in others.enumerated() {
            let f = q[k]
            b.card(i, f)
            if side > 0 { b.badge(i, Frame(x: f.x + pad * u, y: f.y + (f.h - r) / 2, w: r, h: r), plain: b.look.card == .solid) }
            b.shape("rect", Frame(x: f.x + pad * u + side, y: f.y, w: f.w - 2 * pad * u - side, h: f.h), nil, b.lines(b.st.items[i], z, b.inkOn(i)))
        }
        return true
    }
    /// Ступени вверх
    static func stairs(_ b: Board) -> Bool {
        let n = b.st.items.count, a = b.st.area, u = b.u, g = 8 * u, w = (a.w - g * Double(n - 1)) / Double(n), low = a.h * 0.56, top = 40 * u, pad = 10.0
        guard let z = b.size(b.pairs, w - 2 * pad * u, low - top - 2 * pad * u, most: 18) else { return false }
        b.drop(b.st.bodies)
        for (i, f) in b.st.items.enumerated() {
            let h = low + (a.h - low) * Double(i) / Double(n - 1), q = Frame(x: a.x + Double(i) * (w + g), y: a.y + a.h - h, w: w, h: h)
            b.card(i, q)
            b.shape("rect", Frame(x: q.x + pad * u, y: q.y + pad * u, w: w - 2 * pad * u, h: top), nil, [b.line(Board.words(String(i + 1)), 30 * u, b.spot(i), "l", bold: true)])
            b.shape("rect", Frame(x: q.x + pad * u, y: q.y + pad * u + top, w: w - 2 * pad * u, h: h - top - 2 * pad * u), nil, b.lines(f, z, b.inkOn(i)), anchor: "t")
        }
        return true
    }
    /// Кольцо с пунктами по обе стороны, по часовой стрелке
    static func ring(_ b: Board) -> Bool {
        let n = b.st.items.count, a = b.st.area, u = b.u, right = (n + 1) / 2, left = n - right
        let R = min(a.h * 0.40, a.w * 0.19), cx = a.x + a.w / 2, cy = a.y + a.h / 2, r = min(52 * u, R * 0.62), w = a.w / 2 - R - r / 2 - 12 * u
        let hr = a.h / Double(right), hl = a.h / Double(max(1, left))
        guard let z = b.size(b.pairs, w, min(hr, hl) - 8 * u, most: 18) else { return false }
        b.drop(b.st.bodies)
        b.shape("ellipse", Frame(x: cx - R, y: cy - R, w: 2 * R, h: 2 * R), nil, line: b.pale(0), wide: 9)
        b.shape("ellipse", Frame(x: cx - R * 0.42, y: cy - R * 0.42, w: R * 0.84, h: R * 0.84), b.pale(0))
        b.shape("circularArrow", Frame(x: cx - R * 0.40, y: cy - R * 0.40, w: R * 0.80, h: R * 0.80), b.hue(0), adj: "<a:gd name=\"adj1\" fmla=\"val 9000\"/><a:gd name=\"adj2\" fmla=\"val 1142319\"/><a:gd name=\"adj3\" fmla=\"val 20457681\"/><a:gd name=\"adj4\" fmla=\"val 1200000\"/><a:gd name=\"adj5\" fmla=\"val 13000\"/>")
        for (i, f) in b.st.items.enumerated() {
            let east = i < right, row = east ? i : n - 1 - i, h = east ? hr : hl
            let y = a.y + h * (Double(row) + 0.5), k = min(0.94, abs(y - cy) / R), dy = (y < cy ? -k : k) * R, dx = (R * R - dy * dy).squareRoot()
            let x = east ? cx + dx : cx - dx
            b.badge(i, Frame(x: x - r / 2, y: cy + dy - r / 2, w: r, h: r))
            let tx = east ? cx + R + r / 2 + 12 * u : a.x
            b.shape("rect", Frame(x: tx, y: y - h / 2, w: w, h: h), nil, b.lines(f, z, b.ink, east ? "l" : "r"))
        }
        return true
    }
    /// Два пункта друг против друга
    static func versus(_ b: Board) -> Bool {
        let a = b.st.area, u = b.u, g = 14 * u, w = (a.w - g) / 2, pad = 22.0, r = 58 * u
        guard let z = b.size(b.pairs, w - 2 * pad * u - 12 * u, a.h - 2 * pad * u - 18 * u, most: 24) else { return false }
        b.drop(b.st.bodies)
        for (i, f) in b.st.items.enumerated() {
            let q = Frame(x: a.x + Double(i) * (w + g), y: a.y, w: w, h: a.h)
            let solid = i == 0, x = i == 0 ? q.x + pad * u : q.x + (pad + 12) * u
            if solid { b.shape(b.look.radius > 0 ? "roundRect" : "rect", q, b.hue(0), adj: b.look.radius > 0 ? "<a:gd name=\"adj\" fmla=\"val 3500\"/>" : "") } else { b.card(1, q) }
            b.shape("rect", Frame(x: x, y: q.y + pad * u, w: 40 * u, h: 4 * u), solid ? b.on(0) : b.spot(1))
            b.shape("rect", Frame(x: x, y: q.y + (pad + 14) * u, w: w - (2 * pad + 12) * u, h: a.h - (2 * pad + 14) * u), nil, b.lines(f, z, solid ? b.on(0) : b.inkOn(1)), anchor: "t")
        }
        let c = Frame(x: a.x + a.w / 2 - r / 2, y: a.y + a.h / 2 - r / 2, w: r, h: r)
        b.shape("ellipse", c, b.white, shadow: true)
        b.shape("leftRightArrow", Frame(x: c.x + r * 0.22, y: c.y + r * 0.34, w: r * 0.56, h: r * 0.32), b.look.ground == .grad ? b.deep : b.hue(0), adj: "<a:gd name=\"adj1\" fmla=\"val 34000\"/><a:gd name=\"adj2\" fmla=\"val 52000\"/>")
        return true
    }
    /// Пирамида или воронка: доли слева, пояснения справа
    static func pyramid(_ b: Board, down: Bool) -> Bool {
        let n = b.st.items.count, a = b.st.area, u = b.u, w = min(a.w * 0.40, a.h * 1.15), s = a.h / Double(n), g = 5 * u, tx = a.x + w + 26 * u, tw = a.x + a.w - tx
        guard let z = b.size(b.pairs, tw, s - 14 * u, most: 20) else { return false }
        b.drop(b.st.bodies)
        for (i, f) in b.st.items.enumerated() {
            let y0 = s * Double(i), y1 = y0 + s - g
            // Половина ширины на высоте y; у воронки остаётся горлышко
            func half(_ y: Double) -> Double { down ? w / 2 * (1 - 0.80 * y / a.h) : w / 2 * y / a.h }
            let wide = max(half(y0), half(y1)), slim = min(half(y0), half(y1)), h = y1 - y0, q = Frame(x: a.x + w / 2 - wide, y: a.y + y0, w: 2 * wide, h: h, flipV: down)
            if slim < 1 { b.shape("triangle", q, b.hue(i)) } else { b.shape("trapezoid", q, b.hue(i), adj: "<a:gd name=\"adj\" fmla=\"val \(Int((wide - slim) / min(2 * wide, h) * 100000))\"/>") }
            let low = !down && i == 0 ? h * 0.30 : 0
            b.shape("rect", Frame(x: a.x + w / 2 - 30 * u, y: a.y + y0 + low, w: 60 * u, h: h - low), nil, [b.line(Board.words(String(i + 1)), min(26 * u, (h - low) * 0.5), b.on(i), "ctr", bold: true)])
            let edge = a.x + w / 2 + half((y0 + y1) / 2)
            b.shape("rect", Frame(x: edge + 8 * u, y: a.y + (y0 + y1) / 2 - 0.6 * u, w: max(1, tx - edge - 16 * u), h: 1.2 * u), b.pale(i))
            b.shape("rect", Frame(x: tx, y: a.y + y0, w: tw, h: h), nil, b.lines(f, z, b.ink))
        }
        return true
    }
    /// Дорога сверху вниз: пункты по очереди слева и справа
    static func path(_ b: Board) -> Bool {
        let n = b.st.items.count, a = b.st.area, u = b.u, s = a.h / Double(n + 1), r = min(34 * u, s * 0.8), w = a.w / 2 - r / 2 - 20 * u, h = 2 * s - 8 * u
        guard let z = b.size(b.pairs, w - 28 * u, h - 14 * u, most: 18) else { return false }
        b.drop(b.st.bodies)
        let cx = a.x + a.w / 2
        b.shape("rect", Frame(x: cx - 1.5 * u, y: a.y, w: 3 * u, h: a.h), b.pale(0))
        for (i, f) in b.st.items.enumerated() {
            let left = i % 2 == 0, y = a.y + s * Double(i + 1), q = Frame(x: left ? a.x : a.x + a.w - w, y: y - h / 2, w: w, h: h)
            b.shape("rect", Frame(x: left ? q.x + w : cx + r / 2, y: y - 1 * u, w: 20 * u, h: 2 * u), b.pale(i))
            b.card(i, q, b.lines(f, z, b.inkOn(i)), pad: 13)
            b.badge(i, Frame(x: cx - r / 2, y: y - r / 2, w: r, h: r))
        }
        return true
    }
    /// Колонки во всю ширину слайда до нижнего края
    static func pillars(_ b: Board) -> Bool {
        let n = b.st.items.count, a = b.st.area, u = b.u, w = b.W / Double(n), h = b.H - a.y, pad = 18 * u, top = min(70 * u, h * 0.26)
        guard let z = b.size(b.pairs, w - 2 * pad, h - top - 2.4 * pad, most: 20) else { return false }
        b.drop(b.st.bodies)
        for (i, f) in b.st.items.enumerated() {
            let x = Double(i) * w, glass = b.look.ground != .none && b.look.ground != .tint
            let fill = glass ? Board.pure(6 + 5 * i) : (i % 2 == 0 || b.look.tone != .one ? b.hue(i) : b.deep), text = glass || (i % 2 == 1 && b.look.tone == .one) ? b.white : b.on(i)
            b.shape("rect", Frame(x: x, y: a.y, w: w + 0.5, h: h), fill, back: true)
            b.shape("rect", Frame(x: x + pad, y: a.y + pad * 0.8, w: w - 2 * pad, h: top), nil, [b.line(Board.words(String(format: "%02d", i + 1)), top * 0.62, text, "l", bold: true)])
            b.shape("rect", Frame(x: x + pad, y: a.y + pad * 0.8 + top, w: 30 * u, h: 3 * u), text)
            b.shape("rect", Frame(x: x + pad, y: a.y + pad * 1.4 + top, w: w - 2 * pad, h: h - top - 2.4 * pad), nil, b.lines(f, z, text), anchor: "t")
        }
        return true
    }
    /// Четыре пункта вокруг общего центра
    static func matrix(_ b: Board) -> Bool {
        let a = b.st.area, u = b.u, r = min(64 * u, a.h * 0.24), g = quilt(a, 4, 2, 9 * u), pad = 16.0
        guard let z = b.size(b.pairs, g[0].w - 2 * pad * u - r * 0.5, g[0].h - 1.4 * pad * u, most: 20) else { return false }
        b.drop(b.st.bodies)
        for (i, f) in b.st.items.enumerated() {
            let q = g[i], east = i % 2 == 1
            b.card(i, q)
            b.shape("rect", Frame(x: q.x + pad * u + (east ? r * 0.5 : 0), y: q.y, w: q.w - 2 * pad * u - r * 0.5, h: q.h), nil, b.lines(f, z, b.inkOn(i)))
        }
        let c = Frame(x: a.x + a.w / 2 - r / 2, y: a.y + a.h / 2 - r / 2, w: r, h: r), rim = 6 * u
        b.shape("ellipse", Frame(x: c.x - rim, y: c.y - rim, w: r + 2 * rim, h: r + 2 * rim), b.white)
        b.shape("ellipse", c, b.look.ground == .grad ? b.deep : b.hue(0))
        b.shape("mathPlus", Frame(x: c.x + r * 0.2, y: c.y + r * 0.2, w: r * 0.6, h: r * 0.6), b.look.ground == .grad ? b.white : b.on(0), adj: "<a:gd name=\"adj1\" fmla=\"val 14000\"/>")
        return true
    }
    /// Соты: шестиугольники то выше, то ниже
    static func hive(_ b: Board) -> Bool {
        let n = b.st.items.count, a = b.st.area, u = b.u, w = a.w / Double(n), r = min(a.h * 0.32, w * 0.62), jump = a.h * 0.07, y = a.y + jump
        guard let z = b.size(b.pairs, w - 18 * u, a.h - r - 2 * jump - 14 * u, most: 18) else { return false }
        b.drop(b.st.bodies)
        for (i, f) in b.st.items.enumerated() {
            let cx = a.x + w * (Double(i) + 0.5), dy = i % 2 == 0 ? -jump : jump, k = r * 1.12
            if i < n - 1 { b.shape("rect", Frame(x: cx, y: y + r / 2 - 1 * u, w: w, h: 2 * u), b.pale(i), back: true) }
            b.badge(i, Frame(x: cx - k / 2, y: y + dy, w: k, h: r), "hexagon", adj: "<a:gd name=\"adj\" fmla=\"val 28000\"/><a:gd name=\"vf\" fmla=\"val 115470\"/>")
            b.shape("rect", Frame(x: cx - w / 2 + 9 * u, y: y + dy + r + 10 * u, w: w - 18 * u, h: a.h - r - 2 * jump - 12 * u), nil, b.lines(f, z, b.ink, "ctr"), anchor: "t")
        }
        return true
    }
    /// Название слева, пояснение справа, между строками тонкие линии
    static func ledger(_ b: Board) -> Bool {
        let n = b.st.items.count, a = b.st.area, u = b.u, h = a.h / Double(n), w = a.w * 0.32, x = a.x + w + 20 * u
        let heads = b.st.items.map { (head: $0.title, text: "") }, texts = b.st.items.map { (head: $0.text, text: "") }
        guard let zh = b.size(heads, w, h - 14 * u, most: 24, least: 13), let z = b.size(texts, a.w - w - 20 * u, h - 14 * u, most: 18) else { return false }
        b.drop(b.st.bodies)
        for (i, f) in b.st.items.enumerated() {
            let y = a.y + h * Double(i)
            b.shape("rect", Frame(x: a.x, y: y, w: a.w, h: 1.2 * u), b.pale(i))
            b.shape("rect", Frame(x: a.x, y: y - 0.8 * u, w: 44 * u, h: 2.8 * u), b.hue(i))
            b.shape("rect", Frame(x: a.x, y: y + 4 * u, w: w, h: h - 6 * u), nil, [b.line(f.head, zh, b.mark(i), "l", bold: true)])
            b.shape("rect", Frame(x: x, y: y + 4 * u, w: a.w - w - 20 * u, h: h - 6 * u), nil, f.more.enumerated().map { b.line($0.element, z, b.ink, "l", gap: $0.offset == 0 ? 0 : z * 0.2) })
        }
        return true
    }
    /// Одна большая карточка с отметками
    static func checks(_ b: Board) -> Bool {
        let n = b.st.items.count, a = b.st.area, u = b.u, cols = n > 3 ? 2 : 1, pad = 20 * u
        let g = quilt(Frame(x: a.x + pad, y: a.y + pad * 0.7, w: a.w - 2 * pad, h: a.h - 1.4 * pad), n + (cols == 2 && n % 2 == 1 ? 1 : 0), cols, 16 * u), r = min(30 * u, g[0].h * 0.6), x0 = r + 12 * u
        guard let z = b.size(b.pairs, g[0].w - x0, g[0].h - 4 * u, most: 21) else { return false }
        b.drop(b.st.bodies)
        b.card(0, a)
        for (i, f) in b.st.items.enumerated() {
            let q = g[i], c = Frame(x: q.x, y: q.y + (q.h - r) / 2, w: r, h: r), plain = b.look.card == .solid
            b.shape("ellipse", c, plain ? b.on(0) : b.hue(i))
            b.cut(tick, Frame(x: c.x + r * 0.24, y: c.y + r * 0.28, w: r * 0.52, h: r * 0.44), plain ? b.hue(0) : b.on(i), back: false)
            b.shape("rect", Frame(x: q.x + x0, y: q.y, w: q.w - x0, h: q.h), nil, b.lines(f, z, b.inkOn(0)))
        }
        return true
    }
    private static let tick = "<a:custGeom><a:avLst/><a:gdLst/><a:ahLst/><a:cxnLst/><a:rect l=\"0\" t=\"0\" r=\"r\" b=\"b\"/><a:pathLst><a:path w=\"100\" h=\"100\"><a:moveTo><a:pt x=\"0\" y=\"52\"/></a:moveTo><a:lnTo><a:pt x=\"14\" y=\"35\"/></a:lnTo><a:lnTo><a:pt x=\"36\" y=\"62\"/></a:lnTo><a:lnTo><a:pt x=\"86\" y=\"0\"/></a:lnTo><a:lnTo><a:pt x=\"100\" y=\"16\"/></a:lnTo><a:lnTo><a:pt x=\"37\" y=\"96\"/></a:lnTo><a:close/></a:path></a:pathLst></a:custGeom>"
    /// Стрелки с названиями, рядом пояснения
    static func arrows(_ b: Board) -> Bool {
        let n = b.st.items.count, a = b.st.area, u = b.u, g = quilt(a, n, 1, 9 * u), w = a.w * 0.34, h = g[0].h
        let heads = b.st.items.map { (head: $0.title, text: "") }, texts = b.st.items.map { (head: $0.text, text: "") }
        guard let zh = b.size(heads, w - 16 * u - h * 0.4, h - 8 * u, most: 21, least: 13), let z = b.size(texts, a.w - w - 34 * u, h - 10 * u, most: 18) else { return false }
        b.drop(b.st.bodies)
        for (i, f) in b.st.items.enumerated() {
            let q = g[i]
            b.shape("rect", Frame(x: q.x + w * 0.5, y: q.y, w: q.w - w * 0.5, h: h), b.pale(i))
            b.shape("rect", Frame(x: q.x + w + 14 * u, y: q.y, w: q.w - w - 26 * u, h: h), nil, f.more.enumerated().map { b.line($0.element, z, b.ink, "l", gap: $0.offset == 0 ? 0 : z * 0.2) })
            b.shape("homePlate", Frame(x: q.x, y: q.y, w: w, h: h), b.hue(i), adj: "<a:gd name=\"adj\" fmla=\"val 30000\"/>")
            b.shape("rect", Frame(x: q.x + 12 * u, y: q.y, w: w - 14 * u - h * 0.3, h: h), nil, [b.line(f.head, zh, b.on(i), "l", bold: true)])
        }
        return true
    }

    // MARK: Обложки

    /// Узор из простых фигур: у каждой темы он свой по цвету
    static func tiles(_ b: Board, _ f: Frame, _ cols: Int, _ rows: Int) {
        let k = f.w / Double(cols), v = f.h / Double(rows)
        let kinds = [0, 3, 1, 4, 2, 5, 3, 0, 4, 1, 5, 2, 1, 3, 0, 5, 4, 2, 0, 1]
        for r in 0..<rows {
            for c in 0..<cols {
                let i = (r * 7 + c * 3 + r * c) % 20, q = Frame(x: f.x + Double(c) * k, y: f.y + Double(r) * v, w: k, h: v)
                let back = (r + c) % 3 == 0 ? b.deep : ((r + c) % 3 == 1 ? b.acc : b.soft), front = (r + c) % 3 == 0 ? b.acc : ((r + c) % 3 == 1 ? b.soft : b.acc)
                b.shape("rect", q, back, back: true)
                switch kinds[i] {
                case 0: b.shape("ellipse", Frame(x: q.x + k * 0.14, y: q.y + v * 0.14, w: k * 0.72, h: v * 0.72), front, back: true)
                case 1: b.shape("rtTriangle", q, front, back: true)
                case 2: b.shape("round1Rect", q, front, adj: "<a:gd name=\"adj\" fmla=\"val 50000\"/>", back: true)
                case 3: b.shape("teardrop", Frame(x: q.x, y: q.y, w: k, h: v), front, back: true)
                case 4: b.shape("donut", Frame(x: q.x + k * 0.1, y: q.y + v * 0.1, w: k * 0.8, h: v * 0.8), front, adj: "<a:gd name=\"adj\" fmla=\"val 20000\"/>", back: true)
                default: b.shape("rect", Frame(x: q.x, y: q.y, w: k, h: v / 2), front, back: true)
                }
            }
        }
    }
    /// Точки, которые к краю становятся мельче
    static func dots(_ b: Board, _ f: Frame, _ cols: Int, _ rows: Int, _ color: String) {
        let s = f.w / Double(cols)
        for r in 0..<rows { for c in 0..<cols { let k = s * 0.62 * (Double(c + r) + 1) / Double(cols + rows - 1); if k > s * 0.12 { b.shape("ellipse", Frame(x: f.x + (Double(c) + 0.5) * s - k / 2, y: f.y + (Double(r) + 0.5) * s - k / 2, w: k, h: k), color, back: true) } } }
    }
    static func waves(_ b: Board, _ h: Double) {
        let y = b.H * (1 - h)
        b.cut(Board.wave(0, 0.55), Frame(x: 0, y: y, w: b.W, h: b.H * h), b.pale(0))
        b.cut(Board.wave(0.45, 0.05), Frame(x: 0, y: y + b.H * h * 0.28, w: b.W, h: b.H * h * 0.72), b.look.ground == .grad ? Board.pure(22) : b.main("<a:alpha val=\"55000\"/>"))
        b.cut(Board.wave(0.05, 0.60), Frame(x: 0, y: y + b.H * h * 0.55, w: b.W, h: b.H * h * 0.45), b.look.ground == .grad ? Board.pure(35) : b.acc)
    }

    /// Новые обложки. text — заголовок с подписью: место слева, ширина, цвет, выключка, середина по высоте
    static func covers(_ add: Add, _ st: Stuff, _ text: @escaping (Board, Double, Double, String?, String, Double) -> Bool) {
        guard !st.banner, st.plain else { return }
        add("mosaic", "Мозаика", IdeaLook.flat) { b in
            let k = b.H / 4
            tiles(b, Frame(x: b.W - k * 3, y: 0, w: k * 3, h: b.H), 3, 4)
            return text(b, b.W * 0.06, b.W * 0.90 - k * 3, nil, "l", 0.5)
        }
        add("waves", "Волны", IdeaLook.grounds) { b in
            waves(b, 0.34)
            return text(b, b.W * 0.08, b.W * 0.78, nil, "l", 0.36)
        }
        add("dots", "Точки", IdeaLook.grounds) { b in
            let k = b.H * 0.62
            dots(b, Frame(x: b.W - k, y: b.H - k, w: k, h: k), 11, 11, b.look.ground == .grad ? Board.pure(35) : b.hue(0))
            return text(b, b.W * 0.07, b.W * 0.66, nil, "l", 0.42)
        }
        add("frame", "Рамка", IdeaLook.grounds) { b in
            let m = b.H * 0.07, l = b.H * 0.20, w = 5 * b.u
            b.shape("rect", Frame(x: m, y: m, w: l, h: w), b.hue(0), back: true)
            b.shape("rect", Frame(x: m, y: m, w: w, h: l), b.hue(0), back: true)
            b.shape("rect", Frame(x: b.W - m - l, y: b.H - m - w, w: l, h: w), b.hue(0), back: true)
            b.shape("rect", Frame(x: b.W - m - w, y: b.H - m - l, w: w, h: l), b.hue(0), back: true)
            return text(b, b.W * 0.12, b.W * 0.76, nil, "ctr", 0.5)
        }
        add("orbit", "Орбиты", IdeaLook.nights) { b in
            for (k, a) in [(1.7, 10), (1.3, 16), (0.9, 24), (0.5, 34)] { b.shape("ellipse", Frame(x: b.W * 0.80 - b.H * k / 2, y: b.H * 0.5 - b.H * k / 2, w: b.H * k, h: b.H * k), Board.pure(a / 3), line: Board.pure(a), wide: 1, back: true) }
            b.shape("ellipse", Frame(x: b.W * 0.80 - b.H * 0.318 - 9 * b.u, y: b.H * 0.182 - 9 * b.u, w: 18 * b.u, h: 18 * b.u), b.hue(0), back: true)
            b.shape("ellipse", Frame(x: b.W * 0.80 - 6 * b.u, y: b.H * 0.05 - 6 * b.u, w: 12 * b.u, h: 12 * b.u), b.white, back: true)
            return text(b, b.W * 0.07, b.W * 0.56, nil, "l", 0.5)
        }
        add("blocks", "Ступенчатые блоки", IdeaLook.flat) { b in
            let k = b.H / 5
            for (c, r, t) in [(4, 0, 0), (3, 1, 1), (4, 1, 2), (4, 2, 1), (2, 0, 1), (3, 0, 2), (4, 3, 0), (3, 2, 0)] { b.shape("rect", Frame(x: b.W - k * Double(5 - c), y: k * Double(r), w: k, h: k), t == 0 ? b.deep : (t == 1 ? b.acc : b.soft), back: true) }
            return text(b, b.W * 0.07, b.W * 0.58, nil, "l", 0.62)
        }
    }

    // MARK: Узоры

    /// Узор позади содержимого: у краёв и бледный, чтобы не мешал читать
    static func adorn(_ b: Board) {
        let W = b.W, H = b.H, u = b.u, faint = b.night ? Board.pure(7) : b.pale(0), more = b.night ? Board.pure(13) : b.pale(1)
        switch b.look.decor {
        case "waves":
            b.cut(Board.wave(0, 0.6), Frame(x: 0, y: H * 0.84, w: W, h: H * 0.16), faint)
            b.cut(Board.wave(0.5, 0), Frame(x: 0, y: H * 0.90, w: W, h: H * 0.10), more)
        case "dots":
            let k = H * 0.26
            dots(b, Frame(x: W - k, y: H - k, w: k, h: k), 7, 7, more)
        case "rings":
            for (k, w) in [(0.78, 18.0), (0.50, 10.0), (0.24, 5.0)] { b.shape("ellipse", Frame(x: W - H * k * 0.62, y: -H * k * 0.42, w: H * k, h: H * k), nil, line: faint, wide: w, back: true) }
        case "circles":
            b.shape("ellipse", Frame(x: W - H * 0.34, y: -H * 0.26, w: H * 0.56, h: H * 0.56), faint, back: true)
            b.shape("ellipse", Frame(x: W - H * 0.52, y: -H * 0.10, w: H * 0.22, h: H * 0.22), more, back: true)
            b.shape("ellipse", Frame(x: -H * 0.16, y: H * 0.80, w: H * 0.34, h: H * 0.34), faint, back: true)
        case "blocks":
            let k = H / 11
            for (c, r, t) in [(1, 0, 0), (2, 0, 1), (3, 0, 0), (1, 1, 1), (2, 1, 0), (1, 2, 0)] { b.shape("rect", Frame(x: W - k * Double(c), y: k * Double(r), w: k, h: k), t == 0 ? faint : more, back: true) }
        case "diagonal":
            b.cut(slope, Frame(x: W * 0.60, y: 0, w: W * 0.40, h: H), faint)
            b.cut(slope, Frame(x: W * 0.80, y: 0, w: W * 0.20, h: H), more)
        case "grid":
            let k = H / 12
            var x = k, y = k
            while x < W - 1 { b.shape("rect", Frame(x: x, y: 0, w: 0.6 * u, h: H), more, back: true); x += k }
            while y < H - 1 { b.shape("rect", Frame(x: 0, y: y, w: W, h: 0.6 * u), more, back: true); y += k }
        case "stripe":
            b.shape("rect", Frame(x: 0, y: 0, w: W * 0.016, h: H), b.hue(0), back: true)
            b.shape("rect", Frame(x: W * 0.016, y: 0, w: W * 0.006, h: H), b.hue(1), back: true)
        case "frame":
            let m = H * 0.030
            b.shape("rect", Frame(x: m, y: m, w: W - 2 * m, h: H - 2 * m), nil, line: b.hue(0), wide: 1.5, back: true)
        case "arcs":
            for (k, t) in [(0.60, 0), (0.42, 1), (0.24, 0)] { b.shape("ellipse", Frame(x: W - H * k / 2, y: H - H * k / 2, w: H * k, h: H * k), t == 0 ? faint : more, back: true) }
        default: break
        }
    }
    private static let slope = "<a:custGeom><a:avLst/><a:gdLst/><a:ahLst/><a:cxnLst/><a:rect l=\"0\" t=\"0\" r=\"r\" b=\"b\"/><a:pathLst><a:path w=\"100\" h=\"100\"><a:moveTo><a:pt x=\"55\" y=\"0\"/></a:moveTo><a:lnTo><a:pt x=\"100\" y=\"0\"/></a:lnTo><a:lnTo><a:pt x=\"100\" y=\"100\"/></a:lnTo><a:lnTo><a:pt x=\"0\" y=\"100\"/></a:lnTo><a:close/></a:path></a:pathLst></a:custGeom>"
    /// Вид заголовка: цвет, черта, полоска сбоку, плашка
    static func crown(_ b: Board) {
        guard let f = b.st.titleFrame, let n = b.node(b.st.title), f.y < b.H * 0.35 else { return }
        let u = b.u
        switch b.look.heading {
        case "color": b.repaint(n, b.mark(0))
        case "line", "wide", "band": if b.st.complex { b.repaint(n, b.mark(0)); return }
            crownLine(b, f, n)
        case "bar": b.shape("rect", Frame(x: max(0, f.x - 9 * u), y: f.y + f.h * 0.2, w: 6 * u, h: f.h * 0.6), b.hue(0), back: true)
        default: break
        }
    }
    private static func crownLine(_ b: Board, _ f: Frame, _ n: XNode) {
        let u = b.u
        switch b.look.heading {
        case "line": b.shape("rect", Frame(x: f.x + 7 * u, y: f.y + f.h - 2 * u, w: 64 * u, h: 4 * u), b.hue(0), back: true)
        case "wide": b.shape("rect", Frame(x: f.x, y: f.y + f.h, w: f.w, h: 1.5 * u), b.hue(0), back: true)
        case "band":
            b.shape("rect", Frame(x: 0, y: 0, w: b.W, h: f.y + f.h + 4 * u), b.hue(0), back: true)
            b.repaint(n, b.on(0))
        default: break
        }
    }

    // MARK: Фотографии

    static func photos(_ add: Add, _ st: Stuff) {
        let x = st.pics[0], body = st.bodies.first
        if x.photo {
            add("arch", "Арка", IdeaLook.quiet) { b in
                let a = b.st.area, h = a.h, w = min(h * 0.78, a.w * 0.40), f = Frame(x: a.x + a.w - w, y: a.y, w: w, h: h), m = 12 * b.u
                b.shape("round2SameRect", Frame(x: f.x - m, y: f.y + m, w: w, h: h), nil, line: b.hue(0), wide: 2, adj: "<a:gd name=\"adj1\" fmla=\"val 50000\"/><a:gd name=\"adj2\" fmla=\"val 0\"/>", back: true)
                b.fit(x, f, "<a:prstGeom prst=\"round2SameRect\"><a:avLst><a:gd name=\"adj1\" fmla=\"val 50000\"/><a:gd name=\"adj2\" fmla=\"val 0\"/></a:avLst></a:prstGeom>")
                guard let id = body else { return true }
                return b.pour(id, Frame(x: a.x, y: a.y, w: a.w - w - 40 * b.u, h: a.h), most: 22, anchor: "ctr", align: "l")
            }
            add("offset", "С цветной тенью", IdeaLook.quiet) { b in
                let a = b.st.area, w = a.w * 0.46, m = 16 * b.u, f = Frame(x: a.x + m, y: a.y, w: w, h: a.h - m)
                b.shape("rect", Frame(x: a.x, y: a.y + m, w: w, h: a.h - m), b.hue(0), back: true)
                b.fit(x, f)
                guard let id = body else { return true }
                return b.pour(id, Frame(x: f.x + w + 22 * b.u, y: a.y, w: a.x + a.w - f.x - w - 22 * b.u, h: a.h), most: 22, anchor: "ctr", align: "l")
            }
            add("snapshot", "Снимок с полями", IdeaLook.quiet) { b in
                let a = b.st.area, h = a.h * 0.94, w = min(a.w * 0.44, h * 1.12)
                snap(b, x, Frame(x: a.x + a.w - w - 10 * b.u, y: a.y + a.h * 0.03, w: w, h: h), 4)
                guard let id = body else { return true }
                return b.pour(id, Frame(x: a.x, y: a.y, w: a.w - w - 44 * b.u, h: a.h), most: 22, anchor: "ctr", align: "l")
            }
            if let id = body, st.words < 320 {
                add("band", "Фото полосой", IdeaLook.quiet) { b in
                    let a = b.st.area, full = !b.st.banner, h = a.h * 0.56, f = Frame(x: full ? 0 : a.x, y: a.y, w: full ? b.W : a.w, h: h)
                    b.fit(x, f)
                    b.shape("rect", Frame(x: f.x, y: f.y + h, w: f.w, h: 5 * b.u), b.hue(0))
                    return b.pour(id, Frame(x: a.x, y: a.y + h + 14 * b.u, w: a.w, h: a.h - h - 14 * b.u), most: 20, anchor: "t", align: "l")
                }
            }
        } else {
            add("window", "Окно программы", IdeaLook.quiet) { b in
                let a = b.st.area, bar = 20 * b.u, most = body == nil ? a.w : a.w * 0.60, k = min(most / x.w, (a.h - bar) / x.h), w = x.w * k, h = x.h * k
                let f = Frame(x: body == nil ? a.x + (a.w - w) / 2 : a.x + a.w - w, y: a.y + (a.h - h - bar) / 2, w: w, h: h + bar)
                b.shape("rect", f, b.white, line: b.pale(0), back: true, shadow: true)
                b.shape("rect", Frame(x: f.x, y: f.y, w: w, h: bar), b.deep, back: true)
                for i in 0..<3 { b.shape("ellipse", Frame(x: f.x + (8 + 12 * Double(i)) * b.u, y: f.y + 6.5 * b.u, w: 7 * b.u, h: 7 * b.u), Board.pure(40 + 20 * i)) }
                b.whole(x, Frame(x: f.x, y: f.y + bar, w: w, h: h))
                guard let id = body else { return true }
                return b.pour(id, Frame(x: a.x, y: a.y, w: a.w - w - 24 * b.u, h: a.h), most: 21, anchor: "ctr", align: "l")
            }
        }
    }
    /// Несколько фотографий: снимки с полями и арки
    static func shots(_ add: Add, _ st: Stuff, _ room: @escaping (Board) -> Frame?) {
        let n = st.pics.count
        guard n <= 4, st.pics.allSatisfy({ $0.photo }) else { return }
        add("snapshots", "Снимки с полями", IdeaLook.quiet) { b in
            guard let a = room(b) else { return false }
            let turns: [Double] = [-4, 3, -2, 5]
            for (i, f) in quilt(a, n, n, 16 * b.u).enumerated() {
                let h = min(f.h * 0.90, f.w * 1.15), w = min(f.w, h * 1.05)
                snap(b, st.pics[i], Frame(x: f.x + (f.w - w) / 2, y: f.y + (f.h - h) / 2 + (i % 2 == 0 ? -6 : 6) * b.u, w: w, h: h), turns[i])
            }
            return true
        }
        add("arches", "Арки", IdeaLook.quiet) { b in
            guard let a = room(b) else { return false }
            for (i, f) in quilt(a, n, n, 14 * b.u).enumerated() {
                let h = min(f.h, f.w * 1.7), up = i % 2 == 0
                let s = up ? "<a:gd name=\"adj1\" fmla=\"val 50000\"/><a:gd name=\"adj2\" fmla=\"val 0\"/>" : "<a:gd name=\"adj1\" fmla=\"val 0\"/><a:gd name=\"adj2\" fmla=\"val 50000\"/>"
                b.fit(st.pics[i], Frame(x: f.x, y: f.y + (f.h - h) / 2, w: f.w, h: h), "<a:prstGeom prst=\"round2SameRect\"><a:avLst>\(s)</a:avLst></a:prstGeom>")
            }
            return true
        }
    }

    // MARK: Мысль и фон

    static func thoughts(_ add: Add, _ st: Stuff) {
        add("speech", "Крупная цитата", IdeaLook.all) { b in
            let a = b.st.area, u = b.u, pad = 26 * u
            guard !b.crossed, let z = b.size(b.pairs, a.w * 0.84 - 2 * pad, a.h * 0.86 - 2 * pad - 30 * u, most: 32, least: 16) else { return false }
            b.drop(b.st.bodies)
            let q = Frame(x: a.x + a.w * 0.08, y: a.y + a.h * 0.10, w: a.w * 0.84, h: a.h * 0.86)
            b.card(0, q)
            b.shape("ellipse", Frame(x: q.x + pad, y: q.y - 24 * u, w: 56 * u, h: 56 * u), b.hue(0), line: b.look.card == .solid ? b.on(0) : nil, wide: 3)
            b.shape("rect", Frame(x: q.x + pad, y: q.y - 12 * u, w: 56 * u, h: 56 * u), nil, [b.line(Board.words("\u{201C}"), 54 * u, b.on(0), "ctr", bold: true)])
            b.shape("rect", Frame(x: q.x + pad, y: q.y + pad + 18 * u, w: q.w - 2 * pad, h: q.h - 2 * pad - 22 * u), nil, b.lines(b.st.items[0], z, b.inkOn(0)))
            return true
        }
    }
    /// Меняется только фон, содержимое остаётся на месте
    static func grounds(_ add: Add, _ st: Stuff) {
        guard !st.banner, st.plain else { return }
        if st.others == 0, !st.complex, st.pics.isEmpty || st.hasText { add("plain", "Новый фон", IdeaLook.pure) { _ in true } }
        // Разобранный слайд собирают целиком, поэтому здесь меняется только светлый фон
        if st.complex, !st.dark { add("plain", "Новый фон", st.simple.isEmpty ? [IdeaLook.named("air") ?? .soft] : IdeaLook.pure) { _ in true } }
        add("foam", "Волна внизу", IdeaLook.flat) { b in waves(b, 0.13); return true }
        add("sand", "Точки в углу", IdeaLook.flat) { b in
            let k = b.H * 0.20
            dots(b, Frame(x: b.W - k, y: b.H - k, w: k, h: k), 6, 6, b.hue(0))
            return true
        }
    }

    static func whole(_ add: Add, _ st: Stuff) {
        let n = st.items.count, rich = st.items.filter { !$0.more.isEmpty }.count * 2 >= n && st.items.allSatisfy { $0.title.count < 60 }
        if n == 2 { add("versus", "Сравнение", IdeaLook.all, versus) }
        if n >= 3 { add("bento", "Главное крупно", IdeaLook.all, bento) }
        if n == 4 { add("matrix", "Четыре стороны", IdeaLook.all, matrix) }
        if n >= 3 { add("ring", "По кругу", IdeaLook.all, ring) }
        if (3...5).contains(n), !st.banner, st.plain { add("pillars", "Колонки", IdeaLook.all, pillars) }
        if rich { add("arrows", "Стрелки", IdeaLook.all, arrows); add("ledger", "Строки с линиями", IdeaLook.all, ledger) }
        if (3...5).contains(n) {
            add("hive", "Соты", IdeaLook.all, hive)
            add("stairs", "Ступени", IdeaLook.all, stairs)
            add("pyramid", "Пирамида", IdeaLook.all) { pyramid($0, down: false) }
            add("funnel", "Воронка", IdeaLook.all) { pyramid($0, down: true) }
        }
        if n >= 3 { add("path", "По сторонам", IdeaLook.all, path) }
        add("checks", "С отметками", IdeaLook.all, checks)
    }

    // MARK: Снимок

    static func snap(_ b: Board, _ x: Stuff.Pic, _ f: Frame, _ turn: Double) {
        // Снимок с белыми полями, слегка повёрнутый
        let m = min(f.w, f.h) * 0.05, low = m * 3.2
        var q = f; q.rot = turn
        b.shape("rect", q, b.white, shadow: true)
        let w = f.w - 2 * m, h = f.h - m - low
        // Центр снимка поворачивается вместе с рамкой
        let dy = (m - low) / 2, a = turn * Double.pi / 180, cx = f.x + f.w / 2 - dy * sin(a), cy = f.y + f.h / 2 + dy * cos(a)
        b.fit(x, Frame(x: cx - w / 2, y: cy - h / 2, w: w, h: h, rot: turn))
        if let n = b.node(x.id) { b.raise(n) }
    }
}
