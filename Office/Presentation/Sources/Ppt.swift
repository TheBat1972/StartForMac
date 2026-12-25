// Чтение прежнего .ppt. Берётся главное: слайды, тексты с оформлением, рисунки, простые фигуры и фон. Дальше это обычный .pptx.
import Foundation

/// Составной файл прежнего Office: внутри лежат отдельные потоки
private struct OldBox {
    var streams: [String: [UInt8]] = [:]
    init?(_ d: [UInt8]) {
        guard d.count > 1536, d[0] == 0xD0, d[1] == 0xCF, d[2] == 0x11, d[3] == 0xE0 else { return nil }
        func u16(_ b: [UInt8], _ o: Int) -> Int { o + 1 < b.count && o >= 0 ? Int(b[o]) | Int(b[o + 1]) << 8 : 0 }
        func u32(_ b: [UInt8], _ o: Int) -> Int { u16(b, o) | u16(b, o + 2) << 16 }
        let size = 1 << min(16, u16(d, 30)), small = 1 << min(12, u16(d, 32)), cut = u32(d, 56), end = 0xFFFFFFFA
        func sector(_ i: Int) -> ArraySlice<UInt8> { let a = (i + 1) * size; return a >= 0 && a < d.count ? d[a..<min(d.count, a + size)] : [] }
        var list = (0..<109).map { u32(d, 76 + 4 * $0) }, next = u32(d, 68), left = u32(d, 72)
        while next < end, left > 0 { let s = Array(sector(next)); for i in 0..<(size / 4 - 1) { list.append(u32(s, 4 * i)) }; next = u32(s, size - 4); left -= 1 }
        var fat: [Int] = []
        for f in list.prefix(max(0, u32(d, 44))) where f < end { let s = Array(sector(f)); for i in 0..<(size / 4) { fat.append(u32(s, 4 * i)) } }
        func chain(_ from: Int) -> [UInt8] {
            var o: [UInt8] = [], i = from, n = 0
            while i < end, n <= fat.count { o += sector(i); guard i < fat.count else { break }; i = fat[i]; n += 1 }
            return o
        }
        let dir = chain(u32(d, 48)), mini = u32(d, 60) < end ? chain(u32(d, 60)) : []
        var root: [UInt8] = []
        for k in stride(from: 0, to: dir.count - 127, by: 128) {
            let n = u16(dir, k + 64), kind = dir[k + 66], from = u32(dir, k + 116), len = u32(dir, k + 120)
            guard n >= 2, n <= 64 else { continue }
            let name = String(decoding: stride(from: 0, to: n - 2, by: 2).map { UInt16(u16(dir, k + $0)) }, as: UTF16.self)
            if kind == 5 { root = chain(from) } else if kind == 2 {
                if len >= cut { streams[name] = Array(chain(from).prefix(len)); continue }
                var o: [UInt8] = [], i = from, c = 0
                while i < end, c <= mini.count / 4, i * small < root.count { o += root[(i * small)..<min(root.count, (i + 1) * small)]; i = u32(mini, 4 * i); c += 1 }
                streams[name] = Array(o.prefix(len))
            }
        }
    }
}

final class OldSlides {
    private struct Rec { let box: Bool, inst: Int, type: Int, a: Int, z: Int }
    private struct PF { var bullet: Bool?, sign: Int?, align: Int?, line: Int?, before: Int?, after: Int?, left: Int?, indent: Int? }
    private struct CF { var bold: Bool?, italic: Bool?, under: Bool?, font: Int?, size: Int?, color: Int?, raise: Int? }
    private struct Words { var kind = 4, text = "", style: (Int, Int)? }
    private struct Map { var kx = 1.0, ky = 1.0, dx = 0.0, dy = 0.0 }

    private let p: [UInt8], pics: [UInt8]
    private var at: [Int: Int] = [:], doc = 0
    private var fonts: [Int: String] = [:], blips: [Int] = [], masters: [Int: Int] = [:], other: [(PF, CF)] = []
    private(set) var width = 5760, height = 4320
    private var slides: [(id: Int, words: [Words])] = []

    init(_ d: Data) throws {
        guard let b = OldBox([UInt8](d)), let main = b.streams["PowerPoint Document"], let user = b.streams["Current User"] else { throw PptxError(T("Не удалось прочитать файл. Возможно, он защищён паролем или повреждён")) }
        p = main; pics = b.streams["Pictures"] ?? []
        func u32(_ o: Int) -> Int { OldSlides.number(user, o) }
        if u32(12) == 0xF3D1C4DF { throw PptxError(T("Файл защищён паролем, такие программа не открывает")) }
        var off = u32(16), seen = Set<Int>(), first = true
        while seen.insert(off).inserted, type(off) == 0x0FF5 {
            let o = off + 8, dir = i32(o + 12)
            if first { doc = i32(o + 16); first = false }
            var a = dir + 8
            let z = min(p.count, a + i32(dir + 4))
            while a + 4 <= z { let x = i32(a), n = x & 0xFFFFF; a += 4; for k in 0..<(x >> 20) where a + 4 <= z { if at[n + k] == nil { at[n + k] = i32(a) }; a += 4 } }
            off = i32(o + 8)
            if off == 0 { break }
        }
        guard let r = part(doc) else { throw PptxError(T("Не удалось прочитать файл. Возможно, он защищён паролем или повреждён")) }
        read(r)
        if slides.isEmpty { throw PptxError(T("В файле нет слайдов")) }
    }

    /// Четыре байта подряд, младший первым
    private static func number(_ b: [UInt8], _ o: Int) -> Int {
        guard o >= 0, o + 3 < b.count else { return 0 }
        var v = 0
        for k in 0..<4 { v |= Int(b[o + k]) << (8 * k) }
        return v
    }

    // MARK: Записи

    private func u16(_ o: Int) -> Int { o >= 0 && o + 1 < p.count ? Int(p[o]) | Int(p[o + 1]) << 8 : 0 }
    private func i16(_ o: Int) -> Int { Int(Int16(truncatingIfNeeded: u16(o))) }
    private func i32(_ o: Int) -> Int { u16(o) | u16(o + 2) << 16 }
    private func s32(_ o: Int) -> Int { Int(Int32(truncatingIfNeeded: i32(o))) }
    private func type(_ o: Int) -> Int { u16(o + 2) }
    private func part(_ n: Int) -> Rec? {
        guard let o = at[n], o + 8 <= p.count else { return nil }
        return Rec(box: true, inst: u16(o) >> 4, type: u16(o + 2), a: o + 8, z: min(p.count, o + 8 + i32(o + 4)))
    }
    private func kids(_ r: Rec) -> [Rec] {
        var o: [Rec] = [], i = r.a
        while i + 8 <= r.z { let v = u16(i), n = i32(i + 4); o.append(Rec(box: v & 15 == 15, inst: v >> 4, type: u16(i + 2), a: i + 8, z: min(r.z, i + 8 + n))); i += 8 + n }
        return o
    }
    private func find(_ r: Rec, _ t: Int) -> Rec? { for k in kids(r) { if k.type == t { return k }; if k.box, let x = find(k, t) { return x } }; return nil }
    private func all(_ r: Rec, _ t: Int) -> [Rec] { kids(r).flatMap { $0.type == t ? [$0] : ($0.box ? all($0, t) : []) } }
    private func text(_ r: Rec) -> String {
        if r.type == 0x0FA0 { return String(decoding: stride(from: r.a, to: r.z - 1, by: 2).map { UInt16(u16($0)) }, as: UTF16.self) }
        return String(p[r.a..<r.z].map { Character(UnicodeScalar($0)) })
    }

    private func read(_ d: Rec) {
        for r in kids(d) {
            switch r.type {
            case 0x03E9: width = max(100, s32(r.a)); height = max(100, s32(r.a + 4))
            case 0x03F2:
                for f in all(r, 0x0FB7) { fonts[f.inst] = String(decoding: stride(from: f.a, to: min(f.z, f.a + 64) - 1, by: 2).map { UInt16(u16($0)) }.prefix { $0 != 0 }, as: UTF16.self) }
                if let s = all(r, 0x0FA3).first(where: { $0.inst == 4 }) { other = levels(s) }
            case 0x040B: for f in all(r, 0xF007) { blips.append(i32(f.a + 28)) }
            case 0x0FF0 where r.inst == 1: for k in kids(r) where k.type == 0x03F3 { masters[i32(k.a + 12)] = i32(k.a) }
            case 0x0FF0 where r.inst == 0:
                for k in kids(r) {
                    if k.type == 0x03F3 { slides.append((id: i32(k.a), words: [])); continue }
                    guard !slides.isEmpty else { continue }
                    let n = slides.count - 1, j = slides[n].words.count - 1
                    if k.type == 0x0F9F { slides[n].words.append(Words(kind: i32(k.a))) }
                    else if j >= 0 { var one = slides[n].words[j]; take(k, &one); slides[n].words[j] = one }
                }
            default: break
            }
        }
    }
    private func take(_ k: Rec, _ w: inout Words) {
        if k.type == 0x0F9F { w.kind = i32(k.a) } else if k.type == 0x0FA0 || k.type == 0x0FA8 { w.text = text(k) } else if k.type == 0x0FA1 { w.style = (k.a, k.z) }
    }

    // MARK: Оформление текста

    private func pf(_ o: inout Int) -> PF {
        let m = i32(o); o += 4
        var r = PF()
        func take(_ bit: Int, _ n: Int = 2) -> Int? { guard m & bit != 0 else { return nil }; defer { o += n }; return n == 4 ? i32(o) : i16(o) }
        if m & 0xF != 0 { let v = u16(o); o += 2; if m & 1 != 0 { r.bullet = v & 1 == 1 } }
        r.sign = take(0x80).map { $0 & 0xFFFF }; _ = take(0x10); _ = take(0x40); _ = take(0x20, 4)
        r.align = take(0x800); r.line = take(0x1000); r.before = take(0x2000); r.after = take(0x4000); r.left = take(0x100); r.indent = take(0x400); _ = take(0x8000)
        if m & 0x100000 != 0 { o += 2 + 4 * u16(o) }
        _ = take(0x10000)
        if m & 0xE0000 != 0 { o += 2 }
        _ = take(0x200000)
        return r
    }
    private func cf(_ o: inout Int) -> CF {
        let m = i32(o); o += 4
        var r = CF()
        func take(_ bit: Int, _ n: Int = 2) -> Int? { guard m & bit != 0 else { return nil }; defer { o += n }; return n == 4 ? i32(o) : i16(o) }
        if m & 0xFFFF != 0 { let v = u16(o); o += 2; if m & 1 != 0 { r.bold = v & 1 != 0 }; if m & 2 != 0 { r.italic = v & 2 != 0 }; if m & 4 != 0 { r.under = v & 4 != 0 } }
        r.font = take(0x10000); _ = take(0x200000); _ = take(0x400000); _ = take(0x800000)
        r.size = take(0x20000); r.color = take(0x40000, 4); r.raise = take(0x80000)
        return r
    }
    private func levels(_ r: Rec) -> [(PF, CF)] {
        var o = r.a + 2, l: [(PF, CF)] = []
        for _ in 0..<min(5, u16(r.a)) { if r.inst >= 5 { o += 2 }; guard o + 8 <= r.z else { break }; let a = pf(&o), b = cf(&o); l.append((a, b)) }
        return l
    }

    private struct Look { var scheme: [String] = ["FFFFFF", "000000", "808080", "000000", "BBE0E3", "333399", "009999", "99CC00"], text: [Int: [(PF, CF)]] = [:] }
    private func hex(_ v: Int) -> String { String(format: "%02X%02X%02X", v & 255, (v >> 8) & 255, (v >> 16) & 255) }
    private func ink(_ v: Int, _ l: Look, shape: Bool) -> String {
        let k = (v >> 24) & 255
        if shape, k & 0x10 != 0 { return l.scheme[4] }      // цвет «как у соседа, но темнее»
        if shape { return k & 8 != 0 ? l.scheme[min(7, v & 255)] : hex(v) }
        return k < 8 ? l.scheme[k] : hex(v)
    }
    private func esc(_ s: String) -> String {
        var o = ""
        for c in s.unicodeScalars { switch c { case "&": o += "&amp;"; case "<": o += "&lt;"; case ">": o += "&gt;"; case "\"": o += "&quot;"; default: if c.value >= 32 || c == "\t" { o.unicodeScalars.append(c) } } }
        return o
    }
    private func base(_ kind: Int, _ level: Int, _ l: Look) -> (PF, CF) {
        let k = [5: 1, 7: 1, 8: 1, 6: 0][kind] ?? kind
        let s = k == 4 ? other : (l.text[k] ?? other), i = min(level, max(0, s.count - 1))
        var a = PF(), b = CF()
        // Уровень дополняет предыдущие
        for j in 0...max(0, i) where j < s.count { let x = s[j]
            a.bullet = x.0.bullet ?? a.bullet; a.sign = x.0.sign ?? a.sign; a.align = x.0.align ?? a.align; a.line = x.0.line ?? a.line; a.before = x.0.before ?? a.before; a.after = x.0.after ?? a.after; a.left = x.0.left ?? a.left; a.indent = x.0.indent ?? a.indent
            b.bold = x.1.bold ?? b.bold; b.italic = x.1.italic ?? b.italic; b.under = x.1.under ?? b.under; b.font = x.1.font ?? b.font; b.size = x.1.size ?? b.size; b.color = x.1.color ?? b.color
        }
        if let own = l.text[kind], kind >= 5, let x = own.first { a.align = x.0.align ?? a.align; b.size = x.1.size ?? b.size; if kind == 5 { a.bullet = x.0.bullet ?? false } }
        return (a, b)
    }
    private func body(_ w: Words, _ l: Look) -> String {
        let u = Array(w.text.utf16)
        var ps: [(Int, Int, PF)] = [], cs: [(Int, CF)] = []
        if let (a, z) = w.style {
            var o = a, n = 0
            // Абзацы, за ними отрезки с одинаковым видом
            while n < u.count + 1, o + 10 <= z { let c = i32(o), v = u16(o + 4); o += 6; ps.append((c, v, pf(&o))); n += max(1, c) }
            n = 0
            while n < u.count + 1, o + 8 <= z { let c = i32(o); o += 4; cs.append((c, cf(&o))); n += max(1, c) }
        }
        func spot<X>(_ l: [X], _ i: Int, _ count: (X) -> Int) -> X? { var n = 0; for x in l { n += count(x); if i < n { return x } }; return l.last }
        func gap(_ v: Int) -> String { v >= 0 ? "<a:spcPct val=\"\(v * 1000)\"/>" : "<a:spcPts val=\"\(-v * 100 / 8)\"/>" }
        var out = "", i = 0
        while i <= u.count {
            let e = u[min(i, u.count)...].firstIndex(of: 13) ?? u.count, own = spot(ps, i) { $0.0 }, level = min(4, own?.1 ?? 0), b = base(w.kind, level, l), f = own?.2 ?? PF()
            let align = f.align ?? b.0.align ?? 0, left = f.left ?? b.0.left ?? 0, first = f.indent ?? b.0.indent ?? left, dot = (f.bullet ?? b.0.bullet ?? false) && e > i
            let sides = ["l", "ctr", "r", "just"], edge = sides[max(0, min(3, align))], margin = left * 3175 / 2, step = (first - left) * 3175 / 2
            var x = "<a:p><a:pPr lvl=\"\(level)\" marL=\"\(max(0, margin))\" indent=\"\(step)\" algn=\"\(edge)\">"
            if let v = f.line ?? b.0.line, v != 0, v != 100 { x += "<a:lnSpc>\(gap(v))</a:lnSpc>" }
            if let v = f.before ?? b.0.before { x += "<a:spcBef>\(gap(v))</a:spcBef>" }
            if let v = f.after ?? b.0.after { x += "<a:spcAft>\(gap(v))</a:spcAft>" }
            if dot {
                // Знаки из шрифтов Wingdings и подобных лежат в служебной части таблицы: вместо них обычная точка
                let sign = f.sign ?? b.0.sign ?? 0x2022
                var mark = "•"
                if sign > 32, sign < 0xD800, let u = UnicodeScalar(UInt32(sign)) { mark = esc(String(Character(u))) }
                x += "<a:buFont typeface=\"Arial\"/><a:buChar char=\"\(mark)\"/></a:pPr>"
            } else { x += "<a:buNone/></a:pPr>" }
            func look(_ c: CF?, _ tag: String) -> String {
                let s = c?.size ?? b.1.size ?? 18, r = c?.raise ?? 0
                let bold = c?.bold ?? b.1.bold ?? false, slant = c?.italic ?? b.1.italic ?? false, tint = ink(c?.color ?? b.1.color ?? 0x01000000, l, shape: false)
                var a = "<a:\(tag) lang=\"ru-RU\" sz=\"\(max(1, s) * 100)\" b=\"\(bold ? 1 : 0)\" i=\"\(slant ? 1 : 0)\""
                if c?.under ?? b.1.under ?? false { a += " u=\"sng\"" }
                if r != 0 { a += " baseline=\"\(r * 1000)\"" }
                a += "><a:solidFill><a:srgbClr val=\"\(tint)\"/></a:solidFill>"
                if let n = fonts[c?.font ?? b.1.font ?? -1], !n.isEmpty { a += "<a:latin typeface=\"\(esc(n))\"/><a:cs typeface=\"\(esc(n))\"/>" }
                return a + "</a:\(tag)>"
            }
            var k = i
            while k < e {
                var n = 0, c: CF?, stop = e
                for r in cs { n += r.0; if k < n { c = r.1; stop = min(e, n); break } }
                // Знак 11 — перенос внутри абзаца
                for (q, s) in u[k..<stop].split(separator: 11, omittingEmptySubsequences: false).enumerated() {
                    if q > 0 { x += "<a:br>\(look(c, "rPr"))</a:br>" }
                    let t = String(decoding: s, as: UTF16.self)
                    if !t.isEmpty { x += "<a:r>\(look(c, "rPr"))<a:t>\(esc(t))</a:t></a:r>" }
                }
                k = stop
            }
            x += look(spot(cs, max(0, min(i, u.count - 1))) { $0.0 }?.1, "endParaRPr") + "</a:p>"
            out += x
            if e >= u.count { break }
            i = e + 1
        }
        return out
    }

    // MARK: Фигуры

    private static let shapes: [Int: String] = [2: "roundRect", 3: "ellipse", 4: "diamond", 5: "triangle", 6: "rtTriangle", 7: "parallelogram", 8: "trapezoid", 9: "hexagon", 10: "octagon", 11: "plus", 12: "star5", 13: "rightArrow", 15: "homePlate", 16: "cube", 20: "line", 21: "plaque", 22: "can", 23: "donut", 32: "line", 33: "line", 34: "bentConnector3", 38: "curvedConnector3", 55: "chevron", 56: "pentagon", 58: "star8", 61: "wedgeRectCallout", 62: "wedgeRoundRectCallout", 63: "wedgeEllipseCallout", 65: "foldedCorner", 66: "leftArrow", 67: "downArrow", 68: "upArrow", 69: "leftRightArrow", 70: "upDownArrow", 73: "lightningBolt", 74: "heart", 84: "bevel", 87: "leftBrace", 88: "rightBrace", 96: "smileyFace", 109: "flowChartProcess", 110: "flowChartDecision", 183: "sun", 184: "moon", 187: "star4", 188: "rect"]
    private func options(_ r: Rec) -> [Int: Int] { var o: [Int: Int] = [:]; for i in 0..<r.inst where r.a + 6 * i + 6 <= r.z { o[u16(r.a + 6 * i) & 0x3FFF] = i32(r.a + 6 * i + 2) }; return o }

    private var id = 1, title = false, xml = ""
    private var used: (Int) -> String? = { _ in nil }          // рисунок по номеру → связь в слайде

    private func group(_ g: Rec, _ m: Map, _ l: Look, _ w: [Words], master: Bool) {
        var m = m
        for (n, k) in kids(g).enumerated() {
            if k.type == 0xF003 { group(k, m, l, w, master: master); continue }
            guard k.type == 0xF004 else { continue }
            let q = kids(k)
            if n == 0, let f = q.first(where: { $0.type == 0xF009 }) {
                guard let b = frame(q, m) else { continue }
                let x = Double(s32(f.a)), y = Double(s32(f.a + 4)), cw = Double(s32(f.a + 8)) - x, ch = Double(s32(f.a + 12)) - y
                let kx = cw == 0 ? 1 : (b.2 - b.0) / cw, ky = ch == 0 ? 1 : (b.3 - b.1) / ch
                m = Map(kx: kx, ky: ky, dx: b.0 - x * kx, dy: b.1 - y * ky)
                continue
            }
            shape(q, m, l, w, master: master)
        }
    }
    /// Слева, сверху, справа, снизу — в единицах файла
    private func frame(_ q: [Rec], _ m: Map) -> (Double, Double, Double, Double)? {
        if let c = q.first(where: { $0.type == 0xF00F }) { 
            let e: [Double] = (0..<4).map { (k: Int) -> Double in Double(s32(c.a + 4 * k)) }
            return (e[0] * m.kx + m.dx, e[1] * m.ky + m.dy, e[2] * m.kx + m.dx, e[3] * m.ky + m.dy)
        }
        guard let c = q.first(where: { $0.type == 0xF010 }) else { return nil }
        let wide = c.z - c.a >= 16
        let v: [Double] = (0..<4).map { (k: Int) -> Double in wide ? Double(s32(c.a + 4 * k)) : Double(i16(c.a + 2 * k)) }
        return (v[1], v[0], v[2], v[3])
    }
    private func shape(_ q: [Rec], _ m: Map, _ l: Look, _ w: [Words], master: Bool) {
        guard let s = q.first(where: { $0.type == 0xF00A }), let f = frame(q, m) else { return }
        let flags = i32(s.a + 4), kind = s.inst
        if flags & 0x8 != 0 { return }                     // удалённая фигура
        let holder = q.first { $0.type == 0xF011 }.flatMap { find($0, 0x0BC3) }.map { Int(p[$0.a + 4]) }
        if master, holder != nil { return }
        var o: [Int: Int] = [:]
        for r in q where r.type == 0xF00B { o.merge(options(r)) { $1 } }
        var words = Words(), any = false
        for t in q where t.type == 0xF00D {
            for k in kids(t) { if k.type == 0x0F9E, w.indices.contains(i32(k.a)) { words = w[i32(k.a)]; any = true } else { take(k, &words); if k.type == 0x0FA0 || k.type == 0x0FA8 { any = true } } }
        }
        let head = !master && !title && [13, 15, 1, 3].contains(holder ?? 0) && any
        if holder != nil, !any { return }                  // пустой заполнитель показывать незачем
        func emu(_ v: Double) -> Int { Int((v * 1587.5).rounded()) }
        var (x0, y0, x1, y1) = f
        let turn = Double(Int32(truncatingIfNeeded: o[4] ?? 0)) / 65536
        // Повёрнутая на бок фигура записана с переставленными сторонами
        let side = (turn.truncatingRemainder(dividingBy: 180) + 180).truncatingRemainder(dividingBy: 180)
        if side >= 45, side < 135 { let cx = (x0 + x1) / 2, cy = (y0 + y1) / 2, a = (x1 - x0) / 2, b = (y1 - y0) / 2; x0 = cx - b; x1 = cx + b; y0 = cy - a; y1 = cy + a }
        var t = "<a:xfrm"
        if turn != 0 { t += " rot=\"\(Int((turn * 60000).rounded()))\"" }
        if flags & 0x40 != 0 { t += " flipH=\"1\"" }
        if flags & 0x80 != 0 { t += " flipV=\"1\"" }
        t += "><a:off x=\"\(emu(x0))\" y=\"\(emu(y0))\"/><a:ext cx=\"\(max(0, emu(x1 - x0)))\" cy=\"\(max(0, emu(y1 - y0)))\"/></a:xfrm>"
        id += 1
        if let b = o[0x104], let r = used(b) {
            func part(_ k: Int) -> Int { Int((Double(Int32(truncatingIfNeeded: o[k] ?? 0)) / 65536 * 100000).rounded()) }
            let c = [part(0x102), part(0x100), part(0x103), part(0x101)], crop = c.contains { $0 != 0 } ? "<a:srcRect l=\"\(c[0])\" t=\"\(c[1])\" r=\"\(c[2])\" b=\"\(c[3])\"/>" : ""
            xml += "<p:pic><p:nvPicPr><p:cNvPr id=\"\(id)\" name=\"Picture \(id)\"/><p:cNvPicPr><a:picLocks noChangeAspect=\"1\"/></p:cNvPicPr><p:nvPr/></p:nvPicPr><p:blipFill><a:blip r:embed=\"\(r)\"/>\(crop)<a:stretch><a:fillRect/></a:stretch></p:blipFill><p:spPr>\(t)<a:prstGeom prst=\"rect\"><a:avLst/></a:prstGeom></p:spPr></p:pic>"
            return
        }
        if kind == 75 { return }
        let plain = kind == 202 || holder != nil || (any && kind == 0), line = [20, 32, 33, 34, 38].contains(kind), free = kind == 0 && o[0x145] != nil
        if kind == 0, !any { return }                      // произвольные кривые пока не читаются
        func on(_ k: Int, _ use: Int, _ bit: Int, _ usual: Bool) -> Bool { guard let v = o[k], v & use != 0 else { return usual }; return v & bit != 0 }
        let filled = !line && !free && on(0x1BF, 0x100000, 0x10, !plain), lined = !free && on(0x1FF, 0x80000, 0x8, !plain)
        var look = "<a:noFill/>"
        if filled {
            let c = ink(o[0x181] ?? 0x08000004, l, shape: true)
            look = "<a:solidFill><a:srgbClr val=\"\(c)\">"
            if let v = o[0x182], v < 65536 { look += "<a:alpha val=\"\(v * 100000 / 65536)\"/>" }
            look += "</a:srgbClr></a:solidFill>"
        }
        if lined {
            let c = ink(o[0x1C0] ?? 0x08000001, l, shape: true), w = min(20116800, o[0x1CB] ?? 9525)
            look += "<a:ln w=\"\(w)\"><a:solidFill><a:srgbClr val=\"\(c)\"/></a:solidFill>"
            if (o[0x1CE] ?? 0) > 0 { look += "<a:prstDash val=\"dash\"/>" }
            if (o[0x1D0] ?? 0) > 0 { look += "<a:headEnd type=\"triangle\"/>" }
            if (o[0x1D1] ?? 0) > 0 { look += "<a:tailEnd type=\"triangle\"/>" }
            look += "</a:ln>"
        } else { look += "<a:ln><a:noFill/></a:ln>" }
        let anchor = ["t", "ctr", "b", "t", "ctr", "b"][min(5, max(0, o[0x87] ?? (head ? 1 : 0)))]
        let pads = "lIns=\"\(o[0x81] ?? 91440)\" tIns=\"\(o[0x82] ?? 45720)\" rIns=\"\(o[0x83] ?? 91440)\" bIns=\"\(o[0x84] ?? 45720)\""
        if head { title = true }
        let name = head ? "Title" : (plain ? "TextBox" : "Shape"), geom = OldSlides.shapes[kind] ?? "rect"
        let box = plain && !head ? " txBox=\"1\"" : "", place = head ? "<p:ph type=\"title\"/>" : ""
        xml += "<p:sp><p:nvSpPr><p:cNvPr id=\"\(id)\" name=\"\(name) \(id)\"/><p:cNvSpPr\(box)/><p:nvPr>\(place)</p:nvPr></p:nvSpPr>"
        xml += "<p:spPr>\(t)<a:prstGeom prst=\"\(geom)\"><a:avLst/></a:prstGeom>\(look)</p:spPr>"
        if !line {
            let wrap = o[0x85] == 2 ? "none" : "square", inside = any ? body(words, l) : "<a:p><a:endParaRPr lang=\"ru-RU\"/></a:p>"
            xml += "<p:txBody><a:bodyPr wrap=\"\(wrap)\" anchor=\"\(anchor)\" \(pads)><a:noAutofit/></a:bodyPr><a:lstStyle/>\(inside)</p:txBody>"
        }
        xml += "</p:sp>"
    }

    // MARK: Рисунки

    private func picture(_ n: Int) -> (Data, String)? {
        guard n >= 1, n <= blips.count else { return nil }
        let o = blips[n - 1]
        func u32(_ i: Int) -> Int { OldSlides.number(pics, i) }
        guard o >= 0, o + 8 < pics.count else { return nil }
        let head = u32(o), inst = (head & 0xFFFF) >> 4, type = head >> 16, end = min(pics.count, o + 8 + u32(o + 4))
        let twice = [0x46B, 0x6E3, 0x6E1, 0x3D5, 0x217, 0x543, 0x7A9, 0x6E5].contains(inst)
        var a = o + 8 + (twice ? 32 : 16)
        switch type {
        case 0xF01D, 0xF02A: a += 1; return a < end ? (Data(pics[a..<end]), "jpeg") : nil
        case 0xF01E: a += 1; return a < end ? (Data(pics[a..<end]), "png") : nil
        case 0xF029: a += 1; return a < end ? (Data(pics[a..<end]), "tiff") : nil
        case 0xF01F:
            // Растр без заголовка файла .bmp: он дописывается
            a += 1
            guard a + 40 < end else { return nil }
            let h = u32(a), bits = u32(a + 14) & 0xFFFF
            var colors = u32(a + 32)
            if colors == 0, bits <= 8 { colors = 1 << bits }
            let size = 14 + end - a, masks = u32(a + 16) == 3 && h == 40 ? 12 : 0
            let off = 14 + h + colors * 4 + masks
            var d = Data([0x42, 0x4D])
            for v in [size, 0, off] { for s in [0, 8, 16, 24] { d.append(UInt8((v >> s) & 255)) } }
            d.append(contentsOf: pics[a..<end])
            return (d, "bmp")
        case 0xF01A, 0xF01B:
            let full = u32(a), packed = a + 32 < pics.count && pics[a + 32] == 0
            let w = u32(a + 12) - u32(a + 4), h = u32(a + 16) - u32(a + 8)
            a += 34
            guard a + 2 < end, full > 0, full < 200_000_000 else { return nil }
            // Первые два байта — заголовок zlib, распаковщику macOS он не нужен
            guard let d = packed ? Zip.inflate(Data(pics[(a + 2)..<end]), full) : Data(pics[a..<end]) else { return nil }
            if type == 0xF01A { return (d, "emf") }
            var z: [UInt16] = [0xCDD7, 0x9AC6, 0, 0, 0, UInt16(truncatingIfNeeded: max(1, w)), UInt16(truncatingIfNeeded: max(1, h)), 1440, 0, 0]
            var sum: UInt16 = 0
            for v in z { sum ^= v }
            z.append(sum)
            var o = Data()
            for v in z { o.append(UInt8(v & 255)); o.append(UInt8(v >> 8)) }
            o.append(d)
            return (o, "wmf")
        default: return nil
        }
    }

    // MARK: Сборка

    /// Титульный образец сам опирается на основной: берутся оба, потом сам слайд
    private func look(_ m: Rec?, _ s: Rec) -> Look {
        var l = Look(), list: [Rec] = []
        if let m = m {
            if m.type == 0x03EE, let a = kids(m).first(where: { $0.type == 0x03EF }), let n = masters[i32(a.a + 12)], let top = part(n) { list.append(top) }
            list.append(m)
        }
        let own = kids(s).first { $0.type == 0x03EF }.map { u16($0.a + 20) & 2 == 0 } ?? true
        if own || m == nil { list.append(s) }
        for r in list {
            if let c = kids(r).first(where: { $0.type == 0x07F0 && $0.inst == 1 }) { l.scheme = (0..<8).map { hex(i32(c.a + 4 * $0)) } }
            for t in kids(r) where t.type == 0x0FA3 { l.text[t.inst] = levels(t) }
        }
        return l
    }
    func deck(_ d: Deck) {
        d.setSlideSize(width * 3175 / 2, height * 3175 / 2, nil, .fit)
        guard let m = d.masters.first else { return }
        let lay = d.layouts(m), empty = lay.count > 6 ? lay[6] : lay.last ?? m, named = lay.count > 5 ? lay[5] : empty, old = d.slides
        for s in slides {
            guard let r = part(s.id) else { continue }
            let atom = kids(r).first { $0.type == 0x03EF }, flags = atom.map { u16($0.a + 20) } ?? 7
            let parent = atom.flatMap { masters[i32($0.a + 12)] }.flatMap { part($0) }, l = look(parent, r)
            let name = d.freeName(like: old.first ?? "ppt/slides/slide1.xml")
            // Имя занимается сразу: рисунки связываются с уже существующей частью
            d.putXML(name, XNode.make(Snip.slide), contentType: Deck.ctPre + "slide+xml")
            id = 1; title = false; xml = ""
            var known: [Int: String] = [:]
            used = { [unowned self] n in
                if let k = known[n] { return k }
                guard let p = self.picture(n) else { return nil }
                let k = d.addRel(name, kind: "image", target: d.addImage(p.0, ext: p.1)); known[n] = k; return k
            }
            func draw(_ x: Rec, _ w: [Words], _ master: Bool) { if let g = find(x, 0xF002).flatMap({ g in kids(g).first { $0.type == 0xF003 } }) { group(g, Map(), l, w, master: master) } }
            if let p = parent, flags & 1 != 0 { draw(p, [], true) }
            draw(r, s.words, false)
            var back = "<a:solidFill><a:srgbClr val=\"\(l.scheme[0])\"/></a:solidFill>"
            if let g = find(flags & 4 != 0 ? parent ?? r : r, 0xF002), let b = kids(g).first(where: { $0.type == 0xF004 }) {
                var o: [Int: Int] = [:]
                for k in kids(b) where k.type == 0xF00B { o.merge(options(k)) { $1 } }
                if let n = o[0x186], let k = used(n) { back = "<a:blipFill><a:blip r:embed=\"\(k)\"/><a:stretch><a:fillRect/></a:stretch></a:blipFill>" }
                else if let c = o[0x181], (o[0x1BF] ?? 0x100010) & 0x10 != 0 { back = "<a:solidFill><a:srgbClr val=\"\(ink(c, l, shape: true))\"/></a:solidFill>" }
            }
            let ns = "xmlns:a=\"http://schemas.openxmlformats.org/drawingml/2006/main\" xmlns:p=\"http://schemas.openxmlformats.org/presentationml/2006/main\" xmlns:r=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships\""
            let t = XNode.make("<p:sld \(ns)><p:cSld><p:bg><p:bgPr>\(back)<a:effectLst/></p:bgPr></p:bg><p:spTree><p:nvGrpSpPr><p:cNvPr id=\"1\" name=\"\"/><p:cNvGrpSpPr/><p:nvPr/></p:nvGrpSpPr><p:grpSpPr/>\(xml)</p:spTree></p:cSld><p:clrMapOvr><a:masterClrMapping/></p:clrMapOvr></p:sld>")
            d.putXML(name, t, contentType: Deck.ctPre + "slide+xml")
            d.addRel(name, kind: "slideLayout", target: title ? named : empty)
            d.registerSlidePublic(name, at: d.slides.count)
        }
        used = { _ in nil }
        if d.slides.count > old.count { for _ in old { d.removeSlide(0) } }
    }
}
