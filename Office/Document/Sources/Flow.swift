// Перевод между разметкой Word и текстом на экране, в обе стороны.
// Каждый кусок текста помнит свои исходные свойства, каждый абзац — свою исходную запись. Абзац, которого не касались, возвращается в файл дословно.
import AppKit

extension NSTextTab.OptionKey { static let dxLead = NSTextTab.OptionKey(rawValue: "dx.lead") }
extension NSAttributedString.Key {
    static let dxRun = NSAttributedString.Key("dx.run")          // XBox: rPr
    static let dxPara = NSAttributedString.Key("dx.para")        // XBox: pPr
    static let dxIn = NSAttributedString.Key("dx.in")            // InPath: ссылки, поля и другие обёртки вокруг слов
    static let dxPath = NSAttributedString.Key("dx.path")        // BPath: ячейки и блоки, в которых лежит абзац
    static let dxMarks = NSAttributedString.Key("dx.marks")      // Marks: невидимые метки перед знаком (закладки, начало примечания)
    static let dxObj = NSAttributedString.Key("dx.obj")          // OBox: рисунок, сноска и всё, что правится целиком
    static let dxSrc = NSAttributedString.Key("dx.src")          // Src: исходная запись абзаца
    static let dxBreak = NSAttributedString.Key("dx.break")      // после этого абзаца — новая страница
    static let dxFloat = NSAttributedString.Key("dx.float")      // FList: рисунки на листе, привязанные к абзацу; лежит на знаке его конца
    static let dxMark = NSAttributedString.Key("dx.mark")        // Mark: номер или маркер списка
    static let dxFrame = NSAttributedString.Key("dx.frame")      // ParaBox: заливка и рамка абзаца
    static let dxCaps = NSAttributedString.Key("dx.caps")
    static let dxHide = NSAttributedString.Key("dx.hide")
    static let dxKeep: [NSAttributedString.Key] = [.dxRun, .dxPara, .dxIn, .dxPath, .dxMarks, .dxObj, .dxSrc, .dxBreak, .dxMark, .dxFloat, .attachment]
}

/// Узел XML внутри строки. Считается неизменяемым: правка кладёт новую копию
final class XBox: NSObject { let node: XNode; init(_ n: XNode) { node = n }
    static let run = XBox(XNode("w:rPr")), para = XBox(XNode("w:pPr"))
}
final class Marks: NSObject { let nodes: [XNode]; init(_ n: [XNode]) { nodes = n } }
final class OBox: NSObject {
    let node: XNode                                    // готовая запись: w:r или другой элемент внутри абзаца
    let ch: unichar
    init(_ n: XNode, _ c: unichar = 0xFFFC) { node = n; ch = c }
    var drawing: XNode? { node.descend("drawing") ?? node.descend("pict") ?? node.descend("object") }
    var picture: XNode? { node.descend("blip") }
    var chart: Bool { Chart.link(node) != nil }
}
/// Обёртка вокруг слов: ссылка, поле, вставленное рецензентом
final class InBox: NSObject {
    let shell: XNode                                   // пустой элемент; у поля — w:fld со служебными частями
    var open: [XNode] = [], close: [XNode] = []        // только у поля: начало с кодом и конец
    let field: Bool
    init(_ s: XNode, field: Bool = false) { shell = s; self.field = field }
    var code: String { field ? open.map { n in n.kids.filter { $0.local == "instrText" }.map { $0.innerText }.joined() }.joined() : (shell.local == "fldSimple" ? shell["w:instr"] ?? "" : "") }
    var command: String { code.split(separator: " ").first.map { $0.uppercased() } ?? "" }
}
final class InPath: NSObject {
    let list: [InBox]
    init(_ l: [InBox]) { list = l }
    override func isEqual(_ o: Any?) -> Bool { guard let p = o as? InPath, p.list.count == list.count else { return false }; return zip(p.list, list).allSatisfy { $0 === $1 } }
    override var hash: Int { list.count }
    var link: InBox? { list.last { $0.shell.local == "hyperlink" } }
}
/// Блок вокруг абзацев (оглавление, элемент управления)
final class SBox { let shell: XNode; init(_ s: XNode) { shell = s } }
final class BPath: NSObject {
    let list: [AnyObject]                              // SBox или DCell, снаружи внутрь
    init(_ l: [AnyObject]) { list = l }
    override func isEqual(_ o: Any?) -> Bool { guard let p = o as? BPath, p.list.count == list.count else { return false }; return zip(p.list, list).allSatisfy { $0 === $1 } }
    override var hash: Int { list.count }
    var cells: [DCell] { list.compactMap { $0 as? DCell } }
    var cell: DCell? { cells.last }
    static let none = BPath([])
}
final class Src: NSObject { let node: XNode; var print = ""; init(_ n: XNode) { node = n } }
final class Mark: NSObject {
    let text: String, look: [NSAttributedString.Key: Any], x: Double, room: Double, align: String
    init(_ t: String, _ l: [NSAttributedString.Key: Any], _ x: Double, _ room: Double, _ a: String) { text = t; look = l; self.x = x; self.room = room; align = a }
    override func isEqual(_ o: Any?) -> Bool { guard let m = o as? Mark else { return false }; return m.text == text && m.x == x && m.room == room && m.align == align && (m.look[.font] as? NSFont) == (look[.font] as? NSFont) && (m.look[.foregroundColor] as? NSColor) == (look[.foregroundColor] as? NSColor) }
    override var hash: Int { text.hashValue }
}
final class ParaBox: NSObject {
    let shade: RGBA?, edges: [String: Rim], left: Double, right: Double
    init(_ l: ParaLook) { shade = l.shade; edges = l.edges; left = l.left + min(0, l.first); right = l.right }
    override func isEqual(_ o: Any?) -> Bool { guard let b = o as? ParaBox else { return false }; return b.shade == shade && b.edges == edges && b.left == left && b.right == right }
    override var hash: Int { edges.count }
}

extension NSAttributedString {
    /// Абзац вокруг места, вместе с его концом. Концом считается только \n: разрыв страницы абзац не заканчивает
    func par(_ i: Int) -> NSRange {
        let s = string as NSString, n = s.length
        guard n > 0 else { return NSRange(location: 0, length: 0) }
        let p = min(max(0, i), n - 1)
        let a = p == 0 ? NSNotFound : s.range(of: "\n", options: [.backwards, .literal], range: NSRange(location: 0, length: p)).location
        let b = s.range(of: "\n", options: .literal, range: NSRange(location: p, length: n - p)).location
        let from = a == NSNotFound ? 0 : a + 1
        return NSRange(location: from, length: (b == NSNotFound ? n : b + 1) - from)
    }
    func pars(_ r: NSRange) -> [NSRange] {
        guard length > 0 else { return [] }
        var out: [NSRange] = [], i = min(r.location, length - 1)
        repeat { let p = par(i); out.append(p); i = NSMaxRange(p) } while i < min(NSMaxRange(r), length)
        return out
    }
    func at<T>(_ k: NSAttributedString.Key, _ i: Int) -> T? { i >= 0 && i < length ? attribute(k, at: i, effectiveRange: nil) as? T : nil }
    func path(_ i: Int) -> BPath { at(.dxPath, i) ?? BPath.none }
    /// По чему видно, что абзац не трогали: буквы и те же самые записи свойств в тех же местах
    func print(_ r: NSRange) -> String {
        var s = (string as NSString).substring(with: r), last = ""
        func id(_ o: Any?) -> String { guard let o = o else { return "-" }; return String(UInt(bitPattern: ObjectIdentifier(o as AnyObject)), radix: 36) + "," }
        s += id(attribute(.dxPara, at: r.location, effectiveRange: nil))
        enumerateAttributes(in: r) { a, q, _ in
            let k = id(a[.dxRun]) + id(a[.dxObj]) + id(a[.dxMarks]) + ((a[.dxFloat] as? FList)?.list.map { id($0) + ($0.note.map { "#\($0.stamp)" } ?? "") }.joined() ?? "") + ((a[.dxIn] as? InPath)?.list.map { id($0) }.joined() ?? "")
            // Подмена шрифта системой дробит куски, но сами свойства при этом те же
            if k != last { s += "|\(q.location - r.location)" + k; last = k }
        }
        return s
    }
}

/// Чтение: одна часть документа (основной текст, колонтитул) в строку
final class Reader {
    let book: Book, part: String, room: Double
    private var ins: [InBox] = []                      // открытые сейчас обёртки
    private var marks: [XNode] = []
    private var coding: (box: InBox, depth: Int)?      // читается код поля
    private var fresh = false                          // в поле ещё ничего не показано
    private var notes = 0, size = 12.0                 // size — буквы этого абзаца: по ним рисуются формулы
    private var tables: [FBox] = []                    // таблицы, стоящие отдельно: ждут абзаца, к которому привязаны
    private var boxes: [FBox] = []                     // рисунки на листе, найденные в этом абзаце

    private let flat: Bool                             // внутри надписи всё идёт строкой

    init(_ b: Book, _ p: String, room: Double, flat: Bool = false) { book = b; part = p; self.room = room; self.flat = flat }

    func read(_ body: XNode) -> NSMutableAttributedString {
        let out = NSMutableAttributedString()
        blocks(body.elements, [], out)
        if out.length == 0 { para(XNode("w:p"), .none, out) }
        // Документ всегда кончается обычным абзацем
        if !out.path(out.length - 1).list.isEmpty { para(XNode("w:p"), .none, out) }
        return out
    }

    private func blocks(_ list: [XNode], _ path: [AnyObject], _ out: NSMutableAttributedString) {
        let here = path.isEmpty ? BPath.none : BPath(path)
        for (i, n) in list.enumerated() {
            switch n.local {
            case "p": boxes = tables; tables = []; para(n, here, out)
            case "tbl":
                if !flat, path.isEmpty, marks.isEmpty, part == book.pack.main, isApart(n), list[(i + 1)...].first(where: { !isApart($0) })?.local == "p",
                   let t = TBox(book, part, n, room), Double(t.size.height) <= book.tall { tables.append(FBox(t, Place.readTable(n))) } else { table(n, path, out) }
            case "sdt":
                let s = XNode(n.name, n.attrs, n.kids.map { $0.local == "sdtContent" ? XNode($0.name, $0.attrs) : $0 })
                blocks(n.first("sdtContent")?.elements ?? [], path + [SBox(s)], out)
            case "ins", "customXml", "moveTo", "smartTag": blocks(n.elements, path, out)
            case "sectPr": break
            default: marks.append(n)                   // метки между абзацами переходят к следующему знаку
            }
        }
    }

    private func isApart(_ n: XNode) -> Bool { n.local == "tbl" && n.first("tblPr")?.first("tblpPr") != nil }
    private func table(_ n: XNode, _ path: [AnyObject], _ out: NSMutableAttributedString) {
        func flat(_ l: [XNode], _ want: String) -> [XNode] { l.flatMap { k in k.local == want ? [k] : (["sdt", "sdtContent", "ins", "customXml"].contains(k.local) ? flat(k.elements, want) : []) } }
        var rows: [DRow] = [], jobs: [(DCell, XNode)] = []
        for r in flat(n.elements, "tr") {
            var cells: [DCell] = []
            for c in flat(r.elements, "tc") {
                let p = c.first("tcPr"), v = p?.first("vMerge")
                let hidden = v != nil && v?.val != "restart" && !rows.isEmpty
                let d = DCell(c.attrs, p, cover: hidden ? c : nil)
                cells.append(d)
                if !hidden { jobs.append((d, c)) }
            }
            if !cells.isEmpty { rows.append(DRow(r.attrs, r.kids.filter { ["trPr", "tblPrEx"].contains($0.local) }, cells)) }
        }
        guard !jobs.isEmpty else { marks.append(n); return }
        let count = max(1, rows.map { $0.cells.reduce($0.skip) { $0 + $1.span } }.max() ?? 1), grid = n.first("tblGrid")?.all("gridCol").map { $0.tw("w") ?? 0 } ?? []
        var wide: [Double]?
        if grid.count < count || grid.contains(where: { $0 < 0.04 }) {
            var list: [(col: Int, span: Int, node: XNode)] = [], k = 0
            for r in rows { var c = r.skip; for x in r.cells { if !x.covered, k < jobs.count { list.append((col: c, span: x.span, node: jobs[k].1)); k += 1 }; c += x.span } }
            wide = DTable.fit(list, count, n.first("tblPr"), room, book)
        }
        let t = DTable(shell: XNode(n.name, n.attrs, n.kids.filter { !["tr", "sdt", "ins", "customXml"].contains($0.local) }), rows: rows, room: room, wide: wide)
        for (d, c) in jobs {
            d.hold(t)
            let from = out.length
            blocks(c.elements.filter { $0.local != "tcPr" }, path + [d], out)
            if out.length == from || out.path(out.length - 1).list.count != path.count + 1 { para(XNode("w:p"), BPath(path + [d]), out) }
        }
    }

    // MARK: Абзац

    private func para(_ p: XNode, _ path: BPath, _ out: NSMutableAttributedString) {
        let s = NSMutableAttributedString(), pPr = p.first("pPr"), outer = ins.count, extra = !marks.isEmpty
        size = book.run(pPr?.first("rPr"), book.base(pPr, (path.cell).map { CellLook($0, book) })).size
        inline(p.kids, s)
        // Обёртки, кроме полей, за пределы абзаца не выходят
        while ins.count > outer, let l = ins.last, !l.field { ins.removeLast() }
        add("\n", pPr?.first("rPr"), s)
        if !boxes.isEmpty { s.addAttribute(.dxFloat, value: FList(boxes), range: NSRange(location: s.length - 1, length: 1)); boxes = [] }
        let all = NSRange(location: 0, length: s.length)
        s.addAttributes([.dxPara: pPr.map { XBox($0) } ?? XBox.para, .dxPath: path], range: all)
        let src = Src(p)
        src.print = extra ? "" : s.print(all)          // с чужими метками абзац записывается заново
        s.addAttribute(.dxSrc, value: src, range: all)
        out.append(s)
    }
    private func add(_ t: String, _ rPr: XNode?, _ out: NSMutableAttributedString, _ obj: OBox? = nil, _ art: NSTextAttachment? = nil) {
        guard !t.isEmpty else { return }
        var a: [NSAttributedString.Key: Any] = [.dxRun: rPr.map { XBox($0) } ?? XBox.run]
        if let o = obj { a[.dxObj] = o }
        if let x = art { a[.attachment] = x }
        if !ins.isEmpty { a[.dxIn] = InPath(ins) }
        fresh = false
        let s = NSMutableAttributedString(string: t, attributes: a)
        if !marks.isEmpty { s.addAttribute(.dxMarks, value: Marks(marks), range: NSRange(location: 0, length: 1)); marks = [] }
        out.append(s)
    }

    private func inline(_ kids: [XNode], _ out: NSMutableAttributedString) {
        for n in kids {
            if coding != nil, n.local != "r" { if !n.name.hasPrefix("#") { coding?.box.open.append(n) }; continue }
            switch n.local {
            case "pPr", "proofErr": break
            case "r": run(n, out)
            case "hyperlink", "smartTag", "customXml", "ins", "moveTo", "del", "moveFrom", "fldSimple", "dir", "bdo", "sdt":
                let sdt = n.local == "sdt", inner = sdt ? n.first("sdtContent")?.kids ?? [] : n.kids.filter { !["customXmlPr", "smartTagPr"].contains($0.local) }
                let shell = sdt ? XNode(n.name, n.attrs, n.kids.map { $0.local == "sdtContent" ? XNode($0.name, $0.attrs) : $0 }) : XNode(n.name, n.attrs, n.kids.filter { ["customXmlPr", "smartTagPr"].contains($0.local) })
                let b = InBox(shell), was = out.length
                ins.append(b)
                inline(inner, out)
                ins.removeAll { $0 === b }
                if out.length == was { marks.append(n) }          // показывать нечего, но в файле должно остаться
            case "oMath", "oMathPara": add("\u{FFFC}", nil, out, OBox(n), Formula.attachment(n, size))
            default: if !n.name.hasPrefix("#") { marks.append(n) }     // закладки, удалённое рецензентом, границы примечаний
            }
        }
    }

    private func run(_ r: XNode, _ out: NSMutableAttributedString) {
        let rPr = r.first("rPr")
        func piece(_ k: XNode) -> XNode { XNode(r.name, r.attrs, (rPr.map { [$0] } ?? []) + [k]) }
        for k in r.kids where k.local != "rPr" && !k.name.hasPrefix("#") {
            if k.local == "fldChar" {
                switch k["w:fldCharType"] {
                case "begin":
                    if coding != nil { coding!.depth += 1; coding!.box.open.append(piece(k)) }
                    else { let b = InBox(XNode("w:fld"), field: true); b.open.append(piece(k)); coding = (b, 0) }
                case "separate":
                    guard let c = coding else { break }
                    c.box.open.append(piece(k))
                    if c.depth == 0 { ins.append(c.box); coding = nil; fresh = true }
                default:
                    if let c = coding {
                        if c.depth > 0 { coding!.depth -= 1; c.box.open.append(piece(k)) }
                        else { c.box.close = [piece(k)]; ins.append(c.box); coding = nil; add("\u{FFFC}", rPr, out, OBox(XNode("#raw")), Art.empty()); ins.removeLast() }      // поле без видимого результата
                    } else if let i = ins.lastIndex(where: { $0.field }) {
                        if fresh { add("\u{FFFC}", rPr, out, OBox(XNode("#raw")), Art.empty()) }
                        ins[i].close = [piece(k)]
                        ins.remove(at: i)
                    } else { marks.append(piece(k)) }
                }
                continue
            }
            if let c = coding { c.box.open.append(piece(k)); continue }
            switch k.local {
            case "t", "delText": add(k.innerText.replacingOccurrences(of: "\n", with: " ").replacingOccurrences(of: "\r", with: ""), rPr, out)
            case "tab": add("\t", rPr, out)
            case "br", "cr":
                if k["w:type"] == "page" || k["w:type"] == "column" { add("\u{0C}", rPr, out, OBox(piece(k), 0x0C)) } else { add("\u{2028}", rPr, out) }
            case "noBreakHyphen": add("\u{2011}", rPr, out)
            case "softHyphen": add("\u{00AD}", rPr, out)
            case "sym":
                let c = k["w:char"].flatMap { UInt32($0, radix: 16) }.flatMap { UnicodeScalar($0) }.map { String($0) } ?? "•"
                let t = Book.symbol(c, k["w:font"])
                add(t, rPr, out, (t as NSString).length == 1 ? OBox(piece(k), (t as NSString).character(at: 0)) : nil)
            case "lastRenderedPageBreak", "annotationRef", "separator", "continuationSeparator": break
            case "footnoteReference", "endnoteReference":
                notes += 1
                add("\u{FFFC}", rPr, out, OBox(piece(k)), Art.words(String(notes), raised: true))
            case "footnoteRef", "endnoteRef": add("\u{FFFC}", rPr, out, OBox(piece(k)), Art.words("*", raised: true))
            case "pgNum": add("\u{FFFC}", rPr, out, OBox(piece(k)), Art.words("#"))
            case "commentReference": add("\u{FFFC}", rPr, out, OBox(piece(k)), Art.empty())
            default:
                if k.local == "pict", Water.shape(k) != nil { add("\u{FFFC}", rPr, out, OBox(piece(k)), Art.empty()); break }      // подложку рисует сам лист
                if !flat, ins.isEmpty, FBox.fits(k) { boxes.append(part == book.pack.main ? FBox.made(piece(k), book, part) : FBox(piece(k))) } else { add("\u{FFFC}", rPr, out, OBox(piece(k)), Art.object(k, book, part, room)) }
            }
        }
    }
}

/// Рисунки и заменители того, что программа пока только хранит
enum Art {
    private static func make(_ i: NSImage, _ s: CGSize, drop: CGFloat = 0) -> NSTextAttachment {
        let a = NSTextAttachment()
        a.image = i; a.bounds = CGRect(x: 0, y: -drop, width: s.width, height: s.height)
        return a
    }
    static func empty() -> NSTextAttachment { make(NSImage(size: NSSize(width: 1, height: 1)), CGSize(width: 0.01, height: 1)) }
    static func words(_ t: String, italic: Bool = false, raised: Bool = false) -> NSTextAttachment {
        let f = Fonts.font("Times New Roman", raised ? 8 : 12, bold: false, italic: italic)
        let s = NSAttributedString(string: t, attributes: [.font: f, .foregroundColor: NSColor.black]), z = s.size()
        let i = NSImage(size: z, flipped: false) { _ in s.draw(at: .zero); return true }
        return make(i, z, drop: raised ? -4 : -f.descender)
    }
    static func note() -> NSTextAttachment {
        let i = NSImage(size: NSSize(width: 9, height: 9), flipped: false) { r in
            Tint.orangeNS.withAlphaComponent(0.75).setFill(); NSBezierPath(roundedRect: r.insetBy(dx: 1, dy: 1), xRadius: 2, yRadius: 2).fill(); return true
        }
        return make(i, CGSize(width: 9, height: 9), drop: 0)
    }
    /// Размер объекта в пунктах
    static func size(_ k: XNode) -> CGSize? {
        if let e = k.descend("extent"), let w = e.dbl("cx"), let h = e.dbl("cy") { return CGSize(width: w / 12700, height: h / 12700) }
        guard let st = k.descend("shape")?["style"] ?? k.descend("rect")?["style"] else { return nil }
        func v(_ n: String) -> Double? {
            for p in st.split(separator: ";") {
                let q = p.split(separator: ":").map { $0.trimmingCharacters(in: .whitespaces) }
                if q.count == 2, q[0] == n { let d = Double(q[1].filter { $0.isNumber || $0 == "." }) ?? 0; return q[1].hasSuffix("in") ? d * 72 : (q[1].hasSuffix("cm") ? d * 28.35 : (q[1].hasSuffix("px") ? d * 0.75 : d)) }
            }
            return nil
        }
        guard let w = v("width"), let h = v("height") else { return nil }
        return CGSize(width: w, height: h)
    }
    static func image(_ k: XNode, _ b: Book, _ part: String) -> NSImage? {
        let id = k.descend("blip")?.rAttr("embed") ?? k.descend("imagedata")?.rAttr("id")
        guard let r = b.pack.rel(part, id), !r.external, let bl = b.pack.blob(r.target) else { return nil }
        let cut = PicCut.read(k), alpha = CGFloat(min(1, max(0, (k.descend("blip")?.first("alphaModFix")?.dbl("amt") ?? 100000) / 100000)))
        if let c = bl.image { return view(c, cut, alpha) }
        guard let v = bl.vector, !cut.isEmpty || alpha <= 0.995 else { return bl.vector }
        let q = cut.rect(v.size)
        return faded(v, NSRect(x: q.minX, y: v.size.height - q.maxY, width: q.width, height: q.height), q.size, alpha)
    }
    static func view(_ c: CGImage, _ cut: PicCut, _ alpha: CGFloat) -> NSImage {
        let i = cut.isEmpty ? c : c.cropping(to: cut.rect(CGSize(width: c.width, height: c.height))) ?? c
        let out = NSImage(cgImage: i, size: NSSize(width: i.width, height: i.height))
        return alpha > 0.995 ? out : faded(out, .zero, out.size, alpha)
    }
    private static func faded(_ i: NSImage, _ from: NSRect, _ z: NSSize, _ a: CGFloat) -> NSImage {
        NSImage(size: z, flipped: false) { r in i.draw(in: r, from: from, operation: .sourceOver, fraction: a); return true }
    }
    private static let kinds: Set<String> = ["drawing", "pict", "object", "AlternateContent"]
    static func object(_ n: XNode, _ b: Book, _ part: String, _ room: Double) -> NSTextAttachment {
        // Объект лежит внутри куска текста (w:r) или передан сам
        guard let k = kinds.contains(n.local) ? n : n.elements.first(where: { kinds.contains($0.local) }) else { return empty() }
        var z = size(k) ?? CGSize(width: 160, height: 60)
        if Double(z.width) > room, room > 20 { z = CGSize(width: room, height: Double(z.height) * room / Double(z.width)) }
        if Double(z.height) > b.tall { z = CGSize(width: Double(z.width) * b.tall / Double(z.height), height: b.tall) }
        let f = k.descend("xfrm"), i = drawn(k, b, part)
        var p = Place()
        p.angle = (f?.dbl("rot") ?? 0) / 60000; p.flipH = f?.flag("flipH") == true; p.flipV = f?.flag("flipV") == true
        if p.angle == 0, !p.flipH, !p.flipV { return make(i, z) }
        // Повёрнутый рисунок занимает в строке прямоугольник вокруг себя
        let q = Place.bound(Double(z.width), Double(z.height), p.angle), m = min(1, b.tall / q.1, room > 20 ? room / q.0 : 1), big = CGSize(width: q.0 * m, height: q.1 * m)
        return make(NSImage(size: big, flipped: true) { r in
            p.draw(i, NSRect(x: r.midX - z.width * CGFloat(m) / 2, y: r.midY - z.height * CGFloat(m) / 2, width: z.width * CGFloat(m), height: z.height * CGFloat(m))); return true
        }, big)
    }
    /// Сам рисунок или заменитель для того, что программа пока только хранит
    static func drawn(_ n: XNode, _ b: Book, _ part: String) -> NSImage {
        let k = kinds.contains(n.local) ? n : n.elements.first(where: { kinds.contains($0.local) }) ?? n
        if let i = image(k, b, part) { return i }
        let z = size(k) ?? CGSize(width: 160, height: 60)
        if let c = Chart(n, b, part) { return c.image(Double(z.width), Double(z.height)) }
        if let f = Figure(n, b) {
            // Текст внутри фигуры
            let look = NoteLook(n), pr = Figure.wsp(n)?.first("spPr"), note = FBox.words(n).map { TBox(note: $0, b, part) }
            if let t = note { t.wide = max(8, look.across(look.room(pr, Double(z.width), Double(z.height)))); t.fit() }
            return NSImage(size: NSSize(width: max(1, z.width), height: max(1, z.height)), flipped: true) { r in
                guard let cg = NSGraphicsContext.current?.cgContext else { return false }
                let e = f.line == nil ? 0 : CGFloat(f.width / 2)
                cg.translateBy(x: e, y: e)
                f.draw(cg, Double(max(0.1, r.width - 2 * e)), Double(max(0.1, r.height - 2 * e)))
                cg.translateBy(x: -e, y: -e)
                note?.draw(cg, look, pr, Double(z.width), Double(z.height))
                return true
            }
        }
        let words = k.local == "AlternateContent" ? k.first("Choice") ?? k : k
        let t = words.descend("txbxContent")?.elements.map { $0.innerText }.joined(separator: "\n") ?? T("Рисунок Word")
        return NSImage(size: z, flipped: true) { r in
            NSColor(white: 0.96, alpha: 1).setFill(); r.fill()
            NSColor(white: 0.7, alpha: 1).setStroke(); NSBezierPath(rect: r.insetBy(dx: 0.5, dy: 0.5)).stroke()
            (t as NSString).draw(in: r.insetBy(dx: 5, dy: 4), withAttributes: [.font: NSFont.systemFont(ofSize: 9), .foregroundColor: NSColor.darkGray])
            return true
        }
    }
}

/// Запись: строка обратно в абзацы и таблицы
final class Writer {
    private let s: NSAttributedString
    private var used = Set<ObjectIdentifier>()         // исходная запись и метки идут в файл один раз, даже если абзац размножили
    private typealias Item = (r: NSRange, path: [AnyObject])
    init(_ s: NSAttributedString) { self.s = s }

    func write(_ r: NSRange? = nil) -> [XNode] {
        let l = s.pars(r ?? NSRange(location: 0, length: s.length)).map { (r: $0, path: s.path($0.location).list) }
        return group(l[...], 0)
    }
    private func group(_ l: ArraySlice<Item>, _ d: Int) -> [XNode] {
        var out: [XNode] = [], i = l.startIndex
        while i < l.endIndex {
            guard l[i].path.count > d else {
                for b in (s.at(.dxFloat, NSMaxRange(l[i].r) - 1) as FList?)?.list ?? [] { if let t = b.table { out += t.node(b.place) } }
                out.append(para(l[i].r)); i += 1; continue
            }
            var j = i
            if let b = l[i].path[d] as? SBox {
                while j < l.endIndex, l[j].path.count > d, l[j].path[d] === b { j += 1 }
                let n = b.shell.copy()
                n.first("sdtContent")?.kids = group(l[i..<j], d + 1)
                out.append(n)
            } else if let c = l[i].path[d] as? DCell {
                let t = c.table
                while j < l.endIndex, l[j].path.count > d, let k = l[j].path[d] as? DCell, k.table === t { j += 1 }
                out.append(table(t, l[i..<j], d))
            } else { j = i + 1 }
            i = j
        }
        return out
    }
    private func table(_ t: DTable, _ l: ArraySlice<Item>, _ d: Int) -> XNode {
        let n = t.shell.copy()
        for r in t.rows {
            let x = XNode("w:tr", r.attrs, r.head)
            for c in r.cells {
                if let raw = c.cover { x.kids.append(raw); continue }
                let mine = l.filter { $0.path[d] === c }
                var inside = group(mine[...], d + 1)
                if inside.last?.local != "p" { inside.append(XNode("w:p")) }
                x.kids.append(XNode("w:tc", c.attrs, (c.props.map { [$0] } ?? []) + inside))
            }
            n.kids.append(x)
        }
        return n
    }

    private func ins(_ i: Int) -> [InBox] { (s.at(.dxIn, i) as InPath?)?.list ?? [] }

    private func para(_ r: NSRange) -> XNode {
        if let src: Src = s.at(.dxSrc, r.location), !used.contains(ObjectIdentifier(src)), s.print(r) == src.print { used.insert(ObjectIdentifier(src)); return src.node }
        let p = XNode("w:p")
        let pPr = (s.at(.dxPara, r.location) as XBox?)?.node.copy() ?? XNode("w:pPr")
        // Оформление самого знака конца абзаца
        let endRun = (s.at(.dxRun, NSMaxRange(r) - 1) as XBox?)?.node
        pPr.set(endRun.flatMap { $0.kids.isEmpty ? nil : XNode("w:rPr", $0.attrs, $0.kids) }, "rPr", Order.para)
        if !pPr.kids.isEmpty { p.kids.append(pPr) }
        for b in (s.at(.dxFloat, NSMaxRange(r) - 1) as FList?)?.list ?? [] where b.table == nil { p.kids.append(b.output) }

        var stack: [(box: InBox, into: XNode)] = []
        var target: XNode { stack.last { !$0.box.field }?.into ?? p }
        func room(_ b: InBox) -> XNode { b.shell.local == "sdt" ? b.shell.copy() : XNode(b.shell.name, b.shell.attrs, b.shell.kids) }
        func enter(_ b: InBox, begun: Bool) {
            if b.field { if !begun { target.kids.append(contentsOf: b.open) }; stack.append((b, p)) }
            else { let n = room(b); target.kids.append(n); stack.append((b, n.local == "sdt" ? n.first("sdtContent") ?? n : n)) }
        }
        func leave() { let l = stack.removeLast(); if l.box.field { target.kids.append(contentsOf: l.box.close) } }
        // Поле, начатое в прошлом абзаце, здесь только продолжается
        let before = r.location > 0 ? ins(r.location - 1).filter { $0.field } : []
        for b in ins(r.location) where b.field && before.contains(where: { $0 === b }) { enter(b, begun: true) }

        s.enumerateAttributes(in: r) { a, q, _ in
            let now = (a[.dxIn] as? InPath)?.list ?? []
            var same = 0
            while same < stack.count, same < now.count, stack[same].box === now[same] { same += 1 }
            while stack.count > same { leave() }
            for b in now[same...] { enter(b, begun: false) }
            if let m = a[.dxMarks] as? Marks, !used.contains(ObjectIdentifier(m)) { used.insert(ObjectIdentifier(m)); target.kids.append(contentsOf: m.nodes) }
            let t = (s.string as NSString).substring(with: q).replacingOccurrences(of: "\n", with: "")
            if t.isEmpty { return }
            let rPr = (a[.dxRun] as? XBox)?.node
            if let o = a[.dxObj] as? OBox, t.utf16.allSatisfy({ $0 == o.ch }) {
                for _ in t.utf16 where o.node.name != "#raw" { target.kids.append(o.node) }
                return
            }
            let runs = Writer.runs(t, rPr)
            if now.contains(where: { $0.gone }) { for x in runs { for k in x.kids where k.name == "w:t" { k.name = "w:delText" } } }
            target.kids.append(contentsOf: runs)
        }
        // Поле, которое идёт дальше, не закрывается
        let next = NSMaxRange(r) < s.length ? ins(NSMaxRange(r)) : []
        while let l = stack.last { if l.box.field, next.contains(where: { $0 === l.box }) { stack.removeLast() } else { leave() } }
        return p
    }

    static func runs(_ t: String, _ rPr: XNode?) -> [XNode] {
        let r = XNode("w:r")
        if let p = rPr, !p.kids.isEmpty { r.kids.append(p) }
        var word = ""
        func flush() { if !word.isEmpty { r.kids.append(XNode("w:t", word.first == " " || word.last == " " || word.contains("  ") ? [(k: "xml:space", v: "preserve")] : [], [.textNode(word)])); word = "" } }
        for c in t.unicodeScalars {
            switch c {
            case "\t": flush(); r.kids.append(XNode("w:tab"))
            case "\u{2028}": flush(); r.kids.append(XNode("w:br"))
            case "\u{0C}": flush(); r.kids.append(W("br", nil, [("type", "page")]))
            case "\u{2011}": flush(); r.kids.append(XNode("w:noBreakHyphen"))
            case "\u{00AD}": flush(); r.kids.append(XNode("w:softHyphen"))
            case "\u{FFFC}", "\r": break
            default: word.unicodeScalars.append(c)
            }
        }
        flush()
        return r.kids.contains { $0.local != "rPr" } ? [r] : []
    }
}
