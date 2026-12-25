// Рисование ячеек: заливка, сетка, текст, рамки, «умные» таблицы. Работает и на экране, и в печати.
import AppKit

/// Готовые строки текста: одинаковые не верстаются заново при каждой прокрутке
enum Ink {
    private struct Key: Hashable { let t: String, f: String, z: CGFloat, k: Int, c: String }
    private static var lines: [Key: (CTLine, CGFloat)] = [:]
    static func fresh() { lines = [:]; tall = [:] }
    private static func key(_ t: String, _ l: Look, _ z: CGFloat, _ c: String) -> Key { Key(t: t, f: l.font, z: CGFloat(l.size) * z, k: (l.bold ? 1 : 0) | (l.italic ? 2 : 0) | (l.under == nil ? 0 : (l.under!.hasPrefix("double") ? 12 : 4)) | (l.strike ? 16 : 0) | (l.vert == nil ? 0 : (l.vert == "superscript" ? 32 : 64)), c: c) }
    static func attributes(_ l: Look, _ z: CGFloat, _ c: RGBA) -> [NSAttributedString.Key: Any] {
        var a: [NSAttributedString.Key: Any] = [.font: Fonts.font(l.font, l.size * 4 / 3 * Double(z) * (l.vert == nil ? 1 : 0.66), bold: l.bold, italic: l.italic), .foregroundColor: c.ns]
        if let u = l.under { a[.underlineStyle] = (u.hasPrefix("double") ? NSUnderlineStyle.double : .single).rawValue }
        if l.strike { a[.strikethroughStyle] = NSUnderlineStyle.single.rawValue }
        if let v = l.vert { a[.baselineOffset] = l.size * 4 / 3 * Double(z) * (v == "superscript" ? 0.33 : -0.12) }
        return a
    }
    static func line(_ t: String, _ l: Look, _ z: CGFloat, _ c: RGBA) -> (line: CTLine, w: CGFloat) {
        let k = key(t, l, z, c.hex)
        if let x = lines[k] { return x }
        if lines.count > 30_000 { lines = [:] }
        let x = CTLineCreateWithAttributedString(NSAttributedString(string: t, attributes: attributes(l, z, c))), w = CGFloat(CTLineGetTypographicBounds(x, nil, nil, nil))
        lines[k] = (x, w)
        return (x, w)
    }
    static func width(_ t: String, _ l: Look, _ z: CGFloat) -> CGFloat { line(t, l, z, .black).w }
    private static var tall: [String: CGFloat] = [:]
    /// Высота строки таблицы под этот шрифт
    static func line(_ l: Look) -> CGFloat {
        let k = "\(l.font)|\(l.size)|\(l.bold)"
        if let h = tall[k] { return h }
        let f = l.ns, h = l.font == "Calibri" && l.size == 11 ? 20 : (f.ascender - f.descender + f.leading + 2.5).rounded(.up)
        tall[k] = h
        return h
    }
    static func block(_ t: String, _ l: Look, _ z: CGFloat, _ c: RGBA, _ rich: XNode?, _ s: Styles?) -> NSMutableAttributedString {
        let o = NSMutableAttributedString()
        if let r = rich, let s = s {
            for n in r.elements {
                if n.local == "t" { o.append(NSAttributedString(string: n.innerText, attributes: attributes(l, z, c))) }
                guard n.local == "r" else { continue }
                var k = l
                if let p = n.first("rPr") {
                    k.bold = false; k.italic = false; k.under = nil; k.strike = false
                    if let f = p.first("rFont")?["val"] { k.font = f }
                    let q = p.copy()
                    q.remove("scheme")
                    k.color = nil
                    k.readFont(q, s)
                }
                o.append(NSAttributedString(string: n.first("t")?.innerText ?? "", attributes: attributes(k, z, n.first("rPr") == nil ? c : k.color ?? c)))
            }
        } else { o.append(NSAttributedString(string: t, attributes: attributes(l, z, c))) }
        return o
    }
    static func height(_ t: String, _ l: Look, _ w: CGFloat) -> CGFloat { block(t, l, 1, .black, nil, nil).boundingRect(with: NSSize(width: w, height: 100_000), options: [.usesLineFragmentOrigin, .usesFontLeading]).height.rounded(.up) + 2 }
}

/// Вид «умной» таблицы по названию стиля
struct TableLook {
    var head: RGBA? = nil, headInk: RGBA? = nil, band: RGBA? = nil, body: RGBA? = nil, rule: RGBA? = nil, inner = false
    init(_ name: String, _ s: Styles) {
        let n = Int(name.reversed().prefix { $0.isNumber }.reversed().map(String.init).joined()) ?? 0
        guard n > 0 else { return }
        let k = (n - 1) % 7, f = (n - 1) / 7, a = k == 0 ? s.theme("dk1") : s.theme("accent\(k)")
        func t(_ v: Double) -> RGBA { k == 0 ? Styles.tinted(s.theme("lt1"), v > 0.7 ? -0.15 : -0.25) : Styles.tinted(a, v) }
        if name.contains("Medium") {
            switch f {
            case 0: head = a; headInk = .white; band = t(0.8); rule = Styles.tinted(a, 0.4)
            case 1: head = a; headInk = .white; body = t(0.8); band = t(0.6); rule = .white; inner = true
            case 2: head = a; headInk = .white; band = Styles.tinted(s.theme("lt1"), -0.15); rule = a
            default: head = t(0.8); body = t(0.8); band = t(0.6); rule = Styles.tinted(a, 0.4); inner = true
            }
        } else if name.contains("Light") {
            switch f {
            case 0: band = t(0.8); rule = a
            case 1: head = a; headInk = .white; rule = a
            default: rule = a; band = t(0.8); inner = true
            }
        } else { head = .black; headInk = .white; body = Styles.tinted(a, 0.2); band = a }
    }
}

final class SheetPainter {
    private let s: Sheet, d: SheetData, book: Book, z: CGFloat
    private let x: (Int) -> CGFloat, y: (Int) -> CGFloat, w: (Int) -> CGFloat, h: (Int) -> CGFloat
    var arrows: [Filter] = [], hide: Pos? = nil, paper = false
    private var tables: [(t: TableArea, k: TableLook)] = []
    private let pale: RGBA, firm: RGBA                 // цвета сводной
    private let cond: CondSet?
    init(_ s: Sheet, _ b: Book, z: CGFloat, x: @escaping (Int) -> CGFloat, y: @escaping (Int) -> CGFloat, w: @escaping (Int) -> CGFloat, h: @escaping (Int) -> CGFloat) {
        cond = CondSet.of(s, b)
        pale = Styles.tinted(b.styles.theme("accent1"), 0.8); firm = Styles.tinted(b.styles.theme("accent1"), 0.4)
        self.s = s; d = s.d; book = b; self.z = z; self.x = x; self.y = y; self.w = w; self.h = h
        tables = d.tables.map { (t: $0, k: TableLook($0.style, b.styles)) }
    }
    /// Место флажка в ячейке
    static func box(_ r: NSRect, _ l: Look, _ z: CGFloat) -> NSRect {
        let k = min(r.height - 3, CGFloat(l.size) * 4 / 3 * z * 0.95), x = l.h == "left" ? r.minX + 3 * z : (l.h == "right" ? r.maxX - 3 * z - k : r.midX - k / 2)
        return NSRect(x: x, y: l.v == "top" ? r.minY + 1.5 : (l.v == "center" ? r.midY - k / 2 : r.maxY - k - 2), width: max(4, k), height: max(4, k))
    }
    private func check(_ on: Bool, _ r: NSRect, _ ink: RGBA) {
        let p = NSBezierPath(roundedRect: r.insetBy(dx: 0.5, dy: 0.5), xRadius: r.width * 0.2, yRadius: r.width * 0.2), k = r.width / 16
        if on {
            NSColor(srgbRed: 0.10, green: 0.50, blue: 0.29, alpha: 1).setFill(); p.fill()
            let t = NSBezierPath()
            t.move(to: NSPoint(x: r.minX + 3.8 * k, y: r.minY + 8.3 * k)); t.line(to: NSPoint(x: r.minX + 6.8 * k, y: r.minY + 11.4 * k)); t.line(to: NSPoint(x: r.minX + 12.4 * k, y: r.minY + 4.8 * k))
            t.lineWidth = 1.9 * k; t.lineCapStyle = .round; t.lineJoinStyle = .round
            NSColor.white.setStroke(); t.stroke()
        } else { NSColor.white.setFill(); p.fill(); ink.ns.withAlphaComponent(0.55).setStroke(); p.lineWidth = max(0.75, k); p.stroke() }
    }
    static func arrow(_ r: NSRect, _ z: CGFloat) -> NSRect { let k = min(17, max(10, 16 * z)); return NSRect(x: r.maxX - k - 2, y: r.maxY - k - 1.5, width: k, height: k) }

    private func table(_ r: Int, _ c: Int) -> (fill: RGBA?, ink: RGBA?, bold: Bool)? {
        if let p = d.pivots.first(where: { $0.area.has(r, c) }) {
            guard let o = p.role(r, c) else { return nil }
            return (fill: o == .sub ? nil : pale, ink: nil, bold: true)
        }
        guard let q = tables.first(where: { $0.t.area.has(r, c) }) else { return nil }
        let t = q.t, k = q.k, head = t.head && r == t.area.r0, total = t.totals && r == t.area.r1
        if head { return (fill: k.head, ink: k.headInk, bold: true) }
        if total { return (fill: k.body, ink: nil, bold: true) }
        let odd = (r - t.area.r0 - (t.head ? 1 : 0)) % 2 == 0
        return (fill: t.bands && odd ? k.band : k.body, ink: nil, bold: (t.firstCol && c == t.area.c0) || (t.lastCol && c == t.area.c1))
    }

    /// Маленькие графики внутри ячеек
    private func sparks(_ g: CGContext, _ a: Area) {
        let l = Sparks.of(s)
        guard !l.isEmpty else { return }
        var scales: [ObjectIdentifier: (lo: Double, hi: Double)?] = [:]
        for k in l where a.has(k.at.r, k.at.c) {
            let m = d.merge(k.at.r, k.at.c) ?? Area(k.at), n = k.group
            guard w(m.c1) > 0, h(m.r1) > 0 else { continue }
            let v = Sparks.values(k, s, book)
            var lo: Double?, hi: Double?
            if n["minAxisType"] == "group" || n["maxAxisType"] == "group" {
                let id = ObjectIdentifier(n)
                if scales[id] == nil {
                    let all = l.filter { $0.group === n }.flatMap { Sparks.values($0, s, book).compactMap { $0 } }
                    scales[id] = .some(all.min().flatMap { q in all.max().map { (lo: q, hi: $0) } })
                }
                if let q = scales[id] ?? nil { if n["minAxisType"] == "group" { lo = q.lo }; if n["maxAxisType"] == "group" { hi = q.hi } }
            }
            if n["minAxisType"] == "custom" { lo = n.dbl("manualMin") }
            if n["maxAxisType"] == "custom" { hi = n.dbl("manualMax") }
            Sparks.draw(g, NSRect(x: x(m.c0) + 2 * z, y: y(m.r0) + 2 * z, width: x(m.c1) + w(m.c1) - x(m.c0) - 5 * z, height: y(m.r1) + h(m.r1) - y(m.r0) - 5 * z), n, v, lo, hi, book.styles, z)
        }
    }

    func draw(_ g: CGContext, _ a: Area) {
        guard a.r0 <= a.r1, a.c0 <= a.c1 else { return }
        let rows = (a.r0...a.r1).filter { h($0) > 0 }, cols = (a.c0...a.c1).filter { w($0) > 0 }
        guard let fr = rows.first, let lr = rows.last, let fc = cols.first, let lc = cols.last else { return }
        let left = x(fc), right = x(lc) + w(lc), top = y(fr), low = y(lr) + h(lr)
        // Сетка
        if d.grid, !paper {
            NSColor(white: 0.855, alpha: 1).setFill()
            for c in cols { NSRect(x: x(c) + w(c) - 1, y: top, width: 1, height: low - top).fill() }
            for r in rows { NSRect(x: left, y: y(r) + h(r) - 1, width: right - left, height: 1).fill() }
        }
        let bases = Dictionary(uniqueKeysWithValues: cols.map { ($0, d.colStyle($0)) }), plainCols = !bases.values.contains { $0 != 0 }
        let merges = d.merges.filter { $0.meets(a) }
        // Заливка
        for r in rows {
            let row = r < d.rows.count ? d.rows[r] : Row(), base = row.info?.s ?? -1, inTable = tables.contains { $0.t.area.r0 <= r && $0.t.area.r1 >= r } || d.pivots.contains { $0.area.r0 <= r && $0.area.r1 >= r }
            let ruled = cond?.touches(row: r) == true
            if row.cells.isEmpty, base <= 0, plainCols, !inTable, !ruled { continue }
            var i = row.find(fc).i
            for c in cols {
                while i < row.cells.count, Int(row.cells[i].c) < c { i += 1 }
                let st = i < row.cells.count && Int(row.cells[i].c) == c ? Int(row.cells[i].s) : (base >= 0 ? base : bases[c] ?? 0)
                let q = ruled ? cond?.dress(r, c) : nil
                let f = q?.fill ?? (st > 0 ? book.styles.look(st).fill : nil) ?? (inTable ? table(r, c)?.fill : nil)
                if let k = f { k.ns.setFill(); NSRect(x: x(c) - 1, y: y(r) - 1, width: w(c) + 1, height: h(r) + 1).fill() }
                if let b = q?.bar { bar(b, NSRect(x: x(c), y: y(r), width: w(c) - 1, height: h(r) - 1)) }
            }
        }
        for m in merges {
            let q = NSRect(x: x(m.c0) - 1, y: y(m.r0) - 1, width: x(m.c1) + w(m.c1) - x(m.c0) + 1, height: y(m.r1) + h(m.r1) - y(m.r0) + 1), f = cond?.dress(m.r0, m.c0)?.fill ?? book.styles.look(d.style(m.r0, m.c0)).fill
            (f ?? .white).ns.setFill()
            q.insetBy(dx: f == nil ? 1 : 0, dy: f == nil ? 1 : 0).fill()
            if f == nil, d.grid, !paper { NSColor(white: 0.855, alpha: 1).setFill(); NSRect(x: q.maxX - 1, y: q.minY, width: 1, height: q.height).fill(); NSRect(x: q.minX, y: q.maxY - 1, width: q.width, height: 1).fill() }
        }
        sparks(g, a)
        // Текст. Длинный заходит на пустых соседей, поэтому просматриваются и ячейки левее видимых
        for r in rows where r < d.rows.count {
            let row = d.rows[r]
            var i = row.find(max(0, fc - 40)).i
            while i < row.cells.count {
                let q = row.cells[i], c = Int(q.c)
                if c > lc + 20 { break }
                i += 1
                if q.v.isEmpty || w(c) <= 0 || hide == Pos(r, c) { continue }
                if !merges.isEmpty, merges.contains(where: { $0.has(r, c) }) { continue }
                let out = c < fc || c > lc
                if out, q.v.string == nil { continue }
                text(g, q, r, NSRect(x: x(c), y: y(r), width: w(c), height: h(r)), row, i - 1, out ? (left, right) : nil)
            }
        }
        for m in merges {
            guard hide != m.start, let q = d.cell(m.r0, m.c0), !q.v.isEmpty else { continue }
            text(g, q, m.r0, NSRect(x: x(m.c0), y: y(m.r0), width: x(m.c1) + w(m.c1) - x(m.c0), height: y(m.r1) + h(m.r1) - y(m.r0)), nil, 0, nil)
        }
        lines(g, rows, cols, bases, merges)
        for f in arrows where f.area.r0 >= fr && f.area.r0 <= lr && h(f.area.r0) > 0 && !paper {
            for c in cols where c >= f.area.c0 && c <= f.area.c1 { button(SheetPainter.arrow(NSRect(x: x(c), y: y(f.area.r0), width: w(c), height: h(f.area.r0)), z), f.rules[c - f.area.c0] != nil) }
        }
    }
    /// Гистограмма внутри ячейки
    private func bar(_ b: Dress.Bar, _ r: NSRect) {
        let q = r.insetBy(dx: 1.5 * z, dy: 1.5 * z)
        guard q.width > 2, q.height > 2 else { return }
        if b.to > b.from {
            let k = NSRect(x: q.minX + q.width * CGFloat(b.from), y: q.minY, width: max(1, q.width * CGFloat(b.to - b.from)), height: q.height)
            if b.solid { b.color.ns.setFill(); k.fill() } else {
                let light = NSColor(srgbRed: b.color.r + (1 - b.color.r) * 0.85, green: b.color.g + (1 - b.color.g) * 0.85, blue: b.color.b + (1 - b.color.b) * 0.85, alpha: 1), back = b.axis > 0 && b.from < b.axis - 1e-9
                NSGradient(starting: back ? light : b.color.ns, ending: back ? b.color.ns : light)?.draw(in: k, angle: 0)
                b.color.ns.setStroke()
                let p = NSBezierPath(rect: k.insetBy(dx: 0.5, dy: 0.5)); p.lineWidth = 0.75; p.stroke()
            }
        }
        if b.axis > 0, b.axis < 1 { NSColor(white: 0.25, alpha: 1).setFill(); NSRect(x: q.minX + q.width * CGFloat(b.axis) - 0.5, y: r.minY, width: 1, height: r.height).fill() }
    }
    private func button(_ r: NSRect, _ on: Bool) {
        let p = NSBezierPath(roundedRect: r, xRadius: 3, yRadius: 3)
        (on ? NSColor(srgbRed: 0.10, green: 0.50, blue: 0.29, alpha: 1) : NSColor.white).setFill(); p.fill()
        NSColor(white: 0.68, alpha: 1).setStroke(); p.lineWidth = 0.75; p.stroke()
        let k = r.width / 16, t = NSBezierPath()
        if on {
            t.move(to: NSPoint(x: r.minX + 3 * k, y: r.minY + 4 * k)); t.line(to: NSPoint(x: r.minX + 13 * k, y: r.minY + 4 * k)); t.line(to: NSPoint(x: r.minX + 9.3 * k, y: r.minY + 8.5 * k)); t.line(to: NSPoint(x: r.minX + 9.3 * k, y: r.minY + 12.5 * k)); t.line(to: NSPoint(x: r.minX + 6.7 * k, y: r.minY + 11 * k)); t.line(to: NSPoint(x: r.minX + 6.7 * k, y: r.minY + 8.5 * k))
            NSColor.white.setFill()
        } else { t.move(to: NSPoint(x: r.minX + 4.5 * k, y: r.minY + 6.3 * k)); t.line(to: NSPoint(x: r.minX + 11.5 * k, y: r.minY + 6.3 * k)); t.line(to: NSPoint(x: r.minX + 8 * k, y: r.minY + 10.5 * k)); NSColor(white: 0.35, alpha: 1).setFill() }
        t.close(); t.fill()
    }

    private func text(_ g: CGContext, _ q: Cell, _ r: Int, _ box: NSRect, _ row: Row?, _ at: Int, _ view: (CGFloat, CGFloat)?) {
        var l = book.styles.look(Int(q.s))
        let c = Int(q.c), dress = cond?.dress(r, c)
        dress?.on(&l, book.styles)
        if l.check, case .bool(let on) = q.v { check(on, SheetPainter.box(box, l, z), l.color ?? .black); return }
        let t = tables.isEmpty && d.pivots.isEmpty ? nil : table(r, c), f = NumFmt.of(l.code)
        var shown = f.show(q.v)
        if let k = t { if k.bold { l.bold = true } }
        if s.d.links.isEmpty == false || q.f?.link == true, l.color == nil, q.f?.link == true { l.color = book.styles.theme("hlink"); l.under = l.under ?? "single" }
        var ink = l.color ?? RGBA.black
        if ink == RGBA.black, let k = t?.ink { ink = k }
        if let h = shown.color, let k = RGBA(hex: h) { ink = k }
        let number: Bool = { if case .num = q.v { return true }; return false }(), pad = 2.5 * z
        var h0 = l.h
        if h0 == "general" { switch q.v { case .num: h0 = "right"; case .bool, .err: h0 = "center"; default: h0 = "left" } }
        if h0 == "distributed" || h0 == "justify" || h0 == "fill" { h0 = "left" }
        var gap = CGFloat(l.indent) * 9 * z
        if let i = dress?.icon {
            // Значок у левого края, как в Excel; текст слева от него отодвигается
            let k = min(16 * z, box.height - 3)
            if k > 4 { CondIcon.draw(i.set, i.i, NSRect(x: box.minX + 2 * z, y: l.v == "top" ? box.minY + 1.5 : (l.v == "center" ? box.midY - k / 2 : box.maxY - k - 2), width: k, height: k)); if h0 == "left" { gap += k + 2 * z } }
        }
        if dress?.hide == true { return }
        let inner = NSRect(x: box.minX + pad + (h0 == "left" ? gap : 0), y: box.minY, width: max(0, box.width - pad * 2 - gap), height: box.height)
        if l.turn != 0 { turned(g, shown.text, l, box, ink); return }
        let str: Str? = { if case .text(let k) = q.v { return k }; return nil }()
        if !number, l.wrap || str?.rich != nil || shown.text.contains("\n") {
            let o = Ink.block(shown.text, l, z, ink, str?.rich, book.styles), p = NSMutableParagraphStyle()
            p.alignment = h0 == "right" ? .right : (h0 == "center" || h0 == "centerContinuous" ? .center : .left)
            p.lineBreakMode = l.wrap ? .byWordWrapping : .byClipping
            o.addAttribute(.paragraphStyle, value: p, range: NSRange(location: 0, length: o.length))
            let k = o.boundingRect(with: NSSize(width: l.wrap ? max(4, inner.width) : 100_000, height: 100_000), options: [.usesLineFragmentOrigin, .usesFontLeading]).size, hh = k.height.rounded(.up)
            let top = l.v == "top" || hh > box.height ? box.minY + z : (l.v == "center" ? box.midY - hh / 2 : box.maxY - hh - z)
            g.saveGState(); g.clip(to: l.wrap ? box : box.union(spread(k.width + pad * 2, h0, box, row, at)))
            let wide = l.wrap ? inner.width : max(inner.width, k.width + 2)
            o.draw(with: NSRect(x: l.wrap || h0 == "left" ? inner.minX : (h0 == "right" ? inner.maxX - wide : inner.midX - wide / 2), y: top, width: wide, height: hh + 4), options: [.usesLineFragmentOrigin, .usesFontLeading])
            g.restoreGState()
            return
        }
        var line = Ink.line(shown.text, l, z, ink)
        if number {
            if f.isGeneral, case .num(let v) = q.v {
                // Общий формат сам убирает лишние знаки, чтобы число поместилось
                var n = 11
                shown.text = NumFmt.general(v, n); line = Ink.line(shown.text, l, z, ink)
                while line.w > inner.width + pad, n > 5 { n -= 1; shown.text = NumFmt.general(v, n); line = Ink.line(shown.text, l, z, ink) }
            }
            if line.w > inner.width + pad * 1.5 {
                let one = max(1, Ink.width("#", l, z)), n = max(1, Int(inner.width / one))
                shown = Shown(text: String(repeating: "#", count: min(n, 200))); line = Ink.line(shown.text, l, z, ink)
            } else if let k = shown.fill, line.w < inner.width {
                // «*» в формате растягивает пробел: знак рубля у одного края, число — у другого
                let one = max(1, Ink.width(String(k.ch), l, z)), n = Int((inner.width - line.w) / one)
                if n > 0 { var u = shown.text; u.insert(contentsOf: String(repeating: k.ch, count: min(n, 300)), at: u.index(u.startIndex, offsetBy: min(k.at, u.count))); shown.text = u; line = Ink.line(u, l, z, ink) }
            }
        } else if l.shrink, line.w > inner.width, inner.width > 4 { l.size *= Double(inner.width / line.w); line = Ink.line(shown.text, l, z, ink) }
        let fnt = Fonts.font(l.font, l.size * 4 / 3 * Double(z), bold: l.bold, italic: l.italic), hh = fnt.ascender - fnt.descender
        let base: CGFloat
        switch l.v { case "top": base = box.minY + fnt.ascender + z; case "center": base = box.midY - hh / 2 + fnt.ascender; default: base = box.maxY + fnt.descender - 1.5 * z }
        let px = h0 == "right" ? inner.maxX - line.w : (h0 == "center" || h0 == "centerContinuous" ? inner.midX - line.w / 2 : inner.minX)
        var clip = box
        if line.w > inner.width, !number { clip = spread(line.w + pad * 2, h0, box, row, at) }
        if let v = view, clip.maxX <= v.0 || clip.minX >= v.1 { return }
        g.saveGState()
        g.clip(to: clip)
        g.textMatrix = CGAffineTransform(scaleX: 1, y: -1)
        g.textPosition = CGPoint(x: px, y: base.rounded())
        CTLineDraw(line.line, g)
        decorate(g, l, px, base.rounded(), line.w, ink, fnt)
        g.restoreGState()
    }
    /// CTLine рисует подчёркивание сама, а зачёркивание — нет
    private func decorate(_ g: CGContext, _ l: Look, _ px: CGFloat, _ base: CGFloat, _ w: CGFloat, _ ink: RGBA, _ f: NSFont) {
        guard l.strike else { return }
        g.setFillColor(ink.cg)
        g.fill(CGRect(x: px, y: base - f.xHeight / 2 - 0.5, width: w, height: max(1, f.pointSize / 14)))
    }
    /// До какого края текст может зайти на пустых соседей
    private func spread(_ need: CGFloat, _ side: String, _ box: NSRect, _ row: Row?, _ at: Int) -> NSRect {
        guard let k = row, need > box.width else { return box }
        let c = Int(k.cells[at].c), more = need - box.width
        func right(_ m: CGFloat) -> CGFloat {
            var e = box.maxX, i = c + 1, j = at + 1
            while e < box.maxX + m, i < maxCol, i < c + 200 {
                if j < k.cells.count, Int(k.cells[j].c) == i { if !k.cells[j].v.isEmpty { break }; j += 1 }
                e += w(i); i += 1
            }
            return e
        }
        func left(_ m: CGFloat) -> CGFloat {
            var e = box.minX, i = c - 1, j = at - 1
            while e > box.minX - m, i >= 0 {
                if j >= 0, Int(k.cells[j].c) == i { if !k.cells[j].v.isEmpty { break }; j -= 1 }
                e -= w(i); i -= 1
            }
            return e
        }
        let l = side == "left" ? box.minX : left(side == "right" ? more : more / 2), r = side == "right" ? box.maxX : right(side == "left" ? more : more / 2)
        return NSRect(x: l, y: box.minY, width: r - l, height: box.height)
    }
    private func turned(_ g: CGContext, _ t: String, _ l: Look, _ box: NSRect, _ ink: RGBA) {
        let deg = l.turn == 255 ? 90.0 : (l.turn <= 90 ? Double(l.turn) : Double(90 - l.turn)), line = Ink.line(t, l, z, ink), f = Fonts.font(l.font, l.size * 4 / 3 * Double(z), bold: l.bold, italic: l.italic)
        let a = CGFloat(deg * .pi / 180), hh = f.ascender - f.descender, tall = abs(sin(a)) * line.w + abs(cos(a)) * hh, broad = abs(cos(a)) * line.w + abs(sin(a)) * hh, pad = 2 * z
        let cx = l.h == "left" ? box.minX + broad / 2 + pad : (l.h == "right" ? box.maxX - broad / 2 - pad : box.midX), cy = l.v == "top" ? box.minY + tall / 2 + pad : (l.v == "center" || tall > box.height ? box.midY : box.maxY - tall / 2 - pad)
        g.saveGState()
        g.clip(to: box)
        g.translateBy(x: cx, y: cy); g.rotate(by: -a)
        g.textMatrix = CGAffineTransform(scaleX: 1, y: -1)
        g.textPosition = CGPoint(x: -line.w / 2, y: hh / 2 + f.descender)
        CTLineDraw(line.line, g)
        g.restoreGState()
    }

    // MARK: Рамки

    private func lines(_ g: CGContext, _ rows: [Int], _ cols: [Int], _ bases: [Int: Int], _ merges: [Area]) {
        func edge(_ e: Edge, _ a: CGPoint, _ b: CGPoint) {
            let across = a.y == b.y, k = max(1, e.wide * min(1.5, max(0.8, z)))
            g.setStrokeColor(e.color.cg)
            g.setLineWidth(k == k.rounded() ? k : k.rounded())
            g.setLineDash(phase: 0, lengths: e.dash.map { $0 * max(0.8, min(1.5, z)) })
            if e.style == "double" {
                g.setLineWidth(1)
                for q in [CGFloat(-1), 1] { g.move(to: CGPoint(x: a.x + (across ? 0 : q), y: a.y + (across ? q : 0))); g.addLine(to: CGPoint(x: b.x + (across ? 0 : q), y: b.y + (across ? q : 0))) }
            } else { g.move(to: a); g.addLine(to: b) }
            g.strokePath()
        }
        g.saveGState()
        g.setLineCap(.butt)
        for p in d.pivots {
            let e = Edge(style: "thin", color: firm), l = x(p.area.c0) - 0.5, r = x(p.area.c1) + w(p.area.c1) - 0.5, low = p.area.r0 + p.body + p.heads - 1
            for i in rows where i >= p.area.r0 && i <= p.area.r1 {
                if i == low { edge(e, CGPoint(x: l, y: y(i) + h(i) - 0.5), CGPoint(x: r, y: y(i) + h(i) - 0.5)) }
                if p.lines[i - p.area.r0] == .grand { edge(e, CGPoint(x: l, y: y(i) - 0.5), CGPoint(x: r, y: y(i) - 0.5)) }
            }
        }
        for (t, k) in tables {
            guard let c = k.rule else { continue }
            let e = Edge(style: "thin", color: c), l = x(t.area.c0) - 0.5, r = x(t.area.c1) + w(t.area.c1) - 0.5
            for i in rows where i >= t.area.r0 && i <= t.area.r1 {
                if i == t.area.r0 { edge(e, CGPoint(x: l, y: y(i) - 0.5), CGPoint(x: r, y: y(i) - 0.5)) }
                if k.inner || i == t.area.r1 || (i == t.area.r0 && t.head) || t.style.contains("Medium") { edge(e, CGPoint(x: l, y: y(i) + h(i) - 0.5), CGPoint(x: r, y: y(i) + h(i) - 0.5)) }
            }
        }
        for r in rows {
            let row = r < d.rows.count ? d.rows[r] : Row(), base = row.info?.s ?? -1
            let ruled = cond?.touches(row: r) == true
            if row.cells.isEmpty, base <= 0, !ruled, !bases.values.contains(where: { $0 != 0 }) { continue }
            var i = row.find(cols[0]).i
            for c in cols {
                while i < row.cells.count, Int(row.cells[i].c) < c { i += 1 }
                let st = i < row.cells.count && Int(row.cells[i].c) == c ? Int(row.cells[i].s) : (base >= 0 ? base : bases[c] ?? 0)
                let extra = ruled ? cond?.dress(r, c)?.edge : nil
                if st == 0, extra == nil { continue }
                var l = book.styles.look(st)
                if let e = extra { l.readBorder(e, book.styles) }
                if l.left == nil, l.right == nil, l.top == nil, l.bottom == nil { continue }
                let m = merges.isEmpty ? nil : merges.first { $0.has(r, c) }
                let x0 = x(c) - 0.5, x1 = x(c) + w(c) - 0.5, y0 = y(r) - 0.5, y1 = y(r) + h(r) - 0.5
                if let e = l.left, m == nil || m!.c0 == c { edge(e, CGPoint(x: x0, y: y0 - 0.5), CGPoint(x: x0, y: y1 + 0.5)) }
                if let e = l.top, m == nil || m!.r0 == r { edge(e, CGPoint(x: x0 - 0.5, y: y0), CGPoint(x: x1 + 0.5, y: y0)) }
                if let e = l.right, m == nil || m!.c1 == c { edge(e, CGPoint(x: x1, y: y0 - 0.5), CGPoint(x: x1, y: y1 + 0.5)) }
                if let e = l.bottom, m == nil || m!.r1 == r { edge(e, CGPoint(x: x0 - 0.5, y: y1), CGPoint(x: x1 + 0.5, y: y1)) }
            }
        }
        g.restoreGState()
    }
}
