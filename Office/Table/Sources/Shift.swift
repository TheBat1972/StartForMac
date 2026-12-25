// Вставка и удаление строк, столбцов и ячеек, перенос области. Ссылки во всех формулах книги едут следом.
import AppKit

/// Куда переезжает номер строки или столбца
struct Slide {
    let rows: Bool, at: Int, n: Int                    // n > 0 — вставка перед at, n < 0 — удаление −n штук начиная с at
    func one(_ i: Int) -> Int? {
        if n > 0 { let k = i >= at ? i + n : i; return k < (rows ? maxRow : maxCol) ? k : nil }
        return i < at ? i : (i < at - n ? nil : i + n)
    }
    func area(_ a: Area) -> Area? {
        if rows ? a.wholeCols : a.wholeRows { return a }
        var x = rows ? a.r0 : a.c0, y = rows ? a.r1 : a.c1
        if n > 0 { if x >= at { x += n }; if y >= at { y += n } } else {
            let end = at - n - 1
            if x >= at, y <= end { return nil }
            x = x < at ? x : (x > end ? x + n : at)
            y = y < at ? y : (y > end ? y + n : at - 1)
        }
        guard x < (rows ? maxRow : maxCol) else { return nil }
        y = min(y, (rows ? maxRow : maxCol) - 1)
        return rows ? Area(x, a.c0, y, a.c1) : Area(a.r0, x, a.r1, y)
    }
}

extension Formula {
    /// Та же формула, когда ячейки переехали. map получает лист ссылки (nil — свой) и область
    func moved(_ from: Pos, _ to: Pos, _ map: (String?, Area) -> (String?, Area)?) -> Formula {
        let l = toks.map { t -> Tok in
            switch t {
            case .ref(let s, let r):
                let p = r.at(from)
                guard p.r >= 0, p.c >= 0, let q = map(s, Area(p)) else { return .err(.ref) }
                return .ref(q.0, Ref.make(q.1.start, r.ra, r.ca, to))
            case .area(let s, let a, let b, let k):
                let p = a.at(from), q = b.at(from)
                guard min(p.r, q.r) >= 0, min(p.c, q.c) >= 0, let x = map(s, Area(p, q)) else { return .err(.ref) }
                return .area(x.0, Ref.make(Pos(x.1.r0, x.1.c0), a.ra, a.ca, to), Ref.make(Pos(x.1.r1, x.1.c1), b.ra, b.ca, to), k)
            default: return t
            }
        }
        if let a = area { let f = Formula(l, area: a.moved(to.r - from.r, to.c - from.c)); f.cm = cm; f.extra = extra; return f }
        if !extra.isEmpty { return self }
        return Formula.of(l)
    }
}

extension Editor {
    /// Вставка (n > 0) или удаление строк либо столбцов целиком
    func slide(_ k: Slide, _ name: String) {
        let s = sheet
        if k.n > 0, let u = s.d.used, (k.rows ? u.r1 : u.c1) + k.n >= (k.rows ? maxRow : maxCol), (k.rows ? u.r1 : u.c1) >= k.at { note = T("Данные не помещаются на лист"); NSSound.beep(); return }
        if k.n < 0, let t = s.d.tables.first(where: { k.rows && $0.head && $0.area.r0 >= k.at && $0.area.r0 < k.at - k.n && $0.area.r1 >= k.at - k.n }) { note = Tf("Заголовок таблицы «%@» отдельно не удаляется", t.name); NSSound.beep(); return }
        if s.d.pivots.contains(where: { p in guard let a = k.area(p.area) else { return false }; return a.high != p.area.high || a.wide != p.area.wide }) { note = T("Внутри сводной строки и столбцы не вставляются и не удаляются"); NSSound.beep(); return }
        if !allowed((k.n > 0 ? "insert" : "delete") + (k.rows ? "Rows" : "Columns")) { refuse(); return }
        let me = s.name.lowercased()
        edit(name, all: true) {
            // Сначала сами ячейки, потом ссылки на них
            var old: [ObjectIdentifier: Bool] = [:]
            func mine(_ f: Formula, _ own: Bool) -> Bool {
                let i = ObjectIdentifier(f)
                if !own, let q = old[i] { return q }
                let q = f.toks.contains { switch $0 { case .ref(let x, _), .area(let x, _, _, _): return x == nil ? own : x!.lowercased() == me; default: return false } }
                if !own { old[i] = q }
                return q
            }
            for x in book.sheets where x !== s {
                var hit = false
                for r in x.d.rows.indices { for i in x.d.rows[r].cells.indices {
                    guard let f = x.d.rows[r].cells[i].f, mine(f, false) else { continue }
                    let p = Pos(r, Int(x.d.rows[r].cells[i].c))
                    x.d.rows[r].cells[i].f = f.moved(p, p) { n, a in n?.lowercased() == me ? k.area(a).map { (n, $0) } : (n, a) }
                    hit = true
                } }
                if hit { x.d.touch() }
            }
            func fixed(_ x: Cell, _ r: Int, _ c: Int, _ to: Pos) -> Cell {
                var y = x
                y.c = Int32(to.c)
                if let f = x.f { y.f = f.moved(Pos(r, c), to) { n, a in n == nil || n!.lowercased() == me ? k.area(a).map { (n, $0) } : (n, a) } }
                return y
            }
            var rows = ContiguousArray<Row>()
            rows.reserveCapacity(s.d.rows.count + max(0, k.rows ? k.n : 0))
            for r in s.d.rows.indices {
                if k.rows, k.n > 0, r == k.at { rows.append(contentsOf: fresh(s, k)) }
                var row = s.d.rows[r]
                if k.rows {
                    guard let t = k.one(r) else { continue }
                    if row.cells.contains(where: { $0.f != nil }) { for i in row.cells.indices where row.cells[i].f != nil { let c = Int(row.cells[i].c); row.cells[i] = fixed(row.cells[i], r, c, Pos(t, c)) } }
                } else {
                    var l = ContiguousArray<Cell>()
                    for x in row.cells { let c = Int(x.c); if let t = k.one(c) { l.append(t == c && x.f == nil ? x : fixed(x, r, c, Pos(r, t))) } }
                    if k.n > 0, k.at > 0 {
                        // Новый столбец выглядит как соседний слева
                        let q = s.d.rows[r].find(k.at - 1)
                        if q.hit, s.d.rows[r].cells[q.i].s != 0 { let st = Int(s.d.rows[r].cells[q.i].s); let at = l.firstIndex { Int($0.c) >= k.at } ?? l.count; l.insert(contentsOf: (0..<k.n).map { Cell(k.at + $0, st) }, at: at) }
                    }
                    row.cells = l
                }
                rows.append(row)
            }
            s.d.rows = rows
            if !k.rows {
                var l: [ColInfo] = []
                for c in s.d.cols {
                    guard let a = Slide(rows: false, at: k.at, n: k.n).area(Area(0, c.a, 5, c.b)) else { continue }
                    var x = c; x.a = a.c0; x.b = a.c1; l.append(x)
                }
                s.d.cols = l
                if k.n > 0, k.at > 0, let w = s.d.col(k.at - 1), s.d.col(k.at) == nil { s.d.columns(k.at, k.at + k.n - 1) { $0.w = w.w; $0.s = w.s } }
            }
            around(s, k)
            chartFormulas { f in f.moved(Pos(0, 0), Pos(0, 0)) { n, a in n?.lowercased() == me ? k.area(a).map { (n, $0) } : (n, a) } }
            for i in book.names.indices { if let f = book.names[i].f, mine(f, false) { book.names[i].f = f.moved(Pos(0, 0), Pos(0, 0)) { n, a in n?.lowercased() == me ? k.area(a).map { (n, $0) } : (n, a) } } }
            s.d.touch()
        }
        grid?.moved()
    }
    private func fresh(_ s: Sheet, _ k: Slide) -> [Row] {
        guard k.at > 0, k.at - 1 < s.d.rows.count else { return Array(repeating: Row(), count: k.n) }
        // Новая строка выглядит как соседняя сверху
        let up = s.d.rows[k.at - 1]
        var r = Row()
        r.cells = ContiguousArray(up.cells.filter { $0.s != 0 }.map { Cell(Int($0.c), Int($0.s)) })
        if let i = up.info { let x = RowInfo(); x.s = i.s; x.h = i.custom ? i.h : nil; x.custom = i.custom; if k.at < s.d.rows.count, i.level > 0, (s.d.rows[k.at].info?.level ?? 0) > 0 { x.extra = [(k: "outlineLevel", v: String(min(i.level, s.d.rows[k.at].info?.level ?? 0)))] }; if !x.plain { r.info = x } }
        return Array(repeating: r, count: k.n)
    }
    /// Всё, что привязано к ячейкам: объединения, фильтры, таблицы, ссылки, условное форматирование, проверки
    private func around(_ s: Sheet, _ k: Slide) {
        s.d.merges = s.d.merges.compactMap { k.area($0) }.filter { !$0.one }
        if !s.d.remarks.isEmpty {
            s.d.remarks = s.d.remarks.compactMap { r in
                guard let i = k.one(k.rows ? r.at.r : r.at.c) else { return nil }
                var q = r
                q.at = k.rows ? Pos(i, r.at.c) : Pos(r.at.r, i)
                q.replies = r.replies.map { var x = $0; x.at = q.at; return x }
                return q
            }
            s.d.touchRemarks()
        }
        s.d.pivots = s.d.pivots.compactMap { p in guard let a = k.area(p.area) else { return nil }; if a == p.area { return p }; var q = p; q.area = a; q.touch(); return q }
        func filter(_ f: Filter?) -> Filter? {
            guard var x = f, let a = k.area(x.area) else { return nil }
            if !k.rows { var r: [Int: Filter.Rule] = [:]; for (i, v) in x.rules { if let c = k.one(x.area.c0 + i) { r[c - a.c0] = v } }; x.rules = r }
            x.area = a
            return x
        }
        s.d.filter = filter(s.d.filter)
        var tables: [TableArea] = []
        for t in s.d.tables {
            guard let a = k.area(t.area) else { s.d.tableFilters[t.part] = nil; continue }
            var x = t
            x.area = a
            if !k.rows, a.wide != t.area.wide { tables.append(t); continue }          // столбцы внутри таблицы: см. проверку в меню
            tables.append(x)
        }
        s.d.tables = tables
        for (p, f) in s.d.tableFilters { s.d.tableFilters[p] = filter(f) }
        var l: [Area: XNode] = [:]
        for (a, n) in s.d.links { if let b = k.area(a) { l[b] = n } }
        s.d.links = l
        let n = s.d.shell.copy()
        func ranges(_ x: XNode, _ key: String) -> Bool {
            guard let v = x[key] else { return true }
            let q = v.split(separator: " ").compactMap { Area(String($0)) }.compactMap { k.area($0) }
            x[key] = q.map { $0.text }.joined(separator: " ")
            return !q.isEmpty
        }
        func text(_ x: XNode, _ home: Pos) {
            guard let f = try? Lexer.read(x.innerText, home, loc: false) else { return }
            let to = Pos(k.rows ? k.one(home.r) ?? home.r : home.r, k.rows ? home.c : k.one(home.c) ?? home.c)
            x.kids = [.textNode(Formula.of(f).moved(home, to) { s, a in s == nil ? k.area(a).map { (s, $0) } : (s, a) }.text(to, .file))]
        }
        for c in n.all("conditionalFormatting") + (n.first("dataValidations")?.elements ?? []) {
            let home = (c["sqref"] ?? "").split(separator: " ").first.flatMap { Area(String($0)) }?.start ?? Pos(0, 0)
            c.walk { if ["formula", "formula1", "formula2"].contains($0.local) { text($0, home) } }
        }
        n.kids.removeAll { $0.local == "conditionalFormatting" && !ranges($0, "sqref") }
        if let v = n.first("dataValidations") { v.kids.removeAll { !ranges($0, "sqref") }; v["count"] = String(v.elements.count); if v.elements.isEmpty { n.remove("dataValidations") } }
        // Условное форматирование новых версий Excel записано отдельно, области и формулы — текстом
        for c in CondSet.more(n) {
            guard let q = c.first("sqref") else { continue }
            let home = q.innerText.split(separator: " ").first.flatMap { Area(String($0)) }?.start ?? Pos(0, 0)
            c.walk { if $0.local == "f" { text($0, home) } }
            q.kids = [.textNode(q.innerText.split(separator: " ").compactMap { Area(String($0)) }.compactMap { k.area($0) }.map { $0.text }.joined(separator: " "))]
        }
        // Маленькие графики едут вместе со своими ячейками; данные у них записаны с именем листа, их правит chartFormulas
        for g in Sparks.groups(n) { g.first("sparklines")?.kids.removeAll { x in
            guard let q = Sparks.place(x), let to = k.area(q) else { return true }
            x.first("sqref")?.kids = [.textNode(to.start.text)]
            return false
        } }
        n.first("ignoredErrors")?.kids.removeAll { !ranges($0, "sqref") }
        if let e = n.first("ignoredErrors"), e.elements.isEmpty { n.remove("ignoredErrors") }
        if let o = n.first("sortState"), !ranges(o, "ref") { n.remove("sortState") }
        s.d.shell = n
        if !s.d.arts.isEmpty { s.d.slideArts(k); s.d.touchArts() }
        if k.rows, s.d.freeze.r > 0, k.at < s.d.freeze.r { s.d.freeze.r = max(0, s.d.freeze.r + k.n) }
        if !k.rows, s.d.freeze.c > 0, k.at < s.d.freeze.c { s.d.freeze.c = max(0, s.d.freeze.c + k.n) }
    }
    func insertRows() { let a = area; slide(Slide(rows: true, at: a.r0, n: a.wholeCols ? 1 : a.high), "Вставить строки") }
    func insertCols() {
        let a = area
        if let t = sheet.d.tables.first(where: { $0.area.c0 < a.c0 && $0.area.c1 >= a.c0 }) { note = Tf("Столбцы внутри «умной» таблицы «%@» пока не добавляются", t.name); NSSound.beep(); return }
        slide(Slide(rows: false, at: a.c0, n: a.wholeRows ? 1 : a.wide), "Вставить столбцы")
    }
    func deleteRows() { let a = area; guard !a.wholeCols else { NSSound.beep(); return }; slide(Slide(rows: true, at: a.r0, n: -a.high), "Удалить строки"); go(Pos(a.r0, active.c)) }
    func deleteCols() {
        let a = area
        guard !a.wholeRows else { NSSound.beep(); return }
        if let t = sheet.d.tables.first(where: { $0.area.c0 <= a.c1 && $0.area.c1 >= a.c0 && !(a.c0 <= $0.area.c0 && a.c1 >= $0.area.c1) }) { note = Tf("Столбцы внутри «умной» таблицы «%@» пока не удаляются", t.name); NSSound.beep(); return }
        slide(Slide(rows: false, at: a.c0, n: -a.wide), "Удалить столбцы"); go(Pos(active.r, a.c0))
    }
}
