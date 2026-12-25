// Таблицы: строки, столбцы, объединение и разделение ячеек. Объединения при любых переменах остаются целыми.
import AppKit
import SwiftUI

/// Объединённая область: левый верхний угол и размер
struct Area: Equatable {
    var r: Int, c: Int, h: Int, w: Int
    func has(_ y: Int, _ x: Int) -> Bool { y >= r && y < r + h && x >= c && x < c + w }
    func meets(_ o: Area) -> Bool { r < o.r + o.h && o.r < r + h && c < o.c + o.w && o.c < c + w }
}

struct Cells {
    let tbl: XNode
    private(set) var areas: [Area] = []
    var rows: [XNode] { tbl.all("tr") }
    var cols: [XNode] { tbl.first("tblGrid")?.all("gridCol") ?? [] }

    init?(_ t: XNode?) {
        guard let t = t else { return nil }
        tbl = t
        for (r, tr) in t.all("tr").enumerated() {
            for (c, tc) in tr.all("tc").enumerated() where tc.flag("hMerge") != true && tc.flag("vMerge") != true {
                let w = max(1, tc.int("gridSpan") ?? 1), h = max(1, tc.int("rowSpan") ?? 1)
                if w > 1 || h > 1 { areas.append(Area(r: r, c: c, h: h, w: w)) }
            }
        }
    }
    func area(_ r: Int, _ c: Int) -> Area { areas.first { $0.has(r, c) } ?? Area(r: r, c: c, h: 1, w: 1) }

    static func blank(_ src: XNode) -> XNode {
        let x = src.copy()
        x.remove("extLst")
        for k in ["gridSpan", "rowSpan", "hMerge", "vMerge"] { x[k] = nil }
        if let b = x.first("txBody") {
            let keep = b.first("p")?.first("pPr")?.copy()
            b.kids.removeAll { $0.local == "p" }
            b.kids.append(XNode("a:p", [], [keep].compactMap { $0 }))
        }
        return x
    }
    private static func empty(_ tc: XNode) -> Bool { (tc.first("txBody")?.innerText ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    /// Пометки об объединении пишутся заново по списку областей
    private func mark() {
        let n = cols.count
        for (r, tr) in rows.enumerated() {
            for (c, tc) in tr.all("tc").enumerated() where c < n {
                for k in ["gridSpan", "rowSpan", "hMerge", "vMerge"] { tc[k] = nil }
                guard let a = areas.first(where: { $0.has(r, c) }) else { continue }
                if r == a.r, a.h > 1 { tc["rowSpan"] = String(a.h) }
                if c == a.c, a.w > 1 { tc["gridSpan"] = String(a.w) }
                if c > a.c { tc["hMerge"] = "1" }
                if r > a.r { tc["vMerge"] = "1" }
            }
        }
    }
    /// Область, расширенная так, чтобы не разрезать прежние объединения
    func whole(_ a: Area) -> Area {
        var x = a, go = true
        while go {
            go = false
            for o in areas where o.meets(x) {
                let r = min(x.r, o.r), c = min(x.c, o.c), n = Area(r: r, c: c, h: max(x.r + x.h, o.r + o.h) - r, w: max(x.c + x.w, o.c + o.w) - c)
                if n != x { x = n; go = true }
            }
        }
        return x
    }
    mutating func merge(_ q: Area) {
        let a = whole(q), l = rows
        guard a.h * a.w > 1, a.r + a.h <= l.count, a.c + a.w <= cols.count else { return }
        areas.removeAll { $0.meets(a) }
        areas.append(a)
        // Текст всех ячеек собирается в первой, как в PowerPoint
        let home = l[a.r].all("tc")[a.c]
        var ps: [XNode] = []
        for r in a.r..<(a.r + a.h) {
            let cs = l[r].all("tc")
            for c in a.c..<(a.c + a.w) where c < cs.count && !Cells.empty(cs[c]) {
                ps += cs[c].first("txBody")?.all("p") ?? []
                if cs[c] !== home, let b = cs[c].first("txBody") { b.kids.removeAll { $0.local == "p" }; b.kids.append(XNode("a:p")) }
            }
        }
        if !ps.isEmpty, let b = home.first("txBody") { b.kids.removeAll { $0.local == "p" }; b.kids += ps }
        mark()
    }
    mutating func split(_ r: Int, _ c: Int) { areas.removeAll { $0.has(r, c) }; mark() }

    /// after = -1 — перед первой
    mutating func addRow(after: Int) {
        let l = rows
        guard !l.isEmpty else { return }
        let src = l[min(max(after, 0), l.count - 1)], new = src.copy()
        new.remove("extLst")
        new.kids = new.kids.map { $0.local == "tc" ? Cells.blank($0) : $0 }
        let at = after < 0 ? tbl.kids.firstIndex { $0 === l[0] } : tbl.kids.firstIndex { $0 === src }.map { $0 + 1 }
        guard let i = at else { return }
        tbl.kids.insert(new, at: i)
        for k in areas.indices { if areas[k].r > after { areas[k].r += 1 } else if areas[k].r + areas[k].h - 1 > after { areas[k].h += 1 } }
        mark()
    }
    mutating func addColumn(after: Int) {
        guard let g = tbl.first("tblGrid"), !cols.isEmpty else { return }
        let from = min(max(after, 0), cols.count - 1)
        for tr in rows {
            let cs = tr.all("tc")
            guard from < cs.count, let k = tr.kids.firstIndex(where: { $0 === cs[from] }) else { continue }
            tr.kids.insert(Cells.blank(cs[from]), at: after < 0 ? k : k + 1)
        }
        let old = cols[from], x = old.copy()
        x.remove("extLst")
        if let k = g.kids.firstIndex(where: { $0 === old }) { g.kids.insert(x, at: after < 0 ? k : k + 1) }
        for k in areas.indices { if areas[k].c > after { areas[k].c += 1 } else if areas[k].c + areas[k].w - 1 > after { areas[k].w += 1 } }
        mark()
    }
    /// Содержимое объединённой ячейки переезжает, если удаляется строка или столбец, где оно лежит
    private static func hand(_ a: XNode, _ b: XNode) {
        let keep = a.kids
        b.kids = keep.map { $0.copy() }
    }
    mutating func dropRow(_ r: Int) {
        let l = rows
        guard l.count > 1, r < l.count else { return }
        for a in areas where a.r == r && a.h > 1 && r + 1 < l.count { Cells.hand(l[r].all("tc")[a.c], l[r + 1].all("tc")[a.c]) }
        tbl.kids.removeAll { $0 === l[r] }
        for k in areas.indices { if areas[k].r > r { areas[k].r -= 1 } else if areas[k].r + areas[k].h > r { areas[k].h -= 1 } }
        areas.removeAll { $0.h < 1 || $0.h * $0.w < 2 }
        mark()
    }
    mutating func dropColumn(_ c: Int) {
        guard let g = tbl.first("tblGrid"), cols.count > 1, c < cols.count else { return }
        let l = rows
        for a in areas where a.c == c && a.w > 1 && a.r < l.count { let cs = l[a.r].all("tc"); if c + 1 < cs.count { Cells.hand(cs[c], cs[c + 1]) } }
        for tr in l { let cs = tr.all("tc"); if c < cs.count { tr.kids.removeAll { $0 === cs[c] } } }
        let gone = cols[c]
        g.kids.removeAll { $0 === gone }
        for k in areas.indices { if areas[k].c > c { areas[k].c -= 1 } else if areas[k].c + areas[k].w > c { areas[k].w -= 1 } }
        areas.removeAll { $0.w < 1 || $0.h * $0.w < 2 }
        mark()
    }
}

extension Editor {
    var cells: Cells? {
        guard let i = selection.first, selection.count == 1, let k = spTree?.kids, i < k.count else { return nil }
        return Cells(k[i].at("graphic/graphicData/tbl"))
    }
    func tableEdit(_ what: String) {
        let cell = canvas?.target?.cell
        commit()
        editCells { t in
            let n = t.rows.count, m = t.cols.count
            guard n > 0, m > 0 else { return }
            let a = t.area(min(cell?.row ?? n - 1, n - 1), min(cell?.col ?? m - 1, m - 1))
            switch what {
            case "row+": t.addRow(after: a.r + a.h - 1)
            case "row^": t.addRow(after: a.r - 1)
            case "col+": t.addColumn(after: a.c + a.w - 1)
            case "col<": t.addColumn(after: a.c - 1)
            case "row-": t.dropRow(a.r)
            case "col-": t.dropColumn(a.c)
            default:
                let pr = t.tbl.ensure("a:tblPr", before: ["tblGrid"])
                pr[what] = pr.flag(what) == true ? "0" : "1"
            }
        }
    }
    func editCells(_ f: (inout Cells) -> Void) {
        guard let p = part, let i = selection.first, selection.count == 1 else { return }
        edit("Таблица") {
            guard let t = deck.edit(p).at("cSld/spTree"), i < t.kids.count, var c = Cells(t.kids[i].at("graphic/graphicData/tbl")) else { return }
            f(&c)
            // Рамка по новой сетке
            let w = c.cols.reduce(0.0) { $0 + ($1.dbl("w") ?? 0) }, h = c.rows.reduce(0.0) { $0 + ($1.dbl("h") ?? 0) }
            if let e = t.kids[i].at("xfrm/ext") { e["cx"] = String(Int(w)); e["cy"] = String(Int(h)) }
        }
    }
}

/// Схема таблицы: проводят мышью по клеткам — они объединяются, щелчок по объединённой делит её
struct MergeMap: View {
    @ObservedObject var e: Editor
    @State private var from: (r: Int, c: Int)?
    @State private var to: (r: Int, c: Int)?
    init(e: Editor) { self.e = e }

    private func picked(_ t: Cells) -> Area? {
        guard let a = from, let b = to else { return nil }
        return t.whole(Area(r: min(a.r, b.r), c: min(a.c, b.c), h: abs(a.r - b.r) + 1, w: abs(a.c - b.c) + 1))
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            Text(T("Объединить ячейки")).font(.system(size: 13, weight: .bold))
            if let t = e.cells {
                let n = t.rows.count, m = t.cols.count, w = min(46, 440 / CGFloat(max(1, m))), h = min(26, 330 / CGFloat(max(1, n))), sel = picked(t)
                let names = t.rows.map { $0.all("tc").map { Compare.text($0) } }
                ZStack(alignment: .topLeading) {
                    ForEach(0..<(n * m), id: \.self) { k in
                        let r = k / m, c = k % m, a = t.area(r, c)
                        if a.r == r, a.c == c {
                            let on = sel.map { $0.meets(a) } ?? false, joined = a.h * a.w > 1
                            RoundedRectangle(cornerRadius: 3).fill(on ? Tint.teal.opacity(0.45) : (joined ? Tint.teal.opacity(0.20) : Theme.card))
                                .overlay(RoundedRectangle(cornerRadius: 3).stroke(on || joined ? Tint.teal : Theme.line, lineWidth: on ? 1.6 : 0.8))
                                .overlay(Text(c < names[r].count ? names[r][c] : "").font(.system(size: 8)).foregroundColor(.secondary).lineLimit(1).padding(2))
                                .frame(width: w * CGFloat(a.w) - 2, height: h * CGFloat(a.h) - 2).offset(x: w * CGFloat(c), y: h * CGFloat(r))
                        }
                    }
                }
                .frame(width: w * CGFloat(m), height: h * CGFloat(n), alignment: .topLeading).contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 0)
                    .onChanged { g in
                        func at(_ p: CGPoint) -> (r: Int, c: Int) { (min(max(Int(p.y / h), 0), n - 1), min(max(Int(p.x / w), 0), m - 1)) }
                        from = at(g.startLocation); to = at(g.location)
                    }
                    .onEnded { _ in
                        if let a = from, let b = to {
                            e.commit()
                            if a == b { if t.area(a.r, a.c).h * t.area(a.r, a.c).w > 1 { e.editCells { $0.split(a.r, a.c) } } }
                            else if let q = picked(t) { e.editCells { $0.merge(q) } }
                        }
                        from = nil; to = nil
                    })
                HStack(spacing: 7) { Sym("hand.draw.fill").foregroundColor(Tint.teal); Text(T("Проведите по клеткам, чтобы объединить их. Щелчок по объединённой клетке разделит её.")).font(.system(size: 11)).foregroundColor(.secondary).fixedSize(horizontal: false, vertical: true) }.frame(width: max(230, w * CGFloat(m)), alignment: .leading)
            }
        }.padding(14)
    }
}
