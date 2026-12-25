// Старые книги .xls (Excel 97–2003): читаются и сразу переводятся в .xlsx. Диаграммы и рисунки оттуда не переносятся.
import Foundation

enum Xls {
    private static let table: [Int: (name: String, n: Int)] = {
        let s = "0:COUNT:-1 1:IF:-1 2:ISNA:1 3:ISERROR:1 4:SUM:-1 5:AVERAGE:-1 6:MIN:-1 7:MAX:-1 8:ROW:-1 9:COLUMN:-1 10:NA:0 11:NPV:-1 12:STDEV:-1 13:DOLLAR:-1 14:FIXED:-1 15:SIN:1 16:COS:1 " +
        "17:TAN:1 18:ATAN:1 19:PI:0 20:SQRT:1 21:EXP:1 22:LN:1 23:LOG10:1 24:ABS:1 25:INT:1 26:SIGN:1 27:ROUND:2 28:LOOKUP:-1 29:INDEX:-1 30:REPT:2 31:MID:3 32:LEN:1 33:VALUE:1 34:TRUE:0 " +
        "35:FALSE:0 36:AND:-1 37:OR:-1 38:NOT:1 39:MOD:2 40:DCOUNT:3 41:DSUM:3 42:DAVERAGE:3 43:DMIN:3 44:DMAX:3 45:DSTDEV:3 46:VAR:-1 47:DVAR:3 48:TEXT:2 49:LINEST:-1 50:TREND:-1 " +
        "51:LOGEST:-1 52:GROWTH:-1 56:PV:-1 57:FV:-1 58:NPER:-1 59:PMT:-1 60:RATE:-1 61:MIRR:3 62:IRR:-1 63:RAND:0 64:MATCH:-1 65:DATE:3 66:TIME:3 67:DAY:1 68:MONTH:1 69:YEAR:1 " +
        "70:WEEKDAY:-1 71:HOUR:1 72:MINUTE:1 73:SECOND:1 74:NOW:0 75:AREAS:1 76:ROWS:1 77:COLUMNS:1 78:OFFSET:-1 82:SEARCH:-1 83:TRANSPOSE:1 86:TYPE:1 97:ATAN2:2 98:ASIN:1 99:ACOS:1 " +
        "100:CHOOSE:-1 101:HLOOKUP:-1 102:VLOOKUP:-1 105:ISREF:1 109:LOG:-1 111:CHAR:1 112:LOWER:1 113:UPPER:1 114:PROPER:1 115:LEFT:-1 116:RIGHT:-1 117:EXACT:2 118:TRIM:1 119:REPLACE:4 " +
        "120:SUBSTITUTE:-1 121:CODE:1 124:FIND:-1 125:CELL:-1 126:ISERR:1 127:ISTEXT:1 128:ISNUMBER:1 129:ISBLANK:1 130:T:1 131:N:1 140:DATEVALUE:1 141:TIMEVALUE:1 142:SLN:3 143:SYD:4 " +
        "144:DDB:-1 148:INDIRECT:-1 162:CLEAN:1 163:MDETERM:1 164:MINVERSE:1 165:MMULT:2 167:IPMT:-1 168:PPMT:-1 169:COUNTA:-1 183:PRODUCT:-1 184:FACT:1 189:DPRODUCT:3 190:ISNONTEXT:1 " +
        "193:STDEVP:-1 194:VARP:-1 195:DSTDEVP:3 196:DVARP:3 197:TRUNC:-1 198:ISLOGICAL:1 199:DCOUNTA:3 204:USDOLLAR:-1 205:FINDB:-1 206:SEARCHB:-1 207:REPLACEB:4 208:LEFTB:-1 209:RIGHTB:-1 " +
        "210:MIDB:3 211:LENB:1 212:ROUNDUP:2 213:ROUNDDOWN:2 214:ASC:1 215:DBCS:1 216:RANK:-1 219:ADDRESS:-1 220:DAYS360:-1 221:TODAY:0 222:VDB:-1 227:MEDIAN:-1 228:SUMPRODUCT:-1 229:SINH:1 " +
        "230:COSH:1 231:TANH:1 232:ASINH:1 233:ACOSH:1 234:ATANH:1 235:DGET:3 244:INFO:1 247:DB:-1 252:FREQUENCY:2 261:ERROR.TYPE:1 269:AVEDEV:-1 270:BETADIST:-1 271:GAMMALN:1 " +
        "272:BETAINV:-1 273:BINOMDIST:4 274:CHIDIST:2 275:CHIINV:2 276:COMBIN:2 277:CONFIDENCE:3 278:CRITBINOM:3 279:EVEN:1 280:EXPONDIST:3 281:FDIST:3 282:FINV:3 283:FISHER:1 " +
        "284:FISHERINV:1 285:FLOOR:2 286:GAMMADIST:4 287:GAMMAINV:3 288:CEILING:2 289:HYPGEOMDIST:4 290:LOGNORMDIST:3 291:LOGINV:3 292:NEGBINOMDIST:3 293:NORMDIST:4 294:NORMSDIST:1 " +
        "295:NORMINV:3 296:NORMSINV:1 297:STANDARDIZE:3 298:ODD:1 299:PERMUT:2 300:POISSON:3 301:TDIST:3 302:WEIBULL:4 303:SUMXMY2:2 304:SUMX2MY2:2 305:SUMX2PY2:2 306:CHITEST:2 307:CORREL:2 " +
        "308:COVAR:2 309:FORECAST:3 310:FTEST:2 311:INTERCEPT:2 312:PEARSON:2 313:RSQ:2 314:STEYX:2 315:SLOPE:2 316:TTEST:4 317:PROB:-1 318:DEVSQ:-1 319:GEOMEAN:-1 320:HARMEAN:-1 " +
        "321:SUMSQ:-1 322:KURT:-1 323:SKEW:-1 324:ZTEST:-1 325:LARGE:2 326:SMALL:2 327:QUARTILE:2 328:PERCENTILE:2 329:PERCENTRANK:-1 330:MODE:-1 331:TRIMMEAN:2 332:TINV:2 " +
        "336:CONCATENATE:-1 337:POWER:2 342:RADIANS:1 343:DEGREES:1 344:SUBTOTAL:-1 345:SUMIF:-1 346:COUNTIF:2 347:COUNTBLANK:1 350:ISPMT:4 351:DATEDIF:3 352:DATESTRING:1 353:NUMBERSTRING:2 " +
        "354:ROMAN:-1 358:GETPIVOTDATA:-1 359:HYPERLINK:-1 360:PHONETIC:1 361:AVERAGEA:-1 362:MAXA:-1 363:MINA:-1 364:STDEVPA:-1 365:VARPA:-1 366:STDEVA:-1 367:VARA:-1 "
        var t: [Int: (name: String, n: Int)] = [:]
        for q in s.split(separator: " ") { let p = q.split(separator: ":"); if p.count == 3, let i = Int(p[0]), let n = Int(p[2]) { t[i] = (name: String(p[1]), n: n) } }
        return t
    }()
    private static let errors: [UInt8: String] = [0: "#NULL!", 7: "#DIV/0!", 15: "#VALUE!", 23: "#REF!", 29: "#NAME?", 36: "#NUM!", 42: "#N/A"]
    private static let signs: [UInt8: String] = [3: "+", 4: "-", 5: "*", 6: "/", 7: "^", 8: "&", 9: "<", 10: "<=", 11: "=", 12: ">=", 13: ">", 14: "<>", 15: " ", 16: ",", 17: ":"]
    private struct Odd: Error {}                       // такую формулу программа не разбирает: остаётся её значение
    typealias Bytes = [UInt8]

    @inline(__always) private static func w(_ d: Bytes, _ i: Int) -> Int { i + 1 < d.count && i >= 0 ? Int(d[i]) | Int(d[i + 1]) << 8 : 0 }
    @inline(__always) private static func dw(_ d: Bytes, _ i: Int) -> Int { w(d, i) | w(d, i + 2) << 16 }
    private static func double(_ d: Bytes, _ i: Int) -> Double {
        guard i + 8 <= d.count else { return 0 }
        var v: UInt64 = 0
        for k in 0..<8 { v |= UInt64(d[i + k]) << UInt64(8 * k) }
        return Double(bitPattern: v)
    }
    private static func part(_ d: Bytes, _ i: Int, _ n: Int) -> Bytes { let a = min(max(0, i), d.count), b = min(d.count, a + max(0, n)); return Array(d[a..<b]) }
    private static func units(_ d: Bytes, _ i: Int, _ n: Int) -> String { String(decoding: (0..<n).compactMap { (k: Int) -> UInt16? in i + 2 * k + 1 < d.count ? UInt16(w(d, i + 2 * k)) : nil }, as: UTF16.self) }
    /// Строка с признаком ширины букв впереди
    private static func text(_ d: Bytes, _ i: Int, _ n: Int) -> (s: String, end: Int) {
        guard i < d.count else { return ("", i) }
        if d[i] & 1 == 1 { return (units(d, i + 1, n), i + 1 + 2 * n) }
        return (String(String.UnicodeScalarView(part(d, i + 1, n).map { (b: UInt8) -> UnicodeScalar in UnicodeScalar(b) })), i + 1 + n)
    }

    // MARK: Файл в файле

    /// Поток с данным именем внутри старого файла Office
    static func stream(_ d: Bytes, _ names: [String]) -> Bytes? {
        guard d.count > 512, d.starts(with: [0xD0, 0xCF, 0x11, 0xE0]) else { return nil }
        let sec = 1 << min(16, w(d, 30)), mini = 1 << min(12, w(d, 32)), small = dw(d, 56), end = 0xFFFFFFFA
        func at(_ i: Int) -> Int { (i + 1) * sec }
        var parts = (0..<109).map { dw(d, 76 + 4 * $0) }, next = dw(d, 68), left = dw(d, 72)
        while left > 0, next < end, at(next) + sec <= d.count { let o = at(next); for i in 0..<(sec / 4 - 1) { parts.append(dw(d, o + 4 * i)) }; next = dw(d, o + sec - 4); left -= 1 }
        var fat: [Int] = []
        for f in parts where f < end && at(f) + sec <= d.count { let o = at(f); for i in 0..<(sec / 4) { fat.append(dw(d, o + 4 * i)) } }
        func chain(_ s0: Int) -> Bytes {
            var out = Bytes(), s = s0, guardian = 0
            while s < fat.count, guardian <= fat.count { out += part(d, at(s), sec); s = fat[s]; guardian += 1 }
            return out
        }
        let dir = chain(dw(d, 48)), mf = chain(dw(d, 60)), mfat = (0..<(mf.count / 4)).map { dw(mf, 4 * $0) }
        var list: [(name: String, kind: UInt8, start: Int, size: Int)] = []
        for i in stride(from: 0, to: dir.count - 127, by: 128) { list.append((name: units(dir, i, max(0, w(dir, i + 64) / 2 - 1)), kind: dir[i + 66], start: dw(dir, i + 116), size: dw(dir, i + 120))) }
        guard let root = list.first(where: { $0.kind == 5 }) else { return nil }
        for n in names {
            guard let e = list.first(where: { $0.kind == 2 && $0.name.lowercased() == n.lowercased() }) else { continue }
            if e.size >= small { return part(chain(e.start), 0, e.size) }
            let box = chain(root.start)
            var out = Bytes(), s = e.start, k = 0
            while s < mfat.count, k <= mfat.count { out += part(box, s * mini, mini); s = mfat[s]; k += 1 }
            return part(out, 0, e.size)
        }
        return nil
    }

    // MARK: Книга

    private struct Cell { var xf: Int, kind: String, v: String, f: String? = nil, area: (Int, Int, Int, Int)? = nil }
    private struct Shared { let r0: Int, r1: Int, c0: Int, c1: Int, code: Bytes, extra: Bytes }
    private final class Page {
        var name = "", hidden = false, kind: UInt8 = 0
        var rows: [Int: [Int: Cell]] = [:], heights: [Int: (h: Int, g: Int)] = [:], cols: [(a: Int, b: Int, w: Double, xf: Int, g: Int)] = []
        var merges: [String] = [], links: [(ref: String, url: String, place: String)] = [], grid = true, frozen = false, pane: (x: Int, y: Int)? = nil, wide = 0
    }
    private final class Names { var list: [String] = [], links: [(b: Int, a: Int, z: Int)] = [], books: [Character] = [], ext: [Int: [String]] = [:], defs: [(name: String, flags: Int, own: Int, f: String?)] = [] }

    private static func quoted(_ s: String) -> String {
        if s.range(of: "^[\\p{L}_][\\p{L}\\p{N}_.]*$", options: .regularExpression) != nil, s.range(of: "^[A-Za-z]{1,3}[0-9]+$", options: .regularExpression) == nil { return s }
        return "'" + s.replacingOccurrences(of: "'", with: "''") + "'"
    }
    private static func num(_ v: Double) -> String { v == v.rounded() && abs(v) < 1e15 ? String(Int64(v)) : "\(v)".uppercased() }
    private static func column(_ c0: Int) -> String { var c = c0 + 1, s = ""; while c > 0 { let r = (c - 1) % 26; s = String(UnicodeScalar(UInt8(65 + r))) + s; c = (c - 1) / 26 }; return s }
    /// Функции, которых в самом старом формате не было: приставка им больше не нужна
    private static func bare(_ n: String) -> String { let k = n.replacingOccurrences(of: "_xlfn.", with: ""); return ["SUMIFS", "COUNTIFS", "AVERAGEIF", "AVERAGEIFS", "IFERROR"].contains(k.uppercased()) ? k : n }

    /// Формула из записи обратного порядка — в обычный вид
    private static func formula(_ n: Names, _ d: Bytes, _ extra: Bytes, _ r0: Int, _ c0: Int) throws -> String {
        var st: [String] = [], i = 0, e = 0
        func pop() throws -> String { guard let x = st.popLast() else { throw Odd() }; return x }
        func ref(_ r: Int, _ c: Int) -> String { (c & 0x4000 != 0 ? "" : "$") + column(c & 0xFF) + (c & 0x8000 != 0 ? "" : "$") + String(r + 1) }
        func near(_ r1: Int, _ c: Int) -> String {
            var r = r1, k = c & 0xFF
            if c & 0x8000 != 0 { r = (r0 + (r > 32767 ? r - 65536 : r)) & 0xFFFF }
            if c & 0x4000 != 0 { k = (c0 + (k > 127 ? k - 256 : k)) & 0xFF }
            return ref(r, c & 0xC000 | k)
        }
        func area(_ a: Int, _ b: Int, _ c: Int, _ z: Int, _ rel: Bool) -> String {
            if !rel, a == 0, b == 65535 { return (c & 0x4000 != 0 ? "" : "$") + column(c & 0xFF) + ":" + (z & 0x4000 != 0 ? "" : "$") + column(z & 0xFF) }
            if !rel, c & 0xFF == 0, z & 0xFF == 255 { return (c & 0x8000 != 0 ? "" : "$") + String(a + 1) + ":" + (z & 0x8000 != 0 ? "" : "$") + String(b + 1) }
            return rel ? near(a, c) + ":" + near(b, z) : ref(a, c) + ":" + ref(b, z)
        }
        func sheet(_ x: Int) throws -> String {
            guard n.links.indices.contains(x) else { throw Odd() }
            let q = n.links[x]
            guard n.books.indices.contains(q.b), n.books[q.b] == "s", n.list.indices.contains(q.a), n.list.indices.contains(q.z) else { throw Odd() }
            return q.a == q.z ? quoted(n.list[q.a]) + "!" : "'" + n.list[q.a] + ":" + n.list[q.z] + "'!"
        }
        func call(_ name: String, _ k: Int) throws { guard k <= st.count else { throw Odd() }; let a = st.suffix(k).joined(separator: ","); st.removeLast(k); st.append(name + "(" + a + ")") }
        while i < d.count {
            let t = d[i]; i += 1
            if let s = signs[t] { let b = try pop(), a = try pop(); st.append(a + s + b); continue }
            switch t {
            case 0x12: st.append("+" + (try pop())); continue
            case 0x13: st.append("-" + (try pop())); continue
            case 0x14: st.append((try pop()) + "%"); continue
            case 0x15: st.append("(" + (try pop()) + ")"); continue
            case 0x16: st.append(""); continue
            case 0x17:
                guard i < d.count else { throw Odd() }
                let q = text(d, i + 1, Int(d[i])); i = q.end; st.append("\"" + q.s.replacingOccurrences(of: "\"", with: "\"\"") + "\""); continue
            case 0x19:
                guard i < d.count else { throw Odd() }
                let f = d[i], k = w(d, i + 1); i += 3
                if f & 4 != 0 { i += 2 * (k + 1) }
                if f & 16 != 0 { try call("SUM", 1) }
                continue
            case 0x1C: st.append(errors[i < d.count ? d[i] : 42] ?? "#N/A"); i += 1; continue
            case 0x1D: st.append(i < d.count && d[i] != 0 ? "TRUE" : "FALSE"); i += 1; continue
            case 0x1E: st.append(String(w(d, i))); i += 2; continue
            case 0x1F: st.append(num(double(d, i))); i += 8; continue
            default: break
            }
            guard t >= 0x20 else { throw Odd() }
            switch t & 0x1F | 0x20 {
            case 0x20:
                i += 7
                guard e < extra.count else { throw Odd() }
                let nc = Int(extra[e]) + 1, nr = w(extra, e + 1) + 1; e += 3
                var rows: [String] = []
                for _ in 0..<nr {
                    var l: [String] = []
                    for _ in 0..<nc {
                        guard e < extra.count else { throw Odd() }
                        let q = extra[e]; e += 1
                        if q == 2 { let s = text(extra, e + 2, w(extra, e)); e = s.end; l.append("\"" + s.s.replacingOccurrences(of: "\"", with: "\"\"") + "\""); continue }
                        guard e + 8 <= extra.count else { throw Odd() }
                        switch q { case 1: l.append(num(double(extra, e))); case 4: l.append(extra[e] != 0 ? "TRUE" : "FALSE"); case 16: l.append(errors[extra[e]] ?? "#N/A"); default: l.append("\"\"") }
                        e += 8
                    }
                    rows.append(l.joined(separator: ","))
                }
                st.append("{" + rows.joined(separator: ";") + "}")
            case 0x21: guard let q = table[w(d, i)], q.n >= 0 else { throw Odd() }; i += 2; try call(q.name, q.n)
            case 0x22:
                guard i < d.count else { throw Odd() }
                let k = Int(d[i] & 0x7F), q = w(d, i + 1) & 0x7FFF; i += 3
                if q == 255 {
                    guard k >= 1, k <= st.count else { throw Odd() }
                    let a = Array(st.suffix(k)); st.removeLast(k); st.append(bare(a[0]) + "(" + a.dropFirst().joined(separator: ",") + ")")
                } else { guard let f = table[q] else { throw Odd() }; try call(f.name, k) }
            case 0x23: let k = w(d, i); i += 4; guard k >= 1, k <= n.defs.count else { throw Odd() }; st.append(n.defs[k - 1].name)
            case 0x24: st.append(ref(w(d, i), w(d, i + 2))); i += 4
            case 0x25: st.append(area(w(d, i), w(d, i + 2), w(d, i + 4), w(d, i + 6), false)); i += 8
            case 0x26, 0x27, 0x28: i += 6
            case 0x29: i += 2
            case 0x2A: st.append("#REF!"); i += 4
            case 0x2B: st.append("#REF!"); i += 8
            case 0x2C: st.append(near(w(d, i), w(d, i + 2))); i += 4
            case 0x2D: st.append(area(w(d, i), w(d, i + 2), w(d, i + 4), w(d, i + 6), true)); i += 8
            case 0x39:
                let x = w(d, i), k = w(d, i + 2); i += 6
                guard n.links.indices.contains(x), k >= 1 else { throw Odd() }
                let b = n.links[x].b
                guard n.books.indices.contains(b) else { throw Odd() }
                if n.books[b] == "s" { guard k <= n.defs.count else { throw Odd() }; st.append(n.defs[k - 1].name) } else { guard n.books[b] == "a", let l = n.ext[b], k <= l.count else { throw Odd() }; st.append(l[k - 1]) }
            case 0x3A: let s = try sheet(w(d, i)); st.append(s + ref(w(d, i + 2), w(d, i + 4))); i += 6
            case 0x3B: let s = try sheet(w(d, i)); st.append(s + area(w(d, i + 2), w(d, i + 4), w(d, i + 6), w(d, i + 8), false)); i += 10
            case 0x3C: st.append("#REF!"); i += 6
            case 0x3D: st.append("#REF!"); i += 10
            default: throw Odd()
            }
        }
        guard st.count == 1 else { throw Odd() }
        return st[0]
    }
    /// Общие строки; длинные разорваны между записями, и у каждого куска свой признак ширины
    private static func strings(_ parts: [Bytes]) -> [String] {
        var out: [String] = [], p = 0, i = 8
        func byte() -> Int? {
            while p < parts.count, i >= parts[p].count { p += 1; i = 0 }
            guard p < parts.count else { return nil }
            i += 1
            return Int(parts[p][i - 1])
        }
        func word() -> Int? { guard let a = byte(), let b = byte() else { return nil }; return a | b << 8 }
        for _ in 0..<dw(parts[0], 4) {
            guard var n = word(), let f = byte() else { break }
            var runs = 0, ext = 0, wide = f & 1 == 1, s: [UInt16] = []
            if f & 8 != 0 { runs = word() ?? 0 }
            if f & 4 != 0 { ext = (word() ?? 0) | (word() ?? 0) << 16 }
            s.reserveCapacity(n)
            while n > 0 {
                if p < parts.count, i >= parts[p].count { p += 1; i = 0; guard p < parts.count, !parts[p].isEmpty else { break }; wide = parts[p][0] & 1 == 1; i = 1 }
                guard let c = wide ? word() : byte() else { break }
                s.append(UInt16(c)); n -= 1
            }
            for _ in 0..<(4 * runs + ext) { if byte() == nil { break } }
            out.append(String(decoding: s, as: UTF16.self))
        }
        return out
    }
    private static func short(_ v: Int) -> Double {
        let x: Double = v & 2 != 0 ? Double((v >= 0x80000000 ? v - 0x100000000 : v) >> 2) : Double(bitPattern: UInt64(v & 0xFFFFFFFC) << 32)
        return v & 1 != 0 ? x / 100 : x
    }

    /// Старая книга → байты новой
    static func convert(_ data: Data) throws -> Data {
        let file = Bytes(data)
        guard let d = stream(file, ["Workbook", "Book"]) else {
            throw FileError(T(stream(file, ["EncryptedPackage"]) != nil ? "Книга закрыта паролем: снимите пароль в Excel и откройте снова" : "Это не книга Excel"))
        }
        // Версия записана в самом начале: до Excel 97 всё устроено иначе
        guard w(d, 4) == 0x600 else { throw FileError(T("Книга сохранена в формате старше Excel 97: пересохраните её в Excel")) }
        let n = Names()
        var fonts: [Bytes] = [], xfs: [Bytes] = [], formats: [Int: String] = [:], palette: [Int: String] = [:], shared: [String] = [], old = false, pages: [(at: Int, page: Page)] = [], raw: [(Bytes, Bytes)] = []
        func records(_ from: Int, _ f: (Int, Bytes, Int) throws -> Bool) rethrows { var i = from; while i + 4 <= d.count { let k = w(d, i + 2); if try !f(w(d, i), part(d, i + 4, k), i + 4 + k) { return }; i += 4 + k } }
        var skip = 0, locked = false
        records(0) { t, b, end in
            if end <= skip { return true }
            switch t {
            case 0x0A: return false
            case 0x2F: locked = true; return false
            case 0x85:
                guard b.count > 7 else { return true }
                let p = Page(); p.name = text(b, 7, Int(b[6])).s; p.hidden = b[4] & 3 != 0; p.kind = b[5]
                pages.append((at: dw(b, 0), page: p)); n.list.append(p.name)
            case 0xFC:
                var l = [b], i = end
                while w(d, i) == 0x3C, i + 4 <= d.count { l.append(part(d, i + 4, w(d, i + 2))); i += 4 + w(d, i + 2) }
                skip = i; shared = strings(l)
            case 0x41E: formats[w(b, 0)] = text(b, 4, w(b, 2)).s
            case 0x31: fonts.append(b)
            case 0xE0: xfs.append(b)
            case 0x92: for k in 0..<w(b, 0) where 5 + 4 * k <= b.count { palette[8 + k] = String(format: "%02X%02X%02X", b[2 + 4 * k], b[3 + 4 * k], b[4 + 4 * k]) }
            case 0x22: old = w(b, 0) == 1
            case 0x1AE: n.books.append(b.count == 4 && w(b, 2) == 0x401 ? "s" : (b.count == 4 && w(b, 2) == 0x3A01 ? "a" : "o"))
            case 0x23: if b.count > 7 { n.ext[n.books.count - 1, default: []].append(text(b, 7, Int(b[6])).s) }
            case 0x17: for k in 0..<w(b, 0) { n.links.append((b: w(b, 2 + 6 * k), a: w(b, 4 + 6 * k), z: w(b, 6 + 6 * k))) }
            case 0x18:
                guard b.count > 14 else { return true }
                let q = text(b, 14, Int(b[3])), k = w(b, 4)
                n.defs.append((name: q.s, flags: w(b, 0), own: w(b, 8), f: nil)); raw.append((part(b, q.end, k), part(b, q.end + k, b.count)))
            default: break
            }
            return true
        }
        if locked { throw FileError(T("Книга закрыта паролем: снимите пароль в Excel и откройте снова")) }
        for i in raw.indices { n.defs[i].f = try? formula(n, raw[i].0, raw[i].1, 0, 0) }
        for q in pages where q.page.kind == 0 { sheet(d, q.at, q.page, n, shared) }
        let live = pages.map { $0.page }.filter { $0.kind == 0 }
        guard !live.isEmpty else { throw FileError(T("В книге нет ни одного листа с ячейками")) }
        return try write(live, n, fonts, xfs, formats, palette, old)
    }
    private static func sheet(_ d: Bytes, _ from: Int, _ s: Page, _ n: Names, _ shared: [String]) {
        var i = from, deep = 0, plans: [Shared] = [], arrays: [Shared] = [], forms: [(r: Int, c: Int, code: Bytes, extra: Bytes)] = [], last: (Int, Int)?
        func put(_ r: Int, _ c: Int, _ x: Cell) { s.rows[r, default: [:]][c] = x; s.wide = max(s.wide, c + 1) }
        while i + 4 <= d.count {
            let t = w(d, i), k = w(d, i + 2), b = part(d, i + 4, k)
            i += 4 + k
            if t == 0x809 { deep += 1; continue }
            if t == 0x0A { deep -= 1; if deep <= 0 { break }; continue }
            // Внутри листа лежат ещё и диаграммы со своими записями
            if deep != 1 { continue }
            let r = w(b, 0), c = w(b, 2), xf = w(b, 4)
            switch t {
            case 0x203: put(r, c, Cell(xf: xf, kind: "n", v: num(double(b, 6))))
            case 0x27E: put(r, c, Cell(xf: xf, kind: "n", v: num(short(dw(b, 6)))))
            case 0xBD: for j in 0..<max(0, (b.count - 6) / 6) { put(r, c + j, Cell(xf: w(b, 4 + 6 * j), kind: "n", v: num(short(dw(b, 6 + 6 * j))))) }
            case 0xFD: let j = dw(b, 6); put(r, c, Cell(xf: xf, kind: "s", v: shared.indices.contains(j) ? shared[j] : ""))
            case 0x204: put(r, c, Cell(xf: xf, kind: "s", v: text(b, 8, w(b, 6)).s))
            case 0x201: put(r, c, Cell(xf: xf, kind: "", v: ""))
            case 0xBE: for j in 0..<max(0, (b.count - 6) / 2) { put(r, c + j, Cell(xf: w(b, 4 + 2 * j), kind: "", v: "")) }
            case 0x205: if b.count > 7 { put(r, c, b[7] != 0 ? Cell(xf: xf, kind: "e", v: errors[b[6]] ?? "#N/A") : Cell(xf: xf, kind: "b", v: b[6] != 0 ? "1" : "0")) }
            case 0x06:
                guard b.count >= 22 else { continue }
                last = nil
                var x = Cell(xf: xf, kind: "n", v: "")
                if w(b, 12) == 0xFFFF {
                    switch b[6] { case 0: x.kind = "str"; last = (r, c); case 1: x.kind = "b"; x.v = b[8] != 0 ? "1" : "0"; case 2: x.kind = "e"; x.v = errors[b[8]] ?? "#N/A"; default: x.kind = "str" }
                } else { x.v = num(double(b, 6)) }
                put(r, c, x)
                forms.append((r: r, c: c, code: part(b, 22, w(b, 20)), extra: part(b, 22 + w(b, 20), b.count)))
            case 0x207: if let q = last { s.rows[q.0]?[q.1]?.v = text(b, 2, w(b, 0)).s; last = nil }
            case 0x4BC, 0x221:
                guard b.count > 10 else { continue }
                let o = t == 0x4BC ? 10 : 14, q = Shared(r0: r, r1: c, c0: Int(b[4]), c1: Int(b[5]), code: part(b, o, w(b, o - 2)), extra: part(b, o + w(b, o - 2), b.count))
                if t == 0x4BC { plans.append(q) } else { arrays.append(q) }
            case 0x208: s.heights[r] = (h: w(b, 6), g: dw(b, 12))
            case 0x7D: s.cols.append((a: r, b: min(255, c), w: Double(xf) / 256, xf: w(b, 6), g: w(b, 8)))
            case 0xE5: for j in 0..<r { s.merges.append(column(w(b, 6 + 8 * j)) + String(w(b, 2 + 8 * j) + 1) + ":" + column(w(b, 8 + 8 * j)) + String(w(b, 4 + 8 * j) + 1)) }
            case 0x23E: s.grid = r & 2 != 0; s.frozen = r & 8 != 0
            case 0x41: s.pane = (x: r, y: c)
            case 0x1B8: link(b, s)
            default: break
            }
        }
        for q in forms {
            var f: String?, area: (Int, Int, Int, Int)?
            if q.code.first == 1 {
                func home(_ l: [Shared]) -> Shared? { l.first { $0.r0 <= q.r && q.r <= $0.r1 && $0.c0 <= q.c && q.c <= $0.c1 } }
                if let a = home(arrays) {
                    if a.r0 != q.r || a.c0 != q.c { continue }
                    f = try? formula(n, a.code, a.extra, q.r, q.c); area = (a.r0, a.c0, a.r1, a.c1)
                } else if let a = home(plans) { f = try? formula(n, a.code, a.extra, q.r, q.c) }
            } else { f = try? formula(n, q.code, q.extra, q.r, q.c) }
            s.rows[q.r]?[q.c]?.f = f; if f != nil { s.rows[q.r]?[q.c]?.area = area }
        }
    }
    private static func link(_ b: Bytes, _ s: Page) {
        guard b.count > 32 else { return }
        let ref = column(w(b, 4)) + String(w(b, 0) + 1) + ":" + column(w(b, 6)) + String(w(b, 2) + 1), f = dw(b, 28)
        var i = 32, url = "", place = ""
        func string() -> String { let k = dw(b, i); i += 4; guard k > 0, k < 100_000 else { return "" }; let t = units(b, i, k - 1); i += 2 * k; return t }
        if f & 0x10 != 0 { _ = string() }
        if f & 0x80 != 0 { _ = string() }
        if f & 1 != 0 {
            if part(b, i, 4) == [0xE0, 0xC9, 0xEA, 0x79] { i += 16; let k = dw(b, i); i += 4; url = units(b, i, max(0, k / 2)).components(separatedBy: "\0")[0]; i += k } else { return }
        }
        if f & 8 != 0 { place = string() }
        if !url.isEmpty || !place.isEmpty { s.links.append((ref: ref, url: url, place: place)) }
    }

    // MARK: Запись новой книги

    private static func esc(_ s: String) -> String { var o = ""; XNode.escape(s, attr: true, &o); return o }
    private static let basic = ["000000", "FFFFFF", "FF0000", "00FF00", "0000FF", "FFFF00", "FF00FF", "00FFFF", "800000", "008000", "000080", "808000", "800080", "008080", "C0C0C0", "808080", "9999FF", "993366", "FFFFCC", "CCFFFF", "660066", "FF8080", "0066CC", "CCCCFF", "000080", "FF00FF", "FFFF00", "00FFFF", "800080", "800000", "008080", "0000FF", "00CCFF", "CCFFFF", "CCFFCC", "FFFF99", "99CCFF", "FF99CC", "CC99FF", "FFCC99", "3366FF", "33CCCC", "99CC00", "FFCC00", "FF9900", "FF6600", "666699", "969696", "003366", "339966", "003300", "333300", "993300", "993366", "333399", "333333"]

    private static func write(_ pages: [Page], _ n: Names, _ fonts: [Bytes], _ xfs: [Bytes], _ formats: [Int: String], _ palette: [Int: String], _ old: Bool) throws -> Data {
        let main = "xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\"", rel = "http://schemas.openxmlformats.org/officeDocument/2006/relationships"
        func color(_ i: Int, _ tag: String) -> String {
            if i < 8 { return "<\(tag) rgb=\"FF\(basic[max(0, i)])\"/>" }
            guard i < 64 else { return "" }
            return "<\(tag) rgb=\"FF\(palette[i] ?? basic[i - 8])\"/>"
        }
        // Вид ячеек
        var st = "<styleSheet \(main)>"
        let own = formats.filter { $0.key >= 164 }.sorted { $0.key < $1.key }
        if !own.isEmpty {
            let l: [String] = own.map { q in "<numFmt numFmtId=\"\(q.key)\" formatCode=\"\(esc(q.value))\"/>" }
            st += "<numFmts count=\"\(own.count)\">\(l.joined())</numFmts>"
        }
        st += "<fonts count=\"\(max(1, fonts.count))\">"
        for b in fonts {
            st += "<font>"
            st += (w(b, 6) >= 600 ? "<b/>" : "")
            st += (w(b, 2) & 2 != 0 ? "<i/>" : "")
            st += (w(b, 2) & 8 != 0 ? "<strike/>" : "")
            if b.count > 10, b[10] != 0 { st += b[10] & 3 == 2 ? "<u val=\"double\"/>" : "<u/>" }
            if w(b, 8) == 1 || w(b, 8) == 2 { st += "<vertAlign val=\"\(w(b, 8) == 1 ? "superscript" : "subscript")\"/>" }
            st += "<sz val=\"\(num(Double(w(b, 0)) / 20))\"/>"
            st += color(w(b, 4), "color")
            st += "<name val=\"\(esc(b.count > 15 ? text(b, 15, Int(b[14])).s : "Calibri"))\"/></font>"
        }
        if fonts.isEmpty { st += "<font><sz val=\"10\"/><name val=\"Arial\"/></font>" }
        st += "</fonts>"
        var fills = ["<fill><patternFill patternType=\"none\"/></fill>", "<fill><patternFill patternType=\"gray125\"/></fill>"], borders = ["<border><left/><right/><top/><bottom/><diagonal/></border>"], cells = ""
        func index(_ l: inout [String], _ s: String) -> Int { if let i = l.firstIndex(of: s) { return i }; l.append(s); return l.count - 1 }
        let patterns = ["none", "solid", "mediumGray", "darkGray", "lightGray", "darkHorizontal", "darkVertical", "darkDown", "darkUp", "darkGrid", "darkTrellis", "lightHorizontal", "lightVertical", "lightDown", "lightUp", "lightGrid", "lightTrellis", "gray125", "gray0625"]
        let lines = ["", "thin", "medium", "dashed", "dotted", "thick", "double", "hair", "mediumDashed", "dashDot", "mediumDashDot", "dashDotDot", "mediumDashDotDot", "slantDashDot"]
        let sides = ["general", "left", "center", "right", "fill", "justify", "centerContinuous", "distributed"], ups = ["top", "center", "bottom", "justify", "distributed"]
        for b in xfs {
            let x = dw(b, 10), y = dw(b, 14), z = w(b, 18), pat = (y >> 26) & 63
            var fill = 0, border = 0
            if pat > 0, pat < patterns.count { fill = index(&fills, "<fill><patternFill patternType=\"\(patterns[pat])\">" + color(z & 127, "fgColor") + color((z >> 7) & 127, "bgColor") + "</patternFill></fill>") }
            func side(_ tag: String, _ k: Int, _ c: Int) -> String { k > 0 && k < lines.count ? "<\(tag) style=\"\(lines[k])\">" + color(c, "color") + "</\(tag)>" : "<\(tag)/>" }
            if x & 0xFFFF != 0 {
                let l = side("left", x & 15, (x >> 16) & 127), r = side("right", (x >> 4) & 15, (x >> 23) & 127)
                let t = side("top", (x >> 8) & 15, y & 127), u = side("bottom", (x >> 12) & 15, (y >> 7) & 127)
                border = index(&borders, "<border>\(l)\(r)\(t)\(u)<diagonal/></border>")
            }
            let f = w(b, 0), a = b.count > 8 ? b : Bytes(repeating: 0, count: 9), h = Int(a[6] & 7), v = Int(a[6] >> 4 & 7), rot = Int(a[7]), tab = Int(a[8] & 15)
            cells += "<xf numFmtId=\"\(w(b, 2))\" fontId=\"\(min(max(0, fonts.count - 1), f > 4 ? f - 1 : f))\" fillId=\"\(fill)\" borderId=\"\(border)\" xfId=\"0\" applyNumberFormat=\"1\" applyFont=\"1\" applyFill=\"1\" applyBorder=\"1\" applyAlignment=\"1\" applyProtection=\"1\"><alignment"
            if h > 0 { cells += " horizontal=\"\(sides[h])\"" }
            if v < ups.count, v != 2 { cells += " vertical=\"\(ups[v])\"" }
            if a[6] & 8 != 0 { cells += " wrapText=\"1\"" }
            if rot > 0 { cells += " textRotation=\"\(rot)\"" }
            if tab > 0 { cells += " indent=\"\(tab)\"" }
            cells += "/>"
            cells += (w(b, 4) & 1 == 0 ? "<protection locked=\"0\"/>" : "")
            cells += "</xf>"
        }
        if xfs.isEmpty { cells = "<xf numFmtId=\"0\" fontId=\"0\" fillId=\"0\" borderId=\"0\" xfId=\"0\"/>" }
        // Ноль у новой книги — вид по умолчанию; у старой это номер 15, поэтому он встаёт первым, а остальные сдвигаются на один
        let usual = xfs.indices.contains(15) ? 15 : 0
        let each = cells.components(separatedBy: "</xf>").dropLast().map { $0 + "</xf>" }
        if !xfs.isEmpty, each.count == xfs.count { cells = each[usual] + each.joined() }
        let shift = !xfs.isEmpty && each.count == xfs.count
        func style(_ x: Int) -> Int { shift ? (x == usual || x >= xfs.count ? 0 : x + 1) : 0 }
        st += "<fills count=\"\(fills.count)\">\(fills.joined())</fills><borders count=\"\(borders.count)\">\(borders.joined())</borders><cellStyleXfs count=\"1\"><xf numFmtId=\"0\" fontId=\"0\" fillId=\"0\" borderId=\"0\"/></cellStyleXfs><cellXfs count=\"\(max(1, xfs.count + (shift ? 1 : 0)))\">\(cells)</cellXfs><cellStyles count=\"1\"><cellStyle name=\"Normal\" xfId=\"0\" builtinId=\"0\"/></cellStyles></styleSheet>"

        var words: [String: Int] = [:], list: [String] = [], out: [(String, Blob)] = [], types = "", rels = "", sheets = ""
        func word(_ s: String) -> Int { if let i = words[s] { return i }; words[s] = list.count; list.append(s); return list.count - 1 }
        let top = "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?>\n"
        func add(_ p: String, _ s: String) { out.append((p, Blob(Data((top + s).utf8)))) }
        for (i, s) in pages.enumerated() {
            var x = "<worksheet \(main) xmlns:r=\"\(rel)\"><sheetViews><sheetView workbookViewId=\"0\"" + (s.grid ? "" : " showGridLines=\"0\"")
            if s.frozen, let p = s.pane, p.x + p.y > 0 {
                x += "><pane"
                x += (p.x > 0 ? " xSplit=\"\(p.x)\"" : "")
                x += (p.y > 0 ? " ySplit=\"\(p.y)\"" : "")
                x += " topLeftCell=\"\(column(p.x))\(p.y + 1)\" activePane=\"\(p.x > 0 && p.y > 0 ? "bottomRight" : (p.x > 0 ? "topRight" : "bottomLeft"))\" state=\"frozen\"/></sheetView>"
            } else { x += "/>" }
            x += "</sheetViews><sheetFormatPr defaultRowHeight=\"12.75\"/>"
            let cols = s.cols.filter { $0.a <= $0.b && $0.a < 256 }.sorted { $0.a < $1.a }
            if !cols.isEmpty {
                x += "<cols>"
                var at = -1
                for c in cols where c.a > at {
                    at = c.b
                    let k = c.g >> 8 & 7, look = style(c.xf)
                    x += "<col min=\"\(c.a + 1)\" max=\"\(c.b + 1)\" width=\"\(num(c.w))\" customWidth=\"1\""
                    if look > 0 { x += " style=\"\(look)\"" }
                    if c.g & 1 != 0 { x += " hidden=\"1\"" }
                    if k > 0 { x += " outlineLevel=\"\(k)\"" }
                    x += "/>"
                }
                x += "</cols>"
            }
            x += "<sheetData>"
            for r in Set(s.rows.keys).union(s.heights.keys).sorted() {
                x += "<row r=\"\(r + 1)\""
                if let q = s.heights[r] {
                    if q.g & 0x40 != 0 { x += " ht=\"\(num(Double(q.h & 0x7FFF) / 20))\" customHeight=\"1\"" }
                    if q.g & 0x20 != 0 { x += " hidden=\"1\"" }
                    if q.g & 7 > 0 { x += " outlineLevel=\"\(q.g & 7)\"" }
                }
                x += ">"
                for (c, q) in (s.rows[r] ?? [:]).sorted(by: { $0.key < $1.key }) {
                    x += "<c r=\"\(column(c))\(r + 1)\"" + (style(q.xf) > 0 ? " s=\"\(style(q.xf))\"" : "")
                    if q.kind.isEmpty { x += "/>"; continue }
                    let kind = q.f != nil && q.kind == "s" ? "str" : (q.f == nil && q.kind == "str" ? "s" : q.kind)
                    if kind != "n" { x += " t=\"\(kind)\"" }
                    x += ">"
                    if let f = q.f {
                        x += "<f"
                        if let a = q.area { x += " t=\"array\" ref=\"\(column(a.1))\(a.0 + 1):\(column(a.3))\(a.2 + 1)\"" }
                        x += ">\(esc(f))</f>"
                    }
                    x += "<v>\(kind == "s" ? String(word(q.v)) : esc(q.v))</v></c>"
                }
                x += "</row>"
            }
            x += "</sheetData>"
            if !s.merges.isEmpty {
                let l: [String] = s.merges.map { "<mergeCell ref=\"\($0)\"/>" }
                x += "<mergeCells count=\"\(s.merges.count)\">\(l.joined())</mergeCells>"
            }
            var links = "", own = ""
            for (k, l) in s.links.enumerated() {
                links += "<hyperlink ref=\"\(l.ref)\""
                links += (l.url.isEmpty ? "" : " r:id=\"rId\(k + 1)\"")
                links += (l.place.isEmpty ? "" : " location=\"\(esc(l.place))\"")
                links += "/>"
                if !l.url.isEmpty { own += "<Relationship Id=\"rId\(k + 1)\" Type=\"\(rel)/hyperlink\" Target=\"\(esc(l.url))\" TargetMode=\"External\"/>" }
            }
            if !links.isEmpty { x += "<hyperlinks>\(links)</hyperlinks>" }
            x += "</worksheet>"
            add("xl/worksheets/sheet\(i + 1).xml", x)
            if !own.isEmpty { add("xl/worksheets/_rels/sheet\(i + 1).xml.rels", "<Relationships xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\">\(own)</Relationships>") }
            types += "<Override PartName=\"/xl/worksheets/sheet\(i + 1).xml\" ContentType=\"application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml\"/>"
            rels += "<Relationship Id=\"rId\(i + 1)\" Type=\"\(rel)/worksheet\" Target=\"worksheets/sheet\(i + 1).xml\"/>"
            sheets += "<sheet name=\"\(esc(s.name))\" sheetId=\"\(i + 1)\""
            sheets += (s.hidden ? " state=\"hidden\"" : "")
            sheets += " r:id=\"rId\(i + 1)\"/>"
        }
        var defs = "", seen = Set<String>()
        for q in n.defs {
            guard let f = q.f, f != "#NAME?", !q.name.hasPrefix("_xlfn") else { continue }
            var name = q.name
            // Встроенные имена записаны одной буквой: область печати и повторяемые строки
            if q.flags & 0x20 != 0 { switch q.name.unicodeScalars.first?.value { case 6: name = "_xlnm.Print_Area"; case 7: name = "_xlnm.Print_Titles"; default: continue } } else if name.hasPrefix("_xlnm") { continue }
            let at = q.own > 0 && n.list.indices.contains(q.own - 1) ? pages.firstIndex { $0.name == n.list[q.own - 1] } : nil
            guard seen.insert(name.lowercased() + "|" + String(at ?? -1)).inserted else { continue }
            defs += "<definedName name=\"\(esc(name))\""
            defs += (at.map { " localSheetId=\"\($0)\"" } ?? "")
            defs += (q.flags & 1 != 0 ? " hidden=\"1\"" : "")
            defs += ">\(esc(f))</definedName>"
        }
        let k = pages.count
        add("xl/workbook.xml", "<workbook \(main) xmlns:r=\"\(rel)\"><workbookPr\(old ? " date1904=\"1\"" : "")/><bookViews><workbookView/></bookViews><sheets>\(sheets)</sheets>\(defs.isEmpty ? "" : "<definedNames>\(defs)</definedNames>")</workbook>")
        add("xl/_rels/workbook.xml.rels", "<Relationships xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\">\(rels)<Relationship Id=\"rId\(k + 1)\" Type=\"\(rel)/styles\" Target=\"styles.xml\"/><Relationship Id=\"rId\(k + 2)\" Type=\"\(rel)/sharedStrings\" Target=\"sharedStrings.xml\"/></Relationships>")
        add("xl/styles.xml", st)
        add("xl/sharedStrings.xml", "<sst \(main) uniqueCount=\"\(list.count)\">" + list.map { "<si><t xml:space=\"preserve\">\(esc($0))</t></si>" }.joined() + "</sst>")
        add("_rels/.rels", "<Relationships xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\"><Relationship Id=\"rId1\" Type=\"\(rel)/officeDocument\" Target=\"xl/workbook.xml\"/></Relationships>")
        let ct = "application/vnd.openxmlformats-officedocument.spreadsheetml."
        out.insert(("[Content_Types].xml", Blob(Data((top + "<Types xmlns=\"http://schemas.openxmlformats.org/package/2006/content-types\"><Default Extension=\"rels\" ContentType=\"application/vnd.openxmlformats-package.relationships+xml\"/><Default Extension=\"xml\" ContentType=\"application/xml\"/><Override PartName=\"/xl/workbook.xml\" ContentType=\"\(ct)sheet.main+xml\"/>\(types)<Override PartName=\"/xl/styles.xml\" ContentType=\"\(ct)styles+xml\"/><Override PartName=\"/xl/sharedStrings.xml\" ContentType=\"\(ct)sharedStrings+xml\"/></Types>").utf8))), at: 0)
        return Zip.write(out)
    }
}
