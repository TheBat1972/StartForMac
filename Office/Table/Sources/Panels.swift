// Панель фильтра и окно поиска.
import AppKit
import SwiftUI

/// Список значений столбца с галочками, условие и сортировка
struct FilterPanel: View {
    let e: Editor, sheet: Sheet, filter: Filter, col: Int, close: () -> Void
    private struct Item: Identifiable { let id: Int, text: String, n: Int }
    @State private var items: [Item] = []
    @State private var blanks = 0
    @State private var off: Set<String> = []           // снятые галочки
    @State private var noBlank = false
    @State private var find = ""
    @State private var op = "contains"
    @State private var value = ""
    @State private var odd = false
    @State private var fills: [Tone] = []
    @State private var inks: [Tone] = []
    @State private var lift = false                    // цвет не отбирает, а поднимает строки наверх
    private struct Tone: Identifiable { let id: String, hex: String?, n: Int }
    init(e: Editor, sheet: Sheet, filter: Filter, col: Int, close: @escaping () -> Void) { self.e = e; self.sheet = sheet; self.filter = filter; self.col = col; self.close = close }

    private static let ops = [("contains", "содержит"), ("lacks", "не содержит"), ("begins", "начинается с"), ("ends", "заканчивается на"), ("=", "равно"), ("<>", "не равно"), (">", "больше"), (">=", "не меньше"), ("<", "меньше"), ("<=", "не больше")]
    private var seen: [Item] { find.isEmpty ? items : items.filter { $0.text.localizedCaseInsensitiveContains(find) } }

    private func load() {
        let c = e.choices(sheet, filter, col)
        items = c.list.enumerated().map { Item(id: $0.offset, text: $0.element.text, n: $0.element.n) }
        blanks = c.blanks
        func list(_ font: Bool) -> [Tone] { let l = e.tones(sheet, filter, col, font: font); return l.count > 1 ? l.map { Tone(id: $0.hex ?? "", hex: $0.hex, n: $0.n) } : [] }
        fills = list(false); inks = list(true)
        switch filter.rules[col] {
        case .values(let s, let b)?:
            let low = Set(s.map { $0.lowercased() })
            off = Set(items.map { $0.text }.filter { !low.contains($0.lowercased()) }); noBlank = !b
        case .test(let l, _)?:
            if let f = l.first {
                let v = f.v
                if f.op == "=" || f.op == "<>", v.contains("*") {
                    let a = v.hasPrefix("*"), z = v.hasSuffix("*")
                    op = a && z ? (f.op == "=" ? "contains" : "lacks") : (z ? "begins" : "ends"); value = v.replacingOccurrences(of: "*", with: "")
                } else { op = f.op; value = Double(v).map { NumFmt.general($0) } ?? v }
            }
        case .raw?: odd = true
        case .tone?: break
        case nil: break
        }
    }
    private func apply() {
        var r: Filter.Rule?
        if !value.trimmingCharacters(in: .whitespaces).isEmpty {
            let v = value.trimmingCharacters(in: .whitespaces)
            switch op {
            case "contains": r = .test([(op: "=", v: "*" + v + "*")], and: false)
            case "lacks": r = .test([(op: "<>", v: "*" + v + "*")], and: false)
            case "begins": r = .test([(op: "=", v: v + "*")], and: false)
            case "ends": r = .test([(op: "=", v: "*" + v)], and: false)
            default: r = .test([(op: op, v: Typed.read(v)?.value.number.map { SheetWriter.num($0) } ?? v)], and: false)
            }
        } else {
            // При поиске остаётся только найденное с галочками
            let on = seen.filter { !off.contains($0.text) }.map { $0.text }
            if !find.isEmpty { r = .values(Set(on), blank: false) } else if !off.isEmpty || noBlank { r = .values(Set(on), blank: blanks > 0 && !noBlank) }
        }
        close()
        e.filter(sheet, filter.table, col, r)
    }
    private func row(_ t: String, _ n: Int, _ on: Bool, _ f: @escaping () -> Void) -> some View {
        Button(action: f) {
            HStack(spacing: 7) {
                Image(systemName: on ? "checkmark.square.fill" : "square").foregroundColor(on ? Tint.green : .secondary).font(.system(size: 13))
                Text(t).font(.system(size: 12)).lineLimit(1).truncationMode(.tail)
                Spacer(minLength: 4)
                Text(String(n)).font(.system(size: 10.5).monospacedDigit()).foregroundColor(.secondary)
            }.padding(.horizontal, 8).frame(height: 22).contentShape(Rectangle())
        }.buttonStyle(RibbonButton(tint: Tint.green))
    }
    private func sort(_ up: Bool) { let p = Pos(sheet.active.r, filter.area.c0 + col); close(); e.select([Area(Pos(filter.area.r0, p.c))], Pos(filter.area.r0, p.c), show: false); e.sort(up: up) }

    private func on(_ t: Tone, _ font: Bool) -> Bool { if case .tone(let d, let f)? = filter.rules[col], f == font { return e.hex(dxf: d, font) == t.hex }; return false }
    private func strip(_ title: String, _ l: [Tone], _ font: Bool) -> some View {
        HStack(spacing: 6) {
            Text(title).font(.system(size: 11)).foregroundColor(.secondary).frame(width: 44, alignment: .leading)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 5) { ForEach(l) { t in
                    let c = Color(nsColor: (t.hex.flatMap { RGBA(hex: $0) } ?? .white).ns), now = on(t, font)
                    Button { close(); if lift { e.lift(sheet, filter, col, tone: t.hex, font: font) } else { e.filter(sheet, filter.table, col, tone: t.hex, font: font) } } label: {
                        ZStack {
                            RoundedRectangle(cornerRadius: 5).fill(font ? Color.white : c)
                            if font { Text("А").font(.system(size: 13, weight: .bold)).foregroundColor(c) } else if t.hex == nil { Path { p in p.move(to: CGPoint(x: 3, y: 19)); p.addLine(to: CGPoint(x: 25, y: 3)) }.stroke(Color.red.opacity(0.7), lineWidth: 1.2) }
                        }.frame(width: 28, height: 22).overlay(RoundedRectangle(cornerRadius: 5).stroke(now ? Tint.green : Color.primary.opacity(0.25), lineWidth: now ? 2.5 : 1)).padding(1.5)
                    }.buttonStyle(.plain).help((t.hex == nil ? T("Без заливки") : "#" + (t.hex ?? "")) + " · " + String(t.n))
                } }
            }
        }
    }
    @ViewBuilder private var colors: some View {
        if !fills.isEmpty || !inks.isEmpty {
            HStack {
                Text(T("По цвету")).font(.system(size: 12, weight: .semibold))
                Spacer()
                Picker("", selection: $lift) { Text(T("Отобрать")).tag(false); Text(T("Поднять наверх")).tag(true) }.pickerStyle(.segmented).labelsHidden().fixedSize().controlSize(.small)
            }
            if !fills.isEmpty { strip(T("Ячейка"), fills, false) }
            if !inks.isEmpty { strip(T("Текст"), inks, true) }
            Divider()
        }
    }
    var body: some View {
        let l = seen, all = l.allSatisfy { !off.contains($0.text) } && (!find.isEmpty || !noBlank || blanks == 0)
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 4) {
                Small(icon: "arrow.down", help: T("Сортировка по возрастанию"), text: T("По возрастанию"), tint: Tint.blue) { sort(true) }
                Small(icon: "arrow.up", help: T("Сортировка по убыванию"), text: T("По убыванию"), tint: Tint.blue) { sort(false) }
            }
            Divider()
            colors
            HStack(spacing: 5) {
                Picker("", selection: $op) { ForEach(FilterPanel.ops, id: \.0) { Text(T($0.1)).tag($0.0) } }.labelsHidden().frame(width: 128)
                TextField(T("условие"), text: $value).textFieldStyle(.roundedBorder).onSubmit { apply() }
            }.controlSize(.small)
            HStack(spacing: 6) { Image(systemName: "magnifyingglass").foregroundColor(.secondary); TextField(T("Найти в списке"), text: $find).textFieldStyle(.roundedBorder).onSubmit { apply() } }.controlSize(.small)
            VStack(spacing: 0) {
                row(T("Выбрать всё"), l.reduce(0) { $0 + $1.n } + (find.isEmpty ? blanks : 0), all) { if all { off.formUnion(l.map { $0.text }); if find.isEmpty { noBlank = true } } else { off.subtract(l.map { $0.text }); if find.isEmpty { noBlank = false } } }
                Divider()
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(l) { i in row(i.text, i.n, !off.contains(i.text)) { if off.contains(i.text) { off.remove(i.text) } else { off.insert(i.text) } } }
                        if blanks > 0, find.isEmpty { row(T("(Пустые)"), blanks, !noBlank) { noBlank.toggle() } }
                    }
                }.frame(height: 210)
            }.overlay(RoundedRectangle(cornerRadius: 6).stroke(Theme.line)).disabled(!value.isEmpty).opacity(value.isEmpty ? 1 : 0.45)
            if odd { Text(T("Здесь стоит особый фильтр Excel. Он сохранится, пока вы не примените свой.")).font(.system(size: 10.5)).foregroundColor(.secondary).fixedSize(horizontal: false, vertical: true) }
            HStack {
                Button(T("Сбросить")) { close(); e.filter(sheet, filter.table, col, nil) }.disabled(filter.rules[col] == nil)
                Spacer()
                Button(T("Применить")) { apply() }.keyboardShortcut(.defaultAction)
            }
            Divider()
            Small(icon: "line.3.horizontal.decrease.circle", help: T("Стрелки пропадут, скрытые строки вернутся"), text: T("Убрать фильтр совсем"), tint: Tint.red) { close(); e.removeFilter(sheet, filter.table) }
        }.padding(12).frame(width: 290).onAppear { load() }
    }
}

// MARK: - Поиск

final class FindModel: ObservableObject {
    @Published var query = "" { didSet { if oldValue != query { scan() } } }
    @Published var new = ""
    @Published var cased = Habit.flag("find.cased", false) { didSet { Habit.set("find.cased", cased); scan() } }
    @Published var whole = Habit.flag("find.whole", false) { didSet { Habit.set("find.whole", whole); scan() } }
    @Published var book = Habit.flag("find.book", false) { didSet { Habit.set("find.book", book); scan() } }
    @Published private(set) var hits: [(s: Sheet, p: Pos)] = []
    @Published private(set) var at = -1
    @Published private(set) var fixed = 0
    private var seen = 0
    weak var e: Editor? { didSet { scan() } }

    private static func plain(_ s: String) -> String { s.replacingOccurrences(of: "ё", with: "е").replacingOccurrences(of: "Ё", with: "Е").replacingOccurrences(of: "\u{A0}", with: " ") }
    private func fits(_ t: String) -> Bool {
        let a = FindModel.plain(t), q = FindModel.plain(query)
        if whole { return cased ? a == q : a.caseInsensitiveCompare(q) == .orderedSame }
        return a.range(of: q, options: cased ? [] : [.caseInsensitive]) != nil
    }
    /// Ищет и в том, что видно, и в формулах
    func scan() {
        fixed = 0; at = -1; hits = []
        guard let e = e, !query.isEmpty else { return }
        seen = e.edits
        var out: [(s: Sheet, p: Pos)] = []
        for s in book ? e.book.sheets.filter({ !$0.hidden }) : [e.sheet] {
            for r in s.d.rows.indices where !s.d.rows[r].hidden { for x in s.d.rows[r].cells where !x.blank {
                let c = Int(x.c)
                if x.v.string.map(fits) ?? false || fits(e.shown(s, r, c)) || (x.f != nil && fits(e.source(s, Pos(r, c)))) { out.append((s: s, p: Pos(r, c))) }
                if out.count >= 100_000 { hits = out; return }
            } }
        }
        hits = out
    }
    func step(_ d: Int) {
        guard let e = e else { return }
        if seen != e.edits { let k = fixed; scan(); fixed = k }
        guard !hits.isEmpty else { NSSound.beep(); return }
        if at < 0 {
            // Первое найденное — дальше от курсора
            let p = e.active
            at = hits.firstIndex { $0.s === e.sheet && ($0.p.r, $0.p.c) >= (p.r, p.c) } ?? 0
        } else { at = (at + d + hits.count) % hits.count }
        let h = hits[at]
        if let i = e.book.sheets.firstIndex(where: { $0 === h.s }) { e.open(i) }
        e.go(h.p)
    }
    private func swapped(_ e: Editor, _ h: (s: Sheet, p: Pos)) -> String? {
        let t = e.source(h.s, h.p)
        if whole { return fits(t) ? new : nil }
        let r = t.replacingOccurrences(of: query, with: new, options: cased ? [] : [.caseInsensitive])
        return r == t ? nil : r
    }
    func replace(all: Bool) {
        guard let e = e, !hits.isEmpty else { NSSound.beep(); return }
        if !all {
            if at < 0 { step(1); return }
            let i = at
            if let t = swapped(e, hits[i]) { try? e.enter(t, hits[i].s, hits[i].p); let k = fixed + 1; scan(); fixed = k }
            if !hits.isEmpty { at = min(i, hits.count) - 1; if at < 0 { at = hits.count - 1 }; step(1) }
            return
        }
        var n = 0
        e.together("Заменить везде") {
        for h in hits { if let t = swapped(e, h), (try? e.enter(t, h.s, h.p)) != nil { n += 1 } }
        }
        scan(); fixed = n
    }
}

struct FindView: View {
    @ObservedObject var m: FindModel
    @FocusState private var typing: Bool
    init(m: FindModel) { self.m = m }
    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 7) {
                Sym("magnifyingglass").foregroundColor(Tint.blue).frame(width: 18)
                TextField(T("Найти"), text: $m.query).textFieldStyle(.roundedBorder).focused($typing).onSubmit { m.step(1) }
                Small(icon: "chevron.up", help: T("Найти предыдущее"), tint: Tint.blue) { m.step(-1) }.disabled(m.hits.isEmpty)
                Small(icon: "chevron.down", help: T("Найти следующее"), tint: Tint.blue) { m.step(1) }.disabled(m.hits.isEmpty)
            }
            HStack(spacing: 7) { Sym("arrow.2.squarepath").foregroundColor(Tint.green).frame(width: 18); TextField(T("Заменить на"), text: $m.new).textFieldStyle(.roundedBorder) }
            HStack(spacing: 12) { Toggle(T("С учётом регистра"), isOn: $m.cased); Toggle(T("Ячейка целиком"), isOn: $m.whole); Toggle(T("Во всей книге"), isOn: $m.book) }.toggleStyle(.checkbox).font(.system(size: 11.5))
            HStack(spacing: 8) { Button(T("Заменить")) { m.replace(all: false) }; Button(T("Заменить везде")) { m.replace(all: true) }; Spacer() }.disabled(m.hits.isEmpty)
            HStack {
                if !m.query.isEmpty { Text(m.hits.isEmpty ? T("Не найдено") : (m.at < 0 ? "–" : String(m.at + 1)) + " / " + String(m.hits.count)).font(.system(size: 11.5, weight: .semibold)).foregroundColor(m.hits.isEmpty ? Tint.red : .secondary) }
                Spacer()
                if m.fixed > 0 { Text(Tf("Заменено: %@", String(m.fixed))).font(.system(size: 11.5)).foregroundColor(Tint.green) }
            }
        }.padding(14).frame(width: 400).onAppear { typing = true }
    }
}

final class FindPanel: NSObject {
    private static let shared = FindPanel()
    private var window: NSPanel?
    private let model = FindModel()
    static func open(_ e: Editor) {
        let s = shared
        if s.window == nil {
            let w = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 400, height: 190), styleMask: [.titled, .closable, .utilityWindow], backing: .buffered, defer: false)
            w.isReleasedWhenClosed = false; w.isFloatingPanel = true; w.hidesOnDeactivate = true
            w.contentView = NSHostingView(rootView: LangRefresh { FindView(m: s.model) })
            s.window = w
        }
        s.window?.title = T("Найти и заменить")
        s.model.e = e
        if let h = e.grid?.window?.frame, let w = s.window, !w.isVisible { w.setFrameTopLeftPoint(NSPoint(x: h.maxX - 430, y: h.maxY - 180)) }
        s.window?.makeKeyAndOrderFront(nil)
    }
    static func step(_ e: Editor, _ d: Int) { if shared.model.e !== e || shared.model.query.isEmpty { open(e) } else { shared.model.step(d) } }
}
