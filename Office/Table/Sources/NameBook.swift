// Имена ячеек и областей: список, правка, создание из заголовков, вставка в формулу.
import AppKit
import SwiftUI

extension Editor {
    /// Имена, которые видит человек: без служебных
    var ownNames: [(i: Int, n: DefName)] {
        book.names.enumerated().filter { !$0.element.name.lowercased().hasPrefix("_xl") && $0.element.node.flag("hidden") != true && !$0.element.name.hasPrefix("Slicer_") }.map { (i: $0.offset, n: $0.element) }.sorted { $0.n.name.localizedStandardCompare($1.n.name) == .orderedAscending }
    }
    static func goodName(_ t: String) -> Bool { t.count <= 200 && t.range(of: "^[\\p{L}_][\\p{L}\\p{N}_.]*$", options: .regularExpression) != nil && A1.pos(t) == nil && !["r", "c"].contains(t.lowercased()) }
    func nameText(_ n: DefName) -> String { n.f.map { "=" + $0.text(Pos(0, 0), .local) } ?? n.node.innerText }
    /// Ячейки, формулы которых пользуются именем
    func uses(_ name: String) -> [String] {
        let w = name.lowercased()
        var l: [String] = []
        for s in book.sheets { for (r, q) in s.d.rows.enumerated() { for x in q.cells { if let f = x.f, f.toks.contains(where: { if case .name(_, let q) = $0 { return q.lowercased() == w }; return false }) { l.append(s.name + "!" + Pos(r, Int(x.c)).text) } } } }
        return l
    }
    /// Новое имя (i == nil) или правка прежнего. Возвращает, что не так
    func putName(_ i: Int?, _ name0: String, _ text0: String, _ own: String?) -> String? {
        let name = name0.trimmingCharacters(in: .whitespaces), text = text0.trimmingCharacters(in: .whitespaces)
        guard Editor.goodName(name) else { return T("Имя начинается с буквы, без пробелов и не похоже на адрес ячейки") }
        if book.names.enumerated().contains(where: { $0.offset != i && $0.element.sheet == own && $0.element.name.caseInsensitiveCompare(name) == .orderedSame }) { return T("Такое имя уже есть") }
        if book.sheets.contains(where: { $0.d.tables.contains { $0.name.caseInsensitiveCompare(name) == .orderedSame } }) { return T("Так уже называется умная таблица") }
        let body = text.hasPrefix("=") ? String(text.dropFirst()) : text, zero = Pos(0, 0)
        guard !body.isEmpty, let raw = try? Formula.read(body, zero, loc: true) else { return T("Не получается прочитать, на что указывает имя") }
        // Адреса в имени всегда с листом и со знаками $: иначе в каждой ячейке оно означало бы своё
        let at = sheet.name, f = Formula.of(raw.toks.map { t -> Tok in
            switch t {
            case .ref(let s, let r): return .ref(s ?? at, Ref.make(r.at(zero), true, true, zero))
            case .area(let s, let a, let b, let k): return .area(s ?? at, Ref.make(a.at(zero), true, true, zero), Ref.make(b.at(zero), true, true, zero), k)
            default: return t
            }
        })
        edit("Имя", all: true) {
            guard let k = i, book.names.indices.contains(k) else { book.names.append(DefName(name: name, sheet: own, node: XNode("definedName"), f: f)); return }
            let was = book.names[k].name
            book.names[k].name = name; book.names[k].sheet = own; book.names[k].f = f
            if was != name { rename(was, name) }
        }
        return nil
    }
    private func rename(_ was: String, _ now: String) {
        let w = was.lowercased()
        func swap(_ l: [Tok]) -> [Tok]? {
            var hit = false
            let q = l.map { t -> Tok in if case .name(let s, let x) = t, x.lowercased() == w { hit = true; return .name(s, now) }; return t }
            return hit ? q : nil
        }
        formulas { _, _, f in swap(f.toks).map { l -> Formula in if let a = f.area { let g = Formula(l, area: a); g.cm = f.cm; return g }; return Formula.of(l) } }
        chartFormulas { f in swap(f.toks).map { Formula.of($0) } }
        for i in book.names.indices { if let f = book.names[i].f, let l = swap(f.toks) { book.names[i].f = Formula.of(l) } }
    }
    func dropName(_ i: Int) {
        guard book.names.indices.contains(i) else { return }
        edit("Удалить имя", all: true) { book.names.remove(at: i) }
    }
    /// Что случится, если имя убрать
    func dropText(_ n: String) -> String {
        let l = uses(n)
        if l.isEmpty { return T("Формулы им не пользуются. Сами ячейки не удаляются.") }
        return Tf("Им пользуются формулы: %@. В них появится ошибка #ИМЯ?. Сами ячейки не удаляются.", l.prefix(4).joined(separator: ", ") + (l.count > 4 ? "… (" + String(l.count) + ")" : ""))
    }
    func goName(_ i: Int) {
        guard book.names.indices.contains(i), let f = book.names[i].f, let q = book.engine.sources(f, sheet, Pos(0, 0)).first else { note = T("Это имя указывает не на ячейки"); NSSound.beep(); return }
        if let k = book.sheets.firstIndex(where: { $0 === q.sheet }) { open(k) }
        select([sheet.d.grown(q.area)], q.area.start)
        grid?.reveal(q.area.start)
    }
    /// Каждый столбец таблицы получает имя своего заголовка
    func namesFromHeads() {
        let s = sheet, a = area.one ? block(active) : area
        guard a.high > 1, !a.wholeCols else { note = T("Выделите таблицу вместе с заголовками"); NSSound.beep(); return }
        var l: [(String, Area)] = []
        for c in a.c0...a.c1 {
            guard let t = s.d.cell(a.r0, c)?.v.string else { continue }
            var n = t.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: "[^\\p{L}\\p{N}_.]+", with: "_", options: .regularExpression).trimmingCharacters(in: CharacterSet(charactersIn: "_"))
            if !Editor.goodName(n) { n = "_" + n }
            guard Editor.goodName(n), n != "_", !l.contains(where: { $0.0.lowercased() == n.lowercased() }), book.name(n, s.name) == nil else { continue }
            l.append((n, Area(a.r0 + 1, c, a.r1, c)))
        }
        guard !l.isEmpty else { note = T("Новых имён не получилось: в первой строке нет подходящих заголовков или такие имена уже есть"); NSSound.beep(); return }
        edit("Имена из заголовков", all: true) {
            for (n, q) in l { if let f = try? Formula.read(ChartSpec.address(s, q), Pos(0, 0), loc: false) { book.names.append(DefName(name: n, sheet: nil, node: XNode("definedName"), f: f)) } }
        }
        note = Tf("Готовы имена: %@", l.map { $0.0 }.joined(separator: ", "))
    }
    func typeName(_ n: String) {
        guard let g = grid else { return }
        if let x = g.editor { x.insert(x.text.string.isEmpty ? "=" + n : n) } else { g.begin("=" + n) }
        g.editor?.focus()
        g.editor?.end()
    }
}

struct NamesView: View {
    @ObservedObject var e: Editor
    let close: () -> Void
    @State private var pick: Int?
    @State private var name = ""
    @State private var text = ""
    @State private var own = false
    @State private var wrong = ""
    @State private var doomed: Int?                    // имя, про удаление которого идёт вопрос
    init(e: Editor, close: @escaping () -> Void) {
        self.e = e; self.close = close
        _text = State(initialValue: NamesView.here(e))
    }
    static func open(_ e: Editor) { Modal.show(e, 560) { shut in NamesView(e: e, close: shut) } }
    /// Адрес выделенного на языке программы
    private static func here(_ e: Editor) -> String { (try? Formula.read(ChartSpec.address(e.sheet, e.area), Pos(0, 0), loc: false)).map { "=" + $0.text(Pos(0, 0), .local) } ?? "" }
    private func fresh() { pick = nil; name = ""; text = NamesView.here(e); own = false; wrong = ""; doomed = nil }
    private func take(_ q: (i: Int, n: DefName)) { pick = q.i; name = q.n.name; text = e.nameText(q.n); own = q.n.sheet != nil; wrong = ""; doomed = nil }
    private func save() {
        let scope = own ? (pick.flatMap { e.book.names.indices.contains($0) ? e.book.names[$0].sheet : nil } ?? e.sheet.name) : nil
        if let w = e.putName(pick, name, text, scope) { wrong = w } else { fresh() }
    }
    private func row(_ q: (i: Int, n: DefName)) -> some View {
        let on = pick == q.i
        return Button { take(q) } label: {
            HStack(spacing: 8) {
                Sym("tag.fill").font(.system(size: 10)).foregroundColor(Tint.orange)
                Text(q.n.name).font(.system(size: 12, weight: .semibold)).lineLimit(1).frame(width: 150, alignment: .leading)
                Text(e.nameText(q.n)).font(.system(size: 12)).foregroundColor(.secondary).lineLimit(1).truncationMode(.middle)
                Spacer(minLength: 0)
                if let s = q.n.sheet { Text(Tf("только «%@»", s)).font(.system(size: 10.5)).foregroundColor(Tint.violet).lineLimit(1) }
            }.padding(.horizontal, 8).frame(height: 25).background(RoundedRectangle(cornerRadius: 6).fill(on ? Tint.orange.opacity(0.16) : Color.clear)).contentShape(Rectangle())
        }.buttonStyle(.plain)
    }
    var body: some View {
        let l = e.ownNames
        VStack(alignment: .leading, spacing: 10) {
            HStack { Sym("tag.fill").foregroundColor(Tint.orange); Text(T("Имена")).font(.system(size: 14, weight: .bold)); Spacer(); Button(T("Из заголовков таблицы")) { e.namesFromHeads(); fresh() }.controlSize(.small) }
            ScrollView {
                VStack(spacing: 1) {
                    if l.isEmpty { Text(T("Имён пока нет. Назовите область, и в формуле вместо адреса можно будет писать слово: =СУММ(Продажи)")).font(.system(size: 12)).foregroundColor(.secondary).frame(maxWidth: .infinity, alignment: .leading).padding(8) }
                    ForEach(l, id: \.i) { q in row(q) }
                }.padding(4)
            }.frame(height: doomed == nil ? 210 : 126).background(RoundedRectangle(cornerRadius: 8).fill(Theme.card)).overlay(RoundedRectangle(cornerRadius: 8).stroke(Theme.line, lineWidth: 0.75))
            Text(T(pick == nil ? "Новое имя" : "Правка имени")).font(.system(size: 12, weight: .semibold))
            HStack { Text(T("Имя")).frame(width: 74, alignment: .leading); TextField(T("Продажи"), text: $name).textFieldStyle(.roundedBorder) }
            HStack { Text(T("Означает")).frame(width: 74, alignment: .leading); TextField("=", text: $text).textFieldStyle(.roundedBorder) }
            Toggle(T("Только на этом листе"), isOn: $own)
            Text(wrong.isEmpty ? " " : wrong).font(.system(size: 11)).foregroundColor(Tint.red).lineLimit(1)
            if let i = doomed, e.book.names.indices.contains(i) {
                HStack(alignment: .top, spacing: 9) {
                    Sym("exclamationmark.triangle.fill").foregroundColor(Tint.red)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(Tf("Удалить имя «%@»?", e.book.names[i].name)).font(.system(size: 12, weight: .semibold))
                        Text(e.dropText(e.book.names[i].name)).font(.system(size: 11.5)).fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 8)
                    Button(T("Не удалять")) { doomed = nil }
                    Button(T("Удалить")) { e.dropName(i); fresh() }
                }.padding(10).background(RoundedRectangle(cornerRadius: 8).fill(Tint.red.opacity(0.1))).overlay(RoundedRectangle(cornerRadius: 8).stroke(Tint.red.opacity(0.45), lineWidth: 1))
            }
            HStack {
                if let i = pick {
                    Button(T("Удалить…")) { doomed = i }
                    Button(T("Перейти")) { close(); e.goName(i) }
                    Button(T("Новое")) { fresh() }
                }
                Spacer()
                Button(T("Закрыть")) { close() }.keyboardShortcut(.cancelAction)
                Button(T(pick == nil ? "Добавить" : "Сохранить")) { save() }.keyboardShortcut(.defaultAction).disabled(name.isEmpty || text.isEmpty)
            }
        }.font(.system(size: 12)).padding(16).frame(width: 560)
    }
}
