// Срез: панель с кнопками на листе. Нажатая кнопка оставляет в умной таблице или сводной только свои строки.
import AppKit
import SwiftUI

struct Slice {
    var name: String, cache: String, caption: String, field: String
    var table: Int? = nil                              // номер умной таблицы
    var pivots: [String] = []                          // или имена сводных
    var columns = 1
}
struct SliceItem { let key: String, title: String, on: Bool, live: Bool }

extension Book {
    static let ms = "http://schemas.microsoft.com/office/", x14 = "http://schemas.microsoft.com/office/spreadsheetml/2009/9/main", x15 = "http://schemas.microsoft.com/office/spreadsheetml/2010/11/main"

    func sliceTable(_ x: Slice) -> (sheet: Sheet, table: TableArea, col: Int)? {
        guard let id = x.table else { return nil }
        for s in sheets { if let t = s.d.tables.first(where: { $0.id == id }), let c = t.cols.firstIndex(where: { $0.caseInsensitiveCompare(x.field) == .orderedSame }) { return (s, t, c) } }
        return nil
    }
    func slicePivots(_ x: Slice) -> [(sheet: Sheet, pivot: Pivot)] {
        x.pivots.compactMap { n in for s in sheets { if let p = s.d.pivots.first(where: { $0.name.caseInsensitiveCompare(n) == .orderedSame }) { return (s, p) } }; return nil }
    }
    var slices: [(sheet: Sheet, slice: Slice)] { sheets.flatMap { s in s.d.arts.compactMap { a in a.slice.map { (sheet: s, slice: $0) } } } }

    // MARK: Файл

    /// Срезы из файла: до этого они лежат среди непонятых рисунков
    func readSlicers() {
        guard let w = pack.tree(main) else { return }
        var caches: [String: Slice] = [:]
        for r in pack.rels(main) where r.kind == "slicerCache" && !r.external {
            guard let t = pack.tree(r.target) else { continue }
            var x = Slice(name: "", cache: t["name"] ?? "", caption: "", field: t["sourceName"] ?? "")
            if let k = t.descend("tableSlicerCache") {
                x.table = k.int("tableId")
                // Столбец записан номером, а не именем
                if let id = k["column"], let q = sheets.flatMap({ $0.d.tables }).first(where: { $0.id == x.table }), let l = pack.tree(q.part).map({ Book.bare($0) })?.first("tableColumns")?.elements, let c = l.first(where: { $0["id"] == id })?["name"] { x.field = c }
            } else { x.pivots = t.first("pivotTables")?.elements.compactMap { $0["name"] } ?? [] }
            caches[x.cache] = x
            sliceParts[x.cache] = r.target; pack.loosen(r.target)
        }
        guard !caches.isEmpty else { return }
        for s in sheets {
            var all: [String: Slice] = [:], found = 0
            for r in pack.rels(s.part) where r.kind == "slicer" && !r.external {
                pack.loosen(r.target); found += 1
                for e in pack.tree(r.target)?.elements ?? [] {
                    guard let k = e["cache"], var x = caches[k], let m = e["name"] else { continue }
                    x.name = m; x.caption = e["caption"] ?? m; x.columns = max(1, e.int("columnCount") ?? 1)
                    all[m] = x
                }
            }
            if found == 0 { continue }
            for i in s.d.arts.indices {
                guard s.d.arts[i].kind == .other, let m = s.d.arts[i].anchor.descend("slicer")?["name"], let x = all[m], sliceTable(x) != nil || slicePivots(x).contains(where: { !$0.pivot.odd }) else { continue }
                // Размер становится своим, а не по ячейкам: иначе срез сжимался бы вместе со спрятанными строками
                let n = s.d.arts[i].anchor.copy(), h = s.d.arts[i].home(Axis(cols: s.d, digit: 7), Axis(rows: s.d))
                if n.local == "twoCellAnchor", let k = n.kids.firstIndex(where: { $0.local == "to" }) {
                    n.name = n.name.replacingOccurrences(of: "twoCellAnchor", with: "oneCellAnchor"); n["editAs"] = nil
                    n.kids[k] = XNode("xdr:ext", [(k: "cx", v: String(Int(Double(h.width) * Art.unit))), (k: "cy", v: String(Int(Double(h.height) * Art.unit)))])
                }
                var a = Art(n, .slicer, "", nil)
                a.slice = x
                s.d.arts[i] = a
            }
        }
        _ = w
    }
    /// Перед записью книги: части срезов собираются заново по тому, что лежит на листах
    func saveSlicers() {
        let live = slices
        // Срезы, которых программа не поняла, остаются в файле нетронутыми
        let strange = sheets.contains { $0.d.arts.contains { $0.kind == .other && $0.anchor.descend("slicer") != nil } }
        if live.isEmpty && sliceParts.isEmpty || strange { return }
        let R = "http://schemas.openxmlformats.org/officeDocument/2006/relationships"
        func ext(_ uri: String, _ list: String, _ item: String, _ wide: Bool, _ ids: [String]) -> XNode {
            XNode("ext", [(k: "uri", v: uri), (k: "xmlns:x14", v: Book.x14), (k: "xmlns:x15", v: Book.x15), (k: "xmlns:r", v: R)], [XNode((wide ? "x15:" : "x14:") + list, [], ids.map { XNode("x14:" + item, [(k: "r:id", v: $0)]) })])
        }
        func put(_ n: XNode, _ list: String, _ exts: [XNode]) -> Bool {
            var was = "", now = ""
            n.first("extLst")?.write(&was)
            n.first("extLst")?.kids.removeAll { $0.first(list) != nil }
            if !exts.isEmpty { let l = n.first("extLst") ?? { let q = XNode("extLst"); n.kids.append(q); return q }(); l.kids += exts }
            if n.first("extLst")?.elements.isEmpty == true { n.remove("extLst") }
            n.first("extLst")?.write(&now)
            return was != now
        }
        // Что выбрано — в описании каждого среза
        var seen: [String: Bool] = [:]
        for (_, x) in live where seen[x.cache] == nil {
            guard let n = cacheNode(x) else { continue }
            seen[x.cache] = x.table != nil
            if n.name == "keep" { continue }
            let part = sliceParts[x.cache] ?? { let p = pack.free("xl/slicerCaches/slicerCache", "xml"); sliceParts[x.cache] = p; return p }()
            pack.put(part, n, type: "application/vnd.ms-excel.slicerCache+xml"); pack.loosen(part)
        }
        for s in sheets {
            var ids: [Bool: [String]] = [:]
            for flat in [true, false] {
                let l = s.d.arts.compactMap { $0.slice }.filter { ($0.table != nil) == flat && seen[$0.cache] != nil }
                if l.isEmpty { continue }
                let key = s.part + (flat ? "t" : "p"), part = slicerParts[key] ?? { let p = pack.free("xl/slicers/slicer", "xml"); slicerParts[key] = p; return p }()
                let t = XNode("slicers", [(k: "xmlns", v: Book.x14)], l.map { q -> XNode in
                    let n = XNode("slicer", [(k: "name", v: q.name), (k: "cache", v: q.cache), (k: "caption", v: q.caption)])
                    if q.columns > 1 { n["columnCount"] = String(q.columns) }
                    n["rowHeight"] = "241300"
                    return n
                })
                pack.put(part, t, type: "application/vnd.ms-excel.slicer+xml"); pack.loosen(part)
                ids[flat] = [pack.addRel(s.part, kind: "slicer", target: part, type: Book.ms + "2007/relationships/slicer")]
            }
            var e: [XNode] = []
            if let i = ids[false] { e.append(ext("{A8765BA9-456A-4dab-B4F3-ACF838C121DE}", "slicerList", "slicer", false, i)) }
            if let i = ids[true] { let x = ext("{3A4CF648-6AED-40f4-86FF-DC5316D8AED3}", "slicerList", "slicer", false, i); e.append(x) }
            if e.isEmpty, s.d.shell.first("extLst")?.elements.contains(where: { $0.first("slicerList") != nil }) != true { continue }
            let sh = s.d.shell.copy()
            if put(sh, "slicerList", e) { s.d.shell = sh; s.d.touch() }
        }
        for n in names.indices.reversed() where sliceParts[names[n].name] != nil && seen[names[n].name] == nil { names.remove(at: n) }
        for (k, _) in seen where !names.contains(where: { $0.name == k }) { names.append(DefName(name: k, sheet: nil, node: XNode("definedName", [(k: "name", v: k)], [.textNode("#N/A")]))) }
        guard let t = pack.tree(main)?.copy() else { return }
        var pv: [String] = [], tb: [String] = []
        for (k, flat) in seen.sorted(by: { $0.key < $1.key }) { if let p = sliceParts[k] { let i = pack.addRel(main, kind: "slicerCache", target: p, type: Book.ms + "2007/relationships/slicerCache"); if flat { tb.append(i) } else { pv.append(i) } } }
        var e: [XNode] = []
        if !pv.isEmpty { e.append(ext("{BBE1A952-AA13-448e-AADC-164F8A28A991}", "slicerCaches", "slicerCache", false, pv)) }
        if !tb.isEmpty { e.append(ext("{46BE6895-7355-4a93-B00E-2C351335B9C9}", "slicerCaches", "slicerCache", true, tb)) }
        if put(t, "slicerCaches", e) { pack.put(main, t) }
    }
    /// nil — источник пропал; «keep» — описание из файла ещё верно
    private func cacheNode(_ x: Slice) -> XNode? {
        let n = XNode("slicerCacheDefinition", [(k: "xmlns", v: Book.x14), (k: "xmlns:mc", v: "http://schemas.openxmlformats.org/markup-compatibility/2006"), (k: "mc:Ignorable", v: "x"), (k: "xmlns:x", v: "http://schemas.openxmlformats.org/spreadsheetml/2006/main"), (k: "name", v: x.cache), (k: "sourceName", v: x.field)])
        if let q = sliceTable(x) {
            let id = pack.tree(q.table.part).map { Book.bare($0) }?.first("tableColumns")?.elements
            let c = (id?.indices.contains(q.col) == true ? id?[q.col]["id"] : nil) ?? String(q.col + 1)
            n.kids = [XNode("extLst", [], [XNode("x:ext", [(k: "uri", v: "{2F2917AC-EB37-4324-AD4E-5DD8C200BD13}"), (k: "xmlns:x15", v: Book.x15)], [XNode("x15:tableSlicerCache", [(k: "tableId", v: String(q.table.id)), (k: "column", v: c)])])])]
            return n
        }
        let l = slicePivots(x)
        guard let f = l.first else { return nil }
        // Сводную, которую записывал Excel, не трогали: и срез в файле прежний
        if !f.pivot.own { return sliceParts[x.cache] == nil ? nil : XNode("keep") }
        guard let o = try? pivot(f.pivot), let it = o.items[x.field] else { return nil }
        let hid = it.axis.hidden
        var rows: [XNode] = []
        func add(_ i: Int, _ on: Bool, _ none: Bool) {
            let q = XNode("i", [(k: "x", v: String(i))])
            if on { q["s"] = "1" }
            if none { q["nd"] = "1" }
            rows.append(q)
        }
        if it.group == .none { for i in it.order(Array(it.list.indices)) { add(i, !hid.contains(it.list[i].key), false) } } else {
            let v = o.src.index(x.field).map { o.src.column($0).compactMap { $0.number } } ?? [], g = Book.groups(it.group, v.min() ?? 0, v.max() ?? 0)
            for j in g.indices {
                let key = it.group == .years ? "y" + g[j] : "g" + String(j), end = j == 0 || j == g.count - 1
                add(j, end || !hid.contains(key), end || !it.list.contains { $0.key == key })
            }
        }
        n.kids = [XNode("pivotTables", [], l.filter { $0.pivot.own }.map { XNode("pivotTable", [(k: "tabId", v: $0.sheet.wasID), (k: "name", v: $0.pivot.name)]) }),
                  XNode("data", [], [XNode("tabular", [(k: "pivotCacheId", v: String(Book.slicerID(f.pivot)))], [XNode("items", [(k: "count", v: String(rows.count))], rows)])])]
        return n
    }
    /// Номер, по которому срез находит перечень значений сводной
    static func slicerID(_ p: Pivot) -> Int { 1_000_000 + p.cacheID }

    /// Рамка среза на листе. Старые программы увидят вместо неё надпись
    func addSlicer(_ s: Sheet, _ x: Slice, _ from: Peg, _ wide: Double, _ high: Double) -> Art {
        _ = drawingHome(s)
        let n = 2 + s.d.arts.reduce(0) { max($0, $1.anchor.descend("cNvPr")?.int("id") ?? 0) }, name = ChartSpec.esc(x.name)
        let need = x.table != nil ? "xmlns:sle15=\"\(Book.ms)drawing/2012/slicer\" Requires=\"sle15\"" : "xmlns:a14=\"\(Book.ms)drawing/2010/main\" Requires=\"a14\""
        func peg(_ k: String, _ p: Peg) -> String { "<xdr:\(k)><xdr:col>\(p.c)</xdr:col><xdr:colOff>\(p.dx)</xdr:colOff><xdr:row>\(p.r)</xdr:row><xdr:rowOff>\(p.dy)</xdr:rowOff></xdr:\(k)>" }
        var a = Art(XNode.make("<xdr:oneCellAnchor \(Book.drawNS)>" + peg("from", from) + "<xdr:ext cx=\"\(Int(wide * Art.unit))\" cy=\"\(Int(high * Art.unit))\"/>"
            + "<mc:AlternateContent xmlns:mc=\"http://schemas.openxmlformats.org/markup-compatibility/2006\"><mc:Choice \(need)>"
            + "<xdr:graphicFrame macro=\"\"><xdr:nvGraphicFramePr><xdr:cNvPr id=\"\(n)\" name=\"\(name)\"/><xdr:cNvGraphicFramePr/></xdr:nvGraphicFramePr><xdr:xfrm><a:off x=\"0\" y=\"0\"/><a:ext cx=\"0\" cy=\"0\"/></xdr:xfrm><a:graphic><a:graphicData uri=\"\(Book.ms)drawing/2010/slicer\"><sle:slicer xmlns:sle=\"\(Book.ms)drawing/2010/slicer\" name=\"\(name)\"/></a:graphicData></a:graphic></xdr:graphicFrame></mc:Choice>"
            + "<mc:Fallback><xdr:sp macro=\"\" textlink=\"\"><xdr:nvSpPr><xdr:cNvPr id=\"0\" name=\"\"/><xdr:cNvSpPr><a:spLocks noTextEdit=\"1\"/></xdr:cNvSpPr></xdr:nvSpPr><xdr:spPr><a:xfrm><a:off x=\"0\" y=\"0\"/><a:ext cx=\"1828800\" cy=\"2286000\"/></a:xfrm><a:prstGeom prst=\"rect\"><a:avLst/></a:prstGeom><a:solidFill><a:prstClr val=\"white\"/></a:solidFill><a:ln w=\"1\"><a:solidFill><a:prstClr val=\"gray\"/></a:solidFill></a:ln></xdr:spPr><xdr:txBody><a:bodyPr vertOverflow=\"clip\" horzOverflow=\"clip\"/><a:lstStyle/><a:p><a:r><a:rPr lang=\"ru-RU\" sz=\"1100\"/><a:t>\(ChartSpec.esc(T("Срез виден в Excel 2013 и новее")))</a:t></a:r></a:p></xdr:txBody></xdr:sp></mc:Fallback></mc:AlternateContent><xdr:clientData/></xdr:oneCellAnchor>"), .slicer, "", nil)
        a.slice = x
        s.d.arts.append(a); s.d.touchArts()
        return a
    }
}

extension Editor {
    /// Кнопки среза: что есть в столбце, что выбрано, что сейчас видно при остальных фильтрах
    func sliceItems(_ x: Slice) -> [SliceItem] {
        if let q = book.sliceTable(x) {
            let f = q.sheet.d.tableFilters[q.table.part] ?? Filter(area: q.table.area, table: q.table.part)
            var bare = f; bare.rules = [:]
            if q.table.totals, bare.area.r1 >= q.table.area.r1 { bare.area.r1 -= 1 }
            let all = choices(q.sheet, bare, q.col).list, live = Set(choices(q.sheet, f, q.col).list.map { $0.text }), t = f.rules[q.col].flatMap { Editor.test($0) }
            var on: Set<String>?
            if case .values(let s, _)? = f.rules[q.col] { on = Set(s.map { $0.lowercased() }) }
            return all.map { i in
                var k = true
                if let s = on { k = s.contains(i.text.lowercased()) } else if let g = t { k = g(Typed.read(i.text)?.value ?? .str(i.text), i.text) }
                return SliceItem(key: i.text, title: i.text, on: k, live: live.contains(i.text))
            }
        }
        guard let q = book.slicePivots(x).first else { return [] }
        let a = q.pivot.anyAxis(x.field) ?? PivotAxis(x.field)
        return book.pivotItems(q.pivot, a).map { SliceItem(key: $0.key, title: $0.title, on: !a.hidden.contains($0.key), live: true) }
    }
    /// add — добавить к выбранному или убрать из него; иначе остаётся только эта кнопка
    func pickSlice(_ x: Slice, _ key: String, add: Bool) {
        let l = sliceItems(x), all = l.allSatisfy { $0.on }
        var on = Set(l.filter { $0.on }.map { $0.key })
        if add { if all { on = [key] } else if on.contains(key) { on.remove(key) } else { on.insert(key) } } else { on = on == [key] && l.count > 1 ? [] : [key] }
        setSlice(x, on.isEmpty || on.count == l.count ? nil : on, l)
    }
    func clearSlice(_ x: Slice) { setSlice(x, nil, sliceItems(x)) }
    private func setSlice(_ x: Slice, _ on: Set<String>?, _ l: [SliceItem]) {
        if let q = book.sliceTable(x) {
            if guarded(q.sheet, [q.table.area]) { return }
            edit("Срез") { if q.sheet.d.tableFilters[q.table.part] == nil { var a = q.table.area; if q.table.totals { a.r1 -= 1 }; q.sheet.d.tableFilters[q.table.part] = Filter(area: a, rules: [:], table: q.table.part) } }
            filter(q.sheet, q.table.part, q.col, on.map { .values($0, blank: false) })
            return
        }
        let hide = Set(l.map { $0.key }.filter { k in on.map { !$0.contains(k) } ?? false })
        together("Срез") { for q in book.slicePivots(x) where !q.pivot.odd && !q.pivot.foreign { slicePivot(q.sheet, q.pivot) { $0.hide(x.field, hide) } } }
        refresh()
    }

    /// Поля, по которым можно сделать срез, для таблицы или сводной под курсором
    var sliceFields: [String] {
        if let p = pivotAt(sheet, active) { return (try? book.pivotSource(p).heads) ?? [] }
        if let t = sheet.d.table(active.r, active.c) { return t.cols }
        let a = block(active)
        guard a.high > 1, headed(a) else { return [] }
        return (a.c0...a.c1).map { shown(sheet, a.r0, $0) }.filter { !$0.isEmpty }
    }
    func insertSlicers(_ fields: [String]) {
        guard !fields.isEmpty else { return }
        if let p = pivotAt(sheet, active), p.odd || p.foreign { note = T("Сначала переведите сводную в табличный вид: кнопка в панели справа"); NSSound.beep(); return }
        let plain = pivotAt(sheet, active) == nil && sheet.d.table(active.r, active.c) == nil
        var last: Int?
        together("Срез") {
            // Срез бывает только у умной таблицы: обычные данные сначала становятся ею
            if plain { makeTable("TableStyleMedium7") }
            let s = sheet, p = pivotAt(s, active), t = s.d.table(active.r, active.c)
            guard let home = p?.area ?? t?.area else { return }
            var used = Set(book.slices.map { $0.slice.name.lowercased() }), caches = Set(book.slices.map { $0.slice.cache.lowercased() } + book.names.map { $0.name.lowercased() })
            let c0 = home.c1 + 2
            for (i, f) in fields.enumerated() {
                var n = f, k = 1
                while used.contains(n.lowercased()) { n = f + " " + String(k); k += 1 }
                used.insert(n.lowercased())
                let base = "Slicer_" + f.replacingOccurrences(of: "[^\\p{L}\\p{N}_.]+", with: "_", options: .regularExpression)
                var c = base; k = 1
                while caches.contains(c.lowercased()) { c = base + String(k); k += 1 }
                caches.insert(c.lowercased())
                let x = Slice(name: n, cache: c, caption: f, field: f, table: p == nil ? t?.id : nil, pivots: p.map { [$0.name] } ?? [])
                edit("Срез") {
                    if let q = p { slicePivot(s, q) { $0.hide(f, $0.anyAxis(f)?.hidden ?? []) } }
                    // Стоит у строки заголовков: она не прячется, и срез не прыгает вместе с отобранными строками
                    let high = SliceArt.top + 10 + SliceArt.row * Double(min(10, max(3, sliceItems(x).count)))
                    let left = Axis(cols: s.d, digit: grid?.digit ?? 7).pos(min(maxCol - 4, c0)) + CGFloat(i * 178), top = Axis(rows: s.d).pos(home.r0)
                    let at = grid?.peg(sheet: CGPoint(x: left, y: top + 1)) ?? Peg(r: home.r0, c: c0, dy: 0, dx: 0)
                    last = book.addSlicer(s, x, at, 166, high).id
                }
            }
        }
        pickArt(last)
        note = T("Нажимайте кнопки среза. С ⌘ можно выбрать несколько, крестик в углу снимает выбор")
    }
    func openSlicers() {
        if sliceFields.isEmpty { note = T("Встаньте в таблицу с заголовками или в сводную: по её столбцам делаются срезы"); NSSound.beep(); return }
        Modal.show(self, 340) { shut in SlicerView(e: self, close: shut) }
    }
    func changeSlice(_ f: (inout Slice) -> Void) {
        let s = sheet
        guard let i = s.d.arts.firstIndex(where: { $0.id == artID }), var x = s.d.arts[i].slice else { return }
        f(&x)
        edit("Вид среза") { s.d.arts[i].slice = x; s.d.touchArts() }
    }
}

struct SlicerView: View {
    let e: Editor, close: () -> Void, list: [String]
    @State private var on: Set<String> = []
    init(e: Editor, close: @escaping () -> Void) { self.e = e; self.close = close; list = e.sliceFields }
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack { Sym("square.grid.3x1.below.line.grid.1x2.fill").foregroundColor(Tint.teal); Text(T("Срезы")).font(.system(size: 14, weight: .bold)) }
            Text(T("Для каждого отмеченного столбца появится панель с кнопками. Нажали кнопку — в таблице остались только её строки.")).font(.system(size: 11.5)).foregroundColor(.secondary).fixedSize(horizontal: false, vertical: true)
            ScrollView { VStack(alignment: .leading, spacing: 5) { ForEach(list, id: \.self) { f in
                Toggle(f, isOn: Binding(get: { on.contains(f) }, set: { if $0 { on.insert(f) } else { on.remove(f) } }))
            } }.padding(8).frame(maxWidth: .infinity, alignment: .leading) }.frame(height: 190).background(RoundedRectangle(cornerRadius: 8).fill(Theme.card)).overlay(RoundedRectangle(cornerRadius: 8).stroke(Theme.line, lineWidth: 0.75))
            HStack { Spacer(); Button(T("Отмена")) { close() }.keyboardShortcut(.cancelAction); Button(T("Вставить")) { let l = list.filter { on.contains($0) }; close(); e.insertSlicers(l) }.keyboardShortcut(.defaultAction).disabled(on.isEmpty) }
        }.font(.system(size: 12)).padding(16).frame(width: 340)
    }
}

/// Рисование среза и разметка его кнопок. Единица — точка листа при масштабе 100%
enum SliceArt {
    enum Hit: Equatable { case item(Int), many, clear, head }
    static let top = 28.0, row = 25.0
    static func most(_ n: Int, _ x: Slice, _ h: Double) -> Double { max(0, Double((n + x.columns - 1) / x.columns) * row + 8 - (h - top)) }
    static func rect(_ i: Int, _ x: Slice, _ w: Double, _ shift: Double) -> CGRect {
        let k = (w - 12) / Double(x.columns)
        return CGRect(x: 6 + k * Double(i % x.columns) + 1, y: top + 4 + Double(i / x.columns) * row - shift, width: k - 2, height: row - 3)
    }
    static func hit(_ p: CGPoint, _ n: Int, _ x: Slice, _ w: Double, _ h: Double, _ shift: Double) -> Hit? {
        guard p.x >= 0, p.y >= 0, Double(p.x) <= w, Double(p.y) <= h else { return nil }
        if Double(p.y) < top { return Double(p.x) > w - 26 ? .clear : (Double(p.x) > w - 50 ? .many : .head) }
        return (0..<n).first { rect($0, x, w, shift).contains(p) }.map { Hit.item($0) } ?? Hit.head
    }
    static func draw(_ g: CGContext, _ x: Slice, _ l: [SliceItem], _ w: Double, _ h: Double, _ shift: Double, _ many: Bool, _ st: Styles, paper: Bool = false) {
        let main = st.theme("accent1"), pale = ChartArt.tone(main, 1.62), dark = RGBA(hex: "333333")!
        let box = CGPath(roundedRect: CGRect(x: 0.5, y: 0.5, width: w - 1, height: h - 1), cornerWidth: 6, cornerHeight: 6, transform: nil)
        g.addPath(box); g.setFillColor(RGBA.white.cg); g.fillPath()
        g.saveGState()
        g.addPath(box); g.clip()
        func text(_ s: String, _ r: CGRect, _ c: RGBA, _ bold: Bool) {
            let q = NSMutableParagraphStyle(); q.lineBreakMode = .byTruncatingTail
            let a = NSAttributedString(string: s, attributes: [.font: NSFont.systemFont(ofSize: 12, weight: bold ? .semibold : .regular), .foregroundColor: c.ns, .paragraphStyle: q])
            a.draw(in: CGRect(x: r.minX + 7, y: r.midY - 8, width: max(0, r.width - 12), height: 17))
        }
        g.saveGState()
        g.clip(to: CGRect(x: 0, y: top, width: w, height: h - top - 3))
        for (i, q) in l.enumerated() {
            let r = rect(i, x, w, shift)
            if Double(r.maxY) < top || Double(r.minY) > h { continue }
            g.addPath(CGPath(roundedRect: r, cornerWidth: 4, cornerHeight: 4, transform: nil))
            g.setFillColor((q.on ? (q.live ? pale : ChartArt.tone(main, 1.85)) : RGBA(hex: "F1F1F1")!).cg); g.fillPath()
            text(q.title, r, q.live ? (q.on ? dark : RGBA(hex: "6E6E6E")!) : RGBA(hex: "B0B0B0")!, q.on && q.live)
        }
        g.restoreGState()
        text(x.caption, CGRect(x: 1, y: 0, width: w - (paper ? 8 : 54), height: top), dark, true)
        g.setFillColor(RGBA(hex: "DADADA")!.cg); g.fill(CGRect(x: 0, y: top - 1, width: w, height: 1))
        if !paper {
            let busy = l.contains { !$0.on }
            func icon(_ n: String, _ px: Double, _ c: NSColor) { if let i = NSImage(systemSymbolName: n, accessibilityDescription: nil)?.withSymbolConfiguration(.init(pointSize: 13, weight: .medium).applying(.init(paletteColors: [c]))) { i.draw(in: NSRect(x: px - Double(i.size.width) / 2, y: 13.5 - Double(i.size.height) / 2, width: Double(i.size.width), height: Double(i.size.height)), from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil) } }
            icon(many ? "checklist.checked" : "checklist", w - 38, many ? main.ns : NSColor(white: 0.5, alpha: 1))
            icon("xmark.circle.fill", w - 14, busy ? Tint.redNS : NSColor(white: 0.8, alpha: 1))
            // Видно, что список длиннее панели
            let more = most(l.count, x, h)
            if more > 0 { let room = h - top - 8, k = max(18, room * (h - top) / (h - top + more)); g.setFillColor(NSColor(white: 0, alpha: 0.25).cgColor); g.addPath(CGPath(roundedRect: CGRect(x: w - 5, y: top + 3 + (room - k) * shift / more, width: 3, height: k), cornerWidth: 1.5, cornerHeight: 1.5, transform: nil)); g.fillPath() }
        }
        g.restoreGState()
        g.addPath(box); g.setStrokeColor(RGBA(hex: "BFBFBF")!.cg); g.setLineWidth(1); g.strokePath()
    }
}
