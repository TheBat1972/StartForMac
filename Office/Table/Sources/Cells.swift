// Ячейки листа. Всё содержимое листа — одно значение (struct): копия для отмены ничего не стоит, пока лист не изменили.
import AppKit

enum Err: UInt8 {
    case null, div0, value, ref, name, num, na, spill, calc
    static let en = ["#NULL!", "#DIV/0!", "#VALUE!", "#REF!", "#NAME?", "#NUM!", "#N/A", "#SPILL!", "#CALC!"]
    static let ru = ["#ПУСТО!", "#ДЕЛ/0!", "#ЗНАЧ!", "#ССЫЛКА!", "#ИМЯ?", "#ЧИСЛО!", "#Н/Д", "#ПЕРЕНОС!", "#ВЫЧИСЛ!"]
    var text: String { Err.en[Int(rawValue)] }
    var local: String { Loc.english ? text : Err.ru[Int(rawValue)] }
    static func of(_ s: String) -> Err? {
        let u = s.uppercased()
        return (en.firstIndex(of: u) ?? ru.firstIndex(of: u)).flatMap { Err(rawValue: UInt8($0)) }
    }
}

/// Строка ячейки. Одинаковые строки файла — один объект
final class Str {
    let s: String, rich: XNode?
    var at = -1                                        // номер в общей таблице строк файла; −1 — новой ещё нет
    init(_ t: String, rich r: XNode? = nil) { s = t; rich = r }
}

enum Value {
    case empty, num(Double), text(Str), bool(Bool), err(Err)
    static func str(_ s: String) -> Value { .text(Str(s)) }
    var isEmpty: Bool { if case .empty = self { return true }; return false }
    var number: Double? { if case .num(let v) = self { return v }; return nil }
    var string: String? { if case .text(let t) = self { return t.s }; return nil }
    func same(_ o: Value) -> Bool {
        switch (self, o) {
        case (.empty, .empty): return true
        case (.num(let a), .num(let b)): return a == b || (a.isNaN && b.isNaN)
        case (.text(let a), .text(let b)): return a === b || a.s == b.s
        case (.bool(let a), .bool(let b)): return a == b
        case (.err(let a), .err(let b)): return a == b
        default: return false
        }
    }
}

let maxRow = 1_048_576, maxCol = 16_384

struct Pos: Hashable { var r: Int, c: Int
    init(_ r: Int, _ c: Int) { self.r = r; self.c = c }
    var text: String { A1.col(c) + String(r + 1) }
}

/// Прямоугольник ячеек, обе границы включены
struct Area: Hashable {
    var r0: Int, c0: Int, r1: Int, c1: Int
    init(_ a: Int, _ b: Int, _ c: Int, _ d: Int) { r0 = min(a, c); c0 = min(b, d); r1 = max(a, c); c1 = max(b, d) }
    init(_ p: Pos) { r0 = p.r; c0 = p.c; r1 = p.r; c1 = p.c }
    init(_ p: Pos, _ q: Pos) { self.init(p.r, p.c, q.r, q.c) }
    var high: Int { r1 - r0 + 1 }
    var wide: Int { c1 - c0 + 1 }
    var count: Int { high * wide }
    var one: Bool { r0 == r1 && c0 == c1 }
    var start: Pos { Pos(r0, c0) }
    var wholeRows: Bool { c0 == 0 && c1 == maxCol - 1 }
    var wholeCols: Bool { r0 == 0 && r1 == maxRow - 1 }
    func has(_ r: Int, _ c: Int) -> Bool { r >= r0 && r <= r1 && c >= c0 && c <= c1 }
    func has(_ a: Area) -> Bool { a.r0 >= r0 && a.r1 <= r1 && a.c0 >= c0 && a.c1 <= c1 }
    func meets(_ a: Area) -> Bool { a.r0 <= r1 && a.r1 >= r0 && a.c0 <= c1 && a.c1 >= c0 }
    func cut(_ a: Area) -> Area? { meets(a) ? Area(max(r0, a.r0), max(c0, a.c0), min(r1, a.r1), min(c1, a.c1)) : nil }
    func union(_ a: Area) -> Area { Area(min(r0, a.r0), min(c0, a.c0), max(r1, a.r1), max(c1, a.c1)) }
    func moved(_ dr: Int, _ dc: Int) -> Area { Area(r0 + dr, c0 + dc, r1 + dr, c1 + dc) }
    var text: String {
        if wholeCols { return A1.col(c0) + ":" + A1.col(c1) }
        if wholeRows { return String(r0 + 1) + ":" + String(r1 + 1) }
        return one ? start.text : start.text + ":" + Pos(r1, c1).text
    }
    init?(_ s: String) {
        let p = s.replacingOccurrences(of: "$", with: "").split(separator: ":").map(String.init)
        guard let f = p.first else { return nil }
        let l = p.count > 1 ? p[1] : f
        if let a = A1.pos(f), let b = A1.pos(l) { self.init(a, b); return }
        if let a = A1.column(f), let b = A1.column(l), p.count > 1 { self.init(0, a, maxRow - 1, b); return }
        if let a = Int(f), let b = Int(l), p.count > 1, a > 0, b > 0 { self.init(a - 1, 0, b - 1, maxCol - 1); return }
        return nil
    }
}

enum A1 {
    private static let names: [String] = (0..<maxCol).map { i -> String in
        var n = i + 1, s = ""
        while n > 0 { n -= 1; s = String(UnicodeScalar(UInt8(65 + n % 26))) + s; n /= 26 }
        return s
    }
    static func col(_ c: Int) -> String { c >= 0 && c < maxCol ? names[c] : "?" }
    /// «AB» → 27
    static func column(_ s: String) -> Int? {
        var n = 0
        for u in s.utf8 {
            let v = u >= 97 ? Int(u) - 96 : Int(u) - 64
            guard v >= 1, v <= 26 else { return nil }
            n = n * 26 + v
            if n > maxCol { return nil }
        }
        return n > 0 ? n - 1 : nil
    }
    static func pos(_ s: String) -> Pos? {
        var c = 0, r = 0, digits = false
        for u in s.utf8 {
            if u >= 48, u <= 57 { digits = true; r = r * 10 + Int(u) - 48; if r > maxRow { return nil } } else {
                let v = u >= 97 ? Int(u) - 96 : Int(u) - 64
                guard !digits, v >= 1, v <= 26 else { return nil }
                c = c * 26 + v
                if c > maxCol { return nil }
            }
        }
        return c > 0 && r > 0 ? Pos(r - 1, c - 1) : nil
    }
}

struct Cell {
    var c: Int32, s: Int32
    var v: Value
    var f: Formula?
    init(_ c: Int, _ s: Int, _ v: Value = .empty, _ f: Formula? = nil) { self.c = Int32(c); self.s = Int32(s); self.v = v; self.f = f }
    var blank: Bool { f == nil && v.isEmpty }
}

/// Свойства строки. Объект не меняется: правка заменяет его новым
final class RowInfo {
    var h: Double? = nil, custom = false, hidden = false, s = -1, extra: [(k: String, v: String)] = []
    func with(_ f: (RowInfo) -> Void) -> RowInfo {
        let n = RowInfo()
        n.h = h; n.custom = custom; n.hidden = hidden; n.s = s; n.extra = extra
        f(n)
        return n
    }
    var plain: Bool { h == nil && !custom && !hidden && s < 0 && extra.isEmpty }
}
struct Row {
    var cells = ContiguousArray<Cell>()
    var info: RowInfo?
    var hidden: Bool { info?.hidden ?? false }
    /// Место столбца среди ячеек строки: найденное или то, куда его вставить
    func find(_ c: Int) -> (i: Int, hit: Bool) {
        var a = 0, b = cells.count
        let k = Int32(truncatingIfNeeded: c)
        if b > 0, cells[b - 1].c < k { return (b, false) }
        while a < b { let m = (a + b) / 2; if cells[m].c < k { a = m + 1 } else { b = m } }
        return (a, a < cells.count && cells[a].c == k)
    }
}
struct ColInfo { var a: Int, b: Int, w: Double? = nil, hidden = false, s = 0, extra: [(k: String, v: String)] = [] }

/// Фильтр: свой у листа и у каждой «умной» таблицы
struct Filter {
    enum Rule {
        case values(Set<String>, blank: Bool)          // показывать только эти значения (как они видны)
        case test([(op: String, v: String)], and: Bool)
        case tone(dxf: Int, font: Bool)                // по цвету ячейки или текста; сам цвет записан среди дополнительных видов
        case raw(XNode)                                // правило, которого программа не знает: возвращается в файл как было
    }
    var area: Area, rules: [Int: Rule] = [:], table: String? = nil
}
/// «Умная» таблица Excel
struct TableArea { let part: String, name: String, id: Int; var area: Area; var cols: [String]; var head: Bool, totals: Bool, style: String, bands: Bool, firstCol: Bool, lastCol: Bool }

struct SheetData {
    var rows = ContiguousArray<Row>()
    var cols: [ColInfo] = []
    var merges: [Area] = []
    var filter: Filter?
    var tables: [TableArea] = [], tableFilters: [String: Filter] = [:]
    var freeze = Pos(0, 0)
    var links: [Area: XNode] = [:]
    var pivots: [Pivot] = []                           // сводные таблицы
    var remarks: [Remark] = [], remarksRev = 0         // примечания
    var arts: [Art] = [], artsRev = 0                  // диаграммы и рисунки
    var shell = XNode("worksheet")                     // разметка листа без ячеек. Не правится на месте: только заменяется копией
    var grid = true, defH = 15.0, defW: Double? = nil
    var rev = 0

    static var count = 0
    /// Любая правка: лист отличается от того, что в файле
    mutating func touch() { SheetData.count += 1; rev = SheetData.count }

    func cell(_ r: Int, _ c: Int) -> Cell? {
        guard r >= 0, r < rows.count else { return nil }
        let f = rows[r].find(c)
        return f.hit ? rows[r].cells[f.i] : nil
    }
    mutating func reach(_ r: Int) { if r >= rows.count { rows.append(contentsOf: repeatElement(Row(), count: r + 1 - rows.count)) } }
    /// Стиль пустой ячейки приходит от строки или столбца
    func style(_ r: Int, _ c: Int) -> Int {
        if let x = cell(r, c) { return Int(x.s) }
        if r < rows.count, let s = rows[r].info?.s, s >= 0 { return s }
        return colStyle(c)
    }
    func colStyle(_ c: Int) -> Int { cols.first { $0.a <= c && $0.b >= c }?.s ?? 0 }
    mutating func set(_ r: Int, _ c: Int, _ x: Cell?) {
        if x == nil, r >= rows.count { return }
        reach(r)
        let f = rows[r].find(c)
        if let n = x { if f.hit { rows[r].cells[f.i] = n } else { rows[r].cells.insert(n, at: f.i) } } else if f.hit { rows[r].cells.remove(at: f.i) }
    }
    /// Последние строка и столбец, где что-то есть
    var used: Area? {
        var a = Int.max, b = -1, c0 = Int.max, c1 = -1
        for (r, x) in rows.enumerated() {
            guard let f = x.cells.first(where: { !$0.blank }), let l = x.cells.last(where: { !$0.blank }) else { continue }
            a = min(a, r); b = r; c0 = min(c0, Int(f.c)); c1 = max(c1, Int(l.c))
        }
        return b >= 0 ? Area(a, c0, b, c1) : nil
    }
    func merge(_ r: Int, _ c: Int) -> Area? { merges.first { $0.has(r, c) } }
    /// Выделение растёт, пока не вберёт объединённые ячейки целиком
    func grown(_ a: Area) -> Area {
        var x = a
        if merges.isEmpty { return x }
        while true {
            let was = x
            for m in merges where m.meets(x) { x = x.union(m) }
            if was == x { return x }
        }
    }
    func col(_ c: Int) -> ColInfo? { cols.first { $0.a <= c && $0.b >= c } }
    /// Меняет свойства столбцов, не задевая соседних
    mutating func columns(_ a: Int, _ b: Int, _ f: (inout ColInfo) -> Void) {
        var out: [ColInfo] = [], at = a
        for x in cols {
            if x.b < a || x.a > b { out.append(x); continue }
            if x.a < a { var l = x; l.b = a - 1; out.append(l) }
            if x.a > at { var g = ColInfo(a: at, b: x.a - 1, w: nil); f(&g); out.append(g) }
            var m = x; m.a = max(a, x.a); m.b = min(b, x.b); f(&m); out.append(m)
            at = m.b + 1
            if x.b > b { var t = x; t.a = b + 1; out.append(t) }
        }
        if at <= b { var g = ColInfo(a: at, b: b, w: nil); f(&g); out.append(g) }
        cols = out.sorted { $0.a < $1.a }
    }
    /// Перебор заполненных ячеек области
    @inline(__always) func each(_ a: Area, _ f: (Int, Cell) -> Void) {
        let end = min(a.r1, rows.count - 1)
        guard a.r0 <= end else { return }
        for r in a.r0...end {
            let n = rows[r].cells.count
            var i = rows[r].find(a.c0).i
            while i < n { let x = rows[r].cells[i]; if Int(x.c) > a.c1 { break }; f(r, x); i += 1 }
        }
    }
    var allTables: [TableArea] { tables }
    func table(_ r: Int, _ c: Int) -> TableArea? { tables.first { $0.area.has(r, c) } }
}

final class Sheet {
    static var ids = 0
    let id: Int
    var name: String, part: String, d = SheetData()
    var saved = 0                                      // при каком состоянии лист совпадает с файлом
    var hidden = false, wasID = "", rid = ""
    var savedArts = 0, savedRemarks = 0
    var cond: CondSet? = nil                           // посчитанное условное форматирование
    // Где стоял курсор: у каждого листа своё место
    var sel: [Area] = [Area(Pos(0, 0))], active = Pos(0, 0), scroll = CGPoint.zero, zoom = 1.0
    init(_ n: String, _ p: String) { Sheet.ids += 1; id = Sheet.ids; name = n; part = p }
    var dirty: Bool { d.rev != saved }
}
