// Расширенный фильтр: условия записаны на листе маленькой таблицей. В одной строке — «и», в разных строках — «или».
import AppKit
import SwiftUI

extension Editor {
    /// Условия: для каждой строки — столбец данных и проверка
    private func rules(_ s: Sheet, _ data: Area, _ c: (sheet: Sheet, area: Area)) -> (list: [[(col: Int, test: Crit)]], wrong: String?) {
        var cols: [Int: Int] = [:]
        for x in c.area.c0...c.area.c1 {
            let t = shown(c.sheet, c.area.r0, x).trimmingCharacters(in: .whitespaces).lowercased()
            if t.isEmpty { continue }
            guard let i = (data.c0...data.c1).first(where: { shown(s, data.r0, $0).trimmingCharacters(in: .whitespaces).lowercased() == t }) else { return ([], Tf("В данных нет столбца «%@»", shown(c.sheet, c.area.r0, x))) }
            cols[x] = i
        }
        if cols.isEmpty || c.area.high < 2 { return ([], T("Первая строка условий — заголовки столбцов, ниже сами условия")) }
        var out: [[(col: Int, test: Crit)]] = []
        for r in (c.area.r0 + 1)...c.area.r1 {
            var l: [(col: Int, test: Crit)] = []
            for (x, i) in cols {
                guard let v = c.sheet.d.cell(r, x)?.v, !v.isEmpty else { continue }
                // Слово без знака значит «начинается с», как в Excel
                if let t = v.string, let f = t.first, !"=<>".contains(f), !t.contains("*"), Typed.number(t) == nil { l.append((col: i, test: Crit(.str(t + "*")))) } else { l.append((col: i, test: Crit(v))) }
            }
            // Пустая строка условий подходила бы всем: такие пропускаются
            if !l.isEmpty { out.append(l) }
        }
        return (out, nil)
    }
    /// Возвращает, что не так
    func wideFilter(_ data: String, _ crit: String, to: String?, unique: Bool) -> String? {
        guard let d = readArea(data), d.area.high > 1 else { return T("Не получается прочитать, где данные") }
        let s = d.sheet, a = d.area.cut(s.d.used ?? d.area) ?? d.area
        var tests: [[(col: Int, test: Crit)]] = []
        if !crit.trimmingCharacters(in: .whitespaces).isEmpty {
            guard let c = readArea(crit) else { return T("Не получается прочитать, где условия") }
            if c.sheet === s, c.area.meets(a) { return T("Условия должны стоять отдельно от данных") }
            let q = rules(s, a, (sheet: c.sheet, area: c.area))
            if let w = q.wrong { return w }
            tests = q.list
        }
        if tests.isEmpty, !unique { return T("Впишите хотя бы одно условие под заголовками") }
        var seen = Set<String>(), rows: [Int] = []
        for r in (a.r0 + 1)...a.r1 {
            if !tests.isEmpty, !tests.contains(where: { l in l.allSatisfy { $0.test.fits(s.d.cell(r, $0.col)?.v ?? .empty) } }) { continue }
            if unique { let k = (a.c0...a.c1).map { shown(s, r, $0).lowercased() }.joined(separator: "\u{1}"); if !seen.insert(k).inserted { continue } }
            rows.append(r)
        }
        if let t = to {
            guard let q = readArea(t) else { return T("Не получается прочитать, куда поставить") }
            let p = q.area.start, all = [a.r0] + rows, z = Area(p.r, p.c, p.r + all.count - 1, p.c + a.wide - 1)
            guard z.r1 < maxRow, z.c1 < maxCol else { return T("Результат не помещается на лист") }
            if q.sheet === s, z.meets(a) { return T("Результат закрыл бы сами данные: выберите другое место") }
            var busy = false
            q.sheet.d.each(z) { _, x in if !x.blank { busy = true } }
            if busy { return Tf("Место занято: в %@ уже что-то есть", z.text) }
            if locked(q.sheet, [z]) { return note }
            edit("Расширенный фильтр", [(q.sheet, z)]) {
                q.sheet.d.reach(z.r1)
                // Переносятся значения: формулы на новом месте считали бы другое
                for (i, r) in all.enumerated() { for c in 0..<a.wide { if let x = s.d.cell(r, a.c0 + c) { q.sheet.d.set(p.r + i, p.c + c, Cell(p.c + c, Int(x.s), x.v)) } } }
                q.sheet.d.touch()
            }
            if q.sheet === sheet { select([z], z.start) }
            note = Tf("Отобрано строк: %@", String(rows.count))
            return nil
        }
        let on = Set(rows)
        edit("Расширенный фильтр") {
            for r in (a.r0 + 1)...a.r1 where r < s.d.rows.count { if s.d.rows[r].hidden == on.contains(r) { s.d.rows[r].info = (s.d.rows[r].info ?? RowInfo()).with { $0.hidden = !on.contains(r) } } }
            let n = s.d.shell.copy(); n.ensure("sheetPr", before: ["dimension", "sheetViews", "sheetFormatPr", "cols", "sheetData"])["filterMode"] = "1"
            s.d.shell = n; s.d.touch()
        }
        recount()
        note = Tf("Показано строк: %@. Вернуть все: Данные → Сбросить фильтр", String(rows.count))
        return nil
    }
    /// Заготовка условий: заголовки данных справа от таблицы
    func criteriaPlace(_ data: String) -> String? {
        guard let d = readArea(data), d.sheet === sheet else { return nil }
        let s = d.sheet, a = d.area, c = max(a.c1, s.d.used?.c1 ?? a.c1) + 2
        guard c + a.wide < maxCol else { return nil }
        let z = Area(a.r0, c, a.r0 + 2, c + a.wide - 1)
        if locked(s, [z]) { return nil }
        edit("Таблица условий", [(s, z)]) { for i in 0..<a.wide { if let x = s.d.cell(a.r0, a.c0 + i) { s.d.set(z.r0, c + i, Cell(c + i, Int(x.s), x.v)) } }; s.d.touch() }
        select([Area(z.r0 + 1, z.c0, z.r1, z.c1)], Pos(z.r0 + 1, z.c0))
        note = T("Впишите условия под заголовками: рядом — «и», ниже — «или». Потом снова откройте расширенный фильтр")
        return z.text
    }
    func openWideFilter() { Modal.show(self, 470) { shut in WideFilterView(e: self, close: shut) } }
}

struct WideFilterView: View {
    let e: Editor, close: () -> Void
    @State private var data: String
    @State private var crit: String
    @State private var away = false
    @State private var to = ""
    @State private var unique = false
    @State private var wrong = ""
    init(e: Editor, close: @escaping () -> Void) {
        self.e = e; self.close = close
        let keep = Habit.text("wide.crit." + e.sheet.name) ?? "", was = Habit.text("wide.data." + e.sheet.name) ?? ""
        let b = e.area.one ? e.block(e.active) : e.area
        // Курсор стоит в условиях — данные берутся прежние
        let inCrit = Area(keep).map { $0.has(e.active.r, e.active.c) } ?? false
        _data = State(initialValue: inCrit && !was.isEmpty ? was : (e.sheet.d.used.flatMap { b.cut($0) } ?? b).text)
        _crit = State(initialValue: keep)
    }
    private func line(_ t: String, _ hint: String, _ v: Binding<String>) -> some View { HStack { Text(t).frame(width: 120, alignment: .leading); TextField(hint, text: v).textFieldStyle(.roundedBorder) } }
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack { Sym("line.3.horizontal.decrease.circle.fill").foregroundColor(Tint.orange); Text(T("Расширенный фильтр")).font(.system(size: 14, weight: .bold)) }
            Text(T("Условия пишутся на листе под такими же заголовками. В одной строке они действуют вместе, в разных — хватает любой. Примеры: >1000, Москва, <>Казань, *камера*.")).font(.system(size: 11.5)).foregroundColor(.secondary).fixedSize(horizontal: false, vertical: true)
            line(T("Данные"), "A1:G60", $data)
            HStack { line(T("Условия"), "I1:J3", $crit); Button(T("Сделать таблицу")) { if let t = e.criteriaPlace(data) { Habit.set("wide.crit." + e.sheet.name, t); Habit.set("wide.data." + e.sheet.name, data); close() } else { wrong = T("Справа от данных нет места") } }.controlSize(.small).help(T("Программа поставит заголовки справа от данных, останется вписать условия")) }
            Picker("", selection: $away) { Text(T("Скрыть лишние строки на месте")).tag(false); Text(T("Скопировать подходящие в другое место")).tag(true) }.pickerStyle(.radioGroup).labelsHidden()
            if away { line(T("Куда"), "M1", $to) }
            Toggle(T("Только разные строки, без повторов"), isOn: $unique)
            Text(wrong.isEmpty ? " " : wrong).font(.system(size: 11)).foregroundColor(Tint.red).fixedSize(horizontal: false, vertical: true)
            HStack {
                Spacer()
                Button(T("Отмена")) { close() }.keyboardShortcut(.cancelAction)
                Button(T("Отобрать")) {
                    if let w = e.wideFilter(data, crit, to: away ? to : nil, unique: unique) { wrong = w } else { Habit.set("wide.crit." + e.sheet.name, crit); Habit.set("wide.data." + e.sheet.name, data); close() }
                }.keyboardShortcut(.defaultAction)
            }
        }.font(.system(size: 12)).padding(16).frame(width: 470).frame(minHeight: 340, alignment: .top)
    }
}
