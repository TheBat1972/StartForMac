// Окно «Формат ячеек»: число, выравнивание, шрифт, границы и заливка в одном месте.
import AppKit
import SwiftUI

/// Формат числа по полям окна
struct CodeForm {
    var kind = "general", digits = 2, group = false, red = false, money = "₽", own = "General", pick = ""
    static let kinds: [(id: String, title: String, icon: String, tint: Color)] = [("general", "Общий", "textformat.123", Tint.gray), ("number", "Числовой", "number", Tint.blue), ("money", "Денежный", "rublesign.circle.fill", Tint.green), ("percent", "Процентный", "percent", Tint.teal), ("date", "Дата", "calendar", Tint.orange), ("time", "Время", "clock.fill", Tint.violet), ("fraction", "Дробный", "divide.circle.fill", Tint.steel), ("sci", "Экспоненциальный", "function", Tint.pink), ("text", "Текстовый", "textformat", Tint.blue), ("own", "Свой формат", "pencil", Tint.red)]
    static let dates = ["dd.mm.yyyy", "dd.mm.yy", "d mmmm yyyy", "d mmm yyyy", "d mmmm", "mmmm yyyy", "dddd, d mmmm", "yyyy-mm-dd"]
    static let times = ["h:mm", "h:mm:ss", "dd.mm.yyyy h:mm", "[h]:mm", "[h]:mm:ss", "mm:ss"]
    static let fractions = ["# ?/?", "# ??/??", "# ?/2", "# ?/4", "# ?/8"]

    init(_ c: String) {
        own = c
        let first = c.components(separatedBy: ";")[0]
        if let r = first.range(of: "0[.]0+", options: .regularExpression) { digits = first.distance(from: r.lowerBound, to: r.upperBound) - 2 } else { digits = 0 }
        group = first.contains("#,##0"); red = c.contains("[Red]")
        for m in ["₽", "$", "€"] where first.contains(m) { money = m }
        pick = c
        kind = "own"
        if c == "General" { kind = "general"; digits = 2 } else if c == "@" { kind = "text" } else if CodeForm.dates.contains(c) { kind = "date" } else if CodeForm.times.contains(c) { kind = "time" } else if CodeForm.fractions.contains(c) { kind = "fraction" } else {
            // Остальное узнаётся, только если окно собрало бы точно такой же формат
            for k in ["number", "money", "percent", "sci"] { var t = self; t.kind = k; if t.code == c { kind = k; break } }
        }
    }
    var code: String {
        let tail = digits > 0 ? "." + String(repeating: "0", count: digits) : ""
        func signed(_ s: String) -> String { red ? s + ";[Red]-" + s : s }
        switch kind {
        case "general": return "General"
        case "number": return signed((group ? "#,##0" : "0") + tail)
        case "money": return signed(money == "$" ? "\"$\"#,##0" + tail : "#,##0" + tail + "\\ \"" + money + "\"")
        case "percent": return "0" + tail + "%"
        case "date": return CodeForm.dates.contains(pick) ? pick : CodeForm.dates[0]
        case "time": return CodeForm.times.contains(pick) ? pick : CodeForm.times[0]
        case "fraction": return CodeForm.fractions.contains(pick) ? pick : CodeForm.fractions[0]
        case "sci": return "0" + tail + "E+00"
        case "text": return "@"
        default: return own.trimmingCharacters(in: .whitespaces).isEmpty ? "General" : NumFmt.foreign(own)
        }
    }
}

struct CellFormat: View {
    let e: Editor, was: Look, value: Value, close: () -> Void
    @State private var tab: String
    @State private var num: CodeForm
    @State private var k: Look
    @State private var ink: String?
    @State private var fill: String?
    @State private var edge = ""
    @State private var line = "thin"
    @State private var lineInk: String? = "000000"
    init(e: Editor, tab: String, close: @escaping () -> Void) {
        self.e = e; self.close = close
        let p = e.active, l = e.book.styles.look(e.sheet.d.style(p.r, p.c))
        was = l; value = e.sheet.d.cell(p.r, p.c)?.v ?? .empty
        _tab = State(initialValue: tab); _num = State(initialValue: CodeForm(l.code)); _k = State(initialValue: l)
        _ink = State(initialValue: l.color?.hex); _fill = State(initialValue: l.fill?.hex)
    }
    private static let tabs: [(id: String, title: String, icon: String, tint: Color)] = [("number", "Число", "textformat.123", Tint.green), ("place", "Выравнивание", "text.aligncenter", Tint.teal), ("font", "Шрифт", "character", Tint.blue), ("edges", "Граница", "squareshape.split.2x2", Tint.violet), ("fill", "Заливка", "drop.fill", Tint.orange)]
    private static let lines = [("thin", "Тонкая"), ("medium", "Средняя"), ("thick", "Толстая"), ("dashed", "Штрихи"), ("dotted", "Точки"), ("double", "Двойная")]

    private func save() {
        close()
        let st = e.book.styles, now = num.code
        var l: [StyleEdit] = []
        if now != was.code { l.append(.code(now)) }
        if k.h != was.h { l.append(.h(k.h == "general" ? nil : k.h)) }
        if k.v != was.v { l.append(.v(k.v)) }
        if k.indent != was.indent { l.append(.indent(k.indent - was.indent)) }
        if k.wrap != was.wrap { l.append(.wrap(k.wrap)) }
        if k.turn != was.turn { l.append(.turn(k.turn)) }
        if k.font != was.font { l.append(.font(k.font)) }
        if k.size != was.size { l.append(.size(min(409, max(1, k.size)))) }
        if k.bold != was.bold { l.append(.bold(k.bold)) }
        if k.italic != was.italic { l.append(.italic(k.italic)) }
        if k.under != was.under { l.append(.under(k.under)) }
        if k.strike != was.strike { l.append(.strike(k.strike)) }
        if k.vert != was.vert { l.append(.vert(k.vert)) }
        if k.locked != was.locked { l.append(.lock(k.locked)) }
        if ink != was.color?.hex { l.append(.color(ink.map { .rgb($0) })) }
        if fill != was.fill?.hex { l.append(.fill(fill.map { .rgb($0) })) }
        guard !l.isEmpty || !edge.isEmpty else { return }
        e.together("Формат ячеек") {
        if !l.isEmpty { e.dress("Формат ячеек", fits: k.size != was.size || k.wrap != was.wrap || k.turn != was.turn) { i in l.reduce(i) { st.change($0, $1) } } }
        if !edge.isEmpty { e.edges(edge, line, lineInk.map { .rgb($0) }) }
        }
    }

    private var sample: some View {
        let v: Value = value.isEmpty ? .num(1234.5) : value, s = NumFmt.of(num.code).show(v), size = CGFloat(min(26, max(8, k.size * 1.2)))
        var t = Text(s.text.trimmingCharacters(in: .whitespaces)).font(.custom(k.font, size: size))
        if k.bold { t = t.bold() }
        if k.italic { t = t.italic() }
        if k.under != nil { t = t.underline() }
        if k.strike { t = t.strikethrough() }
        let c = ink.flatMap { RGBA(hex: $0) } ?? .black, b = fill.flatMap { RGBA(hex: $0) } ?? .white
        return t.foregroundColor(Color(nsColor: c.ns)).lineLimit(1).padding(.horizontal, 8).frame(width: 210, height: 40)
            .background(Color(nsColor: b.ns)).overlay(RoundedRectangle(cornerRadius: 4).stroke(Theme.line)).clipShape(RoundedRectangle(cornerRadius: 4))
    }
    private func pick(_ l: [String]) -> some View {
        ScrollView {
            VStack(spacing: 1) { ForEach(l, id: \.self) { c in
                Button { num.pick = c } label: { HStack { Text(NumFmt.of(c).show(example(c)).text.trimmingCharacters(in: .whitespaces)).font(.system(size: 12.5)); Spacer(); Text(c).font(.system(size: 10.5, design: .monospaced)).foregroundColor(.secondary) }.padding(.horizontal, 8).frame(height: 25) }
                    .buttonStyle(RibbonButton(on: num.code == c, tint: Tint.green))
            } }
        }.frame(height: 216)
    }
    private func example(_ c: String) -> Value {
        if value.number != nil { return value }
        return .num(c.contains("?") ? 2.75 : Days.now(Date()))
    }
    private var digits: some View {
        HStack(spacing: 8) { Text(T("Знаков после запятой")); Stepper(value: $num.digits, in: 0...15) { Text(String(num.digits)).font(.system(size: 13, weight: .semibold).monospacedDigit()).frame(width: 22) } }
    }
    private var number: some View {
        HStack(alignment: .top, spacing: 14) {
            VStack(spacing: 1) { ForEach(CodeForm.kinds, id: \.id) { x in
                Button { if num.kind != "own", x.id == "own" { num.own = num.code }; num.kind = x.id } label: { HStack(spacing: 8) { Sym(x.icon).foregroundColor(x.tint).frame(width: 20); Text(T(x.title)).font(.system(size: 12)); Spacer(minLength: 0) }.padding(.horizontal, 7).frame(width: 170, height: 25) }
                    .buttonStyle(RibbonButton(on: num.kind == x.id, tint: x.tint))
            } }
            Rectangle().fill(Theme.line).frame(width: 1)
            VStack(alignment: .leading, spacing: 12) {
                switch num.kind {
                case "number": digits; Toggle(T("Отделять тысячи пробелом"), isOn: $num.group); Toggle(T("Отрицательные красным"), isOn: $num.red)
                case "money":
                    digits
                    Picker(T("Валюта"), selection: $num.money) { ForEach(["₽", "$", "€"], id: \.self) { Text($0).tag($0) } }.pickerStyle(.segmented).frame(width: 200)
                    Toggle(T("Отрицательные красным"), isOn: $num.red)
                case "percent", "sci": digits
                case "date": pick(CodeForm.dates)
                case "time": pick(CodeForm.times)
                case "fraction": pick(CodeForm.fractions)
                case "own":
                    TextField(T("Свой формат"), text: $num.own).textFieldStyle(.roundedBorder).font(.system(size: 12, design: .monospaced))
                    note("0 — цифра обязательно, # — если она есть, запятая в #,##0 — тысячи. Текст берётся в кавычки: 0 \"шт.\"")
                case "text": note("Ячейка хранит ровно то, что набрано: ведущие нули не пропадают, числа не считаются.")
                default: note("Число показывается так, как введено.")
                }
                Spacer(minLength: 0)
            }.frame(width: 320, alignment: .leading)
        }
    }
    private func note(_ t: String) -> some View { Text(T(t)).font(.system(size: 11.5)).foregroundColor(.secondary).fixedSize(horizontal: false, vertical: true) }
    private func tile(_ icon: String, _ help: String, _ on: Bool, _ c: Color, _ f: @escaping () -> Void) -> some View {
        Button(action: f) { Sym(icon).font(.system(size: 16)).foregroundColor(c).frame(width: 38, height: 30) }.buttonStyle(RibbonButton(on: on, tint: c)).help(T(help))
    }
    private func caption(_ t: String) -> some View { Text(T(t)).font(.system(size: 11, weight: .semibold)).foregroundColor(.secondary) }
    /// Наклон в градусах: в файле вниз записывается как 91…180
    private var angle: Binding<Double> { Binding(get: { k.turn == 255 ? 0 : Double(k.turn <= 90 ? k.turn : 90 - k.turn) }, set: { let d = Int($0.rounded()); k.turn = d >= 0 ? d : 90 - d }) }
    private var place: some View {
        VStack(alignment: .leading, spacing: 13) {
            caption("По горизонтали")
            HStack(spacing: 3) { ForEach([("general", "textformat.123", "Обычное: текст слева, числа справа"), ("left", "text.alignleft", "По левому краю"), ("center", "text.aligncenter", "По центру"), ("right", "text.alignright", "По правому краю"), ("justify", "text.justify", "По ширине")], id: \.0) { a in tile(a.1, a.2, k.h == a.0, Tint.teal) { k.h = a.0; if a.0 == "general" || a.0 == "center" { k.indent = 0 } } }
                Stepper(value: Binding(get: { k.indent }, set: { k.indent = $0; if $0 > 0, k.h == "general" || k.h == "center" { k.h = "left" } }), in: 0...15) { Text(T("Отступ") + ": " + String(k.indent)).font(.system(size: 12)) }.padding(.leading, 16)
            }
            caption("По вертикали")
            HStack(spacing: 3) { ForEach([("top", "align.vertical.top", "По верху"), ("center", "align.vertical.center", "Посередине"), ("bottom", "align.vertical.bottom", "По низу")], id: \.0) { a in tile(a.1, a.2, k.v == a.0, Tint.teal) { k.v = a.0 } } }
            Toggle(T("Переносить текст по словам"), isOn: $k.wrap)
            caption("Наклон текста")
            HStack(spacing: 10) {
                Slider(value: angle, in: -90...90).frame(width: 260)
                Text(String(Int(angle.wrappedValue)) + "°").font(.system(size: 12).monospacedDigit()).frame(width: 40)
                Button(T("Прямо")) { k.turn = 0 }.controlSize(.small).disabled(k.turn == 0)
            }
            Toggle(T("Защищаемая ячейка: при защите листа её нельзя менять"), isOn: $k.locked)
            Spacer(minLength: 0)
        }
    }
    private var font: some View {
        VStack(alignment: .leading, spacing: 13) {
            HStack(spacing: 8) {
                FontPicker(e: e, current: k.font, picked: { k.font = $0 == "+major" ? e.book.major : ($0 == "+minor" ? e.book.minor : $0) }).frame(width: 220, height: 23)
                Combo(value: String(format: "%g", k.size), items: ["8", "9", "10", "11", "12", "14", "16", "18", "20", "24", "28", "36", "48", "72"]) { v in if let d = Double(v.replacingOccurrences(of: ",", with: ".")) { k.size = d } }.frame(width: 64, height: 22)
            }
            HStack(spacing: 3) {
                tile("bold", "Полужирный", k.bold, Tint.blue) { k.bold.toggle() }
                tile("italic", "Курсив", k.italic, Tint.blue) { k.italic.toggle() }
                tile("underline", "Подчёркнутый", k.under != nil, Tint.blue) { k.under = k.under == nil ? "single" : nil }
                tile("strikethrough", "Зачёркнутый", k.strike, Tint.blue) { k.strike.toggle() }
                tile("textformat.superscript", "Верхний индекс", k.vert == "superscript", Tint.violet) { k.vert = k.vert == "superscript" ? nil : "superscript" }
                tile("textformat.subscript", "Нижний индекс", k.vert == "subscript", Tint.violet) { k.vert = k.vert == "subscript" ? nil : "subscript" }
            }
            Shade(title: T("Свой цвет текста"), hex: $ink, start: "C00000")
            Spacer(minLength: 0)
        }
    }
    private var edges: some View {
        VStack(alignment: .leading, spacing: 13) {
            LazyVGrid(columns: Array(repeating: GridItem(.fixed(170), spacing: 6), count: 3), alignment: .leading, spacing: 3) {
                ForEach(EdgeButton.kinds, id: \.0) { x in
                    Button { edge = edge == x.0 ? "" : x.0 } label: { HStack(spacing: 7) { Sym(x.1).foregroundColor(Tint.violet).frame(width: 20); Text(T(x.2)).font(.system(size: 12)).lineLimit(1); Spacer(minLength: 0) }.padding(.horizontal, 6).frame(width: 168, height: 27) }.buttonStyle(RibbonButton(on: edge == x.0, tint: Tint.violet))
                }
            }
            HStack(spacing: 14) {
                Picker(T("Линия"), selection: $line) { ForEach(CellFormat.lines, id: \.0) { Text(T($0.1)).tag($0.0) } }.fixedSize()
                Shade(title: T("Цвет"), hex: $lineInk, optional: false)
            }
            Spacer(minLength: 0)
        }
    }
    private var paint: some View {
        VStack(alignment: .leading, spacing: 13) {
            LazyVGrid(columns: Array(repeating: GridItem(.fixed(30), spacing: 6), count: 10), alignment: .leading, spacing: 6) {
                ForEach(["FFFFFF", "F2F2F2", "D9D9D9", "BFBFBF", "FFF2CC", "FCE4D6", "F8CBAD", "FFC7CE", "E2EFDA", "C6EFCE", "DDEBF7", "BDD7EE", "D9E1F2", "E4DFEC", "FFFF00", "FFC000", "FF7C80", "92D050", "00B0F0", "7030A0"], id: \.self) { h in
                    Button { fill = h } label: { RoundedRectangle(cornerRadius: 4).fill(Color(nsColor: (RGBA(hex: h) ?? .white).ns)).overlay(RoundedRectangle(cornerRadius: 4).stroke(fill == h ? Tint.orange : Theme.line, lineWidth: fill == h ? 2.5 : 1)).frame(width: 30, height: 24) }.buttonStyle(.plain)
                }
            }
            Shade(title: T("Заливка"), hex: $fill, start: "FFF2CC")
            Spacer(minLength: 0)
        }
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 13) {
            HStack(spacing: 4) {
                ForEach(CellFormat.tabs, id: \.id) { x in
                    Button { tab = x.id } label: { HStack(spacing: 6) { Sym(x.icon).foregroundColor(x.tint); Text(T(x.title)).font(.system(size: 12, weight: tab == x.id ? .semibold : .regular)) }.padding(.horizontal, 10).frame(height: 28) }.buttonStyle(RibbonButton(on: tab == x.id, tint: x.tint))
                }
            }
            Rectangle().fill(Theme.line).frame(height: 1)
            Group {
                switch tab { case "place": place; case "font": font; case "edges": edges; case "fill": paint; default: number }
            }.frame(width: 540, height: 262, alignment: .topLeading)
            HStack(spacing: 10) {
                sample
                Spacer()
                Button(T("Отмена")) { close() }.keyboardShortcut(.cancelAction)
                Button(T("Готово")) { save() }.keyboardShortcut(.defaultAction)
            }
        }.padding(16).frame(width: 572)
    }
}

extension Editor {
    /// Несколько правок вида за один проход
    func dress(_ name: String, fits: Bool, _ f: @escaping (Int) -> Int) {
        var known: [Int: Int] = [:]
        each(name, fits: fits) { i, _, _, _ in if let k = known[i] { return k }; let k = f(i); known[i] = k; return k }
    }
    func formatCells(_ tab: String = "number") { Modal.show(self, 572) { shut in CellFormat(e: self, tab: tab, close: shut) } }
}
