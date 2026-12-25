// Панель сводной справа от листа: поля, четыре места для них, итоги. Поля перетаскиваются мышью или отмечаются галочкой.
import AppKit
import SwiftUI
import UniformTypeIdentifiers

extension PivotZone {
    var title: String { switch self { case .filters: return "Фильтры"; case .cols: return "Столбцы"; case .rows: return "Строки"; case .values: return "Значения" } }
    var icon: String { switch self { case .filters: return "line.3.horizontal.decrease.circle.fill"; case .cols: return "rectangle.split.3x1.fill"; case .rows: return "rectangle.split.1x2.fill"; case .values: return "sum" } }
    var tint: Color { switch self { case .filters: return Tint.orange; case .cols: return Tint.violet; case .rows: return Tint.blue; case .values: return Tint.green } }
}

private struct PivotLineField: View {
    let hint: String, value: String, set: (String) -> Void
    @State private var text: String
    init(_ h: String, _ v: String, _ f: @escaping (String) -> Void) { hint = h; value = v; set = f; _text = State(initialValue: v) }
    var body: some View { TextField(hint, text: $text).textFieldStyle(.roundedBorder).font(.system(size: 11.5)).onSubmit { if text != value { set(text) } } }
}

struct PivotPane: View {
    @ObservedObject var e: Editor
    @State private var over: PivotZone?
    @State private var pick: String?                   // у какого поля открыт выбор значений
    init(e: Editor) { self.e = e }

    private struct Field: Identifiable { let id: Int, name: String, number: Bool, date: Bool }
    private var fields: [Field] {
        guard let p = e.pivot, let s = try? e.book.pivotSource(p) else { return [] }
        return s.heads.indices.map { i in
            let code = s.code(i, e.book.styles)
            var num = false
            for r in (s.area.r0 + 1)...min(s.area.r1, s.area.r0 + 50) { if let v = s.sheet.d.cell(r, s.area.c0 + i)?.v, !v.isEmpty { num = v.number != nil; break } }
            return Field(id: i, name: s.heads[i], number: num, date: NumFmt.of(code).isDate)
        }
    }
    private func card<V: View>(_ title: String, _ icon: String, _ tint: Color, @ViewBuilder _ make: () -> V) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 7) { Sym(icon).foregroundColor(tint).frame(width: 18); Text(title).font(.system(size: 12, weight: .semibold)); Spacer(minLength: 0) }
            make()
        }.padding(10).frame(maxWidth: .infinity, alignment: .leading).background(RoundedRectangle(cornerRadius: 9).fill(Theme.card)).overlay(RoundedRectangle(cornerRadius: 9).stroke(Theme.line, lineWidth: 0.75))
    }

    var body: some View {
        ScrollView(.vertical) {
            if let p = e.pivot {
                VStack(alignment: .leading, spacing: 9) {
                    HStack(spacing: 6) {
                        Sym("tablecells.badge.ellipsis").foregroundColor(Tint.teal); Text(p.name).font(.system(size: 13, weight: .bold)).lineLimit(1); Spacer()
                        Button { e.refreshPivots() } label: { Sym("arrow.clockwise").foregroundColor(Tint.teal) }.buttonStyle(.plain).help(Keys.help(T("Обновить сводные")))
                        Button { e.dropPivot() } label: { Sym("trash").foregroundColor(Tint.red) }.buttonStyle(.plain).help(T("Удалить сводную"))
                    }
                    if p.odd { notice(T("В этой сводной есть то, что умеет только Excel. Здесь она показывается как есть и в файле останется прежней.")) }
                    else if p.foreign {
                        notice(T("Эта сводная разложена иначе. Чтобы менять её здесь, переведите её в табличный вид: у каждого поля будет свой столбец."))
                        Button(T("Перевести в табличный вид")) { e.changePivot("Вид сводной") { $0.foreign = false } }.controlSize(.small)
                    } else { settings(p) }
                }.padding(10)
            }
        }.frame(width: 268).background(Theme.side)
    }
    private func notice(_ t: String) -> some View { Text(t).font(.system(size: 11.5)).foregroundColor(.secondary).fixedSize(horizontal: false, vertical: true) }

    @ViewBuilder private func settings(_ p: Pivot) -> some View {
        let l = fields, from = address(p)
        card(T("Поля"), "list.bullet", Tint.teal) {
            PivotLineField("A1:D10", from) { e.setPivotSource($0) }.id("s" + from).help(T("Из каких ячеек берутся данные. Впишите другую область и нажмите ⏎"))
            ForEach(l) { f in row(f, p) }
            if l.isEmpty { notice(T("Исходные данные сводной не найдены")) }
        }
        ForEach(PivotZone.allCases, id: \.self) { z in zone(z, p) }
        card(T("Итоги"), "sum", Tint.steel) {
            Toggle(T("Общий итог внизу"), isOn: Binding(get: { p.grandRow }, set: { v in e.changePivot("Итоги сводной") { $0.grandRow = v } }))
            Toggle(T("Общий итог справа"), isOn: Binding(get: { p.grandCol }, set: { v in e.changePivot("Итоги сводной") { $0.grandCol = v } }))
            Toggle(T("Промежуточные итоги"), isOn: Binding(get: { p.subtotals }, set: { v in e.changePivot("Итоги сводной") { $0.subtotals = v } }))
        }.font(.system(size: 11.5))
        notice(T("Двойной щелчок по числу открывает строки, из которых оно сложилось. Сводная пересчитывается сама, когда меняются данные."))
    }
    private func address(_ p: Pivot) -> String {
        guard p.source.contains("!"), let q = e.book.pivotArea(p) else { return p.source }
        return q.sheet.name + "!" + q.area.text
    }

    // MARK: Список полей

    private func row(_ f: Field, _ p: Pivot) -> some View {
        let on = p.uses(f.name)
        return HStack(spacing: 6) {
            Button { toggle(f, on) } label: {
                HStack(spacing: 6) {
                    Image(systemName: on ? "checkmark.square.fill" : "square").foregroundColor(on ? Tint.teal : .secondary)
                    Sym(f.date ? "calendar" : (f.number ? "number" : "textformat")).font(.system(size: 10.5)).foregroundColor(.secondary).frame(width: 14)
                    Text(f.name).font(.system(size: 12)).lineLimit(1)
                }
            }.buttonStyle(.plain)
            Spacer(minLength: 0)
            Menu { ForEach(PivotZone.allCases, id: \.self) { z in Button(T(z.title)) { add(f, z) } } } label: { Image(systemName: "plus.circle") }
                .menuStyle(.borderlessButton).menuIndicator(.hidden).frame(width: 20).help(T("Куда поставить поле"))
        }
        .contentShape(Rectangle())
        .onDrag { NSItemProvider(object: ("||" + f.name) as NSString) }
    }
    private func toggle(_ f: Field, _ on: Bool) {
        if on {
            e.changePivot("Поля сводной") { p in
                _ = p.take(f.name)
                for i in p.values.indices.reversed() where p.values[i].name == f.name { p.dropValue(i) }
            }
        } else { add(f, f.number && !f.date ? .values : .rows) }
    }
    private func fn(_ f: Field) -> PivotFn { f.number && !f.date ? PivotFn.usual(f.name) : .count }
    private func add(_ f: Field, _ z: PivotZone) { let k = fn(f); e.changePivot("Поля сводной") { $0.put(f.name, z, fn: k) } }

    // MARK: Места

    private func zone(_ z: PivotZone, _ p: Pivot) -> some View {
        card(T(z.title), z.icon, z.tint) {
            if z == .values { ForEach(p.values.indices, id: \.self) { i in valueChip(i, p.values[i], p) } } else { ForEach(Array(p.axes(z).enumerated()), id: \.element.name) { i, a in axisChip(z, i, a, p) } }
            Text(T("Перетащите поле сюда")).font(.system(size: 10.5)).foregroundColor(over == z ? z.tint : Color.secondary.opacity(0.7)).frame(maxWidth: .infinity, minHeight: 20)
                .background(RoundedRectangle(cornerRadius: 6).strokeBorder(style: StrokeStyle(lineWidth: over == z ? 1.5 : 0.75, dash: [4, 3])).foregroundColor(over == z ? z.tint : Color.secondary.opacity(0.35)))
        }
        .onDrop(of: [UTType.plainText], isTargeted: Binding(get: { over == z }, set: { v in over = v ? z : (over == z ? nil : over) })) { l in drop(l, z, nil) }
    }
    /// Поле в пути: «место|номер|имя», из списка полей — без места
    private func drop(_ l: [NSItemProvider], _ z: PivotZone, _ at: Int?) -> Bool {
        guard let x = l.first, x.canLoadObject(ofClass: NSString.self) else { return false }
        _ = x.loadObject(ofClass: NSString.self) { q, _ in
            guard let t = (q as? NSString).map({ $0 as String }) else { return }
            DispatchQueue.main.async { land(t, z, at) }
        }
        return true
    }
    private func land(_ t: String, _ z: PivotZone, _ at: Int?) {
        let w = t.split(separator: "|", maxSplits: 2, omittingEmptySubsequences: false).map(String.init)
        guard w.count == 3, let f = fields.first(where: { $0.name == w[2] }) else { return }
        let from = PivotZone(rawValue: w[0]), i = Int(w[1]), k = fn(f)
        e.changePivot("Поля сводной") { p in
            if from == .values, let j = i, p.values.indices.contains(j) {
                if z == .values { let v = p.values.remove(at: j); p.values.insert(v, at: min(at ?? p.values.count, p.values.count)); return }
                p.dropValue(j)
            }
            // Поле из строк, попав в значения, уходит со своего места
            if z == .values, let g = from, g != .values { _ = p.take(f.name) }
            p.put(f.name, z, at: at, fn: k)
        }
    }

    private func chip<V: View>(_ title: String, _ sub: String, _ tint: Color, _ carry: String, _ z: PivotZone, _ i: Int, @ViewBuilder _ menu: () -> V) -> some View {
        HStack(spacing: 6) {
            Image(systemName: "line.3.horizontal").font(.system(size: 9)).foregroundColor(.secondary)
            VStack(alignment: .leading, spacing: 0) {
                Text(title).font(.system(size: 11.5, weight: .medium)).lineLimit(1)
                if !sub.isEmpty { Text(sub).font(.system(size: 10)).foregroundColor(.secondary).lineLimit(1) }
            }
            Spacer(minLength: 0)
            Menu { menu() } label: { Image(systemName: "chevron.down") }.menuStyle(.borderlessButton).menuIndicator(.hidden).frame(width: 18)
        }
        .padding(.horizontal, 7).padding(.vertical, 4)
        .background(RoundedRectangle(cornerRadius: 6).fill(tint.opacity(0.14))).overlay(RoundedRectangle(cornerRadius: 6).stroke(tint.opacity(0.35), lineWidth: 0.75))
        .contentShape(Rectangle())
        .onDrag { NSItemProvider(object: carry as NSString) }
        .onDrop(of: [UTType.plainText], isTargeted: nil) { l in drop(l, z, i) }
    }
    private func set(_ z: PivotZone, _ i: Int, _ name: String = "Поля сводной", _ f: @escaping (inout PivotAxis) -> Void) {
        e.changePivot(name) { p in var l = p.axes(z); if l.indices.contains(i) { f(&l[i]); p.setAxes(z, l) } }
    }
    private func axisChip(_ z: PivotZone, _ i: Int, _ a: PivotAxis, _ p: Pivot) -> some View {
        let date = fields.first { $0.name == a.name }?.date ?? false
        var sub: [String] = []
        if date, a.group != .none { sub.append(T(a.group.title)) }
        if let b = a.by, p.values.indices.contains(b) { sub.append(T(a.down ? "по итогу, от большего" : "по итогу, от меньшего")) } else if a.down { sub.append(T("по убыванию")) }
        if !a.hidden.isEmpty { sub.append(Tf("скрыто: %@", String(a.hidden.count))) }
        if z == .filters, a.hidden.isEmpty { sub.append(T("показаны все")) }
        return HStack(spacing: 4) {
            chip(a.name, sub.joined(separator: ", "), z.tint, z.rawValue + "|" + String(i) + "|" + a.name, z, i) {
                Button(T("Выбрать значения…")) { DispatchQueue.main.async { pick = z.rawValue + a.name } }
                Divider()
                if date { groups(z, i, a) }
                if z != .filters { orders(z, i, a, p) }
                moves(z, i, a.name, p.axes(z).count)
                Button(T("Убрать поле")) { e.changePivot("Поля сводной") { _ = $0.take(a.name) } }
            }
            PivotPick(e: e, axis: a, id: z.rawValue + a.name, now: $pick) { h in set(z, i, "Фильтр сводной") { $0.hidden = h } }
        }
    }
    @ViewBuilder private func groups(_ z: PivotZone, _ i: Int, _ a: PivotAxis) -> some View {
        ForEach(PivotGroup.allCases, id: \.self) { g in Button((a.group == g ? "✓ " : "") + T(g.title)) { set(z, i, "Группы дат") { $0.group = g; $0.hidden = [] } } }
        Divider()
    }
    @ViewBuilder private func orders(_ z: PivotZone, _ i: Int, _ a: PivotAxis, _ p: Pivot) -> some View {
        Button((a.by == nil && !a.down ? "✓ " : "") + T("По возрастанию")) { set(z, i, "Порядок") { $0.by = nil; $0.down = false } }
        Button((a.by == nil && a.down ? "✓ " : "") + T("По убыванию")) { set(z, i, "Порядок") { $0.by = nil; $0.down = true } }
        ForEach(p.values.indices, id: \.self) { k in
            Button((a.by == k && a.down ? "✓ " : "") + Tf("Сначала большие: %@", p.values[k].shown)) { set(z, i, "Порядок") { $0.by = k; $0.down = true } }
            Button((a.by == k && !a.down ? "✓ " : "") + Tf("Сначала маленькие: %@", p.values[k].shown)) { set(z, i, "Порядок") { $0.by = k; $0.down = false } }
        }
        Divider()
    }
    @ViewBuilder private func moves(_ z: PivotZone, _ i: Int, _ name: String, _ n: Int) -> some View {
        if i > 0 { Button(T("Выше")) { shift(z, i, -1) } }
        if i < n - 1 { Button(T("Ниже")) { shift(z, i, 1) } }
        if z != .values { ForEach(PivotZone.allCases.filter { $0 != z && $0 != .values }, id: \.self) { q in Button(Tf("В «%@»", T(q.title))) { e.changePivot("Поля сводной") { $0.put(name, q) } } } }
        Divider()
    }
    private func shift(_ z: PivotZone, _ i: Int, _ d: Int) {
        e.changePivot("Поля сводной") { p in
            if z == .values { p.values.swapAt(i, i + d) } else { var l = p.axes(z); l.swapAt(i, i + d); p.setAxes(z, l) }
        }
    }
    private func value(_ i: Int, _ f: @escaping (inout PivotValue) -> Void) { e.changePivot("Значения сводной") { if $0.values.indices.contains(i) { f(&$0.values[i]) } } }
    private func valueChip(_ i: Int, _ v: PivotValue, _ p: Pivot) -> some View {
        chip(v.shown, v.show == .normal ? T(v.fn.title) : T(v.fn.title) + ", " + T(v.show.title), Tint.green, "values|" + String(i) + "|" + v.name, .values, i) {
            ForEach(PivotFn.allCases, id: \.self) { k in Button((v.fn == k ? "✓ " : "") + T(k.title)) { value(i) { $0.fn = k; $0.title = nil } } }
            Divider()
            ForEach(PivotShow.allCases, id: \.self) { k in Button((v.show == k ? "✓ " : "") + T(k.title)) { value(i) { $0.show = k } } }
            Divider()
            Button(T("Переименовать…")) { rename(i, v) }
            moves(.values, i, v.name, p.values.count)
            Button(T("Убрать поле")) { e.changePivot("Поля сводной") { $0.dropValue(i) } }
        }
    }
    private func rename(_ i: Int, _ v: PivotValue) {
        let a = NSAlert(), f = NSTextField(frame: NSRect(x: 0, y: 0, width: 260, height: 24))
        f.stringValue = v.shown
        a.messageText = T("Название столбца со значениями"); a.accessoryView = f
        a.addButton(withTitle: T("Готово")); a.addButton(withTitle: T("Отмена"))
        a.window.initialFirstResponder = f
        guard a.runModal() == .alertFirstButtonReturn else { return }
        var t = f.stringValue.trimmingCharacters(in: .whitespaces)
        // Excel не разрешает называть значения так же, как сам столбец данных
        if fields.contains(where: { $0.name.lowercased() == t.lowercased() }) { t += " " }
        value(i) { $0.title = t.isEmpty ? nil : t }
    }
}

/// Кнопка с галочками: какие значения поля показывать
private struct PivotPick: View {
    let e: Editor, axis: PivotAxis, id: String
    @Binding var now: String?
    let set: (Set<String>) -> Void
    init(e: Editor, axis: PivotAxis, id: String, now: Binding<String?>, set: @escaping (Set<String>) -> Void) { self.e = e; self.axis = axis; self.id = id; _now = now; self.set = set }
    var body: some View {
        Button { now = id } label: {
            Image(systemName: axis.hidden.isEmpty ? "line.3.horizontal.decrease.circle" : "line.3.horizontal.decrease.circle.fill").foregroundColor(axis.hidden.isEmpty ? .secondary : Tint.orange)
        }.buttonStyle(.plain).help(T("Выбрать значения…"))
        .popover(isPresented: Binding(get: { now == id }, set: { v in if !v, now == id { now = nil } }), arrowEdge: .leading) {
            PivotChoice(e: e, axis: axis) { h in now = nil; if let q = h { set(q) } }
        }
    }
}
/// Список значений. done(nil) — отмена
private struct PivotChoice: View {
    let done: (Set<String>?) -> Void
    @State private var list: [(key: String, title: String)]
    @State private var off: Set<String>
    @State private var find = ""
    @State private var over: String?
    init(e: Editor, axis: PivotAxis, done: @escaping (Set<String>?) -> Void) {
        self.done = done
        _list = State(initialValue: e.pivot.map { e.book.pivotItems($0, axis) } ?? []); _off = State(initialValue: axis.hidden)
    }
    private var seen: [(key: String, title: String)] { find.isEmpty ? list : list.filter { $0.title.localizedCaseInsensitiveContains(find) } }
    private func row(_ key: String, _ title: String) -> some View {
        HStack(spacing: 6) {
            Toggle(title, isOn: Binding(get: { !off.contains(key) }, set: { v in if v { off.remove(key) } else { off.insert(key) } })).font(.system(size: 12)).lineLimit(1)
            Spacer(minLength: 0)
            Button { done(Set(list.map { $0.key }.filter { $0 != key })) } label: { Text(T("только")).font(.system(size: 10.5)).foregroundColor(Tint.blue) }
                .buttonStyle(.plain).opacity(over == key ? 1 : 0.45).help(T("Оставить только это значение"))
        }.frame(height: 20).contentShape(Rectangle()).onHover { v in if v { over = key } else if over == key { over = nil } }
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            TextField(T("Найти"), text: $find).textFieldStyle(.roundedBorder).font(.system(size: 12))
            HStack {
                Button(T("Все")) { for x in seen { off.remove(x.key) } }
                Button(T("Ничего")) { for x in seen { off.insert(x.key) } }
            }.controlSize(.small)
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 2) { ForEach(seen, id: \.key) { x in row(x.key, x.title) } }.frame(maxWidth: .infinity, alignment: .leading)
            }.frame(height: min(300, CGFloat(list.count) * 22 + 8))
            HStack { Spacer(); Button(T("Отмена")) { done(nil) }; Button(T("Показать")) { done(off) }.keyboardShortcut(.defaultAction).disabled(!list.contains { !off.contains($0.key) }) }
        }.padding(12).frame(width: 250)
    }
}
