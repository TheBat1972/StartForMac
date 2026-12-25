// Оформление ячеек: шрифты, заливки, рамки, форматы. Новые виды только добавляются, прежние остаются в файле как были.
import AppKit

struct Edge: Equatable { var style: String, color: RGBA
    var wide: CGFloat { switch style { case "medium", "mediumDashed", "mediumDashDot", "mediumDashDotDot", "slantDashDot": return 2; case "thick": return 3; default: return 1 } }
    var dash: [CGFloat] {
        switch style {
        case "hair": return [1, 2]
        case "dotted": return [2, 2]
        case "dashed", "mediumDashed": return [4, 3]
        case "dashDot", "mediumDashDot", "slantDashDot": return [6, 3, 2, 3]
        case "dashDotDot", "mediumDashDotDot": return [6, 3, 2, 3, 2, 3]
        default: return []
        }
    }
}

/// Как выглядит ячейка
struct Look: Equatable {
    var font = "Calibri", size = 11.0, bold = false, italic = false, under: String? = nil, strike = false, vert: String? = nil, color: RGBA? = nil
    var fill: RGBA?
    var left: Edge? = nil, right: Edge? = nil, top: Edge? = nil, bottom: Edge? = nil
    var code = "General", h = "general", v = "bottom", wrap = false, indent = 0, turn = 0, shrink = false, locked = true, check = false
    var ns: NSFont { Fonts.font(font, size * 4 / 3 * (vert == nil ? 1 : 0.66), bold: bold, italic: italic) }
}

enum StyleEdit {
    case font(String), size(Double), grow(Int), bold(Bool), italic(Bool), under(String?), strike(Bool), vert(String?), color(ColorSpec?)
    case fill(ColorSpec?), code(String), digits(Int), h(String?), v(String), wrap(Bool), indent(Int), turn(Int), lock(Bool), check(Bool)
    case edges([(side: String, line: (style: String, color: ColorSpec?)?)])
    case plain
}

final class Styles {
    private(set) var tree: XNode
    var colors: [String: RGBA] = [:], major = "Calibri Light", minor = "Calibri"
    private(set) var changed = false
    private var looks: [Look?] = [], codes: [Int: String] = [:]
    private var index: [String: Int] = [:]

    init(_ t: XNode?, _ theme: XNode?) {
        tree = t?.copy() ?? Styles.blank()
        let s = theme?.at("themeElements/clrScheme")
        for (n, d) in [("lt1", "FFFFFF"), ("dk1", "000000"), ("lt2", "E7E6E6"), ("dk2", "44546A"), ("accent1", "4472C4"), ("accent2", "ED7D31"), ("accent3", "A5A5A5"), ("accent4", "FFC000"), ("accent5", "5B9BD5"), ("accent6", "70AD47"), ("hlink", "0563C1"), ("folHlink", "954F72")] {
            let c = s?.first(n)?.elements.first
            colors[n] = RGBA(hex: c?["lastClr"] ?? c?["val"]) ?? RGBA(hex: d)
        }
        if let f = theme?.at("themeElements/fontScheme/majorFont/latin")?["typeface"], !f.isEmpty { major = f }
        if let f = theme?.at("themeElements/fontScheme/minorFont/latin")?["typeface"], !f.isEmpty { minor = f }
        for n in tree.first("numFmts")?.elements ?? [] { if let i = n.int("numFmtId"), let c = n["formatCode"] { codes[i] = c } }
        looks = Array(repeating: nil, count: max(1, xfs.count))
        for (i, x) in xfs.enumerated() { let k = Styles.key(x); if index[k] == nil { index[k] = i } }
    }
    private static func blank() -> XNode {
        XNode.make("<styleSheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\"><fonts count=\"1\"><font><sz val=\"11\"/><color theme=\"1\"/><name val=\"Calibri\"/><family val=\"2\"/><scheme val=\"minor\"/></font></fonts><fills count=\"2\"><fill><patternFill patternType=\"none\"/></fill><fill><patternFill patternType=\"gray125\"/></fill></fills><borders count=\"1\"><border><left/><right/><top/><bottom/><diagonal/></border></borders><cellStyleXfs count=\"1\"><xf numFmtId=\"0\" fontId=\"0\" fillId=\"0\" borderId=\"0\"/></cellStyleXfs><cellXfs count=\"1\"><xf numFmtId=\"0\" fontId=\"0\" fillId=\"0\" borderId=\"0\" xfId=\"0\"/></cellXfs><cellStyles count=\"1\"><cellStyle name=\"Normal\" xfId=\"0\" builtinId=\"0\"/></cellStyles></styleSheet>")
    }
    private static func key(_ n: XNode) -> String { var s = ""; n.write(&s); return s }
    private var xfs: [XNode] { tree.first("cellXfs")?.elements ?? [] }
    var count: Int { looks.count }

    // MARK: Цвета

    private static let order = ["lt1", "dk1", "lt2", "dk2", "accent1", "accent2", "accent3", "accent4", "accent5", "accent6", "hlink", "folHlink"]
    private static let alias = ["bg1": "lt1", "tx1": "dk1", "bg2": "lt2", "tx2": "dk2"]
    private static let indexed: [String] = {
        let a = ["000000", "FFFFFF", "FF0000", "00FF00", "0000FF", "FFFF00", "FF00FF", "00FFFF"]
        return a + a + ["800000", "008000", "000080", "808000", "800080", "008080", "C0C0C0", "808080", "9999FF", "993366", "FFFFCC", "CCFFFF", "660066", "FF8080", "0066CC", "CCCCFF", "000080", "FF00FF", "FFFF00", "00FFFF", "800080", "800000", "008080", "0000FF",
            "00CCFF", "CCFFFF", "CCFFCC", "FFFF99", "99CCFF", "FF99CC", "CC99FF", "FFCC99", "3366FF", "33CCCC", "99CC00", "FFCC00", "FF9900", "FF6600", "666699", "969696", "003366", "339966", "003300", "333300", "993300", "993366", "333399", "333333"]
    }()
    func theme(_ n: String) -> RGBA { colors[Styles.alias[n] ?? n] ?? .black }
    func rgb(_ c: ColorSpec) -> RGBA {
        switch c {
        case .rgb(let h): return RGBA(hex: h) ?? .black
        case .theme(let n, let m, let o): let b = theme(n), k = b.hsl; return RGBA(h: k.h, s: k.s, l: k.l * Double(m) / 100 + Double(o) / 100, a: 1)
        }
    }
    static func tinted(_ b: RGBA, _ t: Double) -> RGBA { if t == 0 { return b }; let k = b.hsl; return RGBA(h: k.h, s: k.s, l: t < 0 ? k.l * (1 + t) : k.l * (1 - t) + t, a: 1) }
    /// Цвет из файла: точный, из темы или по номеру
    func color(_ n: XNode?) -> RGBA? {
        guard let n = n else { return nil }
        let t = n.dbl("tint") ?? 0
        if let i = n.int("theme"), i >= 0, i < Styles.order.count { return Styles.tinted(theme(Styles.order[i]), t) }
        if let h = n["rgb"] { return RGBA(hex: String(h.suffix(6))).map { Styles.tinted($0, t) } }
        if let i = n.int("indexed") { return i < Styles.indexed.count && i >= 0 ? RGBA(hex: Styles.indexed[i]) : nil }
        return nil
    }
    private func node(_ name: String, _ c: ColorSpec) -> XNode {
        switch c {
        case .rgb(let h): return XNode(name, [(k: "rgb", v: "FF" + h)])
        case .theme(let n, let m, let o):
            let x = XNode(name, [(k: "theme", v: String(Styles.order.firstIndex(of: Styles.alias[n] ?? n) ?? 1))]), t = o > 0 ? Double(o) / 100 : Double(m) / 100 - 1
            if abs(t) > 0.001 { x["tint"] = String(t) }
            return x
        }
    }

    // MARK: Чтение

    func look(_ i: Int) -> Look {
        guard i >= 0, i < looks.count else { return i == 0 || looks.isEmpty ? Look() : look(0) }
        if let l = looks[i] { return l }
        let l = xfs.indices.contains(i) ? read(xfs[i]) : Look()
        looks[i] = l
        return l
    }
    private func read(_ x: XNode) -> Look {
        var l = Look()
        func part(_ list: String, _ id: String) -> XNode? { guard let i = x.int(id), let e = tree.first(list)?.elements, e.indices.contains(i) else { return nil }; return e[i] }
        l.readFont(part("fonts", "fontId"), self)
        l.readFill(part("fills", "fillId"), self)
        l.readBorder(part("borders", "borderId"), self)
        let n = x.int("numFmtId") ?? 0
        l.code = codes[n] ?? NumFmt.builtin[n] ?? "General"
        if let a = x.first("alignment") {
            l.h = a["horizontal"] ?? "general"; l.v = a["vertical"] ?? "bottom"; l.wrap = a.flag("wrapText") == true; l.shrink = a.flag("shrinkToFit") == true
            l.indent = a.int("indent") ?? 0; l.turn = a.int("textRotation") ?? 0
        }
        l.locked = x.first("protection")?.flag("locked") ?? true
        l.check = x.descend("xfComplement") != nil
        return l
    }
    /// Дополнительный вид: условное форматирование, стили таблиц
    func dxf(_ i: Int) -> XNode? { let e = tree.first("dxfs")?.elements ?? []; return e.indices.contains(i) ? e[i] : nil }

    /// Номер такого вида среди дополнительных; если его нет — добавляется
    func addDxf(_ n: XNode) -> Int {
        let l = tree.first("dxfs") ?? tree.ensure("dxfs", before: ["tableStyles", "colors", "extLst"]), k = Styles.key(n)
        if let i = l.elements.firstIndex(where: { Styles.key($0) == k }) { return i }
        l.kids.append(n)
        l["count"] = String(l.elements.count)
        changed = true
        return l.elements.count - 1
    }

    // MARK: Правка

    private func list(_ name: String) -> XNode { tree.first(name) ?? tree.ensure(name, before: ["cellStyles", "dxfs", "tableStyles", "colors", "extLst"]) }
    /// Место такого же элемента в списке; если нет — добавляется
    private func place(_ name: String, _ n: XNode) -> Int {
        let l = list(name), k = Styles.key(n)
        if let i = l.elements.firstIndex(where: { Styles.key($0) == k }) { return i }
        l.kids.append(n)
        l["count"] = String(l.elements.count)
        return l.elements.count - 1
    }
    func formatID(_ c: String) -> Int { code(c) }
    func formatCode(_ i: Int) -> String? { codes[i] ?? NumFmt.builtin[i] }
    private func code(_ c: String) -> Int {
        if let i = NumFmt.builtin.first(where: { $0.value == c && $0.key < 50 && ![5, 6, 7, 8, 37, 38, 39, 40, 41, 42, 43, 44, 14, 22].contains($0.key) })?.key { return i }
        if c == "dd.mm.yyyy" { return 14 }
        if let i = codes.first(where: { $0.value == c })?.key { return i }
        let i = max(164, (codes.keys.max() ?? 163) + 1), l = tree.first("numFmts") ?? { let n = XNode("numFmts"); tree.insert(n, before: ["fonts", "fills", "borders", "cellStyleXfs", "cellXfs"]); return n }()
        l.kids.append(XNode("numFmt", [(k: "numFmtId", v: String(i)), (k: "formatCode", v: c)]))
        l["count"] = String(l.elements.count)
        codes[i] = c
        return i
    }
    private static let fontOrder = ["b", "i", "strike", "condense", "extend", "outline", "shadow", "u", "vertAlign", "sz", "color", "name", "family", "charset", "scheme"]
    /// Вид, получающийся из i после правки
    func change(_ i: Int, _ e: StyleEdit) -> Int {
        let base = xfs.indices.contains(i) ? i : 0, x = xfs[base].copy(), now = look(base)
        func font(_ f: (XNode) -> Void) {
            let all = list("fonts").elements, k = x.int("fontId") ?? 0, n = all.indices.contains(k) ? all[k].copy() : XNode("font")
            f(n)
            x["fontId"] = String(place("fonts", n)); x["applyFont"] = "1"
        }
        func put(_ n: XNode, _ k: String, _ v: XNode?) { n.set(v, k, Styles.fontOrder) }
        func align(_ f: (XNode) -> Void) {
            let a = x.first("alignment")?.copy() ?? XNode("alignment")
            f(a)
            x.remove("alignment")
            if !a.attrs.isEmpty { x.kids.insert(a, at: 0) }
            x["applyAlignment"] = "1"
        }
        switch e {
        case .font(let s): font { n in
            let n0 = s == "+major" ? major : (s == "+minor" ? minor : s)
            put(n, "name", XNode("name", [(k: "val", v: n0)])); put(n, "scheme", s.hasPrefix("+") ? XNode("scheme", [(k: "val", v: String(s.dropFirst()))]) : nil); n.remove("family"); n.remove("charset") }
        case .size(let v): font { put($0, "sz", XNode("sz", [(k: "val", v: String(format: "%g", v))])) }
        case .grow(let d):
            let l = [6.0, 7, 8, 9, 10, 11, 12, 14, 16, 18, 20, 22, 24, 26, 28, 36, 48, 72], v = now.size
            return change(i, .size(d > 0 ? l.first { $0 > v + 0.01 } ?? min(409, v + 10) : l.last { $0 < v - 0.01 } ?? max(1, v - 1)))
        case .bold(let on): font { put($0, "b", on ? XNode("b") : nil) }
        case .italic(let on): font { put($0, "i", on ? XNode("i") : nil) }
        case .strike(let on): font { put($0, "strike", on ? XNode("strike") : nil) }
        case .under(let u): font { put($0, "u", u.map { XNode("u", $0 == "single" ? [] : [(k: "val", v: $0)]) }) }
        case .vert(let v): font { put($0, "vertAlign", v.map { XNode("vertAlign", [(k: "val", v: $0)]) }) }
        case .color(let c): font { n in put(n, "color", c.map { node("color", $0) } ?? XNode("color", [(k: "theme", v: "1")])) }
        case .fill(let c):
            let n = c.map { XNode("fill", [], [XNode("patternFill", [(k: "patternType", v: "solid")], [node("fgColor", $0), XNode("bgColor", [(k: "indexed", v: "64")])])]) }
            x["fillId"] = n.map { String(place("fills", $0)) } ?? "0"; x["applyFill"] = "1"
        case .code(let c): x["numFmtId"] = String(code(c)); x["applyNumberFormat"] = "1"
        case .digits(let d): return change(i, .code(Styles.digits(now.code, d)))
        case .h(let h): align { $0["horizontal"] = h; if h == nil || h == "center" { $0["indent"] = nil } }
        case .v(let v): align { $0["vertical"] = v == "bottom" ? nil : v }
        case .wrap(let on): align { $0["wrapText"] = on ? "1" : nil }
        case .indent(let d): align { a in let n = max(0, now.indent + d); a["indent"] = n > 0 ? String(n) : nil; if n > 0, now.h == "general" || now.h == "center" { a["horizontal"] = "left" } }
        case .turn(let t): align { $0["textRotation"] = t == 0 ? nil : String(t) }
        case .lock(let on): x.remove("protection"); if !on { x.kids.append(XNode("protection", [(k: "locked", v: "0")])) }; x["applyProtection"] = "1"
        case .check(let on):
            x.first("extLst")?.kids.removeAll { $0["uri"] == "{C7286773-470A-42A8-94C5-96B5CB345126}" }
            if x.first("extLst")?.elements.isEmpty == true { x.remove("extLst") }
            if on { x.ensure("extLst").kids.append(XNode("ext", [(k: "uri", v: "{C7286773-470A-42A8-94C5-96B5CB345126}"), (k: "xmlns:xfpb", v: Book.bagNS)], [XNode("xfpb:xfComplement", [(k: "i", v: "0")])])) }
        case .edges(let l):
            let all = list("borders").elements, k = x.int("borderId") ?? 0, n = all.indices.contains(k) ? all[k].copy() : XNode("border", [], ["left", "right", "top", "bottom", "diagonal"].map { XNode($0) })
            for s in l {
                let v = s.line.map { p in XNode(s.side, [(k: "style", v: p.style)], [p.color.map { node("color", $0) } ?? XNode("color", [(k: "auto", v: "1")])]) } ?? XNode(s.side)
                n.set(v, s.side, ["start", "left", "end", "right", "top", "bottom", "diagonal", "vertical", "horizontal"])
            }
            x["borderId"] = String(place("borders", n)); x["applyBorder"] = "1"
        case .plain:
            // Убирается вид, но не формат числа: дата не должна превратиться в 46000
            let n = xfs[0].copy()
            n["numFmtId"] = x["numFmtId"]; n["applyNumberFormat"] = x["applyNumberFormat"]
            return add(n)
        }
        return add(x)
    }
    private func add(_ x: XNode) -> Int {
        let k = Styles.key(x)
        if let i = index[k] { return i }
        let l = list("cellXfs")
        l.kids.append(x)
        l["count"] = String(l.elements.count)
        looks.append(nil)
        index[k] = l.elements.count - 1
        changed = true
        return l.elements.count - 1
    }
    /// Вид из другой книги
    func bring(_ i: Int, _ from: Styles) -> Int {
        guard from !== self, from.xfs.indices.contains(i) else { return i }
        let l = from.look(i), x = from.xfs[i].copy()
        func copy(_ name: String, _ id: String) { let e = from.list(name).elements; if let k = x.int(id), e.indices.contains(k) { x[id] = String(place(name, e[k].copy())) } }
        copy("fonts", "fontId"); copy("fills", "fillId"); copy("borders", "borderId")
        x["numFmtId"] = String(code(l.code)); x["xfId"] = "0"
        return add(x)
    }
    private static func digits(_ c: String, _ d: Int) -> String {
        if c == "General" { return d > 0 ? "0.0" : "0" }
        // Знаки после запятой меняются во всех частях формата: и для отрицательных тоже
        return c.components(separatedBy: ";").map { s -> String in
            if let r = s.range(of: "\\.[0#?]+", options: .regularExpression) {
                let n = s.distance(from: r.lowerBound, to: r.upperBound) - 1
                if d > 0 { return n < 30 ? s.replacingCharacters(in: r, with: s[r] + "0") : s }
                return s.replacingCharacters(in: r, with: n > 1 ? String(s[r].dropLast()) : "")
            }
            if d > 0, let r = s.range(of: "[0#][0#,]*", options: .regularExpression) { return s.replacingCharacters(in: r, with: s[r] + ".0") }
            return s
        }.joined(separator: ";")
    }
}

extension XNode {
    /// Ставит элемент на место, положенное схемой: порядок задан списком
    func set(_ n: XNode?, _ local: String, _ order: [String]) {
        remove(local)
        guard let n = n else { return }
        let i = order.firstIndex(of: local) ?? order.count
        insert(n, before: Array(order.dropFirst(i + 1)))
    }
}

extension Look {
    mutating func readFont(_ n: XNode?, _ s: Styles) {
        guard let f = n else { return }
        func on(_ k: String) -> Bool? { f.first(k).map { $0.flag("val") ?? true } }
        if let x = f.first("scheme")?["val"], x != "none" { font = x == "major" ? s.major : s.minor } else if let x = f.first("name")?["val"] { font = x }
        if let x = f.first("sz")?.dbl("val") { size = x }
        if let x = on("b") { bold = x }
        if let x = on("i") { italic = x }
        if let x = on("strike") { strike = x }
        if let u = f.first("u") { let v = u["val"] ?? "single"; under = v == "none" ? nil : v }
        if let x = f.first("vertAlign")?["val"] { vert = x == "baseline" ? nil : x }
        if let c = f.first("color") { color = s.color(c) }
    }
    mutating func readFill(_ n: XNode?, _ s: Styles) {
        if let p = n?.first("patternFill") {
            let t = p["patternType"]
            if t == "none" { return }
            if t == nil || t == "solid" { if let c = s.color(p.first("fgColor")) ?? (t == nil ? s.color(p.first("bgColor")) : nil) { fill = c } } else {
                // Узоры показываются ровным тоном между двумя цветами
                let a = s.color(p.first("fgColor")) ?? .black, b = s.color(p.first("bgColor")) ?? .white, k = ["gray125": 0.125, "gray0625": 0.0625, "lightGray": 0.25, "mediumGray": 0.5, "darkGray": 0.75][t ?? ""] ?? 0.3
                fill = RGBA(r: b.r + (a.r - b.r) * k, g: b.g + (a.g - b.g) * k, b: b.b + (a.b - b.b) * k)
            }
        } else if let g = n?.first("gradientFill") { fill = s.color(g.elements.last?.first("color")) }
    }
    mutating func readBorder(_ n: XNode?, _ s: Styles) {
        func edge(_ a: String, _ b: String) -> Edge? { guard let e = n?.first(a) ?? n?.first(b), let t = e["style"], t != "none" else { return nil }; return Edge(style: t, color: s.color(e.first("color")) ?? .black) }
        if let e = edge("left", "start") { left = e }
        if let e = edge("right", "end") { right = e }
        if let e = edge("top", "top") { top = e }
        if let e = edge("bottom", "bottom") { bottom = e }
    }
}
