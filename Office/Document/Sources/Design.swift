// «Конструктор»: общий вид документа. Меняются тема и стили — то же, что меняет Word, поэтому вид сохраняется и там.
import AppKit

/// Вид одного стиля
struct Trait {
    var size = 11.0, bold = false, italic = false, caps = false, small = false, track = 0.0
    var ink: ColorSpec?, fill: ColorSpec?, rims: [String] = [], rim: ColorSpec = .theme("accent1", mod: 100, off: 0), thick = 1.0, gap = 4.0
    var align = "left", before = 0.0, after = 0.0
}

/// Набор: название, подзаголовок и четыре уровня заголовков, при желании — и обычный текст
struct DesignSet: Identifiable {
    struct Body { var size: Double?, align = "left", first = 0.0, after = 6.0, line = 1.1 }
    let id: String, name: String, title: Trait, sub: Trait, heads: [Trait], body: Body

    private static func tone(_ n: String, _ m: Int = 100, _ o: Int = 0) -> ColorSpec { .theme(n, mod: m, off: o) }
    private static let a1 = tone("accent1"), a1dark = tone("accent1", 75), a1pale = tone("accent1", 20, 80), a2 = tone("accent2"), a2dark = tone("accent2", 75), a2pale = tone("accent2", 20, 80), ink = tone("tx1"), navy = tone("tx2"), white = tone("bg1"), gray = tone("tx1", 65, 35), light = tone("tx1", 50, 50)

    static let all: [DesignSet] = [
        DesignSet(id: "classic", name: "Классика", title: Trait(size: 26, ink: navy, after: 6), sub: Trait(size: 13, ink: gray, after: 12),
                  heads: [Trait(size: 16, bold: true, ink: a1dark, before: 18, after: 6), Trait(size: 13, bold: true, ink: a1, before: 14, after: 4), Trait(size: 11.5, bold: true, ink: a1dark, before: 11, after: 3), Trait(size: 11, italic: true, ink: a1dark, before: 9, after: 2)], body: Body()),
        DesignSet(id: "business", name: "Деловой", title: Trait(size: 24, bold: true, ink: navy, rims: ["bottom"], rim: a1, thick: 2.25, gap: 6, after: 12), sub: Trait(size: 12, ink: gray, after: 12),
                  heads: [Trait(size: 15, bold: true, ink: navy, rims: ["bottom"], rim: tone("accent1", 60, 40), thick: 0.75, gap: 3, before: 18, after: 8), Trait(size: 12.5, bold: true, ink: a1dark, before: 13, after: 4), Trait(size: 11, bold: true, ink: navy, before: 10, after: 3), Trait(size: 11, ink: a1dark, before: 8, after: 2)], body: Body()),
        DesignSet(id: "bars", name: "Полосы", title: Trait(size: 26, bold: true, caps: true, track: 0.5, ink: a1, after: 10), sub: Trait(size: 12, caps: true, track: 0.5, ink: gray, after: 14),
                  heads: [Trait(size: 13, bold: true, caps: true, track: 0.5, ink: white, fill: a1, rims: ["top", "left", "bottom", "right"], rim: a1, thick: 3, gap: 1, before: 16, after: 8), Trait(size: 11.5, bold: true, caps: true, track: 0.4, ink: a1dark, fill: a1pale, rims: ["top", "left", "bottom", "right"], rim: a1pale, thick: 3, gap: 1, before: 12, after: 6), Trait(size: 11, bold: true, caps: true, ink: a1dark, rims: ["top"], rim: a1, thick: 0.75, gap: 2, before: 12, after: 3), Trait(size: 11, caps: true, ink: a1dark, before: 9, after: 2)], body: Body()),
        DesignSet(id: "plate", name: "Плашка", title: Trait(size: 24, bold: true, ink: white, fill: a2, rims: ["top", "left", "bottom", "right"], rim: a2, thick: 6, gap: 3, align: "center", after: 14), sub: Trait(size: 12, italic: true, ink: a2dark, align: "center", after: 14),
                  heads: [Trait(size: 14, bold: true, ink: a2dark, fill: a2pale, rims: ["top", "left", "bottom", "right"], rim: tone("accent2", 60, 40), thick: 0.75, gap: 3, before: 16, after: 8), Trait(size: 12.5, bold: true, ink: a2dark, rims: ["bottom"], rim: a2, thick: 0.75, gap: 2, before: 12, after: 5), Trait(size: 11, bold: true, italic: true, ink: a2dark, before: 10, after: 3), Trait(size: 11, italic: true, ink: a2dark, before: 8, after: 2)], body: Body()),
        DesignSet(id: "lines", name: "Линии", title: Trait(size: 22, caps: true, track: 2, ink: a2dark, rims: ["top", "bottom"], rim: a2, thick: 0.75, gap: 9, align: "center", before: 8, after: 16), sub: Trait(size: 11, caps: true, track: 1, ink: gray, align: "center", after: 16),
                  heads: [Trait(size: 13, caps: true, track: 1.2, ink: a2dark, rims: ["bottom"], rim: a2, thick: 1.5, gap: 4, align: "center", before: 18, after: 9), Trait(size: 11.5, caps: true, track: 0.8, ink: a2dark, align: "center", before: 13, after: 5), Trait(size: 11, small: true, track: 0.4, ink: a2dark, align: "center", before: 10, after: 3), Trait(size: 11, italic: true, ink: a2dark, align: "center", before: 8, after: 2)], body: Body()),
        DesignSet(id: "mark", name: "Метка", title: Trait(size: 28, bold: true, ink: ink, after: 8), sub: Trait(size: 13, ink: a1, after: 14),
                  heads: [Trait(size: 16, bold: true, ink: ink, rims: ["left"], rim: a1, thick: 4.5, gap: 8, before: 18, after: 7), Trait(size: 13, bold: true, ink: gray, rims: ["left"], rim: a2, thick: 3, gap: 8, before: 13, after: 5), Trait(size: 11, bold: true, ink: a1dark, before: 10, after: 3), Trait(size: 11, ink: a1dark, before: 8, after: 2)], body: Body()),
        DesignSet(id: "magazine", name: "Журнал", title: Trait(size: 40, ink: a1dark, after: 4), sub: Trait(size: 15, italic: true, ink: gray, after: 18),
                  heads: [Trait(size: 21, ink: a1dark, before: 22, after: 6), Trait(size: 14, italic: true, ink: a2dark, before: 14, after: 4), Trait(size: 12, bold: true, ink: ink, before: 10, after: 3), Trait(size: 11, bold: true, ink: gray, before: 8, after: 2)], body: Body(after: 8, line: 1.2)),
        DesignSet(id: "minimal", name: "Минимум", title: Trait(size: 20, bold: true, ink: ink, after: 4), sub: Trait(size: 11, ink: light, after: 12),
                  heads: [Trait(size: 13, bold: true, ink: ink, before: 16, after: 4), Trait(size: 11.5, bold: true, ink: ink, before: 12, after: 3), Trait(size: 11, bold: true, ink: gray, before: 9, after: 2), Trait(size: 11, italic: true, ink: gray, before: 8, after: 2)], body: Body()),
        DesignSet(id: "air", name: "Воздух", title: Trait(size: 32, track: 1, ink: light, after: 14), sub: Trait(size: 13, track: 0.6, ink: a1, after: 22),
                  heads: [Trait(size: 18, track: 0.5, ink: a1, before: 26, after: 10), Trait(size: 14, track: 0.3, ink: gray, before: 18, after: 7), Trait(size: 11.5, track: 0.3, ink: a1, before: 13, after: 4), Trait(size: 11, ink: light, before: 10, after: 3)], body: Body(after: 10, line: 1.35)),
        DesignSet(id: "book", name: "Книга", title: Trait(size: 26, small: true, track: 1, ink: ink, align: "center", before: 12, after: 10), sub: Trait(size: 13, italic: true, ink: gray, align: "center", after: 24),
                  heads: [Trait(size: 17, small: true, track: 0.6, ink: ink, align: "center", before: 26, after: 12), Trait(size: 13, italic: true, ink: ink, align: "center", before: 16, after: 6), Trait(size: 11.5, small: true, ink: ink, before: 11, after: 3), Trait(size: 11, italic: true, ink: ink, before: 9, after: 2)], body: Body(align: "both", first: 21, after: 0, line: 1.2)),
        DesignSet(id: "bold", name: "Крупный", title: Trait(size: 36, bold: true, ink: ink, rims: ["bottom"], rim: ink, thick: 4.5, gap: 6, after: 14), sub: Trait(size: 15, bold: true, ink: a2, after: 16),
                  heads: [Trait(size: 20, bold: true, ink: ink, before: 22, after: 7), Trait(size: 14, bold: true, ink: a2, before: 14, after: 5), Trait(size: 12, bold: true, caps: true, track: 0.4, ink: gray, before: 11, after: 3), Trait(size: 11, bold: true, ink: gray, before: 9, after: 2)], body: Body(after: 8, line: 1.15)),
        DesignSet(id: "official", name: "Официальный", title: Trait(size: 14, bold: true, caps: true, ink: ink, align: "center", before: 12, after: 12), sub: Trait(size: 14, ink: ink, align: "center", after: 12),
                  heads: [Trait(size: 14, bold: true, ink: ink, align: "center", before: 14, after: 10), Trait(size: 14, bold: true, ink: ink, before: 12, after: 8), Trait(size: 14, bold: true, italic: true, ink: ink, before: 10, after: 6), Trait(size: 14, italic: true, ink: ink, before: 8, after: 4)], body: Body(size: 14, align: "both", first: 35.45, after: 0, line: 1.5))]
    static let byID = Dictionary(uniqueKeysWithValues: all.map { ($0.id, $0) })
}

enum Looks {
    static let slots = ["dk1", "lt1", "dk2", "lt2", "accent1", "accent2", "accent3", "accent4", "accent5", "accent6", "hlink", "folHlink"]
    static let palettes: [(name: String, colors: [String])] = [
        ("Обычная", ["000000", "FFFFFF", "1F3A5F", "E9EEF5", "2F6FD0", "E07A2C", "7A8794", "E3B505", "2A9D8F", "5DA34B", "0563C1", "7B4FA3"]),
        ("Спокойная", ["000000", "FFFFFF", "22384F", "EEF1F4", "2F6DB5", "D9653B", "3E9C7A", "E0A82E", "7A5BA6", "4AA3B8", "1F5FBF", "7A5BA6"]),
        ("Морская", ["0B1F2A", "FFFFFF", "0F4C5C", "E8F3F3", "14808C", "F2A541", "5FAD8E", "E4572E", "356AA0", "8AC6D0", "0F6E8C", "6A5D8C"]),
        ("Лесная", ["1B2A1F", "FFFFFF", "2F4B36", "F2F4EA", "4B7F52", "C98B2B", "8FAE5D", "A5502F", "5B7C99", "C9B458", "2E6E4E", "7A6652"]),
        ("Закат", ["2B1B2E", "FFFFFF", "5B2A4B", "FBF1EC", "C8436B", "F08A4B", "7B4B94", "F3C04B", "4D7EA8", "E07A7A", "A8325A", "6D4C7D"]),
        ("Вишня", ["241516", "FFFFFF", "5A1A24", "F8EFEF", "9E2A3C", "C97B3D", "6B7A8F", "D9A441", "7C4D79", "5E8C6A", "8C2333", "6D4C7D"]),
        ("Лаванда", ["1E1B2E", "FFFFFF", "3C3466", "F1EFF8", "6C5BB5", "D06A9B", "4F9DA6", "E0B04C", "8A7FD0", "7FA65A", "5546A0", "8A5B93"]),
        ("Кофейная", ["2A211B", "FFFFFF", "4E3B2E", "F6F1EA", "8A5A3C", "4F7C82", "B98B4E", "A3483B", "7D8A5B", "9C8B7A", "7A4A2E", "6B5B73"]),
        ("Графит", ["1A1A1A", "FFFFFF", "3A3F44", "F0F0F0", "50575E", "2C7BE5", "8A9299", "E0A100", "5C9E6E", "B5483A", "2C6BC2", "6B5B95"]),
        ("Чёрно-белая", ["000000", "FFFFFF", "000000", "F2F2F2", "262626", "595959", "7F7F7F", "404040", "A6A6A6", "0D0D0D", "000000", "404040"])]
    static let fonts: [(String, String)] = [("Arial", "Arial"), ("Times New Roman", "Times New Roman"), ("Arial", "Times New Roman"), ("Georgia", "Georgia"), ("Georgia", "Arial"), ("Calibri", "Calibri"), ("Cambria", "Calibri"), ("Verdana", "Verdana"), ("Trebuchet MS", "Trebuchet MS"), ("Trebuchet MS", "Georgia")]
    static let gaps: [(name: String, after: Double, line: Double)] = [("Без интервала", 0, 1), ("Плотно", 4, 1), ("Обычно", 6, 1.1), ("Свободно", 8, 1.25), ("Просторно", 12, 1.4), ("Полуторный", 0, 1.5), ("Двойной", 0, 2)]
    /// Готовая тема: набор, цвета и шрифты, подобранные друг к другу
    static let themes: [(name: String, set: String, palette: Int, major: String, minor: String)] = [
        ("Обычная", "classic", 0, "Arial", "Arial"), ("Отчёт", "business", 1, "Arial", "Arial"), ("Инструкция", "bars", 2, "Trebuchet MS", "Arial"), ("Проект", "mark", 8, "Verdana", "Verdana"),
        ("Журнал", "magazine", 5, "Georgia", "Georgia"), ("Приглашение", "lines", 7, "Georgia", "Georgia"), ("Открытка", "plate", 4, "Trebuchet MS", "Trebuchet MS"), ("Лёгкая", "air", 6, "Arial", "Arial"),
        ("Книга", "book", 9, "Times New Roman", "Times New Roman"), ("Плакат", "bold", 3, "Arial", "Arial"), ("Записка", "minimal", 9, "Arial", "Arial"), ("Приказ", "official", 9, "Times New Roman", "Times New Roman")]
}

extension Book {
    /// Имя цвета темы, под которым он лежит в файле
    static func slot(_ n: String) -> String {
        ["dark1": "dk1", "text1": "dk1", "tx1": "dk1", "light1": "lt1", "background1": "lt1", "bg1": "lt1", "dark2": "dk2", "text2": "dk2", "tx2": "dk2", "light2": "lt2", "background2": "lt2", "bg2": "lt2", "hyperlink": "hlink", "followedHyperlink": "folHlink"][n] ?? n
    }
    /// Цвет, записанный ссылкой на тему. Оттенок хранится отдельно: светлее — tint, темнее — shade
    func tone(_ n: XNode, _ key: String, _ prefix: String) -> RGBA? {
        guard let k = n["w:" + key], k != "none" else { return nil }
        return Book.shift(themeColor(k), n["w:" + prefix + "Tint"], n["w:" + prefix + "Shade"])
    }
    static func shift(_ c: RGBA, _ tint: String?, _ shade: String?) -> RGBA {
        let h = c.hsl
        if let t = tint.flatMap({ Int($0, radix: 16) }) { let k = Double(t) / 255; return RGBA(h: h.h, s: h.s, l: h.l * k + 1 - k, a: 1) }
        if let t = shade.flatMap({ Int($0, radix: 16) }) { return RGBA(h: h.h, s: h.s, l: h.l * Double(t) / 255, a: 1) }
        return c
    }
    func named(_ n: String) -> XNode? { list.first { ($0["w:type"] ?? "paragraph") == "paragraph" && ($0.first("name")?.val ?? "").lowercased() == n } }
}

// MARK: - Правка темы и стилей

private let styleTail = ["rPr", "tblPr", "trPr", "tcPr", "tblStylePr"]

extension Editor {
    /// Замена нескольких частей файла одним шагом отмены
    func swapParts(_ l: [(part: String, tree: XNode)], _ name: String) {
        var was: [(part: String, tree: XNode)] = []
        for x in l { if let t = book.pack.tree(x.part) { was.append((part: x.part, tree: t)) }; book.pack.put(x.part, x.tree) }
        book.load()
        outside(name) { e in e.closeHead(); e.swapParts(was, name) }
        DCell.epoch += 1
        refreshFonts()
        relayout()
        pages.headsChanged()
        restyled()
    }
    private func begin(_ f: () -> Void) { closeHead(); unpick(); goHome(); f() }

    /// Часть с темой. В старых файлах её может не быть — тогда берётся своя
    private func themePart() -> String? {
        if let p = book.pack.related(book.pack.main, "theme"), book.pack.tree(p) != nil { return p }
        guard let d = Res.data("blank", "docx"), let b = try? Pack(data: d), let from = b.related(b.main, "theme"), let t = b.tree(from) else { return nil }
        let p = "word/theme/theme1.xml"
        book.pack.put(p, t.copy(), type: "application/vnd.openxmlformats-officedocument.theme+xml")
        book.pack.addRel(book.pack.main, kind: "theme", target: p)
        return p
    }
    private func stylesCopy() -> XNode { book.pack.tree(book.stylePart)?.copy() ?? Root.w("styles") }

    // MARK: Цвета

    private func painted(_ theme: XNode, _ i: Int) {
        guard let cs = theme.at("themeElements/clrScheme") else { return }
        cs["name"] = Looks.palettes[i].name
        cs.kids = zip(Looks.slots, Looks.palettes[i].colors).map { XNode("a:" + $0.0, [], [XNode("a:srgbClr", [(k: "val", v: $0.1)])]) } + cs.kids.filter { $0.local == "extLst" }
    }
    /// Рядом со ссылкой на тему в стилях записан и сам цвет: его читают программы, которые тему не понимают
    private func recolor(_ t: XNode, _ colors: [String: RGBA]) {
        let sets = [("color", "themeColor", "theme"), ("fill", "themeFill", "themeFill")]
        t.walk { n in
            for (key, link, prefix) in sets {
                guard let k = n["w:" + link], let c = colors[Book.slot(k)] else { continue }
                n["w:" + (n.local == "color" ? "val" : key)] = Book.shift(c, n["w:" + prefix + "Tint"], n["w:" + prefix + "Shade"]).hex
            }
        }
    }
    private func colors(_ i: Int) -> [String: RGBA] { Dictionary(zip(Looks.slots, Looks.palettes[i].colors.map { RGBA(hex: $0) ?? .black }), uniquingKeysWith: { a, _ in a }) }
    var palette: Int? { Looks.palettes.firstIndex { p in zip(Looks.slots, p.colors).allSatisfy { book.themeColor($0.0).hex == $0.1 } } }
    func setPalette(_ i: Int) {
        begin {
            guard let p = themePart(), let t = book.pack.tree(p)?.copy() else { return }
            painted(t, i)
            let s = stylesCopy()
            recolor(s, colors(i))
            swapParts([(part: p, tree: t), (part: book.stylePart, tree: s)], "Цвета")
        }
    }

    // MARK: Шрифты

    private func lettered(_ theme: XNode, _ s: XNode, _ major: String, _ minor: String) {
        guard let fs = theme.at("themeElements/fontScheme") else { return }
        for (k, v) in [("majorFont", major), ("minorFont", minor)] {
            fs.at(k + "/latin")?.attrs = [(k: "typeface", v: v)]
            if let c = fs.at(k + "/cs"), !(c["typeface"] ?? "").isEmpty { c["typeface"] = v }
        }
        defaults(s, "rPr").set(face("minor"), "rFonts", Order.run)
        for x in s.all("style") where (x["w:type"] ?? "paragraph") == "paragraph" {
            let n = (x.first("name")?.val ?? "").lowercased()
            if n == "normal" { x.first("rPr")?.remove("rFonts") }
            if n == "title" || n.hasPrefix("heading ") { inner(x, "rPr").set(face("major"), "rFonts", Order.run) }
        }
    }
    private func face(_ k: String) -> XNode { W("rFonts", nil, [("asciiTheme", k + "HAnsi"), ("hAnsiTheme", k + "HAnsi"), ("cstheme", k + "Bidi")]) }
    func setFonts(_ major: String, _ minor: String) {
        begin {
            guard let p = themePart(), let t = book.pack.tree(p)?.copy() else { return }
            let s = stylesCopy()
            lettered(t, s, major, minor)
            swapParts([(part: p, tree: t), (part: book.stylePart, tree: s)], "Шрифты")
        }
    }

    // MARK: Интервалы

    /// Свойства по умолчанию для всего документа
    private func defaults(_ s: XNode, _ k: String) -> XNode {
        let d = s.first("docDefaults") ?? { () -> XNode in let n = W("docDefaults"); s.kids.insert(n, at: 0); return n }()
        let box = d.first(k + "Default") ?? { () -> XNode in let n = W(k + "Default"); d.insert(n, before: k == "rPr" ? ["pPrDefault"] : []); return n }()
        return box.first(k) ?? { () -> XNode in let n = W(k); box.kids.append(n); return n }()
    }
    private func inner(_ style: XNode, _ k: String) -> XNode {
        if let n = style.first(k) { return n }
        let n = W(k)
        style.insert(n, before: k == "pPr" ? styleTail : Array(styleTail.dropFirst()))
        return n
    }
    private func spaced(_ s: XNode, _ after: Double, _ line: Double) {
        defaults(s, "pPr").set(W("spacing", nil, [("after", tw(after)), ("line", String(Int((line * 240).rounded()))), ("lineRule", "auto")]), "spacing", Order.para)
        for x in s.all("style") where x["w:styleId"] == book.normal { x.first("pPr")?.remove("spacing") }
    }
    private func tw(_ v: Double) -> String { String(Int((v * 20).rounded())) }
    /// Интервал после абзаца и между строками обычного текста
    var gap: (after: Double, line: Double) { let l = book.para(nil); return (after: l.after, line: l.rule == "auto" ? l.line / 240 : 0) }
    func setGap(_ after: Double, _ line: Double) {
        begin { let s = stylesCopy(); spaced(s, after, line); swapParts([(part: book.stylePart, tree: s)], "Интервалы") }
    }

    // MARK: Наборы

    private func write(_ t: Trait, _ x: XNode, major: Bool, level: Int?, _ s: XNode) {
        let p = inner(x, "pPr"), keep = Set(["numPr", "outlineLvl", "keepNext", "keepLines", "pageBreakBefore", "tabs"]), numbered = p.first("numPr") != nil
        p.kids.removeAll { !keep.contains($0.local) && !(numbered && $0.local == "ind") }
        if let l = level {
            p.set(W("keepNext"), "keepNext", Order.para); p.set(W("keepLines"), "keepLines", Order.para); p.set(W("outlineLvl", String(l)), "outlineLvl", Order.para)
        }
        if !t.rims.isEmpty {
            let b = W("pBdr")
            for k in ["top", "left", "bottom", "right"] where t.rims.contains(k) { b.kids.append(W(k, "single", [("sz", String(Int(t.thick * 8))), ("space", String(Int(t.gap)))] + colorAttrs(t.rim, "color", "themeColor"))) }
            p.set(b, "pBdr", Order.para)
        }
        if let f = t.fill { p.set(W("shd", "clear", [("color", "auto")] + colorAttrs(f, "fill", "themeFill")), "shd", Order.para) }
        p.set(W("spacing", nil, [("before", tw(t.before)), ("after", tw(t.after)), ("line", "240"), ("lineRule", "auto")]), "spacing", Order.para)
        if !numbered { p.set(W("ind", nil, [("left", "0"), ("firstLine", "0")]), "ind", Order.para) }
        p.set(W("jc", t.align), "jc", Order.para)
        let r = XNode("w:rPr")
        func add(_ n: XNode) { r.set(n, n.local, Order.run) }
        add(face(major ? "major" : "minor"))
        if t.bold { add(W("b")); add(W("bCs")) }
        if t.italic { add(W("i")); add(W("iCs")) }
        if t.caps { add(W("caps")) }
        if t.small { add(W("smallCaps")) }
        if let c = t.ink { add(W("color", nil, colorAttrs(c, "val", "themeColor"))) }
        if t.track != 0 { add(W("spacing", tw(t.track))) }
        let z = String(Int((t.size * 2).rounded()))
        add(W("sz", z)); add(W("szCs", z))
        if let l = x.at("rPr/lang") { add(l.copy()) }
        func put(_ y: XNode, _ n: XNode) { y.remove("rPr"); y.insert(n, before: Array(styleTail.dropFirst())) }
        put(x, r)
        // У стиля абзаца бывает пара для отдельных слов: она должна выглядеть так же
        if let k = x.first("link")?.val, let y = s.all("style").first(where: { $0["w:styleId"] == k }) { put(y, r.copy()) }
    }
    private func dressed(_ s: XNode, _ d: DesignSet) {
        func style(_ name: String, _ id: String, _ rank: Int) -> XNode {
            if let x = s.all("style").first(where: { ($0["w:type"] ?? "paragraph") == "paragraph" && ($0.first("name")?.val ?? "").lowercased() == name.lowercased() }) {
                x.remove("semiHidden")
                if x.first("qFormat") == nil { x.insert(W("qFormat"), before: ["locked", "personal", "personalCompose", "personalReply", "rsid", "pPr"] + styleTail) }
                return x
            }
            let taken = Set(s.all("style").compactMap { $0["w:styleId"] })
            let x = W("style", nil, [("type", "paragraph"), ("styleId", taken.contains(id) ? id + "Doc" : id)], [W("name", name), W("basedOn", book.normal), W("next", book.normal), W("uiPriority", String(rank)), W("qFormat")])
            s.kids.append(x)
            return x
        }
        let was = current?.body.size
        write(d.title, style("Title", "Title", 10), major: true, level: nil, s)
        write(d.sub, style("Subtitle", "Subtitle", 11), major: false, level: nil, s)
        for (i, h) in d.heads.enumerated() { write(h, style("heading \(i + 1)", "Heading\(i + 1)", 9), major: true, level: i, s) }
        spaced(s, d.body.after, d.body.line)
        for x in s.all("style") {
            let n = (x.first("name")?.val ?? "").lowercased()
            if x["w:styleId"] == book.normal {
                let p = inner(x, "pPr")
                p.set(d.body.align == "left" ? nil : W("jc", d.body.align), "jc", Order.para)
                p.set(d.body.first == 0 ? nil : W("ind", nil, [("firstLine", tw(d.body.first))]), "ind", Order.para)
                if p.kids.isEmpty { x.remove("pPr") }
                // Размер текста трогает только набор, где он задан, и тот, что приходит ему на смену
                if let z = d.body.size { let r = inner(x, "rPr"), v = String(Int(z * 2)); r.set(W("sz", v), "sz", Order.run); r.set(W("szCs", v), "szCs", Order.run) }
                else if was != nil { x.first("rPr")?.remove("sz"); x.first("rPr")?.remove("szCs") }
            } else if ["header", "footer"].contains(n) {
                // Красная строка обычного текста в колонтитулы не переходит
                inner(x, "pPr").set(W("ind", nil, [("firstLine", "0")]), "ind", Order.para)
                inner(x, "pPr").set(W("jc", "left"), "jc", Order.para)
            }
        }
    }
    /// Набор, которым документ оформлен сейчас: сверяется по названию и первым заголовкам
    var current: DesignSet? {
        func same(_ n: String, _ t: Trait) -> Bool {
            guard let x = book.named(n), let r = x.first("rPr"), let p = x.first("pPr") else { return false }
            let edges = Set(p.first("pBdr")?.elements.map { $0.local } ?? [])
            guard r.first("sz")?.dbl("w:val") == t.size * 2, edges == Set(t.rims) else { return false }
            for (k, on) in [("b", t.bold), ("caps", t.caps), ("i", t.italic)] { if (r.first(k) != nil) != on { return false } }
            if (p.first("shd") != nil) != (t.fill != nil) { return false }
            return (p.first("jc")?.val ?? "left") == t.align
        }
        return DesignSet.all.first { same("title", $0.title) && same("heading 1", $0.heads[0]) && same("heading 2", $0.heads[1]) }
    }
    func setDesign(_ d: DesignSet) {
        begin { let s = stylesCopy(); dressed(s, d); swapParts([(part: book.stylePart, tree: s)], "Оформление") }
    }
    func setTheme(_ i: Int) {
        let t = Looks.themes[i]
        guard let d = DesignSet.byID[t.set] else { return }
        begin {
            guard let p = themePart(), let x = book.pack.tree(p)?.copy() else { return }
            let s = stylesCopy()
            painted(x, t.palette); dressed(s, d); lettered(x, s, t.major, t.minor); recolor(s, colors(t.palette))
            swapParts([(part: p, tree: x), (part: book.stylePart, tree: s)], "Тема")
        }
    }

    // MARK: Для новых документов

    static var startFolder: URL { FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("Document/New", isDirectory: true) }
    func keepForNew() {
        let a = NSAlert()
        a.messageText = T("Начинать новые документы с этого вида?")
        a.informativeText = T("Запомнятся цвета, шрифты, интервалы и стили этого документа. Уже созданные файлы не изменятся.")
        a.addButton(withTitle: T("Запомнить")); a.addButton(withTitle: T("Отмена"))
        guard a.runModal() == .alertFirstButtonReturn else { return }
        closeHead()
        let s = stylesCopy(), d = Editor.startFolder
        // Нумерация лежит в другой части файла, поэтому ссылки на неё не запоминаются
        s.walk { $0.remove("numPr") }
        do {
            try FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
            try s.document().write(to: d.appendingPathComponent("styles.xml"))
            if let p = book.pack.related(book.pack.main, "theme"), let t = book.pack.tree(p) { try t.document().write(to: d.appendingPathComponent("theme.xml")) }
            for k in ["font", "size"] { UserDefaults.standard.removeObject(forKey: "habit." + k) }
            restyled()
        } catch { NSAlert(error: error).runModal() }
    }
    static var hasStart: Bool { FileManager.default.fileExists(atPath: startFolder.appendingPathComponent("styles.xml").path) }
    func forgetNew() {
        let a = NSAlert()
        a.messageText = T("Вернуть новым документам обычный вид?")
        a.informativeText = T("Запомненный вид будет удалён. Уже созданные файлы не изменятся.")
        a.addButton(withTitle: T("Вернуть")); a.addButton(withTitle: T("Отмена"))
        guard a.runModal() == .alertFirstButtonReturn else { return }
        for n in ["styles.xml", "theme.xml"] { try? FileManager.default.removeItem(at: Editor.startFolder.appendingPathComponent(n)) }
        restyled()
    }
    /// Новый документ получает запомненный вид
    static func start(_ p: Pack) {
        for (n, kind) in [("styles.xml", "styles"), ("theme.xml", "theme")] {
            guard let d = try? Data(contentsOf: startFolder.appendingPathComponent(n)), let part = p.related(p.main, kind) else { continue }
            var x = XParser(d)
            if let t = try? x.parse() { p.put(part, t) }
        }
    }
}

// MARK: - Что в документе чем является

extension Editor {
    /// Абзац становится названием, заголовком или обычным текстом. Ручной вид букв убирается, иначе он закрыл бы собой стиль
    func role(_ name: String) {
        if name != "normal", book.named(name) == nil { setDesign(current ?? DesignSet.all[0]) }
        let id = name == "normal" ? book.normal : (book.named(name)?["w:styleId"] ?? book.normal)
        let u = undo, list = store.pars(sel)
        guard let a = list.first, let b = list.last else { return }
        u?.beginUndoGrouping(); defer { u?.endUndoGrouping(); u?.setActionName(T("Стиль")) }
        style(id)
        plainLook(NSUnionRange(a, b))
    }
    private func plainLook(_ r: NSRange) {
        change(r, "Стиль") { s in
            var l: [(NSRange, XNode)] = []
            s.enumerateAttribute(.dxRun, in: r) { v, q, _ in if let n = (v as? XBox)?.node { l.append((q, n)) } }
            for (q, n) in l {
                let c = n.copy()
                c.kids.removeAll { ["rFonts", "sz", "szCs", "color", "b", "bCs", "caps", "smallCaps", "spacing"].contains($0.local) }
                s.addAttribute(.dxRun, value: XBox(c), range: q)
            }
            self.now.dress(r)
        }
        if sel.length == 0 { freshTyping() }
    }
    /// Есть ли в документе хоть один абзац, оформленный как название или заголовок
    var hasHeads: Bool {
        var ids = Set<String>()
        for n in ["title", "subtitle"] + (1...6).map({ "heading \($0)" }) { if let i = book.named(n)?["w:styleId"] { ids.insert(i) } }
        var out = false
        scene.store.enumerateAttribute(.dxPara, in: NSRange(location: 0, length: scene.store.length)) { v, _, stop in if let i = (v as? XBox)?.node.first("pStyle")?.val, ids.contains(i) { out = true; stop.pointee = true } }
        return out
    }
    /// Заголовки, сделанные вручную крупными или жирными буквами, получают настоящие стили
    func findHeads() {
        closeHead(); unpick(); goHome()
        let s = scene.store, t = s.string as NSString
        var sizes: [Double: Int] = [:], list: [(r: NSRange, size: Double, bold: Bool)] = []
        for p in s.pars(NSRange(location: 0, length: s.length)) where s.path(p.location).cell == nil {
            let w = t.substring(with: p).trimmingCharacters(in: .whitespacesAndNewlines)
            guard !w.isEmpty else { continue }
            var most: [String: Int] = [:]
            s.enumerateAttribute(.font, in: NSRange(location: p.location, length: p.length - 1)) { v, q, _ in
                guard let f = v as? NSFont else { return }
                let z = (Double(f.pointSize) * 2).rounded() / 2
                sizes[z, default: 0] += q.length
                most["\(z)|\(NSFontManager.shared.traits(of: f).contains(.boldFontMask))", default: 0] += q.length
            }
            let k = (most.max { $0.value < $1.value }?.key ?? "0|false").components(separatedBy: "|"), look = now.look(p.location)
            if look.num == nil, w.count <= 130, !".;,:".contains(w.last ?? " "), look.style == book.normal { list.append((r: p, size: Double(k[0]) ?? 0, bold: k[1] == "true")) }
        }
        let body = sizes.max { $0.value < $1.value }?.key ?? 11
        let found = list.filter { $0.size > body * 1.12 || ($0.bold && $0.size >= body) }
        guard !found.isEmpty else {
            let a = NSAlert()
            a.messageText = T("Похожих на заголовки строк не нашлось")
            a.informativeText = T("Программа ищет короткие строки, набранные крупнее или жирнее остального текста. Поставьте курсор в нужную строку и нажмите «Название» или «Заголовок».")
            a.runModal(); return
        }
        for n in ["title", "heading 1", "heading 2", "heading 3"] where book.named(n) == nil { setDesign(current ?? DesignSet.all[0]); break }
        var steps = Array(Set(found.map { $0.size })).sorted(by: >), title: Int?
        // Самая крупная строка в начале документа, если она такая одна, — его название
        if let top = steps.first, let f = found.first, f.size == top, steps.count > 1, found.filter({ $0.size == top }).count == 1 { title = f.r.location; steps.removeFirst() }
        let u = undo, at = sel
        u?.beginUndoGrouping(); defer { u?.endUndoGrouping(); u?.setActionName(T("Разметка заголовков")) }
        for f in found.reversed() {
            let n = f.r.location == title ? "title" : "heading \(min(3, (steps.firstIndex(of: f.size) ?? 2) + 1))"
            guard let id = book.named(n)?["w:styleId"] else { continue }
            pane?.setSelectedRange(NSRange(location: f.r.location, length: 0))
            style(id); plainLook(f.r)
        }
        pane?.setSelectedRange(at)
        update()
    }
}
