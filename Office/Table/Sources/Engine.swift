// Пересчёт. После правки считаются только те формулы, на которые она влияет, на любом листе книги.
import Foundation

extension Err: Error {}

enum Val {
    case one(Value), mat(Mat), ref(Sheet, Area), many([(Sheet, Area)])
}
struct Ctx { let sheet: Sheet, p: Pos, arr: Bool, deep: Int
    var whole: Ctx { Ctx(sheet: sheet, p: p, arr: true, deep: deep) }
}

final class Engine {
    unowned let book: Book
    init(_ b: Book) { book = b }

    // Кто от кого зависит
    private final class Span { let sheet: Int, area: Area; var users: [Int] = []; init(_ s: Int, _ a: Area) { sheet = s; area = a } }
    private struct AreaKey: Hashable { let s: Int, a: Area }
    private var cells: [Int: [Int]] = [:], spans: [AreaKey: Span] = [:], byCol: [Int: [Span]] = [:], broad: [Int: [Span]] = [:]
    private var moving: Set<Int> = []                  // СЕГОДНЯ, СМЕЩ и подобные: считаются каждый раз
    private(set) var ready = false
    private(set) var loops = false                     // формулы ссылаются сами на себя по кругу

    static func key(_ s: Int, _ r: Int, _ c: Int) -> Int { s << 36 | r << 14 | c }
    private static func place(_ k: Int) -> (s: Int, r: Int, c: Int) { (k >> 36, (k >> 14) & 0x3FFFFF, k & 0x3FFF) }
    func forget() { ready = false }

    /// Ссылки формулы, стоящей в ячейке p
    func sources(_ f: Formula, _ s: Sheet, _ p: Pos, _ deep: Int = 0) -> [(sheet: Sheet, area: Area)] {
        var out: [(sheet: Sheet, area: Area)] = []
        for t in f.toks {
            switch t {
            case .ref(let n, let r):
                if let x = n == nil ? s : book.sheet(n!) { let q = r.at(p); if q.r >= 0, q.c >= 0, q.r < maxRow, q.c < maxCol { out.append((sheet: x, area: Area(q))) } }
            case .area(let n, let a, let b, _):
                if let x = n == nil ? s : book.sheet(n!) { let u = a.at(p), v = b.at(p); if min(u.r, v.r) >= 0, min(u.c, v.c) >= 0, max(u.r, v.r) < maxRow, max(u.c, v.c) < maxCol { out.append((sheet: x, area: Area(u, v))) } }
            case .name(let n, let w): if deep < 8, let g = book.name(w, n ?? s.name) { out += sources(g, s, Pos(0, 0), deep + 1) }
            case .table(let w): if let q = book.tableArea(w, s, p) { out.append((sheet: q.0, area: q.1)) }
            default: break
            }
        }
        return out
    }
    private func add(_ f: Formula, _ s: Sheet, _ r: Int, _ c: Int) {
        let k = Engine.key(s.id, r, c)
        if f.volatile { moving.insert(k) }
        for (x, a) in sources(f, s, Pos(r, c)) {
            if a.one { cells[Engine.key(x.id, a.r0, a.c0), default: []].append(k); continue }
            let q = AreaKey(s: x.id, a: a)
            if let g = spans[q] { if g.users.last != k { g.users.append(k) }; continue }
            let g = Span(x.id, a)
            g.users.append(k); spans[q] = g
            if a.wide > 64 { broad[x.id, default: []].append(g) } else { for i in a.c0...a.c1 { byCol[x.id << 14 | i, default: []].append(g) } }
        }
    }
    func build() {
        if ready { return }
        cells = [:]; spans = [:]; byCol = [:]; broad = [:]; moving = []
        for s in book.sheets { for r in s.d.rows.indices { for x in s.d.rows[r].cells { if let f = x.f { add(f, s, r, Int(x.c)) } } } }
        ready = true
    }
    /// Новая формула. Связи прежней остаются: лишний пересчёт не вредит, а искать их дольше
    func learn(_ s: Sheet, _ r: Int, _ c: Int, _ f: Formula) { if ready { add(f, s, r, c) } }

    private func users(_ s: Int, _ r: Int, _ c: Int, _ f: (Int) -> Void) {
        if let l = cells[Engine.key(s, r, c)] { l.forEach(f) }
        if let l = byCol[s << 14 | c] { for g in l where r >= g.area.r0 && r <= g.area.r1 { g.users.forEach(f) } }
        if let l = broad[s] { for g in l where g.area.has(r, c) { g.users.forEach(f) } }
    }

    // MARK: Пересчёт

    private var todo: [Int: UInt8] = [:]               // 1 — ждёт, 2 — считается, 3 — готово
    private var done: [Int: Value] = [:]
    private var spill: [Int: (Mat, Pos)] = [:]
    private var mats: [AreaKey: Mat] = [:]
    var now = Date()
    private(set) var stamp = 0                         // растёт с каждым пересчётом: по нему видно, что значения могли поменяться

    /// changed — что поменял пользователь; all — всё заново
    func run(_ changed: [(Sheet, Area)], all: Bool = false, missing: Bool = false) {
        build()
        stamp += 1
        todo = [:]; done = [:]; mats = [:]; loops = false; now = Date()
        var line: [Int] = []
        func want(_ k: Int) { if todo[k] == nil { todo[k] = 1; line.append(k) } }
        moving.forEach(want)
        if all || missing {
            for s in book.sheets { for r in s.d.rows.indices { for x in s.d.rows[r].cells { if let f = x.f, all || (x.v.isEmpty && f.node != nil) { want(Engine.key(s.id, r, Int(x.c))) } } } }
        }
        for (s, a) in changed {
            // Сами изменённые ячейки с формулами
            s.d.each(a) { r, x in if x.f != nil { want(Engine.key(s.id, r, Int(x.c))) } }
            if a.count <= cells.count { for r in a.r0...min(a.r1, a.r0 + a.count) where a.count <= 200_000 { for c in a.c0...a.c1 { cells[Engine.key(s.id, r, c)]?.forEach(want) } } }
            if a.count > cells.count || a.count > 200_000 { for (k, l) in cells { let p = Engine.place(k); if p.s == s.id, a.has(p.r, p.c) { l.forEach(want) } } }
            for g in spans.values where g.sheet == s.id && g.area.meets(a) { g.users.forEach(want) }
        }
        var i = 0
        while i < line.count {
            let p = Engine.place(line[i])
            i += 1
            users(p.s, p.r, p.c, want)
            // Формула массива меняет всю свою область
            if let s = book.byID(p.s), let a = s.d.cell(p.r, p.c)?.f?.area, !a.one { for r in a.r0...a.r1 { for c in a.c0...a.c1 { users(p.s, r, c, want) } } }
        }
        guard !line.isEmpty else { return }
        let order = line.sorted()
        // Длинные цепочки формул уходят глубоко, поэтому счёт идёт в своём потоке с большим запасом
        let end = DispatchSemaphore(value: 0)
        let t = Thread { [self] in
            for k in order where todo[k] == 1 { _ = solve(k) }
            end.signal()
        }
        t.stackSize = 512 << 20
        t.qualityOfService = .userInteractive
        t.start()
        end.wait()
        commit()
        todo = [:]; done = [:]; mats = [:]
    }
    private func commit() {
        var fresh = Set<Int>()
        for (k, v) in done {
            let p = Engine.place(k)
            guard let s = book.byID(p.s), p.r < s.d.rows.count else { continue }
            let f = s.d.rows[p.r].find(p.c)
            guard f.hit, !s.d.rows[p.r].cells[f.i].v.same(v) else { continue }
            s.d.rows[p.r].cells[f.i].v = v
            fresh.insert(p.s)
        }
        for (k, m) in spill {
            let p = Engine.place(k)
            guard let s = book.byID(p.s), let a = s.d.cell(p.r, p.c)?.f?.area else { continue }
            for r in a.r0...a.r1 { for c in a.c0...a.c1 where r != a.r0 || c != a.c0 {
                let v = m.0.wide(r - a.r0, c - a.c0), old = s.d.cell(r, c)
                if old?.v.same(v) == true { continue }
                s.d.set(r, c, Cell(c, Int(old?.s ?? 0), v))
                fresh.insert(p.s)
            } }
        }
        spill = [:]
        for i in fresh { book.byID(i)?.d.touch() }
    }
    private func solve(_ k: Int) -> Value {
        if todo[k] == 3 { return done[k] ?? .empty }
        let p = Engine.place(k)
        guard let s = book.byID(p.s), let x = s.d.cell(p.r, p.c), let f = x.f else { todo[k] = 3; return .empty }
        if todo[k] == 2 { loops = true; return .num(0) }
        guard let n = f.node else { todo[k] = 3; done[k] = x.v; return x.v }
        todo[k] = 2
        var v: Value
        let ctx = Ctx(sheet: s, p: Pos(p.r, p.c), arr: f.area != nil, deep: 0)
        do {
            let r = try eval(n, ctx)
            if f.area != nil {
                let m = try mat(r)
                v = m.at(0, 0)
                spill[k] = (m, Pos(p.r, p.c))
            } else { v = try one(r, ctx) }
            if case .empty = v { v = .num(0) }
            if case .num(let d) = v, !d.isFinite { v = .err(.num) }
        } catch let e as Err { v = .err(e) } catch { v = .err(.value) }
        todo[k] = 3; done[k] = v
        return v
    }

    // MARK: Чтение ячеек

    @inline(__always) private func fresh(_ s: Sheet, _ r: Int, _ x: Cell) -> Value {
        guard x.f != nil else { return x.v }
        let k = Engine.key(s.id, r, Int(x.c))
        return todo[k] == nil ? x.v : solve(k)
    }
    func value(_ s: Sheet, _ r: Int, _ c: Int) -> Value {
        guard let x = s.d.cell(r, c) else { return .empty }
        if x.f == nil, !spill.isEmpty || !arrays(s).isEmpty, let a = arrays(s).first(where: { $0.has(r, c) }) {
            let k = Engine.key(s.id, a.r0, a.c0)
            if todo[k] != nil { _ = solve(k); if let m = spill[k] { return m.0.wide(r - a.r0, c - a.c0) } }
        }
        return fresh(s, r, x)
    }
    private func arrays(_ s: Sheet) -> [Area] { book.arrays[s.id] ?? [] }
    /// Перебор заполненных ячеек: для сумм и подсчётов
    func each(_ s: Sheet, _ a: Area, _ f: (Value) throws -> Void) rethrows {
        let slow = !arrays(s).isEmpty, end = min(a.r1, s.d.rows.count - 1)
        guard a.r0 <= end else { return }
        for r in a.r0...end {
            let n = s.d.rows[r].cells.count
            var i = s.d.rows[r].find(a.c0).i
            while i < n {
                let x = s.d.rows[r].cells[i]
                if Int(x.c) > a.c1 { break }
                try f(slow ? value(s, r, Int(x.c)) : fresh(s, r, x))
                i += 1
            }
        }
    }
    func mat(_ s: Sheet, _ a: Area) -> Mat {
        let k = AreaKey(s: s.id, a: a)
        if let m = mats[k] { return m }
        let end = min(a.r1, s.d.rows.count - 1), w = min(a.c1, max(a.c0, a.wide > 2000 ? (s.d.used?.c1 ?? a.c0) : a.c1)) - a.c0 + 1
        var d = ContiguousArray<Value>(repeating: .empty, count: max(0, end - a.r0 + 1) * w)
        if a.r0 <= end {
            let slow = !arrays(s).isEmpty
            for r in a.r0...end {
                let n = s.d.rows[r].cells.count
                var i = s.d.rows[r].find(a.c0).i
                while i < n {
                    let x = s.d.rows[r].cells[i], c = Int(x.c)
                    if c > a.c0 + w - 1 { break }
                    d[(r - a.r0) * w + c - a.c0] = slow ? value(s, r, c) : fresh(s, r, x)
                    i += 1
                }
            }
        }
        let m = Mat(a.high, w, d)
        if a.count > 32 { mats[k] = m }
        return m
    }
    func mat(_ v: Val) throws -> Mat {
        switch v {
        case .one(let x): return Mat(x)
        case .mat(let m): return m
        case .ref(let s, let a): return a.one ? Mat(value(s, a.r0, a.c0)) : mat(s, a)
        case .many: throw Err.value
        }
    }
    /// Одно значение: из области берётся ячейка своей строки или столбца
    func one(_ v: Val, _ x: Ctx) throws -> Value {
        switch v {
        case .one(let k): return k
        case .mat(let m): return m.at(0, 0)
        case .many: throw Err.value
        case .ref(let s, let a):
            if a.one { return value(s, a.r0, a.c0) }
            if a.wide == 1, x.p.r >= a.r0, x.p.r <= a.r1 { return value(s, x.p.r, a.c0) }
            if a.high == 1, x.p.c >= a.c0, x.p.c <= a.c1 { return value(s, a.r0, x.p.c) }
            throw Err.value
        }
    }

    // MARK: Выражения

    func eval(_ n: Node, _ x: Ctx) throws -> Val {
        switch n {
        case .val(let v): return .one(v)
        case .miss: return .one(.empty)
        case .arr(let m): return .mat(m)
        case .ref(let s, let r): return try .ref(sheet(s, x), area(r, r, x))
        case .area(let s, let a, let b): return try .ref(sheet(s, x), area(a, b, x))
        case .name(let s, let w):
            guard x.deep < 32, let f = book.name(w, s ?? x.sheet.name), let g = f.node else { throw Err.name }
            return try eval(g, Ctx(sheet: x.sheet, p: Pos(0, 0), arr: x.arr, deep: x.deep + 1))
        case .table(let w):
            guard let a = book.tableArea(w, x.sheet, x.p) else { throw Err.ref }
            return .ref(a.0, a.1)
        case .plus(let a): return try eval(a, x)
        case .neg(let a): return try lift(try eval(a, x), x) { .num(-(try Calc.num($0))) }
        case .pct(let a): return try lift(try eval(a, x), x) { .num(try Calc.num($0) / 100) }
        case .bin(let o, let a, let b):
            let u = try eval(a, x), v = try eval(b, x)
            if x.arr || Engine.isMat(u) || Engine.isMat(v) {
                let p = try mat(u), q = try mat(v)
                if p.rows * p.cols > 1 || q.rows * q.cols > 1 {
                    let r = max(p.rows, q.rows), c = max(p.cols, q.cols)
                    guard r * c < 40_000_000 else { throw Err.num }
                    let tall = min(r, max(p.rows == 1 ? 1 : p.tall, q.rows == 1 ? 1 : q.tall))
                    var d = ContiguousArray<Value>()
                    d.reserveCapacity(tall * c)
                    for i in 0..<tall { for j in 0..<c { d.append(Calc.bin(o, p.wide(i, j), q.wide(i, j))) } }
                    return .mat(Mat(r, c, d))
                }
                return .one(Calc.bin(o, p.at(0, 0), q.at(0, 0)))
            }
            return .one(Calc.bin(o, try one(u, x), try one(v, x)))
        case .call(let f, let a):
            if x.arr, f.lift, a.count > 0 { return try spread(f, a, x) }
            return try f.run(Call(e: self, x: x, a: a))
        case .union(let l):
            var out: [(Sheet, Area)] = []
            for k in l { switch try eval(k, x) { case .ref(let s, let a): out.append((s, a)); case .many(let m): out += m; default: throw Err.value } }
            return .many(out)
        case .span(let a, let b):
            guard case .ref(let s, let p) = try eval(a, x), case .ref(let t, let q) = try eval(b, x), s === t else { throw Err.ref }
            return .ref(s, p.union(q))
        case .meet(let a, let b):
            guard case .ref(let s, let p) = try eval(a, x), case .ref(let t, let q) = try eval(b, x), s === t, let k = p.cut(q) else { throw Err.null }
            return .ref(s, k)
        }
    }
    private static func isMat(_ v: Val) -> Bool { if case .mat = v { return true }; return false }
    private func sheet(_ n: String?, _ x: Ctx) throws -> Sheet { guard let w = n else { return x.sheet }; guard let s = book.sheet(w) else { throw Err.ref }; return s }
    private func area(_ a: Ref, _ b: Ref, _ x: Ctx) throws -> Area {
        let p = a.at(x.p), q = b.at(x.p)
        guard min(p.r, q.r) >= 0, min(p.c, q.c) >= 0, max(p.r, q.r) < maxRow, max(p.c, q.c) < maxCol else { throw Err.ref }
        return Area(p, q)
    }
    private func lift(_ v: Val, _ x: Ctx, _ f: (Value) throws -> Value) throws -> Val {
        if x.arr || Engine.isMat(v) {
            let m = try mat(v)
            if m.rows * m.cols > 1 {
                return .mat(Mat(m.rows, m.cols, ContiguousArray(m.data.map { k -> Value in do { return try f(k) } catch let e as Err { return .err(e) } catch { return .err(.value) } })))
            }
            return .one(try f(m.at(0, 0)))
        }
        return .one(try f(try one(v, x)))
    }
    /// Функция одного значения внутри формулы массива применяется к каждому
    private func spread(_ f: Fn, _ a: [Node], _ x: Ctx) throws -> Val {
        var ms: [Mat?] = [], r = 1, c = 1
        for n in a {
            if case .miss = n { ms.append(nil); continue }
            let m: Mat
            do { m = try mat(try eval(n, x)) } catch let e as Err { m = Mat(.err(e)) }
            ms.append(m); r = max(r, m.rows); c = max(c, m.cols)
        }
        let flat = Ctx(sheet: x.sheet, p: x.p, arr: false, deep: x.deep)
        func get(_ i: Int, _ j: Int) throws -> Value { try one(try f.run(Call(e: self, x: flat, a: ms.map { $0.map { .val($0.wide(i, j)) } ?? .miss })), flat) }
        if r * c == 1 { return .one(try get(0, 0)) }
        let tall = min(r, max(1, ms.compactMap { $0.map { $0.rows == 1 ? 1 : $0.tall } }.max() ?? r))
        var d = ContiguousArray<Value>()
        d.reserveCapacity(tall * c)
        for i in 0..<tall { for j in 0..<c { do { d.append(try get(i, j)) } catch let e as Err { d.append(.err(e)) } } }
        return .mat(Mat(r, c, d))
    }
}

/// Действия над значениями
enum Calc {
    static func num(_ v: Value) throws -> Double {
        switch v {
        case .num(let x): return x
        case .empty: return 0
        case .bool(let b): return b ? 1 : 0
        case .err(let e): throw e
        case .text(let t): if let x = Typed.number(t.s) { return x }; throw Err.value
        }
    }
    static func text(_ v: Value) throws -> String {
        switch v {
        case .num(let x): return NumFmt.general(x)
        case .empty: return ""
        case .bool(let b): return b ? (Loc.english ? "TRUE" : "ИСТИНА") : (Loc.english ? "FALSE" : "ЛОЖЬ")
        case .err(let e): throw e
        case .text(let t): return t.s
        }
    }
    static func bool(_ v: Value) throws -> Bool {
        switch v {
        case .bool(let b): return b
        case .num(let x): return x != 0
        case .empty: return false
        case .err(let e): throw e
        case .text(let t): let u = t.s.uppercased(); if u == "TRUE" || u == "ИСТИНА" { return true }; if u == "FALSE" || u == "ЛОЖЬ" { return false }; throw Err.value
        }
    }
    private static func rank(_ v: Value) -> Int { switch v { case .num, .empty: return 0; case .text: return 1; case .bool: return 2; case .err: return 3 } }
    /// −1, 0, 1. Числа меньше текста, текст меньше логических
    static func order(_ a: Value, _ b: Value) -> Int {
        switch (a, b) {
        case (.num(let x), .num(let y)): return x == y || near(x, y) ? 0 : (x < y ? -1 : 1)
        case (.text(let x), .text(let y)): return x === y ? 0 : words(x.s, y.s)
        case (.bool(let x), .bool(let y)): return x == y ? 0 : (x ? 1 : -1)
        case (.empty, .empty): return 0
        case (.empty, .text(let y)): return y.s.isEmpty ? 0 : -1
        case (.text(let x), .empty): return x.s.isEmpty ? 0 : 1
        case (.empty, .num(let y)): return y == 0 ? 0 : (y > 0 ? -1 : 1)
        case (.num(let x), .empty): return x == 0 ? 0 : (x < 0 ? -1 : 1)
        case (.empty, .bool(let y)): return y ? -1 : 0
        case (.bool(let x), .empty): return x ? 1 : 0
        default: let p = rank(a), q = rank(b); return p == q ? 0 : (p < q ? -1 : 1)
        }
    }
    static func words(_ a: String, _ b: String) -> Int { switch a.compare(b, options: [.caseInsensitive], range: nil, locale: Locale.current) { case .orderedAscending: return -1; case .orderedDescending: return 1; default: return 0 } }
    private static func near(_ x: Double, _ y: Double) -> Bool { let d = abs(x - y); return d > 0 && d < max(abs(x), abs(y)) * 4e-16 }

    static func bin(_ o: String, _ a: Value, _ b: Value) -> Value {
        if case .err = a { return a }
        if case .err = b { return b }
        do {
            switch o {
            case "+", "-":
                let x = try num(a), y = try num(b), r = o == "+" ? x + y : x - y
                // Остаток двоичного округления: 0,3−0,1−0,2 должно быть нулём
                return .num(abs(r) < max(abs(x), abs(y)) * 1e-15 ? 0 : r)
            case "*": return .num(try num(a) * num(b))
            case "/": let y = try num(b), x = try num(a); return y == 0 ? .err(.div0) : .num(x / y)
            case "^": let x = try num(a), y = try num(b), r = pow(x, y); return x == 0 && y == 0 || !r.isFinite ? .err(x == 0 && y < 0 ? .div0 : .num) : .num(r)
            case "&": return .str(try text(a) + text(b))
            case "=": return .bool(order(a, b) == 0)
            case "<>": return .bool(order(a, b) != 0)
            case "<": return .bool(order(a, b) < 0)
            case ">": return .bool(order(a, b) > 0)
            case "<=": return .bool(order(a, b) <= 0)
            case ">=": return .bool(order(a, b) >= 0)
            default: return .err(.value)
            }
        } catch let e as Err { return .err(e) } catch { return .err(.value) }
    }
}

/// Условие вида «>=10», «Мос*», «<>»
struct Crit {
    private enum Kind { case value(Value), text(String), mask([Character]), blank }
    private let op: String, kind: Kind
    init(_ v: Value) {
        guard case .text(let t) = v else { op = "="; if case .empty = v { kind = .value(.num(0)) } else { kind = .value(v) }; return }
        var s = t.s, o = "="
        for k in ["<>", "<=", ">=", "=", "<", ">"] where s.hasPrefix(k) { o = k; s = String(s.dropFirst(k.count)); break }
        op = o
        if s.isEmpty { kind = t.s.isEmpty ? .text("") : .blank } else if let n = Typed.number(s) { kind = .value(.num(n)) } else if let e = Err.of(s) { kind = .value(.err(e)) } else {
            let u = s.uppercased()
            if u == "TRUE" || u == "ИСТИНА" { kind = .value(.bool(true)) } else if u == "FALSE" || u == "ЛОЖЬ" { kind = .value(.bool(false)) }
            else if s.contains("*") || s.contains("?") { kind = .mask(Array(s.lowercased())) } else { kind = .text(s.lowercased()) }
        }
    }
    func fits(_ v: Value) -> Bool {
        switch kind {
        case .blank: return op == "=" ? v.isEmpty : (op == "<>" ? !v.isEmpty : false)
        case .text(let s):
            if s.isEmpty { let e = v.isEmpty || v.string == ""; return op == "<>" ? !e : e }
            guard case .text(let t) = v else { return op == "<>" }
            if op == "=" { return t.s.lowercased() == s }
            if op == "<>" { return t.s.lowercased() != s }
            let k = Calc.words(t.s, s)
            return op == "<" ? k < 0 : (op == ">" ? k > 0 : (op == "<=" ? k <= 0 : k >= 0))
        case .mask(let m): let hit = v.string.map { Crit.match(m, Array($0.lowercased())) } ?? false; return op == "<>" ? !hit : hit
        case .value(let w):
            switch (v, w) {
            case (.num(let a), .num(let b)):
                switch op { case "=": return a == b; case "<>": return a != b; case "<": return a < b; case ">": return a > b; case "<=": return a <= b; default: return a >= b }
            case (.text(let t), .num(let b)):
                guard op == "=" || op == "<>" else { return false }
                return (Typed.number(t.s) == b) == (op == "=")
            case (.bool(let a), .bool(let b)): return (a == b) == (op == "=")
            case (.err(let a), .err(let b)): return (a == b) == (op == "=")
            default: return op == "<>"
            }
        }
    }
    /// * — сколько угодно знаков, ? — один, ~ отменяет их особый смысл
    static func match(_ p: [Character], _ s: [Character]) -> Bool {
        var i = 0, j = 0, star = -1, mark = 0
        while j < s.count {
            if i < p.count, p[i] == "*" { star = i; mark = j; i += 1; continue }
            if i < p.count {
                let esc = p[i] == "~" && i + 1 < p.count
                if esc ? p[i + 1] == s[j] : (p[i] == "?" || p[i] == s[j]) { i += esc ? 2 : 1; j += 1; continue }
            }
            guard star >= 0 else { return false }
            mark += 1; j = mark; i = star + 1
        }
        while i < p.count, p[i] == "*" { i += 1 }
        return i == p.count
    }
}
