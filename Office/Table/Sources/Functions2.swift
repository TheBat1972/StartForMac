// Функции текста, дат, проверок и финансовые.
import Foundation

extension Fn {
    private static func chars(_ s: String) -> [Character] { Array(s) }
    private static func cut(_ s: String, _ from: Int, _ n: Int) -> String { String(s.dropFirst(from).prefix(n)) }

    static func words() -> [Fn] {
        func place(_ c: Call, _ cased: Bool) throws -> Value {
            let q = try c.str(0), t = chars(try c.str(1)), from = try c.int(2, 1) - 1
            guard from >= 0, from <= t.count else { throw Err.value }
            let k = chars(cased ? q : q.lowercased()), z = cased ? t : chars(try c.str(1).lowercased())
            if k.isEmpty { return .num(Double(from + 1)) }
            if !cased, q.contains("?") || q.contains("*") {
                for i in from..<max(from, z.count) { for j in i...z.count where Crit.match(k, Array(z[i..<j])) { return .num(Double(i + 1)) } }
                throw Err.value
            }
            guard z.count >= k.count else { throw Err.value }
            var i = from
            while i + k.count <= z.count { if z[i] == k[0], z[i..<(i + k.count)].elementsEqual(k) { return .num(Double(i + 1)) }; i += 1 }
            throw Err.value
        }
        var l: [Fn] = []
        l.append(v("TEXT", 2, 2) { c in
            let x = try c.any(0), f = try c.str(1)
            if case .err(let e) = x { throw e }
            if case .text(let t) = x, Typed.number(t.s) == nil { return .str(NumFmt.of(NumFmt.foreign(f)).show(x).text) }
            return .str(NumFmt.of(NumFmt.foreign(f)).show(.num(try Calc.num(x))).text)
        })
        l.append(v("VALUE", 1, 1) { c in .num(try Calc.num(try c.any(0))) })
        l.append(v("NUMBERVALUE", 1, 3) { c in
            let d = c.has(1) ? try c.str(1) : (Loc.english ? "." : ","), g = c.has(2) ? try c.str(2) : (Loc.english ? "," : " ")
            var s = try c.str(0).replacingOccurrences(of: " ", with: "").replacingOccurrences(of: "\u{A0}", with: "")
            if !g.isEmpty { s = s.replacingOccurrences(of: g, with: "") }
            guard let n = Double(s.replacingOccurrences(of: d, with: ".")) else { throw Err.value }
            return .num(n)
        })
        l.append(v("FIXED", 1, 3) { c in let d = try c.int(1, 2), z = d > 0 ? "." + String(repeating: "0", count: min(d, 30)) : ""; return .str(NumFmt.of((try c.bool(2, false) ? "0" : "#,##0") + z).show(.num(round(try c.num(0), d))).text) })
        l.append(v("DOLLAR", 1, 2) { c in .str(NumFmt.of("#,##0.00").show(.num(round(try c.num(0), try c.int(1, 2)))).text + (Loc.english ? "" : " ₽")) })
        l.append(v("T", 1, 1) { c in let x = try c.any(0); if case .text = x { return x }; if case .err(let e) = x { throw e }; return .str("") })
        l.append(v("N", 1, 1) { c in switch try c.any(0) { case .num(let d): return .num(d); case .bool(let b): return .num(b ? 1 : 0); case .err(let e): throw e; default: return .num(0) } })
        l.append(v("LEN", 1, 1) { .num(Double(try $0.str(0).utf16.count)) })
        l.append(v("LEFT", 1, 2) { c in let n = try c.int(1, 1); if n < 0 { throw Err.value }; return .str(String(try c.str(0).prefix(n))) })
        l.append(v("RIGHT", 1, 2) { c in let n = try c.int(1, 1); if n < 0 { throw Err.value }; return .str(String(try c.str(0).suffix(n))) })
        l.append(v("MID", 3, 3) { c in let i = try c.int(1), n = try c.int(2); if i < 1 || n < 0 { throw Err.value }; return .str(cut(try c.str(0), i - 1, n)) })
        l.append(v("FIND", 2, 3) { try place($0, true) })
        l.append(v("SEARCH", 2, 3) { try place($0, false) })
        l.append(v("REPLACE", 4, 4) { c in let s = try c.str(0), i = try c.int(1), n = try c.int(2); if i < 1 || n < 0 { throw Err.value }; return .str(String(s.prefix(i - 1)) + (try c.str(3)) + String(s.dropFirst(i - 1 + n))) })
        l.append(v("SUBSTITUTE", 3, 4) { c in
            let s = try c.str(0), a = try c.str(1), b = try c.str(2)
            if a.isEmpty { return .str(s) }
            if !c.has(3) { return .str(s.replacingOccurrences(of: a, with: b)) }
            let k = try c.int(3)
            if k < 1 { throw Err.value }
            var p = s.components(separatedBy: a)
            guard p.count > k else { return .str(s) }
            let l = p[k - 1] + b + p[k]
            p.replaceSubrange((k - 1)...k, with: [l])
            return .str(p.joined(separator: a))
        })
        l.append(v("UPPER", 1, 1) { .str(try $0.str(0).uppercased()) })
        l.append(v("LOWER", 1, 1) { .str(try $0.str(0).lowercased()) })
        l.append(v("PROPER", 1, 1) { .str(try $0.str(0).capitalized) })
        l.append(v("TRIM", 1, 1) { .str(try $0.str(0).split(separator: " ").joined(separator: " ")) })
        l.append(v("CLEAN", 1, 1) { .str(String(String.UnicodeScalarView(try $0.str(0).unicodeScalars.filter { $0.value >= 32 }))) })
        l.append(v("CONCATENATE", 1, 255) { c in .str(try c.a.indices.map { try c.str($0) }.joined()) })
        l.append(all("CONCAT", 1, 255) { c in var s = ""; try c.each { v, _ in s += try Calc.text(v) }; return .str(s) })
        l.append(all("TEXTJOIN", 3, 255) { c in
            let d = try c.str(0), skip = try c.bool(1)
            var l: [String] = []
            for i in 2..<c.a.count { for v in try c.mat(i).data { let t = try Calc.text(v); if !skip || !t.isEmpty { l.append(t) } } }
            return .str(l.joined(separator: d))
        })
        l.append(v("REPT", 2, 2) { c in let n = try c.int(1); if n < 0 || n > 32767 { throw Err.value }; return .str(String(repeating: try c.str(0), count: n)) })
        l.append(v("EXACT", 2, 2) { .bool(try $0.str(0) == $0.str(1)) })
        l.append(v("CHAR", 1, 1) { c in let n = try c.int(0); guard n > 0, n < 256, let s = String(bytes: [UInt8(n)], encoding: .windowsCP1251) else { throw Err.value }; return .str(s) })
        l.append(v("CODE", 1, 1) { c in guard let s = try c.str(0).first, let b = String(s).data(using: .windowsCP1251)?.first else { throw Err.value }; return .num(Double(b)) })
        l.append(v("UNICHAR", 1, 1) { c in guard let u = UnicodeScalar(UInt32(max(0, try c.int(0)))) else { throw Err.value }; return .str(String(Character(u))) })
        l.append(v("UNICODE", 1, 1) { c in guard let u = try c.str(0).unicodeScalars.first else { throw Err.value }; return .num(Double(u.value)) })
        return l
    }

    // MARK: Даты

    private static func serial(_ y: Int, _ m: Int, _ d: Int) throws -> Double {
        let k = m - 1, yy = y + (k >= 0 ? k / 12 : (k - 11) / 12), mm = ((k % 12) + 12) % 12 + 1
        let s = Days.serial(yy, mm, 1) + d - 1
        guard s >= 0, s < 2_958_466 else { throw Err.num }
        return Double(s)
    }
    private static func date(_ c: Call, _ i: Int) throws -> Int {
        let v = try c.any(i)
        if case .text(let t) = v, let d = Typed.read(t.s)?.value.number { return Int(d.rounded(.down)) }
        let n = try Calc.num(v)
        guard n >= 0, n < 2_958_466 else { throw Err.num }
        return Int(n.rounded(.down))
    }
    private static func time(_ c: Call) throws -> Int {
        let v = try c.any(0)
        if case .text(let t) = v, let d = Typed.read(t.s)?.value.number { return Int(((d - d.rounded(.down)) * 86400).rounded()) }
        let n = try Calc.num(v)
        if n < 0 { throw Err.num }
        return Int(((n - n.rounded(.down)) * 86400).rounded()) % 86400
    }
    private static func week(_ s: Int) -> Int { (s + 6) % 7 }          // 0 — воскресенье
    private static func shift(_ s: Int, _ m: Int, end: Bool) throws -> Double {
        let d = Days.parts(s), first = try serial(d.y, d.m + m, 1), p = Days.parts(Int(first)), last = Days.length(p.y, p.m)
        return first + Double(end ? last - 1 : min(d.d, last) - 1)
    }
    private static func off(_ c: Call, _ i: Int) throws -> Set<Int> { c.has(i) ? Set(try c.list(at: i).map { Int($0) }) : [] }
    static func dates() -> [Fn] {
        var l: [Fn] = []
        l.append(all("TODAY", 0, 0) { .num(Days.now($0.e.now).rounded(.down)) })
        l.append(all("NOW", 0, 0) { .num(Days.now($0.e.now)) })
        l.append(v("DATE", 3, 3) { c in let y = try c.int(0); return .num(try serial(y < 1900 ? y + 1900 : y, try c.int(1), try c.int(2))) })
        l.append(v("TIME", 3, 3) { c in let t = Double(try c.int(0) * 3600 + c.int(1) * 60 + c.int(2)) / 86400; if t < 0 { throw Err.num }; return .num(t - t.rounded(.down)) })
        l.append(v("YEAR", 1, 1) { .num(Double(Days.parts(try date($0, 0)).y)) })
        l.append(v("MONTH", 1, 1) { .num(Double(Days.parts(try date($0, 0)).m)) })
        l.append(v("DAY", 1, 1) { .num(Double(Days.parts(try date($0, 0)).d)) })
        l.append(v("HOUR", 1, 1) { .num(Double(try time($0) / 3600)) })
        l.append(v("MINUTE", 1, 1) { .num(Double(try time($0) / 60 % 60)) })
        l.append(v("SECOND", 1, 1) { .num(Double(try time($0) % 60)) })
        l.append(v("WEEKDAY", 1, 2) { c in
            let w = week(try date(c, 0)), t = try c.int(1, 1)
            switch t { case 1: return .num(Double(w + 1)); case 2: return .num(Double((w + 6) % 7 + 1)); case 3: return .num(Double((w + 6) % 7)); case 11...17: return .num(Double((w - (t - 10) + 7) % 7 + 1)); default: throw Err.num }
        })
        l.append(v("WEEKNUM", 1, 2) { c in
            let s = try date(c, 0), t = try c.int(1, 1)
            if t == 21 { return .num(Double(iso(s))) }
            let a = Days.serial(Days.parts(s).y, 1, 1), start = t == 1 || t == 17 ? 0 : (t == 2 ? 1 : max(0, t - 10)), w = (week(a) - start + 7) % 7
            return .num(Double((s - a + w) / 7 + 1))
        })
        l.append(v("ISOWEEKNUM", 1, 1) { .num(Double(iso(try date($0, 0)))) })
        l.append(v("DATEVALUE", 1, 1) { c in guard let d = Typed.read(try c.str(0))?.value.number else { throw Err.value }; return .num(d.rounded(.down)) })
        l.append(v("TIMEVALUE", 1, 1) { c in guard let d = Typed.read(try c.str(0))?.value.number else { throw Err.value }; return .num(d - d.rounded(.down)) })
        l.append(v("EDATE", 2, 2) { .num(try shift(try date($0, 0), try $0.int(1), end: false)) })
        l.append(v("EOMONTH", 2, 2) { .num(try shift(try date($0, 0), try $0.int(1), end: true)) })
        l.append(v("DAYS", 2, 2) { .num(Double(try date($0, 0) - date($0, 1))) })
        l.append(v("DAYS360", 2, 3) { c in let a = Days.parts(try date(c, 0)), b = Days.parts(try date(c, 1)), x = min(a.d, 30), y = b.d == 31 && x == 30 ? 30 : b.d; return .num(Double((b.y - a.y) * 360 + (b.m - a.m) * 30 + y - x)) })
        l.append(v("DATEDIF", 3, 3) { c in
            let s = try date(c, 0), t = try date(c, 1), a = Days.parts(s), b = Days.parts(t)
            guard t >= s else { throw Err.num }
            let m = (b.y - a.y) * 12 + b.m - a.m - (b.d < a.d ? 1 : 0)
            switch try c.str(2).uppercased() {
            case "D": return .num(Double(t - s))
            case "M": return .num(Double(m))
            case "Y": return .num(Double(m / 12))
            case "YM": return .num(Double(m % 12))
            case "MD": return .num(Double(t) - (try shift(s, m, end: false)))
            case "YD": return .num(Double(t) - (try shift(s, m / 12 * 12, end: false)))
            default: throw Err.num
            }
        })
        l.append(all("NETWORKDAYS", 2, 3) { c in
            let a = try date(c, 0), b = try date(c, 1), h = try off(c, 2)
            var n = 0
            for d in min(a, b)...max(a, b) where week(d) != 0 && week(d) != 6 && !h.contains(d) { n += 1 }
            return .num(Double(a <= b ? n : -n))
        })
        l.append(all("WORKDAY", 2, 3) { c in
            var d = try date(c, 0), n = try c.int(1)
            let h = try off(c, 2), k = n < 0 ? -1 : 1
            guard abs(n) < 100_000 else { throw Err.num }
            while n != 0 { d += k; if d < 0 { throw Err.num }; if week(d) != 0, week(d) != 6, !h.contains(d) { n -= k } }
            return .num(Double(d))
        })
        l.append(v("YEARFRAC", 2, 3) { c in
            var s = try date(c, 0), t = try date(c, 1)
            if s > t { swap(&s, &t) }
            let a = Days.parts(s), b = Days.parts(t)
            switch try c.int(2, 0) {
            case 0: let x = min(a.d, 30), y = b.d == 31 && x == 30 ? 30 : b.d; return .num(Double((b.y - a.y) * 360 + (b.m - a.m) * 30 + y - x) / 360)
            case 1: let n = Double(b.y - a.y + 1), all = Double(Days.serial(b.y + 1, 1, 1) - Days.serial(a.y, 1, 1)); return .num(Double(t - s) / (all / n))
            case 2: return .num(Double(t - s) / 360)
            case 3: return .num(Double(t - s) / 365)
            default: return .num(Double((b.y - a.y) * 360 + (b.m - a.m) * 30 + min(b.d, 30) - min(a.d, 30)) / 360)
            }
        })
        return l
    }
    private static func iso(_ s: Int) -> Int { let th = s - (week(s) + 6) % 7 + 3, a = Days.serial(Days.parts(th).y, 1, 1); return (th - a) / 7 + 1 }

    // MARK: Проверки

    static func info() -> [Fn] {
        func test(_ n: String, _ f: @escaping (Value) -> Bool) -> Fn { v(n, 1, 1) { c in do { return .bool(f(try c.any(0))) } catch let e as Err { return .bool(f(.err(e))) } } }
        var l: [Fn] = []
        l.append(test("ISBLANK") { $0.isEmpty })
        l.append(test("ISERROR") { if case .err = $0 { return true }; return false })
        l.append(test("ISERR") { if case .err(let e) = $0 { return e != .na }; return false })
        l.append(test("ISNA") { if case .err(.na) = $0 { return true }; return false })
        l.append(test("ISNUMBER") { $0.number != nil })
        l.append(test("ISTEXT") { $0.string != nil })
        l.append(test("ISNONTEXT") { $0.string == nil })
        l.append(test("ISLOGICAL") { if case .bool = $0 { return true }; return false })
        l.append(v("ISEVEN", 1, 1) { .bool(try $0.num(0).rounded(.towardZero).truncatingRemainder(dividingBy: 2) == 0) })
        l.append(v("ISODD", 1, 1) { .bool(try $0.num(0).rounded(.towardZero).truncatingRemainder(dividingBy: 2) != 0) })
        l.append(all("ISREF", 1, 1) { c in if case .ref? = try? c.raw(0) { return .bool(true) }; return .bool(false) })
        l.append(all("ISFORMULA", 1, 1) { c in let (s, a) = try c.ref(0); return .bool(s.d.cell(a.r0, a.c0)?.f != nil) })
        l.append(all("NA", 0, 0) { _ in throw Err.na })
        l.append(all("TYPE", 1, 1) { c in switch try c.any(0) { case .num, .empty: return .num(1); case .text: return .num(2); case .bool: return .num(4); case .err: return .num(16) } })
        l.append(v("ERROR.TYPE", 1, 1) { c in
            var e: Err?
            do { if case .err(let k) = try c.any(0) { e = k } } catch let k as Err { e = k }
            guard let k = e else { throw Err.na }
            return .num(Double(k.rawValue) + 1)
        })
        l.append(all("SHEET", 0, 1) { c in let s = c.has(0) ? try c.ref(0).0 : c.x.sheet; return .num(Double((c.e.book.sheets.firstIndex { $0 === s } ?? 0) + 1)) })
        l.append(all("SHEETS", 0, 0) { .num(Double($0.e.book.sheets.count)) })
        return l
    }

    // MARK: Деньги

    private static func pmt(_ r: Double, _ n: Double, _ pv: Double, _ fv: Double, _ t: Double) -> Double {
        if r == 0 { return -(pv + fv) / n }
        let q = pow(1 + r, n)
        return -(pv * q + fv) * r / ((1 + r * t) * (q - 1))
    }
    private static func fv(_ r: Double, _ n: Double, _ p: Double, _ pv: Double, _ t: Double) -> Double {
        if r == 0 { return -(pv + p * n) }
        let q = pow(1 + r, n)
        return -(pv * q + p * (1 + r * t) * (q - 1) / r)
    }
    private static func interest(_ r: Double, _ k: Double, _ n: Double, _ pv: Double, _ f: Double, _ t: Double) -> Double {
        let p = pmt(r, n, pv, f, t)
        if t == 1, k == 1 { return 0 }
        let v = fv(r, k - 1, p, pv, t) * r
        return t == 1 ? v / (1 + r) : v
    }
    /// Корень подбором: сначала шагами Ньютона, потом делением отрезка
    private static func root(_ guess: Double, _ f: (Double) -> Double) throws -> Double {
        var x = guess
        for _ in 0..<60 {
            let y = f(x), h = max(1e-7, abs(x) * 1e-7), d = (f(x + h) - y) / h
            if abs(y) < 1e-9 { return x }
            guard d != 0, d.isFinite, y.isFinite else { break }
            let z = x - y / d
            if abs(z - x) < 1e-13 { return z }
            x = z <= -0.999999 ? (x - 0.999999) / 2 : z
        }
        var a = -0.9999, b = 10.0
        guard f(a) * f(b) < 0 else { throw Err.num }
        for _ in 0..<200 { let m = (a + b) / 2; if f(a) * f(m) <= 0 { b = m } else { a = m } }
        return (a + b) / 2
    }
    /// Приведённая сумма платежей, сделанных в разные дни
    private static func flow(_ r: Double, _ l: [Double], _ d: [Double]) -> Double {
        var s = 0.0
        for i in l.indices { let years: Double = (d[i] - d[0]) / 365; s += l[i] / pow(1 + r, years) }
        return s
    }
    static func money() -> [Fn] {
        var l: [Fn] = []
        l.append(v("PMT", 3, 5) { c in let n = try c.num(1); if n == 0 { throw Err.num }; return .num(pmt(try c.num(0), n, try c.num(2), try c.num(3, 0), try c.num(4, 0))) })
        l.append(v("FV", 3, 5) { .num(fv(try $0.num(0), try $0.num(1), try $0.num(2), try $0.num(3, 0), try $0.num(4, 0))) })
        l.append(v("PV", 3, 5) { c in let r = try c.num(0), n = try c.num(1), p = try c.num(2), f = try c.num(3, 0), t = try c.num(4, 0); if r == 0 { return .num(-(f + p * n)) }; let q = pow(1 + r, n); return .num(-(f + p * (1 + r * t) * (q - 1) / r) / q) })
        l.append(v("NPER", 3, 5) { c in
            let r = try c.num(0), p = try c.num(1), v = try c.num(2), f = try c.num(3, 0), t = try c.num(4, 0)
            if r == 0 { if p == 0 { throw Err.num }; return .num(-(v + f) / p) }
            let k = p * (1 + r * t) / r, x = (k - f) / (k + v)
            if x <= 0 { throw Err.num }
            return .num(Foundation.log(x) / Foundation.log(1 + r))
        })
        l.append(v("RATE", 3, 6) { c in let n = try c.num(0), p = try c.num(1), v = try c.num(2), f = try c.num(3, 0), t = try c.num(4, 0); return .num(try root(try c.num(5, 0.1)) { r in fv(r, n, p, v, t) - f }) })
        l.append(v("IPMT", 4, 6) { .num(interest(try $0.num(0), try $0.num(1), try $0.num(2), try $0.num(3), try $0.num(4, 0), try $0.num(5, 0))) })
        l.append(v("PPMT", 4, 6) { c in let r = try c.num(0), k = try c.num(1), n = try c.num(2), v = try c.num(3), f = try c.num(4, 0), t = try c.num(5, 0); return .num(pmt(r, n, v, f, t) - interest(r, k, n, v, f, t)) })
        l.append(v("SLN", 3, 3) { c in let n = try c.num(2); if n == 0 { throw Err.div0 }; return .num((try c.num(0) - c.num(1)) / n) })
        l.append(all("NPV", 2, 255) { c in let r = try c.num(0); var s = 0.0, k = 1.0; try c.nums(1) { s += $0 / pow(1 + r, k); k += 1 }; return .num(s) })
        l.append(all("IRR", 1, 2) { c in let l = try c.list(at: 0); return .num(try root(try c.num(1, 0.1)) { r in var s = 0.0; for (i, x) in l.enumerated() { s += x / pow(1 + r, Double(i)) }; return s }) })
        l.append(all("XNPV", 3, 3) { c in let r = try c.num(0), l = try c.list(at: 1), d = try c.list(at: 2); guard l.count == d.count, !l.isEmpty else { throw Err.num }; return .num(flow(r, l, d)) })
        l.append(all("XIRR", 2, 3) { c in let l = try c.list(at: 0), d = try c.list(at: 1); guard l.count == d.count, !l.isEmpty else { throw Err.num }; return .num(try root(try c.num(2, 0.1)) { r in flow(r, l, d) }) })
        return l
    }
}
