// Условное форматирование: меню на ленте, окно правила и список правил листа.
import AppKit
import SwiftUI

/// Окно, которое опускается поверх книги
enum Modal {
    static func show<V: View>(_ e: Editor, _ width: CGFloat, @ViewBuilder _ make: @escaping (@escaping () -> Void) -> V) {
        guard let home = e.grid?.window else { return }
        let w = NSPanel(contentRect: NSRect(x: 0, y: 0, width: width, height: 300), styleMask: [.titled, .docModalWindow], backing: .buffered, defer: false)
        w.isReleasedWhenClosed = false
        let close: () -> Void = { [weak home, weak w] in if let x = w { home?.endSheet(x); x.orderOut(nil) } }
        let v = NSHostingView(rootView: LangRefresh { make(close) })
        w.contentView = v
        w.setContentSize(v.fittingSize)
        home.beginSheet(w) { _ in if let g = e.grid { g.window?.makeFirstResponder(g) } }
    }
}

/// Правило в полях окна
struct RuleForm {
    var kind = "cell", op = "greaterThan", a = "", b = "", rank = 10, percent = false, bottom = false, above = true, period = "today", twins = true
    var fill: String? = "FFC7CE", ink: String? = "9C0006", edge: String? = nil, bold = false
    var tones = ["F8696B", "FFEB84", "63BE7B"], bar = "638EC6", icons = "3TrafficLights1", reverse = false, bare = false
    private var old: XNode? = nil

    static let kinds: [(id: String, title: String, icon: String, tint: Color)] = [("cell", "Значение ячейки", "greaterthan.circle.fill", Tint.blue), ("text", "Текст", "textformat", Tint.violet), ("date", "Дата", "calendar", Tint.orange), ("top", "Первые и последние", "chart.bar.fill", Tint.teal), ("mean", "Выше или ниже среднего", "divide.circle.fill", Tint.steel), ("twins", "Повторяющиеся и уникальные", "square.on.square", Tint.pink), ("formula", "Своя формула", "function", Tint.green), ("bar", "Гистограмма", "chart.bar.doc.horizontal.fill", Tint.blue), ("scale", "Цветовая шкала", "paintpalette.fill", Tint.red), ("icons", "Набор значков", "flag.fill", Tint.orange)]
    static let ops: [(id: String, title: String)] = [("greaterThan", "больше"), ("lessThan", "меньше"), ("between", "между"), ("notBetween", "вне"), ("equal", "равно"), ("notEqual", "не равно"), ("greaterThanOrEqual", "больше или равно"), ("lessThanOrEqual", "меньше или равно")]
    static let words: [(id: String, title: String)] = [("containsText", "содержит"), ("notContains", "не содержит"), ("beginsWith", "начинается с"), ("endsWith", "заканчивается на")]
    var dressed: Bool { !["bar", "scale", "icons"].contains(kind) }

    init(_ k: String = "cell") { kind = k; if k == "text" { op = "containsText" } }
    init(_ n: XNode, _ s: Styles, _ home: Pos) {
        old = n
        let id = n.int("dxfId").flatMap { s.dxf($0) }, p = id?.at("fill/patternFill")
        fill = (s.color(p?.first("bgColor")) ?? s.color(p?.first("fgColor")))?.hex
        ink = s.color(id?.first("font")?.first("color"))?.hex
        edge = s.color(id?.first("border")?.elements.first { $0["style"] != nil }?.first("color"))?.hex
        bold = id?.first("font")?.first("b").map { $0.flag("val") ?? true } ?? false
        let f = n.all("formula").map { RuleForm.shown($0.innerText, home) }
        a = f.first ?? ""; b = f.count > 1 ? f[1] : ""
        switch n["type"] ?? "" {
        case "cellIs": kind = "cell"; op = n["operator"] ?? "equal"
        case "containsText", "notContainsText", "beginsWith", "endsWith": kind = "text"; op = n["type"] == "notContainsText" ? "notContains" : n["type"] ?? ""; a = n["text"] ?? ""
        case "timePeriod": kind = "date"; period = n["timePeriod"] ?? "today"
        case "top10": kind = "top"; rank = n.int("rank") ?? 10; percent = n.flag("percent") == true; bottom = n.flag("bottom") == true
        case "aboveAverage": kind = "mean"; above = n.flag("aboveAverage") ?? true
        case "duplicateValues": kind = "twins"
        case "uniqueValues": kind = "twins"; twins = false
        case "colorScale":
            kind = "scale"
            let c = (n.first("colorScale")?.all("color") ?? []).map { (s.color($0) ?? .white).hex }
            if c.count > 1 { tones = c }
        case "dataBar": kind = "bar"; bar = s.color(n.first("dataBar")?.first("color"))?.hex ?? bar; bare = n.first("dataBar")?.flag("showValue") == false
        case "iconSet": kind = "icons"; icons = n.first("iconSet")?["iconSet"] ?? icons; reverse = n.first("iconSet")?.flag("reverse") == true; bare = n.first("iconSet")?.flag("showValue") == false
        default: kind = "formula"; a = f.first.map { $0.hasPrefix("=") ? $0 : "=" + $0 } ?? ""
        }
    }
    /// Условие из файла так, как его набирают: число, слово или формула со знаком «=»
    private static func shown(_ t: String, _ p: Pos) -> String {
        if let v = Double(t) { return NumFmt.general(v) }
        if t.count > 1, t.hasPrefix("\""), t.hasSuffix("\""), !t.dropFirst().dropLast().contains("\"") { return String(t.dropFirst().dropLast()) }
        return "=" + ((try? Formula.read(t, p, loc: false))?.text(p, .local) ?? t)
    }
    private static func typed(_ t0: String, _ p: Pos) throws -> String {
        let t = t0.trimmingCharacters(in: .whitespaces)
        if t.hasPrefix("=") {
            guard let f = try? Formula.read(String(t.dropFirst()), p, loc: !Loc.english), f.node != nil else { throw FileError(T("В формуле ошибка: проверьте скобки, знаки и точки с запятой между частями")) }
            return f.text(p, .file)
        }
        guard !t.isEmpty else { throw FileError(T("Впишите значение")) }
        switch Typed.read(t)?.value {
        case .some(.num(let v)): return SheetWriter.num(v)
        case .some(.bool(let v)): return v ? "TRUE" : "FALSE"
        default: return "\"" + t.replacingOccurrences(of: "\"", with: "\"\"") + "\""
        }
    }
    func make(_ s: Styles, _ home: Pos) throws -> XNode {
        var n: XNode
        let d = dressed ? s.addDxf(CondMake.dxf(fill: fill, ink: ink, edge: edge, bold: bold)) : 0, id = [(k: "dxfId", v: String(d))]
        switch kind {
        case "text":
            let t = a.trimmingCharacters(in: .whitespaces)
            guard !t.isEmpty else { throw FileError(T("Впишите текст")) }
            n = CondMake.text(op, t, home, d)
        case "date": n = CondMake.date(period, home, d)
        case "top":
            n = CondMake.rule("top10", id)
            if percent { n["percent"] = "1" }
            if bottom { n["bottom"] = "1" }
            n["rank"] = String(min(1000, max(1, rank)))
        case "mean": n = CondMake.rule("aboveAverage", id); if !above { n["aboveAverage"] = "0" }
        case "twins": n = CondMake.rule(twins ? "duplicateValues" : "uniqueValues", id)
        case "formula":
            let t = a.trimmingCharacters(in: .whitespaces)
            guard t.count > 1 || !t.hasPrefix("=") && !t.isEmpty else { throw FileError(T("Впишите формулу")) }
            n = CondMake.rule("expression", id, [CondMake.formula(try RuleForm.typed(t.hasPrefix("=") ? t : "=" + t, home))])
        case "bar":
            // У готового правила остаются его пороги и дополнения
            n = old?.first("dataBar") != nil ? old!.copy() : CondMake.bar(bar)
            if let c = n.first("dataBar")?.first("color") { c.attrs = [(k: "rgb", v: "FF" + bar)] }
            n.first("dataBar")?["showValue"] = bare ? "0" : nil
        case "scale":
            n = CondMake.scale(tones)
            if let o = old?.first("colorScale"), o.all("color").count == tones.count { n = old!.copy(); for (i, c) in (n.first("colorScale")?.all("color") ?? []).enumerated() { c.attrs = [(k: "rgb", v: "FF" + tones[i])] } }
        case "icons":
            n = CondMake.icons(icons)
            if let o = old?.first("iconSet"), (o["iconSet"] ?? "3TrafficLights1").first == icons.first { n = old!.copy(); n.first("iconSet")?["iconSet"] = icons }
            n.first("iconSet")?["reverse"] = reverse ? "1" : nil
            n.first("iconSet")?["showValue"] = bare ? "0" : nil
        default:
            var f = [CondMake.formula(try RuleForm.typed(a, home))]
            if op == "between" || op == "notBetween" { f.append(CondMake.formula(try RuleForm.typed(b, home))) }
            n = CondMake.rule("cellIs", id + [(k: "operator", v: op)], f)
        }
        if old?.flag("stopIfTrue") == true { n["stopIfTrue"] = "1" }
        return n
    }
    /// Коротко о правиле — для списка
    var title: String {
        func pick(_ l: [(id: String, title: String)], _ k: String) -> String { T(l.first { $0.id == k }?.title ?? k) }
        switch kind {
        case "cell": return T("Значение") + " " + pick(RuleForm.ops, op) + " " + a + (op == "between" || op == "notBetween" ? " … " + b : "")
        case "text": return T("Текст") + " " + pick(RuleForm.words, op) + " «" + a + "»"
        case "date": return T("Дата") + ": " + pick(CondMake.periods, period)
        case "top": return T(bottom ? "Последние" : "Первые") + " " + String(rank) + (percent ? "%" : "")
        case "mean": return T(above ? "Выше среднего" : "Ниже среднего")
        case "twins": return T(twins ? "Повторяющиеся значения" : "Уникальные значения")
        case "formula": return a
        default: return T(RuleForm.kinds.first { $0.id == kind }?.title ?? "")
        }
    }
}

private func tone(_ h: String) -> Color { Color(nsColor: (RGBA(hex: h) ?? .white).ns) }

/// Как будет выглядеть ячейка
struct RuleSample: View {
    let f: RuleForm
    var body: some View {
        ZStack {
            switch f.kind {
            case "bar":
                HStack(spacing: 0) { Rectangle().fill(LinearGradient(colors: [tone(f.bar), tone(f.bar).opacity(0.2)], startPoint: .leading, endPoint: .trailing)).frame(width: 62); Spacer(minLength: 0) }.padding(2)
            case "scale": LinearGradient(colors: f.tones.map { tone($0) }, startPoint: .leading, endPoint: .trailing)
            case "icons": IconRow(set: f.icons)
            default:
                (f.fill.map { tone($0) } ?? Color.white)
                Text("АаБб 123").font(.system(size: 12, weight: f.bold ? .bold : .regular)).foregroundColor(f.ink.map { tone($0) } ?? .black)
            }
        }
        .frame(width: 104, height: 24).background(Color.white)
        .overlay(Rectangle().stroke(f.dressed ? f.edge.map { tone($0) } ?? Theme.line : Theme.line, lineWidth: 1))
    }
}

struct IconRow: View {
    let set: String
    var size: CGFloat = 15
    var body: some View {
        let n = Int(String(set.first ?? "3")) ?? 3
        return HStack(spacing: 3) { ForEach(0..<n, id: \.self) { i in Image(nsImage: IconRow.image(set, n - 1 - i, size)) } }
    }
    private static var made: [String: NSImage] = [:]
    static func image(_ s: String, _ i: Int, _ z: CGFloat) -> NSImage {
        let k = "\(s)\(i)|\(z)"
        if let m = made[k] { return m }
        let m = NSImage(size: NSSize(width: z, height: z), flipped: true) { r in CondIcon.draw(s, i, r); return true }
        made[k] = m
        return m
    }
}

/// Цвет одной кнопкой: щелчок открывает системную палитру
struct Shade: View {
    let title: String
    @Binding var hex: String?
    var optional = true, start = "FFEB9C"
    var body: some View {
        HStack(spacing: 5) {
            if optional { Toggle("", isOn: Binding(get: { hex != nil }, set: { hex = $0 ? start : nil })).toggleStyle(.checkbox).labelsHidden() }
            Text(title).font(.system(size: 11.5))
            ColorPicker("", selection: Binding(get: { tone(hex ?? "FFFFFF") }, set: { c in
                if let x = NSColor(c).usingColorSpace(.sRGB) { hex = RGBA(r: Double(x.redComponent), g: Double(x.greenComponent), b: Double(x.blueComponent)).hex }
            }), supportsOpacity: false).labelsHidden().disabled(hex == nil)
        }
    }
}

/// Одно правило: новое или готовое
struct RulePanel: View {
    let e: Editor, home: Pos, fresh: Bool
    let done: (XNode?) -> Void
    @State private var f: RuleForm
    @State private var bad = ""
    init(e: Editor, form: RuleForm, home: Pos, fresh: Bool, done: @escaping (XNode?) -> Void) { self.e = e; self.home = home; self.fresh = fresh; self.done = done; _f = State(initialValue: form) }

    private func menu(_ l: [(id: String, title: String)], _ v: Binding<String>) -> some View {
        Picker("", selection: v) { ForEach(l, id: \.id) { x in Text(T(x.title)).tag(x.id) } }.labelsHidden().fixedSize()
    }
    private func kindRow(_ k: (id: String, title: String, icon: String, tint: Color)) -> some View {
        let on = f.kind == k.id
        return Button {
            if k.id == "text", f.kind != "text" { f.op = "containsText" }
            if k.id == "cell", f.kind != "cell" { f.op = "greaterThan" }
            f.kind = k.id; bad = ""
        } label: {
            HStack(spacing: 8) { Sym(k.icon).foregroundColor(k.tint).frame(width: 20); Text(T(k.title)).font(.system(size: 12, weight: on ? .semibold : .regular)); Spacer(minLength: 0) }.padding(.horizontal, 7).frame(width: 214, height: 25)
        }.buttonStyle(RibbonButton(on: on, tint: k.tint))
    }
    @ViewBuilder private var fields: some View {
        switch f.kind {
        case "cell":
            HStack(spacing: 7) {
                menu(RuleForm.ops, $f.op)
                TextField(T("число, слово или =формула"), text: $f.a).textFieldStyle(.roundedBorder)
                if f.op == "between" || f.op == "notBetween" { Text(T("и")); TextField("", text: $f.b).textFieldStyle(.roundedBorder) }
            }
        case "text": HStack(spacing: 7) { menu(RuleForm.words, $f.op); TextField(T("Текст"), text: $f.a).textFieldStyle(.roundedBorder) }
        case "date": menu(CondMake.periods, $f.period)
        case "top":
            HStack(spacing: 7) {
                Picker("", selection: $f.bottom) { Text(T("Первые")).tag(false); Text(T("Последние")).tag(true) }.labelsHidden().fixedSize()
                TextField("", value: $f.rank, formatter: NumberFormatter()).textFieldStyle(.roundedBorder).frame(width: 56)
                Picker("", selection: $f.percent) { Text(T("штук")).tag(false); Text(T("процентов")).tag(true) }.labelsHidden().fixedSize()
            }
        case "mean": Picker("", selection: $f.above) { Text(T("Выше среднего")).tag(true); Text(T("Ниже среднего")).tag(false) }.pickerStyle(.radioGroup).labelsHidden()
        case "twins": Picker("", selection: $f.twins) { Text(T("Повторяющиеся значения")).tag(true); Text(T("Уникальные значения")).tag(false) }.pickerStyle(.radioGroup).labelsHidden()
        case "formula":
            VStack(alignment: .leading, spacing: 5) {
                TextField("=$B2>100", text: $f.a).textFieldStyle(.roundedBorder).font(.system(size: 12, design: .monospaced))
                Text(Tf("Пишите формулу для ячейки %@: для остальных адреса сдвинутся сами. Знак $ закрепляет столбец или строку.", home.text)).font(.system(size: 11)).foregroundColor(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        case "bar": HStack(spacing: 14) { Shade(title: T("Цвет"), hex: Binding(get: { f.bar }, set: { f.bar = $0 ?? f.bar }), optional: false); Toggle(T("Только полоска, без числа"), isOn: $f.bare) }
        case "scale":
            HStack(spacing: 14) {
                Shade(title: T("Меньше"), hex: Binding(get: { f.tones[0] }, set: { f.tones[0] = $0 ?? f.tones[0] }), optional: false)
                if f.tones.count > 2 { Shade(title: T("Середина"), hex: Binding(get: { f.tones[1] }, set: { f.tones[1] = $0 ?? f.tones[1] }), optional: false) }
                Shade(title: T("Больше"), hex: Binding(get: { f.tones[f.tones.count - 1] }, set: { f.tones[f.tones.count - 1] = $0 ?? "63BE7B" }), optional: false)
                Toggle(T("Три цвета"), isOn: Binding(get: { f.tones.count > 2 }, set: { x in f.tones = x ? [f.tones[0], "FFEB84", f.tones[f.tones.count - 1]] : [f.tones[0], f.tones[f.tones.count - 1]] }))
            }
        default:
            VStack(alignment: .leading, spacing: 8) {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 100), spacing: 4)], spacing: 4) {
                    ForEach(CondIcon.sets, id: \.self) { s in Button { f.icons = s } label: { IconRow(set: s, size: 14).frame(width: 98, height: 24) }.buttonStyle(RibbonButton(on: f.icons == s, tint: Tint.orange)) }
                }
                HStack(spacing: 14) { Toggle(T("В обратном порядке"), isOn: $f.reverse); Toggle(T("Только значок, без числа"), isOn: $f.bare) }
            }
        }
    }
    private var looks: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(T("Как выделить")).font(.system(size: 11, weight: .semibold)).foregroundColor(.secondary)
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 104), spacing: 6)], spacing: 6) {
                ForEach(Array(CondMake.looks.enumerated()), id: \.offset) { i in
                    let l = i.element
                    Button { f.fill = l.fill; f.ink = l.ink; f.edge = l.edge } label: {
                        Text("АаБб 123").font(.system(size: 11.5)).foregroundColor(l.ink.map { tone($0) } ?? .black).frame(width: 100, height: 22).background(l.fill.map { tone($0) } ?? .white).overlay(Rectangle().stroke(l.edge.map { tone($0) } ?? Theme.line))
                    }.buttonStyle(.plain).help(T(l.title))
                }
            }
            HStack(spacing: 14) {
                Shade(title: T("Заливка"), hex: $f.fill); Shade(title: T("Цвет текста"), hex: $f.ink); Shade(title: T("Рамка"), hex: $f.edge)
                Toggle(T("Полужирный"), isOn: $f.bold)
            }
        }
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) { Sym("paintbrush.pointed.fill").font(.system(size: 18)).foregroundColor(Tint.violet); Text(T(fresh ? "Новое правило" : "Правило")).font(.system(size: 14, weight: .semibold)); Spacer(); RuleSample(f: f) }
            HStack(alignment: .top, spacing: 14) {
                VStack(spacing: 1) { ForEach(RuleForm.kinds, id: \.id) { k in kindRow(k) } }
                Rectangle().fill(Theme.line).frame(width: 1)
                VStack(alignment: .leading, spacing: 14) { fields; if f.dressed { looks }; Spacer(minLength: 0) }.frame(width: 440, alignment: .leading)
            }.frame(height: 264)
            HStack {
                Text(bad).font(.system(size: 11.5)).foregroundColor(Tint.red).lineLimit(2)
                Spacer()
                Button(T("Отмена")) { done(nil) }.keyboardShortcut(.cancelAction)
                Button(T("Готово")) {
                    do { done(try f.make(e.book.styles, home)) } catch { bad = (error as? FileError)?.localizedDescription ?? error.localizedDescription }
                }.keyboardShortcut(.defaultAction)
            }
        }.padding(16).frame(width: 716)
    }
}

/// Все правила листа: порядок, область, правка
struct RuleList: View {
    let e: Editor, close: () -> Void
    @State private var l: [Editor.CondItem] = []
    @State private var areas: [String] = []
    @State private var bad = ""
    init(e: Editor, close: @escaping () -> Void) { self.e = e; self.close = close; let x = e.condItems(); _l = State(initialValue: x); _areas = State(initialValue: x.map { $0.areas.map { $0.text }.joined(separator: " ") }) }

    private func move(_ i: Int, _ d: Int) { guard l.indices.contains(i + d) else { return }; l.swapAt(i, i + d); areas.swapAt(i, i + d) }
    private func home(_ i: Int) -> Pos { l[i].areas.dropFirst().reduce(l[i].areas.first?.start ?? Pos(0, 0)) { Pos(min($0.r, $1.r0), min($0.c, $1.c0)) } }
    private func save() {
        for i in l.indices {
            let a = areas[i].uppercased().split(whereSeparator: { " ;,".contains($0) }).map { Area(String($0)) }
            guard !a.isEmpty, !a.contains(where: { $0 == nil }) else { bad = Tf("Не понятна область «%@»", areas[i]); return }
            l[i].areas = a.compactMap { $0 }
        }
        close()
        e.setConds(l, "Условное форматирование")
    }
    private func edit(_ i: Int) {
        close()
        // Правка идёт в окне правила, остальные изменения списка сохраняются вместе с ней
        let all = l
        DispatchQueue.main.async {
            let p = home(i)
            Modal.show(e, 716) { shut in RulePanel(e: e, form: RuleForm(all[i].node, e.book.styles, p), home: p, fresh: false) { n in
                shut()
                var k = all
                if let x = n { k[i].node = x; e.setConds(k, "Условное форматирование") }
                DispatchQueue.main.async { e.manageConds() }
            } }
        }
    }
    private func row(_ i: Int) -> some View {
        let f = RuleForm(l[i].node, e.book.styles, home(i)), k = RuleForm.kinds.first { $0.id == f.kind }
        return HStack(spacing: 8) {
            Sym(k?.icon ?? "circle").foregroundColor(k?.tint ?? Tint.gray).frame(width: 20)
            Text(f.title).font(.system(size: 12)).lineLimit(1).truncationMode(.middle).frame(maxWidth: .infinity, alignment: .leading).help(f.title)
            RuleSample(f: f)
            TextField("", text: Binding(get: { areas.indices.contains(i) ? areas[i] : "" }, set: { if areas.indices.contains(i) { areas[i] = $0 } })).textFieldStyle(.roundedBorder).font(.system(size: 11.5)).frame(width: 130)
            Small(icon: "chevron.up", help: T("Выше"), tint: Tint.blue) { move(i, -1) }.disabled(i == 0)
            Small(icon: "chevron.down", help: T("Ниже"), tint: Tint.blue) { move(i, 1) }.disabled(i == l.count - 1)
            Small(icon: "pencil", help: T("Изменить"), tint: Tint.violet) { edit(i) }
            Small(icon: "trash", help: T("Удалить"), tint: Tint.red) { l.remove(at: i); areas.remove(at: i) }
        }.padding(.horizontal, 8).padding(.vertical, 4)
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 11) {
            HStack(spacing: 8) { Sym("list.bullet.rectangle.fill").font(.system(size: 18)).foregroundColor(Tint.violet); Text(T("Правила листа")).font(.system(size: 14, weight: .semibold)); Spacer(); Text(T("Верхнее правило главнее")).font(.system(size: 11)).foregroundColor(.secondary) }
            ScrollView {
                VStack(spacing: 0) {
                    if l.isEmpty { Text(T("Правил нет")).foregroundColor(.secondary).padding(30) }
                    ForEach(l.indices, id: \.self) { i in if i < l.count, i < areas.count { row(i); Rectangle().fill(Theme.line).frame(height: 1) } }
                }
            }.frame(height: 260).background(RoundedRectangle(cornerRadius: 8).fill(Theme.card)).overlay(RoundedRectangle(cornerRadius: 8).stroke(Theme.line))
            HStack {
                Text(bad).font(.system(size: 11.5)).foregroundColor(Tint.red)
                Spacer()
                Button(T("Отмена")) { close() }.keyboardShortcut(.cancelAction)
                Button(T("Готово")) { save() }.keyboardShortcut(.defaultAction)
            }
        }.padding(16).frame(width: 720)
    }
}

extension Editor {
    func newCond(_ f: RuleForm) {
        let p = sel.reduce(area.start) { Pos(min($0.r, $1.r0), min($0.c, $1.c0)) }
        Modal.show(self, 716) { shut in RulePanel(e: self, form: f, home: p, fresh: true) { n in shut(); if let x = n { self.addCond(x) } } }
    }
    func manageConds() { Modal.show(self, 720) { shut in RuleList(e: self, close: shut) } }
}

/// Кнопка на ленте: готовое — одним щелчком, остальное — через окно правила
struct CondMenu: View {
    @ObservedObject var e: Editor
    @State private var open = false
    init(e: Editor) { self.e = e }
    private static let bars = ["638EC6", "63C384", "FF555A", "FFB628", "008AEF", "D6007B"]
    private static let scales = [["F8696B", "FFEB84", "63BE7B"], ["63BE7B", "FFEB84", "F8696B"], ["F8696B", "FFFFFF", "63BE7B"], ["5A8AC6", "FFFFFF", "F8696B"], ["FFFFFF", "63BE7B"], ["FFFFFF", "F8696B"], ["FFFFFF", "5A8AC6"], ["FFEF9C", "63BE7B"]]
    private func go(_ f: @escaping () -> Void) { open = false; DispatchQueue.main.async { f() } }
    private func line(_ t: String, _ icon: String, _ c: Color, _ f: @escaping () -> Void) -> some View {
        Button { go(f) } label: { HStack(spacing: 8) { Sym(icon).foregroundColor(c).frame(width: 20); Text(T(t)).font(.system(size: 12)); Spacer(minLength: 0) }.padding(.horizontal, 6).frame(width: 214, height: 24) }.buttonStyle(RibbonButton(tint: c))
    }
    private func quick(_ k: String, _ f: (inout RuleForm) -> Void) -> RuleForm { var x = RuleForm(k); f(&x); return x }
    private var left: some View {
        VStack(alignment: .leading, spacing: 1) {
            DropTitle(T("Выделить ячейки"))
            line("Больше…", "greaterthan.circle.fill", Tint.blue) { e.newCond(quick("cell") { $0.op = "greaterThan" }) }
            line("Меньше…", "lessthan.circle.fill", Tint.blue) { e.newCond(quick("cell") { $0.op = "lessThan" }) }
            line("Между…", "arrow.left.and.right.circle.fill", Tint.blue) { e.newCond(quick("cell") { $0.op = "between" }) }
            line("Текст содержит…", "textformat", Tint.violet) { e.newCond(RuleForm("text")) }
            line("Дата…", "calendar", Tint.orange) { e.newCond(RuleForm("date")) }
            line("Повторяющиеся…", "square.on.square", Tint.pink) { e.newCond(RuleForm("twins")) }
            line("Первые и последние…", "chart.bar.fill", Tint.teal) { e.newCond(RuleForm("top")) }
            line("Выше или ниже среднего…", "divide.circle.fill", Tint.steel) { e.newCond(RuleForm("mean")) }
            line("Своя формула…", "function", Tint.green) { e.newCond(RuleForm("formula")) }
        }
    }
    private var right: some View {
        VStack(alignment: .leading, spacing: 5) {
            DropTitle(T("Гистограмма"))
            HStack(spacing: 5) { ForEach(CondMenu.bars, id: \.self) { c in
                Button { go { e.addCond(CondMake.bar(c)) } } label: {
                    VStack(alignment: .leading, spacing: 2) { ForEach([CGFloat(24), 15, 30], id: \.self) { w in Rectangle().fill(LinearGradient(colors: [tone(c), tone(c).opacity(0.25)], startPoint: .leading, endPoint: .trailing)).frame(width: w, height: 6) } }.frame(width: 34, height: 28, alignment: .leading).padding(3)
                }.buttonStyle(RibbonButton(tint: tone(c)))
            } }
            DropTitle(T("Цветовая шкала"))
            LazyVGrid(columns: Array(repeating: GridItem(.fixed(58), spacing: 5), count: 4), spacing: 5) { ForEach(0..<CondMenu.scales.count, id: \.self) { i in
                Button { go { e.addCond(CondMake.scale(CondMenu.scales[i])) } } label: { LinearGradient(colors: CondMenu.scales[i].map { tone($0) }, startPoint: .leading, endPoint: .trailing).frame(width: 52, height: 20).cornerRadius(3).overlay(RoundedRectangle(cornerRadius: 3).stroke(Theme.line)).padding(3) }.buttonStyle(RibbonButton(tint: Tint.red))
            } }
            DropTitle(T("Набор значков"))
            LazyVGrid(columns: Array(repeating: GridItem(.fixed(82), spacing: 4), count: 3), alignment: .leading, spacing: 3) { ForEach(CondIcon.sets, id: \.self) { s in
                Button { go { e.addCond(CondMake.icons(s)) } } label: { IconRow(set: s, size: 13).frame(width: 80, height: 22) }.buttonStyle(RibbonButton(tint: Tint.orange))
            } }
        }.frame(width: 262)
    }
    var body: some View {
        Button { open = true } label: {
            VStack(spacing: 3) {
                Sym("paintbrush.pointed.fill").font(.system(size: 21)).foregroundColor(Tint.violet).frame(height: 26)
                HStack(spacing: 2) { Text(T("Условное")).font(.system(size: 10.5)); Image(systemName: "chevron.down").font(.system(size: 6, weight: .bold)).foregroundColor(.secondary) }
                Text(T("форматирование")).font(.system(size: 10.5))
            }.fixedSize().padding(.horizontal, 5).frame(height: 64)
        }
        .buttonStyle(RibbonButton(on: open, tint: Tint.violet)).help(Keys.help(T("Условное форматирование")))
        .popover(isPresented: $open, arrowEdge: .bottom) {
            VStack(alignment: .leading, spacing: 6) {
                HStack(alignment: .top, spacing: 12) { left; Rectangle().fill(Theme.line).frame(width: 1); right }.fixedSize()
                Rectangle().fill(Theme.line).frame(height: 1)
                HStack(spacing: 4) {
                    Small(icon: "list.bullet.rectangle.fill", help: T("Все правила листа"), text: T("Все правила…"), tint: Tint.violet) { go { e.manageConds() } }
                    Small(icon: "eraser", help: T("Убрать правила из выделенных ячеек"), text: T("Убрать из выделенного"), tint: Tint.pink) { go { e.clearConds(all: false) } }
                    Small(icon: "trash", help: T("Убрать все правила листа"), text: T("Убрать со всего листа"), tint: Tint.red) { go { e.askClearConds() } }
                }.disabled(!e.hasConds)
            }.padding(10)
        }
    }
}

extension Editor {
    func askClearConds() {
        let q = NSAlert()
        q.messageText = T("Убрать все правила?"); q.informativeText = Tf("Условное форматирование пропадёт на всём листе «%@». Значения в ячейках и другие листы не изменятся.", sheet.name)
        q.addButton(withTitle: T("Убрать")); q.addButton(withTitle: T("Отмена"))
        if q.runModal() == .alertFirstButtonReturn { clearConds(all: true) }
    }
}
