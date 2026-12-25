// Сравнение двух книг: что вписано, убрано и изменено. Строки и столбцы сопоставляются по содержимому, а не по номерам.
import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct Change: Identifiable {
    enum Kind { case cell, formula, look, rowAdd, rowCut, colAdd, colCut, sheetAdd, sheetCut }
    let id: Int, kind: Kind, sheet: String, at: Area?, old: String, new: String
    var from: Pos? = nil                               // где это в другой книге
    /// Есть только в одной из книг
    var tint: NSColor {
        switch kind {
        case .rowAdd, .colAdd, .sheetAdd: return Tint.greenNS
        case .rowCut, .colCut, .sheetCut: return Tint.redNS
        case .look: return Tint.violetNS
        default: return Tint.orangeNS
        }
    }
    var icon: String {
        switch kind {
        case .rowAdd, .colAdd, .sheetAdd: return "plus.circle.fill"
        case .rowCut, .colCut, .sheetCut: return "minus.circle.fill"
        case .look: return "paintbrush.fill"
        case .formula: return "function"
        case .cell: return "pencil.circle.fill"
        }
    }
    var title: String {
        let p = at?.text ?? ""
        switch kind {
        case .cell: return p
        case .formula: return Tf("%@: формула", p)
        case .look: return Tf("%@: оформление", p)
        case .rowAdd: return Tf("Новая строка %@", at.map { String($0.r0 + 1) } ?? "")
        case .rowCut: return T("Убрана строка")
        case .colAdd: return Tf("Новый столбец %@", at.map { A1.col($0.c0) } ?? "")
        case .colCut: return T("Убран столбец")
        case .sheetAdd: return T("Новый лист")
        case .sheetCut: return T("Убран лист")
        }
    }
}

/// Сопоставление двух книг. mineNew — открытая книга новее той, с которой сравнивают
final class Differ {
    let mine: Book, other: Book, mineNew: Bool, looks: Bool, formulas: Bool
    private(set) var list: [Change] = [], cut = false
    static let most = 20_000
    init(_ a: Book, _ b: Book, mineNew: Bool, looks: Bool, formulas: Bool) { mine = a; other = b; self.mineNew = mineNew; self.looks = looks; self.formulas = formulas; run() }

    private func add(_ k: Change.Kind, _ s: String, _ at: Area?, mine m: String, other o: String, from: Pos? = nil) {
        if list.count >= Differ.most { cut = true; return }
        list.append(Change(id: list.count, kind: k, sheet: s, at: at, old: mineNew ? o : m, new: mineNew ? m : o, from: from))
    }
    private func words(_ b: Book, _ x: Cell?) -> String { x.map { NumFmt.of(b.styles.look(Int($0.s)).code).show($0.v).text.trimmingCharacters(in: .whitespaces) } ?? "" }
    /// Содержимое ячейки для сопоставления: значение без оформления
    private func key(_ x: Cell) -> Int {
        var h = Hasher()
        switch x.v {
        case .num(let n): h.combine(n)
        case .text(let t): h.combine(t.s)
        case .bool(let b): h.combine(b)
        case .err(let e): h.combine(e.text)
        case .empty: h.combine(0)
        }
        return h.finalize()
    }
    private func run() {
        let theirs = Dictionary(other.sheets.filter { !Book.isFold($0) }.map { ($0.name.lowercased(), $0) }, uniquingKeysWith: { a, _ in a })
        for s in mine.sheets where !Book.isFold(s) { if let t = theirs[s.name.lowercased()] { sheets(s, t) } else { add(mineNew ? .sheetAdd : .sheetCut, s.name, nil, mine: s.name, other: "") } }
        for t in other.sheets where !Book.isFold(t) && mine.sheet(t.name) == nil { add(mineNew ? .sheetCut : .sheetAdd, t.name, nil, mine: "", other: t.name) }
    }

    /// Пары по порядку: сначала одинаковые, потом похожие. nil с одной стороны — пары нет
    private func match(_ n: Int, _ m: Int, _ same: (Int, Int) -> Bool, _ like: (Int, Int) -> Double) -> [(a: Int?, b: Int?)] {
        var out: [(a: Int?, b: Int?)] = [], i = 0, j = 0, tail: [(a: Int?, b: Int?)] = []
        var n = n, m = m
        while i < n, j < m, same(i, j) { out.append((a: i, b: j)); i += 1; j += 1 }
        while n > i, m > j, same(n - 1, m - 1) { n -= 1; m -= 1; tail.append((a: n, b: m)) }
        let p = n - i, q = m - j
        if p == 0 || q == 0 || p * q > 6_000_000 {
            // Слишком много различий: дальше строка сравнивается со строкой
            let k = p == 0 || q == 0 ? 0 : min(p, q)
            for d in 0..<k { out.append((a: i + d, b: j + d)) }
            for d in k..<max(k, p) { out.append((a: i + d, b: nil)) }
            for d in k..<max(k, q) { out.append((a: nil, b: j + d)) }
            return out + tail.reversed()
        }
        // Лучшее общее сопоставление: таблица очков от конца к началу
        var best = [Float](repeating: 0, count: (p + 1) * (q + 1)), way = [UInt8](repeating: 0, count: (p + 1) * (q + 1))
        for x in stride(from: p - 1, through: 0, by: -1) { for y in stride(from: q - 1, through: 0, by: -1) {
            let w = q + 1, down = best[(x + 1) * w + y], right = best[x * w + y + 1]
            var top = down, k: UInt8 = 1
            if right > top { top = right; k = 2 }
            let s = same(i + x, j + y) ? 1.0 : like(i + x, j + y)
            if s > 0.34 { let v = best[(x + 1) * w + y + 1] + Float(s); if v >= top { top = v; k = 3 } }
            best[x * w + y] = top; way[x * w + y] = k
        } }
        var x = 0, y = 0
        while x < p, y < q {
            switch way[x * (q + 1) + y] {
            case 3: out.append((a: i + x, b: j + y)); x += 1; y += 1
            case 1: out.append((a: i + x, b: nil)); x += 1
            default: out.append((a: nil, b: j + y)); y += 1
            }
        }
        while x < p { out.append((a: i + x, b: nil)); x += 1 }
        while y < q { out.append((a: nil, b: j + y)); y += 1 }
        return out + tail.reversed()
    }
    private func sheets(_ s: Sheet, _ t: Sheet) {
        let a = s.d.used, b = t.d.used
        if a == nil, b == nil { return }
        let W1 = a.map { $0.c1 + 1 } ?? 0, W2 = b.map { $0.c1 + 1 } ?? 0, H1 = a.map { $0.r1 + 1 } ?? 0, H2 = b.map { $0.r1 + 1 } ?? 0
        // Столбцы: насколько совпадают наборы значений
        func columns(_ d: SheetData, _ w: Int) -> [Set<Int>] {
            var l = [Set<Int>](repeating: [], count: w)
            for r in d.rows.prefix(3000) { for x in r.cells where !x.v.isEmpty { l[Int(x.c)].insert(key(x)) } }
            return l
        }
        let c1 = columns(s.d, W1), c2 = columns(t.d, W2)
        func near(_ x: Int, _ y: Int) -> Double { let p = c1[x], q = c2[y]; if p.isEmpty && q.isEmpty { return 0.5 }; return p.isEmpty || q.isEmpty ? 0 : Double(p.intersection(q).count) / Double(max(p.count, q.count)) }
        let cols = match(W1, W2, { c1[$0] == c2[$1] && !c1[$0].isEmpty }, near)
        for q in cols {
            if let x = q.a, q.b == nil { if !c1[x].isEmpty { add(mineNew ? .colAdd : .colCut, s.name, Area(0, x, max(0, H1 - 1), x), mine: head(mine, s, x), other: "") } }
            if q.a == nil, let y = q.b, !c2[y].isEmpty { let after = cols.prefix { $0.b != y }.compactMap { $0.a }.last ?? 0; add(mineNew ? .colCut : .colAdd, s.name, mineNew ? nil : Area(Pos(0, min(maxCol - 1, after + 1))), mine: "", other: head(other, t, y)) }
        }
        var pair: [(a: Int, b: Int)] = []
        for q in cols { if let x = q.a, let y = q.b { pair.append((a: x, b: y)) } }
        var to = [Int](repeating: -1, count: W1), back = [Int](repeating: -1, count: W2)
        for (i, q) in pair.enumerated() { to[q.a] = i; back[q.b] = i }
        func rows(_ d: SheetData, _ h: Int, _ m: [Int]) -> [[(c: Int, k: Int)]] {
            var out: [[(c: Int, k: Int)]] = []
            for r in 0..<h {
                var l: [(c: Int, k: Int)] = []
                if r < d.rows.count { for x in d.rows[r].cells where !x.v.isEmpty { let c = Int(x.c); if c < m.count, m[c] >= 0 { l.append((c: m[c], k: key(x))) } } }
                l.sort { $0.c < $1.c }
                out.append(l)
            }
            return out
        }
        let r1 = rows(s.d, H1, to), r2 = rows(t.d, H2, back)
        func same(_ x: Int, _ y: Int) -> Bool { let p = r1[x], q = r2[y]; if p.count != q.count { return false }; for i in p.indices where p[i].k != q[i].k || p[i].c != q[i].c { return false }; return true }
        func like(_ x: Int, _ y: Int) -> Double {
            let p = r1[x], q = r2[y]
            if p.isEmpty || q.isEmpty { return p.isEmpty && q.isEmpty ? 0.5 : 0 }
            var i = 0, j = 0, n = 0
            while i < p.count, j < q.count { if p[i].c == q[j].c { if p[i].k == q[j].k { n += 1 }; i += 1; j += 1 } else if p[i].c < q[j].c { i += 1 } else { j += 1 } }
            return Double(n) / Double(max(p.count, q.count))
        }
        let lines = match(H1, H2, same, like)
        var last = -1
        for q in lines {
            guard let r = q.a else {
                if let y = q.b, !r2[y].isEmpty { add(mineNew ? .rowCut : .rowAdd, s.name, mineNew ? (last >= 0 ? Area(Pos(last, 0)) : nil) : Area(Pos(last + 1, 0)), mine: "", other: line(other, t, y), from: Pos(y, 0)) }
                continue
            }
            last = r
            guard let y = q.b else { if !r1[r].isEmpty { add(mineNew ? .rowAdd : .rowCut, s.name, Area(r, 0, r, max(0, W1 - 1)), mine: line(mine, s, r), other: "") }; continue }
            for c in pair {
                let u = s.d.cell(r, c.a), v = t.d.cell(y, c.b)
                if u == nil && v == nil { continue }
                let p = Area(Pos(r, c.a)), from = Pos(y, c.b)
                if !(u?.v ?? .empty).same(v?.v ?? .empty) { add(.cell, s.name, p, mine: words(mine, u), other: words(other, v), from: from); continue }
                if formulas, (u?.f == nil) != (v?.f == nil) || differs(u?.f, Pos(r, c.a), v?.f, from) {
                    add(.formula, s.name, p, mine: u?.f.map { "=" + $0.text(Pos(r, c.a), .local) } ?? words(mine, u), other: v?.f.map { "=" + $0.text(from, .local) } ?? words(other, v), from: from); continue
                }
                if looks, !(u?.blank ?? true) || !(v?.blank ?? true), mine.styles.look(s.d.style(r, c.a)) != other.styles.look(t.d.style(y, c.b)) { add(.look, s.name, p, mine: words(mine, u), other: words(other, v), from: from) }
            }
        }
    }
    /// Формула, съехавшая вместе со своими ячейками, изменённой не считается
    private func differs(_ f: Formula?, _ p: Pos, _ g: Formula?, _ q: Pos) -> Bool {
        guard let a = f, let b = g else { return false }
        if a.text(p, .file) == b.text(q, .file) { return false }
        let o = Pos(400_000, 8000)
        return a.text(o, .file) != b.text(o, .file)
    }
    private func head(_ b: Book, _ s: Sheet, _ c: Int) -> String {
        for r in 0..<min(20, s.d.rows.count) { let t = words(b, s.d.cell(r, c)); if !t.isEmpty { return t } }
        return A1.col(c)
    }
    private func line(_ b: Book, _ s: Sheet, _ r: Int) -> String { r < s.d.rows.count ? s.d.rows[r].cells.prefix(12).map { words(b, $0) }.filter { !$0.isEmpty }.joined(separator: " · ") : "" }
}

final class Comparison: ObservableObject {
    let url: URL, name: String, other: Book
    @Published var mineNew: Bool
    @Published var looks: Bool
    @Published var formulas: Bool
    @Published private(set) var list: [Change] = []
    @Published private(set) var cut = false
    private(set) var spots: [String: [(area: Area, tint: NSColor)]] = [:]
    init(_ u: URL, _ b: Book, mineNew: Bool, looks: Bool) { url = u; name = u.lastPathComponent; other = b; self.mineNew = mineNew; self.looks = looks; formulas = true }
    func run(_ mine: Book) {
        let d = Differ(mine, other, mineNew: mineNew, looks: looks, formulas: formulas)
        list = d.list; cut = d.cut
        spots = [:]
        for c in d.list { if let a = c.at { spots[c.sheet.lowercased(), default: []].append((area: a, tint: c.tint)) } }
    }
}

extension Editor {
    /// Книга из файла только для чтения. Настройка дат у программы общая, поэтому после чтения возвращается своя
    static func readBook(_ u: URL) throws -> Book {
        let shift = Days.shift
        defer { Days.shift = shift }
        let d = try Data(contentsOf: u)
        if d.starts(with: [0xD0, 0xCF]), let x = try? Xls.convert(d) { return try Book(Pack(data: x)) }
        return try Book(Pack(data: d))
    }
    func compareBooks() {
        guard let w = grid?.window else { return }
        let o = NSOpenPanel()
        o.message = T("Выберите другую версию этой книги")
        o.allowedContentTypes = ["xlsx", "xlsm", "xltx", "xls"].compactMap { UTType(filenameExtension: $0) }
        o.beginSheetModal(for: w) { [weak self] r in
            guard r == .OK, let u = o.url, let e = self else { return }
            DispatchQueue.main.async { Modal.show(e, 480) { shut in CompareSheet(mine: e.document?.displayName ?? T("Книга"), other: u.lastPathComponent, close: shut) { new, looks in DispatchQueue.main.async { e.startCompare(u, new, looks) } } } }
        }
    }
    func startCompare(_ u: URL, _ mineNew: Bool, _ looks: Bool) {
        do {
            let c = Comparison(u, try Editor.readBook(u), mineNew: mineNew, looks: looks)
            c.run(book)
            compared = c; side = "compare"; tab = "review"
            note = c.list.isEmpty ? T("Различий нет") : Tf("Различий: %@", String(c.list.count))
            grid?.needsDisplay = true
        } catch { let a = NSAlert(); a.messageText = T("Не удалось прочитать файл"); a.informativeText = (error as? FileError)?.text ?? error.localizedDescription; a.runModal() }
    }
    func stopCompare() { compared = nil; side = nil; grid?.needsDisplay = true }
    func show(_ c: Change) {
        guard let i = book.sheets.firstIndex(where: { $0.name.lowercased() == c.sheet.lowercased() }) else { return }
        open(i)
        if let a = c.at { select([a], a.start) }
    }
    /// Значение или строка из другой книги — в эту
    func takeOther(_ c: Change) {
        guard let k = compared, let s = book.sheet(c.sheet), let t = k.other.sheet(c.sheet), let p = c.at?.start, let q = c.from, [.cell, .formula, .look].contains(c.kind) else { return }
        if locked(s, [Area(p)]) { return }
        edit("Взять из другой версии", [(s, Area(p))]) {
            let x = t.d.cell(q.r, q.c), st = c.kind == .look ? book.styles.bring(t.d.style(q.r, q.c), k.other.styles) : s.d.style(p.r, p.c), mine = s.d.cell(p.r, p.c)
            if c.kind == .look { s.d.set(p.r, p.c, Cell(p.c, st, mine?.v ?? .empty, mine?.f)) } else {
                // Чужая формула пишется текстом и читается заново: ссылки у неё свои
                let f = x?.f.flatMap { try? Formula.read($0.text(q, .file), q, loc: false) }
                s.d.set(p.r, p.c, Cell(p.c, st, x.map { (v: Cell) -> Value in if case .text(let t) = v.v { return .str(t.s) }; return v.v } ?? .empty, f))
                if let g = f { book.engine.learn(s, p.r, p.c, g) }
            }
            s.d.touch()
        }
        k.run(book)
        grid?.needsDisplay = true
    }
    /// Список различий отдельным листом
    func reportCompare() {
        guard let k = compared, !k.list.isEmpty else { return }
        if walled() { return }
        var n = 1
        while book.sheet(T("Отличия") + (n == 1 ? "" : " " + String(n))) != nil { n += 1 }
        let name = T("Отличия") + (n == 1 ? "" : " " + String(n)), i = book.sheets.count
        edit("Список отличий", all: true) {
            let s = book.addSheet(name, i), bold = book.styles.change(0, .bold(true))
            for (c, t) in ["Лист", "Место", "Что изменилось", "Было", "Стало"].enumerated() { s.d.reach(0); s.d.set(0, c, Cell(c, bold, .str(T(t)))) }
            s.d.reach(k.list.count)
            for (r, x) in k.list.enumerated() { for (c, t) in [x.sheet, x.at?.text ?? "", x.title, x.old, x.new].enumerated() where !t.isEmpty { s.d.set(r + 1, c, Cell(c, 0, .str(t))) } }
            for (c, w) in [16.0, 11, 26, 38, 38].enumerated() { s.d.columns(c, c) { $0.w = w } }
            s.d.freeze = Pos(1, 0); s.d.touch()
        }
        tick += 1
        open(i)
    }
}

struct CompareSheet: View {
    let mine: String, other: String, close: () -> Void, done: (Bool, Bool) -> Void
    @State private var mineNew = true
    @State private var looks = false
    init(mine: String, other: String, close: @escaping () -> Void, done: @escaping (Bool, Bool) -> Void) { self.mine = mine; self.other = other; self.close = close; self.done = done }
    private func card(_ t: String, _ file: String, _ icon: String, _ c: Color) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) { Sym(icon).foregroundColor(c); Text(T(t)).font(.system(size: 11, weight: .semibold)).foregroundColor(c) }
            Text(file).font(.system(size: 12.5)).lineLimit(2).frame(maxWidth: .infinity, minHeight: 32, alignment: .topLeading)
        }.padding(11).frame(maxWidth: .infinity).background(RoundedRectangle(cornerRadius: 9).fill(c.opacity(0.10))).overlay(RoundedRectangle(cornerRadius: 9).stroke(c.opacity(0.4)))
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 13) {
            HStack(spacing: 8) { Sym("arrow.left.arrow.right.square.fill").font(.system(size: 17)).foregroundColor(Tint.blue); Text(T("Сравнение книг")).font(.system(size: 15, weight: .bold)) }
            HStack(spacing: 9) {
                card("Прежняя версия", mineNew ? other : mine, "clock.arrow.circlepath", Tint.orange)
                Button { mineNew.toggle() } label: { Image(systemName: "arrow.left.arrow.right").font(.system(size: 13, weight: .semibold)).foregroundColor(Tint.blue).frame(width: 30, height: 30) }.buttonStyle(RibbonButton(tint: Tint.blue)).help(T("Поменять местами"))
                card("Новая версия", mineNew ? mine : other, "doc.text.fill", Tint.green)
            }
            Toggle(T("Отмечать и смену оформления"), isOn: $looks).font(.system(size: 12))
            Text(T("Отличия подсветятся в этой книге, справа появится их список. Сами файлы не изменятся.")).font(.system(size: 11)).foregroundColor(.secondary).fixedSize(horizontal: false, vertical: true)
            HStack { Spacer(); Button(T("Отмена")) { close() }.keyboardShortcut(.cancelAction); Button(T("Сравнить")) { close(); done(mineNew, looks) }.keyboardShortcut(.defaultAction) }
        }.padding(18).frame(width: 480)
    }
}

/// Список различий справа от листа
struct ComparePane: View {
    let e: Editor
    @ObservedObject var c: Comparison
    @State private var picked: Int?
    init(e: Editor, c: Comparison) { self.e = e; self.c = c }
    private func again() { c.run(e.book); picked = nil; e.grid?.needsDisplay = true }
    private func step(_ d: Int) {
        guard !c.list.isEmpty else { return }
        let i = picked.map { ($0 + d + c.list.count) % c.list.count } ?? (d > 0 ? 0 : c.list.count - 1)
        picked = i; e.show(c.list[i])
    }
    private func row(_ x: Change) -> some View {
        let on = picked == x.id, take = [.cell, .formula, .look].contains(x.kind)
        return HStack(alignment: .top, spacing: 8) {
            Sym(x.icon).foregroundColor(Color(nsColor: x.tint)).frame(width: 18)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 5) { Text(x.title).font(.system(size: 11.5, weight: .semibold)); Text(x.sheet).font(.system(size: 10.5)).foregroundColor(.secondary).lineLimit(1) }
                if x.kind != .look, x.kind != .sheetAdd, x.kind != .sheetCut {
                    if !x.old.isEmpty { Text(x.old).font(.system(size: 11.5)).strikethrough().foregroundColor(Tint.red).lineLimit(2) }
                    if !x.new.isEmpty { Text(x.new).font(.system(size: 11.5)).foregroundColor(Tint.green).lineLimit(2) }
                }
            }
            Spacer(minLength: 0)
            if take { Button { e.takeOther(x) } label: { Image(systemName: "arrow.uturn.backward").font(.system(size: 10.5, weight: .bold)).foregroundColor(Tint.steel) }.buttonStyle(.plain).help(T("Взять из другой версии")) }
        }
        .padding(8).frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 7).fill(on ? Color(nsColor: x.tint).opacity(0.16) : Theme.card)).overlay(RoundedRectangle(cornerRadius: 7).stroke(Theme.line, lineWidth: 0.75))
        .contentShape(Rectangle()).onTapGesture { picked = x.id; e.show(x) }
    }
    var body: some View {
        VStack(spacing: 0) {
            PaneHead(icon: "arrow.left.arrow.right.square.fill", title: T("Сравнение"), tint: Tint.blue, close: { e.stopCompare() }) {
                Button { step(-1) } label: { Image(systemName: "chevron.up").font(.system(size: 11, weight: .bold)).foregroundColor(Tint.steel) }.buttonStyle(.plain).help(T("Предыдущее отличие"))
                Button { step(1) } label: { Image(systemName: "chevron.down").font(.system(size: 11, weight: .bold)).foregroundColor(Tint.steel) }.buttonStyle(.plain).help(T("Следующее отличие"))
            }
            VStack(alignment: .leading, spacing: 6) {
                Text(Tf(c.mineNew ? "Прежняя версия: %@" : "Новая версия: %@", c.name)).font(.system(size: 11)).foregroundColor(.secondary).lineLimit(2)
                HStack(spacing: 12) {
                    Toggle(T("Формулы"), isOn: Binding(get: { c.formulas }, set: { c.formulas = $0; again() }))
                    Toggle(T("Оформление"), isOn: Binding(get: { c.looks }, set: { c.looks = $0; again() }))
                }.font(.system(size: 11.5))
                HStack(spacing: 6) {
                    Button(T("Поменять местами")) { c.mineNew.toggle(); again() }
                    Button(T("Заново")) { again() }.help(T("Сравнить ещё раз после правок"))
                    Button(T("Списком")) { e.reportCompare() }.help(T("Записать все отличия на новый лист")).disabled(c.list.isEmpty)
                }.controlSize(.small)
                Text(c.list.isEmpty ? T("Различий нет") : Tf(c.cut ? "Показаны первые %@ отличий" : "Отличий: %@", String(c.list.count))).font(.system(size: 12, weight: .semibold))
            }.padding(10).frame(maxWidth: .infinity, alignment: .leading)
            Rectangle().fill(Theme.line).frame(height: 1)
            ScrollViewReader { s in
                ScrollView { LazyVStack(spacing: 6) { ForEach(c.list) { x in row(x).id(x.id) } }.padding(9) }
                    .onChange(of: picked) { p in if let i = p { withAnimation { s.scrollTo(i) } } }
            }
        }.background(Theme.side)
    }
}
