// Формулы: разбор и запись в том виде, в каком их хранит Word (OMML), короткая запись в духе LaTeX и рисование.
// Этот файл не знает о документе: его можно целиком положить и в другую программу.
import AppKit

/// Строка формулы: то, по чему ходит курсор
final class MRow {
    var items: [MItem] = []
    weak var owner: MItem?
    init(_ l: [MItem] = []) { items = l; for i in l { i.row = self } }
    func insert(_ l: [MItem], at i: Int) { for x in l { x.row = self }; items.insert(contentsOf: l, at: min(i, items.count)) }
    var isBare: Bool { items.isEmpty }
}
/// Знак или конструкция. Места внутри конструкции — тоже строки
final class MItem {
    enum Kind { case glyph, frac, script, root, nary, fence, fn, limit, accent, bar, matrix, raw }
    let kind: Kind
    var text = "", close = "", plain = false           // знак; закрывающая скобка; прямым шрифтом
    var sub = false, sup = false, upper = false, wide = false      // есть ли индекс, степень; сверху; пределы над и под знаком
    var cols = 1, equal = false                        // столбцы таблицы; система уравнений
    var node: XNode?
    var slots: [MRow] { didSet { for s in slots { s.owner = self } } }
    weak var row: MRow?
    init(_ k: Kind, _ t: String = "", _ s: [MRow] = []) { kind = k; text = t; slots = s; for x in s { x.owner = self } }
    static func sign(_ t: String, plain: Bool = false) -> MItem { let i = MItem(.glyph, t); i.plain = plain; return i }
    static func frac(_ a: MRow, _ b: MRow) -> MItem { MItem(.frac, "bar", [a, b]) }
    static func script(_ base: MRow, sub: MRow?, sup: MRow?) -> MItem {
        let i = MItem(.script, "", [base] + [sub, sup].compactMap { $0 })
        i.sub = sub != nil; i.sup = sup != nil
        return i
    }
    var subRow: MRow? { sub ? slots[kind == .nary ? 0 : 1] : nil }
    var supRow: MRow? { sup ? slots[(kind == .nary ? 0 : 1) + (sub ? 1 : 0)] : nil }
}

// MARK: - Запись Word

enum OMML {
    static let ns = "http://schemas.openxmlformats.org/officeDocument/2006/math"

    static func read(_ n: XNode) -> MRow {
        var out: [MItem] = []
        func val(_ pr: XNode?, _ k: String) -> String? { pr?.first(k).map { $0["m:val"] ?? $0.rAttr("val") ?? "" } }
        func on(_ pr: XNode?, _ k: String) -> Bool { guard let v = val(pr, k) else { return false }; return !["0", "off", "false"].contains(v) }
        func row(_ x: XNode?) -> MRow { x.map { read($0) } ?? MRow() }
        for x in n.elements {
            switch x.local {
            case "r":
                let p = x.first("rPr"), plain = on(p, "nor") || val(p, "sty") == "p" || val(p, "sty") == "b"
                for c in x.all("t").map({ $0.innerText }).joined() { out.append(.sign(String(c), plain: plain)) }
            case "f": let i = MItem.frac(row(x.first("num")), row(x.first("den"))); i.text = val(x.first("fPr"), "type") ?? "bar"; out.append(i)
            case "sSup": out.append(.script(row(x.first("e")), sub: nil, sup: row(x.first("sup"))))
            case "sSub": out.append(.script(row(x.first("e")), sub: row(x.first("sub")), sup: nil))
            case "sSubSup": out.append(.script(row(x.first("e")), sub: row(x.first("sub")), sup: row(x.first("sup"))))
            case "rad":
                let deg = row(x.first("deg")), i = MItem(.root)
                i.sup = !on(x.first("radPr"), "degHide") && !deg.isBare
                i.slots = i.sup ? [deg, row(x.first("e"))] : [row(x.first("e"))]
                out.append(i)
            case "nary":
                let p = x.first("naryPr"), i = MItem(.nary, val(p, "chr").flatMap { $0.isEmpty ? nil : $0 } ?? "∫")
                i.sub = !on(p, "subHide"); i.sup = !on(p, "supHide")
                i.wide = (val(p, "limLoc") ?? ("∫∬∭∮".contains(i.text) ? "subSup" : "undOvr")) == "undOvr"
                i.slots = (i.sub ? [row(x.first("sub"))] : []) + (i.sup ? [row(x.first("sup"))] : []) + [row(x.first("e"))]
                out.append(i)
            case "d":
                let p = x.first("dPr"), i = MItem(.fence, val(p, "begChr") ?? "(", x.all("e").map { row($0) })
                i.close = val(p, "endChr") ?? ")"
                out.append(i)
            case "func": out.append(MItem(.fn, "", [row(x.first("fName")), row(x.first("e"))]))
            case "limLow", "limUpp": let i = MItem(.limit, "", [row(x.first("e")), row(x.first("lim"))]); i.upper = x.local == "limUpp"; out.append(i)
            case "acc": out.append(MItem(.accent, val(x.first("accPr"), "chr") ?? "\u{302}", [row(x.first("e"))]))
            case "groupChr": let i = MItem(.accent, val(x.first("groupChrPr"), "chr") ?? "⏟", [row(x.first("e"))]); i.upper = val(x.first("groupChrPr"), "pos") == "top"; out.append(i)
            case "bar": let i = MItem(.bar, "", [row(x.first("e"))]); i.upper = val(x.first("barPr"), "pos") == "top"; out.append(i)
            case "m":
                let rows = x.all("mr").map { $0.all("e").map { row($0) } }, i = MItem(.matrix), c = rows.map { $0.count }.max() ?? 1
                i.cols = max(1, c); i.slots = rows.flatMap { $0 + (0..<(c - $0.count)).map { _ in MRow() } }
                out.append(i)
            case "eqArr": let i = MItem(.matrix, "", x.all("e").map { row($0) }); i.equal = true; out.append(i)
            case "box", "borderBox", "phant": out += row(x.first("e")).items
            case "oMath", "ins", "sdtContent", "e": out += read(x).items
            case "sdt": out += row(x.first("sdtContent")).items
            default: if !x.local.hasSuffix("Pr"), !x.innerText.isEmpty { let i = MItem(.raw, x.innerText); i.node = x; out.append(i) }
            }
        }
        return MRow(out)
    }

    private static func m(_ n: String, _ v: String? = nil, _ k: [XNode] = []) -> XNode { XNode("m:" + n, v.map { [(k: "m:val", v: $0)] } ?? [], k) }
    /// size — в половинах пункта, как хранит Word
    static func write(_ r: MRow, _ size: Int?) -> [XNode] {
        var out: [XNode] = [], word = "", plain = false
        func look() -> XNode {
            var k = [XNode("w:rFonts", [(k: "w:ascii", v: "Cambria Math"), (k: "w:hAnsi", v: "Cambria Math")])]
            if let s = size { for n in ["w:sz", "w:szCs"] { k.append(XNode(n, [(k: "w:val", v: String(s))])) } }
            return XNode("w:rPr", [], k)
        }
        func flush() {
            guard !word.isEmpty else { return }
            let t = XNode("m:t", word.contains(" ") ? [(k: "xml:space", v: "preserve")] : [], [.textNode(word)])
            var k = [look(), t]
            if plain { k.insert(m("rPr", nil, [m("sty", "p")]), at: 0) }
            out.append(m("r", nil, k))
            word = ""
        }
        func part(_ n: String, _ x: MRow?) -> XNode { m(n, nil, x.map { write($0, size) } ?? []) }
        for i in r.items {
            if i.kind == .glyph { if i.plain != plain { flush(); plain = i.plain }; word += i.text; continue }
            flush()
            let s = i.slots, ctrl = m("ctrlPr", nil, [look()])
            switch i.kind {
            case .glyph: break
            case .frac:
                let p = i.text == "bar" ? [ctrl] : [m("type", i.text), ctrl]
                out.append(m("f", nil, [m("fPr", nil, p), part("num", s[0]), part("den", s[1])]))
            case .script:
                let n = i.sub && i.sup ? "sSubSup" : (i.sub ? "sSub" : "sSup")
                var k = [m(n + "Pr", nil, [ctrl]), part("e", s[0])]
                if i.sub { k.append(part("sub", i.subRow)) }
                if i.sup { k.append(part("sup", i.supRow)) }
                out.append(m(n, nil, k))
            case .root:
                let p = i.sup ? [ctrl] : [m("degHide", "1"), ctrl]
                out.append(m("rad", nil, [m("radPr", nil, p), part("deg", i.sup ? s[0] : nil), part("e", s.last)]))
            case .nary:
                var p = [m("chr", i.text), m("limLoc", i.wide ? "undOvr" : "subSup")]
                if !i.sub { p.append(m("subHide", "1")) }
                if !i.sup { p.append(m("supHide", "1")) }
                p.append(ctrl)
                out.append(m("nary", nil, [m("naryPr", nil, p), part("sub", i.subRow), part("sup", i.supRow), part("e", s.last)]))
            case .fence:
                var k = [m("dPr", nil, [m("begChr", i.text), m("endChr", i.close), ctrl])]
                for x in s { k.append(part("e", x)) }
                out.append(m("d", nil, k))
            case .fn: out.append(m("func", nil, [m("funcPr", nil, [ctrl]), part("fName", s[0]), part("e", s[1])]))
            case .limit: let n = i.upper ? "limUpp" : "limLow"; out.append(m(n, nil, [m(n + "Pr", nil, [ctrl]), part("e", s[0]), part("lim", s[1])]))
            case .accent:
                if "⏞⏟".contains(i.text) { out.append(m("groupChr", nil, [m("groupChrPr", nil, [m("chr", i.text), m("pos", i.upper ? "top" : "bot"), m("vertJc", i.upper ? "bot" : "top"), ctrl]), part("e", s[0])])) }
                else { out.append(m("acc", nil, [m("accPr", nil, [m("chr", i.text), ctrl]), part("e", s[0])])) }
            case .bar: out.append(m("bar", nil, [m("barPr", nil, [m("pos", i.upper ? "top" : "bot"), ctrl]), part("e", s[0])]))
            case .matrix:
                if i.equal {
                    var k = [m("eqArrPr", nil, [ctrl])]
                    for x in s { k.append(part("e", x)) }
                    out.append(m("eqArr", nil, k)); break
                }
                let mc = m("mcs", nil, [m("mc", nil, [m("mcPr", nil, [m("count", String(i.cols)), m("mcJc", "center")])])])
                var k = [m("mPr", nil, [mc, ctrl])]
                for a in stride(from: 0, to: s.count, by: i.cols) {
                    let line: [XNode] = s[a..<min(s.count, a + i.cols)].map { part("e", $0) }
                    k.append(m("mr", nil, line))
                }
                out.append(m("m", nil, k))
            case .raw: if let n = i.node { out.append(n) }
            }
        }
        flush()
        return out
    }
    /// Готовая запись. alone — отдельной строкой по середине
    static func node(_ r: MRow, _ size: Int?, alone: Bool) -> XNode {
        let f = XNode("m:oMath", alone ? [] : [(k: "xmlns:m", v: ns)], write(r, size))
        return alone ? XNode("m:oMathPara", [(k: "xmlns:m", v: ns)], [f]) : f
    }
}

// MARK: - Короткая запись

/// «\\frac{a}{b}», «x^2», «\\sum_{i=1}^{n}{x_i}». Так заданы заготовки, так же можно вставить формулу из LaTeX
struct MText {
    static let names: [String: String] = {
        var r: [String: String] = [:]
        let l = "alpha α beta β gamma γ delta δ epsilon ε varepsilon ε zeta ζ eta η theta θ vartheta ϑ iota ι kappa κ lambda λ mu μ nu ν xi ξ pi π rho ρ sigma σ varsigma ς tau τ upsilon υ phi φ varphi ϕ chi χ psi ψ omega ω Gamma Γ Delta Δ Theta Θ Lambda Λ Xi Ξ Pi Π Sigma Σ Phi Φ Psi Ψ Omega Ω cdot · times × div ÷ pm ± mp ∓ ast ∗ circ ∘ bullet • le ≤ leq ≤ ge ≥ geq ≥ ne ≠ neq ≠ approx ≈ equiv ≡ sim ∼ cong ≅ propto ∝ ll ≪ gg ≫ infty ∞ partial ∂ nabla ∇ forall ∀ exists ∃ nexists ∄ in ∈ notin ∉ ni ∋ subset ⊂ supset ⊃ subseteq ⊆ supseteq ⊇ cup ∪ cap ∩ emptyset ∅ varnothing ∅ setminus ∖ to → rightarrow → leftarrow ← uparrow ↑ downarrow ↓ leftrightarrow ↔ Rightarrow ⇒ Leftarrow ⇐ Leftrightarrow ⇔ iff ⇔ implies ⇒ mapsto ↦ land ∧ wedge ∧ lor ∨ vee ∨ neg ¬ oplus ⊕ otimes ⊗ perp ⊥ parallel ∥ angle ∠ triangle △ degree ° prime ′ ldots … cdots ⋯ vdots ⋮ ddots ⋱ hbar ℏ ell ℓ Re ℜ Im ℑ aleph ℵ therefore ∴ because ∵ langle ⟨ rangle ⟩ lfloor ⌊ rfloor ⌋ lceil ⌈ rceil ⌉ mid ∣ quad  colon :"
        let p = l.components(separatedBy: " ")
        var i = 0
        while i + 1 < p.count { if !p[i].isEmpty { r[p[i]] = p[i + 1].isEmpty ? " " : p[i + 1] }; i += 2 }
        for k in ["R": "ℝ", "N": "ℕ", "Z": "ℤ", "Q": "ℚ", "C": "ℂ"] { r["set" + k.key] = k.value }
        return r
    }()
    static let functions: Set<String> = ["sin", "cos", "tan", "tg", "ctg", "cot", "sec", "csc", "arcsin", "arccos", "arctan", "arctg", "arcctg", "sinh", "cosh", "tanh", "sh", "ch", "th", "ln", "lg", "log", "exp", "det", "dim", "ker", "deg", "gcd", "arg", "sgn", "min", "max", "sup", "inf", "lim", "rot", "div_", "grad"]
    static let big: [String: (String, Bool)] = ["sum": ("∑", true), "prod": ("∏", true), "coprod": ("∐", true), "int": ("∫", false), "iint": ("∬", false), "iiint": ("∭", false), "oint": ("∮", false), "bigcup": ("⋃", true), "bigcap": ("⋂", true)]
    static let marks: [String: String] = ["hat": "\u{302}", "tilde": "\u{303}", "vec": "\u{20D7}", "dot": "\u{307}", "ddot": "\u{308}"]

    private let c: [Character]
    private var i = 0
    static func parse(_ s: String) -> MRow { var p = MText(c: Array(s)); return MRow(p.row([])) }
    private init(c: [Character]) { self.c = c }

    private var here: Character? { i < c.count ? c[i] : nil }
    private func ahead(_ s: String) -> Bool { let a = Array(s); return i + a.count <= c.count && Array(c[i..<(i + a.count)]) == a }
    /// Команда целиком: «\\right», но не «\\rightarrow»
    private func word(_ s: String) -> Bool { ahead(s) && !(i + s.count < c.count && c[i + s.count].isLetter && c[i + s.count].isASCII) }
    private mutating func skip() { while here == " " || here == "\n" { i += 1 } }
    /// До одного из знаков stop или до «\\\\» и «&» внутри таблицы
    private mutating func row(_ stop: Set<Character>, table: Bool = false, term: Bool = false) -> [MItem] {
        var out: [MItem] = []
        while let x = here {
            if stop.contains(x) || x == "}" { break }
            if table, x == "&" || ahead("\\\\") { break }
            if word("\\right") || word("\\end") { break }
            if term, !out.isEmpty, "+-=<>,;".contains(x) || ["\\le", "\\ge", "\\ne", "\\approx", "\\to", "\\pm"].contains(where: { word($0) }) { break }
            i += 1
            switch x {
            case " ", "\n", "#", "$": continue
            case "{": out += row([]); if here == "}" { i += 1 }
            case "^", "_":
                let a = MRow(arg())
                guard let l = out.popLast() else { out.append(.script(MRow(), sub: x == "_" ? a : nil, sup: x == "^" ? a : nil)); break }
                if l.kind == .script, x == "_" ? !l.sub : !l.sup { out.append(.script(l.slots[0], sub: x == "_" ? a : l.subRow, sup: x == "^" ? a : l.supRow)) } else { out.append(.script(MRow([l]), sub: x == "_" ? a : nil, sup: x == "^" ? a : nil)) }
            case "\\": out += command()
            case "(", "[":
                let e: Character = x == "(" ? ")" : "]", s = row([e])
                if here == e { i += 1 }
                let f = MItem(.fence, String(x), [MRow(s)]); f.close = String(e); out.append(f)
            case "-": out.append(.sign("−"))
            case "*": out.append(.sign("·"))
            case "'": out.append(.sign("′"))
            default: out.append(.sign(String(x)))
            }
        }
        return out
    }
    private mutating func arg() -> [MItem] {
        skip()
        guard let x = here else { return [] }
        i += 1
        if x == "{" { let r = row([]); if here == "}" { i += 1 }; return r }
        if x == "\\" { return command() }
        return x == "#" ? [] : [.sign(x == "-" ? "−" : String(x))]
    }
    /// То, к чему относится сумма или предел: группа в скобках или всё до ближайшего «+» и «=»
    private mutating func body() -> MRow { skip(); return MRow(here == "{" ? arg() : row([], table: true, term: true)) }
    private mutating func command() -> [MItem] {
        guard let f = here else { return [] }
        if !f.isLetter { i += 1; return ",;:! ".contains(f) ? [] : [.sign(String(f))] }
        var n = ""
        while let x = here, x.isLetter, x.isASCII { n.append(x); i += 1 }
        if n.isEmpty { i += 1; return [.sign(String(f))] }
        switch n {
        case "frac", "dfrac", "tfrac": let a = MRow(arg()), b = MRow(arg()); return [.frac(a, b)]
        case "binom": let a = MRow(arg()), b = MRow(arg()), x = MItem.frac(a, b); x.text = "noBar"; let d = MItem(.fence, "(", [MRow([x])]); d.close = ")"; return [d]
        case "sqrt":
            var deg: [MItem]?
            if here == "[" { i += 1; deg = row(["]"]); if here == "]" { i += 1 } }
            let r = MItem(.root), b = MRow(arg())
            r.sup = deg != nil; r.slots = (deg.map { [MRow($0)] } ?? []) + [b]
            return [r]
        case "left":
            skip(); var a = "."; if let x = here { a = x == "\\" ? "" : String(x); i += 1; if x == "\\" { a = delimiter() } }
            let s = row([])
            var b = "."
            if word("\\right") { i += 6; skip(); if let x = here { i += 1; b = x == "\\" ? delimiter() : String(x) } }
            let d = MItem(.fence, a == "." ? "" : a, [MRow(s)]); d.close = b == "." ? "" : b
            return [d]
        case "overline", "bar": let x = MItem(.bar, "", [MRow(arg())]); x.upper = true; return [x]
        case "underline": return [MItem(.bar, "", [MRow(arg())])]
        case "overbrace", "underbrace": let x = MItem(.accent, n == "overbrace" ? "⏞" : "⏟", [MRow(arg())]); x.upper = n == "overbrace"; return [x]
        case "text", "mathrm", "operatorname":
            skip(); var t = ""
            if here == "{" { i += 1; while let x = here, x != "}" { t.append(x); i += 1 }; i += 1 }
            return t.map { .sign(String($0), plain: true) }
        case "matrix", "cases", "pmatrix", "vmatrix", "bmatrix": return grid(n)
        case "begin":
            var t = ""
            if here == "{" { i += 1; while let x = here, x != "}" { t.append(x); i += 1 }; i += 1 }
            let g = grid(t, open: false)
            if word("\\end") { i += 4; while let x = here, x != "}" { _ = x; i += 1 }; i += 1 }
            return g
        default: break
        }
        if let b = MText.big[n] {
            let x = MItem(.nary, b.0)
            var lo: MRow?, hi: MRow?
            skip()
            while let k = here, k == "^" || k == "_" { i += 1; let a = MRow(arg()); if k == "_" { lo = a } else { hi = a }; skip() }
            x.wide = b.1; x.sub = lo != nil; x.sup = hi != nil
            x.slots = [lo, hi].compactMap { $0 } + [body()]
            return [x]
        }
        if let k = MText.marks[n] { return [MItem(.accent, k, [MRow(arg())])] }
        if MText.functions.contains(n) {
            var name = MRow(n.map { .sign(String($0), plain: true) })
            skip()
            if here == "_" {
                i += 1
                let a = MRow(arg())
                name = MRow([["lim", "min", "max", "sup", "inf"].contains(n) ? MItem(.limit, "", [name, a]) : .script(name, sub: a, sup: nil)])
                skip()
            }
            if here == "^" { i += 1; name = MRow([.script(name, sub: nil, sup: MRow(arg()))]); skip() }
            return [MItem(.fn, "", [name, body()])]
        }
        if let s = MText.names[n] { return [.sign(s)] }
        return n.map { .sign(String($0)) }
    }
    private mutating func delimiter() -> String {
        if let x = here, !x.isLetter { i += 1; return x == "|" ? "‖" : String(x) }
        var n = ""
        while let x = here, x.isLetter { n.append(x); i += 1 }
        return MText.names[n] ?? "|"
    }
    private mutating func grid(_ n: String, open: Bool = true) -> [MItem] {
        if open { skip(); if here == "{" { i += 1 } }
        var rows: [[MRow]] = [[]]
        while here != nil {
            rows[rows.count - 1].append(MRow(row([], table: true)))
            if here == "&" { i += 1 } else if ahead("\\\\") { i += 2; rows.append([]) } else { break }
        }
        if open, here == "}" { i += 1 }
        let w = rows.map { $0.count }.max() ?? 1, x = MItem(.matrix)
        x.cols = max(1, w); x.slots = rows.flatMap { r in r + (0..<(w - r.count)).map { _ in MRow() } }
        x.equal = n == "cases" && w == 1
        guard let d = ["cases": ("{", ""), "pmatrix": ("(", ")"), "vmatrix": ("|", "|"), "bmatrix": ("[", "]")][n] else { return [x] }
        let f = MItem(.fence, d.0, [MRow([x])]); f.close = d.1
        return [f]
    }
}

extension MText {
    private static let back: [String: String] = Dictionary(names.filter { !$0.value.trimmingCharacters(in: .whitespaces).isEmpty && !$0.key.hasPrefix("set") }.map { ($0.value, $0.key) }, uniquingKeysWith: { a, b in a.count == b.count ? min(a, b) : (a.count < b.count ? a : b) })
    private static let bigBack: [String: String] = Dictionary(big.map { ($0.value.0, $0.key) }, uniquingKeysWith: { a, _ in a })
    private static let markBack: [String: String] = Dictionary(marks.map { ($0.value, $0.key) }, uniquingKeysWith: { a, _ in a })

    /// Формула записью LaTeX: так она копируется в другие программы
    static func latex(_ r: MRow) -> String {
        var out = "", word = ""
        func flush() { if !word.isEmpty { out += functions.contains(word) ? "\\\(word) " : "\\text{\(word)}"; word = "" } }
        func g(_ x: MRow?) -> String { "{" + (x.map { latex($0) } ?? "") + "}" }
        func edge(_ t: String) -> String { t.isEmpty ? "." : ("{}".contains(t) ? "\\" + t : (back[t].map { "\\" + $0 + " " } ?? t)) }
        for i in r.items {
            if i.kind == .glyph {
                if i.plain { word += i.text; continue }
                flush()
                if i.text == "−" { out += "-" } else if let n = back[i.text], i.text != ":" { out += "\\\(n) " } else { out += "{}%$#&_".contains(i.text) ? "\\" + i.text : i.text }
                continue
            }
            flush()
            let s = i.slots
            switch i.kind {
            case .glyph: break
            case .frac: out += (i.text == "noBar" ? "\\binom" : "\\frac") + g(s[0]) + g(s[1])
            case .script:
                out += s[0].items.count == 1 ? latex(s[0]) : g(s[0])
                if i.sub { out += "_" + g(i.subRow) }
                if i.sup { out += "^" + g(i.supRow) }
            case .root: out += "\\sqrt" + (i.sup ? "[" + latex(s[0]) + "]" : "") + g(s.last)
            case .nary:
                out += "\\" + (bigBack[i.text] ?? "int")
                if i.sub { out += "_" + g(i.subRow) }
                if i.sup { out += "^" + g(i.supRow) }
                out += g(s.last)
            case .fence:
                // Скобки вокруг «n над k» уже входят в \\binom
                if s.count == 1, s[0].items.count == 1, s[0].items[0].kind == .frac, s[0].items[0].text == "noBar", i.text == "(" { out += latex(s[0]); break }
                let body: String = s.map { latex($0) }.joined(separator: "|")
                out += "\\left" + edge(i.text) + body
                out += "\\right" + edge(i.close)
            case .fn: out += latex(s[0]) + g(s[1])
            case .limit: out += latex(s[0]).trimmingCharacters(in: .whitespaces) + (i.upper ? "^" : "_") + g(s[1])
            case .accent:
                let n: String = ["⏞": "overbrace", "⏟": "underbrace"][i.text] ?? markBack[i.text] ?? "hat"
                out += "\\" + n + g(s[0])
            case .bar: out += (i.upper ? "\\overline" : "\\underline") + g(s[0])
            case .matrix:
                let lines = stride(from: 0, to: s.count, by: max(1, i.cols)).map { a in s[a..<min(s.count, a + max(1, i.cols))].map { latex($0) }.joined(separator: " & ") }
                out += "\\begin{matrix}" + lines.joined(separator: " \\\\ ") + "\\end{matrix}"
            case .raw: out += i.text
            }
        }
        flush()
        return out
    }
}

// MARK: - Рисование

/// Разложенная часть формулы. Ноль по вертикали — линия букв, вниз положительно
final class MBox {
    enum Part { case text(NSAttributedString, CGFloat), shape(CGPath), box(CGRect), kid(MBox) }
    var w: CGFloat = 0, a: CGFloat = 0, d: CGFloat = 0
    var parts: [(p: Part, x: CGFloat, y: CGFloat)] = []
    var row: MRow?, stops: [CGFloat] = []              // места курсора
    init(_ w: CGFloat = 0, _ a: CGFloat = 0, _ d: CGFloat = 0) { self.w = w; self.a = a; self.d = d }
    func put(_ k: MBox, _ x: CGFloat, _ y: CGFloat) { parts.append((p: .kid(k), x: x, y: y)); w = max(w, x + k.w); a = max(a, k.a - y); d = max(d, k.d + y) }

    func draw(_ cg: CGContext, _ x: CGFloat, _ y: CGFloat, _ ink: NSColor) {
        for q in parts {
            switch q.p {
            case .text(let s, let up): s.draw(at: NSPoint(x: x + q.x, y: y + q.y - up))
            case .shape(let p): cg.saveGState(); cg.translateBy(x: x + q.x, y: y + q.y); cg.addPath(p); cg.setFillColor(ink.cgColor); cg.fillPath(); cg.restoreGState()
            case .box(let r):
                cg.saveGState(); cg.setStrokeColor(NSColor(srgbRed: 0.35, green: 0.55, blue: 0.9, alpha: 0.9).cgColor); cg.setFillColor(NSColor(srgbRed: 0.35, green: 0.55, blue: 0.9, alpha: 0.10).cgColor)
                let f = r.offsetBy(dx: x + q.x, dy: y + q.y); cg.setLineWidth(0.8); cg.fill(f); cg.setLineDash(phase: 0, lengths: [2, 1.6]); cg.stroke(f); cg.restoreGState()
            case .kid(let k): k.draw(cg, x + q.x, y + q.y, ink)
            }
        }
    }
    /// Все строки с их местом на экране, вложенные — после внешних
    func rows(_ x: CGFloat, _ y: CGFloat, _ f: (MBox, CGFloat, CGFloat) -> Void) {
        if row != nil { f(self, x, y) }
        for q in parts { if case .kid(let k) = q.p { k.rows(x + q.x, y + q.y, f) } }
    }
}

struct MLayout {
    var ink = NSColor.black, holes = false             // holes — показывать пустые места рамками
    private static let face: String = {
        let all = Set(NSFontManager.shared.availableFontFamilies)
        return ["Cambria", "STIX Two Text", "Times New Roman"].first { all.contains($0) } ?? "Times"
    }()
    private static let mathFace: String? = ["CambriaMath", "STIXTwoMath-Regular", "STIXGeneral-Regular"].first { NSFont(name: $0, size: 12) != nil }
    private static var fonts: [String: NSFont] = [:]
    private func font(_ s: CGFloat, italic: Bool, math: Bool) -> NSFont {
        let k = "\(s)|\(italic)|\(math)"
        if let f = MLayout.fonts[k] { return f }
        var f = NSFont(name: "Times New Roman", size: s) ?? .systemFont(ofSize: s)
        if math, let n = MLayout.mathFace, let x = NSFont(name: n, size: s) { f = x } else if let x = NSFontManager.shared.font(withFamily: MLayout.face, traits: italic ? .italicFontMask : [], weight: 5, size: s) { f = x }
        if MLayout.fonts.count > 400 { MLayout.fonts = [:] }
        MLayout.fonts[k] = f
        return f
    }

    // MARK: Знаки

    private static let relation = Set("=<>≤≥≠≈≡∼≅∝≪≫∈∉∋⊂⊃⊆⊇→←↔⇒⇐⇔↦∣∥⊥:"), binary = Set("+−±∓×·÷∗∘•∪∩∧∨⊕⊗∖")
    private func text(_ t: String, _ s: CGFloat, italic: Bool, math: Bool = false) -> MBox {
        let f = font(s, italic: italic, math: math), a = NSAttributedString(string: t, attributes: [.font: f, .foregroundColor: ink])
        let l = CTLineCreateWithAttributedString(a)
        var r = CTLineGetBoundsWithOptions(l, .useGlyphPathBounds)
        if r.isNull || r.isInfinite { r = .zero }         // у пробела нет очертаний
        let b = MBox(CGFloat(CTLineGetTypographicBounds(l, nil, nil, nil)), max(0, r.maxY), max(0, -r.minY))
        // Наклонная буква выступает за своё место, и соседний знак на неё наезжал бы
        if italic { b.w = max(b.w, r.maxX + s * 0.02) }
        b.parts = [(p: .text(a, f.ascender), x: 0, y: 0)]
        return b
    }
    private func sign(_ i: MItem, _ s: CGFloat) -> MBox {
        if i.text == "&", i.row?.owner?.equal == true { return MBox(0, s * 0.45, 0) }      // метка выравнивания в системе уравнений
        let c: Unicode.Scalar = i.text.unicodeScalars.first ?? " ", letter = CharacterSet.letters.contains(c)
        if i.plain { return text(i.text, s, italic: false) }
        // Прописные греческие по обычаю прямые
        let greek = c.value >= 0x391 && c.value <= 0x3A9, fancy = c.value >= 0x2100 && c.value < 0x2150
        let b = letter && !fancy ? text(i.text, s, italic: !greek) : text(i.text, s, italic: false, math: !CharacterSet.decimalDigits.contains(c))
        b.a = max(b.a, s * 0.45)
        return b
    }
    private func outline(_ t: String, _ s: CGFloat) -> CGPath? {
        let l = CTLineCreateWithAttributedString(NSAttributedString(string: t, attributes: [.font: font(s, italic: false, math: true)]))
        let m = CGMutablePath()
        for r in (CTLineGetGlyphRuns(l) as? [CTRun]) ?? [] {
            guard let v = (CTRunGetAttributes(r) as NSDictionary)[kCTFontAttributeName as String] else { continue }
            let f = v as! CTFont
            for k in 0..<CTRunGetGlyphCount(r) {
                var g = CGGlyph(), p = CGPoint.zero
                CTRunGetGlyphs(r, CFRange(location: k, length: 1), &g); CTRunGetPositions(r, CFRange(location: k, length: 1), &p)
                if let q = CTFontCreatePathForGlyph(f, g, nil) { m.addPath(q, transform: CGAffineTransform(a: 1, b: 0, c: 0, d: -1, tx: p.x, ty: 0)) }
            }
        }
        return m.isEmpty ? nil : m
    }
    /// Скобка нужной высоты вокруг оси: up вверх от линии букв, down вниз
    private func fence(_ t: String, _ s: CGFloat, _ up: CGFloat, _ down: CGFloat) -> MBox {
        guard !t.isEmpty, let p = outline(t, s) else { return MBox(s * 0.08, up, down) }
        let r = p.boundingBoxOfPath, h: CGFloat = max(up + down, r.height), grow: CGFloat = h / max(1, r.height), side: CGFloat = s * 0.09
        let thin: CGFloat = "|‖".contains(t) ? 1 : min(1.35, max(1, 0.7 + 0.3 * grow)), mid: CGFloat = (down - up) / 2
        var m = CGAffineTransform(translationX: side, y: mid - h / 2).scaledBy(x: thin, y: h / max(0.1, r.height)).translatedBy(x: -r.minX, y: -r.minY)
        let b = MBox(r.width * thin + side * 2, max(up, h / 2 - mid), max(down, h / 2 + mid))
        if let q = p.copy(using: &m) { b.parts = [(p: .shape(q), x: 0, y: 0)] }
        return b
    }
    private func bar(_ w: CGFloat, _ t: CGFloat) -> CGPath { CGPath(rect: CGRect(x: 0, y: -t / 2, width: w, height: t), transform: nil) }

    // MARK: Строка

    func build(_ r: MRow, _ s: CGFloat, big: Bool) -> MBox {
        let out = MBox()
        out.row = r
        if r.items.isEmpty {
            out.w = holes ? s * 0.55 : s * 0.1; out.a = s * 0.62; out.d = s * 0.1
            if holes { out.parts = [(p: .box(CGRect(x: 0.5, y: -s * 0.58, width: s * 0.55 - 1, height: s * 0.66)), x: 0, y: 0)] }
            out.stops = [out.w / 2]
            return out
        }
        out.a = s * 0.5
        var x: CGFloat = 0, last = 0                       // 0 — начало или знак действия, 1 — обычное
        for i in r.items {
            let c = i.kind == .glyph ? i.text.first ?? " " : " ", rel = i.kind == .glyph && MLayout.relation.contains(c), bin = i.kind == .glyph && MLayout.binary.contains(c)
            // Минус в начале или после другого знака относится к числу и стоит к нему вплотную
            let gap: CGFloat = i.plain ? 0 : (rel ? s * 0.26 : (bin && last == 1 ? s * 0.2 : 0))
            let b = item(i, s, big)
            out.stops.append(x)
            if last == 1, i.kind == .fn || i.kind == .nary { x += s * 0.14 }
            x += out.parts.isEmpty && !rel ? 0 : gap
            out.put(b, x, 0)
            x += b.w + gap
            if c == "," || c == ";" { x += s * 0.17 }
            if i.kind == .frac || i.kind == .fn { x += s * 0.05 }
            last = rel || bin ? 0 : 1
        }
        out.stops.append(x)
        out.w = x
        return out
    }

    private func item(_ i: MItem, _ s: CGFloat, _ big: Bool) -> MBox {
        let axis = s * 0.27, thick = max(0.5, s * 0.048), small = max(5, s * 0.7), v = i.slots, o = MBox()
        switch i.kind {
        case .glyph: return sign(i, s)
        case .raw: return text(i.text, s, italic: true)
        case .frac:
            if i.text == "lin" || i.text == "skw" {
                let a = build(v[0], s, big: false), b = build(v[1], s, big: false), up = max(a.a, b.a), down = max(a.d, b.d), m = fence("/", s, up, down)
                o.put(a, 0, 0); o.put(m, a.w, 0); o.put(b, a.w + m.w, 0)
                return o
            }
            let k = big ? s : max(5, s * 0.74), a = build(v[0], k, big: false), b = build(v[1], k, big: false), w = max(a.w, b.w) + s * 0.24, g = s * 0.13, line = i.text != "noBar"
            o.w = w + s * 0.1
            o.put(a, (w - a.w) / 2 + s * 0.05, -axis - g - a.d); o.put(b, (w - b.w) / 2 + s * 0.05, -axis + g + b.a)
            if line { o.parts.append((p: .shape(bar(w, thick)), x: s * 0.05, y: -axis)) }
            return o
        case .script:
            let b = build(v[0], s, big: big), lo = i.subRow.map { build($0, small, big: false) }, hi = i.supRow.map { build($0, small, big: false) }
            o.put(b, 0, 0)
            let x = b.w + s * 0.04
            var up = max(s * 0.36, b.a - small * 0.42), down = max(s * 0.17, b.d + small * 0.12)
            if let l = lo, let h = hi { let need = (h.d + l.a + s * 0.1) - (up + down); if need > 0 { up += need / 2; down += need / 2 } }
            if let h = hi { o.put(h, x, -max(up, h.d + s * 0.2)) }
            if let l = lo { up = down; o.put(l, x, up) }
            o.w += s * 0.03
            return o
        case .root:
            guard let last = v.last else { return o }
            let b = build(last, s, big: false), g = s * 0.12, top = -(b.a + g), low = max(b.d, s * 0.05)
            var x: CGFloat = 0
            if i.sup { let d = build(v[0], max(5, s * 0.55), big: false); x = max(0, d.w - s * 0.26); o.put(d, max(0, s * 0.26 - d.w), min(-s * 0.42, top + (low - top) * 0.45) ) }
            let m = CGMutablePath(), t = thick, hook = s * 0.5
            let far: CGFloat = hook + b.w + s * 0.1, foot: CGFloat = low + s * 0.04
            var q: [CGPoint] = []
            func to(_ x: CGFloat, _ y: CGFloat) { q.append(CGPoint(x: x, y: y)) }
            to(0, -s * 0.24); to(s * 0.14, -s * 0.33); to(s * 0.27, low - s * 0.12); to(hook - t, top - t); to(far, top - t); to(far, top)
            to(hook, top); to(s * 0.28, foot); to(s * 0.24, foot); to(s * 0.115, -s * 0.27); to(s * 0.02, -s * 0.2)
            m.addLines(between: q)
            m.closeSubpath()
            o.parts.append((p: .shape(m), x: x, y: 0))
            o.put(b, x + hook + s * 0.04, 0)
            o.w = x + hook + b.w + s * 0.14; o.a = max(o.a, -top + t); o.d = max(o.d, low + s * 0.04)
            return o
        case .nary:
            let whole = "∫∬∭∮".contains(i.text), h = s * (whole ? (big ? 2.2 : 1.5) : (big ? 1.45 : 1.05)), m = MBox()
            if let p = outline(i.text, s) {
                let r = p.boundingBoxOfPath, k = h / max(1, r.height)
                var t = CGAffineTransform(translationX: s * 0.04, y: -axis - h / 2).scaledBy(x: k, y: k).translatedBy(x: -r.minX, y: -r.minY)
                m.w = r.width * k + s * 0.08; m.a = axis + h / 2; m.d = h / 2 - axis
                if let q = p.copy(using: &t) { m.parts = [(p: .shape(q), x: 0, y: 0)] }
            }
            let lo = i.subRow.map { build($0, small, big: false) }, hi = i.supRow.map { build($0, small, big: false) }
            if i.wide {
                let w = max(m.w, lo?.w ?? 0, hi?.w ?? 0)
                o.put(m, (w - m.w) / 2, 0)
                if let q = hi { o.put(q, (w - q.w) / 2, -m.a - s * 0.12 - q.d) }
                if let q = lo { o.put(q, (w - q.w) / 2, m.d + s * 0.12 + q.a) }
                o.w = w
            } else {
                o.put(m, 0, 0)
                if let q = hi { o.put(q, m.w - s * 0.02, -m.a + q.a * 0.75) }
                if let q = lo { o.put(q, m.w - (whole ? s * 0.22 : 0), m.d - q.d * 0.3) }
            }
            if let q = v.last { o.put(build(q, s, big: big), o.w + s * 0.14, 0) }
            return o
        case .fence:
            var kids = v.map { build($0, s, big: big) }
            if kids.isEmpty { kids = [MBox()] }
            let up = kids.map { $0.a }.max() ?? 0, down = kids.map { $0.d }.max() ?? 0, half = max(up - axis, down + axis, s * 0.42) + s * 0.05
            let l = fence(i.text, s, axis + half, half - axis), r = fence(i.close, s, axis + half, half - axis)
            o.put(l, 0, 0)
            for (k, b) in kids.enumerated() { if k > 0 { o.put(fence("|", s, axis + half, half - axis), o.w, 0) }; o.put(b, o.w, 0) }
            o.put(r, o.w, 0)
            return o
        case .fn:
            o.put(build(v[0], s, big: big), 0, 0)
            o.put(build(v[1], s, big: big), o.w + s * 0.16, 0)
            return o
        case .limit:
            let b = build(v[0], s, big: false), l = build(v[1], small, big: false), w = max(b.w, l.w)
            o.put(b, (w - b.w) / 2, 0)
            o.put(l, (w - l.w) / 2, i.upper ? -b.a - s * 0.1 - l.d : b.d + s * 0.1 + l.a)
            return o
        case .accent:
            let b = build(v[0], s, big: false), m = CGMutablePath(), w = max(b.w, s * 0.4)
            o.put(b, (w - b.w) / 2, 0)
            let y = -b.a - s * 0.1
            switch i.text {
            case "⏞", "⏟":
                // Фигурная скобка положена набок
                if let p = outline("{", s) {
                    let r = p.boundingBoxOfPath, top = i.upper, high: CGFloat = s * 0.24, base: CGFloat = top ? y : b.d + s * 0.1
                    let kx: CGFloat = w / max(0.1, r.height), ky: CGFloat = (top ? 1 : -1) * high / max(0.1, r.width), start: CGFloat = top ? base - high : base + high
                    var t = CGAffineTransform(a: 0, b: ky, c: kx, d: 0, tx: -r.minY * kx, ty: start - r.minX * ky)
                    if let q = p.copy(using: &t) { m.addPath(q) }
                    if top { o.a = max(o.a, -base + high) } else { o.d = max(o.d, base + high) }
                }
            case "\u{20D7}":
                let n = max(w * 0.9, s * 0.45), x = (w - n) / 2 + s * 0.04
                m.addRect(CGRect(x: x, y: y - thick / 2, width: n - s * 0.05, height: thick))
                let tip: CGFloat = x + n, back: CGFloat = tip - s * 0.16, notch: CGFloat = tip - s * 0.11, half: CGFloat = s * 0.09
                m.addLines(between: [CGPoint(x: tip, y: y), CGPoint(x: back, y: y - half), CGPoint(x: notch, y: y), CGPoint(x: back, y: y + half)]); m.closeSubpath()
                o.a = max(o.a, -y + s * 0.1)
            case "\u{304}", "\u{305}": m.addRect(CGRect(x: 0, y: y - thick / 2, width: w, height: thick)); o.a = max(o.a, -y + thick)
            default:
                let t = ["\u{302}": "ˆ", "\u{303}": "˜", "\u{307}": "˙", "\u{308}": "¨", "\u{301}": "´", "\u{300}": "`", "\u{30C}": "ˇ", "\u{306}": "˘"][i.text] ?? i.text
                if let p = outline(t, s) {
                    let r = p.boundingBoxOfPath
                    var q = CGAffineTransform(translationX: w / 2 - r.midX + s * 0.05, y: y - r.maxY + s * 0.03)
                    if let z = p.copy(using: &q) { m.addPath(z) }
                    o.a = max(o.a, -y + r.height)
                }
            }
            o.parts.append((p: .shape(m), x: 0, y: 0))
            return o
        case .bar:
            let b = build(v[0], s, big: false)
            o.put(b, s * 0.03, 0); o.w += s * 0.03
            let y = i.upper ? -b.a - s * 0.12 : b.d + s * 0.12
            o.parts.append((p: .shape(bar(o.w, thick)), x: 0, y: y))
            if i.upper { o.a = -y + thick } else { o.d = y + thick }
            return o
        case .matrix:
            let kids = v.map { build($0, s, big: false) }, n = max(1, i.cols), rows = (kids.count + n - 1) / n
            var wide = [CGFloat](repeating: 0, count: n), y: CGFloat = 0, at: [CGFloat] = []
            for (k, b) in kids.enumerated() { wide[k % n] = max(wide[k % n], b.w) }
            for r in 0..<rows {
                let l = kids[(r * n)..<min(kids.count, r * n + n)], a = max(s * 0.62, l.map { $0.a }.max() ?? 0), d = max(s * 0.2, l.map { $0.d }.max() ?? 0)
                y += a; at.append(y); y += d + (r < rows - 1 ? s * 0.28 : 0)
            }
            let top = -axis - y / 2
            for (k, b) in kids.enumerated() {
                let c = k % n, x = wide[0..<c].reduce(0, +) + CGFloat(c) * s * 0.75
                o.put(b, x + (i.equal ? 0 : (wide[c] - b.w) / 2), top + at[k / n])
            }
            o.a = max(o.a, -top); o.d = max(o.d, y + top)
            return o
        }
    }
}

/// Картинка формулы для текста
enum Formula {
    static func alone(_ n: XNode) -> Bool { n.local == "oMathPara" }
    static func root(_ n: XNode) -> MRow { alone(n) ? MRow(n.all("oMath").flatMap { OMML.read($0).items }) : OMML.read(n) }
    /// Размер букв, записанный в самой формуле
    static func size(_ n: XNode) -> Double? { n.descend("sz").flatMap { $0["w:val"] ?? $0.rAttr("val") }.flatMap { Double($0) }.map { $0 / 2 } }
    static func image(_ r: MRow, _ size: CGFloat, big: Bool, holes: Bool = false, ink: NSColor = .black, pad: CGFloat = 1) -> (image: NSImage, drop: CGFloat) {
        let b = MLayout(ink: ink, holes: holes).build(r, size, big: big), z = NSSize(width: max(2, b.w + pad * 2), height: max(2, b.a + b.d + pad * 2))
        let i = NSImage(size: z, flipped: true) { _ in
            guard let cg = NSGraphicsContext.current?.cgContext else { return false }
            b.draw(cg, pad, b.a + pad, ink)
            return true
        }
        return (image: i, drop: b.d + pad)
    }
    /// big — отдельной строкой: крупнее, пределы над и под знаком. Одна в абзаце формула в Word всегда такая
    static func attachment(_ n: XNode, _ size: Double, big: Bool? = nil) -> NSTextAttachment {
        let wide = big ?? alone(n), r = root(n), a = MathArt(), x = image(r, CGFloat(Formula.size(n) ?? size), big: wide)
        a.big = wide
        a.image = x.image
        a.bounds = CGRect(x: 0, y: -x.drop, width: x.image.size.width, height: x.image.size.height)
        return a
    }
}
final class MathArt: NSTextAttachment { var big = false }
