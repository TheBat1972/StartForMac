// Чтение и запись листа. Ячейки читаются прямо из байтов: сотни тысяч строк открываются без дерева XML.
import Foundation

struct SheetReader {
    private let data: Data, book: Book
    init(_ d: Data, _ b: Book) { data = d; book = b }
    private static func find(_ d: Data, _ s: String, back: Bool = false) -> Range<Data.Index>? { d.range(of: Data(s.utf8), options: back ? .backwards : []) }

    func read() throws -> SheetData {
        var d = SheetData()
        guard let at = SheetReader.find(data, "sheetData") else { throw FileError(T("Файл повреждён: ошибка в XML")) }
        // От «<» до «>» открывающего тега
        var a = at.lowerBound, z = at.upperBound
        while a > data.startIndex, data[a] != 60 { a -= 1 }
        while z < data.endIndex, data[z] != 62 { z += 1 }
        guard z < data.endIndex else { throw FileError(T("Файл повреждён: ошибка в XML")) }
        let empty = data[z - 1] == 47
        var end = z + 1
        if !empty {
            guard let e = SheetReader.find(data, "sheetData>", back: true), e.lowerBound > z else { throw FileError(T("Файл повреждён: ошибка в XML")) }
            end = e.upperBound
        }
        var p = XParser(data[data.startIndex..<a] + Data("<sheetData/>".utf8) + data[end..<data.endIndex])
        let shell = Book.bare(try p.parse())
        // Без приставки пустой тег остаётся как есть, с приставкой его имя уже такое
        d.shell = shell
        if !empty { cells(z + 1 - data.startIndex, end - data.startIndex, &d) }
        properties(shell, &d)
        d.touch()
        return d
    }

    private func cells(_ from: Int, _ to: Int, _ d: inout SheetData) {
        let strings = book.strings
        var shared: [Int: Formula] = [:]
        data.withUnsafeBytes { (raw: UnsafeRawBufferPointer) -> Void in
            var s = Scan(raw.bindMemory(to: UInt8.self), from), r = -1, c = -1
            while let t = s.next(), s.tag < to {
                if t.close { continue }
                if s.isName("row") {
                    r = (s.int(s.attr("r")) ?? r + 2) - 1
                    c = -1
                    guard r >= 0, r < maxRow else { return }
                    d.reach(r)
                    let i = RowInfo()
                    if let h = s.attr("ht") { i.h = Double(s.string(h)) }
                    i.custom = s.int(s.attr("customHeight")) == 1
                    i.hidden = s.int(s.attr("hidden")) == 1 || s.attr("hidden").map { s.string($0) == "true" } == true
                    if s.int(s.attr("customFormat")) == 1, let k = s.int(s.attr("s")) { i.s = k }
                    for k: StaticString in ["outlineLevel", "collapsed", "thickTop", "thickBot"] { if let v = s.attr(k) { i.extra.append((k: k.description, v: s.string(v))) } }
                    if !i.plain { d.rows[r].info = i }
                    continue
                }
                guard s.isName("c"), r >= 0 else { continue }
                c += 1
                if let a = s.attr("r") {
                    var k = 0
                    for j in a.0..<a.1 { let u = s.b[j]; if u < 65 { break }; k = k * 26 + Int(u & 0x5F) - 64 }
                    if k > 0, k <= maxCol { c = k - 1 }
                }
                let kind = s.attr("t").map { s.string($0) } ?? "n", style = s.int(s.attr("s")) ?? 0, cm = s.attr("cm").map { s.string($0) }
                var x = Cell(c, style)
                if !t.empty {
                    while let k = s.next() {
                        if k.close, s.isName("c") { break }
                        guard k.open else { continue }
                        if s.isName("v"), !k.empty {
                            switch kind {
                            case "s": let q = number(&s); if let i = s.int(q), i < strings.count { x.v = .text(strings[i]) }
                            case "str": x.v = .str(s.text())
                            case "b": let w = s.text(); x.v = .bool(w == "1" || w == "true")
                            case "e": x.v = .err(Err.of(s.text()) ?? .value)
                            case "d": let w = s.text(); x.v = Typed.read(String(w.prefix(19)))?.value ?? .str(w)
                            default: if let v = s.double() { x.v = .num(v) }
                            }
                        } else if s.isName("is"), !k.empty { x.v = .text(inline(&s, raw)) } else if s.isName("f") {
                            x.f = formula(&s, k.empty, Pos(r, c), &shared, cm)
                        }
                    }
                }
                let n = d.rows[r].cells.count
                if n == 0 || d.rows[r].cells[n - 1].c < x.c { d.rows[r].cells.append(x) } else { d.set(r, c, x) }
            }
        }
    }
    private func number(_ s: inout Scan) -> (Int, Int) {
        while s.i < s.b.count, s.b[s.i] <= 32 { s.i += 1 }
        let a = s.i
        while s.i < s.b.count, s.b[s.i] >= 48, s.b[s.i] <= 57 { s.i += 1 }
        return (a, s.i)
    }
    private func inline(_ s: inout Scan, _ raw: UnsafeRawBufferPointer) -> Str {
        let from = s.tag
        var text = "", rich = false
        while let k = s.next() {
            if k.close, s.isName("is") { break }
            if k.open { if s.isName("t") { if !k.empty { text += s.text() } } else if s.isName("r") { rich = true } }
        }
        guard rich else { return Str(text) }
        var p = XParser(Data(raw[from..<s.i]))
        guard let n = (try? p.parse()).map({ Book.bare($0) }) else { return Str(text) }
        n.name = "si"
        return Str(Strings.words(n), rich: n)
    }
    private func formula(_ s: inout Scan, _ empty: Bool, _ p: Pos, _ shared: inout [Int: Formula], _ cm: String?) -> Formula? {
        let kind = s.attr("t").map { s.string($0) } ?? "", si = s.int(s.attr("si")), ref = s.attr("ref").flatMap { Area(s.string($0)) }
        let extra: [(k: String, v: String)] = kind == "dataTable" ? (["t", "ref", "dt2D", "dtr", "r1", "r2", "del1", "del2", "ca"] as [StaticString]).compactMap { k in s.attr(k).map { (k: k.description, v: s.string($0)) } } : []
        let text = empty ? "" : s.text()
        if kind == "shared", text.isEmpty { return si.flatMap { shared[$0] } }
        if kind == "dataTable" { let f = Formula([.raw(text)]); f.extra = extra; return f }
        guard !text.isEmpty else { return nil }
        let toks = (try? Lexer.read(text, p, loc: false)) ?? [.raw(text)]
        if kind == "array", let a = ref { let f = Formula(toks, area: a); f.cm = cm; return f }
        let f = Formula.of(toks)
        if kind == "shared", let i = si { shared[i] = f }
        return f
    }

    private func properties(_ n: XNode, _ d: inout SheetData) {
        if let f = n.first("sheetFormatPr") { d.defH = f.dbl("defaultRowHeight") ?? 15; d.defW = f.dbl("defaultColWidth") ?? f.dbl("baseColWidth").map { $0 + 5.0 / 7 } }
        for c in n.first("cols")?.elements ?? [] {
            guard let a = c.int("min"), let b = c.int("max"), a > 0, b >= a else { continue }
            var x = ColInfo(a: a - 1, b: min(b, maxCol) - 1, w: c.dbl("width"), hidden: c.flag("hidden") == true, s: c.int("style") ?? 0)
            x.extra = c.attrs.filter { ["outlineLevel", "collapsed", "bestFit", "customWidth", "phonetic"].contains($0.k) }
            d.cols.append(x)
        }
        d.cols.sort { $0.a < $1.a }
        d.merges = n.first("mergeCells")?.elements.compactMap { $0["ref"].flatMap { Area($0) } } ?? []
        d.filter = n.first("autoFilter").flatMap { FilterIO.read($0) }
        for l in n.first("hyperlinks")?.elements ?? [] { if let a = l["ref"].flatMap({ Area($0) }) { d.links[a] = l } }
        if let v = n.first("sheetViews")?.first("sheetView") {
            d.grid = v.flag("showGridLines") ?? true
            if let p = v.first("pane"), ["frozen", "frozenSplit"].contains(p["state"] ?? "") { d.freeze = Pos(p.int("ySplit") ?? 0, p.int("xSplit") ?? 0) }
        }
    }
}

struct SheetWriter {
    private let s: Sheet, d: SheetData, book: Book
    init(_ x: Sheet, _ b: Book) { s = x; d = x.d; book = b }
    private static let order = ["sheetPr", "dimension", "sheetViews", "sheetFormatPr", "cols", "sheetData", "sheetCalcPr", "sheetProtection", "protectedRanges", "scenarios", "autoFilter", "sortState", "dataConsolidate", "customSheetViews", "mergeCells", "phoneticPr",
        "conditionalFormatting", "dataValidations", "hyperlinks", "printOptions", "pageMargins", "pageSetup", "headerFooter", "rowBreaks", "colBreaks", "customProperties", "cellWatches", "ignoredErrors", "smartTags", "drawing", "legacyDrawing", "legacyDrawingHF", "picture", "oleObjects", "controls", "webPublishItems", "tableParts", "extLst"]

    static func num(_ v: Double) -> String {
        if v == v.rounded(), abs(v) < 1e15 { return String(Int64(v)) }
        return "\(v)"
    }
    func data(_ index: (Str) -> Int) -> Data {
        let n = shell()
        var head = ""
        n.write(&head)
        let cut = head.range(of: "<sheetData/>") ?? head.range(of: "<sheetData />"), tail = cut.map { String(head[$0.upperBound...]) } ?? "</worksheet>"
        var o = "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?>\r\n" + (cut.map { String(head[..<$0.lowerBound]) } ?? head)
        o.reserveCapacity(d.rows.count * 200)
        o += "<sheetData>"
        for (r, row) in d.rows.enumerated() {
            if row.cells.isEmpty, row.info == nil { continue }
            o += "<row r=\""; o += String(r + 1); o += "\""
            if let i = row.info {
                if i.s >= 0 { o += " s=\"\(i.s)\" customFormat=\"1\"" }
                if let h = i.h { o += " ht=\"\(SheetWriter.num(h))\"" }
                if i.custom { o += " customHeight=\"1\"" }
                if i.hidden { o += " hidden=\"1\"" }
                for e in i.extra { o += " \(e.k)=\"\(e.v)\"" }
            }
            if row.cells.isEmpty { o += "/>"; continue }
            o += ">"
            for x in row.cells { cell(x, r, &o, index) }
            o += "</row>"
        }
        o += "</sheetData>"
        o += tail
        return Data(o.utf8)
    }
    private func cell(_ x: Cell, _ r: Int, _ o: inout String, _ index: (Str) -> Int) {
        let c = Int(x.c)
        if x.blank, x.s == 0, d.rows[r].info?.s ?? -1 < 0, d.colStyle(c) == 0 { return }
        o += "<c r=\""; o += A1.col(c); o += String(r + 1); o += "\""
        if x.s != 0 { o += " s=\""; o += String(x.s); o += "\"" }
        var v = ""
        switch x.v {
        case .empty: break
        case .num(let n): v = SheetWriter.num(n)
        case .bool(let b): o += " t=\"b\""; v = b ? "1" : "0"
        case .err(let e): o += " t=\"e\""; v = e.text
        case .text(let t):
            if x.f != nil { o += " t=\"str\""; XNode.escape(t.s, attr: false, &v) } else { o += " t=\"s\""; v = String(index(t)) }
        }
        if let k = x.f?.cm { o += " cm=\"\(k)\"" }
        if x.f == nil, v.isEmpty { if case .text = x.v {} else { o += "/>"; return } }
        o += ">"
        if let f = x.f {
            o += "<f"
            if let a = f.area { o += " t=\"array\" ref=\"\(a.text)\"" }
            for e in f.extra { o += " \(e.k)=\"\(e.v)\"" }
            let t = f.text(Pos(r, c), .file)
            if t.isEmpty { o += "/>" } else { o += ">"; XNode.escape(t, attr: false, &o); o += "</f>" }
        }
        if !v.isEmpty || x.f == nil { o += "<v>"; o += v; o += "</v>" }
        o += "</c>"
    }
    private func shell() -> XNode {
        let n = d.shell.copy()
        func put(_ x: XNode?, _ k: String) { n.set(x, k, SheetWriter.order) }
        if let u = d.used { put(XNode("dimension", [(k: "ref", v: u.text)]), "dimension") }
        put(d.cols.isEmpty ? nil : XNode("cols", [], d.cols.map { c -> XNode in
            let x = XNode("col", [(k: "min", v: String(c.a + 1)), (k: "max", v: String(c.b + 1))])
            x["width"] = SheetWriter.num(c.w ?? d.defW ?? 9.140625)
            if c.s != 0 { x["style"] = String(c.s) }
            if c.hidden { x["hidden"] = "1" }
            for e in c.extra where x[e.k] == nil { x[e.k] = e.v }
            if c.w != nil { x["customWidth"] = "1" }
            return x
        }), "cols")
        put(d.merges.isEmpty ? nil : XNode("mergeCells", [(k: "count", v: String(d.merges.count))], d.merges.map { XNode("mergeCell", [(k: "ref", v: $0.text)]) }), "mergeCells")
        put(d.filter.map { FilterIO.write($0, n.first("autoFilter")) }, "autoFilter")
        put(d.links.isEmpty ? nil : XNode("hyperlinks", [], d.links.sorted { ($0.key.r0, $0.key.c0) < ($1.key.r0, $1.key.c0) }.map { a, l -> XNode in let x = l.copy(); x["ref"] = a.text; return x }), "hyperlinks")
        let v = n.ensure("sheetViews", before: Array(SheetWriter.order.dropFirst(3))).ensure("sheetView")
        if v["workbookViewId"] == nil { v["workbookViewId"] = "0" }
        v["showGridLines"] = d.grid ? nil : "0"
        let old = v.first("pane"), was = old.map { Pos($0.int("ySplit") ?? 0, $0.int("xSplit") ?? 0) } ?? Pos(0, 0), frozen = old.map { ["frozen", "frozenSplit"].contains($0["state"] ?? "") } ?? true
        if was != d.freeze, frozen || d.freeze != Pos(0, 0) {
            v.remove("pane")
            v.kids.removeAll { $0.local == "selection" }
            if d.freeze != Pos(0, 0) {
                let f = d.freeze, side = f.r > 0 && f.c > 0 ? "bottomRight" : (f.r > 0 ? "bottomLeft" : "topRight"), p = XNode("pane")
                if f.c > 0 { p["xSplit"] = String(f.c) }
                if f.r > 0 { p["ySplit"] = String(f.r) }
                p["topLeftCell"] = f.text; p["activePane"] = side; p["state"] = "frozen"
                v.kids.insert(p, at: 0)
                v.kids.insert(XNode("selection", [(k: "pane", v: side)]), at: 1)
            }
        }
        return n
    }
}
