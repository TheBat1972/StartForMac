// Открытая книга и всё, что с ней можно сделать.
import AppKit
import SwiftUI

/// Что под курсором — для ленты
struct CellState: Equatable {
    var font = "", size = "", bold = false, italic = false, under = false, strike = false, h = "general", v = "bottom", wrap = false, code = "General", turn = 0, pivot = 0, check = false
    var merged = false, filtered = false, table = false, ice = Pos(0, 0), link = false, rev = 0, mark = "", unlocked = false, spark = false
}

final class Editor: NSObject, ObservableObject {
    let book: Book
    weak var document: WDoc?
    weak var grid: GridView?
    weak var bar: FormulaBar?
    @Published private(set) var state = CellState()
    @Published var tab = "home" { didSet { if let t = tool, tab != (t.hasPrefix(InkHand.shape) ? "insert" : "draw") { tool = nil } } }
    @Published private(set) var at = 0
    @Published var chartPart: ChartPart? = nil         // выделенная часть диаграммы
    @Published var artID: Int? = nil                   // выделенная диаграмма или рисунок
    var tabBefore = "home"
    @Published var side: String?                       // что открыто справа: remarks — примечания
    @Published var showDone = false
    @Published var compared: Comparison?
    @Published var remark: String?
    @Published var writeRemark = false
    @Published var many: Set<Int> = []                 // несколько рисунков, обведённых лассо
    @Published var tool: String? { didSet { if oldValue != tool { grid?.arm() } } }        // перо, ластик или лассо в руке
    var styling: [Int: [InkTrace]] = [:], stylist: DispatchWorkItem?                       // новый вид линий, пока двигают ползунок
    @Published var tick = 0                            // листы поменялись: имена, порядок
    @Published private(set) var sums = ""
    @Published private(set) var saved: Date?
    @Published var note = ""                           // короткое сообщение внизу окна
    var painter: Int?                                  // «формат по образцу»
    var edits = 0, editedAt = Date.distantPast

    init(_ p: Pack) throws {
        book = try Book(p)
        super.init()
        let n = p.tree(p.main)?.first("bookViews")?.first("workbookView")?.int("activeTab") ?? 0
        at = book.sheets.indices.contains(n) && !book.sheets[n].hidden ? n : (book.sheets.firstIndex { !$0.hidden } ?? 0)
        for s in book.sheets {
            // Лист открывается там, где его оставили
            guard let v = s.d.shell.first("sheetViews")?.first("sheetView") else { continue }
            if let z = v.dbl("zoomScale") { s.zoom = min(4, max(0.25, z / 100)) }
            let l = v.all("selection"), pane = v.first("pane")?["activePane"]
            if let x = l.first(where: { $0["pane"] == pane }) ?? l.last, let a = x["activeCell"].flatMap({ A1.pos($0) }) {
                s.active = a
                let list = (x["sqref"] ?? "").split(separator: " ").compactMap { Area(String($0)) }
                s.sel = list.isEmpty || !list.contains { $0.has(a.r, a.c) } ? [s.d.grown(Area(a))] : list
            }
        }
        // Значения берутся из файла. Считается только то, чего в нём нет, и то, что зависит от сегодняшнего дня
        var need = false, live = false
        for s in book.sheets { for r in s.d.rows { for x in r.cells { if let f = x.f { if x.v.isEmpty { need = true }; if f.volatile { live = true } } } } }
        if need || live { book.engine.run([], missing: need) }
        refresh()
    }
    var sheet: Sheet { book.sheets[min(at, book.sheets.count - 1)] }
    var sel: [Area] { sheet.sel }
    var area: Area { sheet.sel.last ?? Area(sheet.active) }
    var active: Pos { sheet.active }

    // MARK: Правка и отмена

    private struct Memo { let sheets: [(s: Sheet, d: SheetData, name: String, hidden: Bool, sel: [Area], active: Pos)], names: [DefName], at: Int, wall: XNode? }
    private func memo() -> Memo { Memo(sheets: book.sheets.map { ($0, $0.d, $0.name, $0.hidden, $0.sel, $0.active) }, names: book.names, at: at, wall: book.wall) }

    /// Одна правка — один шаг отмены. touched — какие ячейки поменялись; all — пересчитать всю книгу
    func edit(_ name: String, _ touched: [(Sheet, Area)] = [], all: Bool = false, _ f: () -> Void) {
        let was = memo()
        if depth > 0, first == nil { first = was }
        depth += 1
        f()
        depth -= 1
        if all { book.reindex(); for s in book.sheets { book.findArrays(s) }; book.engine.forget(); book.engine.run([], all: true) } else if !touched.isEmpty { book.engine.run(touched) }
        if all || !touched.isEmpty { book.freshFolds(all ? nil : touched); if let t = book.freshPivots(all ? nil : touched) { note = t } }
        remember(was, name)
        refresh()
    }
    private func remember(_ m: Memo, _ name: String) {
        edits += 1; editedAt = Date()
        if depth == 0 { first = nil; push(m, name) }
    }
    // Своя история вместо общей системной: туда попадал и набор текста в полях, и шаги путались
    private var past: [(m: Memo, name: String)] = [], future: [(m: Memo, name: String)] = [], depth = 0, first: Memo? = nil
    private func push(_ m: Memo, _ name: String) {
        past.append((m: m, name: name))
        if past.count > 200 { past.removeFirst() }
        future = []
        document?.updateChangeCount(.changeDone)
    }
    /// Несколько правок одним шагом отмены
    func together(_ name: String, _ f: () -> Void) {
        depth += 1
        f()
        depth -= 1
        if depth == 0, let m = first { first = nil; push(m, name) }
    }
    func stepBack() {
        styleNow()
        guard let x = past.popLast() else { NSSound.beep(); return }
        future.append((m: memo(), name: x.name))
        restore(x.m)
        document?.updateChangeCount(.changeUndone)
        note = Tf("Отменено: %@", T(x.name))
    }
    func stepForward() {
        guard let x = future.popLast() else { NSSound.beep(); return }
        past.append((m: memo(), name: x.name))
        restore(x.m)
        document?.updateChangeCount(.changeRedone)
        note = Tf("Возвращено: %@", T(x.name))
    }
    private func restore(_ m: Memo) {
        book.sheets = m.sheets.map { $0.s }
        for x in m.sheets { x.s.d = x.d; x.s.name = x.name; x.s.hidden = x.hidden; x.s.sel = x.sel; x.s.active = x.active }
        book.names = m.names; book.wall = m.wall
        SheetData.count += 1                           // нарисованное по отменённому состоянию больше не годится
        book.reindex()
        for s in book.sheets { book.findArrays(s) }
        book.engine.forget()
        at = min(m.at, book.sheets.count - 1)
        edits += 1; editedAt = Date()
        if art == nil { pickArt(nil) }
        tick += 1
        refresh()
        grid?.reveal(active)
    }
    func noteSaved() {
        let t = Date()
        withAnimation(.easeOut(duration: 0.2)) { saved = t }
        DispatchQueue.main.asyncAfter(deadline: .now() + 10) { [weak self] in guard let e = self, e.saved == t else { return }; withAnimation(.easeIn(duration: 0.5)) { e.saved = nil } }
    }

    // MARK: Выделение

    func select(_ l: [Area], _ a: Pos? = nil, show: Bool = true) {
        pickArt(nil)
        let s = sheet
        s.sel = l.isEmpty ? [Area(s.active)] : l
        if let p = a { s.active = p } else if !s.sel.contains(where: { $0.has(s.active.r, s.active.c) }) { s.active = s.sel[s.sel.count - 1].start }
        refresh()
        if show { grid?.reveal(s.active) }
    }
    func go(_ p: Pos) { let q = Pos(min(max(0, p.r), maxRow - 1), min(max(0, p.c), maxCol - 1)), a = sheet.d.grown(Area(q)); select([a], a.start) }
    func open(_ i: Int) {
        guard book.sheets.indices.contains(i), i != at else { return }
        grid?.finish()
        pickArt(nil)
        at = i
        refresh()
        grid?.moved()
    }
    /// Другой лист показывается, но набираемая формула остаётся открытой
    func peek(_ i: Int) {
        guard book.sheets.indices.contains(i), i != at else { return }
        at = i
        grid?.moved()
        grid?.editor?.sync(true)
        tick += 1
    }
    /// Лента, строка формул и сетка показывают новое
    func refresh() {
        let s = sheet, p = s.active, i = s.d.style(p.r, p.c), l = book.styles.look(i)
        var n = CellState()
        n.font = l.font; n.size = String(format: "%g", l.size); n.bold = l.bold; n.italic = l.italic; n.under = l.under != nil; n.strike = l.strike
        n.h = l.h; n.v = l.v; n.wrap = l.wrap; n.code = l.code; n.turn = l.turn
        n.merged = s.d.merge(p.r, p.c) != nil
        n.table = s.d.table(p.r, p.c) != nil
        n.check = l.check
        if side == "remarks", let q = s.d.remark(p.r, p.c)?.id, q != remark { remark = q }
        n.pivot = pivotAt(s, p)?.stamp.advanced(by: 1) ?? 0
        n.filtered = filterHere != nil
        n.ice = s.d.freeze
        n.link = s.d.links.keys.contains { $0.has(p.r, p.c) }
        n.unlocked = !l.locked
        n.mark = markText(s, p)
        n.spark = sparkAt(s, p) != nil
        n.rev = s.d.rev                                // любая правка листа видна в панелях и на ленте сразу
        if n != state { state = n }
        bar?.show()
        grid?.needsDisplay = true
        count()
    }
    private var counting: DispatchWorkItem?
    /// Сумма, среднее и количество выделенного
    private func count() {
        counting?.cancel()
        let w = DispatchWorkItem { [weak self] in
            guard let e = self else { return }
            let l = e.sel
            if l.count == 1, l[0].one || e.sheet.d.merge(l[0].r0, l[0].c0) == l[0] { if !e.sums.isEmpty { e.sums = "" }; return }
            var n = 0, k = 0, sum = 0.0, lo = Double.infinity, hi = -Double.infinity
            let d = e.sheet.d
            for a in l { d.each(a) { r, x in
                if d.rows[r].hidden || x.v.isEmpty { return }
                n += 1
                if case .num(let v) = x.v { k += 1; sum += v; lo = min(lo, v); hi = max(hi, v) }
            } }
            var t: [String] = []
            if k > 0 {
                let f = NumFmt.of(e.book.styles.look(d.style(e.active.r, e.active.c)).code), g = f.isDate || f.isGeneral || f.isText ? NumFmt.of("#,##0.######") : f
                func show(_ v: Double) -> String { var s = g.show(.num(v)).text.trimmingCharacters(in: .whitespaces); if s.hasSuffix(NumFmt.point) { s.removeLast() }; return s }
                t = [Tf("Среднее: %@", show(sum / Double(k))), Tf("Сумма: %@", show(sum)), Tf("От %@ до %@", show(lo), show(hi))]
            }
            if n > 0 { t.append(Tf("Количество: %@", String(n))) }
            let s = t.joined(separator: "      ")
            if e.sums != s { e.sums = s }
        }
        counting = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.08, execute: w)
    }

    // MARK: Ввод

    /// Что стоит в строке формул
    func source(_ s: Sheet, _ p: Pos) -> String {
        guard let x = s.d.cell(p.r, p.c) else { return "" }
        if let f = x.f { return (f.area != nil && f.cm == nil ? "{=" : "=") + f.text(p, .local) + (f.area != nil && f.cm == nil ? "}" : "") }
        let c = book.styles.look(Int(x.s)).code
        switch x.v {
        case .empty: return ""
        case .text(let t): return Typed.read(t.s) != nil && c != "@" || t.s.hasPrefix("=") ? "'" + t.s : t.s
        case .num(let v):
            let f = NumFmt.of(c)
            if f.isDate {
                let day = v.rounded(.down), t = v - day
                if v >= 0, v < 2_958_466 {
                    if day == 0 { return NumFmt.of("h:mm:ss").show(.num(v)).text }
                    return NumFmt.of(t < 1e-6 ? "dd.mm.yyyy" : "dd.mm.yyyy h:mm:ss").show(.num(v)).text
                }
            }
            if c.contains("%") { return NumFmt.general(v * 100) + "%" }
            return NumFmt.general(v)
        case .bool, .err: return NumFmt.of("General").show(x.v).text
        }
    }
    struct Wrong: Error { let text: String }
    private func made(_ t: String, _ s: Sheet, _ p: Pos, array: Area? = nil) throws -> Cell {
        let st = s.d.style(p.r, p.c), code = book.styles.look(st).code
        if t.isEmpty { return Cell(p.c, st) }
        if t.hasPrefix("="), t.count > 1, code != "@" || array != nil {
            do {
                var toks = try Lexer.read(String(t.dropFirst()), p, loc: !Loc.english)
                // Недописанная скобка закрывается сама, как в Excel
                var d = 0
                for k in toks { if case .open = k { d += 1 } else if case .close = k { d -= 1 } }
                if d > 0, d < 20 { for _ in 0..<d { toks.append(.close) } }
                var q = Parser(toks)
                if (try? q.all()) == nil {
                    // Непонятное имя функции — не ошибка набора: формула остаётся и показывает #ИМЯ?
                    let odd = toks.contains { if case .fn(let f) = $0 { return Fn.table[f] == nil }; return false }
                    if !odd { throw Wrong(text: T("В формуле ошибка: проверьте скобки, знаки и точки с запятой между частями")) }
                    return Cell(p.c, st, .err(.name), Formula.of(toks))
                }
                return Cell(p.c, st, .empty, array.map { Formula(toks, area: $0) } ?? Formula.of(toks))
            } catch let b as Lexer.Bad { throw Wrong(text: Tf("В формуле ошибка около знака %@", String(b.at + 2))) }
        }
        if t.hasPrefix("'") { return Cell(p.c, st, .str(String(t.dropFirst()))) }
        if code == "@" { return Cell(p.c, st, .str(t)) }
        if let g = Typed.read(t) {
            var k = st
            let f = NumFmt.of(code)
            if let c = g.code, f.isGeneral || (f.isDate != NumFmt.of(c).isDate && NumFmt.of(c).isDate) { k = book.styles.change(st, .code(c)) }
            // В ячейке с процентами «5» значит 5%
            if code.contains("%"), !t.contains("%"), case .num(let v) = g.value { return Cell(p.c, st, .num(v / 100)) }
            return Cell(p.c, k, g.value)
        }
        var k = st
        if t.contains("\n"), !book.styles.look(st).wrap { k = book.styles.change(st, .wrap(true)) }
        return Cell(p.c, k, .str(t))
    }
    /// Записывает набранное. fill — во все выделенные ячейки сразу
    func enter(_ t: String, _ s: Sheet, _ p: Pos, fill: Bool = false, array: Bool = false) throws {
        if let a = book.arrays[s.id]?.first(where: { $0.has(p.r, p.c) }), !a.one || array {
            if !array || a.start != p { throw Wrong(text: T("Нельзя изменить часть массива")) }
        }
        if s.d.pivots.contains(where: { q in (fill ? s.sel : [Area(p)]).contains { $0.meets(q.area) } }) { throw Wrong(text: T("Ячейки сводной считаются сами: меняйте исходные данные или поля справа")) }
        if array, t.hasPrefix("=") {
            let a = s.sel.last.map { $0.has(p.r, p.c) ? $0 : Area(p) } ?? Area(p), x = try made(t, s, a.start, array: a)
            edit("Формула массива", all: true) {
                for r in a.r0...a.r1 { for c in a.c0...a.c1 { s.d.set(r, c, Cell(c, s.d.style(r, c))) } }
                s.d.set(a.r0, a.c0, x); s.d.touch()
            }
            return
        }
        if guarded(s, fill ? s.sel : [Area(p)]) { throw Wrong(text: T("Лист защищён. Снять защиту можно на вкладке «Рецензирование»")) }
        let first = try made(t, s, p), l = fill ? s.sel : [Area(p)]
        if first.f == nil, let q = refusal(s, p, first.v) { if q.hard { throw Wrong(text: q.text) }; note = q.text }
        guard l.reduce(0, { $0 + $1.count }) <= 2_000_000 else { throw Wrong(text: T("Выделено слишком много ячеек")) }
        edit("Ввод", l.map { (s, $0) }) {
            for a in l { for r in a.r0...a.r1 { for c in a.c0...a.c1 {
                if fill, let m = s.d.merge(r, c), m.start != Pos(r, c) { continue }
                var x = first
                if r != p.r || c != p.c { x = Cell(c, book.styles.look(Int(first.s)).code == book.styles.look(s.d.style(p.r, p.c)).code ? s.d.style(r, c) : Int(first.s), first.v, first.f) }
                put(s, r, c, x)
            } } }
            s.d.touch()
            // Набранный адрес сразу становится ссылкой
            if !fill, first.f == nil, case .text = first.v, !t.hasPrefix("'"), let u = Editor.web(t) { attach(s, p, u, "") }
            fit(s, l)
        }
    }
    /// Ставит ячейку и сообщает о формуле
    private func put(_ s: Sheet, _ r: Int, _ c: Int, _ x: Cell) {
        let none = x.blank && Int(x.s) == 0 && s.d.colStyle(c) == 0
        s.d.set(r, c, none ? nil : x)
        if let f = x.f { book.engine.learn(s, r, c, f) }
        if let i = s.d.tables.firstIndex(where: { $0.head && $0.area.r0 == r && $0.area.has(r, c) }) {
            // Заголовок «умной» таблицы — всегда непустой текст
            let k = c - s.d.tables[i].area.c0
            if k < s.d.tables[i].cols.count { let t = (try? Calc.text(x.v)) ?? ""; if !t.isEmpty { s.d.tables[i].cols[k] = t; if x.v.string == nil { s.d.set(r, c, Cell(c, Int(x.s), .str(t))) } } }
        }
    }
    /// Строки с крупными буквами и переносом по словам растут сами
    private func fit(_ s: Sheet, _ l: [Area]) {
        guard let g = grid else { return }
        for a in l where a.high <= 5000 {
            for r in a.r0...min(a.r1, max(a.r0, s.d.rows.count - 1)) where r < s.d.rows.count && s.d.rows[r].info?.custom != true {
                let h = g.tall(s, r), was = s.d.rows[r].info?.h ?? s.d.defH
                if abs(h - was) > 0.6, h > s.d.defH || s.d.rows[r].info?.h != nil { s.d.rows[r].info = (s.d.rows[r].info ?? RowInfo()).with { $0.h = h > s.d.defH + 0.6 ? h : nil } }
            }
        }
    }
    func clear() {
        if !bunch.isEmpty { deleteInk(); return }
        if artID != nil { dropArt(); return }
        let s = sheet, l = sel
        if let p = pivot, l.contains(where: { $0.has(p.area) }) { dropPivot(); return }
        if locked(s, l) { return }
        if let a = book.arrays[s.id]?.first(where: { a in !a.one && l.contains { $0.meets(a) && !$0.has(a) } }) { note = Tf("Нельзя изменить часть массива: %@", a.text); NSSound.beep(); return }
        edit("Очистить", l.map { (s, $0) }) {
            for a in l {
                for r in a.r0...min(a.r1, max(a.r0, s.d.rows.count - 1)) where r < s.d.rows.count {
                    for i in s.d.rows[r].cells.indices { let c = Int(s.d.rows[r].cells[i].c); if c >= a.c0, c <= a.c1 { s.d.rows[r].cells[i].v = .empty; s.d.rows[r].cells[i].f = nil } }
                }
                s.d.links = s.d.links.filter { !a.has($0.key) }
            }
            s.d.touch()
            book.findArrays(s)
        }
    }

    // MARK: Оформление

    func each(_ name: String, fits: Bool = false, _ f: @escaping (Int, Int, Int, Area) -> Int) {
        if !allowed("formatCells") { refuse(); return }
        let s = sheet, l = sel
        edit(name) {
            for a in l {
                if a.wholeCols {
                    s.d.columns(a.c0, a.c1) { $0.s = f($0.s, 0, a.c0, a) }
                    for r in s.d.rows.indices {
                        for i in s.d.rows[r].cells.indices { let c = Int(s.d.rows[r].cells[i].c); if c >= a.c0, c <= a.c1 { s.d.rows[r].cells[i].s = Int32(f(Int(s.d.rows[r].cells[i].s), r, c, a)) } }
                        // У строки свой вид: на пересечении со столбцом нужна своя ячейка
                        if let i = s.d.rows[r].info, i.s >= 0 { if a.wide > 1000 { s.d.rows[r].info = i.with { $0.s = f(i.s, r, a.c0, a) } } else { for c in a.c0...a.c1 where s.d.cell(r, c) == nil { s.d.set(r, c, Cell(c, f(i.s, r, c, a))) } } }
                    }
                    continue
                }
                if a.wholeRows {
                    s.d.reach(a.r1)
                    for r in a.r0...a.r1 {
                        let i = s.d.rows[r].info ?? RowInfo()
                        s.d.rows[r].info = i.with { $0.s = f(max(0, i.s), r, 0, a) }
                        for k in s.d.rows[r].cells.indices { s.d.rows[r].cells[k].s = Int32(f(Int(s.d.rows[r].cells[k].s), r, Int(s.d.rows[r].cells[k].c), a)) }
                    }
                    continue
                }
                let end = a.count > 3_000_000 ? min(a.r1, max(a.r0, s.d.rows.count - 1)) : a.r1
                s.d.reach(end)
                for r in a.r0...end { for c in a.c0...a.c1 {
                    let q = s.d.rows[r].find(c)
                    if q.hit { s.d.rows[r].cells[q.i].s = Int32(f(Int(s.d.rows[r].cells[q.i].s), r, c, a)) } else {
                        let k = f(s.d.style(r, c), r, c, a)
                        s.d.rows[r].cells.insert(Cell(c, k), at: q.i)
                    }
                } }
            }
            s.d.touch()
            if fits { fit(s, l) }
        }
    }
    func style(_ name: String, _ e: StyleEdit, fits: Bool = false) {
        var known: [Int: Int] = [:]
        let st = book.styles
        each(name, fits: fits) { i, _, _, _ in if let k = known[i] { return k }; let k = st.change(i, e); known[i] = k; return k }
    }
    func font(_ f: String) { style("Шрифт", .font(f)); if !f.hasPrefix("+") { FontList.used(f) } }
    func size(_ v: Double) { style("Размер шрифта", .size(min(max(v, 1), 409)), fits: true) }
    func grow(_ d: Int) { style("Размер шрифта", .grow(d), fits: true) }
    func bold() { style("Полужирный", .bold(!state.bold)) }
    func italic() { style("Курсив", .italic(!state.italic)) }
    func under(_ k: String?) { style("Подчёркнутый", .under(k)) }
    func strike() { style("Зачёркнутый", .strike(!state.strike)) }
    func color(_ c: ColorSpec?) { style("Цвет текста", .color(c)) }
    func fill(_ c: ColorSpec?) { style("Заливка", .fill(c)) }
    func align(_ h: String) { style("Выравнивание", .h(state.h == h ? nil : h)) }
    func alignV(_ v: String) { style("Выравнивание", .v(v)) }
    func wrap() { style("Перенос по словам", .wrap(!state.wrap), fits: true) }
    func indent(_ d: Int) { style("Отступ", .indent(d)) }
    func turn(_ t: Int) { style("Направление текста", .turn(state.turn == t ? 0 : t), fits: true) }
    func code(_ c: String) { style("Формат числа", .code(c)) }
    func digits(_ d: Int) { style("Знаки после запятой", .digits(d)) }
    func plain() { style("Убрать форматирование", .plain) }

    /// all, inner, outer, none, left, right, top, bottom, thick, under2
    func edges(_ kind: String, _ line: String, _ color: ColorSpec?) {
        var known: [String: Int] = [:]
        let st = book.styles
        each("Границы") { i, r, c, a in
            let l = c == a.c0, k = c == a.c1, t = r == a.r0, b = r == a.r1 || a.wholeCols, p = (style: line, color: color), heavy = (style: "medium", color: color)
            var e: [(side: String, line: (style: String, color: ColorSpec?)?)] = []
            switch kind {
            case "all": e = ["left", "right", "top", "bottom"].map { ($0, p) }
            case "none": e = ["left", "right", "top", "bottom"].map { ($0, nil) }
            case "outer", "thick":
                let w = kind == "thick" ? heavy : p
                if l { e.append(("left", w)) }; if k { e.append(("right", w)) }; if t { e.append(("top", w)) }; if b { e.append(("bottom", w)) }
            case "inner": if !l { e.append(("left", p)) }; if !k { e.append(("right", p)) }; if !t { e.append(("top", p)) }; if !b { e.append(("bottom", p)) }
            case "left": if l { e.append(("left", p)) }
            case "right": if k { e.append(("right", p)) }
            case "top": if t { e.append(("top", p)) }
            case "bottom": if b { e.append(("bottom", p)) }
            case "under2": if b { e.append(("bottom", (style: "double", color: color))) }
            default: break
            }
            if e.isEmpty { return i }
            let key = "\(i)|" + e.map { $0.side }.joined()
            if let q = known[key] { return q }
            let q = st.change(i, .edges(e))
            known[key] = q
            return q
        }
    }
    func pickFormat() { painter = painter == nil ? sheet.d.style(active.r, active.c) : nil; objectWillChange.send() }
    func paint() {
        guard let i = painter else { return }
        painter = nil
        each("Формат по образцу", fits: true) { _, _, _, _ in i }
    }

    // MARK: Объединение

    func merge(_ how: String) {
        let s = sheet, used = s.d.used
        let l = sel.map { a -> Area in if let u = used, a.wholeCols || a.wholeRows { return a.cut(Area(0, 0, u.r1, u.c1)) ?? a }; return a }
        if how == "none" || (state.merged && how == "center") {
            edit("Разъединить ячейки") { s.d.merges.removeAll { m in l.contains { $0.meets(m) } }; s.d.touch() }
            return
        }
        guard l.contains(where: { !$0.one }) else { NSSound.beep(); return }
        if let f = s.d.filter?.area ?? s.d.tables.first(where: { t in l.contains { $0.meets(t.area) } })?.area, s.d.tables.contains(where: { $0.area == f }) { note = T("Внутри «умной» таблицы ячейки не объединяются"); NSSound.beep(); return }
        var lost = 0
        for a in l { var n = 0; s.d.each(a) { _, x in if !x.v.isEmpty { n += 1 } }; if how == "rows" { continue }; lost += max(0, n - 1) }
        if lost > 0 {
            let q = NSAlert()
            q.messageText = T("Объединить ячейки?"); q.informativeText = T("Останется только значение левой верхней ячейки. Остальные значения будут удалены.")
            q.addButton(withTitle: T("Объединить")); q.addButton(withTitle: T("Отмена"))
            if q.runModal() != .alertFirstButtonReturn { return }
        }
        var known: [Int: Int] = [:]
        edit("Объединить ячейки", l.map { (s, $0) }) {
            for a in l {
                s.d.merges.removeAll { $0.meets(a) }
                let parts = how == "rows" ? (a.r0...a.r1).map { Area($0, a.c0, $0, a.c1) } : [a]
                for p in parts where !p.one {
                    var keep: Cell?
                    s.d.each(p) { r, x in if keep == nil, !x.v.isEmpty { keep = x; if r != p.r0 || Int(x.c) != p.c0 { keep!.f = nil } } }
                    for r in p.r0...p.r1 { for c in p.c0...p.c1 {
                        var x = s.d.cell(r, c) ?? Cell(c, s.d.style(r, c))
                        x.v = .empty; x.f = nil
                        if r == p.r0, c == p.c0 { if let k = keep { x.v = k.v; x.f = k.f } }
                        if how == "center" { let i = Int(x.s); let k = known[i] ?? book.styles.change(i, .h("center")); known[i] = k; x.s = Int32(k) }
                        s.d.set(r, c, x)
                    } }
                    s.d.merges.append(p)
                }
            }
            s.d.touch()
        }
        refresh()
    }

    // MARK: Размеры и вид

    func widths(_ a: Int, _ b: Int, _ w: Double?) { let s = sheet; edit("Ширина столбца") { s.d.columns(a, b) { $0.w = w; $0.hidden = false; $0.extra.removeAll { $0.k == "bestFit" } }; s.d.touch() }; grid?.moved() }
    func heights(_ a: Int, _ b: Int, _ h: Double?) {
        let s = sheet
        edit("Высота строки") { s.d.reach(b); for r in a...b { s.d.rows[r].info = (s.d.rows[r].info ?? RowInfo()).with { $0.h = h; $0.custom = h != nil; $0.hidden = false } }; if h == nil { fit(s, [Area(a, 0, b, 0)]) }; s.d.touch() }
        grid?.moved()
    }
    func autofit(cols: Bool) {
        guard let g = grid else { return }
        let s = sheet, l = sel
        edit(cols ? "Ширина столбца" : "Высота строки") {
            for a in l {
                if cols { for c in a.c0...min(a.c1, max(a.c0, s.d.used?.c1 ?? 0)) { let w = g.broad(s, c); s.d.columns(c, c) { $0.w = w; $0.hidden = false } } } else {
                    for r in a.r0...min(a.r1, max(a.r0, s.d.rows.count - 1)) where r < s.d.rows.count { let h = g.tall(s, r); s.d.rows[r].info = (s.d.rows[r].info ?? RowInfo()).with { $0.h = h > s.d.defH + 0.6 ? h : nil; $0.custom = false; $0.hidden = false } }
                }
            }
            s.d.touch()
        }
        g.moved()
    }
    func hide(_ on: Bool, cols: Bool) {
        let s = sheet, l = sel
        edit(on ? "Скрыть" : "Показать") {
            for a in l {
                if cols { s.d.columns(on ? a.c0 : max(0, a.c0 - 1), on ? a.c1 : min(maxCol - 1, a.c1 + 1)) { $0.hidden = on } } else {
                    let x = on ? a.r0 : max(0, a.r0 - 1), y = on ? a.r1 : min(maxRow - 1, min(a.r1 + 1, max(a.r0, s.d.rows.count)))
                    guard x <= y else { continue }
                    s.d.reach(y)
                    for r in x...y { s.d.rows[r].info = (s.d.rows[r].info ?? RowInfo()).with { $0.hidden = on } }
                }
            }
            s.d.touch()
        }
        grid?.moved()
    }
    /// Закрепить: верхнюю строку, первый столбец или всё, что выше и левее курсора
    /// Верхняя строка и первый столбец закрепляются независимо. again — кнопка ленты: повторное нажатие снимает
    func freeze(_ k: String, again: Bool = false) {
        let s = sheet, p = active, now = s.d.freeze, small = now.r <= 1 && now.c <= 1
        var f = Pos(0, 0)
        switch k {
        case "row": f = Pos(again && small && now.r == 1 ? 0 : 1, small ? now.c : 0)
        case "col": f = Pos(small ? now.r : 0, again && small && now.c == 1 ? 0 : 1)
        case "here":
            if p == Pos(0, 0) { note = T("Встаньте в ячейку: закрепится всё, что выше и левее неё"); NSSound.beep(); return }
            f = again && now == p ? Pos(0, 0) : p
        default: break
        }
        guard f != now else { return }
        edit(f == Pos(0, 0) ? "Снять закрепление" : "Закрепить области") { s.d.freeze = f; s.d.touch() }
        grid?.moved()
    }
    /// Что закреплено, словами: «Закреплено: строки 1–6, столбец A»
    static func frozen(_ f: Pos) -> String {
        var l: [String] = []
        if f.r > 0 { l.append(f.r == 1 ? T("строка 1") : Tf("строки 1–%@", String(f.r))) }
        if f.c > 0 { l.append(f.c == 1 ? T("столбец A") : Tf("столбцы A–%@", A1.col(f.c - 1))) }
        return l.isEmpty ? T("Закрепить области") : Tf("Закреплено: %@", l.joined(separator: ", "))
    }
    func gridlines() { let s = sheet; edit("Сетка") { s.d.grid.toggle(); s.d.touch() } }
    func zoom(_ z: Double) { sheet.zoom = min(4, max(0.25, z)); objectWillChange.send(); grid?.moved() }

    // MARK: Листы

    func addSheet() {
        if walled() { return }
        var n = 1
        while book.sheet(T("Лист") + String(n)) != nil { n += 1 }
        let i = at + 1
        edit("Новый лист", all: true) { _ = book.addSheet(T("Лист") + String(n), i) }
        tick += 1
        open(i)
    }
    func copySheet(_ i: Int) {
        if walled() { return }
        let s = book.sheets[i]
        var n = 2
        while book.sheet("\(s.name.prefix(26)) (\(n))") != nil { n += 1 }
        edit("Копия листа", all: true) { let c = book.addSheet("\(s.name.prefix(26)) (\(n))", i + 1, like: s); c.zoom = s.zoom; book.twinExtras(s, c) }
        tick += 1
        open(i + 1)
    }
    func dropSheet(_ i: Int) {
        if walled() { return }
        guard book.sheets.filter({ !$0.hidden }).count > 1 || book.sheets[i].hidden else { note = T("В книге должен остаться хотя бы один видимый лист"); NSSound.beep(); return }
        let s = book.sheets[i]
        if s.d.used != nil {
            let q = NSAlert()
            q.alertStyle = .warning
            q.messageText = Tf("Удалить лист «%@»?", s.name); q.informativeText = T("Лист удалится из этой книги вместе с данными. Формулы, которые на него ссылаются, покажут #ССЫЛКА!. Сразу после удаления его можно вернуть через «Отменить».")
            let b = q.addButton(withTitle: T("Удалить"))
            b.hasDestructiveAction = true; b.keyEquivalent = ""
            q.addButton(withTitle: T("Отмена")).keyEquivalent = "\u{1b}"
            if q.runModal() != .alertFirstButtonReturn { return }
        }
        edit("Удалить лист", all: true) {
            book.sheets.remove(at: i)
            book.names.removeAll { $0.sheet == s.name }
            book.pack.loosen(s.part)
            let p = book.sheets.indices.filter { !book.sheets[$0].hidden }
            at = p.last { $0 <= i } ?? p.first ?? 0
        }
        tick += 1
        grid?.moved()
    }
    func rename(_ i: Int, _ name: String) -> Bool {
        let n = name.trimmingCharacters(in: .whitespaces), s = book.sheets[i]
        if n == s.name { return true }
        if walled() { return false }
        guard !n.isEmpty, n.utf16.count <= 31, !n.contains(where: { "[]:*?/\\".contains($0) }), !n.hasPrefix("'"), !n.hasSuffix("'") else { note = T("В имени листа до 31 знака, без [ ] : * ? / \\"); NSSound.beep(); return false }
        if let o = book.sheet(n), o !== s { note = T("Лист с таким именем уже есть"); NSSound.beep(); return false }
        let was = s.name.lowercased()
        edit("Имя листа", all: true) {
            func swap(_ t: [Tok]) -> [Tok]? {
                var hit = false
                let l = t.map { k -> Tok in
                    switch k {
                    case .ref(let x?, let r) where x.lowercased() == was: hit = true; return .ref(n, r)
                    case .area(let x?, let a, let b, let c) where x.lowercased() == was: hit = true; return .area(n, a, b, c)
                    case .name(let x?, let w) where x.lowercased() == was: hit = true; return .name(n, w)
                    default: return k
                    }
                }
                return hit ? l : nil
            }
            formulas { _, _, f in swap(f.toks).map { l -> Formula in if let a = f.area { let g = Formula(l, area: a); g.cm = f.cm; return g }; return Formula.of(l) } }
            chartFormulas { f in swap(f.toks).map { Formula.of($0) } }
            for i in book.names.indices { if let f = book.names[i].f, let l = swap(f.toks) { book.names[i].f = Formula.of(l) }; if book.names[i].sheet == s.name { book.names[i].sheet = n } }
            s.name = n
        }
        tick += 1
        return true
    }
    /// Меняет формулы всей книги. nil — формула остаётся прежней
    func formulas(_ f: (Sheet, Pos, Formula) -> Formula?) {
        for s in book.sheets {
            var hit = false
            for r in s.d.rows.indices { for i in s.d.rows[r].cells.indices {
                guard let g = s.d.rows[r].cells[i].f, let n = f(s, Pos(r, Int(s.d.rows[r].cells[i].c)), g) else { continue }
                s.d.rows[r].cells[i].f = n
                hit = true
            } }
            if hit { s.d.touch() }
        }
    }
    func moveSheet(_ i: Int, _ to: Int) {
        guard i != to, book.sheets.indices.contains(i), book.sheets.indices.contains(to), !walled() else { return }
        let cur = sheet
        edit("Порядок листов") { let s = book.sheets.remove(at: i); book.sheets.insert(s, at: to); at = book.sheets.firstIndex { $0 === cur } ?? 0 }
        tick += 1
    }
    func hideSheet(_ i: Int, _ on: Bool) {
        if walled() { return }
        if on, book.sheets.filter({ !$0.hidden }).count < 2 { note = T("В книге должен остаться хотя бы один видимый лист"); NSSound.beep(); return }
        edit(on ? "Скрыть лист" : "Показать лист") {
            book.sheets[i].hidden = on
            if on, i == at { at = book.sheets.indices.first { !book.sheets[$0].hidden } ?? 0 }
        }
        tick += 1
        if !on { open(i) } else { grid?.moved() }
    }

    // MARK: Сохранение

    func serialize() throws -> Data { try book.serialize(active: at) }
    func snapshot() throws -> Data { try book.serialize(active: at) }
}
