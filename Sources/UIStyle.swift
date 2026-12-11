// Общий стиль окон инструментов «Пуска»: зоны-карточки, группы кнопок, заголовки зон.
// Подробные правила: библиотека, просмотр, свойства и дорожки в «Видео монтаже» — отдельные карточки;
// родственные кнопки собраны в группы; главные действия выделены цветом.
import SwiftUI
import AppKit

/// Цвета оформления «Монтажа»: каждый сам меняется между светлой и тёмной темой, поэтому тени, контуры и блики
/// выглядят одинаково аккуратно в обеих
enum MTheme {
    static func dyn(_ light: NSColor, _ dark: NSColor) -> Color {
        Color(nsColor: NSColor(name: nil) { ap in ap.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? dark : light })
    }
    /// Тонкий контур элементов
    static let hairline = dyn(NSColor.black.withAlphaComponent(0.11), NSColor.white.withAlphaComponent(0.11))
    /// Контур поплотнее: у выпуклых элементов и миниатюр
    static let hairlineStrong = dyn(NSColor.black.withAlphaComponent(0.18), NSColor.white.withAlphaComponent(0.18))
    /// Бликовая кромка сверху: в светлой теме белая, в тёмной едва заметная
    static let highlight = dyn(NSColor.white.withAlphaComponent(0.6), NSColor.white.withAlphaComponent(0.08))
    /// Утопленное поле (поиск, переключатели)
    static let fieldFill = dyn(NSColor.black.withAlphaComponent(0.05), NSColor.white.withAlphaComponent(0.07))
    /// Приподнятая поверхность (выбранный сегмент, кнопка)
    static let raisedTop = dyn(NSColor(white: 0.985, alpha: 1), NSColor(white: 1.0, alpha: 0.17))
    static let raisedBottom = dyn(NSColor(white: 0.935, alpha: 1), NSColor(white: 1.0, alpha: 0.10))
    /// Фон зон-карточек: мягче системного (в светлой теме не чисто белый, в тёмной не почти чёрный)
    static let panel = dyn(NSColor(white: 0.955, alpha: 1), NSColor(white: 0.185, alpha: 1))
    /// Тень: в тёмной теме глубже, чтобы читалась
    /// Внутренняя тень утопленных полей
    static let innerShadow = dyn(NSColor.black.withAlphaComponent(0.16), NSColor.black.withAlphaComponent(0.50))
    static let shadow = dyn(NSColor.black.withAlphaComponent(0.13), NSColor.black.withAlphaComponent(0.45))
}

extension MTheme {
    /// Фон окон: в тёмной теме чуть светлее системного почти-чёрного, в светлой — как системный
    static let windowNS = NSColor(name: nil) { ap in
        ap.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? NSColor(white: 0.15, alpha: 1) : NSColor(white: 0.925, alpha: 1)
    }
    static let window = Color(nsColor: windowNS)
    private static var observing = false
    /// Обычные окна (с системным фоном) получают этот мягкий фон при показе: окна инструментов, настройки, «Монтаж»
    static func installWindowTone() {
        guard !observing else { return }
        observing = true
        NotificationCenter.default.addObserver(forName: NSWindow.didBecomeKeyNotification, object: nil, queue: .main) { n in
            guard let w = n.object as? NSWindow, w.styleMask.contains(.titled), !(w is NSPanel), w.isOpaque,
                  w.backgroundColor == NSColor.windowBackgroundColor else { return }
            w.backgroundColor = windowNS
        }
    }
}

extension MTheme {
    /// Цвет маркера (ползунка воспроизведения): в тёмной теме чуть светлее, чтобы не тонул
    static let playhead = dyn(NSColor(srgbRed: 0.93, green: 0.22, blue: 0.24, alpha: 1), NSColor(srgbRed: 1.0, green: 0.38, blue: 0.38, alpha: 1))
}

/// Тонкая линия маркера с лёгким свечением
struct MPlayheadLine: View {
    var body: some View {
        Rectangle().fill(MTheme.playhead).frame(width: 1.25)
            .shadow(color: MTheme.playhead.opacity(0.35), radius: 1.2, x: 0, y: 0)
    }
}

/// «Головка» маркера на линейке: небольшой щиток с острым концом, градиентом, бликом и мягкой тенью
struct MPlayheadHead: View {
    private struct Pin: Shape {
        func path(in r: CGRect) -> Path {
            let w = r.width, h = r.height, c: CGFloat = 2.6
            var p = Path()
            p.move(to: CGPoint(x: c, y: 0))
            p.addLine(to: CGPoint(x: w - c, y: 0))
            p.addQuadCurve(to: CGPoint(x: w, y: c), control: CGPoint(x: w, y: 0))
            p.addLine(to: CGPoint(x: w, y: h * 0.52))
            p.addLine(to: CGPoint(x: w / 2, y: h))
            p.addLine(to: CGPoint(x: 0, y: h * 0.52))
            p.addLine(to: CGPoint(x: 0, y: c))
            p.addQuadCurve(to: CGPoint(x: c, y: 0), control: CGPoint(x: 0, y: 0))
            p.closeSubpath()
            return p
        }
    }
    var body: some View {
        Pin()
            .fill(LinearGradient(colors: [MTheme.playhead.opacity(0.88), MTheme.playhead], startPoint: .top, endPoint: .bottom))
            .overlay(Pin().stroke(LinearGradient(colors: [Color.white.opacity(0.45), Color.black.opacity(0.18)], startPoint: .top, endPoint: .bottom), lineWidth: 0.6))
            .frame(width: 11, height: 13)
            .shadow(color: MTheme.shadow, radius: 1.2, x: 0, y: 0.8)
    }
}

extension View {
    /// Зона окна (библиотека, просмотр, свойства, дорожки): карточка со скруглёнными углами, тонкой рамкой, бликовой кромкой и мягкой двойной тенью
    func mZone() -> some View {
        let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
        return self
            .background(shape.fill(MTheme.panel))
            .clipShape(shape)
            .overlay(shape.strokeBorder(MTheme.hairline, lineWidth: 0.75).allowsHitTesting(false))
            .overlay(shape.strokeBorder(LinearGradient(colors: [MTheme.highlight, .clear], startPoint: .top, endPoint: .center), lineWidth: 0.75)
                        .padding(0.75).allowsHitTesting(false))
            .shadow(color: MTheme.shadow, radius: 4, x: 0, y: 1.5)
            .shadow(color: MTheme.shadow.opacity(0.5), radius: 0.6, x: 0, y: 0.5)
    }

    /// Числа и время: цифры одной ширины, чтобы значения не «прыгали» при изменении
    func mNum(_ size: CGFloat = 11, weight: Font.Weight = .regular) -> some View {
        font(.system(size: size, weight: weight, design: .default).monospacedDigit())
    }

    /// Утопленное поле ввода: мягкая внутренняя тень сверху, тонкий контур, при фокусе — акцентный
    func mInset(focused: Bool = false, radius: CGFloat = 7) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        return self
            .background(shape.fill(MTheme.fieldFill))
            .overlay(shape.stroke(MTheme.innerShadow, lineWidth: 2).blur(radius: 1.3).offset(y: 1.2).clipShape(shape).allowsHitTesting(false))
            .overlay(shape.strokeBorder(focused ? Color.accentColor.opacity(0.75) : MTheme.hairline, lineWidth: focused ? 1.5 : 0.75).allowsHitTesting(false))
            .animation(.easeOut(duration: 0.12), value: focused)
    }

    /// Подсветка строки под указателем (список, плитки)
    func mHover(_ radius: CGFloat = 6) -> some View { modifier(MHoverBG(radius: radius)) }
}

struct MHoverBG: ViewModifier {
    let radius: CGFloat
    @State private var hover = false
    func body(content: Content) -> some View {
        content
            .background(RoundedRectangle(cornerRadius: radius, style: .continuous).fill(hover ? Color.primary.opacity(0.06) : Color.clear))
            .onHover { h in withAnimation(.easeOut(duration: 0.12)) { hover = h } }
    }
}

/// Обычная кнопка «Монтажа»: приподнятая, с тонким контуром, бликом сверху, подсветкой под указателем, «вдавливанием» при нажатии и кольцом фокуса
struct MButtonStyle: ButtonStyle {
    var prominent = false
    func makeBody(configuration: Configuration) -> some View { MButtonBody(configuration: configuration, prominent: prominent) }
}

private struct MButtonBody: View {
    let configuration: ButtonStyle.Configuration
    let prominent: Bool
    @Environment(\.isEnabled) private var enabled
    @Environment(\.controlSize) private var size
    @Environment(\.isFocused) private var focused
    @State private var hover = false

    var body: some View {
        let small = size == .small || size == .mini
        let shape = RoundedRectangle(cornerRadius: small ? 5.5 : 6.5, style: .continuous)
        let pressed = configuration.isPressed
        let top: Color = prominent ? Color.accentColor : MTheme.raisedTop
        let bottom: Color = prominent ? Color.accentColor.opacity(0.82) : MTheme.raisedBottom
        configuration.label
            .font(.system(size: small ? 11 : 12, weight: .medium))
            .foregroundColor(prominent ? .white : .primary)
            .padding(.horizontal, small ? 8 : 11).padding(.vertical, small ? 3 : 4.5)
            .background(shape.fill(LinearGradient(colors: [top, bottom], startPoint: .top, endPoint: .bottom)))
            .overlay(shape.fill(Color.primary.opacity(pressed ? 0.10 : (hover && enabled ? 0.05 : 0))))
            .overlay(shape.strokeBorder(prominent ? Color.black.opacity(0.18) : MTheme.hairlineStrong, lineWidth: 0.75))
            .overlay(shape.strokeBorder(LinearGradient(colors: [Color.white.opacity(prominent ? 0.35 : 0.0), .clear], startPoint: .top, endPoint: .center), lineWidth: 0.75).padding(0.75))
            .overlay(shape.stroke(Color.accentColor.opacity(focused ? 0.65 : 0), lineWidth: 2).padding(-1.5))
            .shadow(color: pressed ? .clear : MTheme.shadow.opacity(0.7), radius: 0.8, x: 0, y: 0.8)
            .scaleEffect(pressed ? 0.985 : 1)
            .opacity(enabled ? 1 : 0.45)
            .animation(.easeOut(duration: 0.1), value: pressed)
            .onHover { h in withAnimation(.easeOut(duration: 0.12)) { hover = h } }
    }
}

/// Заголовок раскрывающегося раздела: фон и контур в цвете раздела, когда раскрыт; подсветка под указателем; лёгкое «вдавливание» при нажатии
struct MSectionHeaderStyle: ButtonStyle {
    let open: Bool
    let tint: Color
    func makeBody(configuration: Configuration) -> some View { MSectionHeaderBody(configuration: configuration, open: open, tint: tint) }
}

private struct MSectionHeaderBody: View {
    let configuration: ButtonStyle.Configuration
    let open: Bool
    let tint: Color
    @State private var hover = false
    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 7.5, style: .continuous)
        let pressed = configuration.isPressed
        configuration.label
            .background(shape.fill(open ? tint.opacity(0.13) : Color.primary.opacity(hover ? 0.085 : 0.045)))
            .overlay(shape.fill(Color.primary.opacity(pressed ? 0.07 : 0)))
            .overlay(shape.strokeBorder(open ? tint.opacity(0.38) : MTheme.hairline, lineWidth: 0.75))
            .scaleEffect(pressed ? 0.992 : 1)
            .animation(.easeOut(duration: 0.12), value: pressed)
            .animation(.easeOut(duration: 0.18), value: open)
            .onHover { h in withAnimation(.easeOut(duration: 0.12)) { hover = h } }
    }
}

/// Кнопка-значок без рамки: при наведении появляется мягкая подложка, при нажатии темнеет
struct MIconButtonStyle: ButtonStyle {
    var side: CGFloat = 22
    func makeBody(configuration: Configuration) -> some View { MIconButtonBody(configuration: configuration, side: side) }
}

private struct MIconButtonBody: View {
    let configuration: ButtonStyle.Configuration
    let side: CGFloat
    @Environment(\.isEnabled) private var enabled
    @State private var hover = false
    var body: some View {
        let pressed = configuration.isPressed
        configuration.label
            .frame(width: side, height: side)
            .background(RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(Color.primary.opacity(pressed ? 0.16 : (hover && enabled ? 0.08 : 0))))
            .contentShape(Rectangle())
            .opacity(enabled ? 1 : 0.4)
            .onHover { h in withAnimation(.easeOut(duration: 0.12)) { hover = h } }
    }
}

/// Главная кнопка-значок (например «Добавить»): акцентная плитка с градиентом, бликом и тенью
struct MAccentIconButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View { MAccentIconBody(configuration: configuration) }
}

private struct MAccentIconBody: View {
    let configuration: ButtonStyle.Configuration
    @State private var hover = false
    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 6, style: .continuous)
        let pressed = configuration.isPressed
        configuration.label
            .frame(width: 22, height: 22)
            .background(shape.fill(LinearGradient(colors: [Color.accentColor.opacity(hover ? 1 : 0.95), Color.accentColor.opacity(0.78)], startPoint: .top, endPoint: .bottom)))
            .overlay(shape.strokeBorder(Color.black.opacity(0.16), lineWidth: 0.75))
            .overlay(shape.strokeBorder(LinearGradient(colors: [Color.white.opacity(0.35), .clear], startPoint: .top, endPoint: .center), lineWidth: 0.75).padding(0.75))
            .overlay(shape.fill(Color.black.opacity(pressed ? 0.14 : 0)))
            .shadow(color: pressed ? .clear : MTheme.shadow, radius: 1, x: 0, y: 1)
            .scaleEffect(pressed ? 0.97 : 1)
            .onHover { h in withAnimation(.easeOut(duration: 0.12)) { hover = h } }
    }
}

/// Переключатель вида из значков (список / значки): выбранный сегмент приподнят над утопленной подложкой
struct MSegmentIcons: View {
    @Binding var selection: Int
    let symbols: [String]
    let helps: [String]
    var body: some View {
        HStack(spacing: 2) {
            ForEach(0..<symbols.count, id: \.self) { i in
                let on = selection == i
                Button { withAnimation(.easeOut(duration: 0.15)) { selection = i } } label: {
                    Image(systemName: symbols[i]).font(.system(size: 11, weight: .semibold))
                        .foregroundColor(on ? .primary : .secondary)
                        .frame(width: 22, height: 20)
                        .background(Group {
                            if on {
                                RoundedRectangle(cornerRadius: 5.5, style: .continuous)
                                    .fill(LinearGradient(colors: [MTheme.raisedTop, MTheme.raisedBottom], startPoint: .top, endPoint: .bottom))
                                    .overlay(RoundedRectangle(cornerRadius: 5.5, style: .continuous).strokeBorder(MTheme.hairlineStrong, lineWidth: 0.75))
                                    .shadow(color: MTheme.shadow, radius: 1, x: 0, y: 0.8)
                            }
                        })
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(helps[i])
            }
        }
        .padding(2)
        .background(RoundedRectangle(cornerRadius: 7.5, style: .continuous).fill(MTheme.fieldFill))
        .overlay(RoundedRectangle(cornerRadius: 7.5, style: .continuous).strokeBorder(MTheme.hairline, lineWidth: 0.75))
    }
}

/// Вкладки текстом в стиле «Монтажа»: выбранная приподнята над утопленной подложкой
struct MSegmentTabs: View {
    @Binding var selection: Int
    let titles: [String]
    let tags: [Int]
    var body: some View {
        HStack(spacing: 2) {
            ForEach(Array(zip(titles, tags)), id: \.1) { title, tag in
                let on = selection == tag
                Button { withAnimation(.easeOut(duration: 0.15)) { selection = tag } } label: {
                    Text(title)
                        .font(.system(size: 12, weight: on ? .semibold : .regular))
                        .foregroundColor(on ? .primary : .secondary)
                        .lineLimit(1).fixedSize()
                        .padding(.horizontal, 10).padding(.vertical, 4)
                        .background(Group {
                            if on {
                                RoundedRectangle(cornerRadius: 5.5, style: .continuous)
                                    .fill(LinearGradient(colors: [MTheme.raisedTop, MTheme.raisedBottom], startPoint: .top, endPoint: .bottom))
                                    .overlay(RoundedRectangle(cornerRadius: 5.5, style: .continuous).strokeBorder(MTheme.hairlineStrong, lineWidth: 0.75))
                                    .shadow(color: MTheme.shadow, radius: 1, x: 0, y: 0.8)
                            }
                        })
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(2)
        .background(RoundedRectangle(cornerRadius: 7.5, style: .continuous).fill(MTheme.fieldFill))
        .overlay(RoundedRectangle(cornerRadius: 7.5, style: .continuous).strokeBorder(MTheme.hairline, lineWidth: 0.75))
    }
}

/// Группа кнопок на общей подложке: родственные действия видны одним блоком
struct MToolGroup<Content: View>: View {
    @ViewBuilder var content: Content
    var body: some View {
        HStack(spacing: 4) { content }
            .padding(.horizontal, 7).padding(.vertical, 3)
            .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(MTheme.fieldFill))
            .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).strokeBorder(MTheme.hairline, lineWidth: 0.75))
    }
}

/// Панель кнопок внизу окна инструмента, как в файловом менеджере: сверху строка состояния, ниже кнопки равной ширины
struct MButtonPanel<Content: View>: View {
    var status: String = ""
    var busy = false
    @ViewBuilder var content: Content
    var body: some View {
        VStack(spacing: 6) {
            HStack(spacing: 6) {
                if busy { ProgressView().scaleEffect(0.5).frame(width: 16, height: 16) }
                Text(status).font(.caption).foregroundColor(.secondary).lineLimit(1).truncationMode(.middle)
                Spacer()
            }
            .frame(height: 16)
            HStack(spacing: 6) { content }
        }
        .padding(.horizontal, 10).padding(.vertical, 8)
        .mZone()
    }
}

/// Кнопка панели: название растягивается на всю ширину ячейки
func mPanelButton(_ title: String, prominent: Bool = false, action: @escaping () -> Void) -> some View {
    Button(action: action) { Text(title).lineLimit(1).frame(maxWidth: .infinity) }
        .buttonStyle(MButtonStyle(prominent: prominent))
}

/// Заголовок зоны: значок в цвете акцента и название
struct MZoneTitle: View {
    let title: String
    let symbol: String
    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: symbol).foregroundColor(.accentColor).font(.system(size: 12, weight: .semibold))
                .frame(width: 16, height: 16)
            Text(title).font(.system(size: 13, weight: .semibold)).tracking(0.1).lineLimit(1).fixedSize(horizontal: true, vertical: false)
        }
    }
}


/// Шапка окна инструмента: значок на цветной плитке, название и пояснение
struct ToolHeaderCard: View {
    let symbol: String
    let title: String
    var subtitle: String = ""
    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: symbol)
                .font(.system(size: 18, weight: .semibold)).foregroundColor(.white)
                .frame(width: 38, height: 38)
                .background(RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(LinearGradient(colors: [Color.accentColor, Color.accentColor.opacity(0.7)], startPoint: .top, endPoint: .bottom)))
                .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .strokeBorder(LinearGradient(colors: [Color.white.opacity(0.35), Color.black.opacity(0.14)], startPoint: .top, endPoint: .bottom), lineWidth: 0.75))
                .shadow(color: MTheme.shadow, radius: 1.5, x: 0, y: 1)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.headline)
                if !subtitle.isEmpty { Text(subtitle).font(.caption).foregroundColor(.secondary).lineLimit(2) }
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 12).padding(.vertical, 9)
        .mZone()
    }
}


/// Цвета значков монтажной панели — из палитры значков категорий главного меню
enum MTint {
    case orange, blue, red, green, teal, purple, brown, sky, gray
    var color: Color {
        switch self {
        case .orange: return Color(red: 0.96, green: 0.55, blue: 0.10)
        case .blue: return Color(red: 0.04, green: 0.40, blue: 0.95)
        case .red: return Color(red: 0.90, green: 0.25, blue: 0.25)
        case .green: return Color(red: 0.25, green: 0.70, blue: 0.40)
        case .teal: return Color(red: 0.20, green: 0.72, blue: 0.55)
        case .purple: return Color(red: 0.45, green: 0.35, blue: 0.85)
        case .brown: return Color(red: 0.55, green: 0.40, blue: 0.30)
        case .sky: return Color(red: 0.20, green: 0.65, blue: 0.85)
        case .gray: return Color(red: 0.50, green: 0.55, blue: 0.62)
        }
    }
}

/// Белый значок на цветной скруглённой плашке (как значки категорий главного меню)
struct MIconTile: View {
    let symbol: String
    let tint: MTint
    init(_ symbol: String, _ tint: MTint) { self.symbol = symbol; self.tint = tint }
    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: 10, weight: .semibold)).foregroundColor(.white)
            .frame(width: 18, height: 18)
            .background(RoundedRectangle(cornerRadius: 5, style: .continuous)
                .fill(LinearGradient(colors: [tint.color, tint.color.opacity(0.78)], startPoint: .top, endPoint: .bottom)))
            .overlay(RoundedRectangle(cornerRadius: 5, style: .continuous)
                .strokeBorder(LinearGradient(colors: [Color.white.opacity(0.32), Color.black.opacity(0.12)], startPoint: .top, endPoint: .bottom), lineWidth: 0.6))
    }
}

/// Название кнопки с цветным значком
struct MLabel: View {
    let title: String
    let symbol: String
    let tint: MTint
    init(_ title: String, _ symbol: String, _ tint: MTint) { self.title = title; self.symbol = symbol; self.tint = tint }
    var body: some View {
        HStack(spacing: 5) { MIconTile(symbol, tint); Text(title).lineLimit(1).fixedSize() }
    }
}

extension View {
    /// Цветной значок слева от кнопки-меню (у «Menu» macOS не рисует свой значок в подписи, поэтому он накладывается сверху)
    func mMenuIcon(_ symbol: String, _ tint: MTint) -> some View {
        self.padding(.leading, 23)
            .overlay(MIconTile(symbol, tint).overlay(MMenuIconClick()), alignment: .leading)
    }
}

/// Щелчок по значку слева от меню открывает это же меню (значок лежит поверх, а не внутри кнопки-меню)
struct MMenuIconClick: NSViewRepresentable {
    final class V: NSView {
        override func hitTest(_ point: NSPoint) -> NSView? { frame.contains(point) ? self : nil }
        override func mouseDown(with event: NSEvent) {
            guard let root = window?.contentView else { return }
            let mine = convert(bounds, to: nil)
            var best: (NSControl, CGFloat)? = nil
            func walk(_ v: NSView) {
                if v is NSPopUpButton || v is NSButton, let c = v as? NSControl, c !== self {
                    let r = c.convert(c.bounds, to: nil)
                    if abs(r.midY - mine.midY) < 14, r.minX >= mine.midX - 2 {
                        let d = r.minX - mine.maxX
                        if best == nil || d < best!.1 { best = (c, d) }
                    }
                }
                for sv in v.subviews { walk(sv) }
            }
            walk(root)
            if let c = best?.0 { c.performClick(nil) }
        }
    }
    func makeNSView(context: Context) -> V { V() }
    func updateNSView(_ v: V, context: Context) {}
}


/// Цвета закладок на линии времени
enum MMarkPalette {
    static let colors: [Color] = [
        Color(red: 0.20, green: 0.65, blue: 0.85), Color(red: 0.90, green: 0.25, blue: 0.25),
        Color(red: 0.96, green: 0.55, blue: 0.10), Color(red: 0.25, green: 0.70, blue: 0.40),
        Color(red: 0.45, green: 0.35, blue: 0.85), Color(red: 0.92, green: 0.35, blue: 0.55),
        Color(red: 0.20, green: 0.72, blue: 0.55), Color(red: 0.55, green: 0.40, blue: 0.30), Color(red: 0.98, green: 0.80, blue: 0.10), Color(red: 0.55, green: 0.56, blue: 0.60)]
    static let names = ["Голубой", "Красный", "Оранжевый", "Зелёный", "Фиолетовый", "Розовый", "Бирюзовый", "Коричневый", "Жёлтый", "Серый"]
    static let problem = 1   // красный: закладки файла о проблемах («Проверить проект»)
    static let base = 2      // оранжевый: обычный цвет закладок (как значок закладок на кадре в библиотеке)
    static func color(_ i: Int?) -> Color { colors[min(max(i ?? 0, 0), colors.count - 1)] }
}

extension MMark {
    /// Цвет закладки файла: выбранный в окне закладок; без выбора — фиолетовая у найденного объекта (по ней строится маска), оранжевая у обычной
    var fileColor: Color { MMarkPalette.color(color ?? (pt != nil ? 4 : MMarkPalette.base)) }
    /// Какой цвет получит закладка на линии времени, сделанная из этой закладки файла
    var tableColor: Int { color ?? (pt != nil ? 4 : MMarkPalette.base) }
}

/// Раскладка закладок на линии времени по «этажам»: стоящие рядом не перекрываются ни флажком, ни подписью
func mBookmarkLanes(_ marks: [MMark], pps: Double, labels: Bool) -> (lanes: [UUID: Int], count: Int) {
    var ends: [Double] = []
    var out: [UUID: Int] = [:]
    for mk in marks.sorted(by: { $0.time < $1.time }) {
        let x = mk.time * pps - 5
        var w: Double = 14
        if labels && !mk.text.isEmpty {
            let sz = (mk.text as NSString).size(withAttributes: [.font: NSFont.systemFont(ofSize: 9, weight: .semibold)]).width
            w += 3 + Double(sz) + 8
        }
        var lane = ends.firstIndex(where: { $0 + 2 <= x }) ?? ends.count
        if lane >= 3 { lane = ends.indices.min(by: { ends[$0] < ends[$1] }) ?? 0 }
        if lane == ends.count { ends.append(0) }
        ends[lane] = x + w
        out[mk.id] = lane
    }
    return (out, max(1, min(3, ends.count)))
}


extension View {
    /// Оформление окна инструмента, как в «Монтаже»: обычные кнопки — объёмные (MButtonStyle), поля ввода — утопленные (MFieldStyle).
    /// Кнопки и поля со своим стилем (.plain, .borderless, значки) не меняются
    func mToolStyle() -> some View { self.buttonStyle(MButtonStyle()).textFieldStyle(MFieldStyle()) }
}

extension View {
    /// Всплывающее окно поверх «Пуска» или инструмента (пароль, подтверждение, редактор): карточка с тонким контуром, бликом и мягкой тенью
    func mDialog(radius: CGFloat = 12) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        return self
            .background(shape.fill(MTheme.panel))
            .clipShape(shape)
            .overlay(shape.strokeBorder(MTheme.hairlineStrong, lineWidth: 0.75).allowsHitTesting(false))
            .overlay(shape.strokeBorder(LinearGradient(colors: [MTheme.highlight, .clear], startPoint: .top, endPoint: .center), lineWidth: 0.75)
                        .padding(0.75).allowsHitTesting(false))
            .shadow(color: MTheme.shadow, radius: 18, x: 0, y: 4)
            .shadow(color: MTheme.shadow.opacity(0.5), radius: 0.8, x: 0, y: 0.5)
    }
}

/// Поле ввода «Монтажа»: утопленное, с мягкой внутренней тенью и акцентным контуром при фокусе
struct MFieldStyle: TextFieldStyle {
    func _body(configuration: TextField<_Label>) -> some View { MFieldBody(field: configuration) }
}

private struct MFieldBody<F: View>: View {
    let field: F
    @FocusState private var focus: Bool
    var body: some View {
        field.textFieldStyle(.plain).focused($focus)
            .padding(.horizontal, 7).padding(.vertical, 4)
            .mInset(focused: focus)
    }
}


// MARK: - Игры (рисуются AppKit на тёмном поле)

/// Кнопки и плашки игр в стиле «Монтажа», но для тёмного поля: объёмная кнопка с бликом, контуром и тенью; стеклянная плашка.
/// Виды игр перевёрнуты (isFlipped = true): верх — меньший y
enum GameUI {
    private static func topLine(_ r: NSRect, inset: CGFloat, alpha: CGFloat) {
        NSColor(white: 1, alpha: alpha).setFill()
        NSRect(x: r.minX + inset, y: r.minY + 1, width: max(0, r.width - inset * 2), height: 1).fill()
    }

    /// Кнопка: градиент сверху вниз, тонкий контур, блик сверху, мягкая тень; prominent — цвета акцента
    static func button(_ r: NSRect, enabled: Bool = true, prominent: Bool = false) {
        let path = NSBezierPath(roundedRect: r, xRadius: 7, yRadius: 7)
        NSGraphicsContext.saveGraphicsState()
        let sh = NSShadow()
        sh.shadowColor = NSColor(white: 0, alpha: enabled ? 0.45 : 0.2)
        sh.shadowBlurRadius = 2
        sh.shadowOffset = NSSize(width: 0, height: -1)
        sh.set()
        NSColor(white: 0, alpha: 0.35).setFill()
        path.fill()
        NSGraphicsContext.restoreGraphicsState()
        let top: NSColor, bottom: NSColor
        if prominent {
            top = NSColor.controlAccentColor; bottom = NSColor.controlAccentColor.withAlphaComponent(0.78)
        } else {
            top = NSColor(white: 1, alpha: enabled ? 0.28 : 0.10); bottom = NSColor(white: 1, alpha: enabled ? 0.15 : 0.06)
        }
        NSGradient(starting: top, ending: bottom)?.draw(in: path, angle: 90)       // в перевёрнутом виде 90° — сверху вниз
        NSColor(white: 1, alpha: enabled ? 0.22 : 0.10).setStroke()
        let edge = NSBezierPath(roundedRect: r.insetBy(dx: 0.5, dy: 0.5), xRadius: 6.5, yRadius: 6.5)
        edge.lineWidth = 0.75
        edge.stroke()
        if enabled { topLine(r, inset: 6, alpha: prominent ? 0.35 : 0.28) }
    }

    /// Стеклянная плашка (счёт, надписи поверх поля): тёмная полупрозрачная карточка с тонким светлым контуром, бликом и тенью
    static func plate(_ r: NSRect, alpha: CGFloat = 0.62, radius: CGFloat = 10) {
        let path = NSBezierPath(roundedRect: r, xRadius: radius, yRadius: radius)
        NSGraphicsContext.saveGraphicsState()
        let sh = NSShadow()
        sh.shadowColor = NSColor(white: 0, alpha: 0.5)
        sh.shadowBlurRadius = 6
        sh.shadowOffset = NSSize(width: 0, height: -2)
        sh.set()
        NSColor(white: 0.04, alpha: alpha).setFill()
        path.fill()
        NSGraphicsContext.restoreGraphicsState()
        NSColor(white: 1, alpha: 0.14).setStroke()
        let edge = NSBezierPath(roundedRect: r.insetBy(dx: 0.5, dy: 0.5), xRadius: radius - 0.5, yRadius: radius - 0.5)
        edge.lineWidth = 0.75
        edge.stroke()
        topLine(r, inset: radius, alpha: 0.16)
    }
}
