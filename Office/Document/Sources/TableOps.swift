// Правка таблиц: таблица разбирается на строки и ячейки, меняется и встаёт на место прежней одним действием.
import AppKit

private struct PCell { var attrs: [(k: String, v: String)] = [], props: XNode?, cover: XNode?, text: NSAttributedString?, col = 0
    var span: Int { max(1, props?.first("gridSpan")?.int("w:val") ?? 1) }
    /// Свойства меняются и у закрытой ячейки: она хранится целиком
    mutating func edit(_ f: (XNode) -> Void) {
        let p = props?.copy() ?? W("tcPr")
        f(p)
        props = p
        if let c = cover?.copy() { c.remove("tcPr"); c.kids.insert(p, at: 0); cover = c }
    }
    mutating func set(span n: Int) { edit { $0.set(n > 1 ? W("gridSpan", String(n)) : nil, "gridSpan", Order.cell) } }
}
private struct PRow { var attrs: [(k: String, v: String)] = [], head: [XNode] = [], cells: [PCell] = [] }
private struct Plan { var shell: XNode, rows: [PRow], widths: [Double] }

extension Editor {
    private func blank(_ like: PCell?) -> PCell {
        var c = PCell()
        let p = like?.props?.copy() ?? W("tcPr")
        for k in ["gridSpan", "vMerge", "hMerge"] { p.remove(k) }
        c.props = p
        return c
    }
    private func covered(_ like: PCell) -> PCell {
        var c = blank(like)
        c.props?.set(W("vMerge"), "vMerge", Order.cell)
        if like.span > 1 { c.props?.set(W("gridSpan", String(like.span)), "gridSpan", Order.cell) }
        c.cover = W("tc", nil, [], [c.props!, W("p")])
        return c
    }

    private func plan(_ t: DTable) -> Plan {
        Plan(shell: t.shell, rows: t.rows.map { r in PRow(attrs: r.attrs, head: r.head, cells: r.cells.map { c in
            PCell(attrs: c.attrs, props: c.props, cover: c.cover, text: c.covered ? nil : range(of: c).map { store.attributedSubstring(from: $0) }, col: c.col)
        }) }, widths: t.widths)
    }

    /// focus — строка и столбец, где после правки окажется курсор
    private func rebuild(_ t: DTable, _ name: String, focus: (Int, Int), _ f: (inout Plan) -> Void) {
        guard let old = range(of: t) else { return }
        var p = plan(t)
        f(&p)
        p.rows.removeAll { $0.cells.isEmpty }
        guard !p.rows.isEmpty, p.rows.contains(where: { $0.cells.contains { $0.cover == nil } }) else { dropTable(t); return }
        let list = store.path(old.location).list
        let outer = Array(list.prefix(list.firstIndex { ($0 as? DCell)?.table === t } ?? 0))
        let (m, table) = build(p, outer)
        replace(old, m, name)
        let r = min(focus.0, table.rows.count - 1)
        if let c = table.rows[max(0, r)].cells.last(where: { $0.col <= focus.1 && !$0.covered }) ?? table.rows[max(0, r)].cells.first(where: { !$0.covered }), let q = range(of: c) { pane?.setSelectedRange(NSRange(location: q.location, length: 0)) }
        if let v = pane { v.window?.makeFirstResponder(v) }
    }
    private func build(_ p: Plan, _ outer: [AnyObject]) -> (NSAttributedString, DTable) {
        let shell = p.shell.copy()
        shell.remove("tblGrid")
        let grid = W("tblGrid", nil, [], p.widths.map { W("gridCol", nil, [("w", String(Int(($0 * 20).rounded())))]) })
        shell.kids.insert(grid, at: (shell.kids.firstIndex { $0.local == "tblPr" } ?? -1) + 1)
        var cells: [(DCell, NSAttributedString?)] = []
        let rows = p.rows.map { r -> DRow in
            var c = 0
            return DRow(r.attrs, r.head, r.cells.map { x -> DCell in
                var x = x
                let w = p.widths[min(c, p.widths.count - 1)..<min(c + x.span, p.widths.count)].reduce(0, +)
                c += x.span
                x.edit { $0.set(W("tcW", nil, [("w", String(Int((w * 20).rounded()))), ("type", "dxa")]), "tcW", Order.cell) }
                let d = DCell(x.attrs, x.props, cover: x.cover)
                if x.cover == nil { cells.append((d, x.text)) }
                return d
            })
        }
        let t = DTable(shell: shell, rows: rows, room: now.room, wide: p.widths), out = NSMutableAttributedString()
        for r in rows { for c in r.cells { c.hold(t) } }
        for (d, s) in cells {
            let m = NSMutableAttributedString(attributedString: s ?? NSAttributedString(string: "\n", attributes: [.dxRun: XBox.run, .dxPara: XBox.para]))
            var jobs: [(NSRange, BPath)] = []
            m.enumerateAttribute(.dxPath, in: NSRange(location: 0, length: m.length)) { v, q, _ in
                // Вложенная таблица переезжает вместе с ячейкой
                let l = (v as? BPath)?.list ?? []
                jobs.append((q, BPath(outer + [d] + (l.count > outer.count + 1 ? Array(l[(outer.count + 1)...]) : []))))
            }
            for (q, b) in jobs { m.addAttribute(.dxPath, value: b, range: q) }
            out.append(m)
        }
        return (out, t)
    }

    // MARK: Команды

    func newTable(_ rows: Int, _ cols: Int) {
        let room = cell.map { $0.width - 12 } ?? now.room, line = store.par(sel.location)
        let style = book.styles["TableGrid"] != nil
        let pr = W("tblPr", nil, [], (style ? [W("tblStyle", "TableGrid")] : []) + [W("tblW", nil, [("w", String(Int(room * 20))), ("type", "dxa")])])
        // Рамки пишутся и в саму таблицу: так её вид не зависит от стилей документа
        pr.kids.append(W("tblBorders", nil, [], ["top", "left", "bottom", "right", "insideH", "insideV"].map { W($0, "single", [("sz", "4"), ("space", "0"), ("color", "auto")]) }))
        pr.kids.append(W("tblLayout", nil, [("type", "fixed")])); pr.kids.append(W("tblLook", "04A0", [("firstRow", "1"), ("lastRow", "0"), ("firstColumn", "1"), ("lastColumn", "0"), ("noHBand", "0"), ("noVBand", "1")]))
        let tight = XBox(W("pPr", nil, [], [W("spacing", nil, [("after", "0"), ("line", "240"), ("lineRule", "auto")])]))
        let one = PCell(attrs: [], props: W("tcPr"), cover: nil, text: NSAttributedString(string: "\n", attributes: [.dxRun: XBox.run, .dxPara: tight]), col: 0)
        let p = Plan(shell: W("tbl", nil, [], [pr]), rows: (0..<rows).map { _ in PRow(cells: Array(repeating: one, count: cols)) }, widths: Array(repeating: room / Double(cols), count: cols))
        let (m, t) = build(p, store.path(line.location).list)
        // Таблица встаёт перед пустым абзацем или после непустого
        replace(NSRange(location: line.length == 1 ? line.location : NSMaxRange(line), length: 0), line.length > 1 && NSMaxRange(line) >= store.length ? glue(m, line) : m, "Таблица")
        if let q = t.rows[0].cells.first.flatMap({ range(of: $0) }) { pane?.setSelectedRange(NSRange(location: q.location, length: 0)) }
        if let v = pane { v.window?.makeFirstResponder(v) }
        update()
    }
    /// После таблицы в конце документа нужен обычный абзац
    private func glue(_ m: NSAttributedString, _ line: NSRange) -> NSAttributedString {
        let o = NSMutableAttributedString(attributedString: m)
        o.append(NSAttributedString(string: "\n", attributes: [.dxRun: XBox.run, .dxPara: XBox.para, .dxPath: store.path(line.location)]))
        return o
    }
    func row(below: Bool) {
        guard let c = cells.last ?? cell, let first = cells.first else { return }
        let y = below ? c.row.index + c.tall : first.row.index
        rebuild(c.table, "Строка", focus: (y, below ? 0 : c.col)) { p in
            let ref = min(max(0, below ? y - 1 : y), p.rows.count - 1), src = p.rows[ref]
            // Там, где вертикальное объединение продолжается ниже, новая строка входит в него
            let next = y < p.rows.count ? p.rows[y] : nil
            let head = src.head.filter { $0.local == "trPr" }.map { h -> XNode in let n = h.copy(); n.remove("tblHeader"); return n }
            let row = PRow(attrs: [], head: head, cells: src.cells.map { x -> PCell in
                if let n = next?.cells.first(where: { $0.col == x.col }), n.cover != nil { return covered(x) }
                var b = blank(x)
                if x.span > 1 { b.set(span: x.span) }
                b.text = emptied(x.text ?? p.rows.lazy.compactMap { r in r.cells.first { $0.col == x.col }?.text }.first)
                return b
            })
            p.rows.insert(row, at: min(y, p.rows.count))
        }
    }
    /// Пустой абзац с тем же оформлением, что в соседней ячейке
    private func emptied(_ s: NSAttributedString?) -> NSAttributedString? {
        guard let s = s, s.length > 0 else { return nil }
        var a = s.attributes(at: 0, effectiveRange: nil)
        for k in [NSAttributedString.Key.dxSrc, .dxObj, .dxIn, .dxMarks, .attachment, .dxMark, .dxBreak, .dxFloat] { a[k] = nil }
        if let p = a[.dxPath] as? BPath, p.cells.count > 1 { return nil }
        return NSAttributedString(string: "\n", attributes: a)
    }
    func column(right: Bool) {
        guard let c = right ? cells.last ?? cell : cells.first ?? cell else { return }
        let x = right ? c.col + c.span : c.col
        rebuild(c.table, "Столбец", focus: (c.row.index, x)) { p in
            let total = p.widths.reduce(0, +), near = p.widths[min(max(0, right ? x - 1 : x), p.widths.count - 1)]
            p.widths.insert(near, at: min(x, p.widths.count))
            let k = total / p.widths.reduce(0, +)
            p.widths = p.widths.map { $0 * k }
            for i in p.rows.indices {
                if let j = p.rows[i].cells.firstIndex(where: { $0.col < x && $0.col + $0.span > x }) { p.rows[i].cells[j].set(span: p.rows[i].cells[j].span + 1); continue }
                let j = p.rows[i].cells.firstIndex { $0.col >= x } ?? p.rows[i].cells.count
                let like = p.rows[i].cells.indices.contains(right ? j - 1 : j) ? p.rows[i].cells[right ? j - 1 : j] : nil
                var b = blank(like)
                b.text = emptied(like?.text)
                p.rows[i].cells.insert(b, at: j)
            }
        }
    }
    func deleteRows() {
        guard let c = cells.first else { return }
        let ys = Set(cells.flatMap { x in (x.row.index..<(x.row.index + x.tall)) })
        rebuild(c.table, "Удаление строк", focus: (c.row.index, c.col)) { p in
            for y in ys.sorted(by: >) where y < p.rows.count {
                // Объединение, начатое в удаляемой строке, начинается теперь строкой ниже
                if y + 1 < p.rows.count, !ys.contains(y + 1) {
                    for x in p.rows[y].cells { if let j = p.rows[y + 1].cells.firstIndex(where: { $0.col == x.col && $0.cover != nil }), x.cover == nil {
                        var n = p.rows[y + 1].cells[j]
                        n.cover = nil; n.text = x.text; n.props = x.props
                        p.rows[y + 1].cells[j] = n
                    } }
                }
                p.rows.remove(at: y)
            }
            tidyMerges(&p)
        }
    }
    func deleteColumns() {
        guard let c = cells.first else { return }
        let xs = Set(cells.flatMap { x in (x.col..<(x.col + x.span)) })
        rebuild(c.table, "Удаление столбцов", focus: (c.row.index, max(0, c.col - 1))) { p in
            for i in p.rows.indices {
                p.rows[i].cells = p.rows[i].cells.compactMap { k in
                    var k = k
                    let left = (k.col..<(k.col + k.span)).filter { !xs.contains($0) }.count
                    if left == 0 { return nil }
                    if left != k.span { k.set(span: left) }
                    return k
                }
            }
            let total = p.widths.reduce(0, +)
            p.widths = p.widths.enumerated().filter { !xs.contains($0.offset) }.map { $0.element }
            if !p.widths.isEmpty { let k = total / p.widths.reduce(0, +); p.widths = p.widths.map { $0 * k } }
        }
    }
    /// Объединение из одной строки — уже не объединение
    private func tidyMerges(_ p: inout Plan) {
        var x: [Int: Int] = [:]
        for i in p.rows.indices { var c = 0; for j in p.rows[i].cells.indices { p.rows[i].cells[j].col = c; c += p.rows[i].cells[j].span }; x[i] = c }
        for i in p.rows.indices { for j in p.rows[i].cells.indices where p.rows[i].cells[j].cover == nil && p.rows[i].cells[j].props?.first("vMerge") != nil {
            let c = p.rows[i].cells[j].col
            if i + 1 >= p.rows.count || p.rows[i + 1].cells.first(where: { $0.col == c })?.cover == nil { p.rows[i].cells[j].edit { $0.remove("vMerge") } }
        } }
    }
    func dropTable(_ t0: DTable? = nil) {
        guard let t = t0 ?? cell?.table, let r = range(of: t) else { return }
        // Отдельно стоящая таблица удаляется вместе со своим местом на листе
        if let q = tableSpot, q.box.table?.table === t { picked = q.box.uid; deletePicture(); return }
        replace(r, NSAttributedString(), "Удаление таблицы")
        pane?.setSelectedRange(NSRange(location: min(r.location, max(0, store.length - 1)), length: 0))
        update()
    }
    func merge() {
        let l = cells
        guard l.count > 1, let c = l.first else { return }
        let y0 = l.map { $0.row.index }.min()!, y1 = l.map { $0.row.index + $0.tall }.max()!, x0 = l.map { $0.col }.min()!, x1 = l.map { $0.col + $0.span }.max()!
        // Объединяется только прямоугольник
        for r in c.table.rows[y0..<y1] { for k in r.cells where k.col < x1 && k.col + k.span > x0 && (k.col < x0 || k.col + k.span > x1) { NSSound.beep(); return } }
        rebuild(c.table, "Объединение ячеек", focus: (y0, x0)) { p in
            let all = NSMutableAttributedString()
            for y in y0..<y1 { for k in p.rows[y].cells where k.col >= x0 && k.col < x1 { if let t = k.text, t.string != "\n" { all.append(t) } } }
            for y in y0..<y1 {
                guard let j = p.rows[y].cells.firstIndex(where: { $0.col == x0 }) else { continue }
                var k = p.rows[y].cells[j]
                if y == y0 {
                    k.cover = nil
                    if all.length > 0 { k.text = all }
                    k.set(span: x1 - x0)
                    k.edit { $0.set(y1 - y0 > 1 ? W("vMerge", "restart") : nil, "vMerge", Order.cell) }
                } else { k.cover = nil; k.set(span: x1 - x0); k = covered(k); k.text = nil }
                p.rows[y].cells.removeAll { $0.col >= x0 && $0.col < x1 }
                p.rows[y].cells.insert(k, at: p.rows[y].cells.firstIndex { $0.col > x0 } ?? p.rows[y].cells.count)
            }
        }
    }
    func split() {
        guard let c = cell, c.span > 1 || c.tall > 1 else { NSSound.beep(); return }
        rebuild(c.table, "Разделение ячейки", focus: (c.row.index, c.col)) { p in
            for y in c.row.index..<(c.row.index + c.tall) {
                guard let j = p.rows[y].cells.firstIndex(where: { $0.col == c.col }) else { continue }
                var k = p.rows[y].cells[j]
                let n = k.span
                k.cover = nil
                k.edit { $0.remove("gridSpan"); $0.remove("vMerge") }
                p.rows[y].cells[j] = k
                for i in 1..<max(2, n) where i < n { var b = blank(k); b.text = emptied(k.text); b.col = k.col + i; p.rows[y].cells.insert(b, at: j + i) }
            }
        }
    }
    private func cellProps(_ name: String, _ f: @escaping (XNode, DCell) -> Void) {
        let l = cells
        guard let c = l.first else { return }
        let keep = sel
        rebuild(c.table, name, focus: (c.row.index, c.col)) { p in
            for k in l { if let j = p.rows[k.row.index].cells.firstIndex(where: { $0.col == k.col }) { p.rows[k.row.index].cells[j].edit { f($0, k) } } }
        }
        pane?.setSelectedRange(keep)
    }
    func cellShade(_ c: ColorSpec?) { cellProps("Заливка ячеек") { n, _ in n.set(c.map { W("shd", "clear", [("color", "auto")] + self.colorAttrs($0, "fill", "themeFill")) }, "shd", Order.cell) } }
    func cellAlign(_ k: String) { cellProps("Выравнивание в ячейке") { n, _ in n.set(k == "top" ? nil : W("vAlign", k), "vAlign", Order.cell) } }
    /// all, none или outer: рамки у выбранных ячеек
    func cellBorder(_ kind: String, _ c: ColorSpec?, _ width: Double) {
        let l = cells
        guard !l.isEmpty else { return }
        let y0 = l.map { $0.row.index }.min()!, y1 = l.map { $0.row.index + $0.tall }.max()!, x0 = l.map { $0.col }.min()!, x1 = l.map { $0.col + $0.span }.max()!
        let hex = c.map { book.rgb($0).hex } ?? "auto", sz = String(Int((width * 8).rounded()))
        cellProps("Границы") { n, k in
            let b = n.first("tcBorders")?.copy() ?? W("tcBorders")
            for (s, edge) in [("top", k.row.index == y0), ("left", k.col == x0), ("bottom", k.row.index + k.tall == y1), ("right", k.col + k.span == x1)] {
                if kind == "outer", !edge { continue }
                b.set(kind == "none" ? W(s, "nil") : W(s, "single", [("sz", sz), ("space", "0"), ("color", hex)]), s, ["top", "left", "start", "bottom", "right", "end", "insideH", "insideV", "tl2br", "tr2bl"])
            }
            n.set(b, "tcBorders", Order.cell)
        }
    }
    func evenColumns() {
        guard let c = cell else { return }
        rebuild(c.table, "Одинаковые столбцы", focus: (c.row.index, c.col)) { p in let t = p.widths.reduce(0, +); p.widths = p.widths.map { _ in t / Double(p.widths.count) } }
    }
    /// Ширина столбца, где стоит курсор: место берётся у соседа справа, у последнего — меняется вся таблица
    func columnWidth(_ v: Double) {
        guard let c = cell else { return }
        rebuild(c.table, "Ширина столбца", focus: (c.row.index, c.col)) { p in
            let i = min(c.col + c.span - 1, p.widths.count - 1), d = max(10, v) - c.width
            p.widths[i] = max(10, p.widths[i] + d)
            if i + 1 < p.widths.count { p.widths[i + 1] = max(10, p.widths[i + 1] - d) }
        }
    }
    func scaleTable(_ t: DTable, _ v: Double) {
        let c = cell.flatMap { $0.table === t ? $0 : nil }
        rebuild(t, "Ширина таблицы", focus: (c?.row.index ?? 0, c?.col ?? 0)) { p in
            let k = max(20, v) / max(1, p.widths.reduce(0, +))
            p.widths = p.widths.map { max(8, $0 * k) }
            let s = p.shell.copy()
            s.first("tblPr")?.set(W("tblW", nil, [("w", String(Int((p.widths.reduce(0, +) * 20).rounded()))), ("type", "dxa")]), "tblW", Order.table)
            p.shell = s
        }
    }
    func headerRow() {
        guard let c = cell else { return }
        rebuild(c.table, "Строка заголовка", focus: (c.row.index, c.col)) { p in
            let n = p.rows[0].head.first { $0.local == "trPr" }?.copy() ?? W("trPr")
            if n.first("tblHeader") != nil { n.remove("tblHeader") } else { n.kids.append(W("tblHeader")) }
            p.rows[0].head = p.rows[0].head.filter { $0.local != "trPr" } + [n]
        }
    }
    var hasHeader: Bool { cell?.table.rows.first?.props?.first("tblHeader") != nil }
}

// MARK: - Сортировка строк

extension Editor {
    /// Столбцы для выбора: по тексту первой строки или по номеру
    func sortNames() -> [(col: Int, title: String)] {
        guard let t = cell?.table else { return [] }
        let first = plan(t).rows.first?.cells ?? []
        return t.widths.indices.map { i in
            let s = first.first { $0.col == i && $0.span == 1 }?.text?.string.replacingOccurrences(of: "\n", with: " ").replacingOccurrences(of: "\u{FFFC}", with: "").trimmingCharacters(in: .whitespaces) ?? ""
            return (col: i, title: s.isEmpty ? Tf("Столбец %@", String(i + 1)) : "\(i + 1). " + String(s.prefix(28)))
        }
    }
    func looksHeaded(_ t: DTable) -> Bool {
        if t.rows.first?.props?.first("tblHeader")?.isOn == true { return true }
        let r = plan(t).rows
        guard r.count > 1 else { return false }
        func numbers(_ x: PRow) -> Int { x.cells.filter { $0.text.flatMap { Figures.read($0.string) } != nil }.count }
        return numbers(r[0]) == 0 && r.dropFirst().contains { numbers($0) > 0 }
    }
    func sortTable(_ col: Int, _ kind: String, up: Bool, head: Bool) {
        guard let c = cell else { return }
        let ys = Set(cells.flatMap { ($0.row.index..<($0.row.index + $0.tall)) }), t = c.table
        let from = ys.count > 1 ? ys.min()! : (head ? 1 : 0), to = ys.count > 1 ? ys.max()! + 1 : t.rows.count
        guard to - from > 1 else { NSSound.beep(); return }
        guard !t.rows[from..<to].contains(where: { r in r.cells.contains { $0.covered || $0.tall > 1 } }) else { say(T("Строки с ячейками, объединёнными по вертикали, переставить нельзя")); return }
        rebuild(t, "Сортировка", focus: (from, col)) { p in
            let part = Array(p.rows[from..<to])
            let words = part.map { r in (r.cells.first { $0.col <= col && col < $0.col + $0.span }?.text?.string ?? "").trimmingCharacters(in: .whitespacesAndNewlines) }
            let full = words.filter { !$0.isEmpty }
            var way = kind
            if way == "auto" { way = full.allSatisfy { Figures.read($0) != nil } ? "number" : (full.allSatisfy { Figures.date($0) != nil } ? "date" : "text") }
            func value(_ s: String) -> Double? { way == "date" ? Figures.date(s)?.timeIntervalSince1970 : Figures.read(s)?.v }
            let values = way == "text" ? [] : words.map { value($0) }
            let order = part.indices.sorted { a, b in
                // Пустые и непонятные всегда в конце, равные остаются в прежнем порядке
                if way == "text" {
                    if words[a].isEmpty != words[b].isEmpty { return words[b].isEmpty }
                    let k = words[a].localizedStandardCompare(words[b])
                    return k == .orderedSame ? a < b : (k == .orderedAscending) == up
                }
                guard let x = values[a] else { return values[b] == nil && a < b }
                guard let y = values[b] else { return true }
                return x == y ? a < b : (x < y) == up
            }
            p.rows.replaceSubrange(from..<to, with: order.map { part[$0] })
        }
    }
}
