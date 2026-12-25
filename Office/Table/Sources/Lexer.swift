// Формула как цепочка знаков. Ссылки хранятся относительно своей ячейки, поэтому одинаковые формулы столбца — один и тот же объект,
// а копирование, протягивание и вставка строк не требуют разбирать текст заново.
import Foundation

struct Ref: Equatable {
    var r: Int, c: Int, ra: Bool, ca: Bool             // без $ — смещение от своей ячейки
    func at(_ p: Pos) -> Pos { Pos(ra ? r : p.r + r, ca ? c : p.c + c) }
    static func make(_ q: Pos, _ ra: Bool, _ ca: Bool, _ p: Pos) -> Ref { Ref(r: ra ? q.r : q.r - p.r, c: ca ? q.c : q.c - p.c, ra: ra, ca: ca) }
}

enum Tok {
    case ref(String?, Ref)
    case area(String?, Ref, Ref, Int)                  // 0 — ячейки, 1 — столбцы целиком, 2 — строки целиком
    case fn(String), name(String?, String), table(String)
    case num(Double, String), str(String), bool(Bool), err(Err)
    case op(String), open, close, sep, arr, arrEnd, row, space(String)
    case raw(String)                                   // непонятая формула: возвращается в файл дословно
}

struct Lexer {
    private let b: [UInt8], home: Pos, loc: Bool
    private var i = 0, out: [Tok] = [], deep = 0
    struct Bad: Error { let at: Int }

    /// loc — запись на языке программы: СУММ(A1;0,5)
    static func read(_ s: String, _ p: Pos, loc: Bool) throws -> [Tok] {
        var l = Lexer(s, p, loc)
        return try l.run()
    }
    private init(_ s: String, _ p: Pos, _ l: Bool) { b = Array(s.utf8); home = p; loc = l }

    private func byte(_ k: Int) -> UInt8 { k < b.count ? b[k] : 0 }
    private static func digit(_ c: UInt8) -> Bool { c >= 48 && c <= 57 }
    private static func letter(_ c: UInt8) -> Bool { (c >= 65 && c <= 90) || (c >= 97 && c <= 122) || c == 95 || c >= 128 || c == 92 }
    private static func word(_ c: UInt8) -> Bool { letter(c) || digit(c) || c == 46 || c == 63 }
    private func text(_ a: Int, _ z: Int) -> String { String(decoding: b[a..<z], as: UTF8.self) }

    private mutating func run() throws -> [Tok] {
        while i < b.count {
            let c = b[i]
            switch c {
            case 32, 10, 13, 9,
                 0xC2 where byte(i + 1) == 0xA0:
                let s = i
                while i < b.count { if [32, 10, 13, 9].contains(b[i]) { i += 1 } else if b[i] == 0xC2, byte(i + 1) == 0xA0 { i += 2 } else { break } }
                out.append(.space(text(s, i).replacingOccurrences(of: "\u{A0}", with: " ")))
            case 34: try quoted()
            case 39: try sheetQuoted()
            case 35: try error()
            case 40: out.append(.open); i += 1
            case 41: out.append(.close); i += 1
            case 123: out.append(.arr); deep += 1; i += 1
            case 125: out.append(.arrEnd); deep -= 1; i += 1
            case 91: try bracket("")
            case 59: out.append(deep > 0 && !loc ? .row : .sep); i += 1
            case 44: out.append(.sep); i += 1
            case 58 where deep > 0: out.append(.row); i += 1
            case 60:
                if byte(i + 1) == 62 { out.append(.op("<>")); i += 2 } else if byte(i + 1) == 61 { out.append(.op("<=")); i += 2 } else { out.append(.op("<")); i += 1 }
            case 62: if byte(i + 1) == 61 { out.append(.op(">=")); i += 2 } else { out.append(.op(">")); i += 1 }
            case 43, 45, 42, 47, 94, 38, 61, 37, 58: out.append(.op(text(i, i + 1))); i += 1
            case 64: i += 1                             // «@» новых версий: пересечение и так подразумевается
            case 46 where Lexer.digit(byte(i + 1)): number()
            default:
                if Lexer.digit(c) { if !rows(nil) { number() } } else if Lexer.letter(c) || c == 36 { try word(nil) } else { throw Bad(at: i) }
            }
        }
        return out
    }
    private mutating func quoted() throws {
        var s: [UInt8] = []
        i += 1
        while true {
            guard i < b.count else { throw Bad(at: i) }
            if b[i] == 34 { if byte(i + 1) == 34 { s.append(34); i += 2; continue }; i += 1; break }
            s.append(b[i]); i += 1
        }
        out.append(.str(String(decoding: s, as: UTF8.self)))
    }
    private mutating func error() throws {
        let rest = text(i, min(b.count, i + 24)).uppercased()
        for l in [Err.en, Err.ru] { for (k, e) in l.enumerated() where rest.hasPrefix(e) { i += e.utf8.count; out.append(.err(Err(rawValue: UInt8(k)) ?? .value)); return } }
        throw Bad(at: i)
    }
    private mutating func sheetQuoted() throws {
        var s: [UInt8] = []
        i += 1
        while true {
            guard i < b.count else { throw Bad(at: i) }
            if b[i] == 39 { if byte(i + 1) == 39 { s.append(39); i += 2; continue }; i += 1; break }
            s.append(b[i]); i += 1
        }
        guard byte(i) == 33 else { throw Bad(at: i) }
        i += 1
        try after(String(decoding: s, as: UTF8.self))
    }
    /// То, что стоит после имени листа и «!»
    private mutating func after(_ sheet: String) throws {
        if byte(i) == 35 { try error(); return }
        if Lexer.digit(byte(i)) || (byte(i) == 36 && Lexer.digit(byte(i + 1))) { if rows(sheet) { return }; throw Bad(at: i) }
        try word(sheet)
    }
    private mutating func number() {
        let s = i
        while Lexer.digit(byte(i)) { i += 1 }
        if byte(i) == 46 || (loc && byte(i) == 44 && Lexer.digit(byte(i + 1))) { i += 1; while Lexer.digit(byte(i)) { i += 1 } }
        if byte(i) == 69 || byte(i) == 101 {
            let k = byte(i + 1) == 43 || byte(i + 1) == 45 ? i + 2 : i + 1
            if Lexer.digit(byte(k)) { i = k; while Lexer.digit(byte(i)) { i += 1 } }
        }
        let t = text(s, i).replacingOccurrences(of: ",", with: ".")
        out.append(.num(Double(t) ?? 0, t))
    }
    /// Строки целиком: 3:5, $3:$5
    private mutating func rows(_ sheet: String?) -> Bool {
        var k = i
        func part() -> (n: Int, abs: Bool, end: Int)? {
            var j = k, n = 0
            let a = byte(j) == 36
            if a { j += 1 }
            let s = j
            while Lexer.digit(byte(j)), j - s < 8 { n = n * 10 + Int(b[j]) - 48; j += 1 }
            return j > s && n > 0 && n <= maxRow && !Lexer.word(byte(j)) ? (n - 1, a, j) : nil
        }
        guard deep == 0, let x = part(), byte(x.end) == 58 else { return false }
        k = x.end + 1
        guard let y = part() else { return false }
        i = y.end
        out.append(.area(sheet, Ref.make(Pos(x.n, 0), x.abs, true, home), Ref.make(Pos(y.n, maxCol - 1), y.abs, true, home), 2))
        return true
    }
    private struct Piece { var r: Int?, c: Int, ra: Bool, ca: Bool, end: Int }
    /// Адрес ячейки или одного столбца, начиная с места k
    private func address(_ k0: Int) -> Piece? {
        var k = k0
        let ca = byte(k) == 36
        if ca { k += 1 }
        var c = 0, n = 0
        while n < 4 { let u = byte(k); let v = u >= 97 && u <= 122 ? Int(u) - 96 : (u >= 65 && u <= 90 ? Int(u) - 64 : 0); if v == 0 { break }; c = c * 26 + v; k += 1; n += 1 }
        guard n > 0, n < 4, c <= maxCol else { return nil }
        let mark = k, ra = byte(k) == 36
        if ra { k += 1 }
        var r = 0, d = 0
        while Lexer.digit(byte(k)), d < 8 { r = r * 10 + Int(b[k]) - 48; k += 1; d += 1 }
        if d == 0 { return Lexer.word(byte(mark)) || ra || byte(mark) == 40 ? nil : Piece(r: nil, c: c - 1, ra: false, ca: ca, end: mark) }
        guard r > 0, r <= maxRow, !Lexer.word(byte(k)), byte(k) != 40, byte(k) != 33 else { return nil }
        return Piece(r: r - 1, c: c - 1, ra: ra, ca: ca, end: k)
    }
    private mutating func word(_ sheet: String?) throws {
        if let a = address(i) {
            if byte(a.end) == 58, deep == 0, let z = address(a.end + 1), (a.r == nil) == (z.r == nil) {
                i = z.end
                if let r0 = a.r, let r1 = z.r { out.append(.area(sheet, Ref.make(Pos(r0, a.c), a.ra, a.ca, home), Ref.make(Pos(r1, z.c), z.ra, z.ca, home), 0)) } else {
                    out.append(.area(sheet, Ref.make(Pos(0, a.c), true, a.ca, home), Ref.make(Pos(maxRow - 1, z.c), true, z.ca, home), 1))
                }
                return
            }
            if let r = a.r { i = a.end; out.append(.ref(sheet, Ref.make(Pos(r, a.c), a.ra, a.ca, home))); return }
        }
        let s = i
        if byte(i) == 36 { throw Bad(at: i) }
        while i < b.count, Lexer.word(b[i]) { i += 1 }
        let w = text(s, i)
        if byte(i) == 33 { guard sheet == nil else { throw Bad(at: i) }; i += 1; try after(w); return }
        if byte(i) == 58, sheet == nil {               // Лист1:Лист3!A1
            var k = i + 1
            while Lexer.word(byte(k)) { k += 1 }
            if k > i + 1, byte(k) == 33 { let n = text(s, k); i = k + 1; try after(n); return }
        }
        if byte(i) == 40 { out.append(.fn(Names.canon(w, loc))); return }
        if byte(i) == 91 { try bracket(w); return }
        let u = w.uppercased()
        if sheet == nil, u == "TRUE" || (loc && u == "ИСТИНА") { out.append(.bool(true)); return }
        if sheet == nil, u == "FALSE" || (loc && u == "ЛОЖЬ") { out.append(.bool(false)); return }
        guard !w.isEmpty else { throw Bad(at: i) }
        out.append(.name(sheet, w))
    }
    /// Таблица1[Столбец], [@Столбец] или [1]Лист!A1 — ссылка на другую книгу
    private mutating func bracket(_ w: String) throws {
        let s = i
        var d = 0
        while i < b.count {
            if b[i] == 39 { i += 2; continue }
            if b[i] == 91 { d += 1 } else if b[i] == 93 { d -= 1; if d == 0 { i += 1; break } }
            i += 1
        }
        guard d == 0 else { throw Bad(at: s) }
        if w.isEmpty {
            var k = i
            while Lexer.word(byte(k)) { k += 1 }
            if byte(k) == 33 { let n = text(s, k); i = k + 1; try after(n); return }
        }
        out.append(.table(w + text(s, i)))
    }
}

/// Как записывать формулу
enum Spell { case file, local, key }

extension Array where Element == Tok {
    func text(_ p: Pos, _ how: Spell) -> String {
        let loc = how == .local && !Loc.english
        var s = "", deep = 0
        func sheet(_ n: String?) -> String {
            guard let n = n else { return "" }
            let plain = !n.isEmpty && n.unicodeScalars.allSatisfy { CharacterSet.alphanumerics.contains($0) || $0 == "_" || $0 == "." || $0 == "[" || $0 == "]" || $0 == ":" } && !(n.unicodeScalars.first.map { CharacterSet.decimalDigits.contains($0) } ?? true) && A1.pos(n) == nil && A1.column(n) == nil
            return (plain ? n : "'" + n.replacingOccurrences(of: "'", with: "''") + "'") + "!"
        }
        func col(_ r: Ref) -> String {
            if how == .key { return (r.ca ? "C" : "c") + String(r.c) }
            let c = r.at(p).c
            return c < 0 || c >= maxCol ? "" : (r.ca ? "$" : "") + A1.col(c)
        }
        func row(_ r: Ref) -> String {
            if how == .key { return (r.ra ? "R" : "r") + String(r.r) }
            let v = r.at(p).r
            return v < 0 || v >= maxRow ? "" : (r.ra ? "$" : "") + String(v + 1)
        }
        for t in self {
            switch t {
            case .ref(let n, let r):
                let a = col(r), b = row(r)
                s += sheet(n) + (a.isEmpty || b.isEmpty ? (loc ? Err.ref.local : Err.ref.text) : a + b)
            case .area(let n, let x, let y, let k):
                let a = k == 2 ? row(x) : (k == 1 ? col(x) : col(x) + row(x)), b = k == 2 ? row(y) : (k == 1 ? col(y) : col(y) + row(y))
                s += sheet(n) + (a.isEmpty || b.isEmpty ? (loc ? Err.ref.local : Err.ref.text) : a + ":" + b)
            case .fn(let f): s += how == .file ? Names.file(f) : (loc ? Names.local(f) : f)
            case .name(let n, let w): s += sheet(n) + w
            case .table(let w): s += w
            case .num(_, let w): s += loc ? w.replacingOccurrences(of: ".", with: ",") : w
            case .str(let w): s += "\"" + w.replacingOccurrences(of: "\"", with: "\"\"") + "\""
            case .bool(let v): s += loc ? (v ? "ИСТИНА" : "ЛОЖЬ") : (v ? "TRUE" : "FALSE")
            case .err(let e): s += loc ? e.local : e.text
            case .op(let o): s += o
            case .open: s += "("
            case .close: s += ")"
            case .sep: s += loc ? ";" : ","
            case .arr: s += "{"; deep += 1
            case .arrEnd: s += "}"; deep -= 1
            case .row: s += loc ? ":" : ";"
            case .space(let w), .raw(let w): s += w
            }
        }
        return s
    }
}
