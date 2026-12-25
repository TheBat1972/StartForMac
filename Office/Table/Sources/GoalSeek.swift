// Подбор параметра: каким должно быть число в ячейке, чтобы формула дала нужный результат.
import AppKit
import SwiftUI

extension Editor {
    struct Goal { let x: Double, y: Double, exact: Bool }
    /// Считает настоящими формулами книги и возвращает всё на место
    func seek(_ f: (sheet: Sheet, at: Pos), _ want: Double, _ x: (sheet: Sheet, at: Pos)) -> Goal? {
        let s = x.sheet, old = s.d.cell(x.at.r, x.at.c), a = Area(x.at)
        func put(_ v: Double) { s.d.set(x.at.r, x.at.c, Cell(x.at.c, Int(old?.s ?? Int32(s.d.style(x.at.r, x.at.c))), .num(v))); s.d.touch(); book.engine.run([(s, a)]) }
        var steps = 0
        func g(_ v: Double) -> Double? { steps += 1; put(v); return f.sheet.d.cell(f.at.r, f.at.c)?.v.number.map { $0 - want } }
        defer { s.d.set(x.at.r, x.at.c, old); s.d.touch(); book.engine.run([(s, a)]) }
        let start = old?.v.number ?? 0, tiny = max(1e-9, abs(want) * 1e-10)
        guard let y0 = g(start) else { return nil }
        var best = (x: start, y: y0)
        func note(_ v: Double, _ y: Double) { if abs(y) < abs(best.y) { best = (x: v, y: y) } }
        // Касательными: почти всегда хватает нескольких шагов
        var v = start, y = y0, h = max(1e-4, abs(start) * 1e-4)
        while steps < 60, abs(y) > tiny {
            guard let q = g(v + h) else { break }
            note(v + h, q)
            let k = (q - y) / h
            if k == 0 || !k.isFinite { h *= 50; if h > 1e9 { break }; continue }
            let n = v - y / k
            guard n.isFinite, let w = g(n) else { break }
            note(n, w)
            if abs(w) >= abs(y) * 0.999 { break }
            v = n; y = w; h = max(1e-7, abs(v) * 1e-6)
        }
        if abs(best.y) > tiny {
            // Иначе ищется отрезок, на концах которого результат по разные стороны от нужного, и делится пополам
            var span: (a: Double, ya: Double, b: Double, yb: Double)?, left = (x: start, y: y0), right = left, d = max(1, abs(start) * 0.1)
            while steps < 220, span == nil, d < 1e13 {
                if let q = g(start + d) { note(start + d, q); if (q > 0) != (right.y > 0) { span = (right.x, right.y, start + d, q) }; right = (x: start + d, y: q) }
                if span == nil, let q = g(start - d) { note(start - d, q); if (q > 0) != (left.y > 0) { span = (left.x, left.y, start - d, q) }; left = (x: start - d, y: q) }
                d *= 1.7
            }
            if var p = span {
                while steps < 420, abs(best.y) > tiny, abs(p.b - p.a) > max(1e-12, abs(p.a) * 1e-15) {
                    let m = (p.a + p.b) / 2
                    guard let q = g(m) else { break }
                    note(m, q)
                    if (q > 0) == (p.ya > 0) { p.a = m; p.ya = q } else { p.b = m; p.yb = q }
                }
            }
        }
        // Круглое число лучше 1249,9999999: если и с ним сходится, берётся оно
        for n in 0...6 {
            let k = pow(10, Double(n)), r = (best.x * k).rounded() / k
            if let q = g(r), abs(q) <= max(tiny * 10, abs(best.y)) { best = (x: r, y: q); break }
        }
        return Goal(x: best.x, y: best.y + want, exact: abs(best.y) <= max(1e-6, abs(want) * 1e-6))
    }
    func goalSeek() { Modal.show(self, 430) { shut in GoalView(e: self, close: shut) } }
}

struct GoalView: View {
    let e: Editor, close: () -> Void
    @State private var goal: String
    @State private var want = ""
    @State private var by = ""
    @State private var wrong = ""
    @State private var found: Editor.Goal?
    init(e: Editor, close: @escaping () -> Void) {
        self.e = e; self.close = close
        let f = e.sheet.d.cell(e.active.r, e.active.c)?.f != nil
        _goal = State(initialValue: f ? e.active.text : "")
        // Чаще всего подбирают число, от которого формула зависит прямо
        if f, let g = e.sheet.d.cell(e.active.r, e.active.c)?.f, let q = e.book.engine.sources(g, e.sheet, e.active).first(where: { $0.area.one && $0.sheet === e.sheet && $0.sheet.d.cell($0.area.r0, $0.area.c0)?.f == nil }) { _by = State(initialValue: q.area.start.text) }
    }
    private func spot(_ t: String) -> (sheet: Sheet, at: Pos)? { e.readArea(t).flatMap { $0.area.one ? (sheet: $0.sheet, at: $0.area.start) : nil } }
    private func run() {
        found = nil
        guard let f = spot(goal), f.sheet.d.cell(f.at.r, f.at.c)?.f != nil else { wrong = T("В первой ячейке должна стоять формула"); return }
        guard let w = Typed.number(want.trimmingCharacters(in: .whitespaces)) ?? Typed.read(want)?.value.number else { wrong = T("Впишите число, которое должно получиться"); return }
        guard let x = spot(by) else { wrong = T("Укажите одну ячейку, число в которой можно менять"); return }
        guard x.sheet.d.cell(x.at.r, x.at.c)?.f == nil, x.sheet.d.cell(x.at.r, x.at.c)?.v.string == nil else { wrong = T("Менять можно ячейку с обычным числом, без формулы и текста"); return }
        if e.locked(x.sheet, [Area(x.at)]) { wrong = e.note; return }
        guard let r = e.seek(f, w, x) else { wrong = T("Формула сейчас не даёт числа"); return }
        wrong = r.exact ? "" : T("Точно не вышло: результат не достигает этого числа. Ниже ближайшее, что получилось.")
        found = r
    }
    private func keep() {
        guard let r = found, let x = spot(by) else { return }
        e.edit("Подбор параметра", [(x.sheet, Area(x.at))]) { let c = x.sheet.d.cell(x.at.r, x.at.c); x.sheet.d.set(x.at.r, x.at.c, Cell(x.at.c, c.map { Int($0.s) } ?? x.sheet.d.style(x.at.r, x.at.c), .num(r.x))); x.sheet.d.touch() }
        close()
    }
    private func line(_ t: String, _ hint: String, _ v: Binding<String>) -> some View { HStack { Text(t).frame(width: 190, alignment: .leading); TextField(hint, text: v).textFieldStyle(.roundedBorder) } }
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack { Sym("scope").foregroundColor(Tint.violet); Text(T("Подбор параметра")).font(.system(size: 14, weight: .bold)) }
            Text(T("Программа найдёт число, при котором формула даст нужный результат. Например: какой должна быть цена, чтобы прибыль стала 1 000 000.")).font(.system(size: 11.5)).foregroundColor(.secondary).fixedSize(horizontal: false, vertical: true)
            line(T("Ячейка с формулой"), "B10", $goal)
            line(T("Должно получиться"), "1000000", $want)
            line(T("Меняя число в ячейке"), "B3", $by)
            if let r = found {
                VStack(alignment: .leading, spacing: 3) {
                    Text(by.uppercased() + " = " + NumFmt.general(r.x)).font(.system(size: 15, weight: .bold))
                    Text(goal.uppercased() + " = " + NumFmt.general(r.y)).foregroundColor(.secondary)
                }.padding(10).frame(maxWidth: .infinity, alignment: .leading).background(RoundedRectangle(cornerRadius: 8).fill((r.exact ? Tint.green : Tint.orange).opacity(0.13)))
            }
            Text(wrong.isEmpty ? " " : wrong).font(.system(size: 11)).foregroundColor(Tint.red).fixedSize(horizontal: false, vertical: true)
            HStack {
                Spacer()
                Button(T("Отмена")) { close() }.keyboardShortcut(.cancelAction)
                if found == nil { Button(T("Подобрать")) { run() }.keyboardShortcut(.defaultAction) } else { Button(T("Подобрать заново")) { run() }; Button(T("Записать в ячейку")) { keep() }.keyboardShortcut(.defaultAction) }
            }
        }.font(.system(size: 12)).padding(16).frame(width: 430).frame(minHeight: 330, alignment: .top)
    }
}
