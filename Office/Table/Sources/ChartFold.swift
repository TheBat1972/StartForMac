// Откуда диаграмма берёт ряды. Повторяющиеся подписи складываются: итоги считаются формулами на скрытом листе, и диаграмма строится по ним.
// Файл Excel иначе не умеет: диаграмма в нём всегда ссылается на готовые ячейки.
import AppKit

enum FoldFn: String, CaseIterable {
    case sum = "SUMIF", mean = "AVERAGEIF", count = "COUNTIF", most = "MAXIFS", least = "MINIFS"
    var title: String { switch self { case .sum: return "Сумма"; case .mean: return "Среднее"; case .count: return "Количество"; case .most: return "Наибольшее"; case .least: return "Наименьшее" } }
    /// Цены и проценты складывать бессмысленно
    static func usual(_ name: String) -> FoldFn {
        let l = name.lowercased()
        return ["цена", "курс", "процент", "%", "ставка", "средн", "доля", "price", "rate", "average", "share"].contains { l.contains($0) } ? .mean : .sum
    }
}
enum FoldSort: String { case none = "", down = "desc", up = "asc", name = "name" }

/// Итоги по повторяющимся подписям
struct Fold {
    struct Col { var name: String, area: Area, fn: FoldFn }
    var home: Sheet, title: String, cats: Area, cols: [Col], sort = FoldSort.none
}

extension Book {
    static func isFold(_ s: Sheet) -> Bool { s.hidden && (s.name.hasPrefix("Данные диаграммы") || s.name.hasPrefix("Chart Data")) }
    /// Что записано на скрытом листе: читается из его же формул
    func fold(_ s: Sheet) -> Fold? {
        guard Book.isFold(s) else { return nil }
        var f: Fold?
        for x in s.d.rows.count > 1 ? s.d.rows[1].cells : [] where x.c > 0 {
            guard let g = x.f, case .fn(let n)? = g.toks.first, let fn = FoldFn(rawValue: n) else { continue }
            let src = engine.sources(g, s, Pos(1, Int(x.c))).filter { $0.sheet !== s }
            guard let first = src.first else { return nil }
            // У СУММЕСЛИ сначала подписи, у МАКСЕСЛИ — значения
            let turned = fn == .most || fn == .least, cats = turned ? src.last!.area : first.area, vals = turned ? first.area : (src.count > 1 ? src[1].area : first.area)
            if f == nil { f = Fold(home: first.sheet, title: s.d.cell(0, 0)?.v.string ?? "", cats: cats, cols: [], sort: FoldSort(rawValue: s.d.cell(0, 40)?.v.string ?? "") ?? .none) }
            f?.cols.append(Fold.Col(name: s.d.cell(0, Int(x.c))?.v.string ?? "", area: vals, fn: fn))
        }
        return f
    }
    static func kindKey(_ v: Value) -> String? {
        let k: String
        switch v { case .text(let t): k = "t" + t.s.lowercased(); case .num(let n): k = "n" + String(n); case .bool(let b): k = b ? "b1" : "b0"; default: return nil }
        return k.dropFirst().trimmingCharacters(in: .whitespaces).isEmpty ? nil : k
    }
    /// Те же итоги, посчитанные в памяти: для образца, без скрытого листа
    func mock(_ f: Fold) -> (list: [ChartSpec.Series], extra: [String: [(v: Value, s: Int)]]) {
        let l = kinds(f.home, f.cats), d = f.home.d
        var at: [String: Int] = [:]
        for (i, v) in l.enumerated() { if let k = Book.kindKey(v) { at[k] = i } }
        var sum = [[Double]](repeating: [Double](repeating: 0, count: l.count), count: f.cols.count), count = sum, most = sum, least = sum
        d.each(f.cats) { r, x in
            guard let k = Book.kindKey(x.v), let i = at[k] else { return }
            for (c, q) in f.cols.enumerated() {
                if q.fn == .count { count[c][i] += 1; continue }
                guard let v = d.cell(r, q.area.c0)?.v.number else { continue }
                most[c][i] = count[c][i] == 0 ? v : max(most[c][i], v); least[c][i] = count[c][i] == 0 ? v : min(least[c][i], v)
                sum[c][i] += v; count[c][i] += 1
            }
        }
        var e: [String: [(v: Value, s: Int)]] = ["#c": l.map { (v: $0, s: d.style(f.cats.r0, f.cats.c0)) }], out: [ChartSpec.Series] = []
        for (c, q) in f.cols.enumerated() {
            let st = q.fn == .count ? 0 : d.style(q.area.r0, q.area.c0)
            e["#\(c)"] = l.indices.map { i in
                let v: Double
                switch q.fn { case .sum: v = sum[c][i]; case .mean: v = count[c][i] > 0 ? sum[c][i] / count[c][i] : 0; case .count: v = count[c][i]; case .most: v = most[c][i]; case .least: v = least[c][i] }
                return (v: .num(v), s: st)
            }
            out.append(ChartSpec.Series(name: nil, text: q.name, cats: "#c", vals: "#\(c)"))
        }
        return (out, e)
    }
    /// Разные подписи в порядке появления
    func kinds(_ s: Sheet, _ a: Area) -> [Value] {
        var seen = Set<String>(), l: [Value] = []
        s.d.each(a) { _, x in
            if let k = Book.kindKey(x.v), seen.insert(k).inserted { l.append(x.v) }
        }
        return Array(l.prefix(2000))
    }
    /// Заполняет скрытый лист и считает его. Возвращает число строк
    @discardableResult func write(_ f: Fold, _ s: Sheet) -> Int {
        let o = Pos(0, 0), code = NumFmt.of(styles.look(f.home.d.style(f.cats.r0, f.cats.c0)).code).isDate ? f.home.d.style(f.cats.r0, f.cats.c0) : 0
        func fixed(_ a: Area) -> Tok { .area(f.home.name, Ref.make(a.start, true, true, o), Ref.make(Pos(a.r1, a.c1), true, true, o), 0) }
        func fill(_ l: [Value]) {
            s.d.rows = []
            s.d.reach(l.count)
            s.d.set(0, 0, Cell(0, 0, .str(f.title)))
            if f.sort != .none { s.d.set(0, 40, Cell(40, 0, .str(f.sort.rawValue))) }
            for (c, x) in f.cols.enumerated() {
                s.d.set(0, c + 1, Cell(c + 1, 0, .str(x.name)))
                let st = x.fn == .count ? 0 : f.home.d.style(x.area.r0, x.area.c0)
                for r in l.indices {
                    let p = Pos(r + 1, c + 1), key = Tok.ref(nil, Ref.make(Pos(r + 1, 0), false, true, p))
                    var t: [Tok] = [.fn(x.fn.rawValue), .open]
                    switch x.fn {
                    case .sum, .mean: t += [fixed(f.cats), .sep, key, .sep, fixed(x.area)]
                    case .count: t += [fixed(f.cats), .sep, key]
                    case .most, .least: t += [fixed(x.area), .sep, fixed(f.cats), .sep, key]
                    }
                    let g = Formula.of(t + [.close])
                    s.d.set(p.r, p.c, Cell(p.c, st, .empty, g))
                    engine.learn(s, p.r, p.c, g)
                }
            }
            for r in l.indices { s.d.set(r + 1, 0, Cell(0, code, l[r])) }
            s.d.touch()
            engine.run([(s, Area(0, 0, max(1, l.count), f.cols.count))])
        }
        var l = kinds(f.home, f.cats)
        if f.sort == .name { l.sort { Calc.order($0, $1) < 0 } }
        fill(l)
        if f.sort == .up || f.sort == .down {
            let v = l.indices.map { s.d.cell($0 + 1, 1)?.v.number ?? 0 }
            let o = l.indices.sorted { v[$0] == v[$1] ? $0 < $1 : (f.sort == .down ? v[$0] > v[$1] : v[$0] < v[$1]) }
            if o != Array(l.indices) { fill(o.map { l[$0] }) }
        }
        return l.count
    }
    func newFold(_ f: Fold) -> (sheet: Sheet, rows: Int) {
        var n = 1
        while sheet(T("Данные диаграммы") + " " + String(n)) != nil { n += 1 }
        let s = addSheet(T("Данные диаграммы") + " " + String(n), sheets.count)
        s.hidden = true
        return (s, write(f, s))
    }
    /// Диаграммы, построенные по листу
    private func users(_ s: Sheet) -> [(Sheet, Int)] {
        let key = ChartSpec.address(s, Area(Pos(0, 0))).components(separatedBy: "!")[0] + "!"
        var l: [(Sheet, Int)] = []
        for h in sheets { for i in h.d.arts.indices { var hit = false; h.d.arts[i].tree?.walk { if $0.local == "f", $0.innerText.hasPrefix(key) { hit = true } }; if hit { l.append((h, i)) } } }
        return l
    }
    /// Скрытые листы, на которые больше не смотрит ни одна диаграмма, уходят
    func sweepFolds() {
        let gone = sheets.filter { Book.isFold($0) && users($0).isEmpty }
        if gone.isEmpty { return }
        sheets.removeAll { x in gone.contains { $0 === x } }
        reindex(); engine.forget()
    }
    /// После правки исходных данных: новые подписи появляются в диаграмме, пропавшие уходят
    func freshFolds(_ touched: [(Sheet, Area)]?) {
        for s in sheets where Book.isFold(s) {
            guard let f = fold(s) else { continue }
            if let l = touched, !l.contains(where: { t in t.0 === f.home && (t.1.meets(f.cats) || f.cols.contains { $0.area.meets(t.1) }) }) { continue }
            let was = s.d.rows.count - 1, now = kinds(f.home, f.cats)
            var same = was == now.count && f.sort != .up && f.sort != .down
            if same { let old = (0..<was).map { s.d.cell($0 + 1, 0)?.v ?? .empty }; same = now.allSatisfy { v in old.contains { $0.same(v) } } }
            if same { continue }
            let n = write(f, s)
            if n == was || n == 0 { continue }
            for (h, i) in users(s) {
                guard let t = h.d.arts[i].tree?.copy() else { continue }
                t.walk { x in
                    guard x.local == "f", let g = try? Formula.read(x.innerText, Pos(0, 0), loc: false), let q = engine.sources(g, h, Pos(0, 0)).first, q.sheet === s, q.area.r0 == 1 else { return }
                    x.kids = [.textNode(ChartSpec.address(s, Area(1, q.area.c0, n, q.area.c1)))]
                }
                h.d.arts[i].tree = t; h.d.touchArts()
            }
        }
    }
}

extension Editor {
    /// Выделенное, готовое для диаграммы: столбцы и строки
    private func grab(_ s: Sheet, _ l: [Area]) -> (cols: [Int], r0: Int, r1: Int) {
        guard let f = l.first else { return ([], 0, 0) }
        let u = l.dropFirst().reduce(f) { $0.union($1) }
        // Столбцы, выделенные по отдельности на тех же строках, берутся без пропущенных между ними
        if l.allSatisfy({ $0.r0 == f.r0 && $0.r1 == f.r1 }) { return (Array(Set(l.flatMap { Array($0.c0...$0.c1) })).sorted(), f.r0, f.r1) }
        return (Array(u.c0...u.c1), u.r0, u.r1)
    }
    /// Ряды диаграммы из ячеек. Вызывается внутри правки: для повторяющихся подписей заводит скрытый лист
    func chartRows(_ s: Sheet, _ l: [Area], across: Bool?, kind: ChartKind, group: Bool, was: Fold? = nil) -> [ChartSpec.Series] {
        switch chartPlan(s, l, across: across, kind: kind, group: group, was: was) {
        case .ready(let l): return l
        case .fold(let f): let h = book.newFold(f); return rows(h.sheet, f, h.rows)
        }
    }
    enum ChartPlan { case ready([ChartSpec.Series]), fold(Fold) }
    /// Как лягут данные, без единой правки в книге
    func chartPlan(_ s: Sheet, _ l: [Area], across: Bool?, kind: ChartKind, group: Bool, was: Fold? = nil) -> ChartPlan {
        if kind.tree { let g = grab(s, l); return .ready(treeRows(s, g.cols, g.r0, g.r1)) }
        if l.count == 1, across != false {
            let q = ChartSpec.rows(s, book, l[0], across: across, kind: kind)
            if q.across { return .ready(q.list) }
        }
        let g = grab(s, l), d = s.d
        guard !g.cols.isEmpty else { return .ready([]) }
        func text(_ r: Int, _ c: Int) -> Bool { d.cell(r, c)?.v.string.map { !$0.isEmpty } ?? false }
        func filled(_ r: Int) -> [Int] { g.cols.filter { !(d.cell(r, $0)?.v.isEmpty ?? true) } }
        /// Столбец: сколько чисел, слов и дат ниже первой строки
        func tally(_ c: Int) -> (num: Int, word: Int, date: Bool, year: Bool) {
            var n = 0, w = 0, dt = 0, y = 0
            d.each(Area(g.r1 > g.r0 ? g.r0 + 1 : g.r0, c, g.r1, c)) { _, x in
                if let v = x.v.number { n += 1; if NumFmt.of(book.styles.look(Int(x.s)).code).isDate { dt += 1 }; if v == v.rounded(), v > 1900, v < 2100 { y += 1 } } else if x.v.string != nil { w += 1 }
            }
            return (n, w, n > 0 && dt * 2 > n, n > 1 && y == n && w == 0)
        }
        let sums = g.cols.map { tally($0) }
        var cat: Int?
        for (i, t) in sums.enumerated() where t.word > t.num || t.date { cat = i; break }
        if cat == nil, g.cols.count > 1, sums[0].year || kind.xy { cat = 0 }
        var vals = g.cols.indices.filter { i in i != cat && sums[i].num > 0 && (kind.xy || !sums[i].date) }
        // Заголовки: первая строка выделенного или строка над ним
        let top = g.r1 > g.r0 && !filled(g.r0).isEmpty && filled(g.r0).allSatisfy { text(g.r0, $0) } && (vals.isEmpty || vals.contains { text(g.r0, g.cols[$0]) })
        let body = top ? g.r0 + 1 : g.r0
        let head: Int? = top ? g.r0 : (g.r0 > 0 && g.cols.contains { text(g.r0 - 1, $0) } && !filled(g.r0 - 1).contains { !text(g.r0 - 1, $0) } ? g.r0 - 1 : nil)
        func name(_ c: Int) -> String { head.flatMap { d.cell($0, c)?.v.string } ?? "" }
        if kind.single, !vals.isEmpty { vals = [vals[vals.count - 1]] }
        let area = cat.map { Area(body, g.cols[$0], g.r1, g.cols[$0]) }
        if let a = area, group || vals.isEmpty, !kind.xy {
            var n = 0
            d.each(a) { _, x in if !x.v.isEmpty { n += 1 } }
            if vals.isEmpty || book.kinds(s, a).count < n {
                var f = Fold(home: s, title: name(a.c0), cats: a, cols: [], sort: was?.sort ?? .none)
                if vals.isEmpty { f.cols = [Fold.Col(name: T("Количество"), area: a, fn: .count)] } else {
                    f.cols = vals.map { i in
                        let c = g.cols[i], q = Area(body, c, g.r1, c), w = name(c).isEmpty ? A1.col(c) : name(c)
                        return was?.cols.first { $0.area == q } ?? Fold.Col(name: w, area: q, fn: FoldFn.usual(w))
                    }
                }
                return .fold(f)
            }
        }
        return .ready(vals.prefix(60).map { i in
            let c = g.cols[i]
            return ChartSpec.Series(name: head.map { ChartSpec.address(s, Area(Pos($0, c))) }, cats: area.map { ChartSpec.address(s, $0) }, vals: ChartSpec.address(s, Area(body, c, g.r1, c)))
        })
    }
    private func rows(_ h: Sheet, _ f: Fold, _ n: Int) -> [ChartSpec.Series] {
        f.cols.indices.map { i in ChartSpec.Series(name: ChartSpec.address(h, Area(Pos(0, i + 1))), cats: ChartSpec.address(h, Area(1, 0, max(1, n), 0)), vals: ChartSpec.address(h, Area(1, i + 1, max(1, n), i + 1))) }
    }

    /// Скрытый лист выделенной диаграммы
    var chartFold: (sheet: Sheet, fold: Fold)? {
        guard let v = chartSpec?.spec.list.first?.vals, let g = try? Formula.read(v, Pos(0, 0), loc: false), let s = book.engine.sources(g, sheet, Pos(0, 0)).first?.sheet, let f = book.fold(s) else { return nil }
        return (s, f)
    }
    /// Меняет, как складываются одинаковые: действие, порядок
    func setFold(_ name: String, _ change: (inout Fold) -> Void) {
        guard let q = chartFold else { return }
        var f = q.fold
        change(&f)
        edit(name) { book.write(f, q.sheet); sheet.d.touchArts() }
    }
    /// Исходные ячейки диаграммы — как их видит человек, а не скрытый лист
    var chartSource: (sheet: Sheet, areas: [Area], across: Bool)? {
        if let q = chartFold?.fold {
            let l = [q.cats] + q.cols.map { $0.area }, up = q.cats.r0 > 0 && q.home.d.cell(q.cats.r0 - 1, q.cats.c0)?.v.string != nil
            return (q.home, joined(l.map { Area($0.r0 - (up ? 1 : 0), $0.c0, $0.r1, $0.c1) }), false)
        }
        guard let x = chartSpec?.spec, let f = x.list.first else { return nil }
        func at(_ t: String?) -> (sheet: Sheet, area: Area)? { t.flatMap { try? Formula.read($0, Pos(0, 0), loc: false) }.flatMap { book.engine.sources($0, sheet, Pos(0, 0)).first } }
        guard let v = at(f.vals) else { return nil }
        let across = v.area.wide > 1 && v.area.high == 1
        var l: [Area] = []
        for s in x.list { for t in [s.name, s.cats, Optional(s.vals), s.sizes] { if let q = at(t) { guard q.sheet === v.sheet else { return nil }; l.append(q.area) } } }
        let u = l.dropFirst().reduce(l[0]) { $0.union($1) }
        if across { return (v.sheet, [u], true) }
        return (v.sheet, joined(l.map { Area(u.r0, $0.c0, u.r1, $0.c1) }), false)
    }
    /// Соседние столбцы — одной областью
    private func joined(_ l: [Area]) -> [Area] {
        var out: [Area] = []
        for a in l.sorted(by: { $0.c0 < $1.c0 }) { if let p = out.last, a.c0 <= p.c1 + 1 { out[out.count - 1] = p.union(a) } else { out.append(a) } }
        return out
    }
    func setChartSource(_ home: Sheet, _ l: [Area], across: Bool?, group: Bool) {
        guard let x = chartSpec, x.simple, let k = sheet.d.arts.firstIndex(where: { $0.id == artID }), let t = sheet.d.arts[k].tree else { return }
        let s = sheet, old = chartFold?.fold
        edit("Данные диаграммы") {
            var spec = x.spec
            let k0 = x.spec.kind
            spec.list = ChartSpec.fitted(chartRows(home, l, across: across, kind: k0, group: group && k0.folds, was: old), k0, ChartFeed(book: book, sheet: s)) ?? []
            guard !spec.list.isEmpty else { note = T("В выделенном нет чисел"); NSSound.beep(); return }
            let fresh = spec.build(ChartFeed(book: book, sheet: s))
            // В смешанных видах при другом числе рядов слои раскладываются заново
            if k0.ex {
                // Заголовок, фон и размер букв остаются
                let c = fresh.first("chart"), o = t.first("chart")
                c?.remove("title"); if let q = o?.first("title")?.copy() { c?.kids.insert(q, at: 0) }
                for p in ["spPr", "txPr"] { if let q = t.first(p)?.copy() { fresh.kids.append(q) } }
                if k0 == .map, let o = ChartX.series(t).first, let n = ChartX.series(fresh).first {
                    n.first("layoutPr")?.kids = o.first("layoutPr")?.kids.map { $0.copy() } ?? []
                    if let q = o.first("valueColors")?.copy() { n.insert(q, before: ["dataLabels", "dataId", "layoutPr"]) }
                }
                s.d.arts[k].tree = fresh
            } else { s.d.arts[k].tree = spec.kind.combo && spec.list.count != x.spec.list.count ? ChartSpec.kept(t, fresh) : ChartSpec.swapped(t, spec, fresh) }
            s.d.touchArts()
            book.sweepFolds()
        }
    }
}

extension ChartSpec {
    static let serOrder = ["idx", "order", "tx", "spPr", "invertIfNegative", "pictureOptions", "marker", "explosion", "dPt", "dLbls", "trendline", "errBars", "cat", "xVal", "val", "yVal", "bubbleSize", "bubble3D", "smooth", "shape", "extLst"]
    /// Новые данные в прежней диаграмме: оси, цвета и подписи остаются
    static func swapped(_ old: XNode, _ spec: ChartSpec, _ fresh: XNode) -> XNode {
        let t = old.copy(), plots = plotsOf(t), new = plotsOf(fresh).flatMap { $0.all("ser") }
        var i = 0
        for p in plots {
            for s in p.all("ser") {
                if i < new.count {
                    for k in ["tx", "cat", "val", "xVal", "yVal", "bubbleSize"] { s.set(new[i].first(k)?.copy(), k, serOrder) }
                    if isRound(p.local) { let d = new[i].all("dPt"), was = s.all("dPt"); s.remove("dPt")
                        // Цвета, выбранные руками, остаются у своих долей
                        for q in d { let k = q.first("idx")?.int("val"); s.insert((was.first { $0.first("idx")?.int("val") == k } ?? q).copy(), before: ["dLbls", "trendline", "errBars", "cat", "val", "extLst"]) } }
                } else { p.kids.removeAll { $0 === s } }
                i += 1
            }
        }
        if let p = plots.last {
            for k in i..<max(i, new.count) { p.insert(new[k].copy(), before: ["dLbls", "gapWidth", "gapDepth", "bubbleScale", "showNegBubbles", "bandFmts", "overlap", "serLines", "dropLines", "hiLowLines", "upDownBars", "marker", "smooth", "firstSliceAng", "holeSize", "axId", "extLst"]) }
        }
        if plots.count > 1 { t.at("chart/plotArea")?.kids.removeAll { $0.local.hasSuffix("Chart") && $0.first("ser") == nil } }
        return t
    }
}
