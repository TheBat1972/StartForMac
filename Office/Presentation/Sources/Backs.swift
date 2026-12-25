// Фон слайда: сплошной цвет, градиент или рисунок
import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct GradSpec: Equatable {
    var a: ColorSpec, b: ColorSpec, angle = 90, round = false
    var node: XNode {
        let stops = "<a:gsLst><a:gs pos=\"0\"/><a:gs pos=\"100000\"/></a:gsLst>"
        let way = round ? "<a:path path=\"circle\"><a:fillToRect l=\"50000\" t=\"50000\" r=\"50000\" b=\"50000\"/></a:path>" : "<a:lin ang=\"\(angle * 60000)\" scaled=\"0\"/>"
        let n = XNode.make("<a:gradFill rotWithShape=\"1\">\(stops)\(way)</a:gradFill>")
        let g = n.first("gsLst")?.all("gs") ?? []
        if g.count == 2 { g[0].kids = [a.node]; g[1].kids = [b.node] }
        return n
    }
    private static func t(_ n: String, _ m: Int = 100, _ o: Int = 0) -> ColorSpec { .theme(n, mod: m, off: o) }
    static let ready: [GradSpec] = [
        GradSpec(a: t("bg1"), b: t("accent1", 20, 80)), GradSpec(a: t("bg1"), b: t("bg1", 85)), GradSpec(a: t("accent1", 20, 80), b: t("accent2", 20, 80), angle: 45), GradSpec(a: t("bg1"), b: t("accent1", 40, 60), round: true),
        GradSpec(a: t("accent1"), b: t("accent1", 50)), GradSpec(a: t("accent1"), b: t("accent2"), angle: 45), GradSpec(a: t("accent4"), b: t("accent2"), angle: 45), GradSpec(a: t("accent5"), b: t("accent1", 50), angle: 135),
        GradSpec(a: t("tx2"), b: t("tx1")), GradSpec(a: t("tx1", 75, 25), b: t("tx1"), round: true), GradSpec(a: t("accent6"), b: t("accent3", 50)), GradSpec(a: t("accent3"), b: t("accent5"), angle: 45)
    ]
}

extension Editor {
    /// Слайды, к которым относится фон
    private func backs(_ all: Bool) -> [String] { all ? slides : chosen.map { slides[$0] } }
    private func setBack(_ s: String, _ fill: XNode?) {
        guard let cs = deck.edit(s).first("cSld") else { return }
        cs.remove("bg")
        if let f = fill { cs.insert(XNode("p:bg", [], [XNode("p:bgPr", [], [f, XNode("a:effectLst")])]), before: ["spTree"]) }
        deck.pruneImages(s)
    }
    /// Новый цвет или градиент берёт прозрачность, которая уже выставлена
    func setBackground(_ c: ColorSpec?, all: Bool) {
        commit()
        let a = backAlpha
        edit("Фон слайда") { for s in backs(all) { setBack(s, c.map { Editor.faded(Snip.solid($0), a) }) } }
    }
    func setBackground(_ g: GradSpec, all: Bool) {
        commit()
        let a = backAlpha
        edit("Фон слайда") { for s in backs(all) { setBack(s, Editor.faded(g.node, a)) } }
    }
    /// Рисунок закрывает слайд целиком: лишнее обрезается поровну с двух сторон
    func setBackground(_ data: Data, _ ext0: String, alpha: Double, all: Bool) {
        commit()
        guard let ready = Editor.prepare(data, ext0), let rep = NSBitmapImageRep(data: ready.0), rep.pixelsWide > 0, rep.pixelsHigh > 0 else { NSSound.beep(); return }
        let z = deck.size, k = (Double(z.width) / Double(z.height)) / (Double(rep.pixelsWide) / Double(rep.pixelsHigh))
        let x = k < 1 ? Int((1 - k) / 2 * 100000) : 0, y = k > 1 ? Int((1 - 1 / k) / 2 * 100000) : 0
        edit("Фон слайда") {
            let m = deck.addImage(ready.0, ext: ready.1)
            for s in backs(all) {
                let rid = deck.addRel(s, kind: "image", target: m), dim = alpha < 0.995 ? "<a:alphaModFix amt=\"\(Int(alpha * 100000))\"/>" : ""
                setBack(s, XNode.make("<a:blipFill dpi=\"0\" rotWithShape=\"1\"><a:blip r:embed=\"\(rid)\">\(dim)</a:blip><a:srcRect l=\"\(x)\" t=\"\(y)\" r=\"\(x)\" b=\"\(y)\"/><a:stretch><a:fillRect/></a:stretch></a:blipFill>"))
            }
        }
    }
    /// Непрозрачность заливки: у рисунка — отметка в blip, у цвета и градиента — в самих цветах
    private static func colors(_ f: XNode) -> [XNode] {
        (f.local == "gradFill" ? f.first("gsLst")?.all("gs") ?? [] : [f]).compactMap { $0.elements.first { $0.local.hasSuffix("Clr") } }
    }
    private static func faded(_ f: XNode, _ a: Double) -> XNode {
        if let b = f.first("blip") {
            b.remove("alphaModFix")
            if a < 0.995 { b.kids.insert(XNode("a:alphaModFix", [(k: "amt", v: String(Int(a * 100000)))]), at: 0) }
        } else {
            for c in colors(f) {
                c.kids.removeAll { ["alpha", "alphaMod", "alphaOff"].contains($0.local) }
                if a < 0.995 { c.kids.append(XNode("a:alpha", [(k: "val", v: String(Int(a * 100000)))])) }
            }
        }
        return f
    }
    /// Какой фон у слайда на самом деле: свой, из макета, из образца или из темы
    private func backFill(_ s: String) -> XNode {
        let c = Ctx(deck, s)
        for (t, p) in [(c.slide, s as String?), (c.layout, c.layoutPart), (c.master, c.masterPart)] as [(XNode?, String?)] {
            guard let bg = t?.at("cSld/bg"), let p = p else { continue }
            if let f = bg.first("bgPr")?.elements.first(where: { ["solidFill", "gradFill", "blipFill"].contains($0.local) }) { return p == s ? f.copy() : moved(f, from: p, to: s) }
            if let r = bg.first("bgRef"), r.int("idx") == 1001, let k = r.elements.first { return XNode("a:solidFill", [], [k.copy()]) }
            break
        }
        func solid(_ x: RGBA) -> XNode { Snip.solid(.rgb(x.hex)) }
        switch c.background() {
        case .solid(let x): return solid(x)
        case .picture(let f, let p): return moved(f, from: p, to: s)
        case .gradient(let l, let angle, let kind):
            let way = kind == .line ? XNode("a:lin", [(k: "ang", v: String(Int(angle * 60000))), (k: "scaled", v: "0")])
                : XNode("a:path", [(k: "path", v: kind == .shape ? "circle" : "rect")], [XNode("a:fillToRect", ["l", "t", "r", "b"].map { (k: $0, v: "50000") })])
            let stops = l.map { x in XNode("a:gs", [(k: "pos", v: String(Int(x.pos * 100000)))], [ColorSpec.rgb(x.color.hex).node]) }
            return XNode("a:gradFill", [(k: "rotWithShape", v: "1")], [XNode("a:gsLst", [], stops), way])
        case .empty: return Snip.solid(.theme("bg1", mod: 100, off: 0))
        }
    }
    /// Рисунок фона из макета получает ссылку в самом слайде
    private func moved(_ f: XNode, from p: String, to s: String) -> XNode {
        let n = f.copy()
        guard let b = n.first("blip"), let r = deck.rel(p, id: b.rAttr("embed")), !r.external else { return n }
        let id = deck.addRel(s, kind: "image", target: r.target)
        b.attrs.removeAll { $0.k.hasSuffix(":embed") || $0.k.hasSuffix(":link") }
        b["r:embed"] = id
        b.remove("extLst")
        return n
    }
    func setBackAlpha(_ a: Double, all: Bool) {
        edit("Фон слайда") { for s in backs(all) { setBack(s, Editor.faded(backFill(s), a)) } }
    }
    /// Непрозрачность фона текущего слайда
    var backAlpha: Double {
        guard let f = part.flatMap({ deck.tree($0)?.at("cSld/bg/bgPr") })?.elements.first(where: { Ctx.fillNames.contains($0.local) }) else { return 1 }
        if let b = f.first("blip") { return (b.first("alphaModFix")?.dbl("amt") ?? 100000) / 100000 }
        return (Editor.colors(f).compactMap { $0.first("alpha")?.dbl("val") }.first ?? 100000) / 100000
    }
}

struct BackgroundPanel: View {
    @ObservedObject var e: Editor
    @State private var all = false
    @State private var mode = min(2, max(0, Int(Habit.number("back.mode", 0))))
    @State private var a = Color(nsColor: Tint.blueNS)
    @State private var b = Color.white
    @State private var angle = 90
    @State private var drag = UUID().uuidString
    init(e: Editor) { self.e = e }

    private func tab(_ i: Int, _ icon: String, _ t: String, _ c: Color) -> some View {
        let on = mode == i
        return Button { mode = i; Habit.set("back.mode", Double(i)) } label: {
            HStack(spacing: 5) { Sym(icon).foregroundColor(on ? .white : c); Text(T(t)).font(.system(size: 11.5, weight: .medium)).foregroundColor(on ? .white : .primary) }
                .frame(maxWidth: .infinity).frame(height: 27).background(RoundedRectangle(cornerRadius: 7).fill(on ? c : c.opacity(0.13))).contentShape(Rectangle())
        }.buttonStyle(.plain)
    }
    private func spec(_ c: Color) -> ColorSpec {
        guard let q = NSColor(c).usingColorSpace(.sRGB) else { return .rgb("FFFFFF") }
        return .rgb(RGBA(r: Double(q.redComponent), g: Double(q.greenComponent), b: Double(q.blueComponent)).hex)
    }
    private func shown(_ s: ColorSpec, _ c: Ctx) -> Color { Color(nsColor: (c.color(in: XNode("x", [], [s.node])) ?? .white).ns) }
    @ViewBuilder private func sample(_ g: GradSpec, _ c: Ctx) -> some View {
        let l = [shown(g.a, c), shown(g.b, c)]
        if g.round { RadialGradient(colors: l, center: .center, startRadius: 0, endRadius: 34) }
        else { LinearGradient(colors: l, startPoint: g.angle == 90 ? .top : (g.angle == 135 ? .topTrailing : .topLeading), endPoint: g.angle == 90 ? .bottom : (g.angle == 135 ? .bottomLeading : .bottomTrailing)) }
    }
    private func choose() {
        let o = NSOpenPanel()
        o.allowedContentTypes = [.image]
        if o.runModal() == .OK, let u = o.url, let d = try? Data(contentsOf: u) { e.setBackground(d, u.pathExtension, alpha: 1, all: all) }
    }
    @ViewBuilder private var grad: some View {
        if let p = e.part {
            let c = Ctx(e.deck, p)
            LazyVGrid(columns: Array(repeating: GridItem(.fixed(54), spacing: 7), count: 4), spacing: 7) {
                ForEach(0..<GradSpec.ready.count, id: \.self) { i in
                    Button { e.setBackground(GradSpec.ready[i], all: all) } label: { sample(GradSpec.ready[i], c).frame(width: 54, height: 34).clipShape(RoundedRectangle(cornerRadius: 5)).overlay(RoundedRectangle(cornerRadius: 5).stroke(Theme.line)) }.buttonStyle(.plain)
                }
            }
            Divider()
            HStack(spacing: 8) {
                ColorPicker("", selection: $a, supportsOpacity: false).labelsHidden()
                ColorPicker("", selection: $b, supportsOpacity: false).labelsHidden()
                Picker("", selection: $angle) { Text(T("Сверху вниз")).tag(90); Text(T("Слева направо")).tag(0); Text(T("По диагонали")).tag(45); Text(T("Из середины")).tag(-1) }.labelsHidden()
                Button(T("Применить")) { e.setBackground(GradSpec(a: spec(a), b: spec(b), angle: max(0, angle), round: angle < 0), all: all) }
            }.controlSize(.small)
        }
    }
    @ViewBuilder private var picture: some View {
        Button { choose() } label: { Label(T("Выбрать рисунок…"), systemImage: "photo").frame(maxWidth: .infinity) }.controlSize(.large)
        Text(T("Рисунок закроет слайд целиком, лишнее обрежется по краям")).font(.system(size: 11)).foregroundColor(.secondary)
    }
    /// Прозрачность есть у любого фона. Под ним белый лист, поэтому фон бледнеет
    private var clear: some View {
        let now = 1 - e.backAlpha
        return VStack(alignment: .leading, spacing: 4) {
            Divider()
            HStack(spacing: 8) {
                Sym("circle.lefthalf.filled").foregroundColor(Tint.teal)
                Text(T("Прозрачность")).font(.system(size: 11.5)).fixedSize()
                Slider(value: Binding(get: { now }, set: { e.merging = drag; e.setBackAlpha(1 - $0, all: all); e.merging = nil }), in: 0...1, onEditingChanged: { if !$0 { drag = UUID().uuidString } })
                Text("\(Int((now * 100).rounded()))%").font(.system(size: 11)).monospacedDigit().frame(width: 36, alignment: .trailing)
            }
            Text(T("Бледный фон не мешает читать текст")).font(.system(size: 11)).foregroundColor(.secondary)
        }.padding([.horizontal, .bottom], 12)
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) { tab(0, "paintpalette.fill", "Цвет", Tint.pink); tab(1, "square.lefthalf.filled", "Градиент", Tint.violet); tab(2, "photo", "Рисунок", Tint.orange) }.padding([.top, .horizontal], 12)
            Toggle(T("Для всех слайдов"), isOn: $all).font(.system(size: 12)).padding(.horizontal, 12)
            if mode == 0 { Palette(e: e, none: T("Как в теме")) { e.setBackground($0, all: all) } } else {
                VStack(alignment: .leading, spacing: 9) {
                    if mode == 1 { grad } else { picture }
                    HStack { Button(T("Как в теме")) { e.setBackground(Optional<ColorSpec>.none, all: all) }.controlSize(.small); Spacer() }
                }.padding(.horizontal, 12)
            }
            clear
        }.frame(width: 290)
    }
}
