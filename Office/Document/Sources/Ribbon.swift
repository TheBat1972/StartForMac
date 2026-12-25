// Лента. На «Главной» всегда буквы, абзац и стили: в текстовом процессоре они нужны постоянно.
// Вкладки таблицы и рисунка открываются, когда выбран сам объект; за правкой текста возвращается «Главная».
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
    @State private var gaps = false
    @State private var table = false
    @State private var fields = false
    @State private var styles = false
    @State private var shapes = false
    @State private var change = false
    @State private var charts = false
    @State private var math = false
    @State private var sorts = false
    init(e: Editor) { self.e = e }

    private var tabs: [(String, String)] {
        var t = [("home", "Главная"), ("insert", "Вставка"), ("draw", "Рисование"), ("design", "Конструктор"), ("page", "Макет"), ("refs", "Ссылки"), ("review", "Рецензирование"), ("view", "Вид")]
        if e.state.table { t.append(("table", "Таблица")) }
        if e.state.picture { t.append(("picture", "Рисунок")) }
        return t
    }
    private var current: String { tabs.contains { $0.0 == e.tab } ? e.tab : "home" }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 2) {
                Small(icon: "square.and.arrow.down", help: T("Сохранить"), tint: Tint.blue) { e.document?.save(nil) }
                Small(icon: "arrow.uturn.backward", help: T("Отменить")) { Actions.undo(e) }
                Small(icon: "arrow.uturn.forward", help: T("Вернуть")) { Actions.redo(e) }
                Rectangle().fill(Theme.line).frame(width: 1, height: 18).padding(.horizontal, 5)
                ForEach(tabs, id: \.0) { t in tabButton(t.0, t.1) }
                Spacer(minLength: 8)
            }.padding(.horizontal, 10).padding(.top, 4)
            Rectangle().fill(Theme.line).frame(height: 1)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    switch current {
                    case "insert": insert
                    case "draw": DrawTab(e: e)
                    case "design": DesignTab(e: e)
                    case "page": page
                    case "refs": RefsTab(e: e)
                    case "review": ReviewTab(e: e)
                    case "view": view
                    case "table": tableTab
                    case "picture": pictureTab
                    default: home
                    }
                }.padding(.horizontal, 8).padding(.vertical, 6).fixedSize()
            }.frame(maxWidth: .infinity, alignment: .leading).frame(height: 101)
            Rectangle().fill(Theme.line).frame(height: 1)
        }.background(Theme.bar)
    }
    private func tabButton(_ id: String, _ title: String) -> some View {
        let own = id == "table" || id == "picture", on = current == id
        let shape = id == "picture" && !e.state.figure.isEmpty, kind = e.state.figure, tint = id == "table" ? Tint.teal : (shape ? (kind == "chart" ? Tint.violet : Tint.green) : (id == "picture" ? Tint.orange : Theme.accent))
        return Button { e.led = false; e.tab = id; if id != (InkHand.on(e.tool) ? "draw" : "insert"), e.tool != nil { e.tool = nil; e.focusText() } } label: {
            VStack(spacing: 3) {
                HStack(spacing: 5) {
                    if own { Sym(id == "table" ? "tablecells" : (shape ? (kind == "note" ? "character.textbox" : (kind == "chart" ? "chart.bar.fill" : "square.on.circle")) : "photo")).font(.system(size: 11)) }
                    Text(T(shape ? (["line": "Линия", "note": "Надпись", "chart": "Диаграмма"][kind] ?? "Фигура") : title)).font(.system(size: 12.5, weight: on ? .semibold : .regular))
                }.foregroundColor(on || own ? tint : .primary)
                Capsule().fill(on ? tint : Color.clear).frame(height: 2.5)
            }.padding(.horizontal, 10).padding(.top, 5).fixedSize().background(RoundedRectangle(cornerRadius: 5).fill(own ? tint.opacity(0.10) : Color.clear))
        }.buttonStyle(RibbonButton(tint: tint))
    }

    // MARK: Главная

    @ViewBuilder private var home: some View {
        Group2(title: T("Буфер обмена")) {
            Big(icon: "doc.on.clipboard", title: T("Вставить"), tint: Tint.blue) { e.paste(plain: false) }
            VStack(alignment: .leading, spacing: 0) {
                Small(icon: "scissors", help: T("Вырезать"), tint: Tint.blue) { e.pane?.cut(nil) }
                Small(icon: "doc.on.doc", help: T("Копировать"), tint: Tint.blue) { e.pane?.copy(nil) }
                Small(icon: "paintbrush.fill", help: T("Формат по образцу"), on: e.painter != nil, tint: Tint.violet) { e.copyFormat() }
            }
        }
        Group2(title: T("Голос")) { DictationButton(e: e) }
        letters
        paragraph
        stylesGroup
        Group2(title: T("Правка")) { Big(icon: "magnifyingglass", title: T("Найти и заменить…"), tint: Tint.blue) { FindPanel.open(e) } }
    }

    private var letters: some View {
        let s = e.state
        return Group2(title: T("Шрифт")) {
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 4) {
                    FontPicker(e: e, current: s.font).frame(width: 172, height: 23)
                    Combo(value: s.size, items: Editor.sizes.map { String(format: "%g", $0) }) { v in if let d = Double(v.replacingOccurrences(of: ",", with: ".")) { e.size(d) } }.frame(width: 58, height: 22)
                    Small(icon: "textformat.size.larger", help: T("Увеличить размер шрифта"), tint: Tint.blue) { e.grow(1) }
                    Small(icon: "textformat.size.smaller", help: T("Уменьшить размер шрифта"), tint: Tint.blue) { e.grow(-1) }
                    Drop(icon: "textformat", text: nil, help: T("Регистр"), tint: Tint.blue) {
                        DropTitle(T("Регистр"))
                        ForEach([("sentence", "Как в предложении"), ("lower", "все строчные"), ("upper", "ВСЕ ПРОПИСНЫЕ"), ("title", "Каждое Слово С Прописной")], id: \.0) { k in
                            DropRow(title: T(k.1), tint: Tint.blue, action: { e.change(case: k.0 == "upper" ? .upper : (k.0 == "lower" ? .lower : (k.0 == "title" ? .title : .sentence))) }) { Text("Аа").font(.system(size: 13)).frame(width: 26) }
                        }
                    }
                    Small(icon: "eraser", help: T("Убрать форматирование"), tint: Tint.pink) { e.plainText() }
                }
                HStack(spacing: 2) {
                    Small(icon: "bold", help: T("Полужирный"), on: s.bold, tint: Tint.blue) { e.bold() }
                    Small(icon: "italic", help: T("Курсив"), on: s.italic, tint: Tint.blue) { e.italic() }
                    Small(icon: "underline", help: T("Подчёркнутый"), on: s.under, tint: Tint.blue) { e.under(s.under ? nil : "single") }
                    Drop(icon: "line.3.horizontal", text: nil, help: T("Вид подчёркивания"), tint: Tint.blue) {
                        ForEach([("single", "Одинарное"), ("double", "Двойное"), ("thick", "Толстое"), ("dotted", "Точками"), ("dash", "Штрихами"), ("words", "Только слова")], id: \.0) { u in DropRow(title: T(u.1), tint: Tint.blue, action: { e.under(u.0) }) { UnderSample(kind: u.0) } }
                        DropRow(title: T("Без подчёркивания"), action: { e.under(nil) }) { Color.clear.frame(width: 40, height: 14) }
                    }
                    Small(icon: "strikethrough", help: T("Зачёркнутый"), on: s.strike, tint: Tint.blue) { e.strike() }
                    Small(icon: "textformat.subscript", help: T("Подстрочный"), on: s.vert == "subscript", tint: Tint.blue) { e.vert("subscript") }
                    Small(icon: "textformat.superscript", help: T("Надстрочный"), on: s.vert == "superscript", tint: Tint.blue) { e.vert("superscript") }
                    ColorButton(e: e, icon: "highlighter", help: T("Выделение цветом"), none: T("Без выделения"), key: "marker", first: .rgb("FFFF00")) { e.marker($0) }
                    ColorButton(e: e, icon: "character", help: T("Цвет текста"), none: T("Автоматический"), key: "text", first: .rgb("C00000")) { e.color($0) }
                    Small(icon: "link", help: T("Ссылка…"), on: s.link, tint: Tint.blue) { e.editLink() }
                }
            }
        }
    }

    private var paragraph: some View {
        let s = e.state
        return Group2(title: T("Абзац")) {
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 2) {
                    Small(icon: "list.bullet", help: T("Маркеры"), on: s.list == "bullet", tint: Tint.blue) { e.toggleList("bullet") }
                    Drop(icon: "chevron.down.square", text: nil, help: T("Вид маркера"), tint: Tint.blue) {
                        DropTitle(T("Маркеры"))
                        ForEach(0..<Editor.bullets.count, id: \.self) { i in DropRow(title: [T("Точка"), T("Тире"), T("Квадрат"), T("Кружок"), T("Галочка"), T("Стрелка"), T("Звезда")][i], tint: Tint.blue, action: { e.bullet(i) }) { Text(Editor.bullets[i].text).font(.system(size: 15)).frame(width: 24) } }
                        DropRow(title: T("Без списка"), action: { e.noList() }) { Sym("nosign").frame(width: 24) }
                    }
                    Small(icon: "list.number", help: T("Нумерация"), on: s.list == "number", tint: Tint.blue) { e.toggleList("number") }
                    Drop(icon: "chevron.down.square", text: nil, help: T("Вид номера"), tint: Tint.blue) {
                        DropTitle(T("Нумерация"))
                        ForEach(0..<Editor.numbers.count, id: \.self) { i in DropRow(title: i == 2 ? T("Многоуровневый 1. 1.1. 1.1.1.") : Editor.numbers[i].title, tint: Tint.blue, action: { e.number(i) }) { Text(Editor.numbers[i].title).font(.system(size: 12, weight: .semibold)).frame(width: 34) } }
                        DropRow(title: T("Без списка"), action: { e.noList() }) { Sym("nosign").frame(width: 34) }
                    }
                    Small(icon: "decrease.indent", help: T("Уменьшить отступ"), tint: Tint.blue) { e.indent(-1) }
                    Small(icon: "increase.indent", help: T("Увеличить отступ"), tint: Tint.blue) { e.indent(1) }
                    Small(icon: "arrow.up.arrow.down", help: T("Сортировка: ещё раз — в обратную сторону"), tint: Tint.teal) { e.sort() }
                }
                HStack(spacing: 2) {
                    ForEach([("left", "text.alignleft", "По левому краю"), ("center", "text.aligncenter", "По центру"), ("right", "text.alignright", "По правому краю"), ("both", "text.justify", "По ширине")], id: \.0) { a in
                        Small(icon: a.1, help: T(a.2), on: s.align == a.0, tint: Tint.blue) { e.align(a.0) }
                    }
                    Small(icon: "arrow.up.and.down.text.horizontal", help: T("Интервалы и отступы"), on: gaps, tint: Tint.blue) { gaps = true }
                        .popover(isPresented: $gaps, arrowEdge: .bottom) { GapPanel(e: e) }
                    ColorButton(e: e, icon: "drop.fill", help: T("Заливка абзаца"), none: T("Без заливки"), key: "shade", first: .theme("accent1", mod: 20, off: 80)) { e.paraShade($0) }
                    Drop(icon: "square.bottomhalf.filled", text: nil, help: T("Границы абзаца"), tint: Tint.violet) {
                        DropTitle(T("Границы абзаца"))
                        DropRow(title: T("Линия снизу"), tint: Tint.violet, action: { e.paraBorder(["bottom"]) }) { Sym("square.bottomhalf.filled").frame(width: 24) }
                        DropRow(title: T("Линия сверху"), tint: Tint.violet, action: { e.paraBorder(["top"]) }) { Sym("square.tophalf.filled").frame(width: 24) }
                        DropRow(title: T("Рамка вокруг"), tint: Tint.violet, action: { e.paraBorder(["top", "left", "bottom", "right"]) }) { Sym("square").frame(width: 24) }
                        DropRow(title: T("Без границ"), action: { e.paraBorder([]) }) { Sym("nosign").frame(width: 24) }
                    }
                }
            }
        }
    }

    private var stylesGroup: some View {
        let l = e.book.gallery, now = e.state.style
        // Стиль абзаца с курсором всегда на виду, даже если он в конце списка
        var few = Array(l.prefix(5))
        if few.count == 5, !few.contains(where: { $0.id == now }), let k = l.first(where: { $0.id == now }) { few[4] = k }
        return Group2(title: T("Стили")) {
            HStack(spacing: 5) { ForEach(few, id: \.id) { s in StyleTile(e: e, id: s.id, name: s.name) } }
            Small(icon: "chevron.down.square", help: T("Все стили"), tint: Tint.blue) { styles = true }
                .popover(isPresented: $styles, arrowEdge: .bottom) {
                    VStack(alignment: .leading, spacing: 0) {
                        Small(icon: "plus.circle.fill", help: T("Запомнить оформление выделенного как новый стиль"), text: T("Новый стиль из выделенного…"), tint: Tint.green) { styles = false; later { e.newStyle() } }
                        Small(icon: "arrow.triangle.2.circlepath", help: T("Стиль станет таким, как выделенный текст, и все абзацы с ним изменятся"), text: Tf("Обновить «%@» по выделенному", e.book.styleName(now)), tint: Tint.violet) { styles = false; later { e.matchStyle(now) } }
                        Small(icon: "slider.horizontal.3", help: T("Шрифт, отступы и интервалы стиля"), text: Tf("Изменить «%@»…", e.book.styleName(now)), tint: Tint.blue) { styles = false; later { e.editStyle(now) } }
                        if e.book.isOwn(now) { Small(icon: "trash", help: T("Удалить стиль"), text: Tf("Удалить «%@»", e.book.styleName(now)), tint: Tint.red) { styles = false; later { e.dropStyle(now) } } }
                        Rectangle().fill(Theme.line).frame(height: 1).padding(.top, 6)
                        ScrollView { LazyVGrid(columns: [GridItem(.fixed(150)), GridItem(.fixed(150))], spacing: 6) { ForEach(l, id: \.id) { s in StyleTile(e: e, id: s.id, name: s.name, wide: true) } }.padding(10) }.frame(width: 330, height: min(380, CGFloat((l.count + 1) / 2) * 62 + 20))
                    }.padding(.top, 8).padding(.horizontal, 4)
                }
        }
    }

    /// После того как закроется панель: окно поверх неё не открывается
    private func later(_ f: @escaping () -> Void) { DispatchQueue.main.asyncAfter(deadline: .now() + 0.15, execute: f) }

    // MARK: Вставка

    @ViewBuilder private var insert: some View {
        Group2(title: T("Объекты")) {
            Big(icon: "tablecells.fill", title: T("Таблица"), tint: Tint.teal) { table = true }
                .popover(isPresented: $table, arrowEdge: .bottom) { TableGrid { r, c in e.newTable(r, c) } }
            Big(icon: "photo", title: T("Рисунок"), tint: Tint.orange) { e.choosePicture() }
            Big(icon: "square.on.circle", title: T("Фигуры"), tint: Tint.green, on: e.tool?.hasPrefix(InkHand.shape) == true && e.tool != InkHand.shape + "note") { shapes = true }
                .popover(isPresented: $shapes, arrowEdge: .bottom) { ShapeGallery(e: e, lines: true) { e.tool = InkHand.shape + $0 } }
            Big(icon: "character.textbox", title: T("Надпись"), tint: Tint.blue, on: e.tool == InkHand.shape + "note") { e.tool = e.tool == InkHand.shape + "note" ? nil : InkHand.shape + "note" }
            Big(icon: "chart.bar.fill", title: T("Диаграмма"), tint: Tint.violet) { charts = true }
                .popover(isPresented: $charts, arrowEdge: .bottom) { ChartGallery { e.addChart($0) } }
            Big(icon: "star.square.fill", title: T("Значки"), tint: Tint.orange) { IconPanel.open(e) }
            Big(icon: "link", title: T("Ссылка…"), tint: Tint.blue) { e.editLink() }
        }
        Group2(title: T("Разрывы")) {
            Big(icon: "doc.badge.plus", title: T("Разрыв страницы"), tint: Tint.steel) { e.pageBreak() }
            VStack(alignment: .leading, spacing: 0) {
                Small(icon: "rectangle.split.3x1", help: T("Разрыв столбца"), text: T("Разрыв столбца"), tint: Tint.steel) { e.columnBreak() }
                Small(icon: "rectangle.split.1x2", help: T("Новый раздел"), text: T("Новый раздел"), tint: Tint.steel) { e.sectionBreak() }
            }
        }
        Group2(title: T("Текст")) {
            Big(icon: "function", title: T("Формула"), tint: Tint.blue) { e.editFormula() }
            Big(icon: "command", title: T("Символы"), tint: Tint.teal) { SymbolPanel.open(e) }
            VStack(alignment: .leading, spacing: 6) {
                CapDrop(e: e)
                Drop(icon: "calendar", text: T("Дата"), help: T("Дата"), tint: Tint.blue) {
                    ForEach(["dd.MM.yyyy", "d MMMM yyyy", "EEEE, d MMMM yyyy", "dd.MM.yyyy HH:mm", "HH:mm"], id: \.self) { f in DropRow(title: Ribbon.date(f), tint: Tint.blue, action: { e.today(f) }) { Sym("calendar").frame(width: 20) } }
                }
            }
        }
    }
    static func date(_ k: String) -> String { let f = DateFormatter(); f.locale = Locale(identifier: Loc.english ? "en_US" : "ru_RU"); f.dateFormat = k; return f.string(from: Date()) }

    private var heads: some View {
        Group2(title: T("Колонтитулы")) {
            Big(icon: "rectangle.topthird.inset.filled", title: T("Верхний колонтитул"), tint: Tint.violet, on: e.head?.top == true) { if e.head?.top == true { e.closeHead() } else { e.openHead(nil, top: true) } }
            Big(icon: "rectangle.bottomthird.inset.filled", title: T("Нижний колонтитул"), tint: Tint.violet, on: e.head?.top == false) { if e.head?.top == false { e.closeHead() } else { e.openHead(nil, top: false) } }
            Big(icon: "number.square.fill", title: T("Номер страницы"), tint: Tint.violet) { fields = true }
                .popover(isPresented: $fields, arrowEdge: .bottom) { NumberPanel(e: e) }
        }
    }

    // MARK: Макет

    @ViewBuilder private var page: some View {
        let g = e.geo
        Group2(title: T("Страница")) {
            VStack(alignment: .leading, spacing: 6) {
                Drop(icon: "rectangle.inset.filled", text: T("Поля"), help: T("Поля"), tint: Tint.steel) {
                    DropTitle(T("Поля, см: сверху, снизу, слева, справа"))
                    ForEach([("Обычные", 2.0, 2.0, 3.0, 1.5), ("Одинаковые", 2.54, 2.54, 2.54, 2.54), ("Средние", 2.54, 2.54, 1.91, 1.91), ("Узкие", 1.27, 1.27, 1.27, 1.27), ("Широкие", 2.54, 2.54, 5.08, 5.08)], id: \.0) { m in
                        DropRow(title: T(m.0) + "   " + [m.1, m.2, m.3, m.4].map { String(format: "%g", $0) }.joined(separator: " · "), tint: Tint.steel, action: { let k = 72 / 2.54; e.margins(m.1 * k, m.2 * k, m.3 * k, m.4 * k) }) { MarginSample(t: m.1, b: m.2, l: m.3, r: m.4) }
                    }
                }
                Drop(icon: "doc", text: T("Размер"), help: T("Размер листа"), tint: Tint.steel) {
                    ForEach([("A4", 210.0, 297.0), ("A5", 148.0, 210.0), ("A3", 297.0, 420.0), ("B5", 176.0, 250.0), ("Letter", 215.9, 279.4), ("Legal", 215.9, 355.6)], id: \.0) { p in
                        DropRow(title: p.0 + "   " + String(format: "%g × %g", p.1, p.2) + " " + T("мм"), tint: Tint.steel, action: { let k = Geo.mm, wide = g.w > g.h; e.paper((wide ? p.2 : p.1) * k, (wide ? p.1 : p.2) * k) }) { RoundedRectangle(cornerRadius: 1).stroke(Tint.steel, lineWidth: 1.2).frame(width: 13, height: 18).frame(width: 24) }
                    }
                }
            }
            VStack(alignment: .leading, spacing: 0) {
                Small(icon: "rectangle.portrait", help: T("Книжная"), on: g.w <= g.h, text: T("Книжная"), tint: Tint.steel) { e.turnPage(false) }
                Small(icon: "rectangle", help: T("Альбомная"), on: g.w > g.h, text: T("Альбомная"), tint: Tint.steel) { e.turnPage(true) }
            }
        }
        Group2(title: T("Свои поля, см")) { MarginFields(e: e) }
        Group2(title: T("Столбцы")) {
            ForEach(1...3, id: \.self) { n in
                Big(icon: n == 1 ? "text.alignleft" : (n == 2 ? "rectangle.split.2x1.fill" : "rectangle.split.3x1.fill"), title: n == 1 ? T("Один") : (n == 2 ? T("Два") : T("Три")), tint: Tint.steel, on: g.cols == n) { e.columns(n) }
            }
        }
        Group2(title: T("Переносы")) {
            Big(icon: "textformat.abc.dottedunderline", title: T("Переносить слова"), tint: Tint.teal, on: e.book.hyphens) { e.setHyphens(!e.book.hyphens) }
            Small(icon: "nosign", help: T("В абзаце с курсором слова не переносятся: например, в заголовке"), on: e.solidPara, text: T("Не в этом абзаце"), tint: Tint.gray) { e.setSolid(!e.solidPara) }.disabled(!e.book.hyphens)
        }
        LinesGroup(e: e)
        heads
        Group2(title: T("Документ")) { Big(icon: "doc.text.fill", title: T("Сведения о документе…"), tint: Tint.steel) { e.editInfo() } }
    }

    // MARK: Вид

    @ViewBuilder private var view: some View {
        Group2(title: T("Масштаб")) {
            Big(icon: "arrow.left.and.right.square", title: T("По ширине"), tint: Tint.steel) { e.scroll?.fitWidth() }
            Big(icon: "doc.text.magnifyingglass", title: T("Страница целиком"), tint: Tint.steel) { e.scroll?.fitPage() }
            Big(icon: "1.magnifyingglass", title: "100%", tint: Tint.steel) { e.scroll?.zoom(1.25) }
        }
        Group2(title: T("Показать")) {
            Big(icon: "list.bullet.indent", title: T("Список заголовков"), tint: Tint.teal, on: e.outline) { e.openOutline(!e.outline) }
            Big(icon: "ruler", title: T("Линейки"), tint: Tint.blue, on: e.rulers) { e.rulers.toggle() }
            Big(icon: "paragraphsign", title: T("Знаки форматирования"), tint: Tint.violet, on: e.signs) { e.signs.toggle() }
        }
    }

    // MARK: Таблица

    @ViewBuilder private var tableTab: some View {
        let q = e.state
        Group2(title: T("Размещение")) {
            VStack(alignment: .leading, spacing: 0) {
                Small(icon: "rectangle.center.inset.filled", help: T("Таблица стоит отдельно, текст её обтекает. То же самое — просто потянуть её за ручку в углу"), on: q.apart, text: T("Текст вокруг"), tint: Tint.orange) { e.tableWrap(true) }
                Small(icon: "text.justify", help: T("Таблица идёт в тексте и может переходить со страницы на страницу"), on: !q.apart, text: T("В тексте"), tint: Tint.orange) { e.tableWrap(false) }
            }
            VStack(alignment: .leading, spacing: 0) {
                Small(icon: "text.append", help: T("Таблица едет вместе со своим абзацем"), on: q.apart && !q.stay, text: T("Перемещать с текстом"), tint: Tint.blue) { e.tableMoves(true) }
                Small(icon: "pin.fill", help: T("Таблица стоит на месте, а текст перестраивается вокруг"), on: q.apart && q.stay, text: T("Оставаться на странице"), tint: Tint.blue) { e.tableMoves(false) }
                GapSlider(value: q.gap) { e.tableGap($0) }.frame(width: 216, height: 22).padding(.leading, 4)
            }.disabled(!q.apart)
        }
        Group2(title: T("Добавить")) {
            VStack(alignment: .leading, spacing: 0) {
                Small(icon: "rectangle.topthird.inset.filled", help: T("Строка выше"), text: T("Строка выше"), tint: Tint.teal) { e.row(below: false) }
                Small(icon: "rectangle.bottomthird.inset.filled", help: T("Строка ниже"), text: T("Строка ниже"), tint: Tint.teal) { e.row(below: true) }
            }
            VStack(alignment: .leading, spacing: 0) {
                Small(icon: "rectangle.leftthird.inset.filled", help: T("Столбец слева"), text: T("Столбец слева"), tint: Tint.teal) { e.column(right: false) }
                Small(icon: "rectangle.rightthird.inset.filled", help: T("Столбец справа"), text: T("Столбец справа"), tint: Tint.teal) { e.column(right: true) }
            }
        }
        Group2(title: T("Объединение")) {
            VStack(alignment: .leading, spacing: 0) {
                Small(icon: "arrow.right.and.line.vertical.and.arrow.left", help: T("Объединить ячейки"), text: T("Объединить ячейки"), tint: Tint.teal) { e.merge() }
                Small(icon: "arrow.left.and.line.vertical.and.arrow.right", help: T("Разделить ячейку"), text: T("Разделить ячейку"), tint: Tint.teal) { e.split() }
            }
        }
        Group2(title: T("Вид ячеек")) {
            VStack(alignment: .leading, spacing: 2) {
                ColorButton(e: e, icon: "drop.fill", help: T("Заливка ячеек"), none: T("Без заливки"), text: T("Заливка"), key: "cell", first: .theme("accent1", mod: 20, off: 80)) { e.cellShade($0) }
                BorderDrop(e: e)
                HStack(spacing: 2) {
                    ForEach([("top", "arrow.up.to.line", "Текст сверху"), ("center", "arrow.up.and.down", "Текст посередине"), ("bottom", "arrow.down.to.line", "Текст снизу")], id: \.0) { a in Small(icon: a.1, help: T(a.2), tint: Tint.blue) { e.cellAlign(a.0) } }
                }
            }
        }
        Group2(title: T("Данные")) {
            Big(icon: "arrow.up.arrow.down", title: T("Сортировка"), tint: Tint.violet) { sorts = true }.popover(isPresented: $sorts, arrowEdge: .bottom) { SortPanel(e: e) { sorts = false } }
            Big(icon: "sum", title: T("Расчёт"), tint: Tint.green) { math = true }.popover(isPresented: $math, arrowEdge: .bottom) { MathPanel(e: e) { math = false } }
            Small(icon: "arrow.clockwise", help: T("Пересчитать все формулы в таблицах после правки чисел"), text: T("Пересчитать"), tint: Tint.green) { e.reckonAll() }
        }
        Group2(title: T("Размер")) {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 5) {
                    Text(T("Ширина столбца, см")).font(.system(size: 11.5))
                    NumberField(value: (e.cell?.width ?? 0) * 2.54 / 72) { e.columnWidth($0 * 72 / 2.54) }.frame(width: 56, height: 20)
                }
                Small(icon: "equal.square", help: T("Одинаковые столбцы"), text: T("Одинаковые столбцы"), tint: Tint.teal) { e.evenColumns() }
                Small(icon: "rectangle.topthird.inset.filled", help: T("Повторять первую строку на каждой странице"), on: e.hasHeader, text: T("Строка заголовка"), tint: Tint.teal) { e.headerRow() }
            }
        }
        Group2(title: T("Удалить")) {
            VStack(alignment: .leading, spacing: 0) {
                Small(icon: "minus.rectangle", help: T("Удалить строку"), text: T("Удалить строку"), tint: Tint.red) { e.deleteRows() }
                Small(icon: "minus.rectangle.portrait", help: T("Удалить столбец"), text: T("Удалить столбец"), tint: Tint.red) { e.deleteColumns() }
                Small(icon: "trash", help: T("Удалить таблицу"), text: T("Удалить таблицу"), tint: Tint.red) { e.dropTable() }
            }
        }
    }

    // MARK: Рисунок

    @ViewBuilder private var pictureTab: some View {
        let z = e.state.box, k = 2.54 / 72, p = e.state.pic, shape = e.state.figure
        if shape == "chart" { ChartGroup(e: e).disabled(p.locked) } else if !shape.isEmpty { figureStyle(shape).disabled(p.locked) }
        if e.state.math { mathTools.disabled(p.locked) } else if let n = e.state.note { noteTools(n).disabled(p.locked) }
        Group2(title: T("Обтекание текстом")) {
            Drop(icon: p.wrap.icon, text: T(p.wrap.title), help: T("Как текст обходит рисунок"), tint: Tint.orange) { WrapPanel(e: e) }
            VStack(alignment: .leading, spacing: 2) {
                Small(icon: "text.append", help: T("Рисунок едет вместе со своим абзацем"), on: p.wrap != .inline && p.moves, text: T("Перемещать с текстом"), tint: Tint.blue) { e.setMoves(true) }
                Small(icon: "pin.fill", help: T("Рисунок стоит на месте, а текст перестраивается вокруг"), on: p.wrap != .inline && !p.moves, text: T("Оставаться на странице"), tint: Tint.blue) { e.setMoves(false) }
            }.disabled(p.wrap == .inline || p.locked)
        }
        Group2(title: T("Порядок")) {
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 2) {
                    Small(icon: "square.3.layers.3d.top.filled", help: T("На передний план"), tint: Tint.violet) { e.order(.front) }
                    Small(icon: "square.2.layers.3d.top.filled", help: T("На уровень вперёд"), tint: Tint.violet) { e.order(.forward) }
                }
                HStack(spacing: 2) {
                    Small(icon: "square.3.layers.3d.bottom.filled", help: T("На задний план, за текст"), tint: Tint.violet) { e.order(.back) }
                    Small(icon: "square.2.layers.3d.bottom.filled", help: T("На уровень назад"), tint: Tint.violet) { e.order(.backward) }
                }
            }.disabled(p.wrap == .inline)
        }
        Group2(title: T("Размер, см")) {
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 5) { Sym("arrow.left.and.right").foregroundColor(Tint.orange).frame(width: 18); Text(T("Ширина")).font(.system(size: 11.5)).frame(width: 50, alignment: .leading); NumberField(value: Double(z.width) * k) { v in e.resizePicture(v / k, v / k * Double(z.height) / max(1, Double(z.width))) }.frame(width: 60, height: 20) }
                HStack(spacing: 5) { Sym("arrow.up.and.down").foregroundColor(Tint.orange).frame(width: 18); Text(T("Высота")).font(.system(size: 11.5)).frame(width: 50, alignment: .leading); NumberField(value: Double(z.height) * k) { v in e.resizePicture(v / k * Double(z.width) / max(1, Double(z.height)), v / k) }.frame(width: 60, height: 20) }
            }
            Big(icon: "arrow.left.and.right.square", title: T("По ширине текста"), tint: Tint.orange) { let w = e.now.room; e.resizePicture(w, w * Double(z.height) / max(1, Double(z.width))) }
        }.disabled(p.locked)
        if shape.isEmpty { Group2(title: T("Правка")) {
            Big(icon: "slider.horizontal.3", title: T("Коррекция…"), tint: Tint.orange) { e.adjustPicture() }
            Big(icon: "crop", title: T("Обрезать…"), tint: Tint.orange) { e.adjustPicture(crop: true) }
            Big(icon: "person.crop.rectangle", title: T("Удалить фон…"), tint: Tint.pink) { e.removePictureBackground() }
        }.disabled(p.locked) }
        Group2(title: T("Поворот и отражение")) {
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 2) {
                    Small(icon: "rotate.left", help: T("Повернуть влево на 90°"), tint: Tint.teal) { e.turnPicture(-1) }
                    Small(icon: "rotate.right", help: T("Повернуть вправо на 90°"), tint: Tint.teal) { e.turnPicture(1) }
                    Small(icon: "arrow.left.and.right.righttriangle.left.righttriangle.right", help: T("Отразить слева направо"), tint: Tint.teal) { e.flipPicture(across: true) }
                    Small(icon: "arrow.up.and.down.righttriangle.up.righttriangle.down", help: T("Отразить сверху вниз"), tint: Tint.teal) { e.flipPicture(across: false) }
                }
                HStack(spacing: 5) { Text(T("Угол")).font(.system(size: 11.5)); NumberField(value: p.angle, digits: 0) { e.setAngle($0) }.frame(width: 50, height: 20); Text("°").font(.system(size: 11.5)) }.padding(.leading, 4)
            }
        }.disabled(p.locked || shape == "chart")
        Group2(title: T("Место")) {
            ForEach([("left", "text.alignleft", "По левому краю"), ("center", "text.aligncenter", "По центру"), ("right", "text.alignright", "По правому краю")], id: \.0) { a in Small(icon: a.1, help: T(a.2), on: e.state.align == a.0, tint: Tint.blue) { e.alignPicture(a.0) } }
        }.disabled(p.locked)
        Group2(title: T("Защита")) { Big(icon: p.locked ? "lock.fill" : "lock.open", title: p.locked ? T("Разблокировать") : T("Заблокировать"), tint: p.locked ? Tint.red : Tint.gray, on: p.locked) { e.lockPicture() } }
        if shape.isEmpty { Group2(title: T("Файл")) {
            Big(icon: "arrow.uturn.backward.circle", title: T("Вернуть исходный"), tint: Tint.red) { e.revertPicture() }.disabled(p.locked || !e.canRevertPicture)
            Big(icon: "photo.on.rectangle", title: T("Заменить…"), tint: Tint.orange) { e.replacePicture() }.disabled(p.locked)
            Big(icon: "square.and.arrow.up", title: T("Сохранить в файл…"), tint: Tint.orange) { e.savePicture() }
        } }
    }

    private var mathTools: some View {
        Group2(title: T("Формула")) {
            Big(icon: "function", title: T("Изменить формулу…"), tint: Tint.blue) { e.editFormula() }
            Big(icon: "text.insert", title: T("Вернуть в текст"), tint: Tint.teal) { if let s = e.mathSpot { e.mathToLine(s) } }
        }
    }
    /// Как текст стоит внутри надписи или фигуры
    private func noteTools(_ n: NoteState) -> some View {
        Group2(title: T("Текст внутри")) {
            VStack(alignment: .leading, spacing: 0) {
                Small(icon: "arrow.right", help: T("Обычный текст, слева направо"), on: n.turn == 0, text: T("Обычный"), tint: Tint.blue) { e.noteTurn(0) }
                Small(icon: "arrow.down", help: T("Текст боком, читается сверху вниз"), on: n.turn == 90, text: T("Сверху вниз"), tint: Tint.blue) { e.noteTurn(90) }
                Small(icon: "arrow.up", help: T("Текст боком, читается снизу вверх"), on: n.turn == 270, text: T("Снизу вверх"), tint: Tint.blue) { e.noteTurn(270) }
            }
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 2) {
                    ForEach([("t", "align.vertical.top", "Прижать к верху"), ("ctr", "align.vertical.center", "По середине"), ("b", "align.vertical.bottom", "Прижать к низу")], id: \.0) { a in Small(icon: a.1, help: T(a.2), on: n.hold == a.0, tint: Tint.teal) { e.noteHold(a.0) } }
                }
                Drop(icon: "rectangle.inset.filled", text: T("Поля"), help: T("Расстояние от края до текста"), tint: Tint.teal) {
                    DropTitle(T("Поля, мм"))
                    ForEach([0.0, 1, 2, 3, 5, 8], id: \.self) { v in DropRow(title: String(format: "%g", v) + " " + T("мм"), tint: Tint.teal, action: { e.notePad(v) }) { Sym("rectangle.inset.filled").frame(width: 24) } }
                }
            }
            Big(icon: "arrow.up.and.down.text.horizontal", title: T("По размеру текста"), tint: Tint.green, on: n.auto) { e.noteAuto(!n.auto) }
        }
    }
    private static let dashes: [(id: String, name: String, dash: [CGFloat])] = [("solid", "Сплошная", []), ("sysDot", "Точки", [2, 2]), ("dash", "Штрихи", [8, 6]), ("lgDash", "Длинные штрихи", [16, 6]), ("dashDot", "Штрих-пунктир", [8, 6, 2, 6])]
    /// Вид фигуры или линии: те же инструменты, что в «Презентации»
    private func figureStyle(_ kind: String) -> some View {
        let line = kind == "line"
        let note = kind == "note", fill = note ? "note.fill" : "shape.fill", rim = line ? "line.line" : (note ? "note.line" : "shape.line")
        return Group2(title: T(line ? "Стиль линии" : (note ? "Стиль надписи" : "Стиль фигуры"))) {
            VStack(alignment: .leading, spacing: 0) {
                if !line { ColorButton(e: e, icon: "paintbrush.fill", help: T("Заливка фигуры"), none: T("Без заливки"), text: T("Заливка"), key: fill, first: .theme(note ? "bg1" : "accent1", mod: 100, off: 0)) { e.figureFill($0) } }
                ColorButton(e: e, icon: "pencil", help: T("Цвет контура"), none: line ? nil : T("Без контура"), text: T(line ? "Цвет" : "Контур"), key: rim, first: .theme(note ? "tx1" : "accent1", mod: line || note ? 100 : 75, off: 0)) { e.figureLine($0) }
            }
            VStack(alignment: .leading, spacing: 0) {
                Drop(icon: "lineweight", text: T("Толщина"), help: T("Толщина контура"), tint: Tint.violet) {
                    DropTitle(T("Толщина контура"))
                    ForEach([0.25, 0.5, 0.75, 1, 1.5, 2.25, 3, 4.5, 6], id: \.self) { w in DropRow(title: String(format: "%g", w) + " " + T("пт"), tint: Tint.violet, action: { e.figureWidth(w) }) { LineSample(width: w) } }
                }
                Drop(icon: "line.3.horizontal", text: T("Штрихи"), help: T("Вид линии"), tint: Tint.violet) {
                    DropTitle(T("Вид линии"))
                    ForEach(Ribbon.dashes, id: \.id) { d in DropRow(title: T(d.name), tint: Tint.violet, action: { e.figureDash(d.id) }) { LineSample(dash: d.dash) } }
                }
                if line {
                    Drop(icon: "arrow.right", text: T("Стрелки"), help: T("Стрелки на концах линии"), tint: Tint.violet) {
                        DropTitle(T("Стрелки на концах линии"))
                        DropRow(title: T("Без стрелок"), tint: Tint.violet, action: { e.figureArrows(false, false) }) { LineSample() }
                        DropRow(title: T("В конце"), tint: Tint.violet, action: { e.figureArrows(false, true) }) { LineSample(tail: true) }
                        DropRow(title: T("В начале"), tint: Tint.violet, action: { e.figureArrows(true, false) }) { LineSample(head: true) }
                        DropRow(title: T("С обеих сторон"), tint: Tint.violet, action: { e.figureArrows(true, true) }) { LineSample(head: true, tail: true) }
                    }
                }
            }
            if !line {
                Big(icon: "square.on.circle", title: T("Изменить фигуру"), tint: Tint.green) { change = true }
                    .popover(isPresented: $change, arrowEdge: .bottom) { ShapeGallery(e: e) { e.changeFigure($0) } }
            }
        }
    }
}

/// Движок «До текста»: один и тот же у рисунка и у таблицы. Пока его тянут, показывает миллиметры, а применяется, когда отпустили
struct GapSlider: View {
    let value: Double, set: (Double) -> Void
    @State private var now: Double
    @State private var held = false
    init(value: Double, set: @escaping (Double) -> Void) { self.value = value; self.set = set; _now = State(initialValue: value) }
    var body: some View {
        HStack(spacing: 8) {
            Text(T("До текста, мм")).font(.system(size: 11.5)).fixedSize()
            Slider(value: $now, in: 0...43, onEditingChanged: { on in held = on; if !on { set(now) } }).controlSize(.small)
            Text(String(format: "%.0f", now * 25.4 / 72)).font(.system(size: 11.5)).monospacedDigit().frame(width: 20, alignment: .trailing)
        }.onChange(of: value) { v in if !held { now = v } }
    }
}

/// Обтекание: вид, расстояние до текста и порог прозрачности для контура
struct WrapPanel: View {
    @ObservedObject var e: Editor
    @State private var level: Double
    init(e: Editor) { self.e = e; _level = State(initialValue: Habit.number("pic.level", 50)) }
    private static let notes: [Wrap: String] = [.auto: "Текст с той стороны, где больше места", .around: "Текст сверху, снизу и с обеих сторон", .shape: "По контуру рисунка с прозрачным фоном", .above: "Сбоку от рисунка текста нет", .none: "Рисунок лежит поверх текста или под ним", .inline: "Как большая буква внутри строки"]
    var body: some View {
        let p = e.state.pic
        VStack(alignment: .leading, spacing: 3) {
            DropTitle(T("Обтекание текстом"))
            ForEach(Wrap.allCases.filter { $0 != .inline || e.state.note == nil }, id: \.self) { w in
                Button { e.setWrap(w) } label: {
                    HStack(spacing: 9) {
                        Sym(w.icon).font(.system(size: 15)).foregroundColor(p.wrap == w ? .white : Tint.orange).frame(width: 30, height: 26).background(RoundedRectangle(cornerRadius: 6).fill(p.wrap == w ? Tint.orange : Tint.orange.opacity(0.14)))
                        VStack(alignment: .leading, spacing: 0) {
                            Text(T(w.title)).font(.system(size: 12.5, weight: p.wrap == w ? .semibold : .regular))
                            Text(T(WrapPanel.notes[w] ?? "")).font(.system(size: 10.5)).foregroundColor(.secondary)
                        }
                        Spacer(minLength: 0)
                    }.padding(4)
                }.buttonStyle(RibbonButton(on: p.wrap == w, tint: Tint.orange))
            }
            if ![.none, .inline].contains(p.wrap) {
                Divider().padding(.vertical, 4)
                GapSlider(value: p.gap) { e.setGap($0) }.padding(.horizontal, 6)
            }
            if p.wrap == .shape {
                HStack(spacing: 8) {
                    Text(T("Порог, %")).font(.system(size: 11.5)).frame(width: 96, alignment: .leading).help(T("С какой прозрачности место считается пустым и туда заходит текст"))
                    Slider(value: $level, in: 2...98, onEditingChanged: { on in if !on { e.setLevel(level) } }).controlSize(.small)
                    Text(String(format: "%.0f", level)).font(.system(size: 11.5)).monospacedDigit().frame(width: 22, alignment: .trailing)
                }.padding(.horizontal, 6)
            }
        }.frame(width: 300).disabled(p.locked)
    }
}

// MARK: - Мелкие панели и образцы

private struct UnderSample: View {
    let kind: String
    var body: some View {
        Path { p in
            let y: CGFloat = 8
            p.move(to: CGPoint(x: 0, y: y)); p.addLine(to: CGPoint(x: 40, y: y))
            if kind == "double" { p.move(to: CGPoint(x: 0, y: y + 3)); p.addLine(to: CGPoint(x: 40, y: y + 3)) }
        }.stroke(style: StrokeStyle(lineWidth: kind == "thick" ? 2.5 : 1.2, dash: kind == "dotted" ? [1.5, 2] : (kind == "dash" ? [5, 3] : (kind == "words" ? [14, 6] : [])))).frame(width: 40, height: 14)
    }
}
private struct MarginSample: View {
    let t: Double, b: Double, l: Double, r: Double
    var body: some View {
        ZStack(alignment: .topLeading) {
            Rectangle().stroke(Tint.steel, lineWidth: 1)
            Rectangle().fill(Tint.steel.opacity(0.3)).frame(width: 21 - l - r, height: 29.7 - t - b).offset(x: l, y: t)
        }.frame(width: 21, height: 29.7).frame(width: 30, height: 32)
    }
}
struct StyleTile: View {
    @ObservedObject var e: Editor
    let id: String, name: String
    var wide = false
    init(e: Editor, id: String, name: String, wide: Bool = false) { self.e = e; self.id = id; self.name = name; self.wide = wide }
    var body: some View {
        let p = W("pPr", nil, [], [W("pStyle", id)]), l = e.book.base(p), on = e.state.style == id
        let dark = NSApp.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        Button { e.style(id) } label: {
            VStack(spacing: 2) {
                Text("АаБбВв").font(Font(Fonts.font(l.font, min(19, max(10, l.size * 0.8)), bold: l.bold, italic: l.italic) as CTFont)).foregroundColor(dark ? .primary : Color(nsColor: l.color?.ns ?? .black)).lineLimit(1).frame(height: 32)
                Text(name).font(.system(size: 10)).foregroundColor(.secondary).lineLimit(1)
            }.padding(.horizontal, 6).frame(width: wide ? 148 : 82, height: wide ? 54 : 60)
                .background(RoundedRectangle(cornerRadius: 6).fill(on ? Tint.blue.opacity(0.14) : Theme.card)).overlay(RoundedRectangle(cornerRadius: 6).stroke(on ? Tint.blue : Theme.line, lineWidth: on ? 1.5 : 0.75))
        }.buttonStyle(.plain).help(name).contextMenu {
            Button(T("Обновить по выделенному")) { e.matchStyle(id) }
            Button(T("Изменить…")) { e.editStyle(id) }
            if e.book.isOwn(id) { Button(T("Удалить стиль")) { e.dropStyle(id) } }
        }
    }
}
struct BorderDrop: View {
    @ObservedObject var e: Editor
    @State private var open = false
    @State private var color = Habit.color("border.color")
    @State private var width = Habit.number("border.width", 0.5)
    init(e: Editor) { self.e = e }
    private func tile(_ k: String, _ icon: String, _ name: String) -> some View {
        Button { e.cellBorder(k, color, width); open = false } label: { VStack(spacing: 3) { Sym(icon).font(.system(size: 17)).foregroundColor(Tint.violet); Text(T(name)).font(.system(size: 10.5)) }.frame(width: 72, height: 46) }.buttonStyle(RibbonButton(tint: Tint.violet))
    }
    var body: some View {
        Button { open = true } label: { HStack(spacing: 5) { Sym("squareshape.split.2x2").font(.system(size: 13)).foregroundColor(Tint.violet).frame(width: 20); Text(T("Границы")).font(.system(size: 11.5)); Image(systemName: "chevron.down").font(.system(size: 7, weight: .bold)).foregroundColor(.secondary) }.padding(.horizontal, 2).frame(height: 22) }
            .buttonStyle(RibbonButton(on: open, tint: Tint.violet))
            .popover(isPresented: $open, arrowEdge: .bottom) {
                VStack(alignment: .leading, spacing: 9) {
                    HStack(spacing: 4) { tile("all", "squareshape.split.2x2", "Все"); tile("outer", "square", "Снаружи"); tile("none", "square.dashed", "Без границ") }
                    HStack(spacing: 8) {
                        Text(T("Толщина, пт")).font(.system(size: 11.5))
                        Picker("", selection: Binding(get: { width }, set: { width = $0; Habit.set("border.width", $0) })) { ForEach([0.25, 0.5, 1, 1.5, 2.25, 3], id: \.self) { Text(String(format: "%g", $0)).tag($0) } }.labelsHidden().frame(width: 74)
                        ColorButton(e: e, icon: "pencil.line", help: T("Цвет границ"), none: T("Автоматический"), key: "borderpick", first: .rgb("000000")) { c in color = c; Habit.set("border.color", c) }
                    }
                }.padding(12)
            }
    }
}
struct NumberPanel: View {
    @ObservedObject var e: Editor
    @Environment(\.dismiss) private var dismiss
    init(e: Editor) { self.e = e }
    private func spot(_ icon: String, _ help: String, _ top: Bool, _ a: String) -> some View {
        Button { dismiss(); DispatchQueue.main.async { e.pageNumber(top: top, a) } } label: { Sym(icon).font(.system(size: 15, weight: .medium)).foregroundColor(Tint.violet).frame(width: 46, height: 32) }.buttonStyle(RibbonButton(tint: Tint.violet)).help(T(help))
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            DropTitle(T("Место номера на странице"))
            HStack(spacing: 2) { spot("arrow.up.left", "Сверху слева", true, "left"); spot("arrow.up", "Сверху в середине", true, "center"); spot("arrow.up.right", "Сверху справа", true, "right") }
            HStack(spacing: 2) { spot("arrow.down.left", "Снизу слева", false, "left"); spot("arrow.down", "Снизу в середине", false, "center"); spot("arrow.down.right", "Снизу справа", false, "right") }
            if e.head != nil {
                Divider()
                DropRow(title: T("Номер страницы здесь"), tint: Tint.violet, action: { e.putField("PAGE") }) { Text("5").bold().frame(width: 24) }
                DropRow(title: T("Число страниц здесь"), tint: Tint.violet, action: { e.putField("NUMPAGES") }) { Text("30").bold().frame(width: 24) }
            }
        }.padding(10)
    }
}
struct GapPanel: View {
    @ObservedObject var e: Editor
    init(e: Editor) { self.e = e }
    private func row(_ icon: String, _ t: String, _ v: Double, _ set: @escaping (Double) -> Void) -> some View {
        HStack(spacing: 6) { Sym(icon).foregroundColor(Tint.blue).frame(width: 20); Text(T(t)).font(.system(size: 12)).frame(width: 130, alignment: .leading); NumberField(value: v, digits: 1, set: set).frame(width: 62, height: 20) }
    }
    var body: some View {
        let s = e.state, l = e.now.look(e.sel.location), cm = 2.54 / 72
        VStack(alignment: .leading, spacing: 8) {
            Text(T("Междустрочный интервал")).font(.system(size: 11, weight: .semibold)).foregroundColor(.secondary)
            HStack(spacing: 3) {
                ForEach([1.0, 1.15, 1.25, 1.5, 2, 2.5], id: \.self) { v in
                    let on = s.rule == "auto" && abs(s.line / 240 - v) < 0.01
                    Button { e.spacing(line: v * 240) } label: { Text(String(format: "%g", v)).font(.system(size: 12, weight: on ? .bold : .regular)).foregroundColor(on ? .white : .primary).frame(width: 38, height: 24).background(RoundedRectangle(cornerRadius: 5).fill(on ? Tint.blue : Tint.blue.opacity(0.10))) }.buttonStyle(.plain)
                }
            }
            Divider()
            Text(T("Между абзацами, пт")).font(.system(size: 11, weight: .semibold)).foregroundColor(.secondary)
            row("arrow.up.to.line", "Перед абзацем", s.before) { e.gaps(before: max(0, $0), after: nil) }
            row("arrow.down.to.line", "После абзаца", s.after) { e.gaps(before: nil, after: max(0, $0)) }
            Divider()
            Text(T("Отступы, см")).font(.system(size: 11, weight: .semibold)).foregroundColor(.secondary)
            row("arrow.right.to.line", "Слева", l.left * cm) { e.indents(left: $0 / cm, right: nil, first: nil) }
            row("arrow.left.to.line", "Справа", l.right * cm) { e.indents(left: nil, right: $0 / cm, first: nil) }
            row("increase.indent", "Первая строка", l.first * cm) { e.indents(left: nil, right: nil, first: $0 / cm) }
        }.padding(14)
    }
}
struct MarginFields: View {
    @ObservedObject var e: Editor
    init(e: Editor) { self.e = e }
    private func field(_ t: String, _ v: Double, _ set: @escaping (Double) -> Void) -> some View {
        HStack(spacing: 5) { Text(T(t)).font(.system(size: 11.5)).frame(width: 46, alignment: .leading); NumberField(value: v * 2.54 / 72) { set(max(0, $0) * 72 / 2.54) }.frame(width: 54, height: 20) }
    }
    var body: some View {
        let g = e.geo
        VStack(spacing: 5) { field("Сверху", g.top) { e.margins($0, g.bottom, g.left, g.right) }; field("Снизу", g.bottom) { e.margins(g.top, $0, g.left, g.right) } }
        VStack(spacing: 5) { field("Слева", g.left) { e.margins(g.top, g.bottom, $0, g.right) }; field("Справа", g.right) { e.margins(g.top, g.bottom, g.left, $0) } }
    }
}

// MARK: - Окно

struct PagesHost: NSViewRepresentable {
    let e: Editor
    func makeNSView(context: Context) -> PageScroll {
        let s = PageScroll()
        s.setup(e)
        e.scroll = s
        DispatchQueue.main.async { if let v = e.pane { v.window?.makeFirstResponder(v) }; e.update(); e.recount(); e.queueRefresh() }
        return s
    }
    func updateNSView(_ s: PageScroll, context: Context) {}
}

struct EditorView: View {
    @ObservedObject var e: Editor
    @State private var lang = 0
    init(e: Editor) { self.e = e }
    var body: some View {
        VStack(spacing: 0) {
            Ribbon(e: e)
            DictationBar(e: e)
            if e.head != nil {
                HStack(spacing: 10) {
                    Sym(e.head?.top == true ? "rectangle.topthird.inset.filled" : "rectangle.bottomthird.inset.filled").foregroundColor(Tint.violet)
                    Text(e.head?.top == true ? T("Верхний колонтитул") : T("Нижний колонтитул")).font(.system(size: 12, weight: .semibold))
                    Text(T("Он одинаков на всех страницах. Щёлкните по тексту или нажмите Esc, чтобы закончить")).font(.system(size: 11.5)).foregroundColor(.secondary)
                    Spacer()
                    Button(T("Готово")) { e.closeHead() }.controlSize(.small)
                }.padding(.horizontal, 14).frame(height: 30).background(Tint.violet.opacity(0.12))
            }
            if e.rulers {
                HStack(spacing: 0) {
                    TabKindButton(e: e).frame(width: RulerView.size, height: RulerView.size)
                    RulerHost(e: e, tall: false)
                }.frame(height: RulerView.size)
            }
            // Листы остаются на своём месте в разметке, поэтому не пересоздаются вместе с линейками
            HStack(spacing: 0) {
                if e.outline { OutlinePane(e: e); Rectangle().fill(Theme.line).frame(width: 1) }
                if e.rulers { RulerHost(e: e, tall: true).frame(width: RulerView.size) }
                PagesHost(e: e).frame(maxWidth: .infinity, maxHeight: .infinity)
                if e.side { Rectangle().fill(Theme.line).frame(width: 1); ReviewPane(e: e) }
            }
            Rectangle().fill(Theme.line).frame(height: 1)
            StatusBar(e: e)
        }
        .accentColor(Theme.accent)
        .frame(minWidth: 820, minHeight: 520)
        .onReceive(NotificationCenter.default.publisher(for: .languageChanged)) { _ in lang += 1; e.update() }
        .onReceive(NotificationCenter.default.publisher(for: .fontsReady)) { _ in e.refreshFonts() }
    }
}

struct StatusBar: View {
    @ObservedObject var e: Editor
    init(e: Editor) { self.e = e }
    private func hint(_ t: String) -> String {
        switch t {
        case InkHand.rub: return "Проведите по линиям, чтобы стереть. Esc — закончить"
        case InkHand.shape + "note": return "Растяните надпись на листе. Щелчок — обычный размер. Esc — отмена"
        case let s where s.hasPrefix(InkHand.shape): return "Растяните фигуру на листе. Щелчок — обычный размер, с ⇧ — ровная. Esc — отмена"
        case InkHand.lasso: return "Обведите то, что нужно выбрать. Esc — отмена"
        default: return InkBox.shared.pad ? "Один палец рисует, два двигают перо. Esc — закончить" : "Рисуйте прямо на листе. С ⇧ — прямая линия. Esc — закончить"
        }
    }
    var body: some View {
        HStack(spacing: 12) {
            Text(Tf("Страница %@ из %@", String(e.page), String(e.total)))
            Text(Tf("Слов: %@", e.words.formatted()))
            Group {
                if e.tracking { Button { e.tab = "review" } label: { HStack(spacing: 4) { Circle().fill(Tint.red).frame(width: 7, height: 7); Text(T("Исправления записываются")) }.foregroundColor(Tint.red) }.buttonStyle(.plain) }
                if !e.side, e.remarks.count + e.changes.count > 0 { Button { e.side = true } label: { HStack(spacing: 4) { Image(systemName: "text.bubble.fill"); Text(Tf("Примечаний: %@, правок: %@", String(e.remarks.count), String(e.changes.count))) }.foregroundColor(Tint.orange) }.buttonStyle(.plain).help(T("Открыть список")) }
            }
            if let d = e.savedAt {
                HStack(spacing: 4) { Image(systemName: "checkmark.circle.fill").font(.system(size: 10.5)); Text(Tf("Сохранено в %@", DateFormatter.localizedString(from: d, dateStyle: .none, timeStyle: .short))).fontWeight(.medium) }
                    .foregroundColor(Tint.green).padding(.horizontal, 8).padding(.vertical, 2).background(Capsule().fill(Tint.green.opacity(0.14))).fixedSize().transition(.opacity)
            }
            Group {
                if let t = e.tool { Text(T(hint(t))).foregroundColor(Tint.violet) }
                if e.painter != nil { Text(T("Выделите текст, к которому применить формат")).foregroundColor(Tint.violet) }
            }
            let miss = Fonts.missing.sorted()
            if !miss.isEmpty {
                Label(Tf("Нет шрифтов: %@", miss.prefix(3).joined(separator: ", ") + (miss.count > 3 ? "…" : "")), systemImage: "exclamationmark.triangle").foregroundColor(.secondary)
                    .help(T("Этих шрифтов нет на Mac, поэтому на экране они заменены похожими. В файле остаются исходные названия.") + "\n" + miss.joined(separator: "\n"))
            }
            Spacer()
            Small(icon: "minus.magnifyingglass", help: T("Уменьшить")) { e.scroll?.zoom(e.zoom / 1.15) }
            Slider(value: Binding(get: { min(4, e.zoom) }, set: { e.scroll?.zoom($0) }), in: 0.3...4).controlSize(.mini).frame(width: 130)
            Small(icon: "plus.magnifyingglass", help: T("Увеличить")) { e.scroll?.zoom(e.zoom * 1.15) }
            Text("\(Int((e.zoom / 1.25 * 100).rounded()))%").monospacedDigit().frame(width: 40, alignment: .trailing)
        }.font(.system(size: 11.5)).padding(.horizontal, 12).frame(height: 27).background(Theme.bar)
    }
}
