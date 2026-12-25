// Лента в привычной раскладке: вкладки, группы кнопок, под ними слайд, слева миниатюры, внизу заметки и масштаб.
import AppKit
import SwiftUI
import UniformTypeIdentifiers

enum Theme {
    static func dyn(_ l: NSColor, _ d: NSColor) -> Color {
        Color(nsColor: NSColor(name: nil) { $0.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? d : l })
    }
    static let accent = dyn(NSColor(srgbRed: 0.80, green: 0.33, blue: 0.06, alpha: 1), NSColor(srgbRed: 1.0, green: 0.55, blue: 0.25, alpha: 1))
    static let bar = dyn(NSColor(white: 0.965, alpha: 1), NSColor(white: 0.19, alpha: 1))
    static let side = dyn(NSColor(white: 0.945, alpha: 1), NSColor(white: 0.155, alpha: 1))
    static let line = dyn(NSColor.black.withAlphaComponent(0.13), NSColor.white.withAlphaComponent(0.12))
    static let hover = Color.primary.opacity(0.08)
    static let card = dyn(NSColor(white: 1, alpha: 0.75), NSColor(white: 1, alpha: 0.045))
}

/// Кнопка ленты: подсветка под указателем, «включённое» состояние
struct RibbonButton: ButtonStyle {
    var on = false
    var tint = Theme.accent
    func makeBody(configuration: Configuration) -> some View { Inner(c: configuration, on: on, tint: tint) }
    private struct Inner: View {
        let c: ButtonStyleConfiguration, on: Bool, tint: Color
        @State private var hover = false
        @Environment(\.isEnabled) private var enabled
        var body: some View {
            c.label
                .background(RoundedRectangle(cornerRadius: 5, style: .continuous).fill(c.isPressed ? tint.opacity(0.32) : (on ? tint.opacity(0.22) : (hover && enabled ? tint.opacity(0.11) : .clear))))
                .opacity(enabled ? 1 : 0.35)
                .contentShape(Rectangle())
                .onHover { hover = $0 }
        }
    }
}

// MARK: - Палитра цветов

struct Palette: View {
    @ObservedObject var e: Editor
    var none: String?
    let pick: (ColorSpec?) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var custom = Color.orange
    private static let base = ["bg1", "tx1", "bg2", "tx2", "accent1", "accent2", "accent3", "accent4", "accent5", "accent6"]
    private static let standard = ["C00000", "FF0000", "FFC000", "FFFF00", "92D050", "00B050", "00B0F0", "0070C0", "002060", "7030A0"]

    private func rows(_ ctx: Ctx) -> [[(ColorSpec, NSColor)]] {
        var out: [[(ColorSpec, NSColor)]] = []
        for r in 0..<6 {
            out.append(Palette.base.map { (n: String) -> (ColorSpec, NSColor) in
                let c = ctx.themeColor(n), h = c.hsl
                let v: (Int, Int)
                if r == 0 { v = (100, 0) }
                else if h.l > 0.9 { v = ([95, 85, 75, 65, 50][r - 1], 0) }
                else if h.l < 0.1 { v = [(50, 50), (65, 35), (75, 25), (85, 15), (95, 5)][r - 1] }
                else { v = [(20, 80), (40, 60), (60, 40), (75, 0), (50, 0)][r - 1] }
                let k = RGBA(h: h.h, s: h.s, l: h.l * Double(v.0) / 100 + Double(v.1) / 100, a: 1)
                return (ColorSpec.theme(n, mod: v.0, off: v.1), r == 0 ? c.ns : k.ns)
            })
        }
        return out
    }
    private func cell(_ s: ColorSpec, _ c: NSColor) -> some View {
        Button { pick(s); dismiss() } label: {
            RoundedRectangle(cornerRadius: 3).fill(Color(nsColor: c)).overlay(RoundedRectangle(cornerRadius: 3).stroke(Theme.line)).frame(width: 20, height: 18)
        }.buttonStyle(.plain)
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let p = e.part {
                Text(T("Цвета темы")).font(.system(size: 11, weight: .semibold))
                let list = rows(Ctx(e.deck, p))
                ForEach(0..<list.count, id: \.self) { r in
                    HStack(spacing: 4) { ForEach(0..<list[r].count, id: \.self) { i in cell(list[r][i].0, list[r][i].1) } }
                }
            }
            Text(T("Стандартные цвета")).font(.system(size: 11, weight: .semibold)).padding(.top, 2)
            HStack(spacing: 4) { ForEach(Palette.standard, id: \.self) { h in cell(.rgb(h), (RGBA(hex: h) ?? .black).ns) } }
            Divider()
            HStack {
                if let n = none { Button(n) { pick(nil); dismiss() } }
                Spacer()
                ColorPicker(T("Другой цвет"), selection: $custom, supportsOpacity: false).font(.system(size: 11))
                Button(T("Применить")) {
                    if let c = NSColor(custom).usingColorSpace(.sRGB) { pick(.rgb(RGBA(r: Double(c.redComponent), g: Double(c.greenComponent), b: Double(c.blueComponent)).hex)) }
                    dismiss()
                }
            }.controlSize(.small)
        }.padding(12)
    }
}

/// Кнопка цвета: слева значок применяет последний цвет, справа стрелка открывает палитру
struct ColorButton: View {
    @ObservedObject var e: Editor
    let icon: String, help: String
    var none: String?
    var text: String?
    var key: String?                 // под каким именем запоминается последний цвет
    @State var last: ColorSpec
    let pick: (ColorSpec?) -> Void
    @State private var open = false
    private var shown: Color {
        guard let p = e.part else { return .gray }
        return Color(nsColor: (Ctx(e.deck, p).color(in: XNode("x", [], [last.node])) ?? .black).ns)
    }
    var body: some View {
        HStack(spacing: 0) {
            Button { pick(last) } label: {
                HStack(spacing: 5) {
                    VStack(spacing: 1) { Image(systemName: icon).font(.system(size: 12)).frame(height: 14); Rectangle().fill(shown).frame(width: 16, height: 3) }.frame(width: 20)
                    if let t = text { Text(t).font(.system(size: 11.5)) }
                }.padding(.horizontal, 2).frame(height: 23)
            }.buttonStyle(RibbonButton()).help(help)
            Button { open = true } label: { Image(systemName: "chevron.down").font(.system(size: 7, weight: .bold)).frame(width: 12, height: 23) }
                .buttonStyle(RibbonButton())
                .popover(isPresented: $open, arrowEdge: .bottom) { Palette(e: e, none: none) { c in if let c = c { last = c; if let k = key { Habit.set("last." + k, c) } }; pick(c) } }
        }.onAppear { if let k = key, let c = Habit.color("last." + k) { last = c } }
    }
}

/// Поле со списком (размер шрифта): можно выбрать и можно набрать
struct Combo: NSViewRepresentable {
    let value: String, items: [String]
    let pick: (String) -> Void
    func makeCoordinator() -> C { C(self) }
    final class C: NSObject, NSComboBoxDelegate {
        var p: Combo
        init(_ p: Combo) { self.p = p }
        func comboBoxSelectionDidChange(_ n: Notification) {
            guard let b = n.object as? NSComboBox, b.indexOfSelectedItem >= 0, b.indexOfSelectedItem < p.items.count else { return }
            let v = p.items[b.indexOfSelectedItem]
            DispatchQueue.main.async { if v != self.p.value { self.p.pick(v) } }
        }
        @objc func enter(_ b: NSComboBox) { let v = b.stringValue; if !v.isEmpty, v != p.value { p.pick(v) } }
    }
    func makeNSView(context: Context) -> NSComboBox {
        let b = NSComboBox()
        b.controlSize = .small; b.font = .systemFont(ofSize: 11)
        b.numberOfVisibleItems = 20; b.completes = true
        b.addItems(withObjectValues: items)
        b.delegate = context.coordinator
        b.target = context.coordinator; b.action = #selector(C.enter(_:))
        (b.cell as? NSComboBoxCell)?.sendsActionOnEndEditing = false
        return b
    }
    func updateNSView(_ b: NSComboBox, context: Context) {
        context.coordinator.p = self
        if b.numberOfItems != items.count { b.removeAllItems(); b.addItems(withObjectValues: items) }
        if b.currentEditor() == nil, b.stringValue != value { b.stringValue = value }
    }
}

struct TableGrid: View {
    let pick: (Int, Int) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var r = 0
    @State private var c = 0
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(r > 0 ? "\(c) × \(r)" : T("Вставка таблицы")).font(.system(size: 11, weight: .semibold))
            VStack(spacing: 2) {
                ForEach(1...8, id: \.self) { y in
                    HStack(spacing: 2) {
                        ForEach(1...10, id: \.self) { x in
                            Rectangle().fill(x <= c && y <= r ? Theme.accent.opacity(0.2) : Color.clear).overlay(Rectangle().stroke(x <= c && y <= r ? Theme.accent : Theme.line)).frame(width: 18, height: 18)
                                .contentShape(Rectangle())
                                .onHover { if $0 { r = y; c = x } }
                                .onTapGesture { pick(y, x); dismiss() }
                        }
                    }
                }
            }
        }.padding(12)
    }
}

// MARK: - Лента

struct Ribbon: View {
    @ObservedObject var e: Editor
    @State private var shapes = false
    @State private var change = false
    @State private var table = false
    @State private var charts = false
    @State private var joining = false
    @State private var background = false
    @State private var shadowOpen = false
    @State private var lettersOpen = false
    @State private var lookOpen = false
    @State private var presenterOn = Show.usesPresenter
    @State private var quietOn = Quiet.enabled
    @State private var softOpen = false
    @State private var voice = false
    @State private var mirrorOpen = false
    @State private var stylesOpen = false

    private static let pairs = [("Arial", "Arial"), ("Georgia", "Georgia"), ("Georgia", "Arial"), ("Verdana", "Verdana"), ("Trebuchet MS", "Trebuchet MS"), ("Times New Roman", "Times New Roman"), ("Calibri", "Calibri")]

    private var tabs: [(String, String)] {
        var t = [("home", "Главная"), ("draw", "Рисование"), ("design", "Дизайн"), ("trans", "Переходы"), ("anim", "Анимация"), ("show", "Показ слайдов"), ("rec", "Запись"), ("review", "Рецензирование"), ("view", "Вид")]
        if e.masterMode { t = t.filter { ["home", "draw", "design", "view"].contains($0.0) } }
        let k = e.kind
        if k == .table { t.append(("table", "Таблица")) }
        if ![.none, .ink, .table, .smartArt, .other].contains(k) { t.append(("format", k.tabTitle)) }
        return t
    }
    private var current: String { tabs.contains { $0.0 == e.tab } ? e.tab : "home" }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 2) {
                Small(icon: "square.and.arrow.down", help: T("Сохранить"), tint: Tint.blue) { e.document?.save(nil) }
                Small(icon: "arrow.uturn.backward", help: T("Отменить")) { Actions.undo(e) }
                Small(icon: "arrow.uturn.forward", help: T("Вернуть")) { Actions.redo(e) }
                Rectangle().fill(Theme.line).frame(width: 1, height: 16).padding(.horizontal, 4)
                // В узком окне вкладки прокручиваются, а не налезают друг на друга
                ScrollView(.horizontal, showsIndicators: false) { HStack(spacing: 2) { ForEach(tabs, id: \.0) { t in tabButton(t.0, t.1) } } }.fixedSize(horizontal: false, vertical: true)
                FormatButton(e: e).padding(.horizontal, 4)
                Button { Actions.show(e, from: e.index) } label: {
                    HStack(spacing: 6) { Image(systemName: "play.fill").font(.system(size: 9.5)); Text(T("Показать")).font(.system(size: 11.5, weight: .semibold)) }
                        .foregroundColor(.white).padding(.horizontal, 12).frame(height: 23)
                        .background(Capsule().fill(LinearGradient(colors: [Color(red: 0.96, green: 0.52, blue: 0.16), Color(red: 0.85, green: 0.33, blue: 0.08)], startPoint: .top, endPoint: .bottom)))
                }.buttonStyle(.plain).help(T("Показ с текущего слайда"))
            }.padding(.horizontal, 8).padding(.top, 2)
            Rectangle().fill(Theme.line).frame(height: 1)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) { panel }.padding(.vertical, 5).padding(.horizontal, 8)
            }.frame(height: 100)
            Rectangle().fill(Theme.line).frame(height: 1)
        }.background(Theme.bar)
    }

    /// Обычная вкладка или вкладка выбранного объекта — со значком и цветом этого объекта
    private func tabButton(_ id: String, _ title: String) -> some View {
        let own = id == "format" || id == "table", on = current == id, kind = e.kind
        let tint = own ? kind.color : Theme.accent
        return Button { if own, e.tab != "format", e.tab != "table" { e.baseTab = e.tab }; e.tab = id; if id != "draw", InkHand.on(e.tool) { e.tool = nil }; e.canvas?.needsDisplay = true } label: {
            VStack(spacing: 3) {
                HStack(spacing: 5) {
                    if own { Sym(id == "table" ? "tablecells" : kind.icon).font(.system(size: 11)) }
                    Text(T(title)).font(.system(size: 12.5, weight: on ? .semibold : .regular))
                }.foregroundColor(on || own ? tint : .primary)
                Capsule().fill(on ? tint : Color.clear).frame(height: 2.5)
            }.padding(.horizontal, 10).padding(.top, 5).fixedSize()
                .background(RoundedRectangle(cornerRadius: 5).fill(own ? tint.opacity(0.10) : Color.clear))
        }.buttonStyle(RibbonButton(tint: tint))
    }

    @ViewBuilder private var panel: some View {
        switch current {
        case "draw": DrawTab(e: e)
        case "design": design
        case "trans": TransitTab(e: e)
        case "anim": AnimTab(e: e)
        case "show": show
        case "rec": RecTab(e: e)
        case "review": ReviewTab(e: e)
        case "view": view
        case "format": format
        case "table": tableTab
        default: home
        }
    }

    @ViewBuilder private var home: some View {
        Group2(title: T("Буфер обмена")) {
            Big(icon: "doc.on.clipboard", title: T("Вставить"), tint: Tint.blue) { Actions.paste(e) }
            VStack(alignment: .leading, spacing: 0) {
                Small(icon: "scissors", help: T("Вырезать"), tint: Tint.blue) { Actions.cut(e) }
                Small(icon: "doc.on.doc", help: T("Копировать"), tint: Tint.blue) { Actions.copy(e) }
                Small(icon: "paintbrush.fill", help: T("Перенести стиль: нажмите и проведите по словам или щёлкните по блоку. Двойной щелчок — красить несколько раз"), on: e.tool == "painter", tint: Tint.violet) { e.pickFormat() }.disabled(e.selection.isEmpty)
            }
        }
        Group2(title: T("Слайды")) {
            Big(icon: "plus.rectangle.on.rectangle", title: T("Создать слайд"), tint: Tint.steel) { e.newSlide() }
            VStack(alignment: .leading, spacing: 0) {
                Drop(icon: "rectangle.badge.plus", text: T("Новый по макету"), help: T("Новый слайд с выбранным макетом"), tint: Tint.steel) { LayoutGallery(e: e) { e.newSlide($0) } }
                Drop(icon: "rectangle.3.group", text: T("Макет"), help: T("Сменить макет слайда"), tint: Tint.steel) { LayoutGallery(e: e) { e.setLayout($0) } }
                HStack(spacing: 0) {
                    Small(icon: "plus.square.on.square", help: T("Дублировать слайд"), tint: Tint.steel) { e.commit(); e.duplicateSlide() }
                    Small(icon: "folder.badge.plus", help: T("Новый раздел с этого слайда"), text: T("Раздел"), tint: Tint.violet) { e.addChapter() }
                }
            }
            Big(icon: "square.and.arrow.down.on.square.fill", title: T("Загрузить слайды"), tint: Tint.steel) { e.loadSlides() }
        }
        Group2(title: T("Добавить")) {
            Big(icon: "character.textbox", title: T("Текст"), tint: Tint.blue, on: e.tool == "text") { e.commit(); e.tool = e.tool == "text" ? nil : "text" }
            Big(icon: "photo", title: T("Рисунок"), tint: Tint.orange) { e.choosePicture() }
            Big(icon: "function", title: T("Формула"), tint: Tint.blue) { e.editFormula() }
            VStack(alignment: .leading, spacing: 0) {
                Small(icon: "star.square.fill", help: T("Значки: картинки с поиском"), text: T("Значки"), tint: Tint.orange) { e.commit(); IconPanel.open(e) }
                Small(icon: "square.on.circle", help: T("Фигуры и линии"), text: T("Фигуры"), tint: Tint.green) { shapes = true }
                    .popover(isPresented: $shapes, arrowEdge: .bottom) { ShapeGallery(e: e, lines: true) { e.commit(); e.tool = $0 } }
                Small(icon: "tablecells", help: T("Вставка таблицы"), text: T("Таблица"), tint: Tint.teal) { table = true }
                    .popover(isPresented: $table, arrowEdge: .bottom) { TableGrid { e.addTable($0, $1) } }
            }
            VStack(alignment: .leading, spacing: 0) {
                Small(icon: "chart.bar.fill", help: T("Диаграмма"), text: T("Диаграмма"), tint: Tint.violet) { charts = true }
                    .popover(isPresented: $charts, arrowEdge: .bottom) { ChartGallery { e.addChart($0) } }
                Small(icon: "line.diagonal", help: T("Линия"), on: e.tool == "line", text: T("Линия"), tint: Tint.violet) { e.commit(); e.tool = e.tool == "line" ? nil : "line" }
                Small(icon: "arrow.up.right", help: T("Стрелка"), on: e.tool == "arrow", text: T("Стрелка"), tint: Tint.violet) { e.commit(); e.tool = e.tool == "arrow" ? nil : "arrow" }
            }
            Big(icon: "play.rectangle.fill", title: T("Видео"), tint: Tint.pink) { e.chooseVideo() }
            Big(icon: "speaker.wave.2.fill", title: T("Звук"), tint: Tint.pink) { e.chooseSound() }
            VStack(alignment: .leading, spacing: 0) {
                Small(icon: "mic.fill", help: T("Записать голос"), text: T("Записать голос"), tint: Tint.pink) { Cam.ready(camera: false, mic: true) { ok in if ok { voice = true } else { Cam.refused() } } }
                    .popover(isPresented: $voice, arrowEdge: .bottom) { VoicePanel(e: e) }
                Small(icon: "link", help: T("Ссылка…"), text: T("Ссылка…"), tint: Tint.blue) { e.editLink() }
                Small(icon: "number.square.fill", help: T("Номер, дата и колонтитул…"), text: T("Номер, дата, колонтитул"), tint: Tint.steel) { e.editFooters() }
            }
        }
        // Инструменты выбранного объекта — только на его собственной вкладке
        Group2(title: T("Проверка")) { Big(icon: "textformat.abc.dottedunderline", title: T("Орфография"), tint: Tint.blue) { SpellPanel.open(e) }; Big(icon: "magnifyingglass", title: T("Найти и заменить…"), tint: Tint.blue) { FindPanel.open(e) } }
        Group2(title: T("Файл")) { Big(icon: "doc.text.fill", title: T("Сведения о файле…"), tint: Tint.steel) { e.editInfo() } }
    }

    @ViewBuilder private func textGroups(_ s: Editor.TextState) -> some View {
        Group2(title: T("Шрифт")) {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 4) {
                    FontPicker(e: e, current: s.font).frame(width: 158, height: 22)
                    Combo(value: s.size, items: ["8", "9", "10", "11", "12", "14", "16", "18", "20", "24", "28", "32", "36", "40", "44", "48", "54", "60", "66", "72", "80", "88", "96"]) { v in
                        if let d = Double(v.replacingOccurrences(of: ",", with: ".")), d >= 1 { e.run(.size(d)) }
                    }.frame(width: 58, height: 22)
                    Small(icon: "textformat.size.larger", help: T("Увеличить размер шрифта"), tint: Tint.blue) { e.run(.grow(1)) }
                    Small(icon: "textformat.size.smaller", help: T("Уменьшить размер шрифта"), tint: Tint.blue) { e.run(.grow(-1)) }
                    Small(icon: "eraser", help: T("Убрать форматирование"), tint: Tint.blue) { e.run(.clear) }
                    Small(icon: "paintbrush.fill", help: T("Перенести стиль: нажмите и проведите по словам или щёлкните по блоку. Двойной щелчок — красить несколько раз"), on: e.tool == "painter", tint: Tint.violet) { e.pickFormat() }.disabled(e.selection.isEmpty)
                }
                HStack(spacing: 2) {
                    Small(icon: "bold", help: T("Полужирный"), on: s.bold, tint: Tint.blue) { e.run(.bold(!s.bold)) }
                    Small(icon: "italic", help: T("Курсив"), on: s.italic, tint: Tint.blue) { e.run(.italic(!s.italic)) }
                    Small(icon: "underline", help: T("Подчёркнутый"), on: s.underline, tint: Tint.blue) { e.run(.underline(!s.underline)) }
                    Small(icon: "strikethrough", help: T("Зачёркнутый"), on: s.strike, tint: Tint.blue) { e.run(.strike(!s.strike)) }.disabled(s.free)
                    Small(icon: "textformat.superscript", help: T("Верхний индекс"), tint: Tint.blue) { e.run(.baseline(30000)) }.disabled(s.free)
                    Small(icon: "textformat.subscript", help: T("Нижний индекс"), tint: Tint.blue) { e.run(.baseline(-25000)) }.disabled(s.free)
                    Small(icon: "textformat", help: T("Обычное положение"), tint: Tint.blue) { e.run(.baseline(0)) }.disabled(s.free)
                    ColorButton(e: e, icon: "character", help: T("Цвет текста"), key: "text", last: .theme("accent2", mod: 100, off: 0)) { c in if let c = c { e.run(.color(c)) } }
                    ColorButton(e: e, icon: "highlighter", help: T("Фон текста"), none: T("Без фона"), key: "marker", last: .rgb("FFFF00")) { e.run(.highlight($0)) }.disabled(s.free)
                    Small(icon: "shadow", help: T("Тень букв: цвет, прозрачность, размытие, расстояние, угол"), on: s.shadow.on, tint: Tint.violet) { lettersOpen = true }
                        .popover(isPresented: $lettersOpen, arrowEdge: .bottom) { ShadowPanel(e: e, letters: true) }.disabled(s.free)
                }
            }.disabled(!s.has)
            Big(icon: "link", title: T("Ссылка…"), tint: Tint.blue) { e.editLink() }
        }
        Group2(title: T("Абзац")) {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 2) {
                    ListButton(e: e, numbers: false, state: s)
                    ListButton(e: e, numbers: true, state: s)
                    Small(icon: "decrease.indent", help: T("Уменьшить уровень списка"), tint: Tint.blue) { e.para(.level(-1)) }
                    Small(icon: "increase.indent", help: T("Увеличить уровень списка"), tint: Tint.blue) { e.para(.level(1)) }
                    Drop(icon: "arrow.up.and.down.text.horizontal", text: nil, help: T("Междустрочный интервал"), tint: Tint.blue) {
                        DropTitle(T("Междустрочный интервал"))
                        ForEach([90, 100, 115, 150, 200, 250, 300], id: \.self) { v in
                            DropRow(title: String(format: "%.2g", Double(v) / 100), tint: Tint.blue, action: { e.para(.spacing(v)) }) {
                                VStack(spacing: CGFloat(v) / 45) { ForEach(0..<3, id: \.self) { _ in Capsule().frame(width: 24, height: 1.5) } }.frame(width: 26, height: 20)
                            }
                        }
                    }
                }
                HStack(spacing: 2) {
                    ForEach([("l", "text.alignleft", "По левому краю"), ("ctr", "text.aligncenter", "По центру"), ("r", "text.alignright", "По правому краю"), ("just", "text.justify", "По ширине")], id: \.0) { a in
                        Small(icon: a.1, help: T(a.2), on: s.align == a.0, tint: Tint.blue) { e.para(.align(a.0)) }
                    }
                    ForEach([("t", "arrow.up.to.line", "Текст сверху"), ("ctr", "arrow.up.and.down", "Текст посередине"), ("b", "arrow.down.to.line", "Текст снизу")], id: \.0) { a in
                        Small(icon: a.1, help: T(a.2), on: s.anchor == a.0, tint: Tint.blue) { e.commit(); e.setAnchor(a.0) }
                    }
                }
            }.disabled(!s.has || s.free)
        }
    }

    private var fillButton: some View {
        ColorButton(e: e, icon: "drop.fill", help: T("Заливка фигуры"), none: T("Нет заливки"), text: T("Заливка"), key: "fill", last: .theme("accent1", mod: 100, off: 0)) { e.commit(); e.setFill($0) }
    }
    private var lineButton: some View {
        ColorButton(e: e, icon: "pencil.line", help: T("Контур фигуры"), none: T("Нет контура"), text: T("Контур"), key: "line", last: .theme("tx1", mod: 100, off: 0)) { e.commit(); e.setLineColor($0) }
    }

    @ViewBuilder private var design: some View {
        Group2(title: T("Конструктор")) {
            Big(icon: "wand.and.stars", title: T("Идеи дизайна"), tint: Tint.violet, on: e.side == .ideas) { e.side = e.side == .ideas ? nil : .ideas }.disabled(e.masterMode)
        }
        Group2(title: T("Цвета темы")) {
            ForEach(0..<Editor.palettes.count, id: \.self) { i in
                let p = Editor.palettes[i]
                Button { e.setPalette(i) } label: {
                    VStack(spacing: 5) {
                        VStack(spacing: 0) {
                            Rectangle().fill(swatch(p.colors[1])).frame(width: 66, height: 22).overlay(Text("Аа").font(.system(size: 12, weight: .semibold)).foregroundColor(swatch(p.colors[2])))
                            HStack(spacing: 0) { ForEach(4..<10, id: \.self) { k in Rectangle().fill(swatch(p.colors[k])).frame(width: 11, height: 12) } }
                        }.clipShape(RoundedRectangle(cornerRadius: 5)).overlay(RoundedRectangle(cornerRadius: 5).stroke(Theme.line))
                        Text(T(p.name)).font(.system(size: 10.5))
                    }.padding(4)
                }.buttonStyle(RibbonButton())
            }
        }
        Group2(title: T("Настроить")) {
            Drop(icon: "textformat", text: T("Шрифты"), help: T("Шрифты темы"), tint: Tint.blue) {
                DropTitle(T("Шрифты темы"))
                ForEach(0..<Ribbon.pairs.count, id: \.self) { i in
                    let f = Ribbon.pairs[i]
                    DropRow(title: f.0 == f.1 ? f.0 : "\(f.0) + \(f.1)", tint: Tint.blue, action: { e.setFonts(f.0, f.1) }) { Text("Аа").font(.custom(f.0, size: 15)).frame(width: 30) }
                }
            }
            Big(icon: "aspectratio.fill", title: T("Размер слайда"), tint: Tint.steel) { e.editSlideSize() }
            Big(icon: "paintpalette.fill", title: T("Фон слайда"), tint: Tint.pink) { background = true }
                .popover(isPresented: $background, arrowEdge: .bottom) { BackgroundPanel(e: e) }
        }
    }
    private func swatch(_ hex: String) -> Color { Color(nsColor: (RGBA(hex: hex) ?? .black).ns) }

    @ViewBuilder private var show: some View {
        Group2(title: T("Начать показ")) {
            Big(icon: "play.rectangle", title: T("С начала")) { Actions.show(e, from: 0) }
            Big(icon: "play.rectangle.on.rectangle", title: T("С текущего слайда")) { Actions.show(e, from: e.index) }
        }
        Group2(title: T("Сохранить показ")) { Big(icon: "film.stack.fill", title: T("Показ в видео"), tint: Tint.pink) { e.exportMovie() }; Big(icon: "photo.stack.fill", title: T("Слайды картинками"), tint: Tint.orange) { e.exportImages() } }
        Group2(title: T("Экран докладчика")) {
            Big(icon: "person.wave.2.fill", title: T("С экраном докладчика"), tint: Tint.violet) { Actions.show(e, from: e.index, presenter: true) }
            VStack(alignment: .leading, spacing: 5) {
            Toggle(isOn: Binding(get: { presenterOn }, set: { Show.usesPresenter = $0; presenterOn = $0; NotificationCenter.default.post(name: .presenterChanged, object: nil) })) {
                Text(T("Открывать всегда,\nесли мониторов два")).font(.system(size: 11)).fixedSize()
            }.toggleStyle(.checkbox).padding(.horizontal, 4)
                .help(T("Включено: на главном мониторе докладчик, на втором показ. Выключено: показ только на втором, главный свободен"))
                .onReceive(NotificationCenter.default.publisher(for: .presenterChanged)) { _ in presenterOn = Show.usesPresenter; quietOn = Quiet.enabled }
            Toggle(isOn: Binding(get: { quietOn }, set: { quietOn = $0; Quiet.turn($0) })) {
                Text(T("Включать «Не беспокоить»")).font(.system(size: 11)).fixedSize()
            }.toggleStyle(.checkbox).padding(.horizontal, 4).help(T("На время показа уведомления не появляются, после него режим выключается сам"))
            }
        }
        Group2(title: T("Настройка")) { Big(icon: "eye.slash", title: T("Скрыть слайд"), tint: Tint.gray, on: e.part.map { e.deck.isHidden($0) } ?? false) { e.toggleHidden() } }
    }

    @ViewBuilder private var view: some View {
        Group2(title: T("Образцы")) { Big(icon: "rectangle.3.group.fill", title: T("Образец слайдов"), tint: Tint.violet, on: e.masterMode) { e.setMaster(!e.masterMode) } }
        Group2(title: T("Режим")) {
            Big(icon: "rectangle.leftthird.inset.filled", title: T("Обычный режим"), tint: Tint.steel, on: !e.sorting) { e.setSorting(false) }
            Big(icon: "square.grid.2x2.fill", title: T("Сортировщик слайдов"), tint: Tint.steel, on: e.sorting) { e.setSorting(true) }
        }
        Group2(title: T("Показать")) { Big(icon: "note.text", title: T("Заметки"), tint: Tint.orange, on: e.showNotes) { e.showNotes.toggle() } }
        Group2(title: T("Масштаб")) {
            Big(icon: "arrow.up.left.and.arrow.down.right", title: T("Вписать в окно"), tint: Tint.blue) { e.scroll?.fit() }
            Big(icon: "1.magnifyingglass", title: "100%", tint: Tint.blue) { e.scroll?.zoom(1) }
        }
        Group2(title: T("Программа")) { Big(icon: "gearshape", title: T("Настройки"), tint: Tint.gray) { SettingsWindow.shared.show() } }
    }

    @ViewBuilder private var format: some View {
        let kind = e.kind
        if kind == .text { textGroups(e.textState) }
        if kind == .picture { pictureGroup }
        if kind == .video { videoGroup }
        if kind == .sound { SoundTools(e: e) }
        if kind == .cameo { CameoGroup(e: e) }
        if kind == .chart { ChartGroup(e: e) }
        styleGroup(kind)
        if kind != .text, kind.hasText { textGroups(e.textState) }
        if kind == .group { Group2(title: T("Группа")) { Big(icon: "square.on.square.dashed", title: T("Разгруппировать"), tint: Tint.gray) { e.ungroup() } } }
        if kind == .chart, e.chart == nil { note("info.circle", T("Содержимое этого объекта пока правится\nтолько в PowerPoint, здесь — место и размер.")) }
    }

    private func note(_ icon: String, _ s: String) -> some View {
        HStack(spacing: 8) { Sym(icon).font(.system(size: 18)).foregroundColor(e.kind.color); Text(s).font(.system(size: 11)).foregroundColor(.secondary) }.padding(.horizontal, 10)
    }

    private var ratioDrop: some View {
        Drop(icon: "aspectratio", text: T("Пропорции"), help: T("Обрезать до пропорций, по центру"), tint: Tint.orange) {
            DropTitle(T("Обрезать до пропорций, по центру"))
            ForEach(0..<Ribbon.ratios.count, id: \.self) { i in
                let q = Ribbon.ratios[i]
                DropRow(title: q.0 == q.1 ? T("Квадрат 1:1") : "\(q.0):\(q.1)", tint: Tint.orange, action: { e.crop(Double(q.0) / Double(q.1)) }) { RatioSample(w: CGFloat(q.0), h: CGFloat(q.1)) }
            }
            Divider().padding(.vertical, 3)
            DropRow(title: T("Вернуть целиком"), action: { e.crop(nil) }) { Sym("arrow.uturn.backward").frame(width: 24) }
        }
    }

    /// Громкость хранится в презентации и действует в показе
    private var volumeDrop: some View {
        let now = e.volume
        return Drop(icon: now.muted ? "speaker.slash.fill" : "speaker.wave.2.fill", text: now.muted ? T("Без звука") : T("Громкость") + " " + String(Int((now.volume * 100).rounded())) + "%", help: T("Громкость видео в показе"), tint: Tint.pink) {
            DropTitle(T("Громкость видео в показе"))
            ForEach([(100, "Громко", "speaker.wave.3.fill"), (60, "Средне", "speaker.wave.2.fill"), (30, "Тихо", "speaker.wave.1.fill")], id: \.0) { v in
                DropRow(title: T(v.1) + ", \(v.0)%", tint: Tint.pink, action: { e.setVolume(Double(v.0) / 100, false) }) { Sym(v.2).frame(width: 24) }
            }
            Divider().padding(.vertical, 3)
            DropRow(title: T(now.muted ? "Включить звук" : "Без звука"), tint: now.muted ? Tint.green : Tint.red, action: { e.setVolume(now.volume, !now.muted) }) { Sym(now.muted ? "speaker.wave.2.fill" : "speaker.slash.fill").frame(width: 24) }
        }
    }

    @ViewBuilder private var videoGroup: some View {
        Group2(title: T("Видео")) {
            if let f = e.canvas?.films.film { FilmButton(m: f) }
            VStack(alignment: .leading, spacing: 0) {
                Small(icon: "camera.fill", help: T("Сделать заставкой кадр, который сейчас на экране"), text: T("Этот кадр — заставка"), tint: Tint.pink) { e.posterFromFrame() }
                Small(icon: "photo", help: T("Заставка из файла…"), text: T("Заставка из файла…"), tint: Tint.orange) { e.posterFromFile() }
                Small(icon: "arrow.uturn.backward", help: T("Вернуть исходную заставку"), text: T("Вернуть исходную заставку")) { e.posterReset() }
            }
            Big(icon: "slider.horizontal.3", title: T("Коррекция"), tint: Tint.pink) { lookOpen = true }
                .popover(isPresented: $lookOpen, arrowEdge: .bottom) { LookPanel(e: e) }
            Big(icon: "crop", title: T("Обрезать кадр"), tint: Tint.pink, on: e.cropping) { e.canvas?.toggleCrop() }
            Big(icon: "scissors", title: T("Вырезать и отрезать"), tint: Tint.pink) { e.editFilm() }
            VStack(alignment: .leading, spacing: 0) {
                volumeDrop
                ratioDrop
                Small(icon: "square.and.arrow.up", help: T("Сохранить видео в файл…"), text: T("Сохранить в файл…"), tint: Tint.pink) { e.saveVideo() }
            }
        }
        FilmPlayGroup(e: e)
    }

    @ViewBuilder private var pictureGroup: some View {
        Group2(title: T("Рисунок")) {
            Big(icon: "photo.on.rectangle", title: T("Заменить"), tint: Tint.orange) { e.replacePicture() }.disabled(e.selection.count != 1)
            Big(icon: "slider.horizontal.3", title: T("Коррекция"), tint: Tint.orange) { e.adjustPictures() }
            Big(icon: "person.and.background.dotted", title: T("Удалить фон"), tint: Tint.orange) { e.removeBackground() }.disabled(e.selection.count != 1)
            Big(icon: "mosaic.fill", title: T("Скрыть место"), tint: Tint.orange) { e.hideAreas() }.disabled(e.selection.count != 1)
            Big(icon: "crop", title: T("Обрезка"), tint: Tint.orange, on: e.cropping) { e.canvas?.toggleCrop() }.disabled(e.selection.count != 1)
            VStack(alignment: .leading, spacing: 0) {
                ratioDrop
                Small(icon: "arrow.up.backward.and.arrow.down.forward", help: T("Исходный размер"), text: T("Исходный размер"), tint: Tint.orange) { e.originalSize() }
                Small(icon: "square.and.arrow.up", help: T("Сохранить рисунок в файл"), text: T("Сохранить в файл…"), tint: Tint.orange) { e.savePicture() }.disabled(e.selection.count != 1)
            }
            VStack(alignment: .leading, spacing: 0) {
                Small(icon: "scissors", help: T("Удалить из файла то, что обрезано у выбранных рисунков"), text: T("Удалить обрезанное"), tint: Tint.red) { e.dropCropped() }.disabled(!e.hasCropped)
                Small(icon: "arrow.down.right.and.arrow.up.left", help: T("Уменьшить размер презентации"), text: T("Сжать всё…"), tint: Tint.green) { e.compress() }
            }
            if e.canRestoreBackground { Big(icon: "arrow.uturn.backward", title: T("Вернуть фон"), tint: Tint.gray) { e.restoreBackground() } }
        }
    }
    private static let ratios = [(1, 1), (4, 3), (3, 2), (16, 9), (3, 4), (9, 16)]
    private static let dashes: [(id: String, name: String, dash: [CGFloat])] = [("solid", "Сплошная", []), ("sysDot", "Точки", [2, 2]), ("dash", "Штрихи", [8, 6]), ("lgDash", "Длинные штрихи", [16, 6]), ("dashDot", "Штрих-пунктир", [8, 6, 2, 6])]

    /// Инструменты вида: у линии нет заливки, у рисунка — своей «фигуры» с заливкой, у таблицы — контура
    @ViewBuilder private func styleGroup(_ kind: ObjectKind) -> some View {
        if ![.chart, .smartArt, .other, .sound].contains(kind) {
            let film = kind == .video || kind == .cameo
            Group2(title: T(kind == .line ? "Стиль линии" : (kind == .picture ? "Заливка, рамка и тень" : (film ? "Рамка, форма и объём" : "Стиль фигуры")))) {
                if kind == .picture || film {
                    Big(icon: "photo.artframe", title: T("Экспресс-стили"), tint: Tint.violet) { stylesOpen = true }
                        .popover(isPresented: $stylesOpen, arrowEdge: .bottom) { StyleGallery(e: e) }
                }
                VStack(alignment: .leading, spacing: 0) {
                    if ![.line, .video, .cameo].contains(kind) { fillButton }
                    if kind != .table { lineButton }
                    if kind == .shape || kind == .text { Small(icon: "photo.fill", help: T("Залить фигуру рисунком из файла"), text: T("Рисунком…"), tint: Tint.orange) { e.fillWithPicture() } }
                }
                if kind != .table {
                    VStack(alignment: .leading, spacing: 0) {
                        Drop(icon: "lineweight", text: T("Толщина"), help: T("Толщина контура"), tint: Tint.violet) {
                            DropTitle(T("Толщина контура"))
                            ForEach([0.25, 0.5, 0.75, 1, 1.5, 2.25, 3, 4.5, 6], id: \.self) { w in
                                DropRow(title: String(format: "%g", w) + " " + T("пт"), tint: Tint.violet, action: { e.setLineWidth(w) }) { LineSample(width: w) }
                            }
                        }
                        Drop(icon: "line.3.horizontal", text: T("Штрихи"), help: T("Вид линии"), tint: Tint.violet) {
                            DropTitle(T("Вид линии"))
                            ForEach(Ribbon.dashes, id: \.id) { d in DropRow(title: T(d.name), tint: Tint.violet, action: { e.setDash(d.id) }) { LineSample(dash: d.dash) } }
                        }
                        if kind == .line {
                            Drop(icon: "arrow.right", text: T("Стрелки"), help: T("Стрелки на концах линии"), tint: Tint.violet) {
                                DropTitle(T("Стрелки на концах линии"))
                                DropRow(title: T("Без стрелок"), tint: Tint.violet, action: { e.setArrow(false, false) }) { LineSample() }
                                DropRow(title: T("В конце"), tint: Tint.violet, action: { e.setArrow(false, true) }) { LineSample(tail: true) }
                                DropRow(title: T("В начале"), tint: Tint.violet, action: { e.setArrow(true, false) }) { LineSample(head: true) }
                                DropRow(title: T("С обеих сторон"), tint: Tint.violet, action: { e.setArrow(true, true) }) { LineSample(head: true, tail: true) }
                            }
                        } else {
                            Small(icon: "shadow", help: T("Тень: цвет, прозрачность, размытие, расстояние, угол"), text: T("Тень…"), tint: Tint.violet) { shadowOpen = true }
                                .popover(isPresented: $shadowOpen, arrowEdge: .bottom) { ShadowPanel(e: e) }
                        }
                    }
                }
                if kind == .picture || film {
                    VStack(alignment: .leading, spacing: 0) {
                        Small(icon: "circle.dotted", help: T("Края плавно становятся прозрачными"), on: e.soft > 0, text: T("Мягкие края…"), tint: Tint.violet) { softOpen = true }
                            .popover(isPresented: $softOpen, arrowEdge: .bottom) { SoftPanel(e: e) }
                        Small(icon: "square.split.1x2.fill", help: T("Отражение под рисунком"), on: e.mirror.on, text: T("Отражение…"), tint: Tint.violet) { mirrorOpen = true }
                            .popover(isPresented: $mirrorOpen, arrowEdge: .bottom) { MirrorPanel(e: e) }
                    }
                }
                if kind == .shape || kind == .text || kind == .several || film {
                    Big(icon: "rotate.3d", title: T("Объём и поворот"), tint: Tint.violet) { e.editSolid() }
                }
                if kind == .shape || kind == .picture || kind == .text || film {
                    Big(icon: "square.on.circle", title: T(kind == .picture ? "Форма рисунка" : (kind == .video ? "Форма видео" : (kind == .cameo ? "Форма камео" : "Изменить фигуру"))), tint: kind.color) { change = true }
                        .popover(isPresented: $change, arrowEdge: .bottom) { ShapeGallery(e: e) { e.commit(); e.changeShape($0) } }
                }
            }
        }
    }

    @ViewBuilder private var tableTab: some View {
        textGroups(e.textState)
        Group2(title: T("Добавить")) {
            Big(icon: "rectangle.bottomthird.inset.filled", title: T("Строка ниже"), tint: Tint.teal) { e.tableEdit("row+") }
            Big(icon: "rectangle.rightthird.inset.filled", title: T("Столбец справа"), tint: Tint.teal) { e.tableEdit("col+") }
            VStack(alignment: .leading, spacing: 4) {
                Small(icon: "rectangle.topthird.inset.filled", help: T("Строка выше"), text: T("Строка выше"), tint: Tint.teal) { e.tableEdit("row^") }
                Small(icon: "rectangle.leftthird.inset.filled", help: T("Столбец слева"), text: T("Столбец слева"), tint: Tint.teal) { e.tableEdit("col<") }
            }
        }
        Group2(title: T("Объединение")) {
            Big(icon: "square.grid.3x1.below.line.grid.1x2.fill", title: T("Объединить ячейки"), tint: Tint.teal) { e.commit(); joining = true }.popover(isPresented: $joining, arrowEdge: .bottom) { MergeMap(e: e) }
        }
        Group2(title: T("Удалить")) {
            Big(icon: "rectangle.split.1x2", title: T("Удалить строку"), tint: Tint.red) { e.tableEdit("row-") }
            Big(icon: "rectangle.split.2x1", title: T("Удалить столбец"), tint: Tint.red) { e.tableEdit("col-") }
        }
        Group2(title: T("Параметры стиля")) {
            fillButton
            VStack(alignment: .leading, spacing: 0) {
                Small(icon: "rectangle.topthird.inset.filled", help: T("Строка заголовка"), on: e.tableFlag("firstRow"), text: T("Строка заголовка"), tint: Tint.teal) { e.tableEdit("firstRow") }
                Small(icon: "line.3.horizontal", help: T("Чередование строк"), on: e.tableFlag("bandRow"), text: T("Чередование строк"), tint: Tint.teal) { e.tableEdit("bandRow") }
                Small(icon: "rectangle.leftthird.inset.filled", help: T("Первый столбец"), on: e.tableFlag("firstCol"), text: T("Первый столбец"), tint: Tint.teal) { e.tableEdit("firstCol") }
            }
        }
    }
}

/// Размер и место в сантиметрах
struct SizeFields: View {
    @ObservedObject var e: Editor
    let still: Bool
    init(e: Editor, still: Bool) { self.e = e; self.still = still }
    private var frame: Frame? { e.selection.count == 1 ? e.selection.first.flatMap { e.renderer?.topFrame($0) } : nil }
    private func field(_ icon: String, _ t: String, _ v: Double, _ set: @escaping (inout Frame, Double) -> Void) -> some View {
        HStack(spacing: 4) {
            Sym(icon).font(.system(size: 12)).foregroundColor(Tint.blue).frame(width: 18)
            Text(T(t)).font(.system(size: 11.5)).lineLimit(1).fixedSize().frame(width: 62, alignment: .leading)
            NumberField(value: v) { x in
                guard let i = e.selection.first, var f = frame else { return }
                e.commit(); set(&f, x); e.setFrames("Размер", [i: f])
            }.frame(width: 66, height: 20)
        }
    }
    var body: some View {
        let k = 72 / 2.54
        if let f = frame {
            HStack(alignment: .top, spacing: 18) {
                VStack(alignment: .leading, spacing: 5) {
                    field("arrow.up.and.down", "Высота", f.h / k) { $0.h = max(0, $1) * k }
                    field("arrow.left.and.right", "Ширина", f.w / k) { $0.w = max(0, $1) * k }
                    field("rotate.right", "Поворот°", f.rot) { $0.rot = $1 }.disabled(still).opacity(still ? 0.4 : 1)
                }
                VStack(alignment: .leading, spacing: 5) {
                    field("arrow.right.to.line", "Слева", f.x / k) { $0.x = $1 * k }
                    field("arrow.down.to.line", "Сверху", f.y / k) { $0.y = $1 * k }
                }
            }
        } else { Text(T("Выберите один объект")).font(.system(size: 11)).foregroundColor(.secondary) }
    }
}

struct NumberField: NSViewRepresentable {
    let value: Double
    var digits = 2
    let set: (Double) -> Void
    func makeCoordinator() -> C { C(self) }
    final class C: NSObject {
        var p: NumberField
        var shown: String
        init(_ p: NumberField) { self.p = p; shown = p.text }
        @objc func enter(_ f: NSTextField) { if let v = Double(f.stringValue.replacingOccurrences(of: ",", with: ".")), abs(v - p.value) > 0.004 { p.set(v) } }
    }
    fileprivate var text: String { let s = String(format: "%.\(digits)f", value); return Loc.english ? s : s.replacingOccurrences(of: ".", with: ",") }
    func makeNSView(context: Context) -> NSTextField {
        let f = NSTextField(string: text)
        f.controlSize = .small; f.font = .systemFont(ofSize: 11)
        f.target = context.coordinator; f.action = #selector(C.enter(_:))
        return f
    }
    /// Пока в поле стоит курсор, набранное не трогается; но если само значение изменилось (потянули ползунок), цифры обновляются
    func updateNSView(_ f: NSTextField, context: Context) {
        let c = context.coordinator, now = text
        c.p = self
        if let ed = f.currentEditor() {
            guard now != c.shown else { return }
            ed.string = now
            ed.selectAll(nil)
        } else if f.stringValue != now { f.stringValue = now }
        c.shown = now
    }
}

// MARK: - Окно

/// Значки у миниатюры: что на слайде настроено. Здесь же потом появится значок анимации
struct SlideMarks: View {
    @ObservedObject var e: Editor
    let part: String
    var tap: (() -> Void)?
    var star: (() -> Void)?
    var talk: (() -> Void)?
    var body: some View {
        let t = Transit.read(e.deck.tree(part))
        if Anims.animated(e.deck.tree(part)) {
            Image(systemName: "star.fill").font(.system(size: 8, weight: .bold)).foregroundColor(.white).frame(width: 17, height: 14)
                .background(RoundedRectangle(cornerRadius: 4, style: .continuous).fill(Tint.orange))
                .contentShape(Rectangle())
                .help(T("Есть анимация") + (star == nil ? "" : ". " + T("Щёлкните, чтобы посмотреть")))
                .onTapGesture { star?() }
                .allowsHitTesting(star != nil)
        }
        if t.id != "none" {
            let name = TransitKind.of(t.id).map { T($0.title) } ?? "PowerPoint", help = Tf("Переход: %@", name)
            Image(systemName: "square.on.square.fill").font(.system(size: 8, weight: .bold)).foregroundColor(.white).frame(width: 17, height: 14)
                .background(RoundedRectangle(cornerRadius: 4, style: .continuous).fill(Tint.violet))
                .contentShape(Rectangle())
                .help(tap == nil ? help : help + ". " + T("Щёлкните, чтобы посмотреть"))
                .onTapGesture { tap?() }
                .allowsHitTesting(tap != nil)
        }
        if Remarks.any(e.deck, part) {
            let n = Remarks.list(e.deck, part).filter { !$0.done }.count
            if n > 0 {
                HStack(spacing: 2) { Image(systemName: "text.bubble.fill").font(.system(size: 7.5, weight: .bold)); if n > 1 { Text(String(n)).font(.system(size: 9, weight: .bold)) } }.foregroundColor(.white).padding(.horizontal, 3).frame(minWidth: 17).frame(height: 14)
                    .background(RoundedRectangle(cornerRadius: 4, style: .continuous).fill(Tint.blue)).help(Tf("Примечаний: %@", String(n)))
                    .onTapGesture { talk?() }.allowsHitTesting(talk != nil)
            }
        }
        if t.after != nil { Image(systemName: "timer").font(.system(size: 10, weight: .semibold)).foregroundColor(Tint.steel).help(T("Слайд сменяется сам")) }
    }
}

struct SlideList: View {
    @ObservedObject var e: Editor
    @State private var place: Int?          // перед каким слайдом встанут перетаскиваемые
    var body: some View {
        let list = e.slides
        GeometryReader { g in
            let w = max(40, g.size.width - 45), h = w * e.deck.size.height / max(1, e.deck.size.width)      // отступы и номер — 45
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(spacing: 8) {
                        ForEach(e.groups) { g in
                            if g.isReal { ChapterBar(e: e, g: g).padding(.horizontal, 7) }
                            if !g.isReal || !e.folded.contains(g.id) { ForEach(g.items, id: \.element) { x in row(x.offset, x.element, h) } }
                        }
                        Color.clear.frame(height: 60).contentShape(Rectangle())
                            .onDrop(of: [.text], delegate: SlideDrop(e: e, index: list.count, length: 60, across: false, place: $place))
                    }.padding(.vertical, 8)
                }
                .onChange(of: e.index) { i in if i < e.slides.count { proxy.scrollTo(e.slides[i]) } }
            }
        }.background(Theme.side)
    }
    private func row(_ i: Int, _ part: String, _ h: CGFloat) -> some View {
        let on = i == e.index, also = e.picked.count > 1 && e.picked.contains(part), hidden = e.deck.isHidden(part), cut = e.cutting.contains(part), master = e.masterMode && e.deck.tree(part)?.local == "sldMaster"
        let take = { if !e.picked.contains(part) { e.pick(i, []) } }       // меню по невыбранному слайду относится к нему
        return HStack(alignment: .top, spacing: 5) {
            VStack(alignment: .trailing, spacing: 4) {
                Text("\(i + 1)").font(.system(size: 11, weight: also ? .bold : .regular)).strikethrough(hidden).foregroundColor(on || also ? Theme.accent : .secondary)
                SlideMarks(e: e, part: part, tap: { e.go(i); DispatchQueue.main.async { e.previewTransit() } }, star: { e.go(i); DispatchQueue.main.async { e.previewAnims() } }, talk: { e.go(i); e.side = .remarks })
            }.frame(width: 24, alignment: .trailing)
            Group {
                if let im = Thumbs.image(e.deck, part, i + 1) { Image(nsImage: im).resizable().interpolation(.high).aspectRatio(contentMode: .fit) } else { Color.white }
            }
            .opacity(cut ? 0.3 : (hidden ? 0.45 : 1))
            .overlay(RoundedRectangle(cornerRadius: 3).stroke(on || also ? Theme.accent : Theme.line, lineWidth: on ? 2.5 : (also ? 2 : 1)))
            .overlay { if cut { CutMark() } }
            .clipShape(RoundedRectangle(cornerRadius: 3))
            .overlay(alignment: .bottomLeading) {
                if e.masterMode { Text(master ? T("Образец") : e.deck.layoutName(part)).font(.system(size: 9.5, weight: .semibold)).foregroundColor(.white).lineLimit(1).padding(.horizontal, 6).frame(height: 16).background(Capsule().fill(master ? Tint.violet : Tint.steel)).padding(4) }
            }
            .padding(.leading, e.masterMode && !master ? 12 : 0)
        }
        .padding(.horizontal, 8).padding(.vertical, 2)
        .background(also ? Theme.accent.opacity(0.13) : Color.clear)
        .overlay(alignment: .top) { PlaceMark(on: place == i, across: false).padding(.horizontal, 10).offset(y: -11) }
        .overlay(alignment: .bottom) { PlaceMark(on: place == i + 1 && i + 1 == e.slides.count, across: false).padding(.horizontal, 10).offset(y: 11) }
        .zIndex(place == i || place == i + 1 ? 1 : 0)
        .contentShape(Rectangle())
        .onTapGesture {
            e.pick(i, NSEvent.modifierFlags)
            e.selection = []
            if let c = e.canvas { c.window?.makeFirstResponder(c) }
        }
        .onDrag { NSItemProvider(object: "slide:\(i)" as NSString) } preview: { SlideDrag(e: e, index: i) }
        .onDrop(of: [.text], delegate: SlideDrop(e: e, index: i, length: h + 4, across: false, place: $place))
        .contextMenu {
            Button(Keys.menu("Создать слайд")) { take(); e.newSlide() }
            Button(Keys.menu("Дублировать слайд")) { take(); e.duplicateSlide() }
            Button(Keys.menu("Вырезать")) { take(); e.cutSlide() }
            Button(Keys.menu("Копировать")) { take(); e.copySlide() }
            Button(Keys.menu("Вставить")) { take(); e.selection = []; e.paste() }
            Divider()
            Button(T(hidden ? "Показывать слайд" : "Скрыть слайд")) { take(); e.go(i, keep: true); e.toggleHidden() }
            Button(T("Начать раздел с этого слайда…")) { take(); e.go(i, keep: true); e.addChapter() }
            Button(Keys.menu("Удалить слайд")) { take(); e.deleteSlide() }
        }
        .id(part)
    }
}

struct NotesView: NSViewRepresentable {
    @ObservedObject var e: Editor
    func makeCoordinator() -> C { C(e) }
    final class C: NSObject, NSTextViewDelegate {
        let e: Editor
        var slide = ""
        init(_ e: Editor) { self.e = e }
        func textDidEndEditing(_ n: Notification) { if let t = n.object as? NSTextView { flush(t) } }
        func flush(_ t: NSTextView) { if !slide.isEmpty { e.setNotes(t.string, slide: slide) } }
    }
    func makeNSView(context: Context) -> NSScrollView {
        let s = NSTextView.scrollableTextView()
        s.drawsBackground = false
        if let t = s.documentView as? NSTextView {
            t.isRichText = false; t.font = .systemFont(ofSize: 12.5); t.drawsBackground = false; t.textContainerInset = NSSize(width: 8, height: 6)
            t.textColor = .labelColor; t.delegate = context.coordinator; t.allowsUndo = false
            t.isAutomaticQuoteSubstitutionEnabled = false; t.isAutomaticDashSubstitutionEnabled = false
            t.isContinuousSpellCheckingEnabled = Spelling.live
        }
        e.notesView = s.documentView as? NSTextView
        return s
    }
    func updateNSView(_ s: NSScrollView, context: Context) {
        guard let t = s.documentView as? NSTextView else { return }
        let c = context.coordinator, now = e.part ?? ""
        if c.slide != now {
            // Слайд сменился, пока курсор стоял в заметках: сначала сохраняем прежние
            if !c.slide.isEmpty, t.window?.firstResponder === t {
                let old = c.slide, text = t.string
                DispatchQueue.main.async { c.e.setNotes(text, slide: old) }
            }
            c.slide = now
            t.string = e.notes
        } else if t.window?.firstResponder !== t, t.string != e.notes { t.string = e.notes }
    }
}

struct StatusBar: View {
    @ObservedObject var e: Editor
    static func hint(_ t: String) -> String {
        switch t {
        case "text": return "Щёлкните там, где нужен текст, или растяните рамку"
        case InkHand.pen: return InkBox.shared.pad ? "Один палец рисует, два двигают перо. Esc — закончить" : "Рисуйте прямо на слайде. С ⇧ — прямая линия. Esc — закончить"
        case InkHand.rub: return "Проведите по линиям, чтобы стереть. Esc — закончить"
        case InkHand.way: return "Нарисуйте путь, по которому поедет объект. Esc — отмена"
        case InkHand.lasso: return "Обведите то, что нужно выбрать. Esc — отмена"
        default: return "Растяните фигуру на слайде. С ⇧ — ровная"
        }
    }
    var body: some View {
        HStack(spacing: 10) {
            Text(e.slides.isEmpty ? T("Нет слайдов") : (e.chosen.count > 1 ? Tf("Выбрано слайдов: %@ из %@", String(e.chosen.count), String(e.slides.count)) : Tf("Слайд %@ из %@", String(e.index + 1), String(e.slides.count))))
            if let d = e.savedAt {
                HStack(spacing: 4) { Image(systemName: "checkmark.circle.fill").font(.system(size: 10.5)); Text(Tf("Сохранено в %@", DateFormatter.localizedString(from: d, dateStyle: .none, timeStyle: .short))).fontWeight(.medium) }
                    .foregroundColor(Tint.green).padding(.horizontal, 8).padding(.vertical, 2).background(Capsule().fill(Tint.green.opacity(0.14))).fixedSize().transition(.opacity)
            }
            if !e.cutting.isEmpty {
                HStack(spacing: 4) { Image(systemName: "scissors").font(.system(size: 10)); Text(T("Вырезано. Вставьте там, где нужно. Esc — отмена")) }
                    .foregroundColor(Tint.red).padding(.horizontal, 8).padding(.vertical, 2).background(Capsule().fill(Tint.red.opacity(0.13)))
            }
            let kind = e.kind
            if kind != .none {
                HStack(spacing: 4) { Sym(kind.icon).font(.system(size: 10)); Text(e.selection.count > 1 ? "\(kind.title) · \(e.selection.count)" : kind.title).fontWeight(.medium) }
                    .foregroundColor(kind.color).padding(.horizontal, 8).padding(.vertical, 2).background(Capsule().fill(kind.color.opacity(0.14))).help(T("Что выбрано на слайде"))
            }
            if e.tool == "painter" { Text(T("Проведите по словам или щёлкните по рамке блока. Esc — отмена")).foregroundColor(Tint.violet) }
            if let t = e.tool, t != "painter" {
                Text(T(StatusBar.hint(t))).foregroundColor(.secondary)
            }
            if e.cropping { Text(T("Тяните за края. Внутри — двигать рисунок. Enter — готово, Esc — отмена.")).foregroundColor(.secondary) }
            let miss = Fonts.missing.sorted()
            if !miss.isEmpty {
                Label(Tf("Нет шрифтов: %@", miss.prefix(3).joined(separator: ", ") + (miss.count > 3 ? "…" : "")), systemImage: "exclamationmark.triangle").foregroundColor(.secondary)
                    .help(T("Этих шрифтов нет на Mac, поэтому на экране они заменены похожими. В файле остаются исходные названия.") + "\n" + miss.joined(separator: ", "))
            }
            Spacer()
            Small(icon: "note.text", help: T("Заметки"), on: e.showNotes, text: T("Заметки"), tint: Tint.orange) { e.showNotes.toggle() }.disabled(e.sorting)
            Rectangle().fill(Theme.line).frame(width: 1, height: 14)
            Small(icon: "rectangle.leftthird.inset.filled", help: T("Обычный режим"), on: !e.sorting, tint: Tint.steel) { e.setSorting(false) }
            Small(icon: "square.grid.2x2.fill", help: T("Сортировщик слайдов"), on: e.sorting, tint: Tint.steel) { e.setSorting(true) }
            Small(icon: "play.rectangle.fill", help: T("Показ с текущего слайда (⇧F5), с начала — F5"), tint: Tint.orange) { Actions.show(e, from: e.index) }
            Rectangle().fill(Theme.line).frame(width: 1, height: 14)
            if e.sorting {
                Image(systemName: "square.grid.3x3.fill").foregroundColor(.secondary)
                Slider(value: $e.tile, in: 130...460).controlSize(.mini).frame(width: 170).help(T("Размер плиток"))
                Image(systemName: "rectangle.fill").foregroundColor(.secondary)
            } else {
            Button { e.scroll?.fit() } label: { Image(systemName: "arrow.up.left.and.arrow.down.right") }.buttonStyle(.plain).help(T("Вписать в окно"))
            Button { e.scroll?.zoom(e.zoom / 1.1) } label: { Image(systemName: "minus") }.buttonStyle(.plain)
            Slider(value: Binding(get: { log2(max(0.1, e.zoom)) }, set: { e.scroll?.zoom(pow(2, $0)) }), in: log2(0.1)...log2(5)).controlSize(.mini).frame(width: 120)
            Button { e.scroll?.zoom(e.zoom * 1.1) } label: { Image(systemName: "plus") }.buttonStyle(.plain)
            Text("\(Int((e.zoom * 100).rounded()))%").monospacedDigit().frame(width: 42, alignment: .trailing)
            }
        }.font(.system(size: 11)).padding(.horizontal, 10).frame(height: 27).background(Theme.bar)
    }
}

struct EditorView: View {
    @ObservedObject var e: Editor
    @State private var lang = 0
    var body: some View {
        VStack(spacing: 0) {
            Ribbon(e: e)
            if e.masterMode { MasterBar(e: e) }
            HSplitView {
                SlideList(e: e).kept("listWidth", 130, 210, 340)
                VSplitView {
                    CanvasHost(editor: e).frame(minWidth: 360, maxWidth: .infinity, minHeight: 240, maxHeight: .infinity).layoutPriority(1)
                    if e.showNotes, !e.masterMode { NotesView(e: e).kept("notesHeight", 40, 80, 300, tall: true).background(Theme.bar) }
                }.frame(maxWidth: .infinity, maxHeight: .infinity).layoutPriority(1)
                if e.side == .anims { AnimPane(e: e).kept("animWidth", 220, 280, 420) }
                if e.side == .remarks { RemarkPane(e: e).kept("remarkWidth", 240, 300, 460) }
                if e.side == .ideas { IdeaPane(e: e).kept("ideaWidth", 240, 320, 560) }
                if e.side == .check { CheckPane(e: e).kept("checkWidth", 240, 300, 460) }
            }.overlay { if e.sorting { SlideGrid(e: e) } }
            Rectangle().fill(Theme.line).frame(height: 1)
            StatusBar(e: e)
        }
        .onAppear { DispatchQueue.global(qos: .utility).async { _ = TransitGPU.shared } }      // программа для видеокарты собирается заранее
        .accentColor(Theme.accent)
        .frame(minWidth: 900, minHeight: 560)
        .onReceive(NotificationCenter.default.publisher(for: .languageChanged)) { _ in lang += 1; e.changed() }
    }
}
