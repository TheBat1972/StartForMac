// Тень объекта: чтение из файла, запись и панель настройки.
import AppKit
import SwiftUI

struct ShadowSpec: Equatable {
    var on = false
    var opacity = 40.0      // %
    var blur = 6.0          // пункты
    var distance = 3.0      // пункты
    var angle = 45.0        // градусы по часовой стрелке, 0 — вправо, 90 — вниз

    static let presets: [(name: String, spec: ShadowSpec)] = [
        ("Мягкая", ShadowSpec(on: true, opacity: 35, blur: 18, distance: 6, angle: 90)),
        ("Справа снизу", ShadowSpec(on: true, opacity: 40, blur: 6, distance: 4, angle: 45)),
        ("Слева снизу", ShadowSpec(on: true, opacity: 40, blur: 6, distance: 4, angle: 135)),
        ("Вокруг", ShadowSpec(on: true, opacity: 50, blur: 14, distance: 0, angle: 0)),
        ("Резкая", ShadowSpec(on: true, opacity: 60, blur: 0, distance: 6, angle: 45)),
    ]
    /// Для букв тень мельче и ближе
    static let letters: [(name: String, spec: ShadowSpec)] = [
        ("Справа снизу", ShadowSpec(on: true, opacity: 43, blur: 3, distance: 3, angle: 45)),
        ("Слева снизу", ShadowSpec(on: true, opacity: 43, blur: 3, distance: 3, angle: 135)),
        ("Мягкая", ShadowSpec(on: true, opacity: 50, blur: 8, distance: 4, angle: 90)),
        ("Вокруг", ShadowSpec(on: true, opacity: 65, blur: 8, distance: 0, angle: 0)),
        ("Резкая", ShadowSpec(on: true, opacity: 50, blur: 0, distance: 2, angle: 45)),
    ]

    /// Из a:outerShdw
    static func read(_ s: XNode) -> ShadowSpec {
        var r = ShadowSpec(on: true)
        r.blur = (s.dbl("blurRad") ?? 0) / 12700
        r.distance = (s.dbl("dist") ?? 0) / 12700
        r.angle = (s.dbl("dir") ?? 0) / 60000
        r.opacity = (s.elements.first(where: { $0.local.hasSuffix("Clr") })?.first("alpha")?.dbl("val") ?? 100000) / 1000
        return r
    }

    /// В a:effectLst; свечение и отражение, если были, остаются. color == nil — цвет прежний
    func write(_ list: XNode, color: ColorSpec?, letters: Bool) {
        guard on else { list.remove("outerShdw"); return }
        let isNew = list.first("outerShdw") == nil
        let x = list.ensure("a:outerShdw", before: ["prstShdw", "reflection", "softEdge"])
        if isNew { x["algn"] = letters ? "tl" : "ctr"; if !letters { x["rotWithShape"] = "0" } }
        x["blurRad"] = String(emu(blur)); x["dist"] = String(emu(distance))
        var a = angle.truncatingRemainder(dividingBy: 360); if a < 0 { a += 360 }
        x["dir"] = String(Int((a * 60000).rounded()))
        if let c = color { x.kids = [c.node] }
        if !x.elements.contains(where: { $0.local.hasSuffix("Clr") }) { x.kids = [XNode("a:prstClr", [(k: "val", v: "black")])] }
        if let c = x.elements.first(where: { $0.local.hasSuffix("Clr") }) {
            c.remove("alpha")
            if opacity < 100 { c.kids.append(XNode("a:alpha", [(k: "val", v: String(Int((opacity * 1000).rounded())))])) }
        }
    }
}

extension Editor {
    private var shadowNode: XNode? {
        guard let k = spTree?.kids else { return nil }
        return selection.sorted().filter { $0 < k.count }.flatMap { leaves(k[$0]) }.compactMap { $0.at("spPr/effectLst/outerShdw") }.first
    }

    var shadow: ShadowSpec {
        guard let s = shadowNode else { return ShadowSpec() }
        return ShadowSpec.read(s)
    }

    /// color == nil — цвет тени остаётся прежним
    func setShadow(_ s: ShadowSpec, color: ColorSpec? = nil) {
        withSelected("Тень") { ns in
            for n in ns.flatMap({ leaves($0) }) where ["sp", "pic", "cxnSp"].contains(n.local) {
                let pr = n.ensure("p:spPr", before: ["style", "txBody", "extLst"])
                pr.remove("effectDag")
                s.write(pr.ensure("a:effectLst", before: ["scene3d", "sp3d", "extLst"]), color: color, letters: false)
            }
        }
    }
}

/// Одна панель и для тени фигуры, и для тени букв
struct ShadowPanel: View {
    @ObservedObject var e: Editor
    var letters = false
    @State private var s = ShadowSpec()
    @State private var drag = UUID().uuidString
    @State private var last = Date.distantPast

    private func apply(force: Bool) {
        // Во время движения слайд обновляется не чаще 12 раз в секунду, последнее значение ставится всегда
        guard force || Date().timeIntervalSince(last) > 0.08 else { return }
        last = Date()
        e.merging = drag
        put(nil)
        e.merging = nil
    }
    private func put(_ c: ColorSpec?) {
        guard letters else { e.setShadow(s, color: c); return }
        if let k = e.canvas, k.isEditing { k.selectWordIfNeeded() }      // курсор просто стоит в слове — тень получает это слово
        e.run(.shadow(s, c))
    }
    private var presets: [(name: String, spec: ShadowSpec)] { letters ? ShadowSpec.letters : ShadowSpec.presets }
    private var reach: Double { letters ? 40 : 100 }

    @ViewBuilder private func sample(_ p: ShadowSpec) -> some View {
        let dark = Color.black.opacity(p.opacity / 100 + 0.15), a = p.angle * .pi / 180
        if letters {
            RoundedRectangle(cornerRadius: 3).fill(Color.white).frame(width: 34, height: 28)
                .overlay(Text("Аа").font(.system(size: 17, weight: .bold)).foregroundColor(Color(red: 0.16, green: 0.42, blue: 0.86))
                    .shadow(color: dark, radius: CGFloat(p.blur / 4), x: CGFloat(cos(a) * p.distance / 1.6), y: CGFloat(sin(a) * p.distance / 1.6)))
        } else {
            RoundedRectangle(cornerRadius: 3).fill(Color.white).frame(width: 30, height: 20)
                .shadow(color: dark, radius: CGFloat(p.blur / 4), x: CGFloat(cos(a) * p.distance / 1.6), y: CGFloat(sin(a) * p.distance / 1.6))
        }
    }

    private func row(_ title: String, _ v: WritableKeyPath<ShadowSpec, Double>, _ range: ClosedRange<Double>, _ unit: String) -> some View {
        HStack(spacing: 8) {
            Text(T(title)).font(.system(size: 11.5)).frame(width: 92, alignment: .leading)
            Slider(value: Binding(get: { min(max(s[keyPath: v], range.lowerBound), range.upperBound) }, set: { s[keyPath: v] = $0.rounded(); s.on = true; apply(force: false) }), in: range) { editing in
                if editing { drag = UUID().uuidString } else { apply(force: true) }
            }.controlSize(.small)
            NumberField(value: s[keyPath: v], digits: 0) { x in
                drag = UUID().uuidString
                s[keyPath: v] = min(max(x, range.lowerBound), range.upperBound); s.on = true
                apply(force: true)
            }.frame(width: 44, height: 20)
            Text(T(unit)).font(.system(size: 11)).foregroundColor(.secondary).frame(width: 18, alignment: .leading)
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Toggle(T(letters ? "Тень букв" : "Тень"), isOn: Binding(get: { s.on }, set: { s.on = $0; drag = UUID().uuidString; apply(force: true) })).font(.system(size: 12, weight: .semibold))
                Spacer()
                Text(T("Цвет")).font(.system(size: 11.5))
                ColorButton(e: e, icon: "drop.fill", help: T("Цвет тени"), last: .rgb("000000")) { c in
                    guard let c = c else { return }
                    s.on = true
                    put(c)
                }
            }
            HStack(spacing: 6) {
                ForEach(0..<presets.count, id: \.self) { i in
                    Button { s = presets[i].spec; drag = UUID().uuidString; apply(force: true) } label: {
                        VStack(spacing: 7) {
                            sample(presets[i].spec)
                            Text(T(presets[i].name)).font(.system(size: 9.5)).lineLimit(2).multilineTextAlignment(.center).frame(width: 58, height: 25, alignment: .top)
                        }.padding(.top, 8)
                    }.buttonStyle(RibbonButton())
                }
            }
            row("Прозрачность", \.clear, 0...100, "%")
            row("Размытие", \.blur, 0...reach, "пт")
            row("Расстояние", \.distance, 0...reach, "пт")
            row("Угол", \.angle, 0...359, "°")
        }
        .padding(14).frame(width: 350)
        .onAppear {
            s = letters ? e.textState.shadow : e.shadow
            if letters, !s.on { s = ShadowSpec.letters[0].spec; s.on = false }
        }
    }
}

extension ShadowSpec {
    /// Прозрачность, как её показывает PowerPoint: 0 — плотная тень, 100 — не видна
    var clear: Double {
        get { 100 - opacity }
        set { opacity = 100 - newValue }
    }
}
