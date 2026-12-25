// Условное форматирование: правила из файла, их расчёт по ячейкам и правка.
// Правила живут в разметке листа (shell) так, как их хранит Excel; здесь — разобранный вид, который пересобирается после каждой правки.
import AppKit

/// Что правило добавляет к виду ячейки
struct Dress {
    struct Bar { var from = 0.0, to = 0.0, axis = 0.0, color = RGBA.black, solid = false }        // доли ширины ячейки
    var fonts: [XNode] = [], fill: RGBA? = nil, edge: XNode? = nil, code: String? = nil
    var bar: Bar? = nil, icon: (set: String, i: Int)? = nil, hide = false
    func on(_ l: inout Look, _ s: Styles) {
        for f in fonts.reversed() { let size = l.size, name = l.font; l.readFont(f, s); l.size = size; l.font = name }
        if let e = edge { l.readBorder(e, s) }
        if let c = code { l.code = c }
    }
}

final class CondRule {
    let node: XNode, areas: [Area], home: Pos, type: String, priority: Int, stop: Bool, dxf: XNode?, code: String?, fill: RGBA?
    fileprivate let forms: [Formula]
    init?(_ n: XNode, _ sq: String, _ s: Styles) {
        node = n
        areas = sq.split(separator: " ").compactMap { Area(String($0)) }
        guard let a = areas.first else { return nil }
        home = areas.reduce(a.start) { Pos(min($0.r, $1.r0), min($0.c, $1.c0)) }
        type = n["type"] ?? ""; priority = n.int("priority") ?? 9999; stop = n.flag("stopIfTrue") == true
        let d = n.first("dxf") ?? n.int("dxfId").flatMap { s.dxf($0) }
        dxf = d
        code = d?.first("numFmt")?["formatCode"]
        let p = d?.at("fill/patternFill")
        // У дополнительных видов сплошная заливка записана в цвет фона, а не узора
        fill = s.color(p?.first("bgColor")) ?? (p?["patternType"] == "none" ? nil : s.color(p?.first("fgColor"))) ?? s.color(d?.at("fill/gradientFill")?.elements.last?.first("color"))
        let at = home
        forms = n.all("formula").isEmpty ? n.all("f").compactMap { try? Formula.read($0.innerText, at, loc: false) } : n.all("formula").compactMap { try? Formula.read($0.innerText, at, loc: false) }
    }
    func has(_ r: Int, _ c: Int) -> Bool { areas.contains { $0.has(r, c) } }
}

/// Все правила листа и посчитанный вид ячеек
final class CondSet {
    let rules: [CondRule]
    private unowned let s: Sheet, book: Book
    private let stamp: [Int], box: Area
    private var seen: [Int: Dress?] = [:]
    private struct Facts { var nums: [Double] = [], count: [String: Int] = [:], mean = 0.0, dev = 0.0 }
    private var facts: [ObjectIdentifier: Facts] = [:], limits: [ObjectIdentifier: [Double?]] = [:]

    /// Готовый набор листа; пересобирается, когда поменялись ячейки или правила
    static func of(_ s: Sheet, _ b: Book) -> CondSet? {
        let k = [s.d.rev, b.engine.stamp]
        if let c = s.cond, c.stamp == k { return c.rules.isEmpty ? nil : c }
        let c = CondSet(s, b, k)
        s.cond = c
        return c.rules.isEmpty ? nil : c
    }
    private init(_ x: Sheet, _ b: Book, _ k: [Int]) {
        s = x; book = b; stamp = k
        rules = CondSet.read(x.d.shell, b.styles)
        box = rules.flatMap { $0.areas }.reduce(rules.first?.areas.first ?? Area(Pos(0, 0))) { $0.union($1) }
    }
    static func read(_ shell: XNode, _ st: Styles) -> [CondRule] {
        var l: [CondRule] = [], known = Set<String>()
        for c in shell.all("conditionalFormatting") { for n in c.all("cfRule") {
            if let r = CondRule(n, c["sqref"] ?? "", st) { l.append(r) }
            n.walk { if $0.local == "id", !$0.innerText.isEmpty { known.insert($0.innerText) } }
        } }
        // Правила новых версий Excel: свои наборы значков, ссылки на другие листы
        for c in more(shell) {
            let q = c.first("sqref")?.innerText ?? ""
            for n in c.all("cfRule") where !known.contains(n["id"] ?? "") { if let r = CondRule(n, q, st) { l.append(r) } }
        }
        return l.sorted { $0.priority < $1.priority }
    }
    static func more(_ shell: XNode) -> [XNode] { (shell.first("extLst")?.elements ?? []).flatMap { $0.first("conditionalFormattings")?.elements ?? [] } }
    /// Дополнение к гистограмме: сплошная ли заливка, цвет отрицательных
    private static func extra(_ r: CondRule, _ shell: XNode) -> XNode? {
        var id = ""
        r.node.walk { if $0.local == "id", id.isEmpty { id = $0.innerText } }
        if id.isEmpty { return r.node.first("dataBar") }
        for c in more(shell) { for n in c.all("cfRule") where n["id"] == id { return n.first("dataBar") } }
        return nil
    }
    func touches(row r: Int) -> Bool { r >= box.r0 && r <= box.r1 }

    func dress(_ r: Int, _ c: Int) -> Dress? {
        guard box.has(r, c) else { return nil }
        let k = r << 14 | c
        if let d = seen[k] { return d }
        if seen.count > 200_000 { seen = [:] }
        let d = make(r, c)
        seen[k] = d
        return d
    }
    private func make(_ r: Int, _ c: Int) -> Dress? {
        var d = Dress(), hit = false
        let v = s.d.cell(r, c)?.v ?? .empty
        for q in rules where q.has(r, c) {
            switch q.type {
            case "colorScale":
                guard d.fill == nil, let x = v.number, let k = scale(q, x) else { continue }
                d.fill = k; hit = true
            case "dataBar":
                guard d.bar == nil, let x = v.number, let b = bar(q, x) else { continue }
                d.bar = b; hit = true
                if q.node.first("dataBar")?.flag("showValue") == false { d.hide = true }
            case "iconSet":
                guard d.icon == nil, let x = v.number, let i = icon(q, x) else { continue }
                d.icon = i.set == "NoIcons" ? nil : i; hit = true
                if q.node.first("iconSet")?.flag("showValue") == false { d.hide = true }
            default:
                guard fits(q, v, Pos(r, c)) else { continue }
                hit = true
                if let f = q.dxf?.first("font") { d.fonts.append(f) }
                if d.fill == nil { d.fill = q.fill }
                if d.edge == nil { d.edge = q.dxf?.first("border") }
                if d.code == nil { d.code = q.code }
                if q.stop { return d }
            }
        }
        return hit ? d : nil
    }

    // MARK: Условия

    private func value(_ f: Formula, _ p: Pos) -> Value {
        guard let n = f.node else { return .err(.name) }
        let x = Ctx(sheet: s, p: p, arr: true, deep: 0)
        do { return try book.engine.one(try book.engine.eval(n, x), x) } catch let e as Err { return .err(e) } catch { return .err(.value) }
    }
    private func yes(_ v: Value) -> Bool { if case .err = v { return false }; if case .text = v { return false }; return (try? Calc.bool(v)) ?? false }
    private func fits(_ q: CondRule, _ v: Value, _ p: Pos) -> Bool {
        switch q.type {
        case "cellIs":
            guard let f = q.forms.first else { return false }
            if case .err = v { return false }
            let a = value(f, p)
            func test(_ o: String, _ b: Value) -> Bool { yes(Calc.bin(o, v, b)) }
            switch q.node["operator"] ?? "equal" {
            case "lessThan": return test("<", a)
            case "lessThanOrEqual": return test("<=", a)
            case "greaterThan": return test(">", a)
            case "greaterThanOrEqual": return test(">=", a)
            case "notEqual": return test("<>", a)
            case "between", "notBetween":
                guard q.forms.count > 1 else { return false }
                let b = value(q.forms[1], p), up = yes(Calc.bin("<=", a, b)), low = up ? a : b, top = up ? b : a, on = test(">=", low) && test("<=", top)
                return q.node["operator"] == "between" ? on : !on
            default: return test("=", a)
            }
        case "top10":
            guard let x = v.number else { return false }
            let l = data(q).nums, down = q.node.flag("bottom") == true, k = q.node.int("rank") ?? 10
            guard !l.isEmpty else { return false }
            let n = min(l.count, max(1, q.node.flag("percent") == true ? l.count * k / 100 : k))
            return down ? x <= l[n - 1] : x >= l[l.count - n]
        case "aboveAverage":
            guard let x = v.number else { return false }
            let f = data(q), up = q.node.flag("aboveAverage") ?? true, m = f.mean + Double(q.node.int("stdDev") ?? 0) * f.dev * (up ? 1 : -1)
            if q.node.flag("equalAverage") == true, x == m { return true }
            return up ? x > m : x < m
        case "duplicateValues", "uniqueValues":
            guard let k = CondSet.key(v) else { return false }
            return (data(q).count[k] ?? 0) > 1 ? q.type == "duplicateValues" : q.type == "uniqueValues"
        default:
            // Текст, даты, пустые и своя формула: у каждого такого правила формула есть и в файле
            return q.forms.first.map { yes(value($0, p)) } ?? false
        }
    }
    private static func key(_ v: Value) -> String? {
        switch v {
        case .num(let x): return "n" + SheetWriter.num(x)
        case .text(let t): return t.s.isEmpty ? nil : "t" + t.s.lowercased()
        case .bool(let b): return b ? "b1" : "b0"
        default: return nil
        }
    }
    private func data(_ q: CondRule) -> Facts {
        let k = ObjectIdentifier(q)
        if let f = facts[k] { return f }
        var f = Facts()
        let twins = ["duplicateValues", "uniqueValues"].contains(q.type)
        for a in q.areas { s.d.each(a) { _, x in
            if case .num(let v) = x.v { f.nums.append(v) }
            if twins, let w = CondSet.key(x.v) { f.count[w, default: 0] += 1 }
        } }
        f.nums.sort()
        if !f.nums.isEmpty {
            let n = Double(f.nums.count)
            f.mean = f.nums.reduce(0, +) / n
            f.dev = (f.nums.reduce(0) { $0 + ($1 - f.mean) * ($1 - f.mean) } / n).squareRoot()
        }
        facts[k] = f
        return f
    }

    // MARK: Шкалы, гистограммы, значки

    /// Пороги правила в числах
    private func marks(_ q: CondRule, _ box: XNode?) -> [Double?] {
        let k = ObjectIdentifier(q)
        if let l = limits[k] { return l }
        let l = data(q).nums, lo = l.first ?? 0, hi = l.last ?? 0
        let out = (box?.all("cfvo") ?? []).map { c -> Double? in
            let t = c["type"] ?? "num", w = c["val"] ?? c.first("f")?.innerText ?? ""
            func num() -> Double? {
                if let x = Double(w) { return x }
                return (try? Formula.read(w, q.home, loc: false)).flatMap { value($0, q.home).number }
            }
            switch t {
            case "min": return lo
            case "max": return hi
            case "autoMin": return min(0, lo)
            case "autoMax": return max(0, hi)
            case "percent": return num().map { lo + (hi - lo) * $0 / 100 }
            case "percentile":
                guard let p = num(), !l.isEmpty else { return nil }
                let x = Double(l.count - 1) * min(1, max(0, p / 100)), i = Int(x)
                return i + 1 < l.count ? l[i] + (l[i + 1] - l[i]) * (x - Double(i)) : l[i]
            default: return num()
            }
        }
        limits[k] = out
        return out
    }
    private func scale(_ q: CondRule, _ x: Double) -> RGBA? {
        let b = q.node.first("colorScale"), m = marks(q, b).compactMap { $0 }, c = (b?.all("color") ?? []).map { book.styles.color($0) ?? .white }
        guard m.count == c.count, let f = m.first, let l = c.last else { return nil }
        if x <= f { return c[0] }
        for i in 1..<max(1, m.count) where x <= m[i] {
            let t = m[i] > m[i - 1] ? (x - m[i - 1]) / (m[i] - m[i - 1]) : 1, p = c[i - 1], z = c[i]
            return RGBA(r: p.r + (z.r - p.r) * t, g: p.g + (z.g - p.g) * t, b: p.b + (z.b - p.b) * t)
        }
        return l
    }
    private func bar(_ q: CondRule, _ x: Double) -> Dress.Bar? {
        let b = q.node.first("dataBar"), e = CondSet.extra(q, s.d.shell), m = marks(q, e?.all("cfvo").count == 2 ? e : b)
        guard m.count == 2, let lo = m[0], let hi = m[1] else { return nil }
        let color = book.styles.color(b?.first("color") ?? e?.first("fillColor")) ?? RGBA(hex: "638EC6")!
        var r = Dress.Bar(color: color, solid: e?.flag("gradient") == false)
        guard hi > lo else { r.to = x >= hi ? 0.9 : 0; return r }
        let v = min(hi, max(lo, x))
        if lo < 0, e != nil, e?["axisPosition"] != "none" {
            // Ноль внутри: отрицательные идут влево от оси
            let zero = min(1, -lo / (hi - lo)), at = (v - lo) / (hi - lo)
            r.axis = zero; r.from = min(zero, at); r.to = max(zero, at)
            if x < 0 { r.color = book.styles.color(e?.first("negativeFillColor")) ?? RGBA(hex: "FF0000")! }
            return r
        }
        let least = Double((e ?? b)?.int("minLength") ?? (e == nil ? 10 : 0)) / 100, most = Double((e ?? b)?.int("maxLength") ?? (e == nil ? 90 : 100)) / 100
        r.to = least + (most - least) * (v - lo) / (hi - lo)
        return r
    }
    private func icon(_ q: CondRule, _ x: Double) -> (set: String, i: Int)? {
        guard let b = q.node.first("iconSet") else { return nil }
        let m = marks(q, b), n = m.count, c = b.all("cfvo")
        guard n > 1 else { return nil }
        var i = 0
        for k in 1..<n { if let y = m[k], c[k].flag("gte") == false ? x > y : x >= y { i = k } }
        let own = b.all("cfIcon")
        if own.count == n { return (own[i]["iconSet"] ?? "3TrafficLights1", own[i].int("iconId") ?? 0) }
        return (b["iconSet"] ?? "3TrafficLights1", b.flag("reverse") == true ? n - 1 - i : i)
    }
}

// MARK: - Правка

extension Area {
    /// Что остаётся от области, если вырезать из неё другую
    func minus(_ b: Area) -> [Area] {
        guard let x = cut(b) else { return [self] }
        var l: [Area] = []
        if r0 < x.r0 { l.append(Area(r0, c0, x.r0 - 1, c1)) }
        if x.r1 < r1 { l.append(Area(x.r1 + 1, c0, r1, c1)) }
        if c0 < x.c0 { l.append(Area(x.r0, c0, x.r1, x.c0 - 1)) }
        if x.c1 < c1 { l.append(Area(x.r0, x.c1 + 1, x.r1, c1)) }
        return l
    }
}

extension Editor {
    /// Правило в виде, удобном для правки: где действует и сам cfRule
    struct CondItem: Identifiable { let id: Int; var areas: [Area], node: XNode }

    func condItems() -> [CondItem] {
        var l: [CondItem] = []
        for c in sheet.d.shell.all("conditionalFormatting") {
            let a = (c["sqref"] ?? "").split(separator: " ").compactMap { Area(String($0)) }
            for n in c.all("cfRule") { l.append(CondItem(id: l.count, areas: a, node: n)) }
        }
        return l.sorted { ($0.node.int("priority") ?? 9999) < ($1.node.int("priority") ?? 9999) }.enumerated().map { CondItem(id: $0.offset, areas: $0.element.areas, node: $0.element.node) }
    }
    /// Записывает правила заново: порядок в списке — порядок проверки
    func setConds(_ l: [CondItem], _ name: String) {
        let s = sheet
        edit(name) {
            let n = s.d.shell.copy()
            var ids = Set<String>()
            n.remove("conditionalFormatting")
            var groups: [(key: String, node: XNode)] = []
            for (i, x) in l.enumerated() where !x.areas.isEmpty {
                let r = x.node.copy(), k = x.areas.map { $0.text }.joined(separator: " ")
                r["priority"] = String(i + 1)
                r.walk { if $0.local == "id" { ids.insert($0.innerText) } }
                if let g = groups.first(where: { $0.key == k }) { g.node.kids.append(r) } else { groups.append((key: k, node: XNode("conditionalFormatting", [(k: "sqref", v: k)], [r]))) }
            }
            let after = ["dataValidations", "hyperlinks", "printOptions", "pageMargins", "pageSetup", "headerFooter", "rowBreaks", "colBreaks", "customProperties", "cellWatches", "ignoredErrors", "smartTags", "drawing", "legacyDrawing", "legacyDrawingHF", "picture", "oleObjects", "controls", "webPublishItems", "tableParts", "extLst"]
            for g in groups { n.insert(g.node, before: after) }
            // Дополнения к правилам, которых больше нет, тоже уходят: иначе Excel оставил бы их действовать
            for e in n.first("extLst")?.elements ?? [] {
                guard let b = e.first("conditionalFormattings") else { continue }
                for c in b.elements { c.kids.removeAll { $0.local == "cfRule" && $0["type"] == "dataBar" && !ids.contains($0["id"] ?? "") } }
                b.kids.removeAll { $0.first("cfRule") == nil }
            }
            if let e = n.first("extLst") {
                e.kids.removeAll { $0.first("conditionalFormattings")?.elements.isEmpty == true }
                if e.elements.isEmpty { n.remove("extLst") }
            }
            s.d.shell = n
            s.d.touch()
        }
    }
    /// Новое правило встаёт первым
    func addCond(_ node: XNode, _ name: String = "Условное форматирование") {
        let a = sel.map { sheet.d.grown($0) }
        setConds([CondItem(id: -1, areas: a, node: node)] + condItems(), name)
    }
    func clearConds(all: Bool) {
        var l = condItems()
        if all {
            l = []
            let s = sheet
            if !CondSet.more(s.d.shell).isEmpty {
                let n = s.d.shell.copy()
                n.first("extLst")?.kids.removeAll { $0.first("conditionalFormattings") != nil }
                if n.first("extLst")?.elements.isEmpty == true { n.remove("extLst") }
                s.d.shell = n
            }
        } else { for i in l.indices { for b in sel { l[i].areas = l[i].areas.flatMap { $0.minus(b) } } } }
        setConds(l.filter { !$0.areas.isEmpty }, "Удалить правила")
    }
    var hasConds: Bool { sheet.d.shell.first("conditionalFormatting") != nil || !CondSet.more(sheet.d.shell).isEmpty }
}

/// Готовые правила в том виде, в каком их пишет Excel
enum CondMake {
    static func rule(_ type: String, _ a: [(k: String, v: String)] = [], _ kids: [XNode] = []) -> XNode { XNode("cfRule", [(k: "type", v: type), (k: "priority", v: "1")] + a, kids) }
    static func formula(_ t: String) -> XNode { XNode("formula", [], [.textNode(t)]) }
    private static func quoted(_ t: String) -> String { "\"" + t.replacingOccurrences(of: "\"", with: "\"\"") + "\"" }

    static func text(_ how: String, _ t: String, _ p: Pos, _ dxf: Int) -> XNode {
        let c = p.text, q = quoted(t), id = [(k: "dxfId", v: String(dxf)), (k: "operator", v: how), (k: "text", v: t)]
        switch how {
        case "notContains": return rule("notContainsText", id, [formula("ISERROR(SEARCH(\(q),\(c)))")])
        case "beginsWith": return rule("beginsWith", id, [formula("LEFT(\(c),LEN(\(q)))=\(q)")])
        case "endsWith": return rule("endsWith", id, [formula("RIGHT(\(c),LEN(\(q)))=\(q)")])
        default: return rule("containsText", id, [formula("NOT(ISERROR(SEARCH(\(q),\(c))))")])
        }
    }
    static let periods: [(id: String, title: String)] = [("today", "Сегодня"), ("yesterday", "Вчера"), ("tomorrow", "Завтра"), ("last7Days", "За последние 7 дней"), ("lastWeek", "На прошлой неделе"), ("thisWeek", "На этой неделе"), ("nextWeek", "На следующей неделе"), ("lastMonth", "В прошлом месяце"), ("thisMonth", "В этом месяце"), ("nextMonth", "В следующем месяце")]
    static func date(_ k: String, _ p: Pos, _ dxf: Int) -> XNode {
        let c = p.text, d = "ROUNDDOWN(\(c),0)", t = "TODAY()", w = "WEEKDAY(TODAY())", f: String
        func month(_ n: String) -> String { "AND(MONTH(\(c))=MONTH(EDATE(\(t),\(n))),YEAR(\(c))=YEAR(EDATE(\(t),\(n))))" }
        switch k {
        case "yesterday": f = "FLOOR(\(c),1)=\(t)-1"
        case "tomorrow": f = "FLOOR(\(c),1)=\(t)+1"
        case "last7Days": f = "AND(\(t)-FLOOR(\(c),1)<=6,FLOOR(\(c),1)<=\(t))"
        case "thisWeek": f = "AND(\(t)-\(d)<=\(w)-1,\(d)-\(t)<=7-\(w))"
        case "lastWeek": f = "AND(\(t)-\(d)>=(\(w)),\(t)-\(d)<(\(w)+7))"
        case "nextWeek": f = "AND(\(d)-\(t)>(7-\(w)),\(d)-\(t)<(15-\(w)))"
        case "lastMonth": f = month("0-1")
        case "thisMonth": f = "AND(MONTH(\(c))=MONTH(\(t)),YEAR(\(c))=YEAR(\(t)))"
        case "nextMonth": f = month("0+1")
        default: f = "FLOOR(\(c),1)=\(t)"
        }
        return rule("timePeriod", [(k: "dxfId", v: String(dxf)), (k: "timePeriod", v: k)], [formula(f)])
    }
    static func scale(_ c: [String]) -> XNode {
        let v = c.count == 3 ? [XNode("cfvo", [(k: "type", v: "min")]), XNode("cfvo", [(k: "type", v: "percentile"), (k: "val", v: "50")]), XNode("cfvo", [(k: "type", v: "max")])] : [XNode("cfvo", [(k: "type", v: "min")]), XNode("cfvo", [(k: "type", v: "max")])]
        return rule("colorScale", [], [XNode("colorScale", [], v + c.map { XNode("color", [(k: "rgb", v: "FF" + $0)]) })])
    }
    static func bar(_ c: String) -> XNode { rule("dataBar", [], [XNode("dataBar", [], [XNode("cfvo", [(k: "type", v: "min")]), XNode("cfvo", [(k: "type", v: "max")]), XNode("color", [(k: "rgb", v: "FF" + c)])])]) }
    static func icons(_ s: String) -> XNode {
        let n = Int(String(s.first ?? "3")) ?? 3
        return rule("iconSet", [], [XNode("iconSet", [(k: "iconSet", v: s)], (0..<n).map { XNode("cfvo", [(k: "type", v: "percent"), (k: "val", v: String(($0 * 100 + n / 2) / n))]) })])
    }
    /// Готовые виды для «Выделить ячейки»: заливка и цвет букв
    static let looks: [(title: String, fill: String?, ink: String?, edge: String?)] = [("Красный на розовом", "FFC7CE", "9C0006", nil), ("Коричневый на жёлтом", "FFEB9C", "9C5700", nil), ("Зелёный на салатовом", "C6EFCE", "006100", nil), ("Розовая заливка", "FFC7CE", nil, nil), ("Красный текст", nil, "9C0006", nil), ("Красная рамка", nil, nil, "9C0006"), ("Синий на голубом", "BDD7EE", "1F4E79", nil)]
    static func dxf(fill: String?, ink: String?, edge: String?, bold: Bool) -> XNode {
        let n = XNode("dxf")
        if ink != nil || bold { n.kids.append(XNode("font", [], (bold ? [XNode("b"), XNode("i", [(k: "val", v: "0")])] : []) + (ink.map { [XNode("color", [(k: "rgb", v: "FF" + $0)])] } ?? []))) }
        if let f = fill { n.kids.append(XNode("fill", [], [XNode("patternFill", [], [XNode("bgColor", [(k: "rgb", v: "FF" + f)])])])) }
        if let e = edge { n.kids.append(XNode("border", [], ["left", "right", "top", "bottom"].map { XNode($0, [(k: "style", v: "thin")], [XNode("color", [(k: "rgb", v: "FF" + e)])]) })) }
        return n
    }
}

// MARK: - Значки

enum CondIcon {
    static let sets = ["3Arrows", "3ArrowsGray", "3Triangles", "4Arrows", "5Arrows", "3TrafficLights1", "3TrafficLights2", "3Signs", "4TrafficLights", "4RedToBlack", "3Symbols", "3Symbols2", "3Flags", "3Stars", "5Quarters", "4Rating", "5Rating", "5Boxes"]
    private static func c(_ h: String) -> NSColor { RGBA(hex: h)!.ns }
    private static let red = c("E4453A"), amber = c("F2B807"), green = c("3FA652"), gray = c("7F7F7F"), pale = c("D9D9D9")
    static func draw(_ set: String, _ i: Int, _ r: NSRect) {
        let n = Int(String(set.first ?? "3")) ?? 3, three = [red, amber, green], k = r.width
        func p(_ x: CGFloat, _ y: CGFloat) -> NSPoint { NSPoint(x: r.minX + x * k, y: r.minY + y * k) }
        func shape(_ l: [(CGFloat, CGFloat)], _ f: NSColor) { let b = NSBezierPath(); for (j, q) in l.enumerated() { if j == 0 { b.move(to: p(q.0, q.1)) } else { b.line(to: p(q.0, q.1)) } }; b.close(); f.setFill(); b.fill() }
        func ball(_ f: NSColor, _ inset: CGFloat = 0.06) { f.setFill(); NSBezierPath(ovalIn: r.insetBy(dx: k * inset, dy: k * inset)).fill() }
        func sign(_ i: Int, _ f: NSColor, _ w: CGFloat) {
            let b = NSBezierPath()
            b.lineWidth = k * w; b.lineCapStyle = .round; b.lineJoinStyle = .round
            if i == 0 { b.move(to: p(0.32, 0.32)); b.line(to: p(0.68, 0.68)); b.move(to: p(0.68, 0.32)); b.line(to: p(0.32, 0.68)) } else if i == 1 { b.move(to: p(0.5, 0.26)); b.line(to: p(0.5, 0.56)); b.move(to: p(0.5, 0.74)); b.line(to: p(0.5, 0.75)) } else { b.move(to: p(0.28, 0.52)); b.line(to: p(0.44, 0.68)); b.line(to: p(0.72, 0.34)) }
            f.setStroke(); b.stroke()
        }
        let col = n == 3 ? three[min(2, max(0, i))] : (i == 0 ? red : (i == n - 1 ? green : amber))
        switch set {
        case "3Arrows", "3ArrowsGray", "4Arrows", "4ArrowsGray", "5Arrows", "5ArrowsGray":
            let turn: [CGFloat] = n == 3 ? [90, 0, -90] : (n == 4 ? [90, 45, -45, -90] : [90, 45, 0, -45, -90]), g = NSGraphicsContext.current?.cgContext
            g?.saveGState()
            g?.translateBy(x: r.midX, y: r.midY); g?.rotate(by: turn[min(turn.count - 1, max(0, i))] * .pi / 180); g?.translateBy(x: -r.midX, y: -r.midY)
            shape([(0.05, 0.36), (0.50, 0.36), (0.50, 0.12), (0.95, 0.5), (0.50, 0.88), (0.50, 0.64), (0.05, 0.64)], set.hasSuffix("Gray") ? gray : col)
            g?.restoreGState()
        case "3Triangles": if i == 1 { shape([(0.08, 0.40), (0.92, 0.40), (0.92, 0.60), (0.08, 0.60)], amber) } else if i == 0 { shape([(0.08, 0.25), (0.92, 0.25), (0.5, 0.82)], red) } else { shape([(0.08, 0.75), (0.92, 0.75), (0.5, 0.18)], green) }
        case "3TrafficLights2": NSColor(white: 0.2, alpha: 1).setFill(); NSBezierPath(roundedRect: r.insetBy(dx: k * 0.02, dy: k * 0.02), xRadius: k * 0.18, yRadius: k * 0.18).fill(); ball(col, 0.16)
        case "4TrafficLights": ball(i == 0 ? NSColor(white: 0.15, alpha: 1) : three[min(2, i - 1)])
        case "4RedToBlack": ball([NSColor(white: 0.15, alpha: 1), gray, c("F4A6A0"), red][min(3, max(0, i))])
        case "3Signs": if i == 0 { shape([(0.5, 0.02), (0.98, 0.5), (0.5, 0.98), (0.02, 0.5)], red) } else if i == 1 { shape([(0.5, 0.08), (0.98, 0.92), (0.02, 0.92)], amber) } else { ball(green) }
        case "3Symbols": ball(col, 0.02); sign(i, .white, 0.13)
        case "3Symbols2": sign(i, col, 0.18)
        case "3Flags": NSColor(white: 0.35, alpha: 1).setFill(); NSRect(x: r.minX + k * 0.18, y: r.minY + k * 0.08, width: k * 0.08, height: k * 0.86).fill(); shape([(0.26, 0.10), (0.92, 0.34), (0.26, 0.58)], col)
        case "3Stars":
            let b = NSBezierPath()
            for j in 0..<10 { let a = CGFloat(j) * .pi / 5 - .pi / 2, d: CGFloat = j % 2 == 0 ? 0.48 : 0.20, q = p(0.5 + cos(a) * d, 0.54 + sin(a) * d); if j == 0 { b.move(to: q) } else { b.line(to: q) } }
            b.close(); pale.setFill(); b.fill()
            if i > 0 { NSGraphicsContext.saveGraphicsState(); (i == 2 ? r : NSRect(x: r.minX, y: r.minY, width: k / 2, height: k)).clip(); amber.setFill(); b.fill(); NSGraphicsContext.restoreGraphicsState() }
        case "5Quarters":
            ball(pale)
            if i > 0 { let q = r.insetBy(dx: k * 0.06, dy: k * 0.06), b = NSBezierPath(); b.move(to: NSPoint(x: q.midX, y: q.midY)); b.appendArc(withCenter: NSPoint(x: q.midX, y: q.midY), radius: q.width / 2, startAngle: -90, endAngle: -90 + CGFloat(i) * 90, clockwise: false); b.close(); NSColor(white: 0.25, alpha: 1).setFill(); b.fill() }
        case "4Rating", "5Rating":
            let m = 4, on = n == 4 ? i + 1 : i
            for j in 0..<m { (j < on ? c("3B6FB6") : pale).setFill(); let hh = k * CGFloat(j + 1) / CGFloat(m) * 0.86; NSRect(x: r.minX + k * (0.06 + 0.23 * CGFloat(j)), y: r.maxY - k * 0.06 - hh, width: k * 0.19, height: hh).fill() }
        case "5Boxes": for j in 0..<4 { (j < i ? c("3B6FB6") : pale).setFill(); NSRect(x: r.minX + k * (j % 2 == 0 ? 0.08 : 0.53), y: r.minY + k * (j < 2 ? 0.53 : 0.08), width: k * 0.39, height: k * 0.39).fill() }
        default: ball(col)
        }
    }
}
