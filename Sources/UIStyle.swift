// Общий стиль окон инструментов «Пуска»: зоны-карточки, группы кнопок, заголовки зон.
// Подробные правила: библиотека, просмотр, свойства и дорожки в «Видео монтаже» — отдельные карточки;
// родственные кнопки собраны в группы; главные действия выделены цветом.
import SwiftUI
import AppKit

extension View {
    /// Зона окна (библиотека, просмотр, свойства, дорожки): карточка со скруглёнными углами, тонкой рамкой и лёгкой тенью
    func mZone() -> some View {
        let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
        return self
            .background(shape.fill(Color(nsColor: .controlBackgroundColor)))
            .clipShape(shape)
            .overlay(shape.stroke(Color.primary.opacity(0.09), lineWidth: 1))
            .shadow(color: Color.black.opacity(0.10), radius: 3, x: 0, y: 1)
    }
}

/// Группа кнопок на общей подложке: родственные действия видны одним блоком
struct MToolGroup<Content: View>: View {
    @ViewBuilder var content: Content
    var body: some View {
        HStack(spacing: 4) { content }
            .padding(.horizontal, 7).padding(.vertical, 3)
            .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(Color.primary.opacity(0.06)))
            .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).stroke(Color.primary.opacity(0.07), lineWidth: 1))
    }
}

/// Заголовок зоны: значок в цвете акцента и название
struct MZoneTitle: View {
    let title: String
    let symbol: String
    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: symbol).foregroundColor(.accentColor).font(.system(size: 12, weight: .semibold))
            Text(title).font(.system(size: 13, weight: .semibold))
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
            .background(RoundedRectangle(cornerRadius: 5, style: .continuous).fill(tint.color))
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
            .overlay(MIconTile(symbol, tint).allowsHitTesting(false), alignment: .leading)
    }
}


/// Цвета закладок на линии времени
enum MMarkPalette {
    static let colors: [Color] = [
        Color(red: 0.20, green: 0.65, blue: 0.85), Color(red: 0.90, green: 0.25, blue: 0.25),
        Color(red: 0.96, green: 0.55, blue: 0.10), Color(red: 0.25, green: 0.70, blue: 0.40),
        Color(red: 0.45, green: 0.35, blue: 0.85), Color(red: 0.92, green: 0.35, blue: 0.55),
        Color(red: 0.20, green: 0.72, blue: 0.55), Color(red: 0.55, green: 0.40, blue: 0.30)]
    static let names = ["Голубой", "Красный", "Оранжевый", "Зелёный", "Фиолетовый", "Розовый", "Бирюзовый", "Коричневый"]
    static func color(_ i: Int?) -> Color { colors[min(max(i ?? 0, 0), colors.count - 1)] }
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
