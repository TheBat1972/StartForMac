// Каталог фигур. Стандартные (их 187) описаны формулами из открытого стандарта Office Open XML, поэтому совпадают с PowerPoint
// и пишутся в файл как его собственные. Дополнительные — обычные контуры: PowerPoint открывает их как фигуры с произвольным контуром.
import AppKit
import SwiftUI

enum Shapes {
    struct Info: Identifiable {
        let id: String, ru: String, en: String, find: String
        var title: String { Loc.english ? en : ru }
    }
    struct Group: Identifiable {
        let ru: String, en: String
        var items: [Info] = []
        var id: String { ru }
        var title: String { Loc.english ? en : ru }
        var icon: String { Shapes.looks[ru]?.0 ?? "square.on.circle" }
        var tint: Color { Shapes.looks[ru]?.1 ?? Tint.green }
    }
    fileprivate static let looks: [String: (String, Color)] = [
        "Линии": ("line.diagonal", Tint.violet), "Прямоугольники": ("rectangle.fill", Tint.green), "Основные фигуры": ("circle.square.fill", Tint.green),
        "Стрелки": ("arrow.right", Tint.blue), "Безопасность и видео": ("shield.fill", Tint.red), "Компьютеры": ("desktopcomputer", Tint.violet), "Бизнес и рост": ("chart.bar.fill", Tint.orange),
        "Циклы и связи": ("arrow.triangle.2.circlepath", Tint.teal), "Предметы и люди": ("person.2.fill", Tint.pink), "Символы и знаки": ("heart.fill", Tint.red),
        "Блок-схема": ("flowchart.fill", Tint.steel), "Звёзды и ленты": ("star.fill", Tint.orange), "Выноски": ("bubble.left.fill", Tint.blue), "Кнопки": ("play.square.fill", Tint.gray)]

    static func plain(_ s: String) -> String { s.lowercased().replacingOccurrences(of: "ё", with: "е") }
    /// Все слова запроса должны найтись, в любом порядке
    static func fits(_ text: String, _ query: [String]) -> Bool { query.allSatisfy { text.contains($0) } }
    static func words(_ q: String) -> [String] { plain(q).split(separator: " ").map(String.init) }

    static let groups: [Group] = {
        var out: [Group] = []
        for l in lines("shapelist") {
            if l.hasPrefix("# ") {
                let p = l.dropFirst(2).components(separatedBy: "|")
                out.append(Group(ru: p[0], en: p.count > 1 ? p[1] : p[0]))
            } else {
                let p = l.components(separatedBy: "|")
                guard p.count >= 3, !out.isEmpty else { continue }
                out[out.count - 1].items.append(Info(id: p[0], ru: p[1], en: p[2], find: plain(l)))
            }
        }
        return out
    }()
    static let byID: [String: Info] = Dictionary(groups.flatMap { $0.items }.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
    static func lines(_ name: String) -> [String] {
        guard let d = Res.data(name, "txt"), let s = String(data: d, encoding: .utf8) else { return [] }
        return s.components(separatedBy: "\n").filter { !$0.isEmpty }
    }

    /// Формулы стандартных фигур
    static let presets: [String: XNode] = {
        var r: [String: XNode] = [:]
        for n in Res.xml("shapes")?.all("s") ?? [] { if let id = n["id"] { r[id] = n } }
        return r
    }()

    /// Дополнительные фигуры: готовый custGeom и размеры контура
    static let own: [String: (node: XNode, w: Double, h: Double)] = {
        var r: [String: (node: XNode, w: Double, h: Double)] = [:]
        for l in lines("ownshapes") {
            let p = l.components(separatedBy: "|")
            guard p.count == 6 else { continue }
            let s = p[4].components(separatedBy: ",")
            guard s.count == 2, let w = Double(s[0]), let h = Double(s[1]) else { continue }
            let path = XNode("a:path", [(k: "w", v: s[0]), (k: "h", v: s[1])])
            for sub in p[5].components(separatedBy: "M") where !sub.isEmpty {
                for (i, q) in sub.components(separatedBy: " ").enumerated() {
                    let c = q.components(separatedBy: ",")
                    guard c.count == 2 else { continue }
                    path.kids.append(XNode(i == 0 ? "a:moveTo" : "a:lnTo", [], [XNode("a:pt", [(k: "x", v: c[0]), (k: "y", v: c[1])])]))
                }
                path.kids.append(XNode("a:close"))
            }
            let rect = XNode("a:rect", [(k: "l", v: "0"), (k: "t", v: "0"), (k: "r", v: "r"), (k: "b", v: "b")])
            let g = XNode("a:custGeom", [], [XNode("a:avLst"), XNode("a:gdLst"), XNode("a:ahLst"), XNode("a:cxnLst"), rect, XNode("a:pathLst", [], [path])])
            r["own:" + p[0]] = (node: g, w: w, h: h)
        }
        return r
    }()

    /// Разметка контура для файла
    static func geometry(_ id: String) -> XNode {
        own[id]?.node.copy() ?? XNode("a:prstGeom", [(k: "prst", v: id)], [XNode("a:avLst")])
    }

    /// Соединительные линии: контур и стрелки на концах
    static func line(_ id: String) -> (prst: String, head: Bool, tail: Bool)? {
        switch id {
        case "line": return ("line", false, false)
        case "arrow": return ("straightConnector1", false, true)
        case "arrow2": return ("straightConnector1", true, true)
        case "bent": return ("bentConnector3", false, false)
        case "bentArrowLine": return ("bentConnector3", false, true)
        case "bentArrow2": return ("bentConnector3", true, true)
        case "curved": return ("curvedConnector3", false, false)
        case "curvedArrow": return ("curvedConnector3", false, true)
        case "curvedArrow2": return ("curvedConnector3", true, true)
        default: return nil
        }
    }

    /// Размер, с которым фигура встаёт по простому щелчку
    static func size(_ id: String) -> CGSize {
        if let o = own[id] { let k = 100 / max(o.w, o.h, 1); return CGSize(width: o.w * k, height: o.h * k) }
        switch id {
        case "leftBracket", "rightBracket", "leftBrace", "rightBrace": return CGSize(width: 22, height: 110)
        case "upArrow", "downArrow", "upDownArrow": return CGSize(width: 70, height: 120)
        case "rightArrow", "leftArrow", "leftRightArrow", "stripedRightArrow", "notchedRightArrow", "homePlate", "swooshArrow": return CGSize(width: 130, height: 75)
        case "ribbon", "ribbon2", "ellipseRibbon", "ellipseRibbon2", "leftRightRibbon", "wave", "doubleWave", "horizontalScroll": return CGSize(width: 170, height: 75)
        case "flowChartConnector", "flowChartSummingJunction", "flowChartOr", "flowChartMagneticTape": return CGSize(width: 90, height: 90)
        default:
            if id.hasPrefix("flowChart") { return CGSize(width: 130, height: 80) }
            if id.lowercased().contains("callout") && !id.contains("Arrow") { return CGSize(width: 140, height: 85) }
            return CGSize(width: 100, height: 100)
        }
    }

    // Недавние
    static var recent: [String] {
        get { (UserDefaults.standard.stringArray(forKey: "recentShapes") ?? []).filter { byID[$0] != nil } }
        set { UserDefaults.standard.set(Array(newValue.prefix(24)), forKey: "recentShapes") }
    }
    static func used(_ id: String) { recent = [id] + recent.filter { $0 != id } }
}

/// Рисунок фигуры в галерее: сама фигура, а не значок
struct ShapeIcon: View {
    let prst: String
    var tint = Tint.green
    var body: some View {
        Canvas { c, area in
            let box = Shapes.size(prst), pad: CGFloat = 2.5
            let k = min((area.width - 2 * pad) / box.width, (area.height - 2 * pad) / box.height)
            let w = box.width * k, h = box.height * k
            c.translateBy(x: (area.width - w) / 2, y: (area.height - h) / 2)
            if let l = Shapes.line(prst) {
                let inset: CGFloat = 3, g = Geometry.preset(l.prst, Double(w - 2 * inset), Double(h - 2 * inset), [:])
                c.translateBy(x: inset, y: inset)
                for p in g.parts { c.stroke(Path(p.path), with: .color(tint), lineWidth: 1.5) }
                let straight = !l.prst.hasPrefix("bent") && !l.prst.hasPrefix("curved")
                let a: CGFloat = straight ? .pi / 4 : 0
                if l.tail { ShapeIcon.tip(c, CGPoint(x: w - 2 * inset, y: h - 2 * inset), a, tint) }
                if l.head { ShapeIcon.tip(c, .zero, a + .pi, tint) }
                return
            }
            let open = Geometry.openShapes.contains(prst)
            for p in Geometry.preset(prst, Double(w), Double(h), [:]).parts {
                let path = Path(p.path)
                if p.fill && !open { c.fill(path, with: .color(tint.opacity(0.42 - p.shade * 0.6)), style: FillStyle(eoFill: true)) }
                if p.stroke { c.stroke(path, with: .color(tint), lineWidth: open ? 1.5 : 0.9) }
            }
        }
    }
    private static func tip(_ c: GraphicsContext, _ p: CGPoint, _ angle: CGFloat, _ tint: Color) {
        var t = Path()
        for (i, a) in [angle, angle + 2.55, angle - 2.55].enumerated() {
            let r: CGFloat = i == 0 ? 2.5 : 5, q = CGPoint(x: p.x + cos(a) * r, y: p.y + sin(a) * r)
            if i == 0 { t.move(to: q) } else { t.addLine(to: q) }
        }
        t.closeSubpath()
        c.fill(t, with: .color(tint))
    }
}

/// Список разделов слева: общий для фигур и значков
struct SectionList: View {
    struct Row: Identifiable { let id: String, title: String, icon: String, tint: Color, count: Int }
    let rows: [Row]
    @Binding var now: String
    var body: some View {
        ScrollView {
            VStack(spacing: 1) {
                ForEach(rows) { r in
                    let on = r.id == now
                    Button { now = r.id } label: {
                        HStack(spacing: 7) {
                            Sym(r.icon).font(.system(size: 10.5, weight: .semibold)).foregroundColor(.white).frame(width: 21, height: 21).background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(r.tint))
                            Text(r.title).font(.system(size: 11.5, weight: on ? .semibold : .regular)).lineLimit(1).minimumScaleFactor(0.8)
                            Spacer(minLength: 2)
                            Text(String(r.count)).font(.system(size: 10)).foregroundColor(.secondary)
                        }.padding(.horizontal, 7).frame(height: 28)
                    }.buttonStyle(RibbonButton(on: on, tint: r.tint))
                }
            }.padding(8)
        }.frame(width: 196).background(Theme.side)
    }
}

struct SearchField: View {
    let hint: String
    @Binding var text: String
    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass").foregroundColor(.secondary)
            TextField(T(hint), text: $text).textFieldStyle(.plain).font(.system(size: 12.5))
            if !text.isEmpty { Button { text = "" } label: { Image(systemName: "xmark.circle.fill").foregroundColor(.secondary) }.buttonStyle(.plain) }
        }.padding(.horizontal, 9).frame(height: 28).background(RoundedRectangle(cornerRadius: 8).fill(Color.primary.opacity(0.07)))
    }
}

struct ShapeGallery: View {
    @ObservedObject var e: Editor
    var lines = false          // линии предлагаются при вставке, но не при замене формы
    let pick: (String) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    @State private var now = "*"
    private static let connectors: Set<String> = ["line", "arrow", "arrow2", "bent", "bentArrowLine", "bentArrow2", "curved", "curvedArrow", "curvedArrow2"]

    private func allowed(_ i: Shapes.Info) -> Bool { lines || !ShapeGallery.connectors.contains(i.id) }
    private var groups: [Shapes.Group] {
        Shapes.groups.map { g in var x = g; x.items = g.items.filter(allowed); return x }.filter { !$0.items.isEmpty }
    }
    private var recent: [Shapes.Info] { Shapes.recent.compactMap { Shapes.byID[$0] }.filter(allowed) }

    private var rows: [SectionList.Row] {
        let all = groups
        var r = [SectionList.Row(id: "*", title: T("Все фигуры"), icon: "square.grid.3x3.fill", tint: Tint.gray, count: all.reduce(0) { $0 + $1.items.count })]
        if !recent.isEmpty { r.append(.init(id: "recent", title: T("Недавние"), icon: "clock.fill", tint: Tint.gray, count: recent.count)) }
        return r + all.map { SectionList.Row(id: $0.id, title: $0.title, icon: $0.icon, tint: $0.tint, count: $0.items.count) }
    }
    private var shown: [Shapes.Group] {
        let q = Shapes.words(query)
        if !q.isEmpty { return groups.map { g in var x = g; x.items = g.items.filter { Shapes.fits($0.find, q) || Shapes.fits(Shapes.plain(g.ru + " " + g.en), q) }; return x }.filter { !$0.items.isEmpty } }
        if now == "recent" { var g = Shapes.Group(ru: "Недавние", en: "Recent"); g.items = recent; return [g] }
        return now == "*" ? groups : groups.filter { $0.id == now }
    }

    var body: some View {
        let list = shown
        HStack(spacing: 0) {
            SectionList(rows: rows, now: Binding(get: { query.isEmpty ? now : "" }, set: { now = $0; query = "" }))
            Rectangle().fill(Theme.line).frame(width: 1)
            VStack(spacing: 0) {
                SearchField(hint: "Найти фигуру: стрелка, щит, камера…", text: $query).padding(10)
                Rectangle().fill(Theme.line).frame(height: 1)
                if !lines, e.hasShape {
                    Button { dismiss(); e.commit(); e.clearShape() } label: {
                        HStack(spacing: 8) {
                            Sym("arrow.uturn.backward").foregroundColor(Tint.red)
                            Text(T("Убрать форму")).font(.system(size: 12, weight: .semibold)).foregroundColor(Tint.red)
                            Text(T("снова обычный прямоугольник")).font(.system(size: 11.5)).foregroundColor(.secondary)
                            Spacer()
                        }.padding(.horizontal, 10).frame(height: 30).background(RoundedRectangle(cornerRadius: 7).fill(Tint.red.opacity(0.10)))
                    }.buttonStyle(RibbonButton(tint: Tint.red)).padding(.horizontal, 10).padding(.vertical, 7)
                    Rectangle().fill(Theme.line).frame(height: 1)
                }
                if list.isEmpty { Spacer(); Text(T("Ничего не найдено")).foregroundColor(.secondary); Spacer() } else {
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 8) {
                            ForEach(list) { g in
                                Text(g.title).font(.system(size: 12, weight: .semibold)).foregroundColor(g.tint)
                                LazyVGrid(columns: Array(repeating: GridItem(.fixed(44), spacing: 3), count: 9), alignment: .leading, spacing: 3) {
                                    ForEach(g.items) { s in
                                        Button { Shapes.used(s.id); pick(s.id); dismiss() } label: { ShapeIcon(prst: s.id, tint: g.tint).frame(width: 34, height: 30).frame(width: 44, height: 38) }
                                            .buttonStyle(RibbonButton(tint: g.tint)).help(s.title)
                                    }
                                }
                            }
                        }.padding(12)
                    }.id(now + (query.isEmpty ? "" : "?"))
                }
            }
        }.frame(width: 640, height: 480)
    }
}
