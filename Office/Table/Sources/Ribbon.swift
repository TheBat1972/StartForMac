// Лента: на «Главной» всегда буквы, выравнивание и формат чисел. Цвета и поля для чисел — как в «Документе».
import AppKit
import SwiftUI

// MARK: - Цвет

struct Palette: View {
    @ObservedObject var e: Editor
    var none: String?
    let pick: (ColorSpec?) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var custom = Color.blue
    private static let base = ["bg1", "tx1", "bg2", "tx2", "accent1", "accent2", "accent3", "accent4", "accent5", "accent6"]
    private static let standard = ["C00000", "FF0000", "FFC000", "FFFF00", "92D050", "00B050", "00B0F0", "0070C0", "002060", "7030A0"]
    init(e: Editor, none: String? = nil, pick: @escaping (ColorSpec?) -> Void) { self.e = e; self.none = none; self.pick = pick }

    private func rows() -> [[ColorSpec]] {
        var out: [[ColorSpec]] = []
        for r in 0..<6 {
            var line: [ColorSpec] = []
            for n in Palette.base {
                let l = e.book.themeColor(n).hsl.l
                let v: (Int, Int)
                if r == 0 { v = (100, 0) }
                else if l > 0.9 { v = ([95, 85, 75, 65, 50][r - 1], 0) }
                else if l < 0.1 { v = [(50, 50), (65, 35), (75, 25), (85, 15), (95, 5)][r - 1] }
                else { v = [(20, 80), (40, 60), (60, 40), (75, 0), (50, 0)][r - 1] }
                line.append(.theme(n, mod: v.0, off: v.1))
            }
            out.append(line)
        }
        return out
    }
    private func cell(_ s: ColorSpec) -> some View {
        Button { pick(s); dismiss() } label: {
            RoundedRectangle(cornerRadius: 3).fill(Color(nsColor: e.book.rgb(s).ns)).overlay(RoundedRectangle(cornerRadius: 3).stroke(Theme.line)).frame(width: 20, height: 18)
        }.buttonStyle(.plain)
    }
    var body: some View {
        let list = rows()
        VStack(alignment: .leading, spacing: 6) {
            Text(T("Цвета темы")).font(.system(size: 11, weight: .semibold))
            ForEach(0..<list.count, id: \.self) { r in HStack(spacing: 4) { ForEach(0..<list[r].count, id: \.self) { i in cell(list[r][i]) } } }
            Text(T("Стандартные цвета")).font(.system(size: 11, weight: .semibold)).padding(.top, 2)
            HStack(spacing: 4) { ForEach(Palette.standard, id: \.self) { h in cell(.rgb(h)) } }
            Divider()
            HStack(spacing: 6) {
                if let n = none { Button(n) { pick(nil); dismiss() }.fixedSize() }
                Spacer(minLength: 0)
                ColorPicker("", selection: $custom, supportsOpacity: false).labelsHidden().help(T("Другой цвет"))
                Button(T("Применить")) {
                    if let c = NSColor(custom).usingColorSpace(.sRGB) { pick(.rgb(RGBA(r: Double(c.redComponent), g: Double(c.greenComponent), b: Double(c.blueComponent)).hex)) }
                    dismiss()
                }.fixedSize()
            }.controlSize(.small)
        }.padding(12)
    }
}

/// Слева значок применяет последний цвет, справа стрелка открывает палитру
struct ColorButton: View {
    @ObservedObject var e: Editor
    let icon: String, help: String, none: String?, text: String?, key: String
    let pick: (ColorSpec?) -> Void
    @State private var last: ColorSpec
    @State private var open = false
    init(e: Editor, icon: String, help: String, none: String? = nil, text: String? = nil, key: String, first: ColorSpec, pick: @escaping (ColorSpec?) -> Void) {
        self.e = e; self.icon = icon; self.help = help; self.none = none; self.text = text; self.key = key; self.pick = pick
        _last = State(initialValue: Habit.color("last." + key) ?? first)
    }
    var body: some View {
        HStack(spacing: 0) {
            Button { pick(last) } label: {
                HStack(spacing: 5) {
                    VStack(spacing: 1) { Image(systemName: icon).font(.system(size: 12)).frame(height: 14); Rectangle().fill(Color(nsColor: e.book.rgb(last).ns)).frame(width: 16, height: 3) }.frame(width: 20)
                    if let t = text { Text(t).font(.system(size: 11.5)) }
                }.padding(.horizontal, 2).frame(height: 23)
            }.buttonStyle(RibbonButton()).help(help)
            Button { open = true } label: { Image(systemName: "chevron.down").font(.system(size: 7, weight: .bold)).frame(width: 12, height: 23) }
                .buttonStyle(RibbonButton())
                .popover(isPresented: $open, arrowEdge: .bottom) { Palette(e: e, none: none) { c in if let c = c { last = c; Habit.set("last." + key, c) }; pick(c) } }
        }
    }
}

struct NumberField: NSViewRepresentable {
    let value: Double
    var digits = 2
    let set: (Double) -> Void
    init(value: Double, digits: Int = 2, set: @escaping (Double) -> Void) { self.value = value; self.digits = digits; self.set = set }
    func makeCoordinator() -> C { C(self) }
    final class C: NSObject, NSTextFieldDelegate {
        var p: NumberField
        init(_ p: NumberField) { self.p = p }
        @objc func enter(_ f: NSTextField) {
            guard let v = Double(f.stringValue.replacingOccurrences(of: ",", with: ".").trimmingCharacters(in: .whitespaces)) else { f.stringValue = p.text; return }
            if abs(v - p.value) > 0.0005 { p.set(v) }
        }
        func controlTextDidEndEditing(_ n: Notification) { if let f = n.object as? NSTextField { enter(f) } }
    }
    var text: String { let s = String(format: "%.\(digits)f", value); return Loc.english ? s : s.replacingOccurrences(of: ".", with: ",") }
    func makeNSView(context: Context) -> NSTextField {
        let f = NSTextField(string: text)
        f.controlSize = .small; f.font = .systemFont(ofSize: 11); f.bezelStyle = .roundedBezel
        f.target = context.coordinator; f.action = #selector(C.enter(_:)); f.delegate = context.coordinator
        return f
    }
    func updateNSView(_ f: NSTextField, context: Context) { context.coordinator.p = self; if f.currentEditor() == nil, f.stringValue != text { f.stringValue = text } }
}

// MARK: - Лента

struct Ribbon: View {
    @ObservedObject var e: Editor
    @State private var gallery = false
    init(e: Editor) { self.e = e }
    private var special: [(String, String)] {
        switch e.art?.kind { case .chart: return [("chart", "Диаграмма")]; case .picture: return [("object", "Рисунок")]; case .shape: return [("object", "Фигура")]; default: return [] }
    }
    private var tabs: [(String, String)] { [("home", "Главная"), ("insert", "Вставка"), ("draw", "Рисование"), ("data", "Данные"), ("formulas", "Формулы"), ("review", "Рецензирование"), ("view", "Вид")] + special }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 2) {
                Small(icon: "square.and.arrow.down", help: T("Сохранить"), tint: Tint.blue) { Actions.save(e) }
                Small(icon: "arrow.uturn.backward", help: T("Отменить")) { Actions.undo(e) }
                Small(icon: "arrow.uturn.forward", help: T("Вернуть")) { Actions.redo(e) }
                Rectangle().fill(Theme.line).frame(width: 1, height: 18).padding(.horizontal, 5)
                ForEach(tabs, id: \.0) { t in tabButton(t.0, t.1) }
                Spacer(minLength: 8)
            }.padding(.horizontal, 10).padding(.top, 4)
            Rectangle().fill(Theme.line).frame(height: 1)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    switch e.tab {
                    case "insert": inserts
                    case "draw": DrawTab(e: e)
                    case "chart": ChartTab(e: e).id(e.artID)
                    case "object": ObjectTab(e: e)
                    case "review": ReviewTab(e: e)
                    case "data": data
                    case "formulas": formulas
                    case "view": view
                    default: home
                    }
                }.padding(.horizontal, 8).padding(.vertical, 6).fixedSize()
            }.frame(maxWidth: .infinity, alignment: .leading).frame(height: 101)
            Rectangle().fill(Theme.line).frame(height: 1)
        }.background(Theme.bar)
    }
    private func tabButton(_ id: String, _ title: String) -> some View {
        let on = e.tab == id
        return Button { e.tab = id } label: {
            VStack(spacing: 3) {
                Text(T(title)).font(.system(size: 12.5, weight: on ? .semibold : .regular)).foregroundColor(on ? Tint.green : .primary)
                Capsule().fill(on ? Tint.green : Color.clear).frame(height: 2.5)
            }.padding(.horizontal, 10).padding(.top, 5).fixedSize()
        }.buttonStyle(RibbonButton(tint: Tint.green))
    }

    // MARK: Главная

    @ViewBuilder private var home: some View {
        Group2(title: T("Буфер обмена")) {
            Big(icon: "doc.on.clipboard", title: T("Вставить"), tint: Tint.blue) { Actions.paste(e) }
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 0) {
                    Small(icon: "scissors", help: T("Вырезать"), tint: Tint.blue) { e.take(cut: true) }
                    Small(icon: "doc.on.doc", help: T("Копировать"), tint: Tint.blue) { e.take() }
                }
                Drop(icon: "list.clipboard", text: nil, help: T("Вставить особо"), tint: Tint.blue) {
                    DropTitle(T("Вставить только"))
                    ForEach([("values", "Значения", "textformat.123"), ("formulas", "Формулы", "function"), ("formats", "Оформление", "paintbrush"), ("flip", "Строки как столбцы", "arrow.triangle.swap")], id: \.0) { k in
                        DropRow(title: T(k.1), tint: Tint.blue, action: { e.paste(k.0 == "values" ? .values : (k.0 == "formulas" ? .formulas : (k.0 == "formats" ? .formats : .flip))) }) { Sym(k.2).frame(width: 22) }
                    }
                }
                Small(icon: "paintbrush.fill", help: T("Формат по образцу"), on: e.painter != nil, tint: Tint.violet) { e.pickFormat() }
            }
        }
        letters
        placing
        numbers
        Group2(title: T("Оформление")) { CondMenu(e: e) }
        cells
        Group2(title: T("Правка")) {
            Drop(icon: "sum", text: T("Автосумма"), help: T("Автосумма"), tint: Tint.green) { TotalRows(e: e) }
            VStack(alignment: .leading, spacing: 0) {
                Small(icon: "arrow.down.to.line", help: T("Заполнить вниз"), text: T("Заполнить вниз"), tint: Tint.teal) { e.fillDown(false) }
                Small(icon: "eraser", help: T("Очистить"), text: T("Очистить"), tint: Tint.pink) { e.clear() }
                Small(icon: "magnifyingglass", help: T("Найти и заменить…"), text: T("Найти"), tint: Tint.blue) { FindPanel.open(e) }
            }
        }
    }
    private var letters: some View {
        let s = e.state
        return Group2(title: T("Шрифт")) {
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 4) {
                    FontPicker(e: e, current: s.font).frame(width: 160, height: 23)
                    Combo(value: s.size, items: ["8", "9", "10", "11", "12", "14", "16", "18", "20", "22", "24", "26", "28", "36", "48", "72"]) { v in if let d = Double(v.replacingOccurrences(of: ",", with: ".")) { e.size(d) } }.frame(width: 58, height: 22)
                    Small(icon: "textformat.size.larger", help: T("Увеличить размер шрифта"), tint: Tint.blue) { e.grow(1) }
                    Small(icon: "textformat.size.smaller", help: T("Уменьшить размер шрифта"), tint: Tint.blue) { e.grow(-1) }
                }
                HStack(spacing: 2) {
                    Small(icon: "bold", help: T("Полужирный"), on: s.bold, tint: Tint.blue) { e.bold() }
                    Small(icon: "italic", help: T("Курсив"), on: s.italic, tint: Tint.blue) { e.italic() }
                    Small(icon: "underline", help: T("Подчёркнутый"), on: s.under, tint: Tint.blue) { e.under(s.under ? nil : "single") }
                    Small(icon: "strikethrough", help: T("Зачёркнутый"), on: s.strike, tint: Tint.blue) { e.strike() }
                    EdgeButton(e: e)
                    ColorButton(e: e, icon: "drop.fill", help: T("Заливка"), none: T("Без заливки"), key: "fill", first: .rgb("FFFF00")) { e.fill($0) }
                    ColorButton(e: e, icon: "character", help: T("Цвет текста"), none: T("Автоматический"), key: "text", first: .rgb("C00000")) { e.color($0) }
                    Small(icon: "eraser.line.dashed", help: T("Убрать форматирование"), tint: Tint.pink) { e.plain() }
                }
            }
        }
    }
    private var placing: some View {
        let s = e.state
        return Group2(title: T("Выравнивание")) {
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 2) {
                    ForEach([("top", "align.vertical.top", "По верху"), ("center", "align.vertical.center", "Посередине"), ("bottom", "align.vertical.bottom", "По низу")], id: \.0) { a in Small(icon: a.1, help: T(a.2), on: s.v == a.0, tint: Tint.blue) { e.alignV(a.0) } }
                    Small(icon: "text.word.spacing", help: T("Перенос по словам"), on: s.wrap, text: T("Перенос"), tint: Tint.teal) { e.wrap() }
                }
                HStack(spacing: 2) {
                    ForEach([("left", "text.alignleft", "По левому краю"), ("center", "text.aligncenter", "По центру"), ("right", "text.alignright", "По правому краю")], id: \.0) { a in Small(icon: a.1, help: T(a.2), on: s.h == a.0, tint: Tint.blue) { e.align(a.0) } }
                    Small(icon: "decrease.indent", help: T("Уменьшить отступ"), tint: Tint.blue) { e.indent(-1) }
                    Small(icon: "increase.indent", help: T("Увеличить отступ"), tint: Tint.blue) { e.indent(1) }
                }
            }
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 0) {
                    Small(icon: "rectangle.split.3x1.fill", help: T("Объединить и поместить в центре"), on: s.merged, text: T("Объединить"), tint: Tint.teal) { e.merge("center") }
                    Drop(icon: "ellipsis.circle", text: nil, help: T("Другие способы объединить"), tint: Tint.teal) {
                        ForEach([("center", "Объединить и поместить в центре", "text.aligncenter"), ("rows", "Объединить по строкам", "rectangle.split.1x2"), ("all", "Объединить ячейки", "rectangle"), ("none", "Разъединить ячейки", "rectangle.split.2x2")], id: \.0) { k in DropRow(title: T(k.1), tint: Tint.teal, action: { e.merge(k.0) }) { Sym(k.2).frame(width: 22) } }
                    }
                }
                Drop(icon: "arrow.up.right", text: T("Направление"), help: T("Направление текста"), tint: Tint.teal) {
                    ForEach([(0, "Обычное", "arrow.right"), (90, "Снизу вверх", "arrow.up"), (180, "Сверху вниз", "arrow.down"), (45, "Наискосок вверх", "arrow.up.right"), (135, "Наискосок вниз", "arrow.down.right")], id: \.0) { k in DropRow(title: T(k.1), tint: Tint.teal, action: { e.turn(k.0) }) { Sym(k.2).frame(width: 22) } }
                }
            }
        }
    }
    private var numbers: some View {
        Group2(title: T("Число")) {
            VStack(alignment: .leading, spacing: 5) {
                CodeButton(e: e)
                HStack(spacing: 2) {
                    Small(icon: "rublesign.circle", help: T("Денежный, рубли"), tint: Tint.green) { e.code("#,##0.00\\ \"₽\"") }
                    Small(icon: "percent", help: T("Процентный"), on: e.state.code.contains("%"), tint: Tint.green) { e.code("0%") }
                    Button { e.code("#,##0") } label: { Text("000").font(.system(size: 11.5, weight: .medium)).foregroundColor(Tint.green).frame(width: 30, height: 22) }.buttonStyle(RibbonButton(tint: Tint.green)).help(Keys.help(T("С разделением тысяч")))
                    Button { e.digits(1) } label: { Text(",0 +").font(.system(size: 11)).foregroundColor(Tint.green).frame(width: 30, height: 22) }.buttonStyle(RibbonButton(tint: Tint.green)).help(T("Больше знаков после запятой"))
                    Button { e.digits(-1) } label: { Text(",0 −").font(.system(size: 11)).foregroundColor(Tint.green).frame(width: 30, height: 22) }.buttonStyle(RibbonButton(tint: Tint.green)).help(T("Меньше знаков после запятой"))
                }
            }
        }
    }
    private var cells: some View {
        Group2(title: T("Ячейки")) {
            VStack(alignment: .leading, spacing: 0) {
                Drop(icon: "plus.rectangle", text: T("Вставить"), help: T("Вставить строки и столбцы"), tint: Tint.green) {
                    DropRow(title: T("Вставить строки"), tint: Tint.green, action: { e.insertRows() }) { Sym("rectangle.split.1x2").frame(width: 22) }
                    DropRow(title: T("Вставить столбцы"), tint: Tint.green, action: { e.insertCols() }) { Sym("rectangle.split.2x1").frame(width: 22) }
                    DropRow(title: T("Новый лист"), tint: Tint.green, action: { e.addSheet() }) { Sym("doc.badge.plus").frame(width: 22) }
                }
                Drop(icon: "minus.rectangle", text: T("Удалить"), help: T("Удалить строки и столбцы"), tint: Tint.red) {
                    DropRow(title: T("Удалить строки"), tint: Tint.red, action: { e.deleteRows() }) { Sym("rectangle.split.1x2").frame(width: 22) }
                    DropRow(title: T("Удалить столбцы"), tint: Tint.red, action: { e.deleteCols() }) { Sym("rectangle.split.2x1").frame(width: 22) }
                    DropRow(title: T("Удалить лист"), tint: Tint.red, action: { e.dropSheet(e.at) }) { Sym("trash").frame(width: 22) }
                }
                Drop(icon: "arrow.up.left.and.arrow.down.right", text: T("Размеры"), help: T("Ширина, высота, скрытые"), tint: Tint.steel) {
                    DropRow(title: T("Подобрать ширину"), tint: Tint.steel, action: { e.autofit(cols: true) }) { Sym("arrow.left.and.right").frame(width: 22) }
                    DropRow(title: T("Подобрать высоту"), tint: Tint.steel, action: { e.autofit(cols: false) }) { Sym("arrow.up.and.down").frame(width: 22) }
                    DropRow(title: T("Скрыть строки"), tint: Tint.steel, action: { e.hide(true, cols: false) }) { Sym("eye.slash").frame(width: 22) }
                    DropRow(title: T("Показать строки"), tint: Tint.steel, action: { e.hide(false, cols: false) }) { Sym("eye").frame(width: 22) }
                    DropRow(title: T("Скрыть столбцы"), tint: Tint.steel, action: { e.hide(true, cols: true) }) { Sym("eye.slash").frame(width: 22) }
                    DropRow(title: T("Показать столбцы"), tint: Tint.steel, action: { e.hide(false, cols: true) }) { Sym("eye").frame(width: 22) }
                }
            }
        }
    }

    // MARK: Вставка

    @ViewBuilder private var inserts: some View {
        Group2(title: T("Таблицы")) { 
            Big(icon: "tablecells.badge.ellipsis", title: T("Сводная таблица"), tint: Tint.teal, on: e.state.pivot != 0) { e.insertPivot() }
            Big(icon: "chart.bar.xaxis", title: T("Сводная диаграмма"), tint: Tint.teal, on: e.chartPivot != nil) { e.insertPivotChart() }
            Big(icon: "square.grid.3x1.below.line.grid.1x2.fill", title: T("Срез"), tint: Tint.teal, on: e.art?.kind == .slicer) { e.openSlicers() }
            Big(icon: "tablecells.fill", title: T("Умная таблица"), tint: Tint.green, on: e.state.table) { e.makeTable("TableStyleMedium7") }
            if e.state.table {
                Drop(icon: "paintpalette", text: T("Вид"), help: T("Вид таблицы"), tint: Tint.green) { TableLooks(e: e) }
            }
        }
        Group2(title: T("Диаграммы")) {
            ChartIdeasButton(e: e)
            ChartGroups(e: e, now: nil) { e.insertChart($0) }
        }
        // У выделенного графика те же три вида переключают его самого, поэтому вставка на это время уходит
        if e.state.spark { SparkGroup(e: e) } else { Group2(title: T("Графики в ячейках")) {
            VStack(alignment: .leading, spacing: 0) {
                Small(icon: "chart.xyaxis.line", help: T("Маленькая линия в ячейке рядом с числами"), text: T("Линия"), tint: Tint.teal) { SparkView.open(e, "line") }
                Small(icon: "chart.bar.fill", help: T("Маленькие столбики в ячейке рядом с числами"), text: T("Столбики"), tint: Tint.teal) { SparkView.open(e, "column") }
                Small(icon: "plusminus", help: T("Плюс вверх, минус вниз, без величины"), text: T("Плюс и минус"), tint: Tint.teal) { SparkView.open(e, "stacked") }
            }
        } }
        Group2(title: T("Рисунки и фигуры")) {
            Big(icon: "photo", title: T("Рисунок…"), tint: Tint.orange) { e.choosePicture() }
            Big(icon: "square.on.circle", title: T("Фигуры"), tint: Tint.green, on: e.tool?.hasPrefix(InkHand.shape) == true && e.tool != "shape:note") { gallery = true }
                .popover(isPresented: $gallery, arrowEdge: .bottom) { ShapeGallery(e: e, lines: true) { e.unpick(); e.tool = InkHand.shape + $0 } }
            Big(icon: "star.square.on.square", title: T("Значки"), tint: Tint.orange) { IconPanel.open(e) }
            Big(icon: "character.textbox", title: T("Надпись"), tint: Tint.blue, on: e.tool == "shape:note") { e.unpick(); e.tool = e.tool == "shape:note" ? nil : "shape:note" }
        }
        Group2(title: T("Символы")) {
            Big(icon: "function", title: T("Формула…"), tint: Tint.blue) { e.unpick(); e.editEquation() }
            Big(icon: "textformat.superscript", title: T("Символы…"), tint: Tint.violet) { SymbolPanel.open(e) }
        }
        Group2(title: T("Элементы")) {
            Big(icon: "checkmark.square.fill", title: T("Флажок"), tint: Tint.green, on: e.state.check) { e.checks() }
            Big(icon: "list.bullet.rectangle.fill", title: T("Форма…"), tint: Tint.teal) { FormPanel.open(e) }
        }
        Group2(title: T("Ссылки")) { Big(icon: "link", title: T("Ссылка…"), tint: Tint.blue, on: e.state.link) { e.editLink() } }
    }

    // MARK: Данные, формулы, вид

    @ViewBuilder private var data: some View {
        Group2(title: T("Сортировка")) {
            Big(icon: "arrow.down", title: T("По возрастанию"), tint: Tint.blue) { e.sort(up: true) }
            Big(icon: "arrow.up", title: T("По убыванию"), tint: Tint.blue) { e.sort(up: false) }
            Big(icon: "arrow.up.arrow.down", title: T("Своя сортировка"), tint: Tint.violet) { e.customSort() }
        }
        Group2(title: T("Фильтр")) {
            Big(icon: "line.3.horizontal.decrease.circle", title: T(e.state.filtered ? "Убрать фильтр" : "Фильтр"), tint: e.state.filtered ? Tint.red : Tint.green, on: e.state.filtered) { e.toggleFilter() }
            VStack(alignment: .leading, spacing: 0) {
                Small(icon: "arrow.clockwise", help: T("Применить снова после правок"), text: T("Применить снова"), tint: Tint.green) { e.refilter() }
                Small(icon: "xmark.circle", help: T("Сбросить фильтр"), text: T("Сбросить фильтр"), tint: Tint.red) { e.clearFilters() }
                Small(icon: "line.3.horizontal.decrease.circle.fill", help: T("Условия записаны на листе отдельной таблицей"), text: T("Расширенный…"), tint: Tint.orange) { e.openWideFilter() }
            }
        }
        Group2(title: T("Сводные")) {
            Big(icon: "tablecells.badge.ellipsis", title: T("Сводная таблица"), tint: Tint.teal, on: e.state.pivot != 0) { e.insertPivot() }
            Big(icon: "arrow.clockwise", title: T("Обновить сводные"), tint: Tint.teal) { e.refreshPivots() }
            Big(icon: "square.grid.3x1.below.line.grid.1x2.fill", title: T("Срез"), tint: Tint.teal, on: e.art?.kind == .slicer) { e.openSlicers() }
        }
        Group2(title: T("Структура")) {
            VStack(alignment: .leading, spacing: 0) {
                Drop(icon: "plus.square", text: T("Сгруппировать"), help: T("Спрятать подробности под «плюсик»"), tint: Tint.blue) {
                    DropRow(title: T("Выделенные строки"), tint: Tint.blue, action: { e.group(1, cols: false) }) { Sym("rectangle.split.1x2").frame(width: 24) }
                    DropRow(title: T("Выделенные столбцы"), tint: Tint.blue, action: { e.group(1, cols: true) }) { Sym("rectangle.split.2x1").frame(width: 24) }
                    DropRow(title: T("Строки по формулам итогов"), tint: Tint.violet, action: { e.groupByFormulas() }) { Sym("sum").frame(width: 24) }
                }
                Drop(icon: "minus.square", text: T("Разгруппировать"), help: T("Убрать группы"), tint: Tint.red) {
                    DropRow(title: T("Выделенные строки"), tint: Tint.red, action: { e.group(-1, cols: false) }) { Sym("rectangle.split.1x2").frame(width: 24) }
                    DropRow(title: T("Выделенные столбцы"), tint: Tint.red, action: { e.group(-1, cols: true) }) { Sym("rectangle.split.2x1").frame(width: 24) }
                    DropRow(title: T("Убрать все группы"), tint: Tint.red, action: { e.dropFolds() }) { Sym("xmark").frame(width: 24) }
                }
            }
            VStack(alignment: .leading, spacing: 0) {
                Small(icon: "arrow.up.and.line.horizontal.and.arrow.down", help: T("Свернуть все группы"), text: T("Свернуть всё"), tint: Tint.steel) { e.foldAll(true) }
                Small(icon: "arrow.down.and.line.horizontal.and.arrow.up", help: T("Развернуть все группы"), text: T("Развернуть всё"), tint: Tint.steel) { e.foldAll(false) }
            }
        }
        Group2(title: T("Работа с данными")) {
            Big(icon: "checklist", title: T("Проверка данных"), tint: Tint.green) { e.editRule() }
            VStack(alignment: .leading, spacing: 0) {
                Small(icon: "exclamationmark.circle", help: T("Найти неподходящее"), text: T("Найти неподходящее"), tint: Tint.orange) { e.findWrong() }
                Small(icon: "square.on.square.dashed", help: T("Убрать повторы"), text: T("Убрать повторы"), tint: Tint.pink) { e.dropTwins() }
                Small(icon: "rectangle.split.3x1", help: T("Текст по столбцам"), text: T("Текст по столбцам"), tint: Tint.violet) { e.splitText() }
            }
            Big(icon: "scope", title: T("Подбор параметра"), tint: Tint.violet) { e.goalSeek() }
        }
        Group2(title: T("Ссылки")) { Big(icon: "link", title: T("Ссылка…"), tint: Tint.blue, on: e.state.link) { e.editLink() } }
    }
    @ViewBuilder private var formulas: some View {
        Group2(title: T("Функции")) {
            Big(icon: "sum", title: T("Автосумма"), tint: Tint.green) { e.total("SUM") }
            VStack(alignment: .leading, spacing: 0) { ForEach(Array(FunctionMenu.groups.prefix(3)), id: \.0) { g in FunctionDrop(e: e, title: g.0, list: g.1) } }
            VStack(alignment: .leading, spacing: 0) { ForEach(Array(FunctionMenu.groups.dropFirst(3).prefix(3)), id: \.0) { g in FunctionDrop(e: e, title: g.0, list: g.1) } }
            VStack(alignment: .leading, spacing: 0) { ForEach(Array(FunctionMenu.groups.dropFirst(6)), id: \.0) { g in FunctionDrop(e: e, title: g.0, list: g.1) } }
        }
        Group2(title: T("Имена")) {
            Big(icon: "tag.fill", title: T("Имена…"), tint: Tint.orange) { NamesView.open(e) }
            VStack(alignment: .leading, spacing: 0) {
                Drop(icon: "text.insert", text: T("Вставить имя"), help: T("Вставить имя в формулу"), tint: Tint.orange) {
                    let l = e.ownNames
                    if l.isEmpty { DropTitle(T("Имён пока нет")) }
                    ForEach(l.prefix(25), id: \.i) { q in DropRow(title: q.n.name, tint: Tint.orange, action: { e.typeName(q.n.name) }) { Sym("tag").frame(width: 22) } }
                }
                Small(icon: "tablecells.badge.ellipsis", help: T("Назвать столбцы таблицы их заголовками"), text: T("Из заголовков"), tint: Tint.orange) { e.namesFromHeads() }
            }
        }
        Group2(title: T("Пересчёт")) { Big(icon: "arrow.triangle.2.circlepath", title: T("Пересчитать всё"), tint: Tint.teal) { e.edit("Пересчитать всё", all: true) {} } }
    }
    @ViewBuilder private var view: some View {
        let ice = e.state.ice, small = ice.r <= 1 && ice.c <= 1
        Group2(title: Editor.frozen(ice)) {
            Big(icon: "rectangle.topthird.inset.filled", title: T("Верхнюю строку"), tint: Tint.violet, on: small && ice.r == 1) { e.freeze("row", again: true) }
            Big(icon: "rectangle.leadingthird.inset.filled", title: T("Первый столбец"), tint: Tint.violet, on: small && ice.c == 1) { e.freeze("col", again: true) }
            Big(icon: "square.grid.3x3.topleft.filled", title: T("До курсора"), tint: Tint.violet, on: !small) { e.freeze("here", again: true) }
            Big(icon: "pin.slash", title: T("Открепить"), tint: Tint.red) { e.freeze("none") }.disabled(ice == Pos(0, 0))
        }
        Group2(title: T("Печать")) {
            Big(icon: "printer.fill", title: T("Печать…"), tint: Tint.blue) { e.printSheet() }
            Big(icon: "doc.richtext.fill", title: T("Страница…"), tint: Tint.blue) { e.pageSetup() }
            VStack(alignment: .leading, spacing: 0) {
                Small(icon: "arrow.down.doc", help: T("Лист в PDF…"), text: T("Лист в PDF…"), tint: Tint.red) { e.exportPDF(all: false) }
                Small(icon: "rectangle.dashed", help: T("Печатать только выделенное"), text: T("Область печати"), tint: Tint.steel) { e.printArea(true) }
                Small(icon: "xmark.rectangle", help: T("Печатать весь лист"), text: T("Весь лист"), tint: Tint.steel) { e.printArea(false) }
            }
            VStack(alignment: .leading, spacing: 0) {
                Small(icon: "rectangle.split.2x2", help: T("Показать на листе, где кончаются страницы"), on: Editor.borders, text: T("Границы страниц"), tint: Tint.blue) { e.toggleBorders() }
                Drop(icon: "scissors", text: T("Разрыв"), help: T("Начать новую страницу с этого места"), tint: Tint.orange) {
                    DropRow(title: T("Перед этой строкой"), tint: Tint.orange, action: { e.pageBreak(cols: false) }) { Sym("rectangle.split.1x2").frame(width: 24) }
                    DropRow(title: T("Перед этим столбцом"), tint: Tint.orange, action: { e.pageBreak(cols: true) }) { Sym("rectangle.split.2x1").frame(width: 24) }
                    DropRow(title: T("Убрать все разрывы"), tint: Tint.red, action: { e.dropBreaks() }) { Sym("xmark").frame(width: 24) }
                }
            }
        }
        Group2(title: T("Показать")) { Big(icon: "squareshape.split.3x3", title: T("Сетка"), tint: Tint.steel, on: e.sheet.d.grid) { e.gridlines() }
            Big(icon: "lock.square", title: T("Пометки ячеек"), tint: Tint.steel, on: Editor.marks) { e.toggleMarks() } }
        Group2(title: T("Масштаб")) {
            Big(icon: "minus.magnifyingglass", title: T("Уменьшить"), tint: Tint.steel) { e.zoom(e.sheet.zoom / 1.15) }
            Big(icon: "1.magnifyingglass", title: "100%", tint: Tint.steel) { e.zoom(1) }
            Big(icon: "plus.magnifyingglass", title: T("Увеличить"), tint: Tint.steel) { e.zoom(e.sheet.zoom * 1.15) }
        }
    }
}

struct TotalRows: View {
    let e: Editor
    init(e: Editor) { self.e = e }
    var body: some View {
        ForEach([("SUM", "Сумма"), ("AVERAGE", "Среднее"), ("COUNT", "Количество чисел"), ("MAX", "Наибольшее"), ("MIN", "Наименьшее")], id: \.0) { k in DropRow(title: T(k.1), tint: Tint.green, action: { e.total(k.0) }) { Sym("sum").frame(width: 20) } }
    }
}
struct FunctionDrop: View {
    let e: Editor, title: String, list: [String]
    init(e: Editor, title: String, list: [String]) { self.e = e; self.title = title; self.list = list }
    var body: some View {
        Drop(icon: "function", text: T(title), help: T(title), tint: Tint.blue) {
            ScrollView { VStack(alignment: .leading, spacing: 0) { ForEach(list, id: \.self) { f in DropRow(title: Loc.english ? f : Names.local(f), tint: Tint.blue, action: { FunctionMenu.put(e, f) }) { EmptyView() } } } }.frame(width: 230, height: min(360, CGFloat(list.count) * 28))
        }
    }
}

/// Границы: слева повторяется последний вид, справа — остальные
struct EdgeButton: View {
    @ObservedObject var e: Editor
    @State private var open = false
    @State private var line = Habit.text("edge.line") ?? "thin"
    @State private var last = Habit.text("edge.kind") ?? "all"
    init(e: Editor) { self.e = e }
    static let kinds = [("all", "squareshape.split.2x2", "Все границы"), ("outer", "square", "Снаружи"), ("inner", "plus", "Внутри"), ("thick", "square.inset.filled", "Толстая снаружи"), ("top", "square.tophalf.filled", "Сверху"), ("bottom", "square.bottomhalf.filled", "Снизу"), ("left", "square.lefthalf.filled", "Слева"), ("right", "square.righthalf.filled", "Справа"), ("under2", "equal", "Двойная снизу"), ("none", "square.dashed", "Убрать границы")]
    private func go(_ k: String) { last = k; Habit.set("edge.kind", k); e.edges(k, line, Habit.color("last.edge")) }
    var body: some View {
        HStack(spacing: 0) {
            Small(icon: EdgeButton.kinds.first { $0.0 == last }?.1 ?? "square", help: T(EdgeButton.kinds.first { $0.0 == last }?.2 ?? "Границы"), tint: Tint.violet) { go(last) }
            Button { open = true } label: { Image(systemName: "chevron.down").font(.system(size: 7, weight: .bold)).frame(width: 12, height: 23) }.buttonStyle(RibbonButton())
                .popover(isPresented: $open, arrowEdge: .bottom) {
                    VStack(alignment: .leading, spacing: 6) {
                        DropTitle(T("Границы"))
                        VStack(alignment: .leading, spacing: 1) { ForEach(EdgeButton.kinds, id: \.0) { k in DropRow(title: T(k.2), tint: Tint.violet, action: { go(k.0) }) { Sym(k.1).frame(width: 22) } } }
                        Divider()
                        HStack(spacing: 8) {
                            Picker("", selection: Binding(get: { line }, set: { line = $0; Habit.set("edge.line", $0) })) { ForEach([("thin", "Тонкая"), ("medium", "Средняя"), ("thick", "Толстая"), ("dashed", "Штрихи"), ("dotted", "Точки"), ("double", "Двойная")], id: \.0) { Text(T($0.1)).tag($0.0) } }.labelsHidden().frame(width: 110)
                            ColorButton(e: e, icon: "pencil", help: T("Цвет границы"), none: T("Автоматический"), key: "edge", first: .rgb("000000")) { c in Habit.set("last.edge", c ?? .rgb("000000")) }
                        }
                    }.padding(10)
                }
        }
    }
}

/// Формат числа: образец на том, что в ячейке сейчас
struct CodeButton: View {
    @ObservedObject var e: Editor
    @State private var open = false
    @State private var own = ""
    init(e: Editor) { self.e = e }
    private static let list = [("Общий", "General"), ("Числовой", "0.00"), ("С разделением тысяч", "#,##0.00"), ("Денежный, рубли", "#,##0.00\\ \"₽\""), ("Финансовый, рубли", "_-* #,##0.00\\ \"₽\"_-;\\-* #,##0.00\\ \"₽\"_-;_-* \"-\"??\\ \"₽\"_-;_-@_-"), ("Денежный, доллары", "[$$-409]#,##0.00"), ("Денежный, евро", "#,##0.00\\ \"€\""), ("Процентный", "0.00%"), ("Короткая дата", "dd.mm.yyyy"), ("Длинная дата", "d mmmm yyyy"), ("Дата и время", "dd.mm.yyyy h:mm"), ("Время", "h:mm:ss"), ("Дробный", "# ?/?"), ("Экспоненциальный", "0.00E+00"), ("Текстовый", "@")]
    private var title: String {
        let c = e.state.code
        if let k = CodeButton.list.first(where: { $0.1 == c }) { return T(k.0) }
        let f = NumFmt.of(c)
        return T(f.isDate ? "Дата" : (c.contains("%") ? "Процентный" : (c.contains("₽") || c.contains("$") || c.contains("€") ? "Денежный" : (c.contains("#,##0") ? "С разделением тысяч" : "Свой формат"))))
    }
    var body: some View {
        let v: Value = { if let x = e.sheet.d.cell(e.active.r, e.active.c)?.v, x.number != nil { return x }; return .num(1234.5) }()
        Button { own = e.state.code; open = true } label: {
            HStack(spacing: 4) { Text(title).font(.system(size: 11.5)).lineLimit(1); Spacer(minLength: 2); Image(systemName: "chevron.down").font(.system(size: 8, weight: .bold)).foregroundColor(Tint.green) }
                .padding(.horizontal, 7).frame(width: 164, height: 23)
                .background(RoundedRectangle(cornerRadius: 5).fill(Color.primary.opacity(0.06))).overlay(RoundedRectangle(cornerRadius: 5).stroke(Theme.line)).contentShape(Rectangle())
        }.buttonStyle(.plain).help(T("Формат числа"))
            .popover(isPresented: $open, arrowEdge: .bottom) {
                VStack(alignment: .leading, spacing: 1) {
                    ForEach(CodeButton.list, id: \.0) { k in
                        Button { open = false; e.code(k.1) } label: {
                            HStack { Text(T(k.0)).font(.system(size: 12)); Spacer(minLength: 20); Text(NumFmt.of(k.1).show(v).text.trimmingCharacters(in: .whitespaces)).font(.system(size: 11.5)).foregroundColor(.secondary) }.padding(.horizontal, 8).frame(width: 300, height: 25)
                        }.buttonStyle(RibbonButton(on: e.state.code == k.1, tint: Tint.green))
                    }
                    Divider().padding(.vertical, 4)
                    HStack { TextField(T("Свой формат"), text: $own).textFieldStyle(.roundedBorder).onSubmit { open = false; e.code(NumFmt.foreign(own)) }; Button(T("Применить")) { open = false; e.code(NumFmt.foreign(own)) } }.controlSize(.small).padding(.horizontal, 6).frame(width: 300)
                }.padding(8)
            }
    }
}

/// Готовые виды «умной» таблицы: образцы нарисованы теми же цветами, что и сама таблица
struct TableLooks: View {
    @ObservedObject var e: Editor
    init(e: Editor) { self.e = e }
    private static let names = (1...21).map { "TableStyleLight\($0)" } + (1...21).map { "TableStyleMedium\($0)" }
    private func tone(_ k: TableLook, _ i: Int) -> Color {
        var c: RGBA? = k.body
        if i == 0 { c = k.head ?? k.band } else if i % 2 == 1 { c = k.band ?? k.body }
        return Color(nsColor: (c ?? RGBA.white).ns)
    }
    private func sample(_ n: String) -> some View {
        let k = TableLook(n, e.book.styles)
        return VStack(spacing: 1) {
            ForEach(0..<4, id: \.self) { i in
                Rectangle().fill(tone(k, i)).frame(width: 40, height: 6)
            }
        }.padding(3).background(Color.white).overlay(RoundedRectangle(cornerRadius: 2).stroke(Color(nsColor: (k.rule ?? .black).ns).opacity(0.6), lineWidth: 0.75))
    }
    var body: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.fixed(52), spacing: 4), count: 7), spacing: 4) {
            ForEach(TableLooks.names, id: \.self) { n in Button { e.makeTable(n) } label: { sample(n).frame(width: 52, height: 40) }.buttonStyle(RibbonButton(tint: Tint.green)) }
        }.padding(6)
        DropRow(title: T("Обычные ячейки"), tint: Tint.red, action: { e.dropTable() }) { Sym("tablecells").frame(width: 24) }
    }
}
