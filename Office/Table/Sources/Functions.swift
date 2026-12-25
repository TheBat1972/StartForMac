// Функции листа. lift — функция одного значения: в формуле массива она применяется к каждой ячейке области.
import Foundation

final class Fn {
    let name: String, low: Int, high: Int, lift: Bool, run: (Call) throws -> Val
    init(_ n: String, _ l: Int, _ h: Int, _ s: Bool, _ f: @escaping (Call) throws -> Val) { name = n; low = l; high = h; lift = s; run = f }
    static let table: [String: Fn] = {
        var d: [String: Fn] = [:]
        for l in [Fn.math(), Fn.stats(), Fn.logic(), Fn.search(), Fn.words(), Fn.dates(), Fn.info(), Fn.money()] { for f in l { d[f.name] = f } }
        return d
    }()
    /// Функция чисел
    static func n1(_ n: String, _ f: @escaping (Double) throws -> Double) -> Fn {
        Fn(n, 1, 1, true) { c in let v = try f(try c.num(0)); if !v.isFinite { throw Err.num }; return .one(.num(v)) }
    }
    static func v(_ n: String, _ l: Int, _ h: Int, _ f: @escaping (Call) throws -> Value) -> Fn { Fn(n, l, h, true) { .one(try f($0)) } }
    static func all(_ n: String, _ l: Int, _ h: Int, _ f: @escaping (Call) throws -> Value) -> Fn { Fn(n, l, h, false) { .one(try f($0)) } }
}

struct Call {
    let e: Engine, x: Ctx, a: [Node]
    func has(_ i: Int) -> Bool { guard i < a.count else { return false }; if case .miss = a[i] { return false }; return true }
    func raw(_ i: Int) throws -> Val { try e.eval(a[i], x) }
    func any(_ i: Int) throws -> Value { try e.one(try raw(i), x) }
    func num(_ i: Int) throws -> Double { try Calc.num(try any(i)) }
    func num(_ i: Int, _ d: Double) throws -> Double { has(i) ? try num(i) : d }
    func int(_ i: Int) throws -> Int { let v = try num(i); guard abs(v) < 1e15 else { throw Err.num }; return Int(v.rounded(.down)) }
    func int(_ i: Int, _ d: Int) throws -> Int { has(i) ? try int(i) : d }
    func str(_ i: Int) throws -> String { try Calc.text(try any(i)) }
    func bool(_ i: Int) throws -> Bool { try Calc.bool(try any(i)) }
    func bool(_ i: Int, _ d: Bool) throws -> Bool { has(i) ? try bool(i) : d }
    func mat(_ i: Int) throws -> Mat { try e.mat(try e.eval(a[i], x.whole)) }
    func ref(_ i: Int) throws -> (Sheet, Area) { if case .ref(let s, let r) = try raw(i) { return (s, r) }; throw Err.value }

    /// Все значения аргументов подряд. direct — значение написано прямо в формуле, а не взято из ячейки
    func each(_ from: Int = 0, _ f: (Value, Bool) throws -> Void) throws {
        for i in from..<a.count {
            if case .miss = a[i] { try f(.empty, true); continue }
            switch try e.eval(a[i], x) {
            case .one(let v): try f(v, true)
            case .mat(let m): for v in m.data { try f(v, false) }
            case .ref(let s, let r): try e.each(s, r) { try f($0, false) }
            case .many(let l): for (s, r) in l { try e.each(s, r) { try f($0, false) } }
            }
        }
    }
    /// Только числа: текст в ячейках пропускается, ошибка останавливает
    func nums(_ from: Int = 0, _ f: (Double) throws -> Void) throws {
        try each(from) { v, direct in
            switch v {
            case .num(let d): try f(d)
            case .err(let k): throw k
            case .empty: if direct { try f(0) }
            default: if direct { try f(try Calc.num(v)) }
            }
        }
    }
    func list(_ from: Int = 0) throws -> [Double] { var l: [Double] = []; try nums(from) { l.append($0) }; return l }
    /// Числа одного аргумента
    func list(at i: Int) throws -> [Double] { try Call(e: e, x: x, a: [a[i]]).list() }
}

extension Fn {
    private static func sum(_ c: Call) throws -> Double {
        // Поправка на округление: длинный столбец копеек складывается точно
        var s = 0.0, k = 0.0
        try c.nums { v in let y = v - k, t = s + y; k = (t - s) - y; s = t }
        return s
    }
    static func round(_ v: Double, _ d: Int, _ how: FloatingPointRoundingRule = .toNearestOrAwayFromZero) -> Double {
        if abs(d) > 300 || v == 0 { return d < -300 ? 0 : v }
        let k = pow(10, Double(abs(d))), x = d >= 0 ? v * k : v / k
        if !x.isFinite { return v }
        // 1,005·100 в памяти чуть меньше 100,5 — Excel этого не показывает
        let y = Double(String(format: "%.15g", x)) ?? x, r = y.rounded(how)
        return d >= 0 ? r / k : r * k
    }
    private static func step(_ v: Double, _ s: Double, up: Bool) -> Double {
        if s == 0 { return 0 }
        let q = Double(String(format: "%.14g", v / s)) ?? v / s
        return (up ? q.rounded(.up) : q.rounded(.down)) * s
    }
    private static func gcd(_ a: Double, _ b: Double) -> Double { var x = a, y = b; while y > 0.5 { let t = x.truncatingRemainder(dividingBy: y); x = y; y = t }; return x }
    private static func mod(_ a: Double, _ b: Double) throws -> Double { if b == 0 { throw Err.div0 }; let r = a - b * (a / b).rounded(.down); return abs(r) < abs(b) * 1e-13 ? 0 : r }

    static func math() -> [Fn] {
        var l: [Fn] = []
        l.append(all("SUM", 1, 255) { .num(try sum($0)) })
        l.append(all("PRODUCT", 1, 255) { c in var p = 1.0, n = 0; try c.nums { p *= $0; n += 1 }; return .num(n == 0 ? 0 : p) })
        l.append(all("SUMSQ", 1, 255) { c in var p = 0.0; try c.nums { p += $0 * $0 }; return .num(p) })
        l.append(all("SUMPRODUCT", 1, 255) { c in
            let m = try (0..<c.a.count).map { try c.mat($0) }
            guard m.allSatisfy({ $0.rows == m[0].rows && $0.cols == m[0].cols }) else { throw Err.value }
            var s = 0.0
            let n = (m.map { $0.data.count }.min() ?? 0)
            for i in 0..<n {
                var p = 1.0
                for k in m { switch k.data[i] { case .num(let v): p *= v; case .err(let e): throw e; default: p = 0 } }
                s += p
            }
            return .num(s)
        })
        l.append(v("ROUND", 1, 2) { .num(round(try $0.num(0), try $0.int(1, 0))) })
        l.append(v("ROUNDUP", 1, 2) { .num(round(try $0.num(0), try $0.int(1, 0), .awayFromZero)) })
        l.append(v("ROUNDDOWN", 1, 2) { .num(round(try $0.num(0), try $0.int(1, 0), .towardZero)) })
        l.append(v("TRUNC", 1, 2) { .num(round(try $0.num(0), try $0.int(1, 0), .towardZero)) })
        l.append(v("MROUND", 2, 2) { c in let x = try c.num(0), s = try c.num(1); if s == 0 { return .num(0) }; if x * s < 0 { throw Err.num }; return .num((x / s).rounded(.toNearestOrAwayFromZero) * s) })
        l.append(v("CEILING", 1, 2) { c in let s = try c.num(1, 1), x = try c.num(0); if x > 0, s < 0 { throw Err.num }; return .num(step(x, s, up: true)) })
        l.append(v("FLOOR", 1, 2) { c in let s = try c.num(1, 1), x = try c.num(0); if x > 0, s < 0 { throw Err.num }; return .num(step(x, s, up: false)) })
        l.append(v("CEILING.MATH", 1, 3) { c in let x = try c.num(0), s = abs(try c.num(1, 1)); return .num(try x < 0 && c.num(2, 0) != 0 ? -step(-x, s, up: true) : step(x, s, up: true)) })
        l.append(v("FLOOR.MATH", 1, 3) { c in let x = try c.num(0), s = abs(try c.num(1, 1)); return .num(try x < 0 && c.num(2, 0) != 0 ? -step(-x, s, up: false) : step(x, s, up: false)) })
        l.append(v("POWER", 2, 2) { c in Calc.bin("^", try c.any(0), try c.any(1)) })
        l.append(v("LOG", 1, 2) { c in let x = try c.num(0), b = try c.num(1, 10); if x <= 0 || b <= 0 { throw Err.num }; if b == 1 { throw Err.div0 }; return .num(b == 10 ? log10(x) : Foundation.log(x) / Foundation.log(b)) })
        l.append(v("MOD", 2, 2) { .num(try mod(try $0.num(0), try $0.num(1))) })
        l.append(v("QUOTIENT", 2, 2) { c in let b = try c.num(1); if b == 0 { throw Err.div0 }; return .num((try c.num(0) / b).rounded(.towardZero)) })
        l.append(all("GCD", 1, 255) { c in var g = 0.0; try c.nums { g = gcd(max(g, $0.rounded(.down)), min(g, $0.rounded(.down))) }; return .num(g) })
        l.append(all("LCM", 1, 255) { c in var g = 1.0; try c.nums { let x = $0.rounded(.down); g = x == 0 ? 0 : g / gcd(g, x) * x }; return .num(g) })
        l.append(v("COMBIN", 2, 2) { c in let n = Double(try c.int(0)), k = Double(try c.int(1)); if k < 0 || n < k { throw Err.num }; var r = 1.0; var i = 1.0; while i <= k { r = r * (n - k + i) / i; i += 1 }; return .num(r.rounded()) })
        l.append(v("PERMUT", 2, 2) { c in let n = Double(try c.int(0)), k = Double(try c.int(1)); if k < 0 || n < k { throw Err.num }; var r = 1.0; var i = 0.0; while i < k { r *= n - i; i += 1 }; return .num(r) })
        l.append(v("PI", 0, 0) { _ in .num(Double.pi) })
        l.append(all("RAND", 0, 0) { _ in .num(Double.random(in: 0..<1)) })
        l.append(all("RANDBETWEEN", 2, 2) { c in let a = try c.num(0).rounded(.up), b = try c.num(1).rounded(.down); if a > b { throw Err.num }; return .num((a + Double.random(in: 0..<1) * (b - a + 1)).rounded(.down)) })
        l.append(v("ATAN2", 2, 2) { c in let x = try c.num(0), y = try c.num(1); if x == 0, y == 0 { throw Err.div0 }; return .num(atan2(y, x)) })
        l.append(Fn("SEQUENCE", 1, 4, false) { c in
            let r = try c.int(0), w = try c.int(1, 1), s = try c.num(2, 1), k = try c.num(3, 1)
            guard r > 0, w > 0, r * w <= 2_000_000 else { throw Err.value }
            return .mat(Mat(r, w, ContiguousArray((0..<(r * w)).map { .num(s + Double($0) * k) })))
        })
        l.append(Fn("MMULT", 2, 2, false) { c in
            let a = try c.mat(0), b = try c.mat(1)
            guard a.cols == b.rows, a.rows * b.cols < 1_000_000 else { throw Err.value }
            var d = ContiguousArray<Value>()
            for i in 0..<a.rows { for j in 0..<b.cols { var s = 0.0; for k in 0..<a.cols { s += try Calc.num(a.at(i, k)) * Calc.num(b.at(k, j)) }; d.append(.num(s)) } }
            return .mat(Mat(a.rows, b.cols, d))
        })
        l.append(all("SUBTOTAL", 2, 255) { c in try total(try c.int(0), c, 1) })
        l.append(all("AGGREGATE", 3, 255) { c in try total(try c.int(0), c, 2, options: try c.int(1)) })
        l.append(n1("INT") { (Double(String(format: "%.15g", $0)) ?? $0).rounded(.down) })
        l.append(n1("ABS") { abs($0) })
        l.append(n1("SIGN") { $0 > 0 ? 1 : ($0 < 0 ? -1 : 0) })
        l.append(n1("SQRT") { if $0 < 0 { throw Err.num }; return $0.squareRoot() })
        l.append(n1("SQRTPI") { if $0 < 0 { throw Err.num }; return ($0 * .pi).squareRoot() })
        l.append(n1("EXP") { exp($0) })
        l.append(n1("LN") { if $0 <= 0 { throw Err.num }; return Foundation.log($0) })
        l.append(n1("LOG10") { if $0 <= 0 { throw Err.num }; return log10($0) })
        l.append(n1("SIN") { sin($0) })
        l.append(n1("COS") { cos($0) })
        l.append(n1("TAN") { tan($0) })
        l.append(n1("ASIN") { asin($0) })
        l.append(n1("ACOS") { acos($0) })
        l.append(n1("ATAN") { atan($0) })
        l.append(n1("SINH") { sinh($0) })
        l.append(n1("COSH") { cosh($0) })
        l.append(n1("TANH") { tanh($0) })
        l.append(n1("DEGREES") { $0 * 180 / .pi })
        l.append(n1("RADIANS") { $0 * .pi / 180 })
        l.append(n1("EVEN") { x in let s = x < 0 ? -1.0 : 1.0; return s * (abs(x) / 2).rounded(.up) * 2 })
        l.append(n1("ODD") { x in let s = x < 0 ? -1.0 : 1.0, a = abs(x).rounded(.up); return s * (a.truncatingRemainder(dividingBy: 2) == 0 ? a + 1 : a) })
        l.append(n1("FACT") { x in if x < 0 || x > 170 { throw Err.num }; var r = 1.0, i = 2.0; while i <= x.rounded(.down) { r *= i; i += 1 }; return r })
        let two: [(String, (Double, Double) -> Double)] = [("SUMX2MY2", { $0 * $0 - $1 * $1 }), ("SUMX2PY2", { $0 * $0 + $1 * $1 }), ("SUMXMY2", { ($0 - $1) * ($0 - $1) })]
        l += two.map { k in all(k.0, 2, 2) { c in let p = try pairs(c, 0, 1); return .num(p.reduce(0.0) { $0 + k.1($1.0, $1.1) }) } }
        return l
    }
    /// ПРОМЕЖУТОЧНЫЕ.ИТОГИ не считает строки, скрытые фильтром, и другие такие же итоги
    private static func total(_ k0: Int, _ c: Call, _ from: Int, options: Int? = nil) throws -> Value {
        let k = k0 > 100 ? k0 - 100 : k0, hide = k0 > 100 || options.map { [1, 3, 5, 7].contains($0) } == true, noErr = options.map { [2, 3, 6, 7].contains($0) } == true
        var l: [Double] = [], n = 0
        let last = options != nil && k >= 14 ? c.a.count - 1 : c.a.count
        for i in from..<last {
            guard case .ref(let s, let a) = try c.raw(i) else { if options != nil { l += try c.list(at: i); continue }; throw Err.value }
            let filters = ([s.d.filter].compactMap { $0 } + s.d.tableFilters.values).filter { !$0.rules.isEmpty }.map { $0.area }
            let end = min(a.r1, s.d.rows.count - 1)
            guard a.r0 <= end else { continue }
            for r in a.r0...end {
                if s.d.rows[r].hidden, hide || filters.contains(where: { r > $0.r0 && r <= $0.r1 }) { continue }
                let w = s.d.rows[r].cells.count
                var j = s.d.rows[r].find(a.c0).i
                while j < w {
                    let x = s.d.rows[r].cells[j]
                    j += 1
                    if Int(x.c) > a.c1 { break }
                    if let f = x.f, f.toks.contains(where: { if case .fn(let q) = $0 { return q == "SUBTOTAL" || q == "AGGREGATE" }; return false }) { continue }
                    switch c.e.value(s, r, Int(x.c)) {
                    case .num(let d): l.append(d); n += 1
                    case .err(let e): if noErr { continue }; if k == 3 { n += 1 } else if k != 2 { throw e }
                    case .empty: break
                    default: n += 1
                    }
                }
            }
        }
        switch k {
        case 1: if l.isEmpty { throw Err.div0 }; return .num(l.reduce(0, +) / Double(l.count))
        case 2: return .num(Double(l.count))
        case 3: return .num(Double(n))
        case 4: return .num(l.max() ?? 0)
        case 5: return .num(l.min() ?? 0)
        case 6: return .num(l.reduce(1, *))
        case 7: return .num(try variance(l, true).squareRoot())
        case 8: return .num(try variance(l, false).squareRoot())
        case 9: return .num(l.reduce(0, +))
        case 10: return .num(try variance(l, true))
        case 11: return .num(try variance(l, false))
        case 12: return .num(try part(l, 0.5))
        case 14, 15:
            let q = try c.int(c.a.count - 1), z = l.sorted()
            guard q >= 1, q <= z.count else { throw Err.num }
            return .num(k == 14 ? z[z.count - q] : z[q - 1])
        case 16: return .num(try part(l, try c.num(c.a.count - 1)))
        default: throw Err.value
        }
    }
    private static func variance(_ l: [Double], _ sample: Bool) throws -> Double {
        guard l.count > (sample ? 1 : 0) else { throw Err.div0 }
        let m = l.reduce(0, +) / Double(l.count)
        var s = 0.0
        for v in l { s += (v - m) * (v - m) }
        return s / Double(sample ? l.count - 1 : l.count)
    }
    private static func part(_ l: [Double], _ k: Double) throws -> Double {
        guard !l.isEmpty, k >= 0, k <= 1 else { throw Err.num }
        let s = l.sorted(), p = k * Double(s.count - 1), i = Int(p)
        return i + 1 < s.count ? s[i] + (p - Double(i)) * (s[i + 1] - s[i]) : s[i]
    }
    /// Пары чисел из двух областей
    private static func pairs(_ c: Call, _ i: Int, _ j: Int) throws -> [(Double, Double)] {
        let a = try c.mat(i), b = try c.mat(j)
        guard a.rows * a.cols == b.rows * b.cols else { throw Err.na }
        var out: [(Double, Double)] = []
        for k in 0..<min(a.data.count, b.data.count) {
            if case .err(let e) = a.data[k] { throw e }
            if case .err(let e) = b.data[k] { throw e }
            if let x = a.data[k].number, let y = b.data[k].number { out.append((x, y)) }
        }
        return out
    }
    private static func line(_ p: [(Double, Double)]) throws -> (k: Double, b: Double, r: Double) {       // y — первое, x — второе
        guard p.count > 1 else { throw Err.div0 }
        let n = Double(p.count)
        var my = 0.0, mx = 0.0, xy = 0.0, xx = 0.0, yy = 0.0
        for q in p { my += q.0; mx += q.1 }
        my /= n; mx /= n
        for q in p { let a = q.0 - my, b = q.1 - mx; xy += a * b; xx += b * b; yy += a * a }
        guard xx > 0 else { throw Err.div0 }
        return (k: xy / xx, b: my - xy / xx * mx, r: yy > 0 ? xy / (xx * yy).squareRoot() : 0)
    }

    // MARK: Итоги

    /// Строки, где выполнены все условия: пары «область, условие» начиная с from
    private static func rows(_ c: Call, _ from: Int, _ f: (Int) throws -> Void) throws {
        var ms: [(Mat, Crit)] = []
        var i = from
        while i + 1 < c.a.count { ms.append((try c.mat(i), Crit(try c.any(i + 1)))); i += 2 }
        guard let h = ms.first?.0 else { return }
        guard ms.allSatisfy({ $0.0.rows == h.rows && $0.0.cols == h.cols }) else { throw Err.value }
        // Ниже последней заполненной ячейки искать нечего, если только условие не «пусто»
        let n = ms.contains { !$0.1.fits(.empty) } ? (ms.filter { !$0.1.fits(.empty) }.map { $0.0.data.count }.min() ?? 0) : (ms.map { $0.0.data.count }.max() ?? 0)
        for k in 0..<n {
            var ok = true
            for (m, q) in ms where !q.fits(k < m.data.count ? m.data[k] : .empty) { ok = false; break }
            if ok { try f(k) }
        }
        if !ms.contains(where: { !$0.1.fits(.empty) }) { let all = h.rows * h.cols; if n < all { for k in n..<all { try f(k) } } }
    }
    private static func pick(_ c: Call, _ sum: Int, _ from: Int) throws -> [Double] {
        let m = try c.mat(sum)
        var l: [Double] = []
        if c.a.count > from { let g = try c.mat(from); guard g.rows == m.rows, g.cols == m.cols else { throw Err.value } }
        try rows(c, from) { k in guard k < m.data.count else { return }; if case .num(let v) = m.data[k] { l.append(v) } else if case .err(let e) = m.data[k] { throw e } }
        return l
    }
    /// СУММЕСЛИ и СРЗНАЧЕСЛИ: область сложения может быть меньше, важен только её верхний угол
    private static func ifs(_ c: Call) throws -> [Double] {
        let m = try c.mat(0), q = Crit(try c.any(1))
        var t = m
        if c.has(2) { let (s, a) = try c.ref(2); t = c.e.mat(s, Area(a.r0, a.c0, min(maxRow - 1, a.r0 + m.rows - 1), min(maxCol - 1, a.c0 + m.cols - 1))) }
        var l: [Double] = []
        for k in 0..<max(m.data.count, q.fits(.empty) ? t.data.count : 0) where q.fits(k < m.data.count ? m.data[k] : .empty) {
            guard k < t.data.count else { break }
            if case .num(let v) = t.data[k] { l.append(v) } else if case .err(let e) = t.data[k] { throw e }
        }
        return l
    }
    static func stats() -> [Fn] {
        func mean(_ l: [Double]) throws -> Double { if l.isEmpty { throw Err.div0 }; return l.reduce(0, +) / Double(l.count) }
        var l: [Fn] = []
        l.append(all("AVERAGE", 1, 255) { c in var s = 0.0, n = 0.0; try c.nums { s += $0; n += 1 }; if n == 0 { throw Err.div0 }; return .num(s / n) })
        l.append(all("AVERAGEA", 1, 255) { c in var s = 0.0, n = 0.0; try c.each { v, _ in switch v { case .num(let d): s += d; n += 1; case .bool(let b): s += b ? 1 : 0; n += 1; case .text: n += 1; case .err(let e): throw e; default: break } }; if n == 0 { throw Err.div0 }; return .num(s / n) })
        l.append(all("COUNT", 1, 255) { c in var n = 0.0; for i in c.a.indices { do { try Call(e: c.e, x: c.x, a: [c.a[i]]).each { v, d in if case .num = v { n += 1 } else if d, (try? Calc.num(v)) != nil { n += 1 } } } catch is Err {} }; return .num(n) })
        l.append(all("COUNTA", 1, 255) { c in var n = 0.0; for i in c.a.indices { do { try Call(e: c.e, x: c.x, a: [c.a[i]]).each { v, d in if !v.isEmpty || d { n += 1 } } } catch is Err { n += 1 } }; return .num(n) })
        l.append(all("COUNTBLANK", 1, 1) { c in let (s, a) = try c.ref(0); var n = 0; c.e.each(s, a) { if !$0.isEmpty, $0.string != "" { n += 1 } }; return .num(Double(a.count - n)) })
        l.append(all("MIN", 1, 255) { c in var m = Double.infinity; try c.nums { m = Swift.min(m, $0) }; return .num(m.isFinite ? m : 0) })
        l.append(all("MAX", 1, 255) { c in var m = -Double.infinity; try c.nums { m = Swift.max(m, $0) }; return .num(m.isFinite ? m : 0) })
        l.append(all("MINA", 1, 255) { c in var m = Double.infinity; try c.each { v, _ in if case .empty = v { return }; if case .text = v { m = Swift.min(m, 0) } else { m = Swift.min(m, try Calc.num(v)) } }; return .num(m.isFinite ? m : 0) })
        l.append(all("MAXA", 1, 255) { c in var m = -Double.infinity; try c.each { v, _ in if case .empty = v { return }; if case .text = v { m = Swift.max(m, 0) } else { m = Swift.max(m, try Calc.num(v)) } }; return .num(m.isFinite ? m : 0) })
        l.append(all("SUMIF", 2, 3) { .num(try ifs($0).reduce(0, +)) })
        l.append(all("AVERAGEIF", 2, 3) { .num(try mean(try ifs($0))) })
        l.append(all("COUNTIF", 2, 2) { c in var n = 0.0; try rows(c, 0) { _ in n += 1 }; return .num(n) })
        l.append(all("COUNTIFS", 2, 254) { c in var n = 0.0; try rows(c, 0) { _ in n += 1 }; return .num(n) })
        l.append(all("SUMIFS", 3, 255) { .num(try pick($0, 0, 1).reduce(0, +)) })
        l.append(all("AVERAGEIFS", 3, 255) { .num(try mean(try pick($0, 0, 1))) })
        l.append(all("MINIFS", 3, 255) { .num(try pick($0, 0, 1).min() ?? 0) })
        l.append(all("MAXIFS", 3, 255) { .num(try pick($0, 0, 1).max() ?? 0) })
        l.append(all("MEDIAN", 1, 255) { .num(try part(try $0.list(), 0.5)) })
        l.append(all("GEOMEAN", 1, 255) { c in let l = try c.list(); if l.isEmpty || l.contains(where: { $0 <= 0 }) { throw Err.num }; return .num(exp(l.reduce(0) { $0 + Foundation.log($1) } / Double(l.count))) })
        l.append(all("HARMEAN", 1, 255) { c in let l = try c.list(); if l.isEmpty || l.contains(where: { $0 <= 0 }) { throw Err.num }; return .num(Double(l.count) / l.reduce(0) { $0 + 1 / $1 }) })
        l.append(all("AVEDEV", 1, 255) { c in let l = try c.list(), m = try mean(l); return .num(l.reduce(0) { $0 + abs($1 - m) } / Double(l.count)) })
        l.append(all("CORREL", 2, 2) { c in let r = try line(try pairs(c, 0, 1)); return .num(r.r) })
        l.append(all("RSQ", 2, 2) { c in let r = try line(try pairs(c, 0, 1)); return .num(r.r * r.r) })
        l.append(all("SLOPE", 2, 2) { .num(try line(try pairs($0, 0, 1)).k) })
        l.append(all("INTERCEPT", 2, 2) { .num(try line(try pairs($0, 0, 1)).b) })
        for n in ["FORECAST", "FORECAST.LINEAR"] { l.append(all(n, 3, 3) { c in let r = try line(try pairs(c, 1, 2)); return .num(r.k * (try c.num(0)) + r.b) }) }
        for n in ["MODE", "MODE.SNGL"] {
            l.append(all(n, 1, 255) { c in
                var d: [Double: Int] = [:], best: Double? = nil, top = 1
                for v in try c.list() { let k = (d[v] ?? 0) + 1; d[v] = k; if k > top { top = k; best = v } }
                if let b = best { return .num(b) }; throw Err.na
            })
        }
        for (n, big) in [("LARGE", true), ("SMALL", false)] {
            l.append(all(n, 2, 2) { c in let z = try c.list(at: 0).sorted(), k = Int(try c.num(1).rounded(.up)); guard k >= 1, k <= z.count else { throw Err.num }; return .num(big ? z[z.count - k] : z[k - 1]) })
        }
        for n in ["RANK", "RANK.EQ", "RANK.AVG"] {
            l.append(all(n, 2, 3) { c in
                let v = try c.num(0), z = try c.list(at: 1), up = try c.bool(2, false), same = z.filter { $0 == v }.count
                guard same > 0 else { throw Err.na }
                return .num(Double(z.filter { up ? $0 < v : $0 > v }.count + 1) + (n == "RANK.AVG" ? Double(same - 1) / 2 : 0))
            })
        }
        for (n, s, root) in [("STDEV", true, true), ("STDEV.S", true, true), ("STDEVP", false, true), ("STDEV.P", false, true), ("VAR", true, false), ("VAR.S", true, false), ("VARP", false, false), ("VAR.P", false, false)] {
            l.append(all(n, 1, 255) { c in let v = try variance(try c.list(), s); return .num(root ? v.squareRoot() : v) })
        }
        for (n, k) in [("PERCENTILE", 1.0), ("PERCENTILE.INC", 1.0), ("QUARTILE", 0.25), ("QUARTILE.INC", 0.25)] { l.append(all(n, 2, 2) { c in .num(try part(try c.list(at: 0), (k == 1 ? try c.num(1) : try c.num(1).rounded(.down) * k))) }) }
        return l
    }

    // MARK: Логика

    static func logic() -> [Fn] {
        func flags(_ c: Call) throws -> [Bool] {
            var l: [Bool] = []
            try c.each { v, d in
                switch v { case .bool(let b): l.append(b); case .num(let n): l.append(n != 0); case .err(let e): throw e; case .text: if d { l.append(try Calc.bool(v)) }; case .empty: if d { l.append(false) } }
            }
            if l.isEmpty { throw Err.value }
            return l
        }
        var l: [Fn] = []
        l.append(Fn("IF", 1, 3, true) { c in
            if try c.bool(0) { return c.a.count > 1 ? (c.has(1) ? try c.raw(1) : .one(.num(0))) : .one(.bool(true)) }
            return c.a.count > 2 ? (c.has(2) ? try c.raw(2) : .one(.num(0))) : .one(.bool(false))
        })
        l.append(Fn("IFS", 2, 254, true) { c in var i = 0; while i + 1 < c.a.count { if try c.bool(i) { return try c.raw(i + 1) }; i += 2 }; throw Err.na })
        l.append(Fn("SWITCH", 3, 254, true) { c in
            let v = try c.any(0)
            var i = 1
            while i + 1 < c.a.count { if Calc.order(v, try c.any(i)) == 0 { return try c.raw(i + 1) }; i += 2 }
            if i < c.a.count { return try c.raw(i) }
            throw Err.na
        })
        l.append(Fn("CHOOSE", 2, 254, false) { c in let i = try c.int(0); guard i >= 1, i < c.a.count else { throw Err.value }; return try c.raw(i) })
        l.append(v("IFERROR", 2, 2) { c in do { let v = try c.any(0); if case .err = v { return try c.any(1) }; return v } catch is Err { return try c.any(1) } })
        l.append(v("IFNA", 2, 2) { c in do { let v = try c.any(0); if case .err(.na) = v { return try c.any(1) }; return v } catch Err.na { return try c.any(1) } })
        l.append(all("AND", 1, 255) { .bool(try flags($0).allSatisfy { $0 }) })
        l.append(all("OR", 1, 255) { .bool(try flags($0).contains(true)) })
        l.append(all("XOR", 1, 255) { .bool(try flags($0).filter { $0 }.count % 2 == 1) })
        l.append(v("NOT", 1, 1) { .bool(!(try $0.bool(0))) })
        l.append(all("TRUE", 0, 0) { _ in .bool(true) })
        l.append(all("FALSE", 0, 0) { _ in .bool(false) })
        return l
    }

    // MARK: Поиск

    /// Место значения среди упорядоченных: последнее, что не больше искомого
    private static func near(_ n: Int, _ k: Value, _ get: (Int) -> Value) -> Int? {
        func kind(_ v: Value) -> Int { switch v { case .num: return 0; case .text: return 1; case .bool: return 2; default: return 9 } }
        let t = kind(k)
        var a = 0, b = n - 1, hit: Int? = nil
        while a <= b {
            let m = (a + b) / 2
            var q = m
            while q >= a, kind(get(q)) != t { q -= 1 }
            if q < a { a = m + 1; continue }
            if Calc.order(get(q), k) <= 0 { hit = q; a = m + 1 } else { b = q - 1 }
        }
        return hit
    }
    private static func exact(_ m: Mat, _ k: Value, vertical: Bool) -> Int? {
        if case .text(let t) = k, t.s.contains("*") || t.s.contains("?") {
            let p = Array(t.s.lowercased())
            return (0..<(vertical ? m.tall : m.cols)).first { i in (vertical ? m.at(i, 0) : m.at(0, i)).string.map { Crit.match(p, Array($0.lowercased())) } ?? false }
        }
        var q = k
        if case .empty = k { q = .num(0) }
        guard let x = Mat.key(q) else { return nil }
        return vertical ? m.row(of: x, in: 0) : m.col(of: x, in: 0)
    }
    /// Подобласть: чтобы результат остался ссылкой
    private static func cut(_ v: Val, _ e: Engine, _ r: Int?, _ c: Int?) throws -> Val {
        if case .ref(let s, let a) = v {
            let x = Area(a.r0 + (r ?? 0), a.c0 + (c ?? 0), r == nil ? a.r1 : a.r0 + r!, c == nil ? a.c1 : a.c0 + c!)
            guard a.has(x) else { throw Err.ref }
            return .ref(s, x)
        }
        let m = try e.mat(v)
        guard (r ?? 0) < m.rows, (c ?? 0) < m.cols else { throw Err.ref }
        if let i = r, let j = c { return .one(m.at(i, j)) }
        if let i = r { return .mat(Mat(1, m.cols, ContiguousArray((0..<m.cols).map { m.at(i, $0) }))) }
        if let j = c { return .mat(Mat(m.rows, 1, ContiguousArray((0..<m.rows).map { m.at($0, j) }))) }
        return .mat(m)
    }
    private static func find(_ c: Call, _ k: Value, _ m: Mat, _ mode: Int, _ back: Bool) -> Int? {
        let down = m.cols == 1, n = down ? m.tall : m.cols
        func get(_ i: Int) -> Value { down ? m.at(i, 0) : m.at(0, i) }
        if mode == 0 || mode == 2 {
            if back { return (0..<n).reversed().first { Calc.order(get($0), k) == 0 && !get($0).isEmpty } }
            if mode == 0, case .text(let t) = k, t.s.contains("*") || t.s.contains("?") { return (0..<n).first { get($0).string?.lowercased() == t.s.lowercased() } }
            return exact(m, k, vertical: down)
        }
        var best: Int?
        for i in 0..<n where !get(i).isEmpty {
            let o = Calc.order(get(i), k)
            if o == 0 { return i }
            if mode == -1 ? o < 0 : o > 0, best.map({ mode == -1 ? Calc.order(get(i), get($0)) > 0 : Calc.order(get(i), get($0)) < 0 }) ?? true { best = i }
        }
        return best
    }
    static func search() -> [Fn] {
        var l: [Fn] = []
        l.append(Fn("VLOOKUP", 3, 4, true) { c in
            let k = try c.any(0), j = try c.int(2)
            if case .err(let e) = k { throw e }
            if j < 1 { throw Err.value }
            let t = try c.e.eval(c.a[1], c.x.whole)
            if case .ref(let s, let a) = t {
                guard j <= a.wide else { throw Err.ref }
                let m = c.e.mat(s, Area(a.r0, a.c0, a.r1, a.c0))
                guard let i = try c.bool(3, true) ? near(m.tall, k, { m.at($0, 0) }) : exact(m, k, vertical: true) else { throw Err.na }
                return .one(c.e.value(s, a.r0 + i, a.c0 + j - 1))
            }
            let m = try c.e.mat(t)
            guard j <= m.cols else { throw Err.ref }
            guard let i = try c.bool(3, true) ? near(m.tall, k, { m.at($0, 0) }) : (0..<m.tall).first(where: { Calc.order(m.at($0, 0), k) == 0 }) else { throw Err.na }
            return .one(m.at(i, j - 1))
        })
        l.append(Fn("HLOOKUP", 3, 4, true) { c in
            let k = try c.any(0), j = try c.int(2), m = try c.mat(1)
            if case .err(let e) = k { throw e }
            guard j >= 1 else { throw Err.value }
            guard j <= m.rows else { throw Err.ref }
            guard let i = try c.bool(3, true) ? near(m.cols, k, { m.at(0, $0) }) : exact(m, k, vertical: false) else { throw Err.na }
            return .one(m.at(j - 1, i))
        })
        l.append(Fn("LOOKUP", 2, 3, false) { c in
            let k = try c.any(0), m = try c.mat(1), down = m.rows >= m.cols
            guard let i = near(down ? m.tall : m.cols, k, { down ? m.at($0, 0) : m.at(0, $0) }) else { throw Err.na }
            if c.has(2) { let r = try c.mat(2); return .one(r.cols == 1 ? r.at(i, 0) : r.at(0, i)) }
            return .one(down ? m.at(i, m.cols - 1) : m.at(m.rows - 1, i))
        })
        l.append(Fn("MATCH", 2, 3, false) { c in
            let k = try c.any(0), m = try c.mat(1), t = try c.int(2, 1), down = m.cols == 1
            if case .err(let e) = k { throw e }
            guard down || m.rows == 1 else { throw Err.na }
            let i: Int?
            if t == 0 { i = exact(m, k, vertical: down) } else if t > 0 { i = near(down ? m.tall : m.cols, k, { down ? m.at($0, 0) : m.at(0, $0) }) } else {
                var h: Int?
                for q in 0..<(down ? m.tall : m.cols) { let v = down ? m.at(q, 0) : m.at(0, q); if v.isEmpty { continue }; if Calc.order(v, k) >= 0 { h = q } else { break } }
                i = h
            }
            guard let r = i else { throw Err.na }
            return .one(.num(Double(r + 1)))
        })
        l.append(Fn("XMATCH", 2, 4, false) { c in
            guard let i = find(c, try c.any(0), try c.mat(1), try c.int(2, 0), try c.int(3, 1) < 0) else { throw Err.na }
            return .one(.num(Double(i + 1)))
        })
        l.append(Fn("XLOOKUP", 3, 6, false) { c in
            let m = try c.mat(1)
            guard let i = find(c, try c.any(0), m, try c.int(4, 0), try c.int(5, 1) < 0) else { if c.has(3) { return try c.raw(3) }; throw Err.na }
            return try cut(try c.e.eval(c.a[2], c.x.whole), c.e, m.cols == 1 ? i : nil, m.cols == 1 ? nil : i)
        })
        l.append(Fn("INDEX", 1, 4, false) { c in
            var t = try c.raw(0)
            if case .many(let l) = t { let n = try c.int(3, 1); guard n >= 1, n <= l.count else { throw Err.ref }; t = .ref(l[n - 1].0, l[n - 1].1) }
            var r = try c.int(1, 0), k = try c.int(2, 0)
            guard r >= 0, k >= 0 else { throw Err.value }
            if c.a.count == 2 {                    // один номер у строки — это номер столбца
                if case .ref(_, let a) = t, a.high == 1, a.wide > 1 { k = r; r = 0 } else if case .mat(let m) = t, m.rows == 1, m.cols > 1 { k = r; r = 0 }
            }
            return try cut(t, c.e, r == 0 ? nil : r - 1, k == 0 ? nil : k - 1)
        })
        l.append(Fn("OFFSET", 3, 5, false) { c in
            let (s, a) = try c.ref(0), r = a.r0 + (try c.int(1)), k = a.c0 + (try c.int(2)), h = try c.int(3, a.high), w = try c.int(4, a.wide)
            guard h != 0, w != 0 else { throw Err.ref }
            let r1 = r + h - (h > 0 ? 1 : -1), c1 = k + w - (w > 0 ? 1 : -1)
            guard min(r, r1) >= 0, min(k, c1) >= 0, max(r, r1) < maxRow, max(k, c1) < maxCol else { throw Err.ref }
            return .ref(s, Area(r, k, r1, c1))
        })
        l.append(Fn("INDIRECT", 1, 2, false) { c in
            let t = try c.str(0)
            guard let l = try? Lexer.read(t, c.x.p, loc: false) else { throw Err.ref }
            var p = Parser(l)
            guard let n = try? p.all() else { throw Err.ref }
            let v = try c.e.eval(n, c.x)
            if case .ref = v { return v }
            throw Err.ref
        })
        l.append(v("ADDRESS", 2, 5) { c in
            let r = try c.int(0), k = try c.int(1), m = try c.int(2, 1)
            guard r >= 1, r <= maxRow, k >= 1, k <= maxCol else { throw Err.value }
            let s = (m == 1 || m == 3 ? "$" : "") + A1.col(k - 1) + (m == 1 || m == 2 ? "$" : "") + String(r)
            return .str(c.has(4) ? "'" + (try c.str(4)) + "'!" + s : s)
        })
        l.append(Fn("ROW", 0, 1, false) { c in
            if !c.has(0) { return .one(.num(Double(c.x.p.r + 1))) }
            let (_, a) = try c.ref(0)
            return c.x.arr && a.high > 1 ? .mat(Mat(min(a.high, 200_000), 1, ContiguousArray((a.r0...min(a.r1, a.r0 + 199_999)).map { .num(Double($0 + 1)) }))) : .one(.num(Double(a.r0 + 1)))
        })
        l.append(Fn("COLUMN", 0, 1, false) { c in
            if !c.has(0) { return .one(.num(Double(c.x.p.c + 1))) }
            let (_, a) = try c.ref(0)
            return c.x.arr && a.wide > 1 ? .mat(Mat(1, a.wide, ContiguousArray((a.c0...a.c1).map { .num(Double($0 + 1)) }))) : .one(.num(Double(a.c0 + 1)))
        })
        l.append(all("ROWS", 1, 1) { c in if case .ref(_, let a) = try c.raw(0) { return .num(Double(a.high)) }; return .num(Double(try c.mat(0).rows)) })
        l.append(all("COLUMNS", 1, 1) { c in if case .ref(_, let a) = try c.raw(0) { return .num(Double(a.wide)) }; return .num(Double(try c.mat(0).cols)) })
        l.append(all("AREAS", 1, 1) { c in if case .many(let l) = try c.raw(0) { return .num(Double(l.count)) }; return .num(1) })
        l.append(Fn("TRANSPOSE", 1, 1, false) { c in
            let m = try c.mat(0)
            guard m.rows * m.cols < 4_000_000 else { throw Err.num }
            var d = ContiguousArray<Value>()
            for j in 0..<m.cols { for i in 0..<m.rows { d.append(m.at(i, j)) } }
            return .mat(Mat(m.cols, m.rows, d))
        })
        l.append(v("HYPERLINK", 1, 2) { c in try c.any(c.has(1) ? 1 : 0) })
        l.append(all("FORMULATEXT", 1, 1) { c in let (s, a) = try c.ref(0); guard let f = s.d.cell(a.r0, a.c0)?.f else { throw Err.na }; return .str("=" + f.text(a.start, .local)) })
        l.append(Fn("UNIQUE", 1, 3, false) { c in
            let m = try c.mat(0)
            var seen: [String: Int] = [:], keep: [Int] = []
            for i in 0..<m.tall { let k = (0..<m.cols).map { (try? Calc.text(m.at(i, $0)).lowercased()) ?? "#" }.joined(separator: "\u{1}"); seen[k, default: 0] += 1; if seen[k] == 1 { keep.append(i) } }
            if try c.bool(2, false) { keep = keep.filter { i in seen[(0..<m.cols).map { (try? Calc.text(m.at(i, $0)).lowercased()) ?? "#" }.joined(separator: "\u{1}")] == 1 } }
            guard !keep.isEmpty else { throw Err.calc }
            return .mat(Mat(keep.count, m.cols, ContiguousArray(keep.flatMap { i in (0..<m.cols).map { m.at(i, $0) } })))
        })
        l.append(Fn("FILTER", 2, 3, false) { c in
            let m = try c.mat(0), f = try c.mat(1), down = f.cols == 1
            guard down ? f.rows == m.rows : f.cols == m.cols else { throw Err.value }
            let keep = try (0..<(down ? min(f.tall, m.rows) : m.cols)).filter { try Calc.bool(down ? f.at($0, 0) : f.at(0, $0)) }
            if keep.isEmpty { if c.has(2) { return try c.raw(2) }; throw Err.calc }
            if down { return .mat(Mat(keep.count, m.cols, ContiguousArray(keep.flatMap { i in (0..<m.cols).map { m.at(i, $0) } }))) }
            return .mat(Mat(m.rows, keep.count, ContiguousArray((0..<m.rows).flatMap { i in keep.map { m.at(i, $0) } })))
        })
        l.append(Fn("SORT", 1, 4, false) { c in
            let m = try c.mat(0), k = try c.int(1, 1) - 1, down = try c.int(2, 1) < 0
            guard k >= 0, k < m.cols else { throw Err.value }
            let l = (0..<m.tall).sorted { a, b -> Bool in let o = Calc.order(m.at(a, k), m.at(b, k)); return o == 0 ? a < b : (down ? o > 0 : o < 0) }
            return .mat(Mat(l.count, m.cols, ContiguousArray(l.flatMap { i in (0..<m.cols).map { m.at(i, $0) } })))
        })
        return l
    }
}
