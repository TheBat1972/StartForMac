// Флажки в ячейках, форма для записей, сортировка по нескольким столбцам, повторы, текст по столбцам, «умные» таблицы.
import AppKit
import SwiftUI

// MARK: - Флажки

extension Book {
    static let bagNS = "http://schemas.microsoft.com/office/spreadsheetml/2022/featurepropertybag"
    /// Флажок — это вид ячейки со значением ИСТИНА или ЛОЖЬ. Рядом со стилями Excel ждёт описание таких видов
    func saveChecks() {
        guard styles.tree.first("cellXfs")?.descend("xfComplement") != nil, !pack.rels(main).contains(where: { $0.kind == "FeaturePropertyBag" }) else { return }
        let p = "xl/featurePropertyBag/featurePropertyBag.xml"
        pack.put(p, XNode.make("<FeaturePropertyBags xmlns=\"\(Book.bagNS)\"><bag type=\"Checkbox\"/><bag type=\"XFControls\"><bagId k=\"CellControl\">0</bagId></bag><bag type=\"XFComplement\"><bagId k=\"XFControls\">1</bagId></bag><bag type=\"XFComplements\" extRef=\"XFComplementsMapperExtRef\"><a k=\"MappedFeaturePropertyBags\"><bagId>2</bagId></a></bag></FeaturePropertyBags>"), type: "application/vnd.ms-excel.featurepropertybag+xml")
        pack.addRel(main, kind: "FeaturePropertyBag", target: p, type: "http://schemas.microsoft.com/office/2022/11/relationships/FeaturePropertyBag")
    }
}

extension Editor {
    func isCheck(_ s: Sheet, _ p: Pos) -> Bool { book.styles.look(s.d.style(p.r, p.c)).check }
    /// Ставит флажки в выделенные ячейки или убирает их
    func checks() {
        let s = sheet, on = !isCheck(s, active)
        guard area.count <= 100_000, sel.count == 1 else { note = T("Выделите ячейки, в которых нужны флажки"); NSSound.beep(); return }
        if locked(s, sel) { return }
        let l = sel
        together("Флажок") {
            style("Флажок", .check(on))
            edit("Флажок", l.map { (s, $0) }) {
                for a in l { for r in a.r0...a.r1 { for c in a.c0...a.c1 {
                    let x = s.d.cell(r, c)
                    if on, x?.blank ?? true { s.d.set(r, c, Cell(c, s.d.style(r, c), .bool(false))) }
                    // Вместе с последним флажком уходит и его «ЛОЖЬ»: остальные значения не трогаются
                    if !on, let q = x, q.f == nil, case .bool(false) = q.v { s.d.set(r, c, Cell(c, Int(q.s))) }
                } } }
                s.d.touch()
            }
        }
    }
    /// Щелчок или пробел. Выделенные флажки переключаются вместе
    func flipChecks(_ p: Pos) {
        let s = sheet, l = sel.contains { $0.has(p.r, p.c) } ? sel : [Area(p)]
        if locked(s, l) { return }
        guard let x = s.d.cell(p.r, p.c), x.f == nil else { note = T("Этот флажок считает формула"); NSSound.beep(); return }
        var now = false
        if case .bool(true) = x.v { now = true }
        edit("Флажок", l.map { (s, $0) }) {
            for a in l { for r in a.r0...min(a.r1, max(a.r0, s.d.rows.count - 1)) where r < s.d.rows.count { for i in s.d.rows[r].cells.indices {
                let q = s.d.rows[r].cells[i], c = Int(q.c)
                if c >= a.c0, c <= a.c1, q.f == nil, book.styles.look(Int(q.s)).check { s.d.rows[r].cells[i].v = .bool(!now) }
            } } }
            s.d.touch()
        }
    }
}

// MARK: - Форма

/// Одна строка таблицы — одна карточка
final class FormModel: ObservableObject {
    let e: Editor, s: Sheet
    private(set) var area: Area
    let heads: [String]
    @Published var at = 0                              // номер записи; равен числу записей — новая
    @Published var text: [String] = []
    @Published var find = ""
    @Published var bad = ""
    var n: Int { area.high - 1 }
    init(_ e: Editor, _ s: Sheet, _ a: Area) {
        self.e = e; self.s = s; area = a
        heads = (a.c0...a.c1).map { c in let t = e.shown(s, a.r0, c); return t.isEmpty ? A1.col(c) : t }
        at = e.active.r > a.r0 && e.active.r <= a.r1 ? e.active.r - a.r0 - 1 : 0
        load()
    }
    func formula(_ i: Int) -> Bool { let r = at < n ? area.r0 + 1 + at : area.r1; return s.d.cell(r, area.c0 + i)?.f != nil }
    func load() {
        bad = ""
        text = (0..<area.wide).map { i in at < n ? (formula(i) ? e.shown(s, area.r0 + 1 + at, area.c0 + i) : e.source(s, Pos(area.r0 + 1 + at, area.c0 + i))) : "" }
        if at < n, e.sheet === s { e.go(Pos(area.r0 + 1 + at, area.c0)) }
    }
    var changed: Bool { at < n ? (0..<area.wide).contains { !formula($0) && text[$0] != e.source(s, Pos(area.r0 + 1 + at, area.c0 + $0)) } : text.contains { !$0.isEmpty } }
    /// Записывает карточку. Ошибка остаётся на экране, ничего не теряется
    @discardableResult func save() -> Bool {
        guard changed else { return true }
        let fresh = at >= n, r = area.r0 + 1 + at
        if fresh, r < s.d.rows.count { var busy = false; s.d.each(Area(r, area.c0, r, area.c1)) { _, x in if !x.blank { busy = true } }; if busy { bad = T("Под таблицей есть другие данные: новой строке нет места"); return false } }
        if e.locked(s, [Area(r, area.c0, r, area.c1)]) { bad = e.note; return false }
        var wrong = ""
        e.together(fresh ? "Новая запись" : "Правка записи") {
            if fresh, r > area.r0 + 1 {
                // Вид и формулы — как у строки выше
                e.edit("Новая запись", [(s, Area(r, area.c0, r, area.c1))]) {
                    for c in area.c0...area.c1 { if let x = s.d.cell(r - 1, c) { s.d.set(r, c, Cell(c, Int(x.s), .empty, x.f)); if let k = x.f { e.book.engine.learn(s, r, c, k) } } }
                    if let i = s.d.tables.firstIndex(where: { $0.area.r1 == r - 1 && $0.area.c0 <= area.c0 && $0.area.c1 >= area.c1 && !$0.totals }) { s.d.tables[i].area.r1 = r }
                    s.d.touch()
                }
            }
            for i in 0..<area.wide where !formula(i) {
                let p = Pos(r, area.c0 + i)
                if text[i] == e.source(s, p) { continue }
                do { try e.enter(text[i], s, p) } catch { wrong = heads[i] + ": " + ((error as? Editor.Wrong)?.text ?? "") }
            }
        }
        bad = wrong
        if fresh, wrong.isEmpty { area.r1 = max(area.r1, r) }
        return wrong.isEmpty
    }
    func step(_ d: Int) {
        guard save() else { return }
        let words = find.trimmingCharacters(in: .whitespaces).lowercased()
        var i = at + d
        if !words.isEmpty { while i >= 0, i < n, !(area.c0...area.c1).contains(where: { e.shown(s, area.r0 + 1 + i, $0).lowercased().contains(words) }) { i += d }; if i < 0 || i >= n { bad = T("Больше ничего не найдено"); NSSound.beep(); return } }
        at = min(max(0, i), n); load()
    }
    func new() { if save() { at = n; load() } }
    func drop() {
        guard at < n else { text = text.map { _ in "" }; return }
        let r = area.r0 + 1 + at
        if e.locked(s, [Area(r, area.c0, area.r1, area.c1)]) { bad = e.note; return }
        e.edit("Удалить запись", [(s, Area(r, area.c0, area.r1, area.c1))], all: true) {
            // Соседние столбцы за пределами таблицы не сдвигаются
            for q in r..<area.r1 { for c in area.c0...area.c1 { let x = s.d.cell(q + 1, c); s.d.set(q, c, x.map { Cell(c, Int($0.s), $0.v, $0.f) }) } }
            for c in area.c0...area.c1 { s.d.set(area.r1, c, nil) }
            if let i = s.d.tables.firstIndex(where: { $0.area.r1 == area.r1 && $0.area.c0 == area.c0 }) { s.d.tables[i].area.r1 -= 1 }
            s.d.touch()
        }
        area.r1 -= 1
        at = min(at, max(0, n - 1)); load()
    }
}

enum FormPanel {
    private static var panel: NSPanel?
    static func open(_ e: Editor) {
        if let g = e.grid, g.editor != nil, !g.finish() { return }
        panel?.close()
        let s = e.sheet
        var a = s.d.table(e.active.r, e.active.c)?.area ?? e.block(e.active)
        if let t = s.d.table(e.active.r, e.active.c), t.totals { a.r1 -= 1 } else if a.high > 2, Book.totals(s, Area(a.r1, a.c0, a.r1, a.c1)) { a.r1 -= 1 }
        guard a.high > 1, a.wide <= 60, let win = e.grid?.window else { e.note = T("Встаньте в таблицу с заголовками: каждая её строка станет карточкой"); NSSound.beep(); return }
        let m = FormModel(e, s, a), high = min(640, CGFloat(a.wide) * 34 + 170)
        let p = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 440, height: high), styleMask: [.titled, .closable, .utilityWindow], backing: .buffered, defer: false)
        p.title = T("Форма"); p.isReleasedWhenClosed = false; p.hidesOnDeactivate = true
        p.contentView = NSHostingView(rootView: FormView(m: m, high: high) { [weak p] in p?.close() })
        p.setFrameTopLeftPoint(NSPoint(x: max(win.frame.minX + 20, win.frame.maxX - 470), y: win.frame.maxY - 190))
        p.makeKeyAndOrderFront(nil)
        panel = p
    }
}

struct FormView: View {
    @ObservedObject var m: FormModel
    let high: CGFloat, close: () -> Void
    init(m: FormModel, high: CGFloat, close: @escaping () -> Void) { self.m = m; self.high = high; self.close = close }
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Text(m.at < m.n ? Tf("Запись %@ из %@", String(m.at + 1), String(m.n)) : T("Новая запись")).font(.system(size: 13, weight: .semibold))
                Spacer()
                TextField(T("Найти"), text: $m.find).textFieldStyle(.roundedBorder).frame(width: 150).onSubmit { m.step(1) }
            }
            ScrollView {
                VStack(spacing: 6) {
                    ForEach(m.heads.indices, id: \.self) { i in
                        HStack(spacing: 8) {
                            Text(m.heads[i]).font(.system(size: 12)).lineLimit(1).frame(width: 130, alignment: .trailing)
                            if m.formula(i) { Text(m.text.indices.contains(i) ? m.text[i] : "").font(.system(size: 12.5)).foregroundColor(.secondary).frame(maxWidth: .infinity, alignment: .leading).help(T("Считается формулой")) }
                            else { TextField("", text: Binding(get: { m.text.indices.contains(i) ? m.text[i] : "" }, set: { v in if m.text.indices.contains(i) { m.text[i] = v } })).textFieldStyle(.roundedBorder).font(.system(size: 12.5)) }
                        }.frame(height: 26)
                    }
                }.padding(.trailing, 6)
            }
            if !m.bad.isEmpty { Text(m.bad).font(.system(size: 11.5)).foregroundColor(Tint.red).fixedSize(horizontal: false, vertical: true) }
            HStack(spacing: 8) {
                Button { m.step(-1) } label: { Image(systemName: "chevron.left") }.disabled(m.at == 0).help(T("Предыдущая запись"))
                Button { m.step(1) } label: { Image(systemName: "chevron.right") }.disabled(m.at >= m.n).help(T("Следующая запись"))
                Button(T("Новая")) { m.new() }
                Button(T("Удалить")) { m.drop() }.foregroundColor(Tint.red)
                Spacer()
                Button(T("Записать")) { if m.save() { m.load() } }.keyboardShortcut(.defaultAction).disabled(!m.changed)
                Button(T("Закрыть")) { if m.save() { close() } }
            }
        }.padding(14).frame(width: 440, height: high)
    }
}

// MARK: - Своя сортировка

struct SortLevel: Identifiable { let id = UUID(); var col: Int, up = true, list = -1 }

enum SortLists {
    static var own: [String] {
        get { UserDefaults.standard.stringArray(forKey: "sortLists") ?? [] }
        set { UserDefaults.standard.set(newValue, forKey: "sortLists") }
    }
    static var all: [[String]] {
        let d = Days.ruWeek, w = Array(d[1...]) + [d[0]]
        let ready = [Days.ru.map { $0.lowercased() }, Days.ruShort, w, ["пн", "вт", "ср", "чт", "пт", "сб", "вс"],
                     ["january", "february", "march", "april", "may", "june", "july", "august", "september", "october", "november", "december"], ["monday", "tuesday", "wednesday", "thursday", "friday", "saturday", "sunday"], ["низкий", "средний", "высокий"]]
        return ready + own.map { l in l.components(separatedBy: ",").map { $0.trimmingCharacters(in: .whitespaces).lowercased() } }
    }
    static func title(_ i: Int) -> String { let l = all[i]; return l.prefix(3).joined(separator: ", ") + (l.count > 3 ? "…" : "") }
}

struct SortView: View {
    let e: Editor, sheet: Sheet, whole: Area, close: () -> Void
    @State private var head: Bool
    @State private var levels: [SortLevel]
    @State private var own = ""
    init(e: Editor, sheet: Sheet, whole: Area, head: Bool, first: Int, close: @escaping () -> Void) {
        self.e = e; self.sheet = sheet; self.whole = whole; self.close = close
        _head = State(initialValue: head); _levels = State(initialValue: [SortLevel(col: first)])
    }
    private func name(_ c: Int) -> String { let t = e.shown(sheet, whole.r0, c); return head && !t.isEmpty ? t : Tf("Столбец %@", A1.col(c)) }
    /// Слова «от А до Я» или «по возрастанию» — по тому, что в столбце
    private func words(_ c: Int) -> (String, String) {
        for r in (whole.r0 + (head ? 1 : 0))...min(whole.r1, whole.r0 + 60) {
            guard let x = sheet.d.cell(r, c), !x.v.isEmpty else { continue }
            if x.v.string != nil { return ("От А до Я", "От Я до А") }
            return NumFmt.of(e.book.styles.look(Int(x.s)).code).isDate ? ("Сначала старые", "Сначала новые") : ("Сначала меньшие", "Сначала большие")
        }
        return ("По возрастанию", "По убыванию")
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack { Sym("arrow.up.arrow.down").foregroundColor(Tint.blue); Text(T("Своя сортировка")).font(.system(size: 14, weight: .bold)); Spacer(); Toggle(T("В первой строке заголовки"), isOn: $head).font(.system(size: 12)) }
            ForEach(Array(levels.enumerated()), id: \.element.id) { i, l in row(i, l) }
            HStack {
                Button { levels.append(SortLevel(col: (whole.c0...whole.c1).first { c in !levels.contains { $0.col == c } } ?? whole.c0)) } label: { Label(T("Добавить уровень"), systemImage: "plus") }.disabled(levels.count >= min(64, whole.wide))
                Spacer()
            }
            Rectangle().fill(Theme.line).frame(height: 1)
            HStack {
                TextField(T("Свой порядок через запятую: новая, в работе, готово"), text: $own).textFieldStyle(.roundedBorder).font(.system(size: 12))
                Button(T("Добавить список")) { SortLists.own.append(own); if let k = levels.indices.last { levels[k].list = SortLists.all.count - 1 }; own = "" }.disabled(own.split(separator: ",").count < 2)
            }
            Text(T("Сначала сортируется по верхнему уровню, при равных значениях — по следующему.")).font(.system(size: 11)).foregroundColor(.secondary)
            HStack { Spacer(); Button(T("Отмена")) { close() }.keyboardShortcut(.cancelAction); Button(T("Сортировать")) { run() }.keyboardShortcut(.defaultAction).disabled(levels.isEmpty) }
        }.padding(16).frame(width: 620)
    }
    private func row(_ i: Int, _ l: SortLevel) -> some View {
        let w = words(l.col)
        return HStack(spacing: 8) {
            Text(T(i == 0 ? "Сортировать по" : "Затем по")).font(.system(size: 12)).frame(width: 100, alignment: .trailing)
            Picker("", selection: Binding(get: { l.col }, set: { v in levels[i].col = v })) { ForEach(Array(whole.c0...whole.c1), id: \.self) { c in Text(name(c)).tag(c) } }.labelsHidden().frame(width: 180)
            Picker("", selection: Binding(get: { l.list >= 0 ? 2 + l.list : (l.up ? 0 : 1) }, set: { v in levels[i].up = v != 1; levels[i].list = v >= 2 ? v - 2 : -1 })) {
                Text(T(w.0)).tag(0); Text(T(w.1)).tag(1)
                ForEach(SortLists.all.indices, id: \.self) { k in Text(SortLists.title(k)).tag(2 + k) }
            }.labelsHidden().frame(width: 200)
            Button { if i > 0 { levels.swapAt(i, i - 1) } } label: { Image(systemName: "chevron.up") }.buttonStyle(.plain).disabled(i == 0).help(T("Выше"))
            Button { levels.remove(at: i) } label: { Sym("trash").foregroundColor(Tint.red) }.buttonStyle(.plain).disabled(levels.count == 1).help(T("Убрать уровень"))
        }
    }
    private func run() {
        close()
        var a = whole
        if head { a.r0 += 1 }
        let l = levels, lists = SortLists.all
        e.sort(sheet, a, l.map { (col: $0.col, up: $0.up) }, lists: l.map { $0.list >= 0 && lists.indices.contains($0.list) ? lists[$0.list] : nil })
    }
}

extension Editor {
    func customSort() {
        let s = sheet
        var a = area.one || s.d.merge(active.r, active.c) == area ? s.d.table(active.r, active.c)?.area ?? block(active) : area
        if let u = s.d.used { a = a.cut(u) ?? a }
        guard a.high > 1 else { note = T("Встаньте в таблицу, которую нужно отсортировать"); NSSound.beep(); return }
        let first = active.c >= a.c0 && active.c <= a.c1 ? active.c : a.c0
        Modal.show(self, 620) { shut in SortView(e: self, sheet: s, whole: a, head: self.headed(a), first: first, close: shut) }
    }

    // MARK: Повторы

    /// Строки, одинаковые во всех выделенных столбцах: остаётся первая
    func dropTwins() {
        let s = sheet
        var a = area.one ? s.d.table(active.r, active.c)?.area ?? block(active) : area
        if let u = s.d.used { a = a.cut(u) ?? a }
        if headed(a) || s.d.table(a.r0, a.c0)?.area.r0 == a.r0 { a.r0 += 1 }
        guard a.high > 1 else { note = T("Встаньте в таблицу, из которой нужно убрать повторы"); NSSound.beep(); return }
        if locked(s, [a]) { return }
        var seen = Set<String>(), keep: [Int] = []
        for r in a.r0...a.r1 {
            let k = (a.c0...a.c1).map { PivotItems.key(s.d.cell(r, $0)?.v ?? .empty) }.joined(separator: "\u{1}")
            if seen.insert(k).inserted { keep.append(r) }
        }
        let n = a.high - keep.count
        guard n > 0 else { note = T("Повторов нет"); return }
        let q = NSAlert()
        q.messageText = Tf("Убрать повторы: %@?", String(n)); q.informativeText = Tf("Сравниваются все столбцы области %@. Из одинаковых строк останется первая, остальные сдвинутся вверх. Это можно отменить: ⌘Z.", a.text)
        q.addButton(withTitle: T("Убрать")); q.addButton(withTitle: T("Отмена"))
        guard q.runModal() == .alertFirstButtonReturn else { return }
        edit("Убрать повторы", [(s, a)], all: true) {
            let part = keep.map { r in (a.c0...a.c1).map { s.d.cell(r, $0) } }
            for (i, r) in (a.r0...a.r1).enumerated() { for c in a.c0...a.c1 {
                if i < part.count { s.d.set(r, c, part[i][c - a.c0]) } else if let x = s.d.cell(r, c) { s.d.set(r, c, x.s == 0 ? nil : Cell(c, Int(x.s))) }
            } }
            s.d.touch()
        }
        note = Tf("Убрано повторов: %@", String(n))
    }

    // MARK: Текст по столбцам

    func splitText() {
        let s = sheet, a = area.wholeCols ? (s.d.used.flatMap { area.cut($0) } ?? area) : area
        guard a.wide == 1, a.high <= 200_000 else { note = T("Выделите ячейки одного столбца"); NSSound.beep(); return }
        var sample: [String] = []
        s.d.each(a) { _, x in if sample.count < 6, let t = x.v.string { sample.append(t) } }
        guard !sample.isEmpty else { note = T("В выделенном нет текста"); NSSound.beep(); return }
        Modal.show(self, 520) { shut in SplitView(sample: sample, close: shut) { sep, tight in self.split(s, a, sep, tight) } }
    }
    private func split(_ s: Sheet, _ a: Area, _ sep: String, _ tight: Bool) {
        let rows = (a.r0...a.r1).map { r -> [String] in s.d.cell(r, a.c0).flatMap { $0.f == nil ? $0.v.string : nil }.map { SplitView.cut($0, sep, tight) } ?? [] }, w = rows.map { $0.count }.max() ?? 0
        guard w > 1, a.c0 + w <= maxCol else { note = T("Такого разделителя в тексте нет"); NSSound.beep(); return }
        let to = Area(a.r0, a.c0, a.r1, a.c0 + w - 1)
        if locked(s, [to]) { return }
        var busy = false
        s.d.each(Area(a.r0, a.c0 + 1, a.r1, a.c0 + w - 1)) { _, x in if !x.blank { busy = true } }
        if busy {
            let q = NSAlert()
            q.alertStyle = .warning
            q.messageText = T("Заменить соседние ячейки?"); q.informativeText = Tf("Для текста нужны столбцы %@, в них уже есть данные. Они заменятся.", A1.col(a.c0 + 1) + "–" + A1.col(a.c0 + w - 1))
            q.addButton(withTitle: T("Заменить")); q.addButton(withTitle: T("Отмена"))
            guard q.runModal() == .alertFirstButtonReturn else { return }
        }
        edit("Текст по столбцам", [(s, to)]) {
            for (i, l) in rows.enumerated() where !l.isEmpty { for (j, t) in l.enumerated() {
                let r = a.r0 + i, c = a.c0 + j, st = s.d.style(r, c)
                var n = Cell(c, st, t.isEmpty ? .empty : .str(t))
                if let g = Typed.read(t), book.styles.look(st).code != "@" { n.v = g.value; if let k = g.code, book.styles.look(st).code == "General" { n.s = Int32(book.styles.change(st, .code(k))) } }
                s.d.set(r, c, n.blank && n.s == 0 ? nil : n)
            } }
            s.d.touch()
        }
        select([to], to.start)
    }

    // MARK: «Умные» таблицы

    func makeTable(_ style: String) {
        let s = sheet
        if let i = s.d.tables.firstIndex(where: { $0.area.has(active.r, active.c) }) {
            edit("Вид таблицы") {
                s.d.tables[i].style = style
                s.d.touch()
            }
            return
        }
        var a = area.one ? block(active) : area
        if let u = s.d.used { a = a.cut(u) ?? a }
        guard a.high > 1 else { note = T("Встаньте в данные: из них получится таблица"); NSSound.beep(); return }
        if s.d.tables.contains(where: { $0.area.meets(a) }) || s.d.pivots.contains(where: { $0.area.meets(a) }) || s.d.merges.contains(where: { $0.meets(a) }) { note = T("Здесь уже есть таблица или объединённые ячейки"); NSSound.beep(); return }
        if locked(s, [a]) { return }
        let all = book.sheets.flatMap { $0.d.tables }, id = (all.map { $0.id }.max() ?? 0) + 1
        var n = 1
        while all.contains(where: { $0.name.lowercased() == (T("Таблица") + String(n)).lowercased() }) || book.names.contains(where: { $0.name.lowercased() == (T("Таблица") + String(n)).lowercased() }) { n += 1 }
        let name = T("Таблица") + String(n), top = !headed(a)
        edit("Умная таблица", all: true) {
            // Заголовков нет — первая строка данных ими не становится: они вписываются строкой выше, если там пусто
            var bare = false
            if top, a.r0 > 0 { bare = true; s.d.each(Area(a.r0 - 1, a.c0, a.r0 - 1, a.c1)) { _, x in if !x.blank { bare = false } }; if bare { a.r0 -= 1 } }
            var heads: [String] = []
            for c in a.c0...a.c1 {
                let x = s.d.cell(a.r0, c)
                var t = shown(s, a.r0, c).replacingOccurrences(of: "\n", with: " "), k = 2
                if t.isEmpty { t = T("Столбец") + String(c - a.c0 + 1) }
                let base = t
                while heads.contains(where: { $0.lowercased() == t.lowercased() }) { t = base + String(k); k += 1 }
                heads.append(t)
                if x?.v.string != t { s.d.set(a.r0, c, Cell(c, s.d.style(a.r0, c), .str(t))) }
            }
            if let f = s.d.filter, f.area.meets(a) { s.d.filter = nil }
            let part = book.pack.free("xl/tables/table", "xml")
            let t = XNode("table", [(k: "xmlns", v: "http://schemas.openxmlformats.org/spreadsheetml/2006/main"), (k: "id", v: String(id)), (k: "name", v: name), (k: "displayName", v: name), (k: "ref", v: a.text), (k: "totalsRowShown", v: "0")],
                          [XNode("autoFilter", [(k: "ref", v: a.text)]), XNode("tableColumns", [(k: "count", v: String(heads.count))], heads.enumerated().map { XNode("tableColumn", [(k: "id", v: String($0 + 1)), (k: "name", v: $1)]) }),
                           XNode("tableStyleInfo", [(k: "name", v: style), (k: "showFirstColumn", v: "0"), (k: "showLastColumn", v: "0"), (k: "showRowStripes", v: "1"), (k: "showColumnStripes", v: "0")])])
            book.pack.put(part, t, type: Book.types + "table+xml"); book.pack.loosen(part)
            let rid = book.pack.addRel(s.part, kind: "table", target: part), sh = s.d.shell.copy(), l = sh.first("tableParts") ?? { let q = XNode("tableParts"); sh.insert(q, before: ["extLst"]); return q }()
            l.kids.append(XNode("tablePart", [(k: "xmlns:r", v: "http://schemas.openxmlformats.org/officeDocument/2006/relationships"), (k: "r:id", v: rid)]))
            l["count"] = String(l.elements.count)
            s.d.shell = sh
            s.d.tables.append(TableArea(part: part, name: name, id: id, area: a, cols: heads, head: true, totals: false, style: style, bands: true, firstCol: false, lastCol: false))
            s.d.tableFilters[part] = Filter(area: a, rules: [:], table: part)
            s.d.touch()
        }
        note = Tf("Готова таблица «%@»: формулы могут обращаться к ней по имени", name)
    }
    /// Таблица снова становится обычными ячейками: данные и формулы остаются
    func dropTable() {
        let s = sheet
        guard let t = s.d.table(active.r, active.c) else { NSSound.beep(); return }
        let used = book.sheets.contains { x in x.d.rows.contains { $0.cells.contains { c in c.f?.toks.contains { if case .table(let w) = $0 { return w.lowercased().hasPrefix(t.name.lowercased() + "[") || w.hasPrefix("[") }; return false } ?? false } } }
        if used { note = Tf("На таблицу «%@» ссылаются формулы: сначала замените в них имена на адреса", t.name); NSSound.beep(); return }
        edit("Обычные ячейки", all: true) {
            let sh = s.d.shell.copy()
            if let l = sh.first("tableParts") { l.kids.removeAll { book.pack.rel(s.part, $0.rAttr("id"))?.target == t.part }; l["count"] = String(l.elements.count); if l.elements.isEmpty { sh.remove("tableParts") } }
            s.d.shell = sh
            s.d.tables.removeAll { $0.part == t.part }; s.d.tableFilters[t.part] = nil
            book.pack.loosen(t.part)
            s.d.touch()
        }
    }
}

struct SplitView: View {
    let sample: [String], close: () -> Void, run: (String, Bool) -> Void
    @State private var sep: String
    @State private var own = ""
    @State private var tight = true
    private static let ready: [(id: String, title: String)] = [(";", "Точка с запятой"), (",", "Запятая"), ("\t", "Табуляция"), (" ", "Пробел"), ("|", "Черта |"), ("/", "Косая черта /")]
    init(sample: [String], close: @escaping () -> Void, run: @escaping (String, Bool) -> Void) {
        self.sample = sample; self.close = close; self.run = run
        _sep = State(initialValue: SplitView.ready.map { $0.id }.first { s in sample.allSatisfy { $0.contains(s) } } ?? " ")
    }
    static func cut(_ t: String, _ sep: String, _ tight: Bool) -> [String] {
        guard !sep.isEmpty else { return [t] }
        let l = t.components(separatedBy: sep).map { $0.trimmingCharacters(in: .whitespaces) }
        return tight ? l.filter { !$0.isEmpty } : l
    }
    private var mark: String { sep == "own" ? own : sep }
    var body: some View {
        VStack(alignment: .leading, spacing: 11) {
            HStack { Sym("rectangle.split.3x1.fill").foregroundColor(Tint.violet); Text(T("Текст по столбцам")).font(.system(size: 14, weight: .bold)) }
            Picker(T("Разделитель"), selection: $sep) { ForEach(SplitView.ready, id: \.id) { q in Text(T(q.title)).tag(q.id) }; Text(T("Другой")).tag("own") }.frame(width: 300)
            if sep == "own" { TextField(T("Знак или слово"), text: $own).textFieldStyle(.roundedBorder).frame(width: 200) }
            Toggle(T("Несколько разделителей подряд считать одним"), isOn: $tight).font(.system(size: 12))
            VStack(alignment: .leading, spacing: 4) {
                ForEach(sample.indices, id: \.self) { i in
                    HStack(spacing: 4) { ForEach(Array(SplitView.cut(sample[i], mark, tight).prefix(8).enumerated()), id: \.offset) { _, t in Text(t).font(.system(size: 11.5)).lineLimit(1).padding(.horizontal, 6).frame(height: 20).background(RoundedRectangle(cornerRadius: 4).fill(Tint.violet.opacity(0.12))) } }
                }
            }.padding(8).frame(maxWidth: .infinity, alignment: .leading).background(RoundedRectangle(cornerRadius: 8).fill(Theme.card))
            HStack { Spacer(); Button(T("Отмена")) { close() }.keyboardShortcut(.cancelAction); Button(T("Разделить")) { close(); run(mark, tight) }.keyboardShortcut(.defaultAction).disabled(mark.isEmpty) }
        }.padding(16).frame(width: 520)
    }
}
