// Сводная таблица: описание и расчёт. Раскладка «табличная», как в Excel: у каждого поля строк свой столбец.
import AppKit

enum PivotFn: String, CaseIterable {
    case sum, count, average, max, min, product, countNums
    var title: String {
        switch self {
        case .sum: return "Сумма"
        case .count: return "Количество"
        case .average: return "Среднее"
        case .max: return "Наибольшее"
        case .min: return "Наименьшее"
        case .product: return "Произведение"
        case .countNums: return "Количество чисел"
        }
    }
}
enum PivotShow: String, CaseIterable {
    case normal, total = "percentOfTotal", row = "percentOfRow", col = "percentOfCol"
    var title: String {
        switch self {
        case .normal: return "Как есть"
        case .total: return "% от общего итога"
        case .row: return "% от итога строки"
        case .col: return "% от итога столбца"
        }
    }
}
enum PivotGroup: String, CaseIterable {
    case none, months, quarters, years
    var title: String { switch self { case .none: return "По дням"; case .months: return "По месяцам"; case .quarters: return "По кварталам"; case .years: return "По годам" } }
}
/// Поле в строках, столбцах или фильтрах
struct PivotAxis {
    var name: String
    var group = PivotGroup.none
    var hidden: Set<String> = []                       // что убрано галочками
    var down = false                                   // порядок по убыванию
    var by: Int? = nil                                 // порядок по итогу: номер значения
    init(_ n: String) { name = n }
}
struct PivotValue {
    var name: String, fn = PivotFn.sum, show = PivotShow.normal
    var title: String? = nil, code: String? = nil
    init(_ n: String, _ f: PivotFn = .sum) { name = n; fn = f }
    var shown: String { title ?? Tf("%@ по полю %@", T(fn.title), name) }
}
enum PivotRole { case head, sub, grand }
enum PivotZone: String, CaseIterable { case filters, cols, rows, values }

struct Pivot {
    static var count = 0
    let id: Int
    var name = "", source = "", area = Area(Pos(0, 0))
    var rows: [PivotAxis] = [], cols: [PivotAxis] = [], filters: [PivotAxis] = [], values: [PivotValue] = []
    var quiet: [PivotAxis] = []                        // поля, которых на листе нет: по ним отбирают только срезы
    var subtotals = true, grandRow = true, grandCol = true          // итоги внизу и справа
    var part = "", cache = "", cacheID = 0, own = false             // части файла; own — созданы этой программой в этот раз
    var foreign = false                                // разложена иначе, чем умеет программа: ячейки показываются как есть
    var odd = false                                    // в ней есть то, чего программа не умеет вовсе
    var stamp = 0                                      // 0 — точно как в файле
    var body = 0, heads = 1                            // с какой строки сама таблица и сколько в ней строк заголовка
    var lines: [Int: PivotRole] = [:], sides: [Int: PivotRole] = [:]
    init() { Pivot.count += 1; id = Pivot.count }
    /// Такая же на другом листе: части файла у неё будут свои
    func twin() -> Pivot {
        var q = Pivot()
        q.name = name; q.source = source; q.area = area; q.rows = rows; q.cols = cols; q.filters = filters; q.values = values; q.quiet = quiet
        q.subtotals = subtotals; q.grandRow = grandRow; q.grandCol = grandCol
        q.body = body; q.heads = heads; q.lines = lines; q.sides = sides
        q.touch()
        return q
    }
    mutating func touch() { Pivot.count += 1; stamp = Pivot.count }

    var blank: Bool { rows.isEmpty && cols.isEmpty && values.isEmpty }
    func role(_ r: Int, _ c: Int) -> PivotRole? {
        let y = r - area.r0, x = c - area.c0
        if let q = lines[y], q != .sub { return q }
        if y < body { return nil }
        return sides[x] ?? lines[y]
    }
    func axes(_ z: PivotZone) -> [PivotAxis] { switch z { case .rows: return rows; case .cols: return cols; case .filters: return filters; case .values: return [] } }
    mutating func setAxes(_ z: PivotZone, _ l: [PivotAxis]) { switch z { case .rows: rows = l; case .cols: cols = l; case .filters: filters = l; case .values: break } }
    func uses(_ n: String) -> Bool { values.contains { $0.name == n } || (rows + cols + filters).contains { $0.name == n } }
    /// Убирает поле из строк, столбцов и фильтров и возвращает его настройки
    mutating func take(_ n: String) -> PivotAxis? {
        var got: PivotAxis? = quiet.first { $0.name == n }
        quiet.removeAll { $0.name == n }
        for z in [PivotZone.rows, .cols, .filters] {
            var l = axes(z)
            if let i = l.firstIndex(where: { $0.name == n }) { got = l.remove(at: i); setAxes(z, l) }
        }
        return got
    }
    mutating func put(_ n: String, _ z: PivotZone, at i: Int? = nil, fn: PivotFn = .sum) {
        if z == .values { let v = PivotValue(n, fn); values.insert(v, at: min(i ?? values.count, values.count)); return }
        var a = take(n) ?? PivotAxis(n)
        if a.by.map({ $0 >= values.count }) ?? false { a.by = nil }
        var l = axes(z)
        l.insert(a, at: min(i ?? l.count, l.count))
        setAxes(z, l)
    }
    func anyAxis(_ n: String) -> PivotAxis? { (rows + cols + filters + quiet).first { $0.name == n } }
    /// Какие значения поля не показывать, где бы поле ни стояло
    mutating func hide(_ n: String, _ h: Set<String>) {
        for z in [PivotZone.rows, .cols, .filters] { var l = axes(z); if let i = l.firstIndex(where: { $0.name == n }) { l[i].hidden = h; setAxes(z, l); return } }
        if let i = quiet.firstIndex(where: { $0.name == n }) { quiet[i].hidden = h } else { var a = PivotAxis(n); a.hidden = h; quiet.append(a) }
    }
    mutating func dropValue(_ i: Int) {
        guard values.indices.contains(i) else { return }
        values.remove(at: i)
        for z in [PivotZone.rows, .cols, .filters] {
            var l = axes(z)
            for k in l.indices { if let b = l[k].by { if b == i { l[k].by = nil } else if b > i { l[k].by = b - 1 } } }
            setAxes(z, l)
        }
    }
}

/// Разные значения одного поля
final class PivotItems {
    struct Item { let key: String, value: Value, rank: Double? }
    let axis: PivotAxis, group: PivotGroup
    private(set) var list: [Item] = []
    private var keys: [String: Int] = [:], texts: [ObjectIdentifier: Int] = [:], nums: [Double: Int] = [:]
    init(_ a: PivotAxis, _ g: PivotGroup) { axis = a; group = g }

    static func key(_ v: Value) -> String {
        switch v {
        case .empty: return "m"
        case .num(let n): return "n" + String(n)
        case .text(let t): return "s" + t.s.lowercased()
        case .bool(let b): return b ? "b1" : "b0"
        case .err(let e): return "e" + e.text
        }
    }
    static func months() -> [String] { (1...12).map { NumFmt.of("mmm").show(.num(Double(Days.serial(2026, $0, 1)))).text } }
    /// Месяц, квартал или год даты
    static func grouped(_ n: Double, _ g: PivotGroup) -> Item {
        let d = Days.parts(Int(n.rounded(.down)))
        switch g {
        case .months: return Item(key: "g" + String(d.m), value: .str(NumFmt.of("mmmm").show(.num(Double(Days.serial(2026, d.m, 1)))).text), rank: Double(d.m))
        case .quarters: let q = (d.m - 1) / 3 + 1; return Item(key: "g" + String(q), value: .str(Tf("%@ кв.", String(q))), rank: Double(q))
        default: return Item(key: "y" + String(d.y), value: .num(Double(d.y)), rank: Double(d.y))
        }
    }
    func add(_ v: Value) -> Int {
        if case .text(let t) = v, let i = texts[ObjectIdentifier(t)] { return i }
        if case .num(let n) = v, let i = nums[n] { return i }
        var x = Item(key: PivotItems.key(v), value: v, rank: nil)
        if group != .none, case .num(let n) = v { x = PivotItems.grouped(n, group) }
        let i: Int
        if let k = keys[x.key] { i = k } else { i = list.count; keys[x.key] = i; list.append(x) }
        if case .text(let t) = v { texts[ObjectIdentifier(t)] = i }
        if case .num(let n) = v { nums[n] = i }
        return i
    }
    /// Порядок по самим значениям; пустые в конце
    func order(_ l: [Int]) -> [Int] {
        l.sorted { a, b in
            let x = list[a], y = list[b]
            if x.value.isEmpty != y.value.isEmpty { return y.value.isEmpty }
            let o: Int
            if let p = x.rank, let q = y.rank { o = p == q ? 0 : (p < q ? -1 : 1) } else { o = Calc.order(x.value, y.value) }
            return o == 0 ? a < b : (axis.down ? o > 0 : o < 0)
        }
    }
}

/// Накопленное по одной ячейке сводной
struct PivotSum {
    var sum = 0.0, full = 0, nums = 0, most = -Double.infinity, least = Double.infinity, prod = 1.0, bad: Err? = nil
    mutating func add(_ v: Value) {
        switch v {
        case .empty: return
        case .num(let n): full += 1; nums += 1; sum += n; prod *= n; if n > most { most = n }; if n < least { least = n }
        case .err(let e): full += 1; if bad == nil { bad = e }
        default: full += 1
        }
    }
    mutating func add(_ o: PivotSum) {
        sum += o.sum; full += o.full; nums += o.nums; prod *= o.prod
        most = Swift.max(most, o.most); least = Swift.min(least, o.least)
        if bad == nil { bad = o.bad }
    }
    func value(_ f: PivotFn) -> Value {
        if full == 0 { return .empty }
        if f == .count { return .num(Double(full)) }
        if f == .countNums { return .num(Double(nums)) }
        if let e = bad { return .err(e) }
        switch f {
        case .average: return nums == 0 ? .err(.div0) : .num(sum / Double(nums))
        case .max: return .num(nums == 0 ? 0 : most)
        case .min: return .num(nums == 0 ? 0 : least)
        case .product: return .num(nums == 0 ? 0 : prod)
        default: return .num(sum)
        }
    }
}

/// Дерево вложенных полей: у строк своё, у столбцов своё. Узел 0 — всё вместе
struct PivotTree {
    var up = [-1], item = [-1], kids: [[Int]] = [[]]
    private var find: [Int: Int] = [:]
    mutating func step(_ n: Int, _ i: Int) -> Int {
        let k = n << 21 | i
        if let q = find[k] { return q }
        let q = up.count
        up.append(n); item.append(i); kids.append([]); kids[n].append(q); find[k] = q
        return q
    }
    func path(_ n: Int) -> [Int] { var l: [Int] = [], k = n; while k > 0 { l.append(item[k]); k = up[k] }; return l.reversed() }
    func under(_ n: Int, _ top: Int) -> Bool { var k = n; while k >= 0 { if k == top { return true }; k = up[k] }; return false }
}
struct PivotLine { let node: Int, role: PivotRole?, from: Int }          // from — с какого поля подписи новые

/// Исходные данные: заголовки и столбцы
struct PivotSource {
    let sheet: Sheet, area: Area, heads: [String]
    var n: Int { area.high - 1 }
    func index(_ name: String) -> Int? { heads.firstIndex(of: name) }
    func column(_ i: Int) -> ContiguousArray<Value> {
        var l = ContiguousArray<Value>(repeating: .empty, count: n)
        sheet.d.each(Area(area.r0 + 1, area.c0 + i, area.r1, area.c0 + i)) { r, x in l[r - area.r0 - 1] = x.v }
        return l
    }
    /// Вид первого заполненного числа столбца
    func code(_ i: Int, _ st: Styles) -> String {
        for r in (area.r0 + 1)...min(area.r1, area.r0 + 200) { if let x = sheet.d.cell(r, area.c0 + i), x.v.number != nil { return st.look(Int(x.s)).code } }
        return "General"
    }
}

/// Готовая сводная: что стоит в ячейках
final class PivotOut {
    var cells: [[(v: Value, s: Int)]] = [], body = 0, heads = 1, left = 0
    var lines: [Int: PivotRole] = [:], sides: [Int: PivotRole] = [:]
    var items: [String: PivotItems] = [:], src: PivotSource
    var rowLines: [PivotLine] = [], colLines: [PivotLine] = [], rowTree = PivotTree(), colTree = PivotTree()
    var rowOf: [Int] = [], colOf: [Int] = []           // узел каждой записи; −1 — отсеяна фильтром
    init(_ s: PivotSource) { src = s }
    var high: Int { cells.count }
    var wide: Int { cells.first?.count ?? 0 }
}

extension Book {
    /// Откуда сводная берёт данные
    func pivotArea(_ p: Pivot) -> (sheet: Sheet, area: Area)? {
        for s in sheets { if let t = s.d.tables.first(where: { $0.name.caseInsensitiveCompare(p.source) == .orderedSame }) { var a = t.area; if t.totals { a.r1 -= 1 }; return (s, a) } }
        guard let h = sheets.first, let f = try? Formula.read(p.source, Pos(0, 0), loc: false), let q = engine.sources(f, h, Pos(0, 0)).first else { return nil }
        var a = q.area
        if a.r1 >= maxRow - 1 || a.c1 >= maxCol - 1 { guard let u = q.sheet.d.used, let k = a.cut(u) else { return nil }; a = k }
        return a.high > 1 ? (q.sheet, a) : nil
    }
    func pivotSource(_ p: Pivot) throws -> PivotSource {
        guard let q = pivotArea(p) else { throw FileError(T("Исходные данные сводной не найдены")) }
        var names: [String] = [], seen = Set<String>()
        for c in q.area.c0...q.area.c1 {
            let t = ((try? Calc.text(q.sheet.d.cell(q.area.r0, c)?.v ?? .empty)) ?? "").replacingOccurrences(of: "\n", with: " ")
            var n = t.trimmingCharacters(in: .whitespaces).isEmpty ? Tf("Столбец %@", A1.col(c)) : t, k = 2
            let base = n
            while !seen.insert(n.lowercased()).inserted { n = base + String(k); k += 1 }
            names.append(n)
        }
        return PivotSource(sheet: q.sheet, area: q.area, heads: names)
    }
    /// Группировать по месяцам можно, только если в столбце одни даты
    static func dates(_ l: ContiguousArray<Value>, _ code: String) -> Bool {
        guard NumFmt.of(code).isDate else { return false }
        var any = false
        for v in l { switch v { case .num: any = true; case .empty: break; default: return false } }
        return any
    }

    func pivot(_ p: Pivot) throws -> PivotOut {
        let src = try pivotSource(p), out = PivotOut(src), n = src.n
        let all = p.rows + p.cols + p.filters + p.quiet
        for a in all { if src.index(a.name) == nil { throw FileError(Tf("В исходных данных больше нет столбца «%@»", a.name)) } }
        for v in p.values { if src.index(v.name) == nil { throw FileError(Tf("В исходных данных больше нет столбца «%@»", v.name)) } }

        // Каждое поле превращается в номера своих значений
        var marks: [[Int32]] = [], sets: [PivotItems] = [], codes: [Int] = []
        for a in all {
            let i = src.index(a.name) ?? 0, col = src.column(i), code = src.code(i, styles), day = Book.dates(col, code), g = day ? a.group : .none
            let it = PivotItems(a, g)
            var m = [Int32](repeating: 0, count: n)
            for r in 0..<n { m[r] = Int32(it.add(col[r])) }
            marks.append(m); sets.append(it); codes.append(g == .none && code != "General" ? styles.change(0, .code(code)) : 0)
            out.items[a.name] = it
        }
        let hid = sets.map { s in s.list.map { s.axis.hidden.contains($0.key) } }
        let R = p.rows.count, C = p.cols.count, D = p.values.count
        let cols = p.values.map { src.column(src.index($0.name) ?? 0) }
        var rt = PivotTree(), ct = PivotTree()
        var place: [Int: Int] = [:], sums = ContiguousArray<PivotSum>()
        var rowOf = [Int](repeating: -1, count: n), colOf = rowOf
        let m = max(1, D)
        func slot(_ r: Int, _ c: Int) -> Int {
            let k = r << 32 | c
            if let i = place[k] { return i }
            let i = sums.count
            sums.append(contentsOf: repeatElement(PivotSum(), count: m))
            place[k] = i
            return i
        }
        // Пустые строки в конце данных записями не считаются
        var filled = [Bool](repeating: false, count: n)
        src.sheet.d.each(Area(src.area.r0 + 1, src.area.c0, src.area.r1, src.area.c1)) { r, x in if !x.v.isEmpty { filled[r - src.area.r0 - 1] = true } }
        for r in 0..<n where filled[r] {
            var off = false
            for k in marks.indices where hid[k][Int(marks[k][r])] { off = true; break }
            if off { continue }
            var a = 0, b = 0
            for k in 0..<R { a = rt.step(a, Int(marks[k][r])) }
            for k in R..<(R + C) { b = ct.step(b, Int(marks[k][r])) }
            rowOf[r] = a; colOf[r] = b
            let i = slot(a, b)
            for d in 0..<D { sums[i + d].add(cols[d][r]) }
        }
        // Итоги складываются из готовых ячеек, а не из записей
        for (k, i) in Array(place) {
            var a = k >> 32
            while a >= 0 {
                var b = k & 0xFFFFFFFF
                while b >= 0 {
                    if a << 32 | b != k { let j = slot(a, b); for d in 0..<D { let q = sums[i + d]; sums[j + d].add(q) } }
                    b = ct.up[b]
                }
                a = rt.up[a]
            }
        }
        func cell(_ r: Int, _ c: Int, _ d: Int) -> Value {
            guard let i = place[r << 32 | c] else { return .empty }
            let f = p.values[d].fn, v = sums[i + d].value(f)
            guard p.values[d].show != .normal, let x = v.number else { return v }
            let to: Int?
            switch p.values[d].show { case .row: to = place[r << 32]; case .col: to = place[c]; default: to = place[0] }
            guard let t = to.flatMap({ sums[$0 + d].value(f).number }), t != 0 else { return .err(.div0) }
            return .num(x / t)
        }

        func list(_ t: PivotTree, _ ax: ArraySlice<PivotItems>, side: Bool, grand: Bool) -> [PivotLine] {
            if ax.isEmpty { return [PivotLine(node: 0, role: nil, from: 0)] }
            var l: [PivotLine] = []
            func walk(_ node: Int, _ depth: Int, _ from: Int) {
                let it = ax[ax.startIndex + depth]
                var kids = t.kids[node]
                if let b = it.axis.by, b < D {
                    let w = kids.map { k in side ? cell(0, k, b).number ?? 0 : cell(k, 0, b).number ?? 0 }
                    kids = kids.indices.sorted { w[$0] == w[$1] ? $0 < $1 : (it.axis.down ? w[$0] > w[$1] : w[$0] < w[$1]) }.map { kids[$0] }
                } else {
                    var at: [Int: Int] = [:]
                    for k in kids { at[t.item[k]] = k }
                    kids = it.order(kids.map { t.item[$0] }).compactMap { at[$0] }
                }
                for (i, k) in kids.enumerated() {
                    let f = i == 0 ? from : depth
                    if depth + 1 == ax.count { l.append(PivotLine(node: k, role: nil, from: f)); continue }
                    walk(k, depth + 1, f)
                    if p.subtotals { l.append(PivotLine(node: k, role: .sub, from: depth)) }
                }
            }
            walk(0, 0, 0)
            if grand { l.append(PivotLine(node: 0, role: .grand, from: 0)) }
            return l
        }
        let rl = list(rt, sets[0..<R], side: false, grand: p.grandRow), cl = list(ct, sets[R..<(R + C)], side: true, grand: p.grandCol)
        out.rowTree = rt; out.colTree = ct; out.rowLines = rl; out.colLines = cl; out.rowOf = rowOf; out.colOf = colOf

        // Раскладка по ячейкам
        let F = p.filters.count, body = F > 0 ? F + 1 : 0, left = C == 0 ? R : max(1, R)
        let H = p.blank ? 1 : (C == 0 ? 1 : 1 + C + (D > 1 ? 1 : 0))
        let wide = max(F > 0 ? 2 : 1, left + (C == 0 && D == 0 ? 0 : cl.count * m)), high = body + (p.blank ? 1 : H + rl.count)
        guard wide <= 16_000, high <= 1_000_000, wide * high <= 20_000_000 else { throw FileError(T("Сводная получается слишком большой: выберите поле с меньшим числом разных значений")) }
        var g = [[(v: Value, s: Int)]](repeating: [(v: Value, s: Int)](repeating: (v: .empty, s: 0), count: wide), count: high)
        func label(_ k: Int, _ i: Int) -> (v: Value, s: Int) {
            let v = sets[k].list[i].value
            return v.isEmpty ? (v: .str(T("(пусто)")), s: 0) : (v: v, s: v.number != nil ? codes[k] : 0)
        }
        for (i, a) in p.filters.enumerated() {
            let it = sets[R + C + i], on = it.list.filter { !a.hidden.contains($0.key) }
            g[i][0].v = .str(a.name)
            if on.count == it.list.count { g[i][1].v = .str(T("(Все)")) } else if on.count == 1, let k = it.list.firstIndex(where: { $0.key == on[0].key }) { g[i][1] = label(R + C + i, k) } else { g[i][1].v = .str(T("(Несколько)")) }
        }
        out.body = body; out.heads = H; out.left = left
        if p.blank { g[body][0].v = .str(T("Отметьте поля справа")); out.cells = g; return out }
        let codesV = p.values.enumerated().map { d, v -> Int in
            let c = v.show != .normal ? "0.00%" : v.code ?? (v.fn == .count || v.fn == .countNums ? "General" : src.code(src.index(v.name) ?? 0, styles))
            return c == "General" ? 0 : styles.change(0, .code(c))
        }
        let last = body + H - 1
        for r in body...last { out.lines[r] = .head }
        for (k, a) in p.rows.enumerated() { g[last][k].v = .str(a.name) }
        if C > 0 {
            if D == 1 { g[body][0].v = .str(p.values[0].shown) }
            for (k, a) in p.cols.enumerated() where left + k < wide { g[body][left + k].v = .str(a.name) }
        }
        for (i, q) in cl.enumerated() where !(C == 0 && D == 0) {
            let c = left + i * m
            if let o = q.role { for d in 0..<m { out.sides[c + d] = o } }
            if C > 0 {
                let path = ct.path(q.node)
                if q.role == .grand { g[body + 1][c].v = .str(T("Общий итог")) }
                else if q.role == .sub { let k = path.count - 1, t = label(R + k, path[k]); g[body + 1 + k][c].v = .str(Tf("%@ Итог", NumFmt.of(styles.look(t.s).code).show(t.v).text)) }
                else { for k in q.from..<C { g[body + 1 + k][c] = label(R + k, path[k]) } }
            }
            if D > 1 || (C == 0 && D == 1) { for d in 0..<D { g[last][c + d].v = .str(p.values[d].shown) } }
        }
        for (i, q) in rl.enumerated() {
            let r = last + 1 + i
            if let o = q.role { out.lines[r] = o }
            if R > 0 {
                let path = rt.path(q.node)
                if q.role == .grand { g[r][0].v = .str(T("Общий итог")) }
                else if q.role == .sub { let k = path.count - 1, t = label(k, path[k]); g[r][k].v = .str(Tf("%@ Итог", NumFmt.of(styles.look(t.s).code).show(t.v).text)) }
                else { for k in q.from..<R { g[r][k] = label(k, path[k]) } }
            } else if left > 0 { g[r][0].v = .str(T("Итог")) }
            if D == 0 { continue }
            for (j, w) in cl.enumerated() { for d in 0..<D { g[r][left + j * D + d] = (v: cell(q.node, w.node, d), s: codesV[d]) } }
        }
        out.cells = g
        return out
    }

    /// Все значения поля — для галочек
    func pivotItems(_ p: Pivot, _ a: PivotAxis) -> [(key: String, title: String)] {
        guard let src = try? pivotSource(p), let i = src.index(a.name) else { return [] }
        let col = src.column(i), code = src.code(i, styles), it = PivotItems(PivotAxis(a.name), Book.dates(col, code) ? a.group : .none), f = NumFmt.of(it.group == .none ? code : "General")
        for v in col { _ = it.add(v) }
        return it.order(Array(it.list.indices)).map { k in let x = it.list[k]; return (key: x.key, title: x.value.isEmpty ? T("(пусто)") : f.show(x.value).text) }
    }

    /// Хватит ли сводной места: чужие ячейки не затираются
    @discardableResult func fits(_ o: PivotOut, _ s: Sheet, _ id: Int) throws -> (was: Area, now: Area) {
        guard let p = s.d.pivots.first(where: { $0.id == id }) else { throw FileError(T("Сводной больше нет")) }
        let was = p.area, now = Area(was.r0, was.c0, was.r0 + o.high - 1, was.c0 + o.wide - 1)
        guard now.r1 < maxRow, now.c1 < maxCol else { throw FileError(T("Сводная не помещается на лист")) }
        var taken: Pos?
        s.d.each(now) { r, x in if taken == nil, !x.blank, !was.has(r, Int(x.c)) { taken = Pos(r, Int(x.c)) } }
        if let q = taken { throw FileError(Tf("Сводной не хватает места: занята ячейка %@", q.text)) }
        if s.d.pivots.contains(where: { $0.id != id && $0.area.meets(now) }) || s.d.tables.contains(where: { $0.area.meets(now) }) { throw FileError(T("Сводной не хватает места: рядом другая таблица")) }
        return (was, now)
    }
    /// Ставит готовую сводную на лист
    func place(_ o: PivotOut, _ s: Sheet, _ id: Int) throws {
        let (was, now) = try fits(o, s, id)
        guard let i = s.d.pivots.firstIndex(where: { $0.id == id }) else { return }
        s.d.merges.removeAll { $0.meets(now) || $0.meets(was) }
        for r in was.r0...was.r1 where r < s.d.rows.count { s.d.rows[r].cells.removeAll { Int($0.c) >= was.c0 && Int($0.c) <= was.c1 } }
        s.d.reach(now.r1)
        var broad = [Int](repeating: 0, count: o.wide)
        for r in 0..<o.high {
            var l = ContiguousArray<Cell>()
            for c in 0..<o.wide {
                let q = o.cells[r][c]
                if q.v.isEmpty { continue }
                l.append(Cell(now.c0 + c, q.s, q.v))
                if r < 3000 { broad[c] = max(broad[c], (q.v.string ?? NumFmt.of(styles.look(q.s).code).show(q.v).text).count) }
            }
            if !l.isEmpty { let at = s.d.rows[now.r0 + r].find(now.c0).i; s.d.rows[now.r0 + r].cells.insert(contentsOf: l, at: at) }
        }
        // Столбцы только расширяются: ширину, поставленную руками, сводная не уменьшает
        for c in 0..<o.wide {
            let need = Double(min(46, broad[c])) * 1.08 + 2.5, have = s.d.col(now.c0 + c)
            if have?.hidden != true, (have?.w ?? s.d.defW ?? 8.43) < need { s.d.columns(now.c0 + c, now.c0 + c) { $0.w = need } }
        }
        s.d.pivots[i].area = now; s.d.pivots[i].body = o.body; s.d.pivots[i].heads = o.heads; s.d.pivots[i].lines = o.lines; s.d.pivots[i].sides = o.sides
        s.d.pivots[i].foreign = false
        s.d.pivots[i].touch()
        s.d.touch()
        freshPivotCharts(id)
    }
    private func same(_ o: PivotOut, _ s: Sheet, _ p: Pivot) -> Bool {
        guard o.high == p.area.high, o.wide == p.area.wide else { return false }
        for r in 0..<o.high { for c in 0..<o.wide {
            let x = s.d.cell(p.area.r0 + r, p.area.c0 + c), q = o.cells[r][c]
            if !(x?.v ?? .empty).same(q.v) { return false }
        } }
        return true
    }
    /// После правки: сводные, чьи исходные данные изменились, пересчитываются. nil — все. Возвращает, что не получилось
    func freshPivots(_ touched: [(Sheet, Area)]?) -> String? {
        guard sheets.contains(where: { !$0.d.pivots.isEmpty }) else { return nil }
        var trouble: String?, ways: [(Sheet, Area)]? = touched
        // Сводная может быть построена по другой сводной
        for _ in 0..<4 {
            var next: [(Sheet, Area)] = []
            for s in sheets {
                for p0 in s.d.pivots where !p0.odd && !p0.foreign {
                    var p = p0
                    guard let q = pivotArea(p) else { continue }
                    if let l = ways {
                        // Строка, вписанная сразу под данными, становится их частью
                        let under = Area(q.area.r1 + 1, q.area.c0, q.area.r1 + 1, q.area.c1)
                        if l.contains(where: { $0.0 === q.sheet && $0.1.meets(under) }), let a = grown(q.sheet, q.area), let i = s.d.pivots.firstIndex(where: { $0.id == p.id }), p.source.contains("!") {
                            p.source = ChartSpec.address(q.sheet, a)
                            s.d.pivots[i].source = p.source
                        } else if q.area.high > 5000, !l.contains(where: { $0.0 === q.sheet && $0.1.meets(q.area) }) { continue }
                    }
                    do {
                        let o = try pivot(p)
                        if same(o, s, p) { if p.source != p0.source, let i = s.d.pivots.firstIndex(where: { $0.id == p.id }) { s.d.pivots[i].touch(); s.d.touch() }; continue }
                        let old = p.area
                        try place(o, s, p.id)
                        next.append((s, old.union(s.d.pivots.first { $0.id == p.id }?.area ?? old)))
                    } catch { trouble = (error as? FileError)?.text ?? error.localizedDescription }
                }
            }
            if next.isEmpty { break }
            engine.run(next)
            ways = next
        }
        return trouble
    }
    /// Данные вместе со строками, дописанными снизу. Строка с итогом частью данных не считается
    private func grown(_ s: Sheet, _ a: Area) -> Area? {
        var b = a
        while b.r1 + 1 < s.d.rows.count {
            var full = false, total = false
            s.d.each(Area(b.r1 + 1, a.c0, b.r1 + 1, a.c1)) { _, x in
                if !x.v.isEmpty { full = true }
                if let f = x.f, f.toks.contains(where: { if case .fn(let n) = $0 { return ["SUM", "SUBTOTAL", "AVERAGE", "COUNT", "COUNTA"].contains(n) }; return false }) { total = true }
            }
            if !full || total || Book.totals(s, Area(b.r1 + 1, a.c0, b.r1 + 1, a.c1)) { break }
            b.r1 += 1
        }
        return b == a ? nil : b
    }
    static func totals(_ s: Sheet, _ a: Area) -> Bool {
        var word = ""
        s.d.each(a) { _, x in if word.isEmpty, let t = x.v.string { word = t.lowercased().trimmingCharacters(in: .whitespaces) } }
        return ["итог", "всего", "total", "grand total"].contains { word.hasPrefix($0) }
    }
}
