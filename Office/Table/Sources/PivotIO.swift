// Сводная таблица в файле: описание самой таблицы и перечень значений полей. Записи не хранятся — Excel берёт их из листа при открытии.
import AppKit

extension Book {
    private static let mainNS = "http://schemas.openxmlformats.org/spreadsheetml/2006/main"

    // MARK: Чтение

    func readPivots() {
        let entries = pack.tree(main).map { Book.bare($0) }?.first("pivotCaches")?.elements ?? []
        for s in sheets {
            for r in pack.rels(s.part) where r.kind == "pivotTable" && !r.external {
                guard let t = pack.tree(r.target).map({ Book.bare($0) }), let ref = t.first("location")?["ref"].flatMap({ Area($0) }) else { continue }
                var p = Pivot()
                p.name = t["name"] ?? ""; p.part = r.target; p.area = ref
                p.cache = pack.rels(r.target).first { $0.kind == "pivotCacheDefinition" }?.target ?? ""
                p.cacheID = entries.first { pack.rel(main, $0.rAttr("id"))?.target == p.cache }?.int("cacheId") ?? t.int("cacheId") ?? 0
                pivotParts[p.part] = p.cache
                read(t, pack.tree(p.cache).map { Book.bare($0) }, &p)
                if !p.odd, !p.foreign, let q = pivotArea(p), q.area.high <= 100_000, let o = try? pivot(p), o.high == p.area.high, o.wide == p.area.wide {
                    p.body = o.body; p.heads = o.heads; p.lines = o.lines; p.sides = o.sides
                } else {
                    for i in 0..<p.heads { p.lines[p.body + i] = .head }
                    if p.grandRow, p.area.high > p.body + p.heads + 1 { p.lines[p.area.high - 1] = .grand }
                }
                s.d.pivots.append(p)
            }
        }
    }
    private func read(_ t: XNode, _ cache: XNode?, _ p: inout Pivot) {
        guard let c = cache, let src = c.first("cacheSource"), src["type"] == "worksheet", let w = src.first("worksheetSource"), w.rAttr("id") == nil else { p.odd = true; return }
        if let n = w["name"] { p.source = n } else if let a = w["ref"].flatMap({ Area($0) }), let s = w["sheet"].flatMap({ sheet($0) }) { p.source = ChartSpec.address(s, a) } else { p.odd = true }
        let fields = c.first("cacheFields")?.elements ?? [], table = t.first("pivotFields")?.elements ?? []
        let pages = t.first("pageFields")?.elements ?? []
        if !pages.isEmpty {
            // Фильтры стоят над таблицей, через пустую строку от неё
            if t["pageOverThenDown"] == "1" || (t.int("pageWrap") ?? 0) > 0 || p.area.r0 < pages.count + 1 { p.odd = true } else { p.body = pages.count + 1; p.area = Area(p.area.r0 - p.body, p.area.c0, p.area.r1, max(p.area.c1, p.area.c0 + 1)) }
        }
        p.heads = max(1, t.first("location")?.int("firstDataRow") ?? 1)
        p.grandRow = t.flag("colGrandTotals") ?? true; p.grandCol = t.flag("rowGrandTotals") ?? true
        p.subtotals = true
        if t.flag("dataOnRows") == true || fields.contains(where: { $0["formula"] != nil }) || t.first("calculatedItems") != nil || t.first("filters") != nil { p.odd = true }
        guard fields.count == table.count else { p.odd = true; return }
        func axis(_ i: Int) -> PivotAxis? {
            guard fields.indices.contains(i) else { p.odd = true; return nil }
            let f = table[i], q = fields[i]
            var a = PivotAxis(q["name"] ?? "")
            var keys = (q.first("sharedItems")?.elements ?? []).map { PivotItems.key(Book.item($0)) }
            if let g = q.first("fieldGroup") {
                let r = g.first("rangePr")
                guard g.int("base") ?? i == i, g["par"] == nil, let k = PivotGroup(rawValue: r?["groupBy"] ?? "range"), k != .none, g.first("discretePr") == nil else { p.odd = true; return a }
                a.group = k
                let names = g.first("groupItems")?.elements.map { $0["v"] ?? "" } ?? []
                keys = names.indices.map { j in j == 0 || j == names.count - 1 ? "" : (k == .years ? "y" + names[j] : "g" + String(j)) }
            }
            for x in f.first("items")?.elements ?? [] where x.flag("h") == true { if let k = x.int("x"), keys.indices.contains(k), !keys[k].isEmpty { a.hidden.insert(keys[k]) } }
            a.down = f["sortType"] == "descending"
            if let v = f.first("autoSortScope")?.descend("x")?.int("v") { a.by = v }
            if f.flag("compact") ?? true || f.flag("outline") ?? true { p.foreign = true }
            if f.flag("insertBlankRow") == true { p.foreign = true }
            return a
        }
        let rows = t.first("rowFields")?.elements.compactMap { $0.int("x") } ?? [], cols = t.first("colFields")?.elements.compactMap { $0.int("x") } ?? []
        if rows.contains(-2) || (cols.contains(-2) && cols.last != -2) { p.odd = true }
        p.rows = rows.filter { $0 >= 0 }.compactMap { axis($0) }
        p.cols = cols.filter { $0 >= 0 }.compactMap { axis($0) }
        for q in pages {
            guard let i = q.int("fld"), var a = axis(i) else { p.odd = true; continue }
            // Выбрано одно значение: остальные считаются убранными
            if let k = q.int("item"), let l = table[i].first("items")?.elements, l.indices.contains(k), let x = l[k].int("x") {
                let all = (fields[i].first("sharedItems")?.elements ?? []).map { PivotItems.key(Book.item($0)) }
                for (j, v) in all.enumerated() where j != x { a.hidden.insert(v) }
            }
            p.filters.append(a)
        }
        for (i, f) in table.enumerated() where f["axis"] == nil && f.first("items")?.elements.contains(where: { $0.flag("h") == true }) == true {
            let was = p.foreign
            if let a = axis(i) { p.quiet.append(a) }
            p.foreign = was
        }
        for i in (rows.dropLast() + cols.filter { $0 >= 0 }.dropLast()) where i >= 0 && table.indices.contains(i) { if table[i].flag("defaultSubtotal") == false { p.subtotals = false } }
        for d in t.first("dataFields")?.elements ?? [] {
            guard let i = d.int("fld"), fields.indices.contains(i), let f = PivotFn(rawValue: d["subtotal"] ?? "sum") else { p.odd = true; continue }
            var v = PivotValue(fields[i]["name"] ?? "", f)
            if let s = d["showDataAs"], s != "normal" { if let k = PivotShow(rawValue: s) { v.show = k } else { p.odd = true } }
            if let n = d["name"], n != v.shown { v.title = n }
            if v.show == .normal, let k = d.int("numFmtId"), k != 0 { v.code = styles.formatCode(k) }
            p.values.append(v)
        }
    }
    /// Значение из перечня
    private static func item(_ n: XNode) -> Value {
        let v = n["v"] ?? ""
        switch n.local {
        case "s": return .str(v)
        case "n": return .num(Double(v) ?? 0)
        case "b": return .bool(v == "1" || v == "true")
        case "e": return Err.of(v).map { .err($0) } ?? .str(v)
        case "d":
            let q = v.split(whereSeparator: { "-T:Z".contains($0) }).compactMap { Double($0) }
            guard q.count >= 3 else { return .str(v) }
            let t = q.count >= 6 ? q[3] * 3600 + q[4] * 60 + q[5] : 0
            return .num(Double(Days.serial(Int(q[0]), Int(q[1]), Int(q[2]))) + t / 86400)
        default: return .empty
        }
    }

    // MARK: Запись

    /// Сводные, изменённые с прошлого сохранения, записываются заново; удалённые уходят из файла
    func savePivots() {
        for s in sheets { for i in s.d.pivots.indices where s.d.pivots[i].stamp != 0 && pivotSaved[s.d.pivots[i].part] != s.d.pivots[i].stamp { write(s, i) } }
        let live = sheets.flatMap { $0.d.pivots }, caches = Set(live.map { $0.cache })
        if pivotParts.isEmpty { return }
        for (part, cache) in pivotParts {
            let on = live.contains { $0.part == part }, held = caches.contains(cache)
            pack.keep(part, on)
            if !cache.isEmpty { pack.keep(cache, held); for r in pack.rels(cache) where !r.external { pack.keep(r.target, held) } }
        }
        guard let t = pack.tree(main)?.copy() else { return }
        var l = t.first("pivotCaches")?.elements ?? []
        let known = Set(pivotParts.values)
        l.removeAll { n in pack.rel(main, n.rAttr("id")).map { known.contains($0.target) && !caches.contains($0.target) } ?? false }
        var done = Set(l.compactMap { pack.rel(main, $0.rAttr("id"))?.target })
        for p in live where !p.cache.isEmpty && done.insert(p.cache).inserted {
            l.append(XNode("pivotCache", [(k: "cacheId", v: String(p.cacheID)), (k: "xmlns:r", v: "http://schemas.openxmlformats.org/officeDocument/2006/relationships"), (k: "r:id", v: pack.addRel(main, kind: "pivotCacheDefinition", target: p.cache))]))
        }
        t.remove("pivotCaches")
        if !l.isEmpty { t.insert(XNode("pivotCaches", [], l), before: ["smartTagPr", "smartTagTypes", "webPublishing", "fileRecoveryPr", "webPublishObjects", "extLst"]) }
        pack.put(main, t)
    }
    private func write(_ s: Sheet, _ i: Int) {
        var p = s.d.pivots[i]
        if p.odd || p.foreign { patch(&p); s.d.pivots[i] = p; pivotSaved[p.part] = p.stamp; return }
        guard let o = try? pivot(p) else { patch(&p); s.d.pivots[i] = p; pivotSaved[p.part] = p.stamp; return }
        if !p.own || p.part.isEmpty {
            // Первая запись — всегда в новые части: прежний перечень мог быть общим у нескольких сводных
            p.own = true
            p.part = pack.free("xl/pivotTables/pivotTable", "xml"); pack.put(p.part, XNode("pivotTableDefinition"), type: Book.types + "pivotTable+xml")
            p.cache = pack.free("xl/pivotCache/pivotCacheDefinition", "xml"); pack.put(p.cache, XNode("pivotCacheDefinition"), type: Book.types + "pivotCacheDefinition+xml")
            pack.addRel(s.part, kind: "pivotTable", target: p.part); pack.addRel(p.part, kind: "pivotCacheDefinition", target: p.cache)
            let used = (pack.tree(main)?.first("pivotCaches")?.elements ?? []).compactMap { $0.int("cacheId") } + sheets.flatMap { $0.d.pivots.map { $0.cacheID } }
            p.cacheID = (used.max() ?? 0) + 1
            pivotParts[p.part] = p.cache
        }
        pack.put(p.cache, cacheNode(p, o))
        pack.put(p.part, tableNode(p, o))
        s.d.pivots[i] = p
        pivotSaved[p.part] = p.stamp
    }
    /// Чужая сводная: в файле меняется только место и адрес исходных данных
    private func patch(_ p: inout Pivot) {
        guard let t = pack.tree(p.part)?.copy() else { return }
        t.descend("location")?["ref"] = Area(p.area.r0 + p.body, p.area.c0, p.area.r1, p.area.c1).text
        pack.put(p.part, t)
        guard let c = pack.tree(p.cache)?.copy(), let w = c.descend("worksheetSource"), w["ref"] != nil, let q = pivotArea(p) else { return }
        w["ref"] = q.area.text; w["sheet"] = q.sheet.name
        pack.put(p.cache, c)
    }
    private static func iso(_ v: Double) -> String {
        let day = Int(v.rounded(.down)), d = Days.parts(day), t = Int(((v - Double(day)) * 86400).rounded())
        return String(format: "%04d-%02d-%02dT%02d:%02d:%02d", d.y, max(1, d.m), max(1, d.d), min(23, t / 3600), t / 60 % 60, t % 60)
    }
    private func cacheNode(_ p: Pivot, _ o: PivotOut) -> XNode {
        let src = o.src, w = XNode("worksheetSource")
        if p.source.contains("!") { w["ref"] = src.area.text; w["sheet"] = src.sheet.name } else { w["name"] = p.source }
        let fields = src.heads.enumerated().map { i, n -> XNode in
            let code = src.code(i, styles), day = NumFmt.of(code).isDate, f = XNode("cacheField", [(k: "name", v: n), (k: "numFmtId", v: day ? "14" : "0")]), a = XNode("sharedItems")
            f.kids = [a]
            guard let it = o.items[n] else { return f }
            var num = 0, word = 0, gap = 0, low = Double.infinity, top = -Double.infinity, whole = true
            let col: [Value] = it.group == .none ? it.list.map { $0.value } : Array(src.column(i))
            for v in col {
                switch v {
                case .num(let x): num += 1; low = min(low, x); top = max(top, x); if x != x.rounded() { whole = false }
                case .empty: gap += 1
                default: word += 1
                }
            }
            if num > 0 {
                if word == 0 { if gap == 0 { a["containsSemiMixedTypes"] = "0" }; if day { a["containsNonDate"] = "0"; a["containsDate"] = "1" }; a["containsString"] = "0" } else { if day { a["containsDate"] = "1" }; a["containsMixedTypes"] = "1" }
            }
            if gap > 0 { a["containsBlank"] = "1" }
            if num > 0 {
                if day { a["minDate"] = Book.iso(low); a["maxDate"] = Book.iso(top.rounded(.down) + 1) } else {
                    a["containsNumber"] = "1"
                    if whole { a["containsInteger"] = "1" }
                    a["minValue"] = SheetWriter.num(low); a["maxValue"] = SheetWriter.num(top)
                }
            }
            if it.group == .none {
                a["count"] = String(it.list.count)
                a.kids = it.list.map { x -> XNode in
                    switch x.value {
                    case .empty: return XNode("m")
                    case .num(let v): return XNode(day ? "d" : "n", [(k: "v", v: day ? Book.iso(v) : SheetWriter.num(v))])
                    case .text(let t): return XNode("s", [(k: "v", v: t.s)])
                    case .bool(let b): return XNode("b", [(k: "v", v: b ? "1" : "0")])
                    case .err(let e): return XNode("e", [(k: "v", v: e.text)])
                    }
                }
            } else {
                let names = Book.groups(it.group, low, top), g = XNode("groupItems", [(k: "count", v: String(names.count))], names.map { XNode("s", [(k: "v", v: $0)]) })
                f.kids.append(XNode("fieldGroup", [(k: "base", v: String(i))], [XNode("rangePr", [(k: "groupBy", v: it.group.rawValue), (k: "startDate", v: Book.iso(low)), (k: "endDate", v: Book.iso(top.rounded(.down) + 1))]), g]))
            }
            return f
        }
        var parts = [XNode("cacheSource", [(k: "type", v: "worksheet")], [w]), XNode("cacheFields", [(k: "count", v: String(fields.count))], fields)]
        // Под этим номером перечень значений находят срезы
        if slices.contains(where: { q in q.slice.pivots.contains { $0.caseInsensitiveCompare(p.name) == .orderedSame } }) {
            parts.append(XNode("extLst", [], [XNode("ext", [(k: "uri", v: "{725AE2AE-9491-48be-B2B4-4EB974FC3084}"), (k: "xmlns:x14", v: Book.x14)], [XNode("x14:pivotCacheDefinition", [(k: "pivotCacheId", v: String(Book.slicerID(p)))])])]))
        }
        return XNode("pivotCacheDefinition", [(k: "xmlns", v: Book.mainNS), (k: "xmlns:r", v: "http://schemas.openxmlformats.org/officeDocument/2006/relationships"), (k: "saveData", v: "0"), (k: "refreshOnLoad", v: "1"),
                                              (k: "refreshedBy", v: "Table"), (k: "refreshedDate", v: SheetWriter.num(Days.now(Date()))), (k: "createdVersion", v: "6"), (k: "refreshedVersion", v: "6"), (k: "minRefreshableVersion", v: "3")],
                     parts)
    }
    /// Имена групп: первое и последнее — всё, что раньше и позже
    static func groups(_ g: PivotGroup, _ low: Double, _ top: Double) -> [String] {
        let f = NumFmt.of("dd.mm.yyyy"), a = "<" + f.show(.num(low.rounded(.down))).text, b = ">" + f.show(.num(top.rounded(.down) + 1)).text
        switch g {
        case .months: return [a] + PivotItems.months() + [b]
        case .quarters: return [a] + (1...4).map { Tf("%@ кв.", String($0)) } + [b]
        default: let y0 = Days.parts(Int(low)).y, y1 = Days.parts(Int(top)).y; return [a] + (y0...max(y0, y1)).map { String($0) } + [b]
        }
    }
    private func tableNode(_ p: Pivot, _ o: PivotOut) -> XNode {
        let src = o.src, D = p.values.count, C = p.cols.count
        let t = XNode("pivotTableDefinition", [(k: "xmlns", v: Book.mainNS), (k: "name", v: p.name), (k: "cacheId", v: String(p.cacheID)), (k: "applyNumberFormats", v: "0"), (k: "applyBorderFormats", v: "0"), (k: "applyFontFormats", v: "0"),
                                               (k: "applyPatternFormats", v: "0"), (k: "applyAlignmentFormats", v: "0"), (k: "applyWidthHeightFormats", v: "1"), (k: "dataCaption", v: T("Значения")), (k: "updatedVersion", v: "6"),
                                               (k: "minRefreshableVersion", v: "3"), (k: "useAutoFormatting", v: "1")])
        if !p.grandCol { t["rowGrandTotals"] = "0" }
        if !p.grandRow { t["colGrandTotals"] = "0" }
        for (k, v) in [("itemPrintTitles", "1"), ("createdVersion", "6"), ("indent", "0"), ("compact", "0"), ("compactData", "0"), ("multipleFieldFilters", "0")] { t[k] = v }
        let loc = XNode("location", [(k: "ref", v: Area(p.area.r0 + o.body, p.area.c0, p.area.r1, max(p.area.c0, p.area.c0 + (p.blank ? 0 : o.left + (C == 0 && D == 0 ? 0 : o.colLines.count * max(1, D)) - 1))).text)])
        loc["firstHeaderRow"] = C == 0 && D > 1 ? "0" : "1"
        loc["firstDataRow"] = String(o.heads); loc["firstDataCol"] = String(o.left)
        if !p.filters.isEmpty { loc["rowPageCount"] = String(p.filters.count); loc["colPageCount"] = "1" }
        t.kids.append(loc)
        let fields = src.heads.map { n -> XNode in
            let f = XNode("pivotField")
            let z: PivotZone? = p.rows.contains { $0.name == n } ? .rows : (p.cols.contains { $0.name == n } ? .cols : (p.filters.contains { $0.name == n } ? .filters : nil))
            if let k = z { f["axis"] = k == .rows ? "axisRow" : (k == .cols ? "axisCol" : "axisPage") }
            if p.values.contains(where: { $0.name == n }) { f["dataField"] = "1" }
            if z != nil, let i = src.index(n), NumFmt.of(src.code(i, styles)).isDate { f["numFmtId"] = "14" }
            f["compact"] = "0"; f["outline"] = "0"; f["subtotalTop"] = "0"; f["showAll"] = "0"
            // Поле без места на листе: его значения отбирает срез
            guard let it = o.items[n], let a = p.anyAxis(n) else { return f }
            let k = z ?? .values
            if k == .filters || !a.hidden.isEmpty { f["multipleItemSelectionAllowed"] = "1" }
            f["sortType"] = a.down ? "descending" : "ascending"
            if !p.subtotals { f["defaultSubtotal"] = "0" }
            var l: [XNode] = []
            func add(_ x: Int, _ key: String) { let n = XNode("item"); if a.hidden.contains(key) { n["h"] = "1" }; n["x"] = String(x); l.append(n) }
            if it.group == .none { for x in it.order(Array(it.list.indices)) { add(x, it.list[x].key) } } else {
                let names = (src.index(n).flatMap { src.column($0).compactMap { $0.number } }).map { q in Book.groups(it.group, q.min() ?? 0, q.max() ?? 0) } ?? []
                for j in names.indices { add(j, j == 0 || j == names.count - 1 ? "" : (it.group == .years ? "y" + names[j] : "g" + String(j))) }
            }
            if p.subtotals { l.append(XNode("item", [(k: "t", v: "default")])) }
            f.kids = [XNode("items", [(k: "count", v: String(l.count))], l)]
            if let b = a.by, b < D {
                let ref = XNode("reference", [(k: "field", v: "4294967294"), (k: "count", v: "1"), (k: "selected", v: "0")], [XNode("x", [(k: "v", v: String(b))])])
                f.kids.append(XNode("autoSortScope", [], [XNode("pivotArea", [(k: "dataOnly", v: "0"), (k: "outline", v: "0"), (k: "fieldPosition", v: "0")], [XNode("references", [(k: "count", v: "1")], [ref])])]))
            }
            return f
        }
        t.kids.append(XNode("pivotFields", [(k: "count", v: String(fields.count))], fields))
        func index(_ l: [PivotAxis]) -> [XNode] { l.compactMap { src.index($0.name) }.map { XNode("field", [(k: "x", v: String($0))]) } }
        let rows = index(p.rows), cols = index(p.cols) + (D > 1 ? [XNode("field", [(k: "x", v: "-2")])] : [])
        if !rows.isEmpty { t.kids.append(XNode("rowFields", [(k: "count", v: String(rows.count))], rows)) }
        if !cols.isEmpty { t.kids.append(XNode("colFields", [(k: "count", v: String(cols.count))], cols)) }
        if !p.filters.isEmpty { t.kids.append(XNode("pageFields", [(k: "count", v: String(p.filters.count))], p.filters.compactMap { src.index($0.name) }.map { XNode("pageField", [(k: "fld", v: String($0)), (k: "hier", v: "-1")]) })) }
        if D > 0 {
            let l = p.values.map { v -> XNode in
                let i = src.index(v.name) ?? 0, n = XNode("dataField", [(k: "name", v: v.shown), (k: "fld", v: String(i))])
                if v.fn != .sum { n["subtotal"] = v.fn.rawValue }
                if v.show != .normal { n["showDataAs"] = v.show.rawValue }
                n["baseField"] = "0"; n["baseItem"] = "0"
                let code = v.show != .normal ? "0.00%" : v.code ?? (v.fn == .count || v.fn == .countNums ? "General" : src.code(i, styles))
                if code != "General" { n["numFmtId"] = String(styles.formatID(code)) }
                return n
            }
            t.kids.append(XNode("dataFields", [(k: "count", v: String(D))], l))
        }
        t.kids.append(XNode("pivotTableStyleInfo", [(k: "name", v: "PivotStyleLight16"), (k: "showRowHeaders", v: "1"), (k: "showColHeaders", v: "1"), (k: "showRowStripes", v: "0"), (k: "showColStripes", v: "0"), (k: "showLastColumn", v: "1")]))
        return t
    }
}
