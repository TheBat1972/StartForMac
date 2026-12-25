// Расчёты и сортировка в таблицах. Формула хранится полем Word: «=SUM(ABOVE)», «=B2*C2».
import AppKit
import SwiftUI

/// Число из ячейки и сколько в нём знаков после запятой
struct Figures {
    static func read(_ s0: String) -> (v: Double, digits: Int)? {
        var s = s0.trimmingCharacters(in: .whitespacesAndNewlines), minus = false
        if s.hasPrefix("("), s.hasSuffix(")") { minus = true; s = String(s.dropFirst().dropLast()) }
        for k in [" ", "\u{A0}", "\u{202F}", "\u{2009}", "'"] { s = s.replacingOccurrences(of: k, with: "") }
        for k in ["−", "–"] where s.hasPrefix(k) { s = "-" + s.dropFirst() }
        // Валюта и проценты вокруг числа не мешают
        while let c = s.first, !(c.isNumber || c == "-" || c == "+" || c == "." || c == ",") { guard "$€£¥₽".contains(c) else { return nil }; s.removeFirst() }
        for k in ["%", "₽", "$", "€", "£", "¥", "руб.", "руб", "р.", "р"] where s.hasSuffix(k) { s = String(s.dropLast(k.count)); break }
        if s.contains(","), s.contains(".") {
            // Последний из двух знаков отделяет дробь
            let comma = s.lastIndex(of: ",")! > s.lastIndex(of: ".")!
            s = s.replacingOccurrences(of: comma ? "." : ",", with: "")
        }
        s = s.replacingOccurrences(of: ",", with: ".")
        guard !s.isEmpty, s.allSatisfy({ $0.isASCII && ($0.isNumber || $0 == "." || $0 == "-" || $0 == "+") }), let v = Double(s) else { return nil }
        return (v: minus ? -v : v, digits: s.firstIndex(of: ".").map { s.distance(from: $0, to: s.endIndex) - 1 } ?? 0)
    }
    static func date(_ s0: String) -> Date? {
        let s = s0.trimmingCharacters(in: .whitespacesAndNewlines)
        guard s.count >= 6, s.count <= 24 else { return nil }
        let f = DateFormatter()
        for (k, l) in [("dd.MM.yyyy", "ru_RU"), ("dd.MM.yy", "ru_RU"), ("yyyy-MM-dd", "en_US"), ("d MMMM yyyy", "ru_RU"), ("d MMM yyyy", "ru_RU"), ("dd/MM/yyyy", "en_GB"), ("MMMM d, yyyy", "en_US")] {
            f.locale = Locale(identifier: l); f.dateFormat = k
            if let d = f.date(from: s) { return d }
        }
        return nil
    }
    /// digits −1 — сколько нужно, но не больше двух
    static func write(_ v: Double, _ digits: Int, _ groups: Bool) -> String {
        let f = NumberFormatter()
        f.locale = Locale(identifier: Loc.english ? "en_US" : "ru_RU")
        f.numberStyle = .decimal; f.usesGroupingSeparator = groups; f.roundingMode = .halfUp
        f.minimumFractionDigits = max(0, digits); f.maximumFractionDigits = digits < 0 ? 2 : digits
        if !Loc.english { f.groupingSeparator = "\u{A0}" }
        return f.string(from: NSNumber(value: v == 0 ? 0 : v)) ?? String(v)
    }
}

/// Считает одну формулу. Ячейки называются как в Word: столбец буквой, строка числом
private struct Reckoner {
    let cells: [[String]], y: Int, x: Int
    private var s: [Character] = [], i = 0
    private(set) var digits = 0, rough = false
    private var commaSplits = true                        // запятая разделяет части формулы, а не дробь
    private struct Wrong: Error {}

    init(_ c: [[String]], _ y: Int, _ x: Int) { cells = c; self.y = y; self.x = x }

    mutating func solve(_ code: String) -> Double? {
        s = Array(code.uppercased().filter { !$0.isWhitespace }); i = 0
        if s.first == "=" { i = 1 }
        // Без вызова функции запятая может быть только дробью: =B2*1,2
        let calls = s.indices.contains { $0 > 0 && s[$0] == "(" && s[$0 - 1].isLetter }
        commaSplits = !s.contains(";") && calls
        guard i < s.count, let v = try? sum(), i == s.count, v.isFinite else { return nil }
        return v
    }
    private mutating func eat(_ c: Character) -> Bool { if i < s.count, s[i] == c { i += 1; return true }; return false }
    private mutating func sum() throws -> Double {
        var v = try product()
        while true { if eat("+") { v += try product() } else if eat("-") { v -= try product() } else { return v } }
    }
    private mutating func product() throws -> Double {
        var v = try power()
        while true {
            if eat("*") { rough = true; v *= try power() } else if eat("/") { rough = true; let d = try power(); if d == 0 { throw Wrong() }; v /= d } else { return v }
        }
    }
    private mutating func power() throws -> Double {
        let v = try one()
        if eat("^") { rough = true; return pow(v, try power()) }
        return v
    }
    private mutating func one() throws -> Double {
        if eat("-") { return -(try one()) }
        if eat("+") { return try one() }
        if eat("(") { let v = try sum(); guard eat(")") else { throw Wrong() }; return v }
        guard i < s.count else { throw Wrong() }
        if s[i].isNumber || s[i] == "." {
            var t = ""
            while i < s.count, s[i].isNumber || s[i] == "." || (s[i] == "," && !commaSplits) { t.append(s[i] == "," ? "." : s[i]); i += 1 }
            guard let v = Double(t) else { throw Wrong() }
            if let p = t.firstIndex(of: ".") { digits = max(digits, t.distance(from: p, to: t.endIndex) - 1) }
            if eat("%") { rough = true; return v / 100 }
            return v
        }
        let name = word()
        if eat("(") { return try function(name) }
        let l = try area(name)
        return l.reduce(0, +)
    }
    private mutating func word() -> String { var t = ""; while i < s.count, s[i].isLetter || s[i].isNumber || s[i] == "$" { if s[i] != "$" { t.append(s[i]) }; i += 1 }; return t }
    private mutating func function(_ name: String) throws -> Double {
        var l: [Double] = [], parts: [Double] = []
        while !eat(")") {
            // Часть — либо место в таблице, либо выражение
            let from = i, w = word()
            let next = i < s.count ? s[i] : ")"
            if !w.isEmpty, w.first?.isLetter == true, [")", ";", ",", ":"].contains(next), let r = try? area(w) { l += r; parts.append(r.reduce(0, +)) } else { i = from; let v = try sum(); l.append(v); parts.append(v) }
            if eat(";") || (commaSplits && eat(",")) { continue }
            guard i < s.count, s[i] == ")" else { throw Wrong() }
        }
        switch name {
        case "SUM", "СУММ": return l.reduce(0, +)
        case "AVERAGE", "СРЗНАЧ": rough = true; guard !l.isEmpty else { throw Wrong() }; return l.reduce(0, +) / Double(l.count)
        case "COUNT", "СЧЁТ", "СЧЕТ": digits = 0; return Double(l.count)
        case "MIN", "МИН": guard let v = l.min() else { throw Wrong() }; return v
        case "MAX", "МАКС": guard let v = l.max() else { throw Wrong() }; return v
        case "PRODUCT", "ПРОИЗВЕД": rough = true; return l.reduce(1, *)
        case "ABS": guard let v = parts.first else { throw Wrong() }; return abs(v)
        case "INT", "ЦЕЛОЕ": guard let v = parts.first else { throw Wrong() }; digits = 0; rough = false; return v.rounded(.down)
        case "ROUND", "ОКРУГЛ":
            guard parts.count == 2, abs(parts[1]) < 12 else { throw Wrong() }
            let k = pow(10, parts[1]); digits = max(0, Int(parts[1])); rough = false
            return (parts[0] * k).rounded() / k
        default: throw Wrong()
        }
    }
    private mutating func take(_ a: Int, _ b: Int) -> Double? {
        guard cells.indices.contains(a), cells[a].indices.contains(b), a != y || b != x, let f = Figures.read(cells[a][b]) else { return nil }
        digits = max(digits, f.digits)
        return f.v
    }
    private func spot(_ t: String) -> (Int, Int)? {
        let a = t.prefix { $0.isLetter }, n = t.dropFirst(a.count)
        guard !a.isEmpty, a.count <= 2, a.allSatisfy({ $0 >= "A" && $0 <= "Z" }), let row = Int(n), row > 0 else { return nil }
        let col = a.unicodeScalars.reduce(0) { $0 * 26 + Int($1.value) - 64 }
        return (row - 1, col - 1)
    }
    private mutating func area(_ name: String) throws -> [Double] {
        switch name {
        case "ABOVE", "ВЫШЕ": return (0..<y).compactMap { take($0, x) }
        case "BELOW", "НИЖЕ": return y + 1 < cells.count ? (y + 1..<cells.count).compactMap { take($0, x) } : []
        case "LEFT", "СЛЕВА": return (0..<x).compactMap { take(y, $0) }
        case "RIGHT", "СПРАВА": return x + 1 < cells[y].count ? (x + 1..<cells[y].count).compactMap { take(y, $0) } : []
        default:
            guard let a = spot(name), cells.indices.contains(a.0) else { throw Wrong() }
            guard eat(":") else { return take(a.0, a.1).map { [$0] } ?? [] }
            guard let b = spot(word()) else { throw Wrong() }
            var out: [Double] = []
            for r in min(a.0, b.0)...max(a.0, b.0) { for c in min(a.1, b.1)...max(a.1, b.1) { if let v = take(r, c) { out.append(v) } } }
            return out
        }
    }
}

extension Editor {
    /// Текст ячеек по строкам: в каждой строке подряд, как их считает Word
    private func grid(_ t: DTable) -> [[String]] {
        var text: [ObjectIdentifier: String] = [:]
        let s = store.string as NSString
        store.enumerateAttribute(.dxPath, in: NSRange(location: 0, length: store.length)) { v, q, _ in
            if let c = (v as? BPath)?.cells.last(where: { $0.table === t }) { text[ObjectIdentifier(c), default: ""] += s.substring(with: q) }
        }
        return t.rows.map { r in r.cells.map { text[ObjectIdentifier($0)] ?? "" } }
    }
    private func spot(_ c: DCell) -> (Int, Int)? { c.row.cells.firstIndex { $0 === c }.map { (c.row.index, $0) } }
    /// Название ячейки: B3
    func cellName(_ c: DCell) -> String {
        guard let (y, x) = spot(c) else { return "" }
        let a = x < 26 ? String(UnicodeScalar(UInt8(65 + x))) : String(UnicodeScalar(UInt8(64 + x / 26))) + String(UnicodeScalar(UInt8(65 + x % 26)))
        return a + String(y + 1)
    }
    /// Ответ формулы для этой ячейки; nil — в формуле ошибка. Запись — как в поле: «=SUM(ABOVE) \# "0,00"»
    func reckon(_ code: String, _ c: DCell) -> String? {
        guard let (y, x) = spot(c) else { return nil }
        var body = code, look: String?
        if let r = code.range(of: "\\#") {
            body = String(code[..<r.lowerBound])
            look = String(code[r.upperBound...]).trimmingCharacters(in: CharacterSet(charactersIn: " \""))
            if let q = look?.firstIndex(of: "\"") { look = String(look![..<q]) }
        }
        if let r = body.range(of: "\\*") { body = String(body[..<r.lowerBound]) }
        var k = Reckoner(grid(c.table), y, x)
        guard let v = k.solve(body) else { return nil }
        guard let l = look, l.contains("0") else { return Figures.write(v, k.rough ? -1 : min(k.digits, 6), false) }
        // В образце последний знак препинания отделяет дробь, пробел или ещё один знак — тысячи
        var tail = 0
        if let p = l.lastIndex(where: { $0 == "," || $0 == "." }) {
            let after = l[l.index(after: p)...].prefix { $0 == "0" || $0 == "#" }
            if !(after.count == 3 && after.first == "#") { tail = after.filter { $0 == "0" }.count }
        }
        let groups = l.contains("#") && (l.contains(" ") || l.contains("\u{A0}") || l.contains("#,#") || l.contains("#.#"))
        return Figures.write(v, tail, groups) + (l.hasSuffix("%") ? "%" : "")
    }
    private func isMath(_ b: InBox) -> Bool { b.code.trimmingCharacters(in: .whitespaces).hasPrefix("=") }
    /// Формула, уже стоящая в ячейке
    func cellMath(_ c: DCell) -> (code: String, range: NSRange)? { fields(store).first { f in isMath(f.box) && store.path(f.range.location).cells.contains { $0 === c } }.map { (code: $0.box.code.trimmingCharacters(in: .whitespaces), range: $0.range) } }
    func putMath(_ code: String) {
        guard let c = cell, let v = reckon(code, c) else { NSSound.beep(); return }
        let u = undo
        u?.beginUndoGrouping(); defer { u?.endUndoGrouping(); u?.setActionName(T("Расчёт")) }
        if let old = cellMath(c) { pane?.setSelectedRange(old.range) }
        put(piece(v, [.dxIn: InPath([Editor.field(code, (typing[.dxRun] as? XBox)?.node)])]), "Расчёт")
        reckonAll()
    }
    /// Пересчитывает все формулы таблиц. Дважды: одна может опираться на другую, стоящую ниже
    func reckonAll() {
        let was = tracking, u = undo
        tracking = false
        u?.beginUndoGrouping(); defer { tracking = was; u?.endUndoGrouping(); u?.setActionName(T("Расчёт")) }
        for _ in 0..<2 {
            var k = 0
            while true {
                let l = fields(store).filter { isMath($0.box) }
                guard k < l.count else { break }
                if let c = store.path(l[k].range.location).cell { put(reckon(l[k].box.code, c) ?? T("!Ошибка в формуле"), in: l[k].range) }
                k += 1
            }
        }
    }
    var hasMath: Bool { fields(store).contains { isMath($0.box) } }
}

struct MathPanel: View {
    @ObservedObject var e: Editor
    let close: () -> Void
    @State private var code: String
    @State private var digits = -1
    @State private var groups = false
    init(e: Editor, close: @escaping () -> Void) {
        self.e = e; self.close = close
        let old = e.cell.flatMap { e.cellMath($0)?.code }, body = old.map { o in o.range(of: "\\#").map { String(o[..<$0.lowerBound]) } ?? o }?.trimmingCharacters(in: .whitespaces)
        // Сверху есть числа — складывается столбец, иначе строка
        let up = e.cell.flatMap { c in e.reckon("=COUNT(ABOVE)", c) } ?? "0"
        _code = State(initialValue: body ?? (up == "0" ? "=SUM(LEFT)" : "=SUM(ABOVE)"))
    }
    private var full: String {
        let b = code.trimmingCharacters(in: .whitespaces), k = b.hasPrefix("=") ? b : "=" + b
        if digits < 0, !groups { return k }
        let point = Loc.english ? "." : ",", split = Loc.english ? "," : " "
        return k + " \\# \"" + (groups ? "#\(split)##0" : "0") + (digits > 0 ? point + String(repeating: "0", count: digits) : "") + "\""
    }
    private func tile(_ t: String, _ icon: String, _ f: String) -> some View {
        Button { code = f } label: { HStack(spacing: 6) { Sym(icon).foregroundColor(Tint.teal).frame(width: 18); Text(T(t)).font(.system(size: 12)); Spacer(minLength: 0) }.padding(.horizontal, 7).frame(width: 150, height: 26) }.buttonStyle(RibbonButton(on: code == f, tint: Tint.teal))
    }
    var body: some View {
        let c = e.cell, v = c.flatMap { e.reckon(full, $0) }
        VStack(alignment: .leading, spacing: 9) {
            HStack { Text(T("Что посчитать")).font(.system(size: 11, weight: .semibold)).foregroundColor(.secondary); Spacer(); if let k = c { Text(Tf("Ячейка %@", e.cellName(k))).font(.system(size: 11)).foregroundColor(.secondary) } }
            HStack(alignment: .top, spacing: 4) {
                VStack(spacing: 1) { tile("Сумма чисел выше", "arrow.up", "=SUM(ABOVE)"); tile("Сумма чисел слева", "arrow.left", "=SUM(LEFT)"); tile("Среднее чисел выше", "divide", "=AVERAGE(ABOVE)") }
                VStack(spacing: 1) { tile("Наибольшее выше", "arrow.up.to.line", "=MAX(ABOVE)"); tile("Наименьшее выше", "arrow.down.to.line", "=MIN(ABOVE)"); tile("Сколько чисел выше", "number", "=COUNT(ABOVE)") }
            }
            Text(T("Или своя формула")).font(.system(size: 11, weight: .semibold)).foregroundColor(.secondary)
            TextField("=B2*C2", text: $code).textFieldStyle(.roundedBorder).font(.system(size: 13, design: .monospaced)).onSubmit { if v != nil { close(); e.putMath(full) } }
            Text(T("Столбцы — латинские буквы, строки — числа: =B2*C2, =SUM(B2:B5), =ROUND(D3/3; 2)")).font(.system(size: 10.5)).foregroundColor(.secondary).fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 8) {
                Text(T("Знаков после запятой")).font(.system(size: 11.5))
                Picker("", selection: $digits) { Text(T("Сами")).tag(-1); ForEach(0..<5, id: \.self) { Text(String($0)).tag($0) } }.labelsHidden().frame(width: 74)
                Toggle(T("Делить тысячи"), isOn: $groups).font(.system(size: 11.5))
            }
            HStack {
                if let r = v { Text(T("Ответ:")).font(.system(size: 12)).foregroundColor(.secondary); Text(r).font(.system(size: 15, weight: .semibold)).foregroundColor(Tint.green).lineLimit(1) } else { Label(T("В формуле ошибка"), systemImage: "exclamationmark.triangle").font(.system(size: 12)).foregroundColor(Tint.red) }
                Spacer()
                Button(T("Вставить")) { close(); e.putMath(full) }.disabled(v == nil).keyboardShortcut(.defaultAction)
            }
        }.padding(13).frame(width: 336)
    }
}

struct SortPanel: View {
    @ObservedObject var e: Editor
    let close: () -> Void
    @State private var col: Int
    @State private var kind = "auto"
    @State private var head: Bool
    init(e: Editor, close: @escaping () -> Void) {
        self.e = e; self.close = close
        let t = e.cell?.table
        _col = State(initialValue: e.cell?.col ?? 0)
        // Первая строка — шапка, если так отмечено или если в ней слова, а ниже числа
        _head = State(initialValue: t.map { e.looksHeaded($0) } ?? false)
    }
    private func run(_ up: Bool) { close(); e.sortTable(col, kind, up: up, head: head) }
    var body: some View {
        let names = e.sortNames(), part = Set(e.cells.map { $0.row.index }).count > 1
        VStack(alignment: .leading, spacing: 10) {
            HStack { Text(T("По столбцу")).font(.system(size: 12)).frame(width: 84, alignment: .leading); Picker("", selection: $col) { ForEach(names, id: \.col) { n in Text(n.title).tag(n.col) } }.labelsHidden().frame(width: 190) }
            HStack { Text(T("Как")).font(.system(size: 12)).frame(width: 84, alignment: .leading); Picker("", selection: $kind) { Text(T("Определить самой")).tag("auto"); Text(T("Текст")).tag("text"); Text(T("Числа")).tag("number"); Text(T("Даты")).tag("date") }.labelsHidden().frame(width: 190) }
            if part { Text(T("Сортируются только выбранные строки")).font(.system(size: 11)).foregroundColor(.secondary) } else { Toggle(T("Первая строка — шапка, она остаётся на месте"), isOn: $head).font(.system(size: 12)) }
            HStack(spacing: 8) {
                Button { run(true) } label: { Label(T("По возрастанию"), systemImage: "arrow.up") }
                Button { run(false) } label: { Label(T("По убыванию"), systemImage: "arrow.down") }
            }
        }.padding(13).frame(width: 312)
    }
}
