// Вкладка «Переходы»: образцы живые, под мышью переход проигрывается.
import AppKit
import SwiftUI
import Metal

/// Два нарисованных слайда, на которых показываются образцы
enum TransitSample {
    static let w = 320, h = 180
    private static func page(_ second: Bool, back: Bool, front: Bool) -> CGImage? {
        guard let c = CGContext(data: nil, width: 640, height: 360, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        c.translateBy(x: 0, y: 360); c.scaleBy(x: 1, y: -1)
        if back {
            let colors = second ? [RGBA(r: 0.08, g: 0.46, b: 0.72).cg, RGBA(r: 0.20, g: 0.80, b: 0.68).cg] : [RGBA(r: 1, g: 0.62, b: 0.25).cg, RGBA(r: 0.88, g: 0.24, b: 0.42).cg]
            if let g = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB)!, colors: colors as CFArray, locations: nil) { c.drawLinearGradient(g, start: .zero, end: CGPoint(x: 640, y: 360), options: []) }
        }
        if front {
            c.setFillColor(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 0.95))
            func bar(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat) { c.addPath(CGPath(roundedRect: CGRect(x: x, y: y, width: w, height: h), cornerWidth: h / 2, cornerHeight: h / 2, transform: nil)); c.fillPath() }
            bar(48, 44, second ? 250 : 320, 34)
            for i in 0..<3 { bar(48, 130 + CGFloat(i) * 56, 200 - CGFloat(i) * 34, 20) }
            if second { c.addPath(CGPath(roundedRect: CGRect(x: 360, y: 130, width: 220, height: 170), cornerWidth: 26, cornerHeight: 26, transform: nil)) } else { c.addEllipse(in: CGRect(x: 380, y: 122, width: 190, height: 190)) }
            c.fillPath()
        }
        return c.makeImage()
    }
    static let tex: [MTLTexture] = {
        guard let g = TransitGPU.shared else { return [] }
        return [page(false, back: true, front: true), page(true, back: true, front: true)].compactMap { $0.flatMap { g.texture($0) } }
    }()
    static let live: [MTLTexture] = {
        guard let g = TransitGPU.shared else { return [] }
        return [page(false, back: false, front: true), page(true, back: false, front: true), page(false, back: true, front: false), page(true, back: true, front: false)].compactMap { $0.flatMap { g.texture($0) } }
    }()
    private static var still: [String: CGImage] = [:]

    /// t — nil: неподвижный образец
    static func image(_ k: TransitKind, _ o: TransitOpt, _ t: Double?) -> CGImage? {
        guard k.gpu >= 0, let g = TransitGPU.shared else { return nil }
        let key = k.id + "." + o.id
        if t == nil, let i = still[key] { return i }
        let l = k.live ? live : (tex.count == 2 ? tex + tex : [])
        guard l.count == 4 else { return nil }
        let i = g.image(l, k, o, t ?? (k.gpu == 16 ? 0.27 : 0.42), w, h)
        if t == nil { still[key] = i }
        return i
    }
}

struct TransitTile: View {
    let kind: TransitKind?
    var opt = ""
    var width: CGFloat = 80
    var on = false
    let action: () -> Void
    @State private var since: Date?
    var body: some View {
        Button(action: action) {
            VStack(spacing: 3) {
                picture.frame(width: width, height: width * 9 / 16).clipShape(RoundedRectangle(cornerRadius: 5))
                    .overlay(RoundedRectangle(cornerRadius: 5).stroke(on ? Theme.accent : Theme.line, lineWidth: on ? 2.5 : 1))
                Text(T(kind?.title ?? "Нет")).font(.system(size: 10, weight: on ? .semibold : .regular)).lineLimit(1).minimumScaleFactor(0.75).foregroundColor(on ? Theme.accent : .primary)
            }.padding(3).frame(width: width + 6)
        }.buttonStyle(RibbonButton(on: on, tint: Tint.violet)).help(T(kind?.title ?? "Нет")).onHover { since = $0 ? Date() : nil }
    }
    @ViewBuilder private var picture: some View {
        if let k = kind, k.gpu >= 0 {
            if let s = since {
                TimelineView(.animation(minimumInterval: 1.0 / 40)) { x in
                    let pause = 0.5, all = k.dur + pause, t = x.date.timeIntervalSince(s).truncatingRemainder(dividingBy: all)
                    shot(TransitSample.image(k, k.opt(opt), min(1, max(0, t / k.dur))))
                }
            } else { shot(TransitSample.image(k, k.opt(opt), nil)) }
        } else if let k = kind { own(k) }
        else { ZStack { Theme.card; Rectangle().stroke(Theme.line); Path { $0.move(to: CGPoint(x: width * 0.3, y: width * 0.4)); $0.addLine(to: CGPoint(x: width * 0.7, y: width * 0.16)) }.stroke(Color.secondary, lineWidth: 1.5) } }
    }
    @ViewBuilder private func shot(_ i: CGImage?) -> some View { if let i = i { Image(decorative: i, scale: 2).resizable().interpolation(.high) } else { Tint.violet.opacity(0.2) } }

    /// Трансформация и случайный: фигура едет и меняется; кубик
    @ViewBuilder private func own(_ k: TransitKind) -> some View {
        let h = width * 9 / 16
        ZStack {
            LinearGradient(colors: [Color(red: 0.45, green: 0.32, blue: 0.85), Color(red: 0.86, green: 0.34, blue: 0.62)], startPoint: .topLeading, endPoint: .bottomTrailing)
            if k.gpu == -1 {
                TimelineView(.animation(minimumInterval: 1.0 / 40, paused: since == nil)) { x in
                    let t = since.map { min(1, x.date.timeIntervalSince($0).truncatingRemainder(dividingBy: 1.8) / 1.2) } ?? 0.75, e = CGFloat(TransitGPU.ease(t))
                    ForEach(0..<(since == nil ? 4 : 1), id: \.self) { i in
                        let p = since == nil ? CGFloat(3 - i) / 3 : e, s = h * (0.24 + 0.22 * p), cx = width * (0.18 + 0.60 * p), cy = h * (0.66 - 0.18 * p), fade = since == nil ? 0.95 - Double(i) * 0.24 : 0.95
                        RoundedRectangle(cornerRadius: s * (0.5 - 0.32 * p)).fill(Color.white.opacity(fade)).frame(width: s, height: s).rotationEffect(.degrees(Double(p) * 90))
                            .position(x: cx, y: cy)
                    }
                }
            } else { Sym("die.face.5.fill").font(.system(size: h * 0.5)).foregroundColor(.white) }
        }
    }
}

struct TransitGallery: View {
    let now: Transit
    let pick: (String) -> Void
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                if let p = TransitGPU.problem { Text(T("Видеокарта не смогла подготовить переходы") + ": " + p).font(.system(size: 11)).foregroundColor(Tint.red).textSelection(.enabled) }
                TransitTile(kind: nil, width: 104, on: now.id == "none") { dismiss(); pick("none") }
                ForEach(0..<TransitKind.groups.count, id: \.self) { g in
                    Text(T(TransitKind.groups[g])).font(.system(size: 12.5, weight: .semibold)).foregroundColor([Tint.blue, Tint.pink, Tint.green][g])
                    LazyVGrid(columns: Array(repeating: GridItem(.fixed(110), spacing: 6), count: 6), alignment: .leading, spacing: 6) {
                        ForEach(TransitKind.all.filter { $0.group == g }) { k in TransitTile(kind: k, width: 104, on: now.id == k.id) { dismiss(); pick(k.id) } }
                    }
                }
            }.padding(16)
        }.frame(width: 728, height: 560)
    }
}

struct TransitTab: View {
    @ObservedObject var e: Editor
    @State private var open = false
    @State private var variants = false
    private static let first = ["morph", "fade", "push", "wipe", "cube", "book", "doors", "ripple"]
    init(e: Editor) { self.e = e }

    /// Новый переход: время смены слайда остаётся, как было
    private func pick(_ id: String) {
        var t = e.transit
        t.id = id
        if let k = TransitKind.of(id) { t.dur = k.dur; t.opt = k.opts[0].id }
        e.setTransit(t)
        DispatchQueue.main.async { e.previewTransit() }
    }
    private func change(_ show: Bool = false, _ f: (inout Transit) -> Void) {
        var t = e.transit
        f(&t)
        e.setTransit(t)
        if show { DispatchQueue.main.async { e.previewTransit() } }
    }
    private func shown(_ id: String) -> [TransitKind] {
        var l = TransitTab.first
        if TransitKind.of(id) != nil, !l.contains(id) { l[l.count - 1] = id }
        return l.compactMap { TransitKind.of($0) }
    }

    var body: some View {
        let t = e.transit, kind = TransitKind.of(t.id)
        Group2(title: T("Просмотр")) {
            Big(icon: "play.circle.fill", title: T("Посмотреть"), tint: Tint.green) { e.previewTransit() }.disabled(t.id == "none")
        }
        Group2(title: T("Переход к этому слайду")) {
            TransitTile(kind: nil, on: t.id == "none") { pick("none") }
            ForEach(shown(t.id)) { k in TransitTile(kind: k, opt: t.id == k.id ? t.opt : "", on: t.id == k.id) { pick(k.id) } }
            Big(icon: "square.grid.3x3.fill", title: T("Все переходы"), tint: Tint.violet) { open = true }
                .popover(isPresented: $open, arrowEdge: .bottom) { TransitGallery(now: t) { pick($0) } }
            if t.id == "other" { Text(T("Переход из PowerPoint,\nсохраняется как есть")).font(.system(size: 11)).foregroundColor(.secondary) }
        }
        Group2(title: T("Вариант")) {
            let o = kind?.opt(t.opt)
            Big(icon: o.map { $0.icon.isEmpty ? "slider.horizontal.3" : $0.icon } ?? "slider.horizontal.3", title: o.map { $0.title.isEmpty ? T("Один вариант") : T($0.title) } ?? T("Направление"), tint: Tint.orange) { variants = true }
                .disabled((kind?.opts.count ?? 0) < 2)
                .popover(isPresented: $variants, arrowEdge: .bottom) {
                    VStack(alignment: .leading, spacing: 1) {
                        ForEach(kind?.opts ?? [], id: \.id) { x in
                            DropRow(title: T(x.title), tint: x.id == t.opt ? Theme.accent : Tint.orange, action: { change(true) { $0.opt = x.id } }) { Sym(x.icon).font(.system(size: 14)).frame(width: 22, height: 20) }
                        }
                    }.padding(8)
                }
        }
        Group2(title: T("Время")) {
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Sym("timer").foregroundColor(Tint.violet)
                    Text(T("Длительность")).font(.system(size: 11.5))
                    NumberField(value: t.dur, digits: 2) { x in change(true) { $0.dur = min(max(x, 0.1), 20) } }.frame(width: 50, height: 20)
                    Text(T("с")).font(.system(size: 11.5)).foregroundColor(.secondary)
                }.disabled(t.id == "none")
                Toggle(T("Дальше по щелчку"), isOn: Binding(get: { t.click }, set: { v in change { $0.click = v } })).toggleStyle(.checkbox).font(.system(size: 11.5))
                HStack(spacing: 6) {
                    Toggle(T("Дальше само, через"), isOn: Binding(get: { t.after != nil }, set: { v in change { $0.after = v ? 5 : nil } })).toggleStyle(.checkbox).font(.system(size: 11.5))
                    NumberField(value: t.after ?? 5, digits: 1) { x in change { $0.after = min(max(x, 0), 3600) } }.frame(width: 46, height: 20).disabled(t.after == nil)
                    Text(T("с")).font(.system(size: 11.5)).foregroundColor(.secondary)
                }
            }.fixedSize()
        }
        Group2(title: T("Вся презентация")) { Big(icon: "square.stack.3d.up", title: T("Применить ко всем"), tint: Tint.blue) { e.setTransit(t, all: true) }.disabled(t.id == "other") }
    }
}
