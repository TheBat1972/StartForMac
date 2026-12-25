// Настройки диаграммы справа от листа: данные, ряды, оси, вид. Открываются вместе с выделением диаграммы.
import AppKit
import SwiftUI

/// Число или «Авто»: пустое поле возвращает решение программе
private struct AutoField: View {
    let title: String, value: Double?, set: (Double?) -> Void
    @State private var text: String
    init(_ t: String, _ v: Double?, _ f: @escaping (Double?) -> Void) { title = t; value = v; set = f; _text = State(initialValue: v.map { NumFmt.general($0) } ?? "") }
    private func done() {
        let t = text.filter { !$0.isWhitespace }.replacingOccurrences(of: ",", with: ".")
        if t.isEmpty { if value != nil { set(nil) } } else if let v = Double(t) { if v != value { set(v) } } else { text = value.map { NumFmt.general($0) } ?? ""; NSSound.beep() }
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.system(size: 10.5)).foregroundColor(.secondary)
            TextField(T("Авто"), text: $text).textFieldStyle(.roundedBorder).font(.system(size: 11.5)).onSubmit { done() }
        }
    }
}
private struct LineField: View {
    let hint: String, value: String, set: (String) -> Void
    @State private var text: String
    init(_ h: String, _ v: String, _ f: @escaping (String) -> Void) { hint = h; value = v; set = f; _text = State(initialValue: v) }
    var body: some View { TextField(hint, text: $text).textFieldStyle(.roundedBorder).font(.system(size: 11.5)).onSubmit { if text != value { set(text) } } }
}

struct ChartPane: View {
    @ObservedObject var e: Editor
    @State private var closed: Set<String> = Set((Habit.text("chart.closed") ?? "").components(separatedBy: ",").filter { !$0.isEmpty })
    init(e: Editor) { self.e = e }

    private func part<V: View>(_ id: String, _ title: String, _ icon: String, _ tint: Color, @ViewBuilder _ make: () -> V) -> some View {
        let open = !closed.contains(id)
        return VStack(alignment: .leading, spacing: 8) {
            Button { if open { closed.insert(id) } else { closed.remove(id) }; Habit.set("chart.closed", closed.sorted().joined(separator: ",")) } label: {
                HStack(spacing: 7) { Sym(icon).foregroundColor(tint).frame(width: 18); Text(title).font(.system(size: 12, weight: .semibold)); Spacer(); Image(systemName: open ? "chevron.down" : "chevron.right").font(.system(size: 8.5, weight: .bold)).foregroundColor(.secondary) }.contentShape(Rectangle())
            }.buttonStyle(.plain)
            if open { make() }
        }.padding(10).background(RoundedRectangle(cornerRadius: 9).fill(Theme.card)).overlay(RoundedRectangle(cornerRadius: 9).stroke(Theme.line, lineWidth: 0.75))
    }

    // MARK: Данные

    private func address() -> String { e.chartSource.map { q in q.areas.map { (q.sheet === e.sheet ? "" : q.sheet.name + "!") + $0.text }.joined(separator: "; ") } ?? "" }
    private func source(_ t0: String) {
        var home = e.sheet, l: [Area] = []
        for p in t0.components(separatedBy: CharacterSet(charactersIn: ";,")) {
            var t = p.trimmingCharacters(in: .whitespaces)
            if t.isEmpty { continue }
            if let i = t.lastIndex(of: "!") { let n = t[..<i].trimmingCharacters(in: CharacterSet(charactersIn: "' ")); guard let s = e.book.sheet(n) else { bad(t0); return }; home = s; t = String(t[t.index(after: i)...]) }
            guard let a = Area(t.uppercased()) else { bad(t0); return }
            l.append(home.d.used.flatMap { a.cut($0) } ?? a)
        }
        guard !l.isEmpty else { bad(t0); return }
        e.setChartSource(home, l, across: nil, group: true)
    }
    private func bad(_ t: String) { e.note = Tf("Не понятна область «%@»", t); NSSound.beep() }
    @ViewBuilder private var data: some View {
        let q = e.chartSource, f = e.chartFold, now = address()
        LineField("A1:D10", now) { source($0) }.id("d" + now).help(T("Из каких ячеек собрана диаграмма. Впишите другую область и нажмите ⏎"))
        Text(T("Несколько областей — через точку с запятой: B1:B32; G1:G32")).font(.system(size: 10.5)).foregroundColor(.secondary).fixedSize(horizontal: false, vertical: true)
        if let x = f {
            Toggle(T("Складывать одинаковые подписи"), isOn: Binding(get: { true }, set: { _ in e.setChartSource(x.fold.home, q?.areas ?? [], across: false, group: false) })).font(.system(size: 11.5))
            HStack { Text(T("Порядок")).font(.system(size: 11.5)); Spacer(); Picker("", selection: Binding(get: { x.fold.sort.rawValue }, set: { v in e.setFold("Порядок") { $0.sort = FoldSort(rawValue: v) ?? .none } })) { Text(T("Как в таблице")).tag(""); Text(T("Сначала большие")).tag("desc"); Text(T("Сначала маленькие")).tag("asc"); Text(T("По алфавиту")).tag("name") }.labelsHidden().fixedSize() }
        } else if let x = q {
            if !x.across { Button(T("Сложить одинаковые подписи")) { e.setChartSource(x.sheet, x.areas, across: false, group: true) }.controlSize(.small) }
            if x.areas.count == 1 { Button(T("Поменять местами строки и столбцы")) { e.setChartSource(x.sheet, x.areas, across: !x.across, group: false) }.controlSize(.small) }
        }
    }

    // MARK: Ряды

    @ViewBuilder private func rows(_ l: [SeriesLook], _ kind: ChartKind) -> some View {
        let f = e.chartFold?.fold, mixed = kind.mixable
        ForEach(l) { s in
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 6) {
                    if !kind.round { Swatch(e: e, hex: s.color) { h in var x = s; x.color = h; e.setSeries(x, l) } }
                    LineField(T("Имя ряда"), s.name) { v in var x = s; x.name = v; e.setSeries(x, l) }.id("n\(s.id)" + s.name)
                    if l.count > 1 { Button { e.dropSeries(s.id) } label: { Sym("trash").foregroundColor(Tint.red) }.buttonStyle(.plain).help(T("Убрать ряд")) }
                }
                HStack(spacing: 6) {
                    if let c = f?.cols, c.indices.contains(s.id) {
                        Picker("", selection: Binding(get: { c[s.id].fn }, set: { v in e.setFold("Как складывать") { $0.cols[s.id].fn = v } })) { ForEach(FoldFn.allCases, id: \.self) { Text(T($0.title)).tag($0) } }.labelsHidden().fixedSize().help(T("Как складывать одинаковые"))
                    }
                    if mixed {
                        Picker("", selection: Binding(get: { s.plot }, set: { v in var x = s; x.plot = v; e.setSeries(x, l) })) { Text(T("Столбцы")).tag("barChart"); Text(T("Линия")).tag("lineChart"); Text(T("Область")).tag("areaChart") }.labelsHidden().fixedSize()
                    }
                }
                if mixed, l.count > 1 { Toggle(T("На второй шкале, справа"), isOn: Binding(get: { s.second }, set: { v in var x = s; x.second = v; e.setSeries(x, l) })).font(.system(size: 11)) }
                if s.plot == "lineChart" {
                    HStack(spacing: 12) {
                        Toggle(T("Точки"), isOn: Binding(get: { s.dots }, set: { v in var x = s; x.dots = v; e.setSeries(x, l) }))
                        Toggle(T("Плавная"), isOn: Binding(get: { s.smooth }, set: { v in var x = s; x.smooth = v; e.setSeries(x, l) }))
                        Stepper(value: Binding(get: { s.line }, set: { v in var x = s; x.line = v; e.setSeries(x, l) }), in: 0.5...10, step: 0.5) { Text(NumFmt.general(s.line) + " " + T("пт")) }
                    }.font(.system(size: 11))
                }
            }
            if s.id < l.count - 1 { Rectangle().fill(Theme.line).frame(height: 1) }
        }
    }

    @ViewBuilder private var tones: some View {
        ForEach(Array(e.chartTones.enumerated()), id: \.offset) { q in
            HStack(spacing: 8) { Swatch(e: e, hex: q.element.hex) { e.setTone(q.offset, $0) }; Text(q.element.name).font(.system(size: 11.5)).lineLimit(1); Spacer(minLength: 0) }
        }
    }

    // MARK: Каскад и распределение

    @ViewBuilder private func totals(_ x: ChartSpec) -> some View {
        let l = x.list.first?.cats.flatMap { ChartFeed(book: e.book, sheet: e.sheet).words($0) } ?? []
        Text(T("Отметьте столбцы, которые показывают итог: они растут от нуля")).font(.system(size: 10.5)).foregroundColor(.secondary).fixedSize(horizontal: false, vertical: true)
        ForEach(Array(l.prefix(60).enumerated()), id: \.offset) { q in
            Toggle(q.element.isEmpty ? String(q.offset + 1) : q.element, isOn: Binding(get: { x.totals.contains(q.offset) }, set: { e.setTotals(q.offset, $0) })).font(.system(size: 11.5))
        }
    }
    @ViewBuilder private func bins(_ x: ChartSpec) -> some View {
        AutoField(T("Сколько столбцов"), x.bins.map { Double($0) }) { v in e.setBins(count: v.map { Int($0) }, size: nil) }.id("n\(x.bins ?? 0)")
        AutoField(T("Ширина интервала"), x.step) { v in e.setBins(count: nil, size: v) }.id("w\(x.step ?? 0)")
    }

    // MARK: Оси

    private func bind<V>(_ side: AxisSide, _ l: AxisLook, _ k: WritableKeyPath<AxisLook, V>) -> Binding<V> { Binding(get: { l[keyPath: k] }, set: { v in var x = l; x[keyPath: k] = v; e.setAxis(side, x) }) }
    @ViewBuilder private func axis(_ side: AxisSide, _ l: AxisLook) -> some View {
        HStack(spacing: 14) { Toggle(T("Показывать"), isOn: bind(side, l, \.shown)); if side != .second { Toggle(T("Линии сетки"), isOn: bind(side, l, \.grid)) } }.font(.system(size: 11.5))
        LineField(T("Название оси"), l.title) { v in var x = l; x.title = v; e.setAxis(side, x) }.id("t\(side)" + l.title)
        if l.numeric {
            HStack(spacing: 6) {
                AutoField(T("От"), l.low) { v in var x = l; x.low = v; e.setAxis(side, x) }.id("a\(String(describing: l.low))")
                AutoField(T("До"), l.high) { v in var x = l; x.high = v; e.setAxis(side, x) }.id("b\(String(describing: l.high))")
                AutoField(T("Шаг"), l.step) { v in var x = l; x.step = v; e.setAxis(side, x) }.id("c\(String(describing: l.step))")
            }
            HStack { Text(T("Масштаб")).font(.system(size: 11.5)); Spacer(); Picker("", selection: bind(side, l, \.unit)) { ForEach(AxisLook.units, id: \.id) { Text(T($0.title)).tag($0.id) } }.labelsHidden().fixedSize() }
            HStack { Text(T("Числа")).font(.system(size: 11.5)); Spacer(); Picker("", selection: bind(side, l, \.code)) { ForEach(AxisLook.codes, id: \.id) { Text(T($0.title)).tag($0.id) }; if !AxisLook.codes.contains(where: { $0.id == l.code }) { Text(l.code).tag(l.code) } }.labelsHidden().fixedSize() }
        } else { Toggle(T("В обратном порядке"), isOn: bind(side, l, \.reversed)).font(.system(size: 11.5)) }
    }

    // MARK: Вид

    @ViewBuilder private func look(_ t: XNode, _ kind: ChartKind) -> some View {
        let z = ChartSpec.size(t) ?? 9, gap = ChartSpec.plotsOf(t).first { $0.local.hasPrefix("bar") }.map { $0.first("gapWidth")?.dbl("val") ?? 150 }, sp = t.first("spPr"), st = e.book.styles
        let fill = sp?.first("noFill") != nil ? nil : (DrawInk.fill(sp, st) ?? .white).hex, rim = sp?.first("ln") == nil || sp?.first("ln")?.first("noFill") == nil
        HStack { Text(T("Размер букв")).font(.system(size: 11.5)); Spacer(); Stepper(value: Binding(get: { z }, set: { e.setChartSize($0) }), in: 5...40, step: 1) { Text(NumFmt.general(z)).font(.system(size: 12, weight: .semibold).monospacedDigit()) } }
        if kind.solid, !kind.sheetlike {
            let d = t.at("chart/view3D/depthPercent")?.dbl("val") ?? 100
            Slide2(title: T("Толщина"), value: min(400, d), range: 20...400) { e.setChartDepth($0) }.id("d\(d)").help(T("100% — бруски квадратные"))
        }
        if let g = gap { Slide2(title: T("Просвет между столбцами"), value: g, range: 0...300) { e.setChartGap($0) }.id("g\(g)") }
        Shade(title: T("Фон"), hex: Binding(get: { fill }, set: { e.setChartBack($0, rim: rim) }), start: "FFFFFF")
        Toggle(T("Рамка"), isOn: Binding(get: { rim }, set: { e.setChartBack(fill, rim: $0) })).font(.system(size: 11.5))
    }
    /// Ползунок записывает правку, когда его отпустили: одно движение — один шаг отмены
    private struct Slide2: View {
        let title: String, value: Double, range: ClosedRange<Double>, set: (Double) -> Void
        @State private var now: Double
        init(title: String, value: Double, range: ClosedRange<Double>, set: @escaping (Double) -> Void) { self.title = title; self.value = value; self.range = range; self.set = set; _now = State(initialValue: value) }
        var body: some View {
            VStack(alignment: .leading, spacing: 2) {
                HStack { Text(title).font(.system(size: 11.5)); Spacer(); Text(String(Int(now)) + "%").font(.system(size: 11).monospacedDigit()).foregroundColor(.secondary) }
                Slider(value: $now, in: range) { on in if !on, now != value { set(now) } }.controlSize(.small)
            }
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Sym("chart.bar.xaxis").foregroundColor(Tint.green); Text(T("Настройка диаграммы")).font(.system(size: 12.5, weight: .semibold)); Spacer()
                Button { Habit.set("chart.pane", false); e.objectWillChange.send() } label: { Image(systemName: "xmark").font(.system(size: 10, weight: .bold)).foregroundColor(.secondary) }.buttonStyle(.plain).help(T("Закрыть"))
            }.padding(.horizontal, 12).frame(height: 36)
            Rectangle().fill(Theme.line).frame(height: 1)
            if let t = e.art?.tree, let q = e.chartSpec {
                let l = ChartSpec.series(t, ChartFeed(book: e.book, sheet: e.sheet)), v = ChartSpec.axis(t, .value).map { ChartSpec.look($0) }, w = ChartSpec.axis(t, .second).map { ChartSpec.look($0) }, b = ChartSpec.axis(t, .base).map { ChartSpec.look($0) }
                ScrollView {
                    VStack(spacing: 9) {
                        if let v = e.chartPivot {
                            part("data", T("Данные"), "tablecells.badge.ellipsis", Tint.teal) { Text(Tf("Берутся из сводной «%@». Состав меняется на вкладке «Поля».", v.pivot.name)).font(.system(size: 11.5)).foregroundColor(.secondary).fixedSize(horizontal: false, vertical: true) }
                        } else if q.simple { part("data", T("Данные"), "tablecells", Tint.blue) { data } }
                        if !l.isEmpty { part("rows", T("Ряды"), "square.stack.3d.up.fill", Tint.violet) { rows(l, q.spec.kind) } }
                        if q.spec.kind.round || q.spec.kind.ex { part("tones", T("Цвета"), "paintbrush.pointed.fill", Tint.pink) { tones } }
                        if q.spec.kind == .waterfall { part("totals", T("Итоги"), "equal.square.fill", Tint.green) { totals(q.spec) } }
                        if q.spec.kind == .map { part("map", T("Карта"), "map.fill", Tint.green) { MapSettings(e: e, now: ChartX.series(t).first?.at("layoutPr/geography")?["viewedRegionType"] ?? "") } }
                        if q.spec.kind == .histogram { part("bins", T("Интервалы"), "chart.bar.fill", Tint.green) { bins(q.spec) } }
                        if let x = v { part("value", T("Ось значений"), "ruler.fill", Tint.orange) { axis(.value, x) } }
                        if let x = w { part("second", T("Вторая шкала"), "ruler", Tint.pink) { axis(.second, x) } }
                        if let x = b { part("base", T(x.numeric ? "Ось X" : "Ось подписей"), "textformat.abc", Tint.teal) { axis(.base, x) } }
                        part("look", T("Вид"), "paintpalette.fill", Tint.red) { look(t, q.spec.kind) }
                    }.padding(10)
                }
            }
        }.frame(width: 286).background(Theme.side)
    }
}
