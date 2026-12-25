// Как выглядят буквы и абзацы: наследование Word. Умолчания документа → таблица → стиль абзаца → нумерация → стиль букв → своё.
import AppKit

struct Rim: Equatable { var width = 0.0, color = RGBA.black, kind = "single", space = 0.0
    init(_ n: XNode) {
        kind = n.val ?? "single"
        width = ["nil", "none"].contains(kind) ? 0 : max(0.25, (n.dbl("w:sz") ?? 4) / 8)
        color = RGBA(hex: n["w:color"]) ?? .black
        space = n.dbl("w:space") ?? 0
    }
}

struct RunLook {
    var font = "Times New Roman", size = 10.0, bold = false, italic = false, under: String?, underColor: RGBA?, strike = false, double = false
    var color: RGBA?, high: String?, shade: RGBA?, vert: String?, caps = false, small = false, spacing = 0.0, raise = 0.0, hidden = false

    static let marker: [String: String] = ["yellow": "FFFF00", "green": "00FF00", "cyan": "00FFFF", "magenta": "FF00FF", "blue": "0000FF", "red": "FF0000", "darkBlue": "000080", "darkCyan": "008080",
                                           "darkGreen": "008000", "darkMagenta": "800080", "darkRed": "800000", "darkYellow": "808000", "darkGray": "808080", "lightGray": "C0C0C0", "black": "000000", "white": "FFFFFF"]

    mutating func add(_ p: XNode?, _ b: Book) {
        guard let p = p else { return }
        for n in p.kids {
            switch n.local {
            case "rFonts":
                if let t = n["w:hAnsiTheme"] ?? n["w:asciiTheme"] { font = t.hasPrefix("major") ? b.major : b.minor }
                else if let f = n["w:hAnsi"] ?? n["w:ascii"] { font = f }
            case "sz": if let v = n.dbl("w:val") { size = v / 2 }
            case "b": bold = n.isOn
            case "i": italic = n.isOn
            case "u": under = n.val == "none" ? nil : (n.val ?? "single"); underColor = RGBA(hex: n["w:color"])
            case "strike": strike = n.isOn
            case "dstrike": double = n.isOn
            case "color": color = b.tone(n, "themeColor", "theme") ?? (n.val == "auto" ? nil : RGBA(hex: n.val))
            case "highlight": high = n.val == "none" ? nil : n.val
            case "shd": shade = b.tone(n, "themeFill", "themeFill") ?? (n["w:fill"] == "auto" ? nil : RGBA(hex: n["w:fill"]))
            case "vertAlign": vert = n.val == "baseline" ? nil : n.val
            case "caps": caps = n.isOn
            case "smallCaps": small = n.isOn
            case "spacing": spacing = n.tw("val") ?? 0
            case "position": raise = (n.dbl("w:val") ?? 0) / 2
            case "vanish": hidden = n.isOn
            default: break
            }
        }
    }
    var nsFont: NSFont { Fonts.font(font, vert == nil ? size : size * 0.65, bold: bold, italic: italic) }
    var line: Double { let f = Fonts.font(font, size, bold: bold, italic: italic); return Double(f.ascender - f.descender + f.leading) }

    func attributes(auto: NSColor) -> [NSAttributedString.Key: Any] {
        var a: [NSAttributedString.Key: Any] = [.font: nsFont, .foregroundColor: color?.ns ?? auto, .ligature: 0]
        if let u = under {
            var s: NSUnderlineStyle = u == "double" ? .double : (["thick", "wavyHeavy", "dashedHeavy"].contains(u) ? .thick : .single)
            if u.hasPrefix("dot") { s.insert(.patternDot) } else if u.hasPrefix("dash") { s.insert(.patternDash) }
            if u == "words" { s.insert(.byWord) }
            a[.underlineStyle] = s.rawValue
            if let c = underColor { a[.underlineColor] = c.ns }
        }
        if strike || double { a[.strikethroughStyle] = (double ? NSUnderlineStyle.double : .single).rawValue }
        if let h = high, let c = RGBA(hex: RunLook.marker[h]) { a[.backgroundColor] = c.ns } else if let s = shade { a[.backgroundColor] = s.ns }
        var up = raise
        if vert == "superscript" { up += size * 0.33 } else if vert == "subscript" { up -= size * 0.14 }
        if up != 0 { a[.baselineOffset] = up }
        if spacing != 0 { a[.kern] = spacing }
        if caps || small { a[.dxCaps] = true }
        if hidden { a[.dxHide] = true }
        return a
    }
}

struct ParaLook {
    var align = "left", left = 0.0, right = 0.0, first = 0.0, before = 0.0, after = 0.0, line = 240.0, rule = "auto"
    var autoBefore = false, autoAfter = false          // отступы «авто», как на веб-странице: соседние не складываются
    var keepLines = false, widow = true, solid = false, uncounted = false          // solid — без переносов; uncounted — строки не нумеруются
    var contextual = false, pageBreak = false, keepNext = false, shade: RGBA?, edges: [String: Rim] = [:], num: Int?, level = 0, style: String?, outline: Int?
    var tabs: [(pos: Double, kind: String, lead: String?)] = []

    mutating func add(_ p: XNode?) {
        guard let p = p else { return }
        for n in p.kids {
            switch n.local {
            case "jc": align = n.val ?? "left"
            case "ind":
                if let v = n.tw("left") ?? n.tw("start") { left = v }
                if let v = n.tw("right") ?? n.tw("end") { right = v }
                if let v = n.tw("hanging") { first = -v } else if let v = n.tw("firstLine") { first = v }
            case "spacing":
                if let v = n.tw("before") { before = v }
                if let v = n.tw("after") { after = v }
                if let a = n["w:beforeAutospacing"] { autoBefore = ["1", "true", "on"].contains(a) }
                if let a = n["w:afterAutospacing"] { autoAfter = ["1", "true", "on"].contains(a) }
                if autoBefore { before = 14 }
                if autoAfter { after = 14 }
                if let v = n.dbl("w:line") { line = v; rule = n["w:lineRule"] ?? "auto" }
            case "contextualSpacing": contextual = n.isOn
            case "pageBreakBefore": pageBreak = n.isOn
            case "keepNext": keepNext = n.isOn
            case "keepLines": keepLines = n.isOn
            case "widowControl": widow = n.isOn
            case "suppressAutoHyphens": solid = n.isOn
            case "suppressLineNumbers": uncounted = n.isOn
            case "outlineLvl": outline = n.int("w:val").flatMap { $0 < 9 ? $0 : nil }
            case "shd": shade = n["w:fill"] == "auto" ? nil : RGBA(hex: n["w:fill"])
            case "pBdr": edges = [:]; for e in n.elements { edges[e.local] = Rim(e) }
            case "numPr": if let i = n.first("numId")?.int("w:val") { num = i }; if let l = n.first("ilvl")?.int("w:val") { level = l }
            case "tabs":
                for t in n.all("tab") {
                    guard let v = t.tw("pos") else { continue }
                    tabs.removeAll { abs($0.pos - v) < 0.5 }
                    if t.val != "clear" { tabs.append((pos: v, kind: t.val ?? "left", lead: t["w:leader"].flatMap { $0 == "none" ? nil : $0 })) }
                }
                tabs.sort { $0.pos < $1.pos }
            default: break
            }
        }
    }
}

/// Знания о документе, общие для всех его частей: стили, нумерация, тема
final class Book {
    let pack: Pack
    var tall = 5000.0                  // выше этого рисунок на листе не показывается
    private(set) var major = "Arial", minor = "Arial"
    private var scheme: [String: RGBA] = [:]
    private(set) var styles: [String: XNode] = [:]
    private(set) var list: [XNode] = []                 // в порядке файла
    /// Стили для галереи: сначала обычный и заголовки
    var gallery: [(id: String, name: String)] {
        let order = ["normal", "title", "subtitle", "heading 1", "heading 2", "heading 3", "heading 4", "heading 5", "heading 6", "quote", "list paragraph"]
        let l = list.filter { ($0["w:type"] ?? "paragraph") == "paragraph" && ($0.first("qFormat") != nil || $0["w:styleId"] == normal) && $0.first("hidden") == nil }
        func rank(_ x: XNode) -> Int { order.firstIndex(of: (x.first("name")?.val ?? "").lowercased()) ?? 100 }
        return l.enumerated().sorted { (rank($0.element), $0.offset) < (rank($1.element), $1.offset) }.compactMap { x in x.element["w:styleId"].map { (id: $0, name: Book.title(x.element.first("name")?.val ?? $0)) } }
    }
    static func title(_ n: String) -> String {
        let l = n.lowercased()
        if l.hasPrefix("heading "), let k = Int(l.dropFirst(8)) { return Tf("Заголовок %@", String(k)) }
        let m = ["normal": "Обычный", "title": "Название", "subtitle": "Подзаголовок", "quote": "Цитата", "intense quote": "Выделенная цитата", "list paragraph": "Абзац списка", "no spacing": "Без интервала", "caption": "Подпись", "header": "Верхний колонтитул", "footer": "Нижний колонтитул"]
        return m[l].map { T($0) } ?? n
    }
    private var plain: [String: String] = [:]           // вид стиля → стиль по умолчанию
    private var runDefault: XNode?, paraDefault: XNode?
    private var nums: [Int: XNode] = [:], abstracts: [Int: XNode] = [:]
    private(set) var tabStep = 36.0, hyphens = false        // шаг табуляции; слова переносятся сами
    var review = ReviewMode.all                         // как показывать исправления
    private(set) var paper: RGBA?                       // цвет страницы

    init(_ p: Pack) { pack = p; load() }

    var stylePart: String { pack.related(pack.main, "styles") ?? "word/styles.xml" }
    var numberPart: String { pack.related(pack.main, "numbering") ?? "word/numbering.xml" }

    func load() {
        let t = pack.related(pack.main, "theme").flatMap { pack.tree($0) }?.first("themeElements")
        major = t?.at("fontScheme/majorFont/latin")?["typeface"] ?? "Arial"; minor = t?.at("fontScheme/minorFont/latin")?["typeface"] ?? "Arial"
        for c in t?.first("clrScheme")?.elements ?? [] { if let e = c.elements.first { scheme[c.local] = RGBA(hex: e.local == "sysClr" ? e["lastClr"] : e["val"]) ?? .black } }
        // Замены шрифтов, записанные в документе: сначала названная прямо, затем подходящая по виду
        var swaps: [String: [String]] = [:]
        for f in pack.related(pack.main, "fontTable").flatMap({ pack.tree($0) })?.all("font") ?? [] {
            guard let n = f["w:name"] else { continue }
            let named = (f.first("altName")?.val ?? "").components(separatedBy: CharacterSet(charactersIn: ",;")).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
            let kind = ["roman": "Times New Roman", "modern": "Courier New", "swiss": "Arial"][f.first("family")?.val ?? ""]
            let l = named + (kind.map { [$0] } ?? [])
            if !l.isEmpty { swaps[n] = l }
        }
        Fonts.advise(swaps)
        let s = pack.tree(stylePart)
        styles = [:]; plain = [:]; list = s?.all("style") ?? []
        for x in list { if let i = x["w:styleId"] { styles[i] = x; if x["w:default"] == "1" || x["w:default"] == "true" { plain[x["w:type"] ?? "paragraph"] = i } } }
        runDefault = s?.at("docDefaults/rPrDefault/rPr"); paraDefault = s?.at("docDefaults/pPrDefault/pPr")
        nums = [:]; abstracts = [:]
        for x in pack.tree(numberPart)?.elements ?? [] {
            if x.local == "num", let i = x.int("w:numId") { nums[i] = x } else if x.local == "abstractNum", let i = x.int("w:abstractNumId") { abstracts[i] = x }
        }
        tabStep = pack.related(pack.main, "settings").flatMap { pack.tree($0) }?.first("defaultTabStop")?.tw("val") ?? 36
        if tabStep < 1 { tabStep = 36 }
        hyphens = pack.related(pack.main, "settings").flatMap { pack.tree($0) }?.first("autoHyphenation")?.isOn == true
        // Цвет страницы Word показывает, только если это включено в настройках документа
        let shown = pack.related(pack.main, "settings").flatMap { pack.tree($0) }?.first("displayBackgroundShape")?.isOn == true
        paper = shown ? pack.tree(pack.main)?.first("background").flatMap { tone($0, "themeColor", "theme") ?? RGBA(hex: $0["w:color"]) } : nil
    }

    func themeColor(_ n: String) -> RGBA {
        let m = ["dark1": "dk1", "text1": "dk1", "tx1": "dk1", "light1": "lt1", "background1": "lt1", "bg1": "lt1", "dark2": "dk2", "text2": "dk2", "tx2": "dk2", "light2": "lt2", "background2": "lt2", "bg2": "lt2", "hyperlink": "hlink", "followedHyperlink": "folHlink"]
        return scheme[m[n] ?? n] ?? .black
    }
    func rgb(_ c: ColorSpec) -> RGBA {
        switch c {
        case .rgb(let h): return RGBA(hex: h) ?? .black
        case .theme(let n, let m, let o): let b = themeColor(n); if m == 100, o == 0 { return b }; let h = b.hsl; return RGBA(h: h.h, s: h.s, l: h.l * Double(m) / 100 + Double(o) / 100, a: 1)
        }
    }

    // MARK: Стили

    var normal: String { plain["paragraph"] ?? "Normal" }
    /// От самого общего предка к самому стилю
    func chain(_ id: String?) -> [XNode] {
        var out: [XNode] = [], i = id, seen = Set<String>()
        while let k = i, let s = styles[k], seen.insert(k).inserted { out.insert(s, at: 0); i = s.first("basedOn")?.val }
        return out
    }
    func styleID(_ pPr: XNode?) -> String { pPr?.first("pStyle")?.val.flatMap { styles[$0] != nil ? $0 : nil } ?? normal }

    func para(_ pPr: XNode?, _ cell: CellLook? = nil) -> ParaLook {
        var l = ParaLook()
        l.add(paraDefault)
        for p in cell?.paras ?? [] { l.add(p) }
        let id = styleID(pPr), own = pPr?.first("numPr")
        for s in chain(id) {
            let p = s.first("pPr")
            if own == nil, let n = p?.first("numPr") { var t = ParaLook(); t.add(p); l.add(level(n.first("numId")?.int("w:val") ?? 0, t.level)?.first("pPr")) }
            l.add(p)
        }
        if let n = own { l.add(level(n.first("numId")?.int("w:val") ?? l.num ?? 0, n.first("ilvl")?.int("w:val") ?? 0)?.first("pPr")) }
        l.add(pPr)
        if own != nil, own?.first("ilvl") == nil { l.level = 0 }
        if l.num == 0 { l.num = nil }
        l.style = id
        return l
    }
    /// Вид букв абзаца до собственных правок каждого куска
    func base(_ pPr: XNode?, _ cell: CellLook? = nil) -> RunLook {
        var r = RunLook()
        r.add(runDefault, self)
        for p in cell?.runs ?? [] { r.add(p, self) }
        for s in chain(styleID(pPr)) { r.add(s.first("rPr"), self) }
        return r
    }
    func run(_ rPr: XNode?, _ base: RunLook) -> RunLook {
        var r = base
        if let s = rPr?.first("rStyle")?.val { for x in chain(s) { r.add(x.first("rPr"), self) } }
        r.add(rPr, self)
        return r
    }

    // MARK: Нумерация

    func abstract(_ num: Int) -> Int? { nums[num]?.first("abstractNumId")?.int("w:val") }
    func level(_ num: Int, _ i: Int) -> XNode? {
        guard let n = nums[num] else { return nil }
        if let o = n.all("lvlOverride").first(where: { $0.int("w:ilvl") == i })?.first("lvl") { return o }
        guard var a = abstract(num).flatMap({ abstracts[$0] }) else { return nil }
        // Нумерация может отсылать к стилю списка
        if a.first("lvl") == nil, let s = a.first("numStyleLink")?.val, let k = styles[s]?.at("pPr/numPr/numId")?.int("w:val"), let b = abstract(k).flatMap({ abstracts[$0] }) { a = b }
        return a.all("lvl").first { $0.int("w:ilvl") == i }
    }
    func start(_ num: Int, _ i: Int) -> Int { nums[num]?.all("lvlOverride").first { $0.int("w:ilvl") == i }?.first("startOverride")?.int("w:val") ?? level(num, i)?.first("start")?.int("w:val") ?? 1 }
    func restarts(_ num: Int) -> Bool { nums[num]?.all("lvlOverride").contains { $0.first("startOverride") != nil } ?? false }

    /// Список с такими уровнями: берётся уже созданный программой или добавляется новый. fresh — начать счёт заново
    func addList(_ marks: [(fmt: String, text: String, font: String?)], fresh: Bool, from: [Int] = [1]) -> Int {
        let part = numberPart
        if !pack.exists(part) {
            pack.put(part, Root.w("numbering"), type: Pack.ct + "numbering+xml")
            pack.addRel(pack.main, kind: "numbering", target: part)
        }
        let name = "Doc" + marks.map { $0.fmt + $0.text }.joined(separator: "|").utf8.reduce(UInt32(2166136261)) { ($0 ^ UInt32($1)) &* 16777619 }.description
        var a = abstracts.first { $0.value.first("name")?.val == name }?.key
        let num = (nums.keys.max() ?? 0) + 1
        if let k = a, !fresh, let n = nums.filter({ $0.value.first("abstractNumId")?.int("w:val") == k }).keys.min() { return n }
        pack.edit(part) { t in
            if a == nil {
                let k = (abstracts.keys.max() ?? -1) + 1
                a = k
                let n = W("abstractNum", nil, [("abstractNumId", String(k))], [W("multiLevelType", "hybridMultilevel"), W("name", name)])
                for i in 0..<9 {
                    let m = marks[i % marks.count], left = 720 + i * 360 * (m.text.count > 3 ? 2 : 1), hang = m.text.count > 3 ? 432 + i * 144 : 360
                    let l = W("lvl", nil, [("ilvl", String(i))], [W("start", "1"), W("numFmt", m.fmt), W("lvlText", m.text), W("lvlJc", "left"), W("pPr", nil, [], [W("ind", nil, [("left", String(left)), ("hanging", String(hang))])])])
                    if let f = m.font { l.kids.append(W("rPr", nil, [], [W("rFonts", nil, [("ascii", f), ("hAnsi", f), ("hint", "default")])])) }
                    n.kids.append(l)
                }
                t.insert(n, before: ["num", "numIdMacAtCleanup"])
            }
            let n = W("num", nil, [("numId", String(num))], [W("abstractNumId", String(a ?? 0))])
            if fresh { for (i, v) in from.enumerated() { n.kids.append(W("lvlOverride", nil, [("ilvl", String(i))], [W("startOverride", String(v))])) } }
            t.insert(n, before: ["numIdMacAtCleanup"])
        }
        load()
        return num
    }

    static func number(_ n: Int, _ f: String) -> String {
        func letters(_ a: [Character]) -> String { n < 1 ? "" : String(repeating: String(a[(n - 1) % a.count]), count: (n - 1) / a.count + 1) }
        switch f {
        case "none": return ""
        case "decimalZero": return n < 10 ? "0\(n)" : String(n)
        case "lowerLetter": return letters(Array("abcdefghijklmnopqrstuvwxyz"))
        case "upperLetter": return letters(Array("ABCDEFGHIJKLMNOPQRSTUVWXYZ"))
        case "russianLower": return letters(Array("абвгдежзиклмнопрстуфхцчшщэюя"))
        case "russianUpper": return letters(Array("АБВГДЕЖЗИКЛМНОПРСТУФХЦЧШЩЭЮЯ"))
        case "lowerRoman", "upperRoman":
            var s = "", k = max(0, n)
            for (v, r) in [(1000, "m"), (900, "cm"), (500, "d"), (400, "cd"), (100, "c"), (90, "xc"), (50, "l"), (40, "xl"), (10, "x"), (9, "ix"), (5, "v"), (4, "iv"), (1, "i")] { while k >= v { s += r; k -= v } }
            return f == "upperRoman" ? s.uppercased() : s
        default: return String(n)
        }
    }
    /// Значки из шрифтов Symbol и Wingdings записаны служебными кодами; на Mac их показывают обычные знаки
    static func symbol(_ s: String, _ font: String?) -> String {
        let sy: [UInt32: String] = [0xB7: "•", 0x2D: "–", 0xD8: "¬", 0xDE: "⇒", 0xAE: "→", 0xB0: "°", 0xB3: "≥", 0xA3: "≤", 0xB9: "≠", 0xB1: "±", 0xB4: "×"]
        let wi: [UInt32: String] = [0xA7: "▪", 0x6E: "■", 0x6C: "●", 0xD8: "➢", 0xFC: "✓", 0xFB: "✗", 0xE0: "→", 0xF0: "⇨", 0x76: "❖", 0x71: "❑", 0xA8: "◻", 0x9F: "•", 0xFE: "☑", 0x6F: "□", 0x4A: "☺", 0xDF: "←", 0xE8: "➔", 0x46: "☞"]
        let f = (font ?? "").lowercased()
        return s.unicodeScalars.map { u in
            let c = u.value >= 0xF000 && u.value <= 0xF0FF ? u.value - 0xF000 : u.value
            if f.hasPrefix("wingdings") { return wi[c] ?? "•" }
            if f == "symbol" || u.value >= 0xF000 && u.value <= 0xF0FF { return sy[c] ?? (f == "symbol" && c < 0x80 ? String(UnicodeScalar(c) ?? " ") : "•") }
            return String(u)
        }.joined()
    }
}
