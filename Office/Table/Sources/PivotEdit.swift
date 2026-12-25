// Действия со сводной: вставка, изменение, обновление, подробности.
import AppKit

extension Editor {
    /// Сводная под курсором
    var pivot: Pivot? { chartPivot?.pivot ?? pivotAt(sheet, active) }
    private var pivotHome: Sheet { chartPivot?.sheet ?? sheet }
    func pivotAt(_ s: Sheet, _ p: Pos) -> Pivot? { s.d.pivots.first { $0.area.has(p.r, p.c) } }
    /// Мешает ли правке сводная: менять можно её целиком, а не отдельные ячейки
    func locked(_ s: Sheet, _ l: [Area]) -> Bool {
        if guarded(s, l) { return true }
        guard s.d.pivots.contains(where: { p in l.contains { $0.meets(p.area) } }) else { return false }
        note = T("Ячейки сводной считаются сами: меняйте исходные данные или поля справа"); NSSound.beep()
        return true
    }

    /// chart — сразу поставить рядом диаграмму этого вида
    func insertPivot(chart: ChartKind? = nil) {
        let s = sheet
        if let p = pivotAt(s, active) { note = Tf("Это уже сводная «%@»: её поля справа", p.name); return }
        var a = area.one || s.d.merge(active.r, active.c) == area ? block(active) : area, name = ""
        if let t = s.d.table(active.r, active.c) { a = t.area; name = t.name } else {
            if let u = s.d.used { a = a.cut(u) ?? a }
            // Строка «Итого» в данные не входит
            if a.high > 2, Book.totals(s, Area(a.r1, a.c0, a.r1, a.c1)) { a.r1 -= 1 }
            // Название над таблицей — тоже: заголовки там, где заполнено больше одного столбца
            while a.high > 2, a.wide > 1 { var n = 0; s.d.each(Area(a.r0, a.c0, a.r0, a.c1)) { _, x in if !x.v.isEmpty { n += 1 } }; if n > 1 { break }; a.r0 += 1 }
        }
        guard a.high > 1 else { note = T("Встаньте в таблицу с заголовками: из неё получится сводная"); NSSound.beep(); return }
        for c in a.c0...a.c1 where s.d.cell(a.r0, c)?.v.isEmpty ?? true { note = Tf("У столбца %@ нет заголовка: впишите его в первую строку данных", A1.col(c)); NSSound.beep(); return }
        var p = Pivot(), n = 1
        while book.sheets.contains(where: { $0.d.pivots.contains { $0.name == T("Сводная") + String(n) } }) || book.sheet(T("Сводная") + (n == 1 ? "" : " " + String(n))) != nil { n += 1 }
        p.name = T("Сводная") + String(n); p.source = name.isEmpty ? ChartSpec.address(s, a) : name
        guess(&p)
        if chart != nil { p.subtotals = false }
        var made: Art?
        let title = T("Сводная") + (n == 1 ? "" : " " + String(n)), i = at + 1, id = p.id
        var bad = ""
        edit("Сводная таблица", all: true) {
            let h = book.addSheet(title, i)
            h.d.pivots = [p]
            do {
                try book.place(book.pivot(p), h, id)
                if let k = chart, let q = h.d.pivots.first {
                    let c = min(maxCol - 12, q.area.c1 + 2)
                    made = book.pivotChart(h, h, q, k, fileName, Peg(r: 1, c: c, dy: 0, dx: 0), Peg(r: 20, c: c + 9, dy: 0, dx: 0))
                }
            } catch { bad = (error as? FileError)?.text ?? "" }
        }
        if !bad.isEmpty { stepBack(); note = bad; NSSound.beep(); return }
        tick += 1
        open(i)
        select([Area(Pos(0, 0))], Pos(0, 0))
        if let a = made { Habit.set("chart.fields", true); Habit.set("chart.pane", true); pickArt(a.id) }
        note = T("Поля сводной — справа. Перетащите их или отметьте галочкой")
    }
    /// Первая прикидка: слова с повторами — в строки, последнее число — в значения
    private func guess(_ p: inout Pivot) {
        guard let src = try? book.pivotSource(p) else { return }
        var best: (i: Int, n: Int)?, num: Int?
        for i in src.heads.indices {
            var words = Set<String>(), w = 0, k = 0, year = true
            for v in src.column(i).prefix(20_000) { switch v { case .text(let t): w += 1; words.insert(t.s.lowercased()); case .num(let x): k += 1; if x != x.rounded() || x < 1900 || x > 2100 { year = false }; default: break } }
            if w > k, words.count > 1, words.count * 3 <= w * 2, best == nil || words.count < best!.n { best = (i, words.count) }
            if k > w, !year, !NumFmt.of(src.code(i, book.styles)).isDate { num = i }
        }
        if let b = best { p.rows = [PivotAxis(src.heads[b.i])] }
        if let v = num { p.values = [PivotValue(src.heads[v], PivotFn.usual(src.heads[v]))] } else if let b = best { p.values = [PivotValue(src.heads[b.i], .count)] }
    }

    /// Правка сводной под курсором. Если не выходит — всё остаётся как было
    @discardableResult func changePivot(_ name: String, _ f: (inout Pivot) -> Void) -> Bool {
        guard let old = pivot else { return false }
        return change(pivotHome, old, name, f)
    }
    func slicePivot(_ s: Sheet, _ p: Pivot, _ f: (inout Pivot) -> Void) { change(s, p, "Срез", f) }
    @discardableResult private func change(_ s: Sheet, _ old: Pivot, _ name: String, _ f: (inout Pivot) -> Void) -> Bool {
        guard !old.odd else { return false }
        var p = old
        f(&p)
        do {
            let o = try book.pivot(p), to = Area(old.area.r0, old.area.c0, max(old.area.r1, old.area.r0 + o.high - 1), max(old.area.c1, old.area.c0 + o.wide - 1))
            try book.fits(o, s, p.id)
            edit(name, [(s, to)]) {
                guard let i = s.d.pivots.firstIndex(where: { $0.id == p.id }) else { return }
                s.d.pivots[i] = p
                try? book.place(o, s, p.id)
            }
        } catch { note = (error as? FileError)?.text ?? error.localizedDescription; NSSound.beep(); return false }
        // Курсор остаётся внутри сводной, иначе панель закрылась бы
        if artID == nil, s === sheet, let q = s.d.pivots.first(where: { $0.id == p.id }), !q.area.has(active.r, active.c) { let c = Pos(min(active.r, q.area.r1), min(active.c, q.area.c1)); select([Area(c)], c) }
        return true
    }
    func refreshPivots() {
        let l = book.sheets.flatMap { s in s.d.pivots.filter { !$0.odd && !$0.foreign }.map { (s, $0) } }
        if l.isEmpty { note = T("В книге нет сводных, которые можно обновить"); NSSound.beep(); return }
        together("Обновить сводные") { for (s, p) in l { change(s, p, "Обновить сводные") { _ in } } }
    }
    func setPivotSource(_ t: String) {
        var q = t.trimmingCharacters(in: .whitespaces)
        if book.sheets.contains(where: { $0.d.tables.contains { $0.name.caseInsensitiveCompare(q) == .orderedSame } }) { changePivot("Данные сводной") { $0.source = q }; return }
        var home = pivot.flatMap { book.pivotArea($0)?.sheet } ?? sheet
        if let i = q.lastIndex(of: "!") {
            guard let s = book.sheet(q[..<i].trimmingCharacters(in: CharacterSet(charactersIn: "' "))) else { note = Tf("Не понятна область «%@»", t); NSSound.beep(); return }
            home = s; q = String(q[q.index(after: i)...])
        }
        guard let a = Area(q.uppercased()), a.high > 1 else { note = Tf("Не понятна область «%@»", t); NSSound.beep(); return }
        let src = ChartSpec.address(home, a)
        changePivot("Данные сводной") { p in
            p.source = src
            // Поля, которых в новых данных нет, уходят
            if let h = try? book.pivotSource(p).heads {
                p.rows.removeAll { !h.contains($0.name) }; p.cols.removeAll { !h.contains($0.name) }; p.filters.removeAll { !h.contains($0.name) }; p.quiet.removeAll { !h.contains($0.name) }
                for i in p.values.indices.reversed() where !h.contains(p.values[i].name) { p.dropValue(i) }
            }
        }
    }
    func dropPivot() {
        guard let p = pivot else { return }
        let s = pivotHome
        pickArt(nil)
        edit("Удалить сводную", [(s, p.area)]) {
            dropPivotCharts(p.id)
            for r in p.area.r0...p.area.r1 where r < s.d.rows.count { s.d.rows[r].cells.removeAll { Int($0.c) >= p.area.c0 && Int($0.c) <= p.area.c1 } }
            s.d.pivots.removeAll { $0.id == p.id }
            s.d.touch()
        }
    }
    /// Двойной щелчок по числу: записи, из которых оно сложилось, — на новом листе
    func drill(_ c: Pos) {
        guard let p = pivotAt(sheet, c), !p.odd, !p.foreign, let o = try? book.pivot(p) else { NSSound.beep(); return }
        let y = c.r - p.area.r0 - o.body - o.heads, x = c.c - p.area.c0 - o.left, m = max(1, p.values.count)
        guard y >= 0, x >= 0, o.rowLines.indices.contains(y), o.colLines.indices.contains(x / m), !p.values.isEmpty else { note = T("Дважды щёлкните по числу: откроются строки, из которых оно сложилось"); return }
        let a = o.rowLines[y].node, b = o.colLines[x / m].node, src = o.src
        let rows = (0..<src.n).filter { o.rowOf[$0] >= 0 && o.rowTree.under(o.rowOf[$0], a) && o.colTree.under(o.colOf[$0], b) }
        guard !rows.isEmpty else { NSSound.beep(); return }
        var n = 1
        while book.sheet(T("Подробно") + " " + String(n)) != nil { n += 1 }
        let i = at + 1
        edit("Подробно", all: true) {
            let h = book.addSheet(T("Подробно") + " " + String(n), i), w = src.area.wide
            h.d.reach(rows.count)
            for c in 0..<w {
                h.d.set(0, c, Cell(c, book.styles.change(0, .bold(true)), .str(src.heads[c])))
                for (k, r) in rows.enumerated() { if let q = src.sheet.d.cell(src.area.r0 + 1 + r, src.area.c0 + c), !q.v.isEmpty { h.d.set(k + 1, c, Cell(c, Int(q.s), q.v)) } }
                let width = src.sheet.d.col(src.area.c0 + c)?.w ?? 13
                h.d.columns(c, c) { $0.w = max(9, width) }
            }
            h.d.freeze = Pos(1, 0)
            h.d.touch()
        }
        tick += 1
        open(i)
    }
}

extension PivotFn {
    static func usual(_ name: String) -> PivotFn { FoldFn.usual(name) == .mean ? .average : .sum }
}
