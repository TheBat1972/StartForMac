// Сводная диаграмма: строится по сводной таблице и меняется вместе с ней. Поля перетаскиваются в той же панели, что и у сводной.
import AppKit
import SwiftUI

extension Book {
    /// С какой сводной связана диаграмма: в файле это «[Книга.xlsx]Лист!Сводная1»
    static func pivotName(_ t: XNode?) -> String? {
        guard let s = t?.at("pivotSource/name")?.innerText, let i = s.lastIndex(of: "!") else { return nil }
        return String(s[s.index(after: i)...])
    }
    func pivotOf(_ t: XNode?) -> (sheet: Sheet, pivot: Pivot)? {
        guard let n = Book.pivotName(t) else { return nil }
        let l = sheets.flatMap { s in s.d.pivots.filter { $0.name.caseInsensitiveCompare(n) == .orderedSame }.map { (sheet: s, pivot: $0) } }
        if l.count < 2 { return l.first }
        // Одинаковые имена на разных листах: решает имя листа
        let full = t?.at("pivotSource/name")?.innerText ?? ""
        return l.first { full.hasSuffix("]" + $0.sheet.name + "!" + $0.pivot.name) } ?? l.first
    }
    static func pivotLink(_ s: Sheet, _ p: Pivot, _ file: String) -> XNode {
        XNode("c:pivotSource", [], [XNode("c:name", [], [.textNode("[" + file + "]" + s.name + "!" + p.name)]), XNode("c:fmtId", [(k: "val", v: "0")])])
    }
    static func linked(_ t: XNode, _ link: XNode) {
        t.remove("pivotSource")
        t.insert(link, before: ["protection", "chart", "spPr", "txPr", "externalData", "printSettings", "userShapes", "extLst"])
    }
    /// Ряды по готовой сводной: без итогов, подписи — все поля строк
    func pivotRows(_ p: Pivot, _ s: Sheet) -> [ChartSpec.Series] {
        let R = p.rows.count, C = p.cols.count, D = p.values.count, left = C == 0 ? R : max(1, R), top = p.area.r0 + p.body + p.heads
        guard D > 0, !p.blank, top <= p.area.r1 else { return [] }
        var runs: [(a: Int, b: Int)] = []
        for r in top...p.area.r1 where p.lines[r - p.area.r0] == nil { if let e = runs.last, e.b == r - 1 { runs[runs.count - 1].b = r } else { runs.append((a: r, b: r)) } }
        guard !runs.isEmpty else { return [] }
        /// Промежуточные итоги делят столбец на куски: они перечисляются через запятую
        func address(_ c0: Int, _ c1: Int) -> String {
            let l = runs.prefix(200).map { ChartSpec.address(s, Area($0.a, c0, $0.b, c1)) }
            return l.count == 1 ? l[0] : "(" + l.joined(separator: ",") + ")"
        }
        func head(_ r: Int, _ c: Int) -> String { s.d.cell(r, c).map { NumFmt.of(styles.look(Int($0.s)).code).show($0.v).text } ?? "" }
        var out: [ChartSpec.Series] = []
        for c in (p.area.c0 + left)...max(p.area.c0 + left, p.area.c1) where c <= p.area.c1 && p.sides[c - p.area.c0] == nil && out.count < 60 {
            var q = ChartSpec.Series(name: nil, cats: R > 0 ? address(p.area.c0, p.area.c0 + R - 1) : nil, vals: address(c, c))
            if C == 0 || (C == 1 && D == 1) { q.name = ChartSpec.address(s, Area(Pos(top - 1, c))) } else {
                var w: [String] = []
                for k in 0..<C {
                    var x = c
                    // Подпись группы стоит только над первым её столбцом
                    while x > p.area.c0 + left, head(p.area.r0 + p.body + 1 + k, x).isEmpty { x -= 1 }
                    let t = head(p.area.r0 + p.body + 1 + k, x)
                    if !t.isEmpty { w.append(t) }
                }
                if D > 1 { w.append(head(top - 1, c)) }
                q.text = w.joined(separator: " – ")
            }
            out.append(q)
        }
        return out
    }
    /// После пересчёта сводной её диаграммы получают новые ряды
    func freshPivotCharts(_ id: Int) {
        for h in sheets {
            var hit = false
            for i in h.d.arts.indices {
                guard let t = h.d.arts[i].tree, let q = pivotOf(t), q.pivot.id == id else { continue }
                var x = ChartSpec.read(t).spec
                let n = x.list.count
                x.list = pivotRows(q.pivot, q.sheet)
                if x.kind.round { x.list = Array(x.list.prefix(1)) }
                let fresh = x.build(ChartFeed(book: self, sheet: h))
                let new = x.kind.combo && n != x.list.count ? ChartSpec.kept(t, fresh) : ChartSpec.swapped(t, x, fresh)
                if let l = t.first("pivotSource") { Book.linked(new, l.copy()) }
                // Имя единственного ряда служит заголовком: при смене поля оно меняется само
                h.d.arts[i].tree = new; hit = true
            }
            if hit { h.d.touchArts() }
        }
    }
    func pivotChart(_ h: Sheet, _ s: Sheet, _ p: Pivot, _ kind: ChartKind, _ file: String, _ from: Peg, _ to: Peg) -> Art {
        var x = ChartSpec()
        x.kind = kind; x.list = pivotRows(p, s); x.legend = x.list.count > 1 || kind.round ? "r" : ""
        if kind.round { x.list = Array(x.list.prefix(1)); x.labels = true }
        let t = x.build(ChartFeed(book: self, sheet: h))
        Book.linked(t, Book.pivotLink(s, p, file))
        let a = addChart(h, t, from, to)
        h.d.arts.append(a); h.d.touchArts()
        return a
    }
}

extension Editor {
    /// Сводная выделенной диаграммы
    var chartPivot: (sheet: Sheet, pivot: Pivot)? { art.flatMap { $0.kind == .chart ? book.pivotOf($0.tree) : nil } }
    var fileName: String { document?.fileURL?.lastPathComponent ?? "Book.xlsx" }
    /// Сводная диаграмма из данных вокруг курсора; если курсор в сводной — по ней
    func insertPivotChart(_ k: ChartKind = .column) {
        guard let p = pivotAt(sheet, active), artID == nil else { insertPivot(chart: k); return }
        if p.odd || p.foreign { note = T("Сначала переведите сводную в табличный вид: кнопка в панели справа"); NSSound.beep(); return }
        guard !p.values.isEmpty, let r = grid?.room(for: p.area) else { note = T("Сначала перетащите поле в «Значения»"); NSSound.beep(); return }
        var made: Art?
        edit("Сводная диаграмма") { made = book.pivotChart(sheet, sheet, p, k, fileName, r.from, r.to) }
        Habit.set("chart.fields", true); Habit.set("chart.pane", true)
        pickArt(made?.id)
    }
    /// Вместе со сводной уходят её диаграммы: без неё показывать нечего
    func dropPivotCharts(_ id: Int) {
        for h in book.sheets { let n = h.d.arts.count, gone = h.d.arts.filter { book.pivotOf($0.tree)?.pivot.id == id }.map { $0.id }; if !gone.isEmpty { h.d.arts.removeAll { gone.contains($0.id) }; if h.d.arts.count != n { h.d.touchArts() } } }
    }
}

/// Справа от сводной диаграммы: её поля или оформление
struct PivotChartPane: View {
    @ObservedObject var e: Editor
    @State private var fields = Habit.flag("chart.fields", true)
    init(e: Editor) { self.e = e }
    var body: some View {
        VStack(spacing: 0) {
            Picker("", selection: Binding(get: { fields }, set: { fields = $0; Habit.set("chart.fields", $0) })) { Text(T("Поля")).tag(true); Text(T("Оформление")).tag(false) }
                .pickerStyle(.segmented).labelsHidden().padding(.horizontal, 10).padding(.vertical, 7)
            Rectangle().fill(Theme.line).frame(height: 1)
            if fields { PivotPane(e: e) } else { ChartPane(e: e) }
        }.frame(width: fields ? 268 : 286).background(Theme.side)
    }
}
