// Группировка строк и столбцов: уровни, «плюсики», свернуть и развернуть.
import AppKit

private func has(_ l: [(k: String, v: String)], _ k: String) -> String? { l.first { $0.k == k }?.v }
private func put(_ l: inout [(k: String, v: String)], _ k: String, _ v: String?) { l.removeAll { $0.k == k }; if let x = v { l.append((k: k, v: x)) } }

extension RowInfo {
    var level: Int { has(extra, "outlineLevel").flatMap { Int($0) } ?? 0 }
    var folded: Bool { ["1", "true"].contains(has(extra, "collapsed") ?? "") }
}
extension ColInfo {
    var level: Int { has(extra, "outlineLevel").flatMap { Int($0) } ?? 0 }
    var folded: Bool { ["1", "true"].contains(has(extra, "collapsed") ?? "") }
}

/// Группа: строки или столбцы с a по b. head — где стоит её кнопка
struct Bunch: Equatable { let rows: Bool, a: Int, b: Int, level: Int, head: Int, shut: Bool }

extension SheetData {
    /// Итоги под подробностями (или справа от них) — так у Excel по умолчанию
    func after(rows: Bool) -> Bool { shell.first("sheetPr")?.first("outlinePr")?.flag(rows ? "summaryBelow" : "summaryRight") ?? true }
    func level(_ i: Int, rows k: Bool) -> Int { k ? (i >= 0 && i < rows.count ? rows[i].info?.level ?? 0 : 0) : col(i)?.level ?? 0 }
    private func hidden(_ i: Int, rows k: Bool) -> Bool { k ? (i < rows.count && rows[i].hidden) : col(i)?.hidden ?? false }
    func folded(_ i: Int, rows k: Bool) -> Bool { k ? (i >= 0 && i < rows.count && rows[i].info?.folded == true) : col(i)?.folded ?? false }

    func folds(rows k: Bool) -> [Bunch] {
        // Уровни подряд: строка за строкой или столбец за столбцом
        let l: [Int]
        if k {
            guard rows.contains(where: { ($0.info?.level ?? 0) > 0 }) else { return [] }
            l = rows.map { $0.info?.level ?? 0 }
        } else {
            guard let last = cols.filter({ $0.level > 0 }).map({ $0.b }).max() else { return [] }
            l = (0...last).map { level($0, rows: false) }
        }
        let below = after(rows: k), most = k ? maxRow : maxCol
        var out: [Bunch] = []
        for n in 1...max(1, min(7, l.max() ?? 1)) {
            var i = 0
            while i < l.count {
                guard l[i] >= n else { i += 1; continue }
                let a = i
                while i < l.count, l[i] >= n { i += 1 }
                let b = i - 1
                out.append(Bunch(rows: k, a: a, b: b, level: n, head: below ? min(most - 1, b + 1) : a - 1, shut: (a...b).allSatisfy { hidden($0, rows: k) }))
            }
        }
        return out
    }
    mutating func setLevel(_ a: Int, _ b: Int, rows k: Bool, _ f: (Int) -> Int) {
        if k {
            reach(b)
            for r in a...b {
                let was = rows[r].info?.level ?? 0, now = min(7, max(0, f(was)))
                rows[r].info = (rows[r].info ?? RowInfo()).with { put(&$0.extra, "outlineLevel", now > 0 ? String(now) : nil); if now == 0, was > 0 { $0.hidden = false } }
            }
        } else { columns(a, b) { let was = $0.level, now = min(7, max(0, f(was))); put(&$0.extra, "outlineLevel", now > 0 ? String(now) : nil); if now == 0, was > 0 { $0.hidden = false } } }
    }
    mutating func setHidden(_ a: Int, _ b: Int, rows k: Bool, _ on: Bool) {
        guard a <= b else { return }
        if k { reach(b); for r in a...b { rows[r].info = (rows[r].info ?? RowInfo()).with { $0.hidden = on } } } else { columns(a, b) { $0.hidden = on } }
    }
    mutating func setFolded(_ i: Int, rows k: Bool, _ on: Bool) {
        guard i >= 0, i < (k ? maxRow : maxCol), folded(i, rows: k) != on else { return }
        if k { reach(i); rows[i].info = (rows[i].info ?? RowInfo()).with { put(&$0.extra, "collapsed", on ? "1" : nil) } } else { columns(i, i) { put(&$0.extra, "collapsed", on ? "1" : nil) } }
    }
    /// После правки групп: число уровней в разметке листа и пометки у кнопок, которых больше нет
    mutating func settleFolds() {
        for k in [true, false] {
            let l = folds(rows: k), heads = Set(l.map { $0.head })
            if k { for r in rows.indices where rows[r].info?.folded == true && !heads.contains(r) { setFolded(r, rows: true, false) } } else { for c in cols where c.folded { for i in c.a...c.b where !heads.contains(i) { setFolded(i, rows: false, false) } } }
        }
        let n = shell.copy(), f = n.ensure("sheetFormatPr", before: ["cols", "sheetData"])
        if f["defaultRowHeight"] == nil { f["defaultRowHeight"] = SheetWriter.num(defH) }
        for (k, name) in [(true, "outlineLevelRow"), (false, "outlineLevelCol")] { let m = folds(rows: k).map { $0.level }.max() ?? 0; f[name] = m > 0 ? String(m) : nil }
        shell = n
        touch()
    }
}

extension Editor {
    /// Выделены столбцы целиком — группируются они, иначе строки
    private var byCols: Bool { area.wholeCols && !area.wholeRows }
    private func mayFold(_ cols: Bool) -> Bool { if allowed(cols ? "formatColumns" : "formatRows") { return true }; refuse(); return false }
    func group(_ by: Int, cols k: Bool? = nil) {
        let cols = k ?? byCols, s = sheet, l = sel.filter { cols ? !$0.wholeRows : !$0.wholeCols }
        guard !l.isEmpty else { note = T(cols ? "Выделите столбцы, которые нужно сгруппировать" : "Выделите строки, которые нужно сгруппировать"); NSSound.beep(); return }
        guard mayFold(cols) else { return }
        if by < 0, !l.contains(where: { a in s.d.folds(rows: !cols).contains { $0.a <= (cols ? a.c1 : a.r1) && $0.b >= (cols ? a.c0 : a.r0) } }) { note = T("В выделенном групп нет"); NSSound.beep(); return }
        edit(by > 0 ? "Сгруппировать" : "Разгруппировать") {
            for a in l { s.d.setLevel(cols ? a.c0 : a.r0, cols ? a.c1 : a.r1, rows: !cols) { $0 + by } }
            s.d.settleFolds()
        }
        grid?.moved()
    }
    func dropFolds() {
        let s = sheet, l = s.d.folds(rows: true) + s.d.folds(rows: false)
        guard !l.isEmpty else { note = T("На этом листе групп нет"); NSSound.beep(); return }
        guard mayFold(true), mayFold(false) else { return }
        edit("Убрать все группы") { for f in l where f.level == 1 { s.d.setLevel(f.a, f.b, rows: f.rows) { _ in 0 } }; s.d.settleFolds() }
        grid?.moved()
    }
    /// Кнопка группы
    func toggle(_ f: Bunch) {
        guard mayFold(!f.rows) else { return }
        let s = sheet
        edit(f.shut ? "Развернуть" : "Свернуть") {
            if f.shut {
                // Вложенные группы, свернутые отдельно, такими и остаются
                let inner = s.d.folds(rows: f.rows).filter { $0.level > f.level && $0.a >= f.a && $0.b <= f.b && s.d.folded($0.head, rows: f.rows) }
                s.d.setHidden(f.a, f.b, rows: f.rows, false)
                for q in inner { s.d.setHidden(q.a, q.b, rows: f.rows, true) }
            } else { s.d.setHidden(f.a, f.b, rows: f.rows, true) }
            s.d.setFolded(f.head, rows: f.rows, !f.shut)
            s.d.touch()
        }
        grid?.moved()
    }
    /// Кнопки 1, 2, 3 в углу: видны уровни до n
    func showLevel(_ n: Int, rows k: Bool) {
        guard mayFold(!k) else { return }
        let s = sheet, l = s.d.folds(rows: k)
        edit("Уровень групп") {
            for f in l where f.level < n { s.d.setHidden(f.a, f.b, rows: k, false) }
            for f in l { if f.level >= n { s.d.setHidden(f.a, f.b, rows: k, true) }; s.d.setFolded(f.head, rows: k, f.level >= n) }
            s.d.touch()
        }
        grid?.moved()
    }
    func foldAll(_ on: Bool) {
        let s = sheet, r = s.d.folds(rows: true).map { $0.level }.max(), c = s.d.folds(rows: false).map { $0.level }.max()
        guard r != nil || c != nil else { note = T("На этом листе групп нет"); NSSound.beep(); return }
        together(on ? "Свернуть" : "Развернуть") {
            if let m = r { showLevel(on ? 1 : m + 1, rows: true) }
            if let m = c { showLevel(on ? 1 : m + 1, rows: false) }
        }
    }
    /// Группы по формулам: строки, которые складывает итог под ними или над ними
    func groupByFormulas() {
        let s = sheet, d = s.d
        guard mayFold(false) else { return }
        var found: [Area] = [], above = 0, below = 0
        for r in d.rows.indices { for x in d.rows[r].cells {
            guard let f = x.f else { continue }
            let c = Int(x.c)
            for q in book.engine.sources(f, s, Pos(r, c)) where q.sheet === s && q.area.c0 <= c && q.area.c1 >= c && !q.area.wholeCols {
                if q.area.r1 == r - 1 { below += 1 } else if q.area.r0 == r + 1 { above += 1 } else { continue }
                let a = Area(q.area.r0, 0, q.area.r1, 0)
                if !found.contains(a) { found.append(a) }
            }
        } }
        guard !found.isEmpty else { note = T("Не нашлось итогов, которые складывают соседние строки"); NSSound.beep(); return }
        edit("Группы по формулам") {
            for f in d.folds(rows: true) where f.level == 1 { s.d.setLevel(f.a, f.b, rows: true) { _ in 0 } }
            for a in found { s.d.setLevel(a.r0, a.r1, rows: true) { $0 + 1 } }
            let n = s.d.shell.copy(), p = n.ensure("sheetPr", before: ["dimension", "sheetViews", "sheetFormatPr", "cols", "sheetData"])
            if (p.first("outlinePr")?.flag("summaryBelow") ?? true) != (below >= above) { p.ensure("outlinePr", before: ["pageSetUpPr"])["summaryBelow"] = below >= above ? "1" : "0" }
            s.d.shell = n
            s.d.settleFolds()
        }
        note = Tf("Групп: %@. Сворачивайте их кнопками слева от номеров строк", String(s.d.folds(rows: true).count))
        grid?.moved()
    }
}
