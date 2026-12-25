// Формула целиком: знаки, разобранное выражение и список того, от чего она зависит.
import Foundation

indirect enum Node {
    case val(Value), miss
    case ref(String?, Ref), area(String?, Ref, Ref)
    case name(String?, String), table(String)
    case neg(Node), pct(Node), plus(Node)
    case bin(String, Node, Node)
    case call(Fn, [Node])
    case arr(Mat)
    case union([Node]), span(Node, Node), meet(Node, Node)
}

/// Один и тот же объект у всех ячеек с такой же формулой
final class Formula {
    let toks: [Tok]
    let area: Area?                                    // формула массива занимает всю эту область
    var cm: String?                                    // пометка динамического массива из файла
    var extra: [(k: String, v: String)] = []           // свойства таблицы подстановки: возвращаются как были
    init(_ t: [Tok], area a: Area? = nil) { toks = t; area = a }

    private static var pool: [String: Formula] = [:]
    static func of(_ t: [Tok]) -> Formula {
        let k = t.text(Pos(0, 0), .key)
        if let f = pool[k] { return f }
        let f = Formula(t)
        pool[k] = f
        return f
    }
    /// Текст без «=»
    static func read(_ s: String, _ p: Pos, loc: Bool) throws -> Formula { of(try Lexer.read(s, p, loc: loc)) }
    func text(_ p: Pos, _ how: Spell) -> String { toks.text(p, how) }

    /// nil — в формуле есть то, чего программа не умеет: значение остаётся тем, что посчитал Excel
    lazy var node: Node? = {
        var p = Parser(toks)
        return try? p.all()
    }()
    lazy var volatile: Bool = toks.contains { if case .fn(let f) = $0 { return ["TODAY", "NOW", "RAND", "RANDBETWEEN", "OFFSET", "INDIRECT"].contains(f) }; return false }
    lazy var link: Bool = { for t in toks { if case .fn(let f) = t { return f == "HYPERLINK" }; if case .space = t { continue }; return false }; return false }()
}

struct Parser {
    private let t: [Tok]
    private var i = 0
    struct Bad: Error {}
    init(_ l: [Tok]) { t = l }

    private mutating func spaces() -> Bool { var s = false; while i < t.count, case .space = t[i] { i += 1; s = true }; return s }
    private mutating func op() -> String? { _ = spaces(); if i < t.count, case .op(let o) = t[i] { return o }; return nil }

    mutating func all() throws -> Node {
        let n = try compare()
        _ = spaces()
        guard i == t.count else { throw Bad() }
        return n
    }
    private mutating func compare() throws -> Node {
        var a = try concat()
        while let o = op(), ["=", "<>", "<", ">", "<=", ">="].contains(o) { i += 1; a = .bin(o, a, try concat()) }
        return a
    }
    private mutating func concat() throws -> Node {
        var a = try sum()
        while let o = op(), o == "&" { i += 1; a = .bin(o, a, try sum()) }
        return a
    }
    private mutating func sum() throws -> Node {
        var a = try product()
        while let o = op(), o == "+" || o == "-" { i += 1; a = .bin(o, a, try product()) }
        return a
    }
    private mutating func product() throws -> Node {
        var a = try power()
        while let o = op(), o == "*" || o == "/" { i += 1; a = .bin(o, a, try power()) }
        return a
    }
    private mutating func power() throws -> Node {
        var a = try sign()
        while let o = op(), o == "^" { i += 1; a = .bin(o, a, try sign()) }
        return a
    }
    /// Минус у Excel сильнее степени: −2^2 = 4
    private mutating func sign() throws -> Node {
        if let o = op() { if o == "-" { i += 1; return .neg(try sign()) }; if o == "+" { i += 1; return .plus(try sign()) } }
        var a = try span()
        while let o = op(), o == "%" { i += 1; a = .pct(a) }
        return a
    }
    private static func isRef(_ n: Node) -> Bool {
        switch n { case .ref, .area, .name, .table, .span, .meet, .union: return true; case .call(let f, _): return ["OFFSET", "INDIRECT", "INDEX", "CHOOSE", "IF"].contains(f.name); default: return false }
    }
    private mutating func span() throws -> Node {
        var a = try atom()
        while Parser.isRef(a) {
            let s = i, gap = spaces()
            if i < t.count, case .op(let o) = t[i], o == ":" { i += 1; a = .span(a, try atom()); continue }
            if gap, i < t.count {
                switch t[i] { case .ref, .area, .name, .table: a = .meet(a, try atom()); continue; default: break }
            }
            i = s
            break
        }
        return a
    }
    private mutating func atom() throws -> Node {
        _ = spaces()
        guard i < t.count else { throw Bad() }
        let k = t[i]
        i += 1
        switch k {
        case .num(let v, _): return .val(.num(v))
        case .str(let s): return .val(.str(s))
        case .bool(let b): return .val(.bool(b))
        case .err(let e): return .val(.err(e))
        case .ref(let n, let r): if let x = n, x.contains("[") || x.contains(":") { throw Bad() }; return .ref(n, r)
        case .area(let n, let a, let b, _): if let x = n, x.contains("[") || x.contains(":") { throw Bad() }; return .area(n, a, b)
        case .name(let n, let w): if let x = n, x.contains("[") { throw Bad() }; return .name(n, w)
        case .table(let w): return .table(w)
        case .open:
            var l = [try compare()]
            while true {
                _ = spaces()
                guard i < t.count else { throw Bad() }
                if case .sep = t[i] { i += 1; l.append(try compare()); continue }
                if case .close = t[i] { i += 1; break }
                throw Bad()
            }
            return l.count == 1 ? l[0] : .union(l)
        case .arr: return .arr(try constants())
        case .fn(let f):
            guard let fn = Fn.table[f], i < t.count, case .open = t[i] else { throw Bad() }
            i += 1
            var a: [Node] = []
            _ = spaces()
            if i < t.count, case .close = t[i] { i += 1 } else {
                while true {
                    _ = spaces()
                    guard i < t.count else { throw Bad() }
                    switch t[i] { case .sep, .close: a.append(.miss); default: a.append(try compare()) }
                    _ = spaces()
                    guard i < t.count else { throw Bad() }
                    if case .sep = t[i] { i += 1; continue }
                    if case .close = t[i] { i += 1; break }
                    throw Bad()
                }
            }
            guard a.count >= fn.low, a.count <= fn.high else { throw Bad() }
            return .call(fn, a)
        default: throw Bad()
        }
    }
    private mutating func constants() throws -> Mat {
        var rows: [[Value]] = [[]], minus = false
        while i < t.count {
            let k = t[i]
            i += 1
            switch k {
            case .space: continue
            case .num(let v, _): rows[rows.count - 1].append(.num(minus ? -v : v)); minus = false
            case .str(let s): rows[rows.count - 1].append(.str(s))
            case .bool(let b): rows[rows.count - 1].append(.bool(b))
            case .err(let e): rows[rows.count - 1].append(.err(e))
            case .op(let o) where o == "-": minus = true
            case .op(let o) where o == "+": minus = false
            case .sep: continue
            case .row: rows.append([])
            case .arrEnd:
                let w = rows[0].count
                guard w > 0, rows.allSatisfy({ $0.count == w }) else { throw Bad() }
                return Mat(rows.count, w, ContiguousArray(rows.joined()))
            default: throw Bad()
            }
        }
        throw Bad()
    }
}

/// Прямоугольник значений
final class Mat {
    let rows: Int, cols: Int, tall: Int                // tall — сколько строк лежит в data; ниже всё пусто
    var data: ContiguousArray<Value>
    init(_ r: Int, _ c: Int, _ d: ContiguousArray<Value>) { rows = r; cols = c; data = d; tall = c > 0 ? d.count / c : 0 }
    init(_ v: Value) { rows = 1; cols = 1; data = [v]; tall = 1 }
    @inline(__always) func at(_ r: Int, _ c: Int) -> Value { r < tall ? data[r * cols + c] : .empty }
    /// Как в Excel: одинокая строка или столбец повторяется, чего не хватает — #Н/Д
    func wide(_ r: Int, _ c: Int) -> Value {
        let a = rows == 1 ? 0 : r, b = cols == 1 ? 0 : c
        return a < rows && b < cols ? at(a, b) : .err(.na)
    }
    enum Key: Hashable { case n(Double), s(String), b(Bool) }
    static func key(_ v: Value) -> Key? {
        switch v { case .num(let x): return .n(x); case .text(let t): return .s(t.s.lowercased()); case .bool(let b): return .b(b); default: return nil }
    }
    private var finds: [Int: [Key: Int]] = [:]
    /// Первая строка с таким значением. Список составляется один раз, поэтому тысячи ВПР по одной таблице не тормозят
    func row(of k: Key, in c: Int) -> Int? {
        if let d = finds[c] { return d[k] }
        var d: [Key: Int] = [:]
        for r in 0..<tall { if let x = Mat.key(data[r * cols + c]), d[x] == nil { d[x] = r } }
        finds[c] = d
        return d[k]
    }
    func col(of k: Key, in r: Int) -> Int? { (0..<cols).first { Mat.key(at(r, $0)) == k } }
}
