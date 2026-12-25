// Маленькие графики внутри ячеек. В файле они лежат так же, как у Excel: в дополнениях листа (x14:sparklineGroups).
import AppKit
import SwiftUI

struct Spark { let at: Pos, f: Formula?, group: XNode }

enum Sparks {
    static let uri = "{05C60535-1F16-4fd2-B633-F4F36F0B64E0}", ns = "http://schemas.microsoft.com/office/spreadsheetml/2009/9/main", xm = "http://schemas.microsoft.com/office/excel/2006/main"
    static func groups(_ shell: XNode) -> [XNode] { (shell.first("extLst")?.elements ?? []).flatMap { $0.first("sparklineGroups")?.all("sparklineGroup") ?? [] } }
    static func items(_ g: XNode) -> [XNode] { g.first("sparklines")?.all("sparkline") ?? [] }
    static func place(_ n: XNode) -> Area? { Area((n.first("sqref")?.innerText ?? "").trimmingCharacters(in: .whitespaces)) }
    private static var made: [Int: (rev: Int, list: [Spark])] = [:]
    static func of(_ s: Sheet) -> [Spark] {
        if let q = made[s.id], q.rev == s.d.rev { return q.list }
        var l: [Spark] = []
        for g in groups(s.d.shell) { for n in items(g) { if let a = place(n) { l.append(Spark(at: a.start, f: try? Formula.read(n.first("f")?.innerText ?? "", a.start, loc: false), group: g)) } } }
        made[s.id] = (rev: s.d.rev, list: l)
        return l
    }
    /// Числа графика. nil — пустое место
    static func values(_ k: Spark, _ s: Sheet, _ b: Book) -> [Double?] {
        guard let f = k.f, let q = b.engine.sources(f, s, k.at).first else { return [] }
        let d = q.sheet.d, a = q.area.cut(d.used ?? q.area) ?? q.area, all = k.group.flag("displayHidden") == true, zero = k.group["displayEmptyCellsAs"] == "zero"
        var out: [Double?] = []
        for r in a.r0...a.r1 {
            if !all, r < d.rows.count, d.rows[r].hidden { continue }
            for c in a.c0...a.c1 {
                if out.count >= 3000 { return out }
                if !all, d.col(c)?.hidden == true { continue }
                if let x = d.cell(r, c), case .num(let v) = x.v { out.append(v) } else { out.append(zero ? 0 : nil) }
            }
        }
        return out
    }
    static func draw(_ g: CGContext, _ r: NSRect, _ n: XNode, _ v: [Double?], _ lo0: Double?, _ hi0: Double?, _ st: Styles, _ z: CGFloat) {
        let l = v.compactMap { $0 }
        guard let least = l.min(), let most = l.max(), r.width > 4, r.height > 4 else { return }
        func ink(_ k: String, _ d: RGBA) -> CGColor { (st.color(n.first(k)) ?? d).cg }
        let red = RGBA(r: 0.82, g: 0.2, b: 0.15), main = ink("colorSeries", st.theme("accent1")), kind = n["type"] ?? "line"
        let lo = lo0 ?? least, hi = hi0 ?? most, first = v.firstIndex { $0 != nil }, last = v.lastIndex { $0 != nil }
        /// Свой цвет точки, если его просили
        func mark(_ i: Int, _ x: Double) -> CGColor? {
            if n.flag("high") == true, x == most { return ink("colorHigh", red) }
            if n.flag("low") == true, x == least { return ink("colorLow", red) }
            if n.flag("first") == true, i == first { return ink("colorFirst", red) }
            if n.flag("last") == true, i == last { return ink("colorLast", red) }
            if n.flag("negative") == true, x < 0 { return ink("colorNegative", red) }
            return nil
        }
        g.saveGState()
        defer { g.restoreGState() }
        g.clip(to: r)
        if kind == "line" {
            let q = r.insetBy(dx: 2.5 * z, dy: 2.5 * z), wide = CGFloat(n.dbl("lineWeight") ?? 0.75) * 4 / 3 * z
            func at(_ i: Int, _ x: Double) -> CGPoint { CGPoint(x: v.count > 1 ? q.minX + q.width * CGFloat(i) / CGFloat(v.count - 1) : q.midX, y: hi > lo ? q.maxY - q.height * CGFloat((min(hi, max(lo, x)) - lo) / (hi - lo)) : q.midY) }
            g.setStrokeColor(main); g.setLineWidth(max(1, wide)); g.setLineJoin(.round); g.setLineCap(.round)
            var open = false
            for (i, x) in v.enumerated() {
                guard let y = x else { if n["displayEmptyCellsAs"] != "span" { open = false }; continue }
                if open { g.addLine(to: at(i, y)) } else { g.move(to: at(i, y)); open = true }
            }
            g.strokePath()
            let k = max(1.6, 1.9 * z), dots = n.flag("markers") == true
            for (i, x) in v.enumerated() {
                guard let y = x, let c = mark(i, y) ?? (dots ? ink("colorMarkers", st.theme("accent1")) : nil) else { continue }
                let p = at(i, y)
                g.setFillColor(c); g.fillEllipse(in: CGRect(x: p.x - k, y: p.y - k, width: 2 * k, height: 2 * k))
            }
            return
        }
        let step = r.width / CGFloat(max(1, v.count)), gap = min(2 * z, step * 0.25)
        if kind == "stacked" {
            for (i, x) in v.enumerated() {
                guard let y = x, y != 0 else { continue }
                let h = r.height / 2 - 1
                g.setFillColor(mark(i, y) ?? main)
                g.fill(CGRect(x: r.minX + step * CGFloat(i) + gap / 2, y: y > 0 ? r.midY - h : r.midY, width: max(0.5, step - gap), height: h))
            }
            return
        }
        // Самый низкий столбик тоже должен быть виден
        let base = lo >= 0 ? (lo0 ?? (hi > lo ? lo - (hi - lo) * 0.12 : 0)) : min(0, lo), top = max(hi, lo < 0 ? 0 : hi)
        func y(_ x: Double) -> CGFloat { top > base ? r.maxY - r.height * CGFloat((min(top, max(base, x)) - base) / (top - base)) : r.minY }
        let zero = lo < 0 ? y(0) : r.maxY
        for (i, x) in v.enumerated() {
            guard let q = x else { continue }
            let p = y(q), h = max(q == 0 ? 0 : 1, abs(zero - p))
            g.setFillColor(mark(i, q) ?? main)
            g.fill(CGRect(x: r.minX + step * CGFloat(i) + gap / 2, y: q < 0 ? zero : zero - h, width: max(0.5, step - gap), height: h))
        }
        if n.flag("displayXAxis") == true, lo < 0 { g.setFillColor(ink("colorAxis", .black)); g.fill(CGRect(x: r.minX, y: zero - 0.4, width: r.width, height: 0.8)) }
    }
    /// Те же графики для копии листа: ссылки на прежний лист ведут на новый
    static func twin(_ shell: XNode, _ from: String, _ to: String) -> XNode? {
        let l = groups(shell).map { $0.copy() }
        guard !l.isEmpty else { return nil }
        for g in l { g.walk { x in
            guard x.local == "f", let f = try? Formula.read(x.innerText, Pos(0, 0), loc: false) else { return }
            let t = f.toks.map { k -> Tok in
                switch k {
                case .ref(let s?, let r) where s.lowercased() == from.lowercased(): return .ref(to, r)
                case .area(let s?, let a, let b, let n) where s.lowercased() == from.lowercased(): return .area(to, a, b, n)
                default: return k
                }
            }
            x.kids = [.textNode(Formula.of(t).text(Pos(0, 0), .file))]
        } }
        return ext(l)
    }
    static func ext(_ l: [XNode]) -> XNode { XNode("ext", [(k: "uri", v: uri), (k: "xmlns:x14", v: ns)], [XNode("x14:sparklineGroups", [(k: "xmlns:xm", v: xm)], l)]) }
}

extension Editor {
    /// Группа графиков, в которую входит ячейка: настройки у неё общие
    func sparkAt(_ s: Sheet, _ p: Pos) -> XNode? { Sparks.of(s).first { $0.at == p }?.group }
    var sparkHere: XNode? { sparkAt(sheet, active) }
    /// Правка разметки графиков. Вызывается внутри edit
    private func sparks(_ s: Sheet, _ f: (XNode) -> Void) {
        let n = s.d.shell.copy(), list = n.ensure("extLst")
        let box: XNode
        if let b = list.elements.compactMap({ $0.first("sparklineGroups") }).first { box = b } else { let x = Sparks.ext([]); list.kids.append(x); box = x.kids[0] }
        f(box)
        for g in box.all("sparklineGroup") where Sparks.items(g).isEmpty { box.kids.removeAll { $0 === g } }
        list.kids.removeAll { $0.first("sparklineGroups").map { $0.all("sparklineGroup").isEmpty } ?? false }
        if list.elements.isEmpty { n.remove("extLst") }
        s.d.shell = n; s.d.touch()
    }
    private static func clean(_ box: XNode, _ l: [Area]) {
        for g in box.all("sparklineGroup") { g.first("sparklines")?.kids.removeAll { k in Sparks.place(k).map { a in l.contains { $0.has(a.r0, a.c0) } } ?? false } }
    }
    /// Адрес из поля окна: «A1:B5» или «Лист!A1:B5»
    func readArea(_ t: String) -> (sheet: Sheet, area: Area)? {
        let q = t.trimmingCharacters(in: CharacterSet(charactersIn: "= "))
        return (try? Formula.read(q, Pos(0, 0), loc: true)).flatMap { book.engine.sources($0, sheet, Pos(0, 0)).first }
    }
    /// Возвращает, что не так
    func insertSparks(_ kind: String, _ from: String, _ to: String) -> String? {
        guard let d = readArea(from) else { return T("Не получается прочитать, где данные") }
        guard let t = readArea(to), t.sheet === sheet else { return T("Не получается прочитать, куда поставить графики") }
        let a = d.area, b = t.area, s = sheet
        guard b.count <= 100_000, !a.wholeCols || a.wide == 1 else { return T("Слишком большая область") }
        var l: [(Pos, Area)] = []
        if b.one { l = [(b.start, a)] } else if b.wide == 1, b.high == a.high { l = (0..<b.high).map { (Pos(b.r0 + $0, b.c0), Area(a.r0 + $0, a.c0, a.r0 + $0, a.c1)) } } else if b.high == 1, b.wide == a.wide { l = (0..<b.wide).map { (Pos(b.r0, b.c0 + $0), Area(a.r0, a.c0 + $0, a.r1, a.c0 + $0)) } } else { return T("Мест для графиков должно быть столько же, сколько строк или столбцов с данными") }
        if guarded(s, [b]) { return T("Лист защищён. Снять защиту можно на вкладке «Рецензирование»") }
        edit("Графики в ячейках") {
            sparks(s) { box in
                Editor.clean(box, [b])
                func color(_ k: String, _ v: String) -> XNode { XNode("x14:" + k, [(k: "rgb", v: v)]) }
                let main = "FF" + book.themeColor("accent1").hex, red = "FFD03427", g = XNode("x14:sparklineGroup", kind == "line" ? [] : [(k: "type", v: kind)])
                if kind == "line" { g["lineWeight"] = "1.5" }
                g["displayEmptyCellsAs"] = "gap"
                if kind == "stacked" { g["negative"] = "1" }
                g.kids = [color("colorSeries", main), color("colorNegative", red), color("colorAxis", "FF000000"), color("colorMarkers", main), color("colorFirst", "FFF2994A"), color("colorLast", "FF2F80ED"), color("colorHigh", "FF2E9E4F"), color("colorLow", red),
                          XNode("x14:sparklines", [], l.map { p, q in XNode("x14:sparkline", [], [XNode("xm:f", [], [.textNode(ChartSpec.address(d.sheet, q))]), XNode("xm:sqref", [], [.textNode(p.text)])]) })]
                box.kids.append(g)
            }
        }
        select([b], b.start)
        tab = "insert"
        return nil
    }
    func setSpark(_ name: String, _ f: (XNode) -> Void) {
        let s = sheet, p = active
        guard sparkAt(s, p) != nil else { NSSound.beep(); return }
        if guarded(s, [Area(p)]) { return }
        edit(name) { sparks(s) { box in if let g = box.all("sparklineGroup").first(where: { Sparks.items($0).contains { Sparks.place($0)?.start == p } }) { f(g) } } }
    }
    func sparkFlag(_ k: String) { setSpark("Точки графика") { $0[k] = $0.flag(k) == true ? nil : "1" } }
    static func sparkInk(_ k: String) -> String { "color" + k.prefix(1).uppercased() + k.dropFirst() }
    /// Точка получает свой цвет и сразу выделяется
    func sparkTone(_ k: String, _ hex: String) {
        let order = ["colorSeries", "colorNegative", "colorAxis", "colorMarkers", "colorFirst", "colorLast", "colorHigh", "colorLow", "f", "sparklines"], name = Editor.sparkInk(k)
        setSpark("Цвет точек") { g in
            g[k] = "1"
            g.ensure("x14:" + name, before: Array(order.drop { $0 != name }.dropFirst())).attrs = [(k: "rgb", v: "FF" + hex)]
        }
    }
    func sparkKind(_ k: String) { setSpark("Вид графика") { $0["type"] = k == "line" ? nil : k } }
    func sparkColor(_ c: ColorSpec?) {
        guard let q = c else { return }
        let h = "FF" + book.rgb(q).hex
        setSpark("Цвет графика") { g in
            // Точки, которым дали свой цвет, его сохраняют
            let same = g.first("colorMarkers")?["rgb"] == g.first("colorSeries")?["rgb"]
            for k in same ? ["colorSeries", "colorMarkers"] : ["colorSeries"] { g.first(k)?.attrs = [(k: "rgb", v: h)] }
        }
    }
    /// Общая шкала: графики группы можно сравнивать между собой по высоте
    func sparkScale() { setSpark("Шкала графиков") { g in let on = g["maxAxisType"] == "group"; g["minAxisType"] = on ? nil : "group"; g["maxAxisType"] = on ? nil : "group" } }
    func dropSparks() {
        let s = sheet, l = sel
        guard Sparks.of(s).contains(where: { k in l.contains { $0.has(k.at.r, k.at.c) } }) else { note = T("В выделенных ячейках графиков нет"); NSSound.beep(); return }
        if guarded(s, l) { return }
        edit("Убрать графики") { sparks(s) { Editor.clean($0, l) } }
    }
    /// Что предложить в окне: строки с числами из выделенного и соседний столбец справа
    func sparkGuess() -> (from: String, to: String) {
        var a = area.one ? block(active) : area
        let d = sheet.d
        if let u = d.used, let q = a.cut(u) { a = q }
        if headed(a) { a.r0 += 1 }
        func number(_ c: Int) -> Bool {
            var n = 0, all = 0
            for r in a.r0...min(a.r1, a.r0 + 40) { if let x = d.cell(r, c), !x.v.isEmpty { all += 1; if x.v.number != nil, x.v.string == nil, !NumFmt.of(book.styles.look(Int(x.s)).code).isDate { n += 1 } } }
            return n > 0 && n * 2 >= all
        }
        while a.c0 < a.c1, !number(a.c0) { a.c0 += 1 }
        while a.c1 > a.c0, !number(a.c1) { a.c1 -= 1 }
        let right = min(maxCol - 1, max(a.c1, area.one ? block(active).c1 : area.c1) + 1)
        // Один столбец чисел — один график
        let to = a.wide == 1 ? Area(Pos(a.r0, right)) : Area(a.r0, right, a.r1, right)
        return (from: a.text, to: to.text)
    }
}

struct SparkView: View {
    let e: Editor, close: () -> Void
    @State private var kind: String
    @State private var from: String
    @State private var to: String
    @State private var wrong = ""
    init(e: Editor, kind: String, close: @escaping () -> Void) {
        self.e = e; self.close = close
        let g = e.sparkGuess()
        _kind = State(initialValue: kind); _from = State(initialValue: g.from); _to = State(initialValue: g.to)
    }
    static func open(_ e: Editor, _ kind: String) { Modal.show(e, 400) { shut in SparkView(e: e, kind: kind, close: shut) } }
    static let kinds: [(id: String, title: String)] = [("line", "Линия"), ("column", "Столбики"), ("stacked", "Плюс и минус")]
    var body: some View {
        VStack(alignment: .leading, spacing: 11) {
            HStack { Sym("chart.xyaxis.line").foregroundColor(Tint.teal); Text(T("Графики в ячейках")).font(.system(size: 14, weight: .bold)) }
            Picker("", selection: $kind) { ForEach(SparkView.kinds, id: \.id) { k in Text(T(k.title)).tag(k.id) } }.pickerStyle(.segmented).labelsHidden()
            HStack { Text(T("Данные")).frame(width: 90, alignment: .leading); TextField("B2:G10", text: $from).textFieldStyle(.roundedBorder) }
            HStack { Text(T("Куда поставить")).frame(width: 90, alignment: .leading); TextField("H2:H10", text: $to).textFieldStyle(.roundedBorder) }
            Text(T("Одна строка данных — один график рядом с ней.")).font(.system(size: 11)).foregroundColor(.secondary)
            Text(wrong.isEmpty ? " " : wrong).font(.system(size: 11)).foregroundColor(Tint.red).fixedSize(horizontal: false, vertical: true)
            HStack { Spacer(); Button(T("Отмена")) { close() }.keyboardShortcut(.cancelAction); Button(T("Вставить")) { if let w = e.insertSparks(kind, from, to) { wrong = w } else { close() } }.keyboardShortcut(.defaultAction) }
        }.font(.system(size: 12)).padding(16).frame(width: 400)
    }
}

/// Настройки графика выделенной ячейки
struct SparkGroup: View {
    @ObservedObject var e: Editor
    init(e: Editor) { self.e = e }
    var body: some View {
        if let g = e.sparkHere {
            let kind = g["type"] ?? "line"
            Group2(title: T("Этот график")) {
                VStack(alignment: .leading, spacing: 0) {
                    Small(icon: "chart.xyaxis.line", help: T("Линия"), on: kind == "line", text: T("Линия"), tint: Tint.teal) { e.sparkKind("line") }
                    Small(icon: "chart.bar.fill", help: T("Столбики"), on: kind == "column", text: T("Столбики"), tint: Tint.teal) { e.sparkKind("column") }
                    Small(icon: "plusminus", help: T("Плюс и минус"), on: kind == "stacked", text: T("Плюс и минус"), tint: Tint.teal) { e.sparkKind("stacked") }
                }
                VStack(alignment: .leading, spacing: 0) {
                    ColorButton(e: e, icon: "paintbrush.fill", help: T("Цвет графика"), text: T("Цвет"), key: "spark", first: .theme("accent1", mod: 100, off: 0)) { e.sparkColor($0) }
                    Drop(icon: "circle.hexagongrid.fill", text: T("Точки и цвета"), help: T("Какие точки выделить и каким цветом"), tint: Tint.orange) { SparkDots(e: e, line: kind == "line") }
                    Small(icon: "ruler", help: T("Одна шкала на все графики группы: их можно сравнивать по высоте"), on: g["maxAxisType"] == "group", text: T("Общая шкала"), tint: Tint.blue) { e.sparkScale() }
                }
                Big(icon: "trash", title: T("Убрать"), tint: Tint.red) { e.dropSparks() }
            }
        }
    }
}

/// Точки графика: у каждой свой цвет. Панель остаётся открытой, правка видна сразу
private struct SparkDots: View {
    @ObservedObject var e: Editor
    let line: Bool
    init(e: Editor, line: Bool) { self.e = e; self.line = line }
    private static let points: [(id: String, title: String, icon: String)] = [("high", "Наибольшая", "arrow.up.to.line"), ("low", "Наименьшая", "arrow.down.to.line"), ("first", "Первая", "arrow.left.to.line"), ("last", "Последняя", "arrow.right.to.line"), ("negative", "Ниже нуля", "minus"), ("markers", "Все точки", "circle.grid.2x1.fill")]
    static let tones = ["D03427", "F2994A", "F2C94C", "2E9E4F", "17A2B8", "2F80ED", "9B51E0", "404040"]
    private struct Line: View {
        let e: Editor, p: (id: String, title: String, icon: String), on: Bool, now: String
        @State private var more = false
        private func dot(_ h: String) -> some View {
            let mine = on && h == now
            return Button { e.sparkTone(p.id, h) } label: {
                Circle().fill(Color(nsColor: (RGBA(hex: h) ?? .black).ns)).frame(width: 15, height: 15).padding(3)
                    .overlay(Circle().stroke(mine ? Color.primary : Color.clear, lineWidth: 1.5)).contentShape(Rectangle())
            }.buttonStyle(.plain)
        }
        var body: some View {
            HStack(spacing: 2) {
                Toggle(isOn: Binding(get: { on }, set: { _ in e.sparkFlag(p.id) })) { HStack(spacing: 5) { Sym(p.icon).frame(width: 18).foregroundColor(on ? Color(nsColor: (RGBA(hex: now) ?? .black).ns) : .secondary); Text(T(p.title)).font(.system(size: 12)) } }.toggleStyle(.checkbox).frame(width: 138, alignment: .leading)
                ForEach(SparkDots.tones, id: \.self) { dot($0) }
                if !SparkDots.tones.contains(now) { dot(now) }
                Button { more = true } label: { Image(systemName: "ellipsis.circle").font(.system(size: 13)).foregroundColor(.secondary).padding(3) }.buttonStyle(.plain).help(T("Другой цвет"))
                    .popover(isPresented: $more, arrowEdge: .trailing) { Palette(e: e, none: nil) { c in if let q = c { e.sparkTone(p.id, e.book.rgb(q).hex) } } }
            }.frame(height: 26)
        }
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            DropTitle(T("Щёлкните цвет — точка выделится им"))
            if let g = e.sparkHere {
                ForEach(SparkDots.points.filter { $0.id != "markers" || line }, id: \.id) { p in Line(e: e, p: p, on: g.flag(p.id) == true, now: (e.book.styles.color(g.first(Editor.sparkInk(p.id))) ?? .black).hex) }
            }
        }.padding(.trailing, 6)
    }
}
