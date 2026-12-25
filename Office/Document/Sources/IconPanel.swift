// Окно «Значки». В документ они встают картинками PNG с прозрачным фоном, поэтому в Word выглядят так же, как здесь.
import AppKit
import SwiftUI

enum IconInsert {
    static let prefix = "px.icon:"
    /// Метка для перетаскивания: номер значка и цвет
    static func tag(_ i: MIcon, _ hex: String) -> String { prefix + i.id + "|" + hex }

    static func load(_ tag: String) -> (data: Data, title: String)? {
        guard tag.hasPrefix(prefix) else { return nil }
        let p = tag.dropFirst(prefix.count).components(separatedBy: "|")
        guard p.count == 2 else { return nil }
        guard let i = MIcons.byID[p[0]], let img = MIconRender.image(i, size: 512, color: RGBA(hex: p[1])?.ns), let t = img.tiffRepresentation,
              let d = NSBitmapImageRep(data: t)?.representation(using: .png, properties: [:]) else { return nil }
        return (d, i.title)
    }

    /// at — где отпустили мышь, в координатах окна. Без него значок встаёт у курсора
    @discardableResult static func add(_ tag: String, to e: Editor, at p: NSPoint? = nil) -> Bool {
        guard let x = load(tag) else { NSSound.beep(); return false }
        e.tool = nil
        if e.picked != nil || !e.many.isEmpty { e.unpick() }
        let u = e.undo
        u?.beginUndoGrouping()
        defer { u?.endUndoGrouping() }
        guard e.insertPicture(x.data, "png", side: 64, alt: x.title) else { return false }
        if let q = p, let s = e.spot, s.box.table == nil {
            let at = e.pages.convert(q, from: nil), l = e.pages.sheets
            if let i = l.firstIndex(where: { $0.frame.contains(at) }) {
                let f = l[i].frame
                e.land("Рисунок", s, sheet: i, rect: NSRect(x: at.x - f.minX - s.rect.width / 2, y: at.y - f.minY - s.rect.height / 2, width: s.rect.width, height: s.rect.height), angle: 0)
            }
        }
        return true
    }
}

final class IconPanel: NSPanel {
    private static var panel: IconPanel?
    override func close() {
        parent?.removeChildWindow(self)
        super.close()
        contentView = nil
        if IconPanel.panel === self { IconPanel.panel = nil }
    }
    static func open(_ e: Editor) {
        panel?.close()
        guard let win = e.scroll?.window else { return }
        let p = IconPanel(contentRect: NSRect(x: 0, y: 0, width: 620, height: 560), styleMask: [.titled, .closable, .utilityWindow], backing: .buffered, defer: false)
        p.title = T("Значки")
        p.isReleasedWhenClosed = false
        p.hidesOnDeactivate = true
        p.contentView = NSHostingView(rootView: IconView(e: e))
        let f = win.frame
        p.setFrameTopLeftPoint(NSPoint(x: max(f.minX + 20, f.maxX - 650), y: f.maxY - 190))
        win.addChildWindow(p, ordered: .above)
        p.makeKeyAndOrderFront(nil)
        panel = p
    }
}

private struct HoverCell: ViewModifier {
    @State private var over = false
    func body(content: Content) -> some View {
        content.frame(width: 54, height: 50).background(RoundedRectangle(cornerRadius: 7).fill(over ? Tint.orange.opacity(0.16) : .clear))
            .contentShape(Rectangle()).onHover { over = $0 }
    }
}

struct IconView: View {
    @ObservedObject var e: Editor
    @State private var query = ""
    @State private var now = "*"
    @AppStorage("iconColor") private var hex = ""
    @State private var custom = Color.orange
    @State private var recent = UserDefaults.standard.stringArray(forKey: "recentSigns") ?? []

    private static let ready: [MIcon] = MIcons.all.filter { MIconRender.image($0, size: 88, color: nil) != nil }     // без символов, которых нет в этой macOS
    private static let looks: [MIconCat: (String, Color)] = [
        .road: ("octagon.fill", Tint.red), .warn: ("exclamationmark.triangle.fill", Tint.orange), .ban: ("nosign", Tint.red), .must: ("circle.fill", Tint.blue), .safe: ("cross.case.fill", Tint.green),
        .fire: ("flame.fill", Tint.red), .med: ("heart.text.square.fill", Tint.pink), .hazard: ("bolt.trianglebadge.exclamationmark.fill", Tint.orange), .home: ("house.fill", Tint.teal), .office: ("briefcase.fill", Tint.steel),
        .sign: ("star.fill", Tint.violet), .weather: ("cloud.sun.fill", Tint.blue), .travel: ("car.fill", Tint.steel), .tech: ("desktopcomputer", Tint.gray), .life: ("person.2.fill", Tint.pink)]

    private var found: [MIcon] { IconView.ready.filter { Shapes.fits(Shapes.plain($0.name + " " + $0.en + " " + $0.words), Shapes.words(query)) } }

    private var rows: [SectionList.Row] {
        var r = [SectionList.Row(id: "*", title: T("Все значки"), icon: "square.grid.3x3.fill", tint: Tint.gray, count: IconView.ready.count)]
        if !recent.isEmpty { r.append(SectionList.Row(id: "recent", title: T("Недавние"), icon: "clock.fill", tint: Tint.gray, count: recent.count)) }
        return r + MIconCat.allCases.map { c in SectionList.Row(id: c.rawValue, title: c.title, icon: IconView.looks[c]?.0 ?? "circle", tint: IconView.looks[c]?.1 ?? Tint.gray, count: IconView.ready.filter { $0.cat == c }.count) }
    }

    private func use(_ tag: String) {
        IconInsert.add(tag, to: e)
        recent = Array(([tag] + recent.filter { $0 != tag }).prefix(48))
        UserDefaults.standard.set(recent, forKey: "recentSigns")
    }

    // Не Button: он забирает мышь себе, и значок нельзя было бы перетащить
    private func cell<V: View>(_ tag: String, _ title: String, @ViewBuilder _ v: () -> V) -> some View {
        v().modifier(HoverCell()).help(title)
            .onTapGesture { use(tag) }
            .onDrag { NSItemProvider(object: tag as NSString) }
    }
    private func icon(_ i: MIcon, _ hex: String) -> some View {
        cell(IconInsert.tag(i, hex), i.title) { if let g = MIconRender.image(i, size: 88, color: RGBA(hex: hex)?.ns) { Image(nsImage: g).resizable().interpolation(.high).frame(width: 40, height: 40) } }
    }
    @ViewBuilder private var grid: some View {
        if query.isEmpty && now == "recent" {
            ForEach(recent, id: \.self) { t in
                let p = t.dropFirst(IconInsert.prefix.count).components(separatedBy: "|")
                if p.count == 2, let i = MIcons.byID[p[0]] { icon(i, p[1]) }
            }
        } else {
            ForEach(query.isEmpty ? IconView.ready.filter { now == "*" || $0.cat.rawValue == now } : found) { icon($0, hex) }
        }
    }

    private func dot(_ h: String) -> some View {
        Button { hex = hex == h ? "" : h } label: {
            Circle().fill(Color(nsColor: (RGBA(hex: h) ?? .black).ns)).frame(width: 18, height: 18).overlay(Circle().stroke(hex == h ? Tint.orange : Theme.line, lineWidth: hex == h ? 2.5 : 1))
        }.buttonStyle(.plain)
    }
    private var theme: [String] {
        return ["tx1", "accent1", "accent2", "accent3", "accent4", "accent5", "accent6"].map { e.book.themeColor($0).hex }
    }

    private var options: some View {
        HStack(spacing: 7) {
            Button { hex = "" } label: { Text(T("Свои цвета")).font(.system(size: 11)).padding(.horizontal, 8).frame(height: 24) }.buttonStyle(RibbonButton(on: hex.isEmpty, tint: Tint.orange))
            ForEach(theme.indices, id: \.self) { dot(theme[$0]) }
            ColorPicker("", selection: $custom, supportsOpacity: false).labelsHidden().help(T("Другой цвет"))
                .onChange(of: custom) { c in if let n = NSColor(c).usingColorSpace(.sRGB) { hex = RGBA(r: Double(n.redComponent), g: Double(n.greenComponent), b: Double(n.blueComponent)).hex } }
            Spacer()
        }.padding(.horizontal, 12).frame(height: 38)
    }

    var body: some View {
        VStack(spacing: 0) {
            SearchField(hint: "Найти значок: пожар, камера, стоп…", text: $query).padding(10)
            Rectangle().fill(Theme.line).frame(height: 1)
            HStack(spacing: 0) {
                SectionList(rows: rows, now: Binding(get: { query.isEmpty ? now : "" }, set: { now = $0; query = "" }))
                Rectangle().fill(Theme.line).frame(width: 1)
                VStack(spacing: 0) {
                    options
                    Rectangle().fill(Theme.line).frame(height: 1)
                    if !query.isEmpty && found.isEmpty { Spacer(); Text(T("Ничего не найдено")).foregroundColor(.secondary); Spacer() } else {
                        ScrollView { LazyVGrid(columns: Array(repeating: GridItem(.fixed(54), spacing: 3), count: 7), alignment: .leading, spacing: 4) { grid }.padding(10) }.id(now + query)
                    }
                }
            }
            Rectangle().fill(Theme.line).frame(height: 1)
            Text(T("Щёлкните или перетащите в текст. Встанет картинкой: Word покажет её так же.")).font(.system(size: 11)).foregroundColor(.secondary).padding(8)
        }.frame(width: 620, height: 560)
    }
}
