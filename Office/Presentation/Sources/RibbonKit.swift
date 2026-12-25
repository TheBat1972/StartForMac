// Элементы ленты в едином стиле. Правила:
//  • у каждого смысла свой цвет: текст — синий, рисунки — оранжевый, фигуры — зелёный, линии и эффекты — фиолетовый, слайды — стальной,
//    таблицы — бирюзовый, видео — розовый, удаление — красный;
//  • главное действие — цветная плитка, второстепенное — небольшая кнопка со значком;
//  • в меню вместо одних слов — образец того, что получится.
import AppKit
import SwiftUI

enum Tint {
    private static func ns(_ l: (Double, Double, Double), _ d: (Double, Double, Double)) -> NSColor {
        let light = NSColor(srgbRed: l.0, green: l.1, blue: l.2, alpha: 1), dark = NSColor(srgbRed: d.0, green: d.1, blue: d.2, alpha: 1)
        return NSColor(name: nil) { $0.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? dark : light }
    }
    static let blueNS = ns((0.13, 0.42, 0.85), (0.42, 0.68, 1.0))
    static let greenNS = ns((0.13, 0.56, 0.34), (0.38, 0.80, 0.55))
    static let orangeNS = ns((0.84, 0.37, 0.06), (1.0, 0.60, 0.30))
    static let violetNS = ns((0.45, 0.30, 0.78), (0.70, 0.60, 1.0))
    static let tealNS = ns((0.03, 0.52, 0.58), (0.30, 0.80, 0.84))
    static let pinkNS = ns((0.80, 0.20, 0.48), (1.0, 0.50, 0.70))
    static let redNS = ns((0.80, 0.18, 0.18), (1.0, 0.45, 0.42))
    static let grayNS = ns((0.36, 0.39, 0.44), (0.72, 0.75, 0.80))
    static let steelNS = ns((0.20, 0.40, 0.54), (0.55, 0.76, 0.90))
    static let steel = Color(nsColor: steelNS)
    static let blue = Color(nsColor: blueNS), green = Color(nsColor: greenNS), orange = Color(nsColor: orangeNS), violet = Color(nsColor: violetNS)
    static let teal = Color(nsColor: tealNS), pink = Color(nsColor: pinkNS), red = Color(nsColor: redNS), gray = Color(nsColor: grayNS)
}

extension ObjectKind {
    var ns: NSColor {
        switch self {
        case .text: return Tint.blueNS
        case .shape: return Tint.greenNS
        case .picture: return Tint.orangeNS
        case .video, .cameo, .sound: return Tint.pinkNS
        case .line, .chart, .smartArt, .ink: return Tint.violetNS
        case .table: return Tint.tealNS
        default: return Tint.grayNS
        }
    }
    var color: Color { Color(nsColor: ns) }
    var icon: String {
        switch self {
        case .text: return "textformat"
        case .shape: return "square.on.circle"
        case .picture: return "photo"
        case .video: return "play.rectangle"
        case .cameo: return "person.crop.circle"
        case .sound: return "speaker.wave.2"
        case .line: return "line.diagonal"
        case .table: return "tablecells"
        case .chart: return "chart.bar.fill"
        case .smartArt: return "point.3.connected.trianglepath.dotted"
        case .ink: return "scribble.variable"
        case .group: return "square.on.square"
        case .several: return "square.stack"
        default: return "cube"
        }
    }
}

/// Значок SF Symbols; если такого нет в этой версии macOS, берётся запасной
struct Sym: View {
    let name: String
    init(_ n: String) { name = NSImage(systemSymbolName: n, accessibilityDescription: nil) != nil ? n : "circle.grid.2x2" }
    var body: some View { Image(systemName: name).symbolRenderingMode(.hierarchical) }
}

/// Горячие клавиши. Список собирается из меню программы, поэтому подсказки и контекстное меню всегда совпадают с ним
enum Keys {
    private static var list: [String: (key: String, mask: NSEvent.ModifierFlags)] = [:]
    static func reset() { list = [:] }
    /// title — название на языке программы. Первое сочетание главное
    static func note(_ title: String, _ key: String, _ mask: NSEvent.ModifierFlags) { if !key.isEmpty, list[title] == nil { list[title] = (key, mask) } }
    static func of(_ title: String) -> (key: String, mask: NSEvent.ModifierFlags)? { list[title] }

    static func symbol(_ title: String) -> String? {
        guard let k = list[title], let u = k.key.unicodeScalars.first else { return nil }
        var s = ""
        if k.mask.contains(.control) { s += "⌃" }
        if k.mask.contains(.option) { s += "⌥" }
        if k.mask.contains(.shift) { s += "⇧" }
        if k.mask.contains(.command) { s += "⌘" }
        switch Int(u.value) {
        case 8, 127: return s + "⌫"
        case 13: return s + "↩"
        case 32: return s + T("Пробел")
        case NSF1FunctionKey...NSF12FunctionKey: return s + "F" + String(Int(u.value) - NSF1FunctionKey + 1)
        default: return s + k.key.uppercased()
        }
    }
    /// Пункт меню миниатюр: своих сочетаний у такого меню нет, поэтому клавиши стоят в тексте
    static func menu(_ key: String) -> String { let t = T(key); return symbol(t).map { t + "    " + $0 } ?? t }
    /// Подсказка с клавишами: «Полужирный (⌘B)»
    static func help(_ title: String) -> String { symbol(title).map { title + " (" + $0 + ")" } ?? title }
}

/// Группа ленты: светлая карточка с подписью
struct Group2<V: View>: View {
    let title: String
    @ViewBuilder let content: () -> V
    var body: some View {
        VStack(spacing: 2) {
            HStack(alignment: .center, spacing: 5) { content() }.frame(height: 66)
            Text(title).font(.system(size: 9.5, weight: .medium)).foregroundColor(.secondary)
        }
        .padding(.horizontal, 9).padding(.top, 3).padding(.bottom, 4)
        .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Theme.card))
        .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).stroke(Theme.line, lineWidth: 0.75))
    }
}

/// Главная кнопка: значок на цветной плитке
struct Big: View {
    let icon: String, title: String
    var tint = Tint.orange
    var on = false
    let action: () -> Void
    /// Длинное слово помещается целиком: кнопка становится шире, а не рвёт его посередине
    private static var widths: [String: CGFloat] = [:]
    private var width: CGFloat {
        if let w = Big.widths[title] { return w }
        let f = NSFont.systemFont(ofSize: 10.5), words = title.components(separatedBy: .whitespacesAndNewlines)
        let w = max(66, (words.map { ($0 as NSString).size(withAttributes: [.font: f]).width }.max() ?? 0).rounded(.up) + 8)
        Big.widths[title] = w
        return w
    }
    var body: some View {
        Button(action: action) {
            VStack(spacing: 4) {
                Sym(icon).font(.system(size: 17, weight: .medium)).foregroundColor(on ? .white : tint)
                    .frame(width: 40, height: 31)
                    .background(RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(LinearGradient(colors: on ? [tint.opacity(0.85), tint] : [tint.opacity(0.13), tint.opacity(0.24)], startPoint: .top, endPoint: .bottom)))
                    .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).stroke(tint.opacity(0.28), lineWidth: 0.75))
                Text(title).font(.system(size: 10.5)).multilineTextAlignment(.center).lineLimit(2).fixedSize(horizontal: false, vertical: true).frame(height: 27, alignment: .top)
            }.frame(width: width, height: 66)
        }.buttonStyle(RibbonButton(tint: tint)).help(Keys.help(title))
    }
}

/// Небольшая кнопка: значок, при желании с подписью
struct Small: View {
    let icon: String, help: String
    var on = false, text: String? = nil
    var tint = Tint.gray
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Sym(icon).font(.system(size: 13, weight: on ? .semibold : .regular)).foregroundColor(tint).frame(width: 19, height: 18)
                if let t = text { Text(t).font(.system(size: 11.5)) }
            }.padding(.horizontal, 4).frame(height: 22)
        }.buttonStyle(RibbonButton(on: on, tint: tint)).help(Keys.help(help))
    }
}

/// Кнопка с выпадающей панелью
struct Drop<C: View>: View {
    let icon: String, text: String?, help: String
    var tint = Tint.gray
    @ViewBuilder let content: () -> C
    @State private var open = false
    var body: some View {
        Button { open = true } label: {
            HStack(spacing: 5) {
                Sym(icon).font(.system(size: 13)).foregroundColor(tint).frame(width: 19, height: 18)
                if let t = text { Text(t).font(.system(size: 11.5)) }
                Image(systemName: "chevron.down").font(.system(size: 7, weight: .bold)).foregroundColor(.secondary)
            }.padding(.horizontal, 4).frame(height: 22)
        }
        .buttonStyle(RibbonButton(on: open, tint: tint)).help(Keys.help(help))
        .popover(isPresented: $open, arrowEdge: .bottom) { VStack(alignment: .leading, spacing: 1) { content() }.padding(8) }
    }
}

struct DropTitle: View {
    let text: String
    init(_ t: String) { text = t }
    var body: some View { Text(text).font(.system(size: 10.5, weight: .semibold)).foregroundColor(.secondary).padding(.horizontal, 6).padding(.top, 4).padding(.bottom, 2) }
}

/// Строка выпадающей панели: образец и название. Выбор закрывает панель
struct DropRow<S: View>: View {
    let title: String
    var tint = Tint.gray
    let action: () -> Void
    @ViewBuilder let sample: () -> S
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        Button { dismiss(); action() } label: {
            HStack(spacing: 10) { sample().foregroundColor(tint); Text(title).font(.system(size: 12)); Spacer(minLength: 12); if let k = Keys.symbol(title) { Text(k).font(.system(size: 11)).foregroundColor(.secondary) } }
                .padding(.horizontal, 7).frame(minWidth: 150, minHeight: 27)
        }.buttonStyle(RibbonButton(tint: tint))
    }
}

/// Плитка-значок в панели (выравнивание, порядок)
struct DropTile: View {
    let icon: String, help: String
    var tint = Tint.gray
    var stay = false                 // панель не закрывается после нажатия
    let action: () -> Void
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        Button { if !stay { dismiss() }; action() } label: { Sym(icon).font(.system(size: 16)).foregroundColor(tint).frame(width: 36, height: 30) }
            .buttonStyle(RibbonButton(tint: tint)).help(Keys.help(help))
    }
}

// MARK: - Образцы

struct LineSample: View {
    var width = 2.0, dash: [CGFloat] = [], head = false, tail = false
    var body: some View {
        Path { p in
            p.move(to: CGPoint(x: 2, y: 8)); p.addLine(to: CGPoint(x: 66, y: 8))
            if tail { p.move(to: CGPoint(x: 59, y: 3)); p.addLine(to: CGPoint(x: 66, y: 8)); p.addLine(to: CGPoint(x: 59, y: 13)) }
            if head { p.move(to: CGPoint(x: 9, y: 3)); p.addLine(to: CGPoint(x: 2, y: 8)); p.addLine(to: CGPoint(x: 9, y: 13)) }
        }.stroke(style: StrokeStyle(lineWidth: CGFloat(width), lineCap: .butt, lineJoin: .round, dash: dash)).frame(width: 68, height: 16)
    }
}

struct RatioSample: View {
    let w: CGFloat, h: CGFloat
    var body: some View {
        let k = 18 / max(w, h)
        RoundedRectangle(cornerRadius: 2).fill(Tint.orange.opacity(0.22)).overlay(RoundedRectangle(cornerRadius: 2).stroke(Tint.orange, lineWidth: 1.2))
            .frame(width: w * k, height: h * k).frame(width: 24, height: 20)
    }
}

/// Макеты миниатюрами, а не списком названий
struct LayoutGallery: View {
    @ObservedObject var e: Editor
    let pick: (String) -> Void
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        let list = e.layoutsList()
        ScrollView {
            LazyVGrid(columns: Array(repeating: GridItem(.fixed(132), spacing: 8), count: 3), spacing: 8) {
                ForEach(0..<list.count, id: \.self) { i in
                    Button { dismiss(); pick(list[i].part) } label: {
                        VStack(spacing: 4) {
                            Group { if let im = Thumbs.image(e.deck, list[i].part, 1) { Image(nsImage: im).resizable().aspectRatio(contentMode: .fit) } else { Color.white } }
                                .frame(width: 122, height: 72).overlay(RoundedRectangle(cornerRadius: 3).stroke(Theme.line))
                            Text(list[i].name).font(.system(size: 10.5)).lineLimit(1)
                        }.padding(5)
                    }.buttonStyle(RibbonButton())
                }
            }.padding(4)
        }.frame(width: 424, height: min(340, CGFloat((list.count + 2) / 3) * 108 + 8))
    }
}

extension Editor {
    /// Включён ли параметр стиля таблицы (строка заголовка, полосы…)
    func tableFlag(_ k: String) -> Bool {
        guard let i = selection.first, let n = spTree?.kids, i < n.count else { return false }
        return n[i].at("graphic/graphicData/tbl/tblPr")?.flag(k) ?? false
    }
}
