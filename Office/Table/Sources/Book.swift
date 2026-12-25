// Книга: листы, имена, общие строки. Лист, которого правка не коснулась, возвращается в файл теми же байтами.
import AppKit

struct DefName { var name: String, sheet: String? = nil, node: XNode, f: Formula? = nil }

final class Book {
    let pack: Pack
    var sheets: [Sheet] = []
    var names: [DefName] = []
    var wall: XNode? = nil                             // защита книги
    var styles: Styles
    var strings: [Str] = []
    private var plain: [String: Str] = [:], written = 0
    private(set) lazy var engine = Engine(self)
    var arrays: [Int: [Area]] = [:]
    var sliceParts: [String: String] = [:], slicerParts: [String: String] = [:]     // срезы: описание по имени, список по листу
    var pivotParts: [String: String] = [:], pivotSaved: [String: Int] = [:]          // часть сводной → её перечень значений; что уже записано
    private var byName: [String: Sheet] = [:], ids: [Int: Sheet] = [:]
    let main: String, stylePart: String?, stringPart: String?
    static let types = "application/vnd.openxmlformats-officedocument.spreadsheetml."

    /// Приставка «x:», которую ставят некоторые программы, убирается: дальше разметка у всех одинаковая
    static func bare(_ n: XNode) -> XNode {
        guard let i = n.name.firstIndex(of: ":") else { return n }
        let p = String(n.name[...i]), t = n.copy()
        t.walk { if $0.name.hasPrefix(p) { $0.name = String($0.name.dropFirst(p.count)) } }
        t.attrs = t.attrs.map { $0.k == "xmlns:" + p.dropLast() ? (k: "xmlns", v: $0.v) : $0 }
        return t
    }

    /// Строка без записанной высоты растёт под крупные буквы, как в Excel: иначе их верх срезан
    private func grow(_ s: Sheet) {
        var need: [Int32: Double] = [:]
        for r in s.d.rows.indices where s.d.rows[r].info?.h == nil {
            var most = 0.0
            for x in s.d.rows[r].cells where !x.blank {
                let v = need[x.s] ?? styles.look(Int(x.s)).size * 1.28
                need[x.s] = v
                most = max(most, v)
            }
            if most > s.d.defH + 1 { s.d.rows[r].info = (s.d.rows[r].info ?? RowInfo()).with { $0.h = (most * 4).rounded() / 4 } }
        }
    }
    init(_ p: Pack) throws {
        pack = p; main = p.main
        guard let raw = p.tree(main) else { throw FileError(T("Файл повреждён: ошибка в XML")) }
        let w = Book.bare(raw)
        if raw !== w { p.put(main, w) }
        stylePart = p.related(main, "styles"); stringPart = p.related(main, "sharedStrings")
        styles = Styles(stylePart.flatMap { p.tree($0) }.map { Book.bare($0) }, p.related(main, "theme").flatMap { p.tree($0) })
        Days.shift = w.first("workbookPr")?.flag("date1904") == true ? 1462 : 0
        if let s = stringPart, let d = p.bytes(s) { strings = Strings.read(d) }
        written = strings.count
        wall = w.first("workbookProtection")
        for n in w.first("sheets")?.elements ?? [] {
            guard let r = p.rel(main, n.rAttr("id")), r.kind == "worksheet" else { continue }          // листы-диаграммы остаются в файле, но не показываются
            let s = Sheet(n["name"] ?? "?", r.target)
            s.hidden = ["hidden", "veryHidden"].contains(n["state"] ?? ""); s.wasID = n["sheetId"] ?? ""; s.rid = r.id
            guard let d = p.bytes(r.target) else { throw FileError(T("Файл повреждён: ошибка в XML")) }
            s.d = try SheetReader(d, self).read()
            grow(s)
            readTables(s)
            readArts(s)
            readRemarks(s)
            s.saved = s.d.rev
            sheets.append(s)
        }
        guard !sheets.isEmpty else { throw FileError(T("В книге нет ни одного листа с ячейками")) }
        reindex()
        for n in w.first("definedNames")?.elements ?? [] {
            let own = n.int("localSheetId").flatMap { i in (w.first("sheets")?.elements ?? []).indices.contains(i) ? w.first("sheets")?.elements[i]["name"] : nil }
            names.append(DefName(name: n["name"] ?? "", sheet: own, node: n, f: (try? Lexer.read(n.innerText, Pos(0, 0), loc: false)).map { Formula.of($0) }))
        }
        for s in sheets { findArrays(s) }
        readPivots()
        readSlicers()
    }
    func reindex() {
        byName = [:]; ids = [:]
        for s in sheets { byName[s.name.lowercased()] = s; ids[s.id] = s }
    }
    func sheet(_ n: String) -> Sheet? { byName[n.lowercased()] }
    func byID(_ i: Int) -> Sheet? { ids[i] }
    func name(_ w: String, _ sheet: String) -> Formula? {
        let l = names.filter { $0.name.caseInsensitiveCompare(w) == .orderedSame }
        return (l.first { $0.sheet == sheet } ?? l.first { $0.sheet == nil })?.f
    }
    func findArrays(_ s: Sheet) {
        var l: [Area] = []
        for r in s.d.rows { for x in r.cells { if let a = x.f?.area { l.append(a) } } }
        arrays[s.id] = l.isEmpty ? nil : l
    }

    // MARK: «Умные» таблицы

    private func readTables(_ s: Sheet) {
        for n in s.d.shell.first("tableParts")?.elements ?? [] {
            guard let r = pack.rel(s.part, n.rAttr("id")), let raw = pack.tree(r.target) else { continue }
            let t = Book.bare(raw)
            guard let a = t["ref"].flatMap({ Area($0) }) else { continue }
            let i = t.first("tableStyleInfo")
            s.d.tables.append(TableArea(part: r.target, name: t["displayName"] ?? t["name"] ?? "", id: t.int("id") ?? 0, area: a, cols: t.first("tableColumns")?.elements.map { $0["name"] ?? "" } ?? [],
                                        head: (t.int("headerRowCount") ?? 1) > 0, totals: (t.int("totalsRowCount") ?? 0) > 0, style: i?["name"] ?? "", bands: i?.flag("showRowStripes") == true, firstCol: i?.flag("showFirstColumn") == true, lastCol: i?.flag("showLastColumn") == true))
            if let f = t.first("autoFilter"), var x = FilterIO.read(f) { x.table = r.target; s.d.tableFilters[r.target] = x }
        }
    }
    /// Таблица1[Столбец] → область
    func tableArea(_ w: String, _ s: Sheet, _ p: Pos) -> (Sheet, Area)? {
        let cut = w.firstIndex(of: "[") ?? w.endIndex, n = String(w[..<cut]).lowercased()
        var home: Sheet? = nil, t: TableArea? = nil
        if n.isEmpty { home = s; t = s.d.table(p.r, p.c) } else { for x in sheets { if let k = x.d.tables.first(where: { $0.name.lowercased() == n }) { home = x; t = k; break } } }
        guard let h = home, let k = t else { return nil }
        var spec = String(w[cut...])
        if spec.hasPrefix("["), spec.hasSuffix("]") { spec = String(spec.dropFirst().dropLast()) }
        var parts: [String] = [], cols: [String] = []
        if spec.contains("[") {
            var d = 0, cur = "", span = false
            for c in spec {
                if c == "[" { d += 1; if d == 1 { continue } }
                if c == "]" { d -= 1; if d == 0 { if cur.hasPrefix("#") { parts.append(cur.lowercased()) } else { cols.append(cur) }; cur = ""; continue } }
                if d == 0 { if c == ":" { span = true }; if c == "@" { parts.append("#this row") }; continue }
                cur.append(c)
            }
            if !span, cols.count > 1 { return nil }
        } else if spec.hasPrefix("#") { parts = [spec.lowercased()] } else if spec.hasPrefix("@") { parts = ["#this row"]; if spec.count > 1 { cols = [String(spec.dropFirst())] } } else if !spec.isEmpty { cols = [spec] }
        func col(_ c: String) -> Int? { let q = c.replacingOccurrences(of: "'", with: "").lowercased(); return k.cols.firstIndex { $0.lowercased().replacingOccurrences(of: "'", with: "") == q } }
        var c0 = k.area.c0, c1 = k.area.c1
        if let f = cols.first { guard let a = col(f), let b = col(cols.last ?? f) else { return nil }; c0 = k.area.c0 + min(a, b); c1 = k.area.c0 + max(a, b) }
        let top = k.area.r0 + (k.head ? 1 : 0), low = k.area.r1 - (k.totals ? 1 : 0)
        var r0 = top, r1 = low
        if parts.contains("#all") { r0 = k.area.r0; r1 = k.area.r1 } else {
            if parts.contains("#headers") { r0 = k.area.r0; r1 = parts.contains("#data") ? low : k.area.r0 }
            if parts.contains("#totals") { r1 = k.area.r1; r0 = parts.contains("#data") ? top : k.area.r1 }
            if parts.contains("#this row") { guard p.r >= top, p.r <= low else { return nil }; r0 = p.r; r1 = p.r }
        }
        return r0 <= r1 ? (h, Area(r0, c0, r1, c1)) : nil
    }

    // MARK: Цвета и шрифты для ленты

    func themeColor(_ n: String) -> RGBA { styles.theme(n) }
    func rgb(_ c: ColorSpec) -> RGBA { styles.rgb(c) }
    var major: String { styles.major }
    var minor: String { styles.minor }

    // MARK: Запись

    private func index(_ s: Str) -> Int {
        if s.at >= 0, s.at < strings.count, strings[s.at] === s { return s.at }
        if s.rich == nil {
            if plain.isEmpty { for x in strings where x.rich == nil && plain[x.s] == nil { plain[x.s] = x } }
            if let x = plain[s.s] { return x.at }
        }
        // Строка могла прийти из другой книги: у неё там свой номер
        let n = s.at < 0 ? s : Str(s.s, rich: s.rich)
        n.at = strings.count
        strings.append(n)
        if n.rich == nil { plain[n.s] = n }
        return n.at
    }

    func serialize(active: Int) throws -> Data {
        savePivots()
        saveSlicers()
        let before = pack.tree(main)
        var moved = false
        for s in sheets where s.dirty {
            saveRemarks(s)
            pack.put(s.part, bytes: SheetWriter(s, self).data { self.index($0) })
            for t in s.d.tables { saveTable(s, t) }
            saveArts(s)
            s.saved = s.d.rev; moved = true
        }
        saveChecks()
        if styles.changed || (moved && stylePart == nil) {
            let p = stylePart ?? "xl/styles.xml"
            pack.put(p, styles.tree.copy(), type: Book.types + "styles+xml")
            if stylePart == nil { pack.addRel(main, kind: "styles", target: p) }
        }
        if strings.count != written {
            let p = stringPart ?? "xl/sharedStrings.xml"
            pack.put(p, bytes: Strings.write(strings), type: Book.types + "sharedStrings+xml")
            pack.addRel(main, kind: "sharedStrings", target: p)
            written = strings.count
        }
        if let t = before?.copy() {
            // Порядок листов, их имена и видимость
            let list = t.ensure("sheets", before: ["functionGroups", "externalReferences", "definedNames", "calcPr"]), old = list.elements
            let foreign = old.filter { n in pack.rel(main, n.rAttr("id")).map { $0.kind != "worksheet" } ?? true }
            var out: [XNode] = []
            for s in sheets {
                let n = old.first { $0.rAttr("id") == s.rid }?.copy() ?? XNode("sheet", [(k: "name", v: s.name), (k: "sheetId", v: s.wasID), (k: "r:id", v: s.rid)])
                n["name"] = s.name
                if s.hidden { if n["state"] == nil || n["state"] == "visible" { n["state"] = "hidden" } } else { n["state"] = nil }
                out.append(n)
            }
            for f in foreign { out.insert(f, at: min(out.count, old.firstIndex { $0 === f } ?? out.count)) }
            list.kids = out
            if !names.isEmpty || t.first("definedNames") != nil {
                t.remove("definedNames")
                if !names.isEmpty {
                    let d = XNode("definedNames", [], names.compactMap { x -> XNode? in
                        let n = x.node.copy()
                        n["name"] = x.name; n["localSheetId"] = nil
                        if let own = x.sheet { guard let i = out.firstIndex(where: { $0["name"] == own }) else { return nil }; n["localSheetId"] = String(i) }
                        if let f = x.f { n.kids = [.textNode(f.text(Pos(0, 0), .file))] }
                        return n
                    })
                    t.insert(d, before: ["calcPr", "oleSize", "customWorkbookViews", "pivotCaches", "smartTagPr", "smartTagTypes", "webPublishing", "fileRecoveryPr", "webPublishObjects", "extLst"])
                }
            }
            t.remove("workbookProtection")
            if let q = wall { t.insert(q.copy(), before: ["bookViews", "sheets"]) }
            let v = t.ensure("bookViews", before: ["sheets"]).ensure("workbookView"), at = out.firstIndex { $0["name"] == (sheets.indices.contains(active) ? sheets[active].name : "") } ?? 0
            if (v.int("activeTab") ?? 0) != at { v["activeTab"] = at == 0 ? nil : String(at) }
            if Book.text(t) != before.map({ Book.text($0) }) { pack.put(main, t) }
        }
        // Порядок пересчёта Excel составит заново сам
        if moved, let c = pack.related(main, "calcChain") { pack.loosen(c) }
        return try pack.serialize()
    }
    private static func text(_ n: XNode) -> String { var s = ""; n.write(&s); return s }
    private func saveTable(_ s: Sheet, _ t: TableArea) {
        guard let raw = pack.tree(t.part) else { return }
        let n = Book.bare(raw).copy(), f = s.d.tableFilters[t.part]
        n["ref"] = t.area.text
        if !t.style.isEmpty { n.ensure("tableStyleInfo", before: ["extLst"])["name"] = t.style }
        if let l = n.first("tableColumns") {
            // Заголовок столбца в ячейке и в описании таблицы обязаны совпадать, иначе Excel сочтёт файл повреждённым
            for (i, c) in l.elements.enumerated() where i < t.cols.count { c["name"] = t.cols[i] }
        }
        if let x = f { n.set(FilterIO.write(x, n.first("autoFilter")), "autoFilter", ["autoFilter", "sortState", "tableColumns", "tableStyleInfo", "extLst"]) } else { n.remove("autoFilter") }
        if Book.text(n) != Book.text(raw) { pack.put(t.part, n) }
    }
    /// Новый пустой лист
    func addSheet(_ n: String, _ at: Int, like: Sheet? = nil) -> Sheet {
        let part = pack.free("xl/worksheets/sheet", "xml")
        pack.put(part, bytes: Data(Book.empty.utf8), type: Book.types + "worksheet+xml")
        pack.loosen(part)
        let s = Sheet(n, part)
        s.rid = pack.addRel(main, kind: "worksheet", target: part)
        var top = 0
        for x in pack.tree(main)?.first("sheets")?.elements ?? [] { top = max(top, x.int("sheetId") ?? 0) }
        for x in sheets { top = max(top, Int(x.wasID) ?? 0) }
        s.wasID = String(top + 1)
        if let l = like {
            s.d = l.d
            // Рисунки, примечания и таблицы привязаны к своему листу: их копия без отдельных частей файла невозможна
            let sh = l.d.shell.copy()
            for k in ["drawing", "legacyDrawing", "legacyDrawingHF", "tableParts", "controls", "oleObjects", "picture", "extLst", "pageSetup"] { sh.remove(k) }
            if let x = Sparks.twin(l.d.shell, l.name, s.name) { sh.kids.append(XNode("extLst", [], [x])) }
            s.d.shell = sh; s.d.tables = []; s.d.tableFilters = [:]; s.d.arts = []; s.d.artsRev = 0; s.d.pivots = l.d.pivots.filter { !$0.odd && !$0.foreign }.map { $0.twin() }
            s.d.remarks = l.d.remarks.map { r in var q = r; q.id = Remarks.guid(); q.replies = r.replies.map { var x = $0; x.id = Remarks.guid(); return x }; return q }
            s.d.remarksRev = s.d.remarks.isEmpty ? 0 : l.d.rev + 1
            s.d.links = s.d.links.filter { $0.value.rAttr("id") == nil }
        } else { s.d.shell = XNode.make(Book.empty) }
        s.d.touch()
        sheets.insert(s, at: min(max(0, at), sheets.count))
        reindex(); findArrays(s)
        return s
    }
    private static let empty = "<worksheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\" xmlns:r=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships\"><sheetViews><sheetView workbookViewId=\"0\"/></sheetViews><sheetFormatPr defaultRowHeight=\"15\"/><sheetData/><pageMargins left=\"0.7\" right=\"0.7\" top=\"0.75\" bottom=\"0.75\" header=\"0.3\" footer=\"0.3\"/></worksheet>"
}

/// Общие строки файла
enum Strings {
    static func read(_ d: Data) -> [Str] {
        var out: [Str] = []
        d.withUnsafeBytes { (p: UnsafeRawBufferPointer) -> Void in
            var s = Scan(p.bindMemory(to: UInt8.self))
            while let t = s.next() {
                guard t.open, s.isName("si") else { continue }
                let from = s.tag
                if t.empty { let x = Str(""); x.at = out.count; out.append(x); continue }
                // Обычная строка — один <t>. Всё сложнее (кусочки разного вида) хранится целиком
                var text = "", simple = true, n = 0
                while let k = s.next() {
                    if k.close, s.isName("si") { break }
                    if k.open { if s.isName("t") { n += 1; if !k.empty { text = s.text() } } else { simple = false } }
                }
                let x: Str
                if simple, n <= 1 { x = Str(text) } else {
                    var q = XParser(Data(p[from..<s.i]))
                    let node = (try? q.parse()).map { Book.bare($0) }
                    x = Str(node.map { Strings.words($0) } ?? text, rich: node)
                }
                x.at = out.count
                out.append(x)
            }
        }
        return out
    }
    static func words(_ n: XNode) -> String { n.elements.reduce("") { $0 + ($1.local == "t" ? $1.innerText : ($1.local == "r" ? $1.first("t")?.innerText ?? "" : "")) } }
    static func write(_ l: [Str]) -> Data {
        var s = "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?>\r\n<sst xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\" uniqueCount=\"\(l.count)\">"
        for x in l { if let r = x.rich { r.write(&s) } else { item(x.s, &s, "si") } }
        s += "</sst>"
        return Data(s.utf8)
    }
    static func item(_ t: String, _ s: inout String, _ tag: String) {
        let gap = t.first.map { $0.isWhitespace } == true || t.last.map { $0.isWhitespace } == true || t.contains("\n") || t.contains("  ")
        s += "<" + tag + "><t" + (gap ? " xml:space=\"preserve\">" : ">")
        XNode.escape(t, attr: false, &s)
        s += "</t></" + tag + ">"
    }
}

/// Быстрый проход по XML: без дерева, прямо по байтам
struct Scan {
    let b: UnsafeBufferPointer<UInt8>
    var i = 0
    private(set) var tag = 0, name = (0, 0)
    private var keys: [(Int, Int)] = [], vals: [(Int, Int)] = []
    init(_ p: UnsafeBufferPointer<UInt8>, _ at: Int = 0) { b = p; i = at }

    /// Следующий тег. Свойства читаются через attr
    mutating func next() -> (open: Bool, close: Bool, empty: Bool)? {
        let n = b.count
        while true {
            while i < n, b[i] != 60 { i += 1 }
            guard i + 1 < n else { return nil }
            if b[i + 1] == 33 || b[i + 1] == 63 {
                // Примечания, CDATA и служебные записи
                if i + 3 < n, b[i + 1] == 33, b[i + 2] == 45 { i += 4; while i + 2 < n, !(b[i] == 45 && b[i + 1] == 45 && b[i + 2] == 62) { i += 1 }; i += 3 } else { while i < n, b[i] != 62 { i += 1 }; i += 1 }
                continue
            }
            break
        }
        tag = i
        i += 1
        let close = b[i] == 47
        if close { i += 1 }
        var s = i
        while i < n, b[i] != 62, b[i] != 47, b[i] > 32 { if b[i] == 58 { s = i + 1 }; i += 1 }
        name = (s, i)
        keys.removeAll(keepingCapacity: true); vals.removeAll(keepingCapacity: true)
        while i < n {
            while i < n, b[i] <= 32 { i += 1 }
            guard i < n else { return nil }
            if b[i] == 62 { i += 1; return (!close, close, false) }
            if b[i] == 47 { i += 2; return (!close, close, true) }
            let k = i
            while i < n, b[i] != 61, b[i] > 32 { i += 1 }
            let e = i
            while i < n, b[i] != 34, b[i] != 39 { i += 1 }
            guard i < n else { return nil }
            let q = b[i]
            i += 1
            let v = i
            while i < n, b[i] != q { i += 1 }
            keys.append((k, e)); vals.append((v, i))
            i += 1
        }
        return nil
    }
    func same(_ r: (Int, Int), _ s: StaticString) -> Bool {
        guard r.1 - r.0 == s.utf8CodeUnitCount else { return false }
        for k in 0..<s.utf8CodeUnitCount where b[r.0 + k] != s.utf8Start[k] { return false }
        return true
    }
    func isName(_ s: StaticString) -> Bool { same(name, s) }
    func attr(_ s: StaticString) -> (Int, Int)? { for k in keys.indices where same(keys[k], s) { return vals[k] }; return nil }
    func int(_ r: (Int, Int)?) -> Int? {
        guard let r = r, r.1 > r.0 else { return nil }
        var v = 0
        for k in r.0..<r.1 { let c = b[k]; guard c >= 48, c <= 57, k - r.0 < 18 else { return nil }; v = v * 10 + Int(c) - 48 }
        return v
    }
    func string(_ r: (Int, Int)) -> String {
        guard r.1 > r.0 else { return "" }
        var plain = true
        for k in r.0..<r.1 where b[k] == 38 || b[k] == 13 || b[k] == 95 { plain = false; break }
        let raw = String(decoding: UnsafeBufferPointer(rebasing: b[r.0..<r.1]), as: UTF8.self)
        return plain ? raw : Scan.plain(raw)
    }
    static func plain(_ s: String) -> String {
        var o = s.replacingOccurrences(of: "\r\n", with: "\n")
        if o.contains("&") {
            var out = "", rest = o[...]
            while let a = rest.firstIndex(of: "&") {
                out += rest[..<a]
                guard let z = rest[a...].firstIndex(of: ";"), rest.distance(from: a, to: z) < 12 else { out += "&"; rest = rest[rest.index(after: a)...]; continue }
                let w = rest[rest.index(after: a)..<z]
                switch w {
                case "amp": out += "&"
                case "lt": out += "<"
                case "gt": out += ">"
                case "quot": out += "\""
                case "apos": out += "'"
                default:
                    let c = w.hasPrefix("#x") || w.hasPrefix("#X") ? UInt32(w.dropFirst(2), radix: 16) : (w.hasPrefix("#") ? UInt32(w.dropFirst()) : nil)
                    if let u = c.flatMap({ UnicodeScalar($0) }) { out.unicodeScalars.append(u) }
                }
                rest = rest[rest.index(after: z)...]
            }
            o = out + rest
        }
        // Excel пишет так переводы строки, пришедшие из других программ
        if o.contains("_x000D_") { o = o.replacingOccurrences(of: "_x000D_", with: "") }
        return o
    }
    /// Текст от конца открывающего тега до следующего «<»
    mutating func text() -> String {
        let s = i
        while i < b.count, b[i] != 60 { i += 1 }
        // <![CDATA[…]]>
        if i + 9 < b.count, b[i + 1] == 33, b[i + 2] == 91 {
            let f = i + 9
            var k = f
            while k + 2 < b.count, !(b[k] == 93 && b[k + 1] == 93 && b[k + 2] == 62) { k += 1 }
            i = k + 3
            return String(decoding: UnsafeBufferPointer(rebasing: b[f..<k]), as: UTF8.self)
        }
        return string((s, i))
    }
    /// Число прямо из байтов
    mutating func double() -> Double? {
        while i < b.count, b[i] <= 32 { i += 1 }
        let s = i
        while i < b.count, b[i] != 60 { i += 1 }
        guard i > s else { return nil }
        // Короткие целые — самый частый случай
        if i - s < 16 {
            var v = 0, k = s
            let neg = b[s] == 45
            if neg { k += 1 }
            var ok = k < i
            while k < i { let c = b[k]; if c < 48 || c > 57 { ok = false; break }; v = v * 10 + Int(c) - 48; k += 1 }
            if ok { return Double(neg ? -v : v) }
        }
        return Double(String(decoding: UnsafeBufferPointer(rebasing: b[s..<i]), as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines))
    }
}

enum FilterIO {
    static func read(_ n: XNode) -> Filter? {
        guard let a = n["ref"].flatMap({ Area($0) }) else { return nil }
        var f = Filter(area: a)
        for c in n.all("filterColumn") {
            guard let i = c.int("colId"), let r = c.elements.first else { continue }
            if r.local == "filters", r.elements.allSatisfy({ $0.local == "filter" }) { f.rules[i] = .values(Set(r.elements.compactMap { $0["val"] }), blank: r.flag("blank") == true) }
            else if r.local == "colorFilter", c["hiddenButton"] == nil, let d = r.int("dxfId") { f.rules[i] = .tone(dxf: d, font: r.flag("cellColor") == false) }
            else if r.local == "customFilters", c["hiddenButton"] == nil {
                let ops = ["equal": "=", "notEqual": "<>", "greaterThan": ">", "greaterThanOrEqual": ">=", "lessThan": "<", "lessThanOrEqual": "<="]
                f.rules[i] = .test(r.elements.map { (op: ops[$0["operator"] ?? "equal"] ?? "=", v: $0["val"] ?? "") }, and: r.flag("and") == true)
            } else { f.rules[i] = .raw(c) }
        }
        return f
    }
    static func write(_ f: Filter, _ old: XNode?) -> XNode {
        let n = old?.copy() ?? XNode("autoFilter")
        n["ref"] = f.area.text
        n.remove("filterColumn")
        var l: [XNode] = []
        for (i, r) in f.rules.sorted(by: { $0.key < $1.key }) {
            let id = [(k: "colId", v: String(i))]
            switch r {
            case .tone(let d, let font): l.append(XNode("filterColumn", id, [XNode("colorFilter", [(k: "dxfId", v: String(d))] + (font ? [(k: "cellColor", v: "0")] : []))]))
            case .raw(let x): let c = x.copy(); c["colId"] = String(i); l.append(c)
            case .values(let s, let blank): l.append(XNode("filterColumn", id, [XNode("filters", blank ? [(k: "blank", v: "1")] : [], s.sorted().map { XNode("filter", [(k: "val", v: $0)]) })]))
            case .test(let t, let and):
                let ops = ["=": "equal", "<>": "notEqual", ">": "greaterThan", ">=": "greaterThanOrEqual", "<": "lessThan", "<=": "lessThanOrEqual"]
                l.append(XNode("filterColumn", id, [XNode("customFilters", and ? [(k: "and", v: "1")] : [], t.map { x in XNode("customFilter", (x.op == "=" ? [] : [(k: "operator", v: ops[x.op] ?? "equal")]) + [(k: "val", v: x.v)]) })]))
            }
        }
        n.kids.insert(contentsOf: l, at: 0)
        return n
    }
}
