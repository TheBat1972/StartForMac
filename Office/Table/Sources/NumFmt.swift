// Числовые форматы Excel: «# ##0,00 ₽», «ДД.ММ.ГГГГ», «[Red]-0;0». И обратное действие — понять, что набрали в ячейке.
import Foundation

/// Дни так, как их считает Excel: 1 — это 1 января 1900 года, и существует 29 февраля 1900-го
enum Days {
    static var shift = 0                               // 1462 у книг, начатых на старых Маках (счёт с 1904 года)
    private static func civil(_ y0: Int, _ m: Int, _ d: Int) -> Int {
        let y = m <= 2 ? y0 - 1 : y0, era = (y >= 0 ? y : y - 399) / 400, yoe = y - era * 400
        let doy = (153 * (m + (m > 2 ? -3 : 9)) + 2) / 5 + d - 1, doe = yoe * 365 + yoe / 4 - yoe / 100 + doy
        return era * 146097 + doe - 719468
    }
    static func serial(_ y: Int, _ m: Int, _ d: Int) -> Int {
        let n = civil(y, m, d) + 25569
        return (n < 61 && shift == 0 ? n - 1 : n) - shift
    }
    static func parts(_ s0: Int) -> (y: Int, m: Int, d: Int) {
        let s = s0 + shift
        if shift == 0 { if s == 60 { return (1900, 2, 29) }; if s == 0 { return (1900, 1, 0) } }
        let z = (s < 60 && shift == 0 ? s + 1 : s) - 25569 + 719468, era = (z >= 0 ? z : z - 146096) / 146097, doe = z - era * 146097
        let yoe = (doe - doe / 1460 + doe / 36524 - doe / 146096) / 365, doy = doe - (365 * yoe + yoe / 4 - yoe / 100), mp = (5 * doy + 2) / 153
        let m = mp + (mp < 10 ? 3 : -9)
        return (yoe + era * 400 + (m <= 2 ? 1 : 0), m, doy - (153 * mp + 2) / 5 + 1)
    }
    static func length(_ y: Int, _ m: Int) -> Int { m == 2 ? (y % 4 == 0 && (y % 100 != 0 || y % 400 == 0) ? 29 : 28) : ([4, 6, 9, 11].contains(m) ? 30 : 31) }
    static func now(_ d: Date) -> Double {
        let c = Calendar(identifier: .gregorian).dateComponents([.year, .month, .day, .hour, .minute, .second], from: d)
        let day = serial(c.year ?? 2000, c.month ?? 1, c.day ?? 1), h: Int = c.hour ?? 0, m: Int = c.minute ?? 0, s: Int = c.second ?? 0
        let sec: Int = h * 3600 + m * 60 + s
        return Double(day) + Double(sec) / 86400
    }
    static let ruOf = ["января", "февраля", "марта", "апреля", "мая", "июня", "июля", "августа", "сентября", "октября", "ноября", "декабря"]
    static let ru = ["Январь", "Февраль", "Март", "Апрель", "Май", "Июнь", "Июль", "Август", "Сентябрь", "Октябрь", "Ноябрь", "Декабрь"]
    static let ruShort = ["янв", "фев", "мар", "апр", "май", "июн", "июл", "авг", "сен", "окт", "ноя", "дек"]
    static let en = ["January", "February", "March", "April", "May", "June", "July", "August", "September", "October", "November", "December"]
    static let ruWeek = ["воскресенье", "понедельник", "вторник", "среда", "четверг", "пятница", "суббота"], ruWeekShort = ["Вс", "Пн", "Вт", "Ср", "Чт", "Пт", "Сб"]
    static let enWeek = ["Sunday", "Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday"]
}

struct Shown { var text: String, color: String? = nil, fill: (at: Int, ch: Character)? = nil }

final class NumFmt {
    private enum Part { case lit(String), dig(Character), dot, pct, exp(String), slash, general, at, skip, fill(Character), date(Character, Int), lapse(Character, Int), ampm(Bool), sub(Int) }
    private struct Section { var parts: [Part] = [], color: String? = nil, test: (op: String, v: Double)? = nil, date = false, group = false, scale = 0, pcts = 0 }
    let code: String
    private var list: [Section] = []
    private static var cache: [String: NumFmt] = [:]
    static func of(_ c: String) -> NumFmt { if let f = cache[c] { return f }; let f = NumFmt(c); cache[c] = f; return f }
    static let builtin: [Int: String] = [0: "General", 1: "0", 2: "0.00", 3: "#,##0", 4: "#,##0.00", 5: "#,##0\\ \"₽\"", 6: "#,##0\\ \"₽\";[Red]\\-#,##0\\ \"₽\"", 7: "#,##0.00\\ \"₽\"", 8: "#,##0.00\\ \"₽\";[Red]\\-#,##0.00\\ \"₽\"",
        9: "0%", 10: "0.00%", 11: "0.00E+00", 12: "# ?/?", 13: "# ??/??", 14: "dd.mm.yyyy", 15: "d-mmm-yy", 16: "d-mmm", 17: "mmm-yy", 18: "h:mm AM/PM", 19: "h:mm:ss AM/PM", 20: "h:mm", 21: "h:mm:ss", 22: "dd.mm.yyyy h:mm",
        37: "#,##0;\\-#,##0", 38: "#,##0;[Red]\\-#,##0", 39: "#,##0.00;\\-#,##0.00", 40: "#,##0.00;[Red]\\-#,##0.00",
        41: "_-* #,##0_-;\\-* #,##0_-;_-* \"-\"_-;_-@_-", 42: "_-* #,##0\\ \"₽\"_-;\\-* #,##0\\ \"₽\"_-;_-* \"-\"\\ \"₽\"_-;_-@_-", 43: "_-* #,##0.00_-;\\-* #,##0.00_-;_-* \"-\"??_-;_-@_-", 44: "_-* #,##0.00\\ \"₽\"_-;\\-* #,##0.00\\ \"₽\"_-;_-* \"-\"??\\ \"₽\"_-;_-@_-",
        45: "mm:ss", 46: "[h]:mm:ss", 47: "mm:ss.0", 48: "##0.0E+0", 49: "@"]
    static var point: String { Loc.english ? "." : "," }
    static var space: String { Loc.english ? "," : "\u{A0}" }
    var isDate: Bool { list.first?.date ?? false }
    var isText: Bool { code == "@" }
    var isGeneral: Bool { list.count == 1 && list[0].parts.count == 1 && { if case .general = list[0].parts[0] { return true }; return false }() }

    /// Код, набранный по-русски: «ДД.ММ.ГГГГ», «# ##0,00»
    static func foreign(_ s: String) -> String {
        var t = ""
        var quoted = false
        for c in s {
            if c == "\"" { quoted.toggle() }
            if quoted { t.append(c); continue }
            switch c {
            case "Д", "д": t += "d"; case "М", "м": t += "m"; case "Г", "г": t += "y"; case "Ч", "ч": t += "h"; case "С", "с": t += "s"
            default: t.append(c)
            }
        }
        if t.lowercased().contains("основной") { return "General" }
        guard !t.contains("."), !t.contains("d"), !t.contains("y"), t.contains("0") || t.contains("#") else { return t }
        if t.range(of: "#,##0") == nil {
            if let r = t.range(of: "[0#],[0#]", options: .regularExpression) { let i = t.index(after: r.lowerBound); t.replaceSubrange(i...i, with: ".") }
            t = t.replacingOccurrences(of: "[ \u{A0}](?=[0#])", with: ",", options: .regularExpression)
        }
        return t
    }

    private init(_ c: String) {
        code = c
        var cuts: [String] = [""], q = false, esc = false
        for ch in c {
            if esc { cuts[cuts.count - 1].append(ch); esc = false; continue }
            if ch == "\"" { q.toggle() } else if ch == "\\", !q { esc = true } else if ch == ";", !q { cuts.append(""); continue }
            cuts[cuts.count - 1].append(ch)
        }
        list = cuts.prefix(4).map { NumFmt.section(Array($0)) }
    }
    private static let colors = ["black": "000000", "blue": "0000FF", "cyan": "00FFFF", "green": "00B050", "magenta": "FF00FF", "red": "FF0000", "white": "FFFFFF", "yellow": "FFFF00",
        "черный": "000000", "чёрный": "000000", "синий": "0000FF", "голубой": "00FFFF", "зеленый": "00B050", "зелёный": "00B050", "фиолетовый": "FF00FF", "красный": "FF0000", "белый": "FFFFFF", "желтый": "FFFF00", "жёлтый": "FFFF00"]

    private static func section(_ s: [Character]) -> Section {
        var o = Section(), i = 0
        func lit(_ t: String) { if case .lit(let p)? = o.parts.last { o.parts[o.parts.count - 1] = .lit(p + t) } else { o.parts.append(.lit(t)) } }
        func run(_ c: Character) -> Int { var k = i; while k < s.count, s[k].lowercased() == String(c) { k += 1 }; return k - i }
        let low = String(s).lowercased()
        if low.trimmingCharacters(in: .whitespaces) == "general" || low == "основной" { o.parts = [.general]; return o }
        while i < s.count {
            let c = s[i], l: Character = String(c).lowercased().first ?? c
            switch l {
            case "\"":
                var t = ""
                i += 1
                while i < s.count, s[i] != "\"" { t.append(s[i]); i += 1 }
                i += 1
                lit(t); continue
            case "\\": if i + 1 < s.count { lit(String(s[i + 1])) }; i += 2; continue
            case "_": o.parts.append(.skip); i += 2; continue
            case "*": if i + 1 < s.count { o.parts.append(.fill(s[i + 1])) }; i += 2; continue
            case "[":
                var t = ""
                i += 1
                while i < s.count, s[i] != "]" { t.append(s[i]); i += 1 }
                i += 1
                let w = t.lowercased()
                if let k = colors[w] { o.color = k } else if w.hasPrefix("$") { lit(String(t.dropFirst().split(separator: "-", omittingEmptySubsequences: false).first ?? "")) }
                else if let f = w.first, "hmsчс".contains(f), w.allSatisfy({ $0 == f }) { o.parts.append(.lapse(f == "ч" ? "h" : (f == "с" ? "s" : f), w.count)); o.date = true }
                else { for p in ["<>", "<=", ">=", "=", "<", ">"] where w.hasPrefix(p) { if let v = Double(w.dropFirst(p.count).replacingOccurrences(of: ",", with: ".")) { o.test = (p, v) }; break } }
                continue
            case "0", "#", "?": o.parts.append(.dig(c)); i += 1; continue
            case ".":
                if o.date, i + 1 < s.count, s[i + 1] == "0" { i += 1; let n = run("0"); o.parts.append(.sub(n)); i += n; continue }
                if o.date { lit("."); i += 1; continue }
                o.parts.append(.dot); i += 1; continue
            case ",":
                var k = i + 1
                while k < s.count, s[k] == "," { k += 1 }
                let more = k < s.count && "0#?".contains(s[k]), was: Bool = { if case .dig? = o.parts.last { return true }; if case .dot? = o.parts.last { return true }; return false }()
                if more && was { o.group = true } else if was { o.scale += k - i } else { lit(String(repeating: ",", count: k - i)) }
                i = k; continue
            case "%": o.parts.append(.pct); o.pcts += 1; i += 1; continue
            case "e":
                if i + 1 < s.count, s[i + 1] == "+" || s[i + 1] == "-" { o.parts.append(.exp(String(s[i + 1]))); i += 2; continue }
                lit(String(c)); i += 1; continue
            case "/":
                if case .dig? = o.parts.last { o.parts.append(.slash) } else { lit("/") }
                i += 1; continue
            case "@": o.parts.append(.at); i += 1; continue
            case "a":
                let rest = String(s[i...]).lowercased()
                if rest.hasPrefix("am/pm") { o.parts.append(.ampm(true)); o.date = true; i += 5; continue }
                if rest.hasPrefix("a/p") { o.parts.append(.ampm(false)); o.date = true; i += 3; continue }
                lit(String(c)); i += 1; continue
            case "g":
                if String(s[i...]).lowercased().hasPrefix("general") { o.parts.append(.general); i += 7; continue }
                lit(String(c)); i += 1; continue
            case "y", "m", "d", "h", "s": let n = run(l); o.parts.append(.date(l, n)); o.date = true; i += n; continue
            default: lit(String(c)); i += 1
            }
        }
        // «м» рядом с часами или секундами — это минуты
        let d = o.parts.indices.filter { switch o.parts[$0] { case .date, .lapse: return true; default: return false } }
        for (k, x) in d.enumerated() {
            guard case .date("m", let n) = o.parts[x], n <= 2 else { continue }
            var min = false
            if k > 0 { switch o.parts[d[k - 1]] { case .date("h", _), .lapse("h", _): min = true; default: break } }
            if k + 1 < d.count, case .date("s", _) = o.parts[d[k + 1]] { min = true }
            if min { o.parts[x] = .date("n", n) }
        }
        return o
    }

    func show(_ v: Value) -> Shown {
        switch v {
        case .empty: return Shown(text: "")
        case .bool(let b): return Shown(text: b ? (Loc.english ? "TRUE" : "ИСТИНА") : (Loc.english ? "FALSE" : "ЛОЖЬ"))
        case .err(let e): return Shown(text: e.local)
        case .text(let t):
            let k = list.count > 3 ? list[3] : list.last.flatMap { s in s.parts.contains { if case .at = $0 { return true }; return false } ? s : nil }
            guard let s = k else { return Shown(text: t.s) }
            var o = ""
            for p in s.parts { switch p { case .lit(let l): o += l; case .at: o += t.s; case .skip: o += " "; default: break } }
            return Shown(text: o, color: s.color)
        case .num(let x): return number(x)
        }
    }
    private func number(_ x: Double) -> Shown {
        var s = list[0], minus = x < 0, v = abs(x)
        if list.contains(where: { $0.test != nil }) {
            func ok(_ t: (op: String, v: Double)) -> Bool { switch t.op { case "=": return x == t.v; case "<>": return x != t.v; case "<": return x < t.v; case ">": return x > t.v; case "<=": return x <= t.v; default: return x >= t.v } }
            let i = list.prefix(3).firstIndex { $0.test.map(ok) ?? true } ?? list.count - 1
            s = list[i]
            if i > 0, s.test == nil, list.count > 2, i == 1 { minus = false } else if let t = s.test, t.op.hasPrefix("<"), t.v <= 0 { minus = false }
        } else {
            let n = min(list.count, 3)
            if x < 0, n > 1 { s = list[1]; minus = false } else if x == 0, n > 2 { s = list[2] }
            // Отрицательное, округлившееся до нуля, показывается нулём
        }
        if s.parts.isEmpty { return Shown(text: "") }
        if s.date { return Shown(text: x < 0 && !s.parts.contains { if case .lapse = $0 { return true }; return false } ? "########" : when(x, s), color: s.color) }
        for _ in 0..<s.pcts { v *= 100 }
        for _ in 0..<s.scale { v /= 1000 }
        var out = "", fill: (at: Int, ch: Character)? = nil
        if s.parts.contains(where: { if case .exp = $0 { return true }; return false }) { out = power(v, s) }
        else if s.parts.contains(where: { if case .slash = $0 { return true }; return false }) { out = fraction(v, s) }
        else {
            var ints = 0, fracs = 0, after = false
            for p in s.parts { switch p { case .dot: after = true; case .dig: if after { fracs += 1 } else { ints += 1 }; default: break } }
            let t = NumFmt.fixed(v, min(fracs, 30)), cut = t.split(separator: ".", omittingEmptySubsequences: false)
            var whole: [Character] = Array(String(cut.first ?? "0"))
            let parts: [Character] = cut.count > 1 ? Array(String(cut[1])) : []
            if whole == ["0"] { whole = [] }
            let frac = parts
            if minus, whole.isEmpty, frac.allSatisfy({ $0 == "0" }), ints + fracs > 0 { minus = false }
            var left = ints, di = whole.count, done = 0
            after = false
            func put(_ c: Character, _ pos: Int) { out.append(c); if s.group, pos > 0, pos % 3 == 0 { out += NumFmt.space } }          // pos — сколько цифр ещё справа
            func rest(_ n: Int) { while di > n { put(whole[whole.count - di], di - 1); di -= 1 } }
            for p in s.parts {
                switch p {
                case .lit(let l): out += l
                case .skip: out += " "
                case .fill(let c): fill = (at: out.count, ch: c)
                case .pct: out += "%"
                case .general: out += NumFmt.general(v)
                case .at: out += NumFmt.general(v)
                case .dot:
                    if ints == 0 { rest(0) }
                    after = true
                    let need = s.parts.contains { if case .dig("0") = $0 { return true }; return false }
                    if fracs > 0, need || !frac.allSatisfy({ $0 == "0" }) { out += NumFmt.point }
                case .dig(let k):
                    if after {
                        let c = done < frac.count ? frac[done] : "0"
                        let tail = done >= frac.count || frac[done...].allSatisfy { $0 == "0" }
                        done += 1
                        if tail, k != "0" { if k == "?" { out += "\u{2007}" } } else { out.append(c) }
                    } else {
                        if di >= left { rest(left - 1) } else if k == "0" { put("0", left - 1) } else if k == "?" { out += "\u{2007}" }
                        left -= 1
                    }
                default: break
                }
            }
        }
        return Shown(text: minus ? "-" + out : out, color: s.color, fill: fill.map { (at: $0.at + (minus ? 1 : 0), ch: $0.ch) })
    }
    /// Округление, как его видит человек: 1,005 → 1,01
    static func fixed(_ v: Double, _ d: Int) -> String {
        if v < 1e15, d < 16 {
            let k = pow(10, Double(d)), y = v * k
            if y < 1e15, let z = Double(String(format: "%.15g", y)) { return String(format: "%.\(d)f", z.rounded(.toNearestOrAwayFromZero) / k) }
        }
        return String(format: "%.\(d)f", v)
    }
    private func power(_ v: Double, _ s: Section) -> String {
        var ints = 0, fracs = 0, exps = 0, sign = "+", st = 0
        for p in s.parts { switch p { case .dot: st = 1; case .exp(let g): st = 2; sign = g; case .dig: if st == 0 { ints += 1 } else if st == 1 { fracs += 1 } else { exps += 1 }; default: break } }
        var e = v == 0 ? 0 : Int(floor(log10(v)))
        let k = max(1, ints)
        e = k > 1 ? Int(floor(Double(e) / Double(k))) * k : e
        var m = v / pow(10, Double(e))
        if let r = Double(NumFmt.fixed(m, fracs)), r >= pow(10, Double(k)) { m /= pow(10, Double(k)); e += k }
        let x = String(abs(e)), pad = String(repeating: "0", count: max(0, exps - x.count)) + x
        return NumFmt.fixed(m, fracs).replacingOccurrences(of: ".", with: NumFmt.point) + "E" + (e < 0 ? "-" : (sign == "+" ? "+" : "")) + pad
    }
    private func fraction(_ v: Double, _ s: Section) -> String {
        guard let q = s.parts.firstIndex(where: { if case .slash = $0 { return true }; return false }) else { return "" }
        var den = 0, digits = 0
        for p in s.parts[(q + 1)...] { if case .dig = p { digits += 1 } else if case .lit(let l) = p, let n = Int(l.trimmingCharacters(in: .whitespaces)) { den = n } }
        let whole = s.parts[..<q].contains { if case .lit(let l) = $0 { return l.contains(" ") }; return false }
        let w = whole ? v.rounded(.down) : 0, f = v - w, top = Int(pow(10, Double(max(1, min(digits, 4))))) - 1
        var best = (n: 0, d: 1, e: Double.infinity)
        for d in den > 0 ? den...den : 1...max(1, top) { let n = (f * Double(d)).rounded(), e = abs(f - n / Double(d)); if e < best.e - 1e-12 { best = (Int(n), d, e) } }
        if best.n == best.d, whole { return NumFmt.fixed(w + 1, 0) }
        if best.n == 0 { return whole ? NumFmt.fixed(w, 0) : "0" }
        return (whole && w > 0 ? NumFmt.fixed(w, 0) + " " : "") + String(best.n) + "/" + String(best.d)
    }
    private func when(_ x: Double, _ s: Section) -> String {
        let subs = s.parts.compactMap { p -> Int? in if case .sub(let n) = p { return n }; return nil }.first ?? 0
        let unit = pow(10, Double(subs)), all = (x * 86400 * unit).rounded() / unit, day = Int(floor(all / 86400)), t = all - Double(day) * 86400, sec = Int(t)
        let p = Days.parts(day), noon = s.parts.contains { if case .ampm = $0 { return true }; return false }, hasDay = s.parts.contains { if case .date("d", let n) = $0 { return n <= 2 }; return false }
        func two(_ v: Int, _ n: Int) -> String { n > 1 && v < 10 ? "0" + String(v) : String(v) }
        let w = ((day + Days.shift + 6) % 7 + 7) % 7
        var o = ""
        for q in s.parts {
            switch q {
            case .lit(let l): o += l
            case .skip: o += " "
            case .date("y", let n): o += n <= 2 ? two(p.y % 100, 2) : String(p.y)
            case .date("m", let n):
                let i = max(0, min(11, p.m - 1))
                o += n <= 2 ? two(p.m, n) : (n == 3 ? (Loc.english ? String(Days.en[i].prefix(3)) : Days.ruShort[i]) : (n == 5 ? String((Loc.english ? Days.en : Days.ru)[i].prefix(1)) : (Loc.english ? Days.en[i] : (hasDay ? Days.ruOf[i] : Days.ru[i]))))
            case .date("d", let n): o += n <= 2 ? two(p.d, n) : (n == 3 ? (Loc.english ? String(Days.enWeek[w].prefix(3)) : Days.ruWeekShort[w]) : (Loc.english ? Days.enWeek[w] : Days.ruWeek[w]))
            case .date("h", let n): let h = sec / 3600; o += two(noon ? (h % 12 == 0 ? 12 : h % 12) : h, n)
            case .date("n", let n): o += two(sec / 60 % 60, n)
            case .date("s", let n): o += two(sec % 60, n)
            case .lapse(let c, let n): let k = Int(all.rounded(.down)); o += two(c == "h" ? k / 3600 : (c == "m" ? k / 60 : k), n)
            case .ampm(let full): o += sec >= 43200 ? (full ? "PM" : "P") : (full ? "AM" : "A")
            case .sub(let n): o += NumFmt.point + String(String(format: "%.\(n)f", t - Double(sec)).suffix(n))
            case .dig, .dot, .general: break
            default: break
            }
        }
        return o
    }
    /// «Общий» формат: до 11 знаков в ячейке, до 15 — в формулах
    static func general(_ v: Double, _ width: Int = 15) -> String {
        if v == 0 { return "0" }
        let a = abs(v)
        var s: String
        if a >= 1e15 && width >= 15 && a < 1e21 { s = String(format: "%.0f", Double(String(format: "%.14e", v)) ?? v) } else {
            let digits = min(15, width - 1)
            if a >= pow(10, Double(min(width, 20))) || a < 1e-4 && (width < 15 || a < 1e-9) {
                s = String(format: "%.\(max(0, min(14, width - 6)))e", v)
                if let e = s.firstIndex(of: "e") {
                    var m = String(s[..<e])
                    if m.contains(".") { while m.hasSuffix("0") { m.removeLast() }; if m.hasSuffix(".") { m.removeLast() } }
                    s = m + "E" + s[s.index(after: e)...]
                }
            } else {
                let whole = max(1, Int(floor(log10(a))) + 1), d = max(0, min(a < 1 ? digits + 2 : digits, width >= 15 ? 15 : 10) - (a < 1 ? 0 : whole))
                s = String(format: "%.\(width >= 15 && a < 1 ? 15 - Int(floor(log10(a))) - 1 : d)f", v)
                if s.contains(".") { while s.hasSuffix("0") { s.removeLast() }; if s.hasSuffix(".") { s.removeLast() } }
                if s == "-0" { s = "0" }
            }
        }
        return Loc.english ? s : s.replacingOccurrences(of: ".", with: ",")
    }
}

/// Что значит набранное: число, дата, время, проценты, да/нет или просто текст
enum Typed {
    struct Got { let value: Value, code: String? }
    /// Число из текста для вычислений
    static func number(_ s: String) -> Double? {
        guard let f = s.utf8.first(where: { $0 != 32 }), (f >= 48 && f <= 57) || f == 45 || f == 43 || f == 46 || f == 44 || f == 40 || f >= 0xC2 && f <= 0xE2 && f != 0xD0 && f != 0xD1 else { return nil }
        return read(s)?.value.number
    }
    private static func plain(_ s: String) -> Double? {
        var t = "", dot = false, digits = 0
        for c in s {
            switch c {
            case "0"..."9": t.append(c); digits += 1
            case " ", "\u{A0}", "\u{202F}": if digits == 0 { return nil }
            case ",", ".":
                if Loc.english, c == "," { if digits == 0 { return nil }; continue }
                if dot { return nil }
                dot = true; t.append(".")
            case "-", "+", "−": guard t.isEmpty else { return nil }; if c != "+" { t.append("-") }
            default: return nil
            }
        }
        // «1 23» — не число: пробел отделяет только тройки
        if digits == 0 { return nil }
        let whole = s.split(whereSeparator: { $0 == "," || $0 == "." }).first.map(String.init) ?? ""
        let groups = whole.split(whereSeparator: { " \u{A0}\u{202F}".contains($0) })
        if groups.count > 1, groups.dropFirst().contains(where: { $0.count != 3 }) || groups[0].filter({ $0.isNumber }).count > 3 { return nil }
        return Double(t)
    }
    static func read(_ s0: String) -> Got? {
        let s = s0.trimmingCharacters(in: .whitespaces)
        guard let f = s.first else { return nil }
        let u = s.uppercased()
        if u == "TRUE" || u == "ИСТИНА" { return Got(value: .bool(true), code: nil) }
        if u == "FALSE" || u == "ЛОЖЬ" { return Got(value: .bool(false), code: nil) }
        if f == "#", let e = Err.of(s) { return Got(value: .err(e), code: nil) }
        guard s.count < 40, s.contains(where: { $0 >= "0" && $0 <= "9" }) else { return nil }
        if let v = plain(s) {
            let grouped = s.contains(where: { " \u{A0}\u{202F}".contains($0) }) || (Loc.english && s.contains(",")), frac = s.contains(Loc.english ? "." : ",")
            return Got(value: .num(v), code: grouped ? (frac ? "#,##0.00" : "#,##0") : nil)
        }
        if s.hasSuffix("%"), let v = plain(String(s.dropLast())) { let p = s.contains(",") || s.contains("."); return Got(value: .num(v / 100), code: p ? "0.00%" : "0%") }
        if f == "(", s.hasSuffix(")"), let v = plain(String(s.dropFirst().dropLast())), v > 0 { return Got(value: .num(-v), code: nil) }
        for (m, c) in [("₽", "₽"), ("руб.", "₽"), ("р.", "₽"), ("€", "€"), ("$", "$")] {
            if s.lowercased().hasSuffix(m), let v = plain(String(s.dropLast(m.count))) { return Got(value: .num(v), code: (v == v.rounded() ? "#,##0" : "#,##0.00") + "\\ \"" + c + "\"") }
            if s.hasPrefix(m), let v = plain(String(s.dropFirst(m.count))) { return Got(value: .num(v), code: "[$" + m + "]" + (v == v.rounded() ? "#,##0" : "#,##0.00")) }
        }
        let sci = u.replacingOccurrences(of: ",", with: ".")
        if sci.range(of: "^[+-]?[0-9.]+E[+-]?[0-9]+$", options: .regularExpression) != nil, let v = Double(sci) { return Got(value: .num(v), code: "0.00E+00") }
        return moment(s)
    }
    private static func moment(_ s: String) -> Got? {
        let l = s.split(whereSeparator: { $0 == " " || $0 == "\u{A0}" || $0 == "T" }).map(String.init)
        if l.count == 1 { if let t = clock(l[0]) { return Got(value: .num(t.v), code: t.code) }; return day(s).map { Got(value: .num(Double($0.v)), code: $0.code) } }
        if l.count == 2, let t = clock(l[1]), let d = day(l[0]) { return Got(value: .num(Double(d.v) + t.v), code: "dd.mm.yyyy h:mm") }
        return day(s).map { Got(value: .num(Double($0.v)), code: $0.code) }
    }
    private static func clock(_ s: String) -> (v: Double, code: String)? {
        let p = s.split(separator: ":", omittingEmptySubsequences: false)
        guard p.count == 2 || p.count == 3, let h = Int(p[0]), h >= 0, h < 10000, let m = Int(p[1]), m >= 0, m < 60, p[1].count <= 2 else { return nil }
        var sec = 0.0
        if p.count == 3 { guard let x = Double(p[2].replacingOccurrences(of: ",", with: ".")), x >= 0, x < 60 else { return nil }; sec = x }
        return (v: (Double(h * 3600 + m * 60) + sec) / 86400, code: h >= 24 ? "[h]:mm:ss" : (p.count == 3 ? "h:mm:ss" : "h:mm"))
    }
    private static func year(_ s: Substring) -> Int? { guard let y = Int(s), s.count == 2 || s.count == 4 else { return nil }; return s.count == 4 ? (y >= 1900 ? y : nil) : (y < 30 ? 2000 + y : 1900 + y) }
    private static func made(_ y: Int, _ m: Int, _ d: Int) -> Int? { m >= 1 && m <= 12 && d >= 1 && d <= Days.length(y, m) ? Days.serial(y, m, d) : nil }
    private static func day(_ s: String) -> (v: Int, code: String)? {
        let now = Calendar(identifier: .gregorian).component(.year, from: Date())
        if s.count == 10, s.dropFirst(4).first == "-" { let p = s.split(separator: "-"); if p.count == 3, let y = Int(p[0]), let m = Int(p[1]), let d = Int(p[2]) { return made(y, m, d).map { ($0, "yyyy-mm-dd") } } }
        for c in [Character("."), "/", "-"] where s.contains(c) {
            let p = s.split(separator: c, omittingEmptySubsequences: false)
            if p.count == 3, let a = Int(p[0]), let b = Int(p[1]), p[0].count <= 2, p[1].count <= 2, let y = year(p[2]) {
                let us = Loc.english && c == "/"
                return made(y, us ? a : b, us ? b : a).map { ($0, "dd.mm.yyyy") }
            }
            // «1.2» — это число одна целая две десятых, а «01.02» — первое февраля
            if p.count == 2, p[0].count <= 2, p[1].count == 2, c != ".", let a = Int(p[0]), let b = Int(p[1]) { let us = Loc.english && c == "/"; return made(now, us ? a : b, us ? b : a).map { ($0, "d-mmm") } }
        }
        let w = s.lowercased().split(whereSeparator: { " .-\u{A0}".contains($0) })
        guard w.count == 2 || w.count == 3 else { return nil }
        func month(_ t: Substring) -> Int? {
            guard t.count >= 3 else { return nil }
            for l in [Days.ruOf, Days.ru, Days.ruShort, Days.en] { if let i = l.firstIndex(where: { $0.lowercased().hasPrefix(t) || (t.count == 3 && $0.lowercased().hasPrefix(t)) }) { return i + 1 } }
            return nil
        }
        if let d = Int(w[0]), w[0].count <= 2, let m = month(w[1]) {
            if w.count == 2 { return made(now, m, d).map { ($0, "d-mmm") } }
            return year(w[2]).flatMap { made($0, m, d) }.map { ($0, "d-mmm-yy") }
        }
        if w.count == 2, let m = month(w[0]), w[1].count == 4, let y = year(w[1]) { return made(y, m, 1).map { ($0, "mmm-yy") } }
        return nil
    }
}
