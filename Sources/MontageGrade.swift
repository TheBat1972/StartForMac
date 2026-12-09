import SwiftUI
import AppKit
import UniformTypeIdentifiers
import CryptoKit

// Цветокоррекция «Видео монтажа»: цветовые колёса, кривые, осциллограф и вектороскоп

// MARK: - Колесо

/// Колесо одной части изображения (тени, средние или света): точка в круге — оттенок и сила, ползунок — яркость этой части
struct MWheelView: View {
    let title: String
    @Binding var w: MWheel

    private static let hues: [Color] = (0...12).map { Color(hue: 1 - Double($0) / 12, saturation: 1, brightness: 1) }

    var body: some View {
        VStack(spacing: 4) {
            Text(title).font(.caption).foregroundColor(.secondary)
            GeometryReader { g in
                let d = min(g.size.width, g.size.height)
                ZStack {
                    Circle().fill(AngularGradient(gradient: Gradient(colors: Self.hues), center: .center))
                    Circle().fill(RadialGradient(colors: [Color(white: 0.5), Color(white: 0.5).opacity(0)], center: .center, startRadius: 0, endRadius: d / 2))
                    Circle().stroke(Color.primary.opacity(0.3), lineWidth: 1)
                    Circle().fill(Color.white).frame(width: 11, height: 11)
                        .overlay(Circle().stroke(Color.black.opacity(0.7), lineWidth: 1.2))
                        .position(x: d / 2 + CGFloat(w.x) * d / 2, y: d / 2 - CGFloat(w.y) * d / 2)
                }
                .frame(width: d, height: d)
                .contentShape(Circle())
                .gesture(DragGesture(minimumDistance: 0).onChanged { v in
                    var x = Double((v.location.x - d / 2) / (d / 2)), y = Double(-(v.location.y - d / 2) / (d / 2))
                    let r = (x * x + y * y).squareRoot()
                    if r > 1 { x /= r; y /= r }
                    w.x = x; w.y = y
                })
                .simultaneousGesture(TapGesture(count: 2).onEnded { w.x = 0; w.y = 0 })
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .aspectRatio(1, contentMode: .fit)
            Slider(value: $w.l, in: -1...1).controlSize(.small)
                .help(T("Яркость этой части изображения. Двойной щелчок по колесу сбрасывает оттенок."))
        }
    }
}

// MARK: - Кривые

/// Естественный кубический сплайн (так же строит кривую ffmpeg): значение в точке x
enum MCurveMath {
    static func spline(_ pts: [MPt], _ x: Double) -> Double {
        let p = pts.sorted { $0.x < $1.x }
        let n = p.count
        guard n >= 2 else { return x }
        if x <= p[0].x { return p[0].y }
        if x >= p[n - 1].x { return p[n - 1].y }
        var h = [Double](repeating: 0, count: n - 1), d = h
        for i in 0..<n - 1 { h[i] = max(1e-6, p[i + 1].x - p[i].x); d[i] = (p[i + 1].y - p[i].y) / h[i] }
        var m = [Double](repeating: 0, count: n)            // вторые производные
        if n > 2 {
            var a = [Double](repeating: 0, count: n), b = a, c = a, r = a
            for i in 1..<n - 1 { a[i] = h[i - 1]; b[i] = 2 * (h[i - 1] + h[i]); c[i] = h[i]; r[i] = 6 * (d[i] - d[i - 1]) }
            for i in 2..<n - 1 { let f = a[i] / b[i - 1]; b[i] -= f * c[i - 1]; r[i] -= f * r[i - 1] }
            m[n - 2] = r[n - 2] / b[n - 2]
            if n > 3 { for i in stride(from: n - 3, through: 1, by: -1) { m[i] = (r[i] - c[i] * m[i + 1]) / b[i] } }
        }
        var k = 0
        while k < n - 2 && x > p[k + 1].x { k += 1 }
        let t0 = p[k + 1].x - x, t1 = x - p[k].x, hk = h[k]
        let y = m[k] * t0 * t0 * t0 / (6 * hk) + m[k + 1] * t1 * t1 * t1 / (6 * hk)
            + (p[k].y / hk - m[k] * hk / 6) * t0 + (p[k + 1].y / hk - m[k + 1] * hk / 6) * t1
        return min(1, max(0, y))
    }
}

/// Редактор кривой: щелчок по линии добавляет точку, перетаскивание двигает, щелчок с ⌥ удаляет
struct MCurveEditor: View {
    @Binding var pts: [MPt]
    let tint: Color
    @State private var drag: Int?

    private static let ident = [MPt(x: 0, y: 0), MPt(x: 1, y: 1)]

    var body: some View {
        GeometryReader { g in
            let d = min(g.size.width, g.size.height)
            let cur = pts.isEmpty ? Self.ident : pts
            Canvas { ctx, size in
                var grid = Path()
                for i in 1..<4 {
                    let v = CGFloat(i) / 4 * d
                    grid.move(to: CGPoint(x: v, y: 0)); grid.addLine(to: CGPoint(x: v, y: d))
                    grid.move(to: CGPoint(x: 0, y: v)); grid.addLine(to: CGPoint(x: d, y: v))
                }
                ctx.stroke(grid, with: .color(.secondary.opacity(0.25)), lineWidth: 0.5)
                var diag = Path(); diag.move(to: CGPoint(x: 0, y: d)); diag.addLine(to: CGPoint(x: d, y: 0))
                ctx.stroke(diag, with: .color(.secondary.opacity(0.35)), style: StrokeStyle(lineWidth: 0.8, dash: [3, 3]))
                var line = Path()
                for i in 0...64 {
                    let x = Double(i) / 64
                    let pt = CGPoint(x: CGFloat(x) * d, y: (1 - CGFloat(MCurveMath.spline(cur, x))) * d)
                    if i == 0 { line.move(to: pt) } else { line.addLine(to: pt) }
                }
                ctx.stroke(line, with: .color(tint), lineWidth: 1.8)
                for p in cur {
                    let r = CGRect(x: CGFloat(p.x) * d - 4, y: (1 - CGFloat(p.y)) * d - 4, width: 8, height: 8)
                    ctx.fill(Path(ellipseIn: r), with: .color(.white))
                    ctx.stroke(Path(ellipseIn: r), with: .color(.black.opacity(0.7)), lineWidth: 1.2)
                }
            }
            .frame(width: d, height: d)
            .background(Color.black.opacity(0.18))
            .overlay(Rectangle().stroke(Color.primary.opacity(0.3), lineWidth: 1))
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0)
                .onChanged { v in
                    let x = Double(min(max(v.location.x, 0), d) / d), y = Double(1 - min(max(v.location.y, 0), d) / d)
                    if drag == nil {
                        var a = pts.isEmpty ? Self.ident : pts
                        func dist(_ k: Int) -> CGFloat {
                            hypot(CGFloat(a[k].x) * d - v.startLocation.x, (1 - CGFloat(a[k].y)) * d - v.startLocation.y)
                        }
                        let near = a.indices.min { dist($0) < dist($1) }
                        if let i = near, dist(i) < 10 {
                            if NSEvent.modifierFlags.contains(.option), i > 0, i < a.count - 1 {
                                a.remove(at: i); pts = a; drag = -1; return          // ⌥-щелчок: точка удалена
                            }
                            drag = i
                        } else {
                            let sx = Double(min(max(v.startLocation.x, 0), d) / d)
                            let k = (a.firstIndex { $0.x > sx } ?? a.count)
                            a.insert(MPt(x: sx, y: MCurveMath.spline(a, sx)), at: k)
                            pts = a; drag = k
                        }
                    }
                    guard let i = drag, i >= 0, i < pts.count else { return }
                    var a = pts
                    if i == 0 || i == a.count - 1 { a[i].y = y }                       // крайние точки двигаются только по вертикали
                    else { a[i].x = min(max(x, a[i - 1].x + 0.01), a[i + 1].x - 0.01); a[i].y = y }
                    pts = a
                }
                .onEnded { _ in drag = nil })
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .aspectRatio(1, contentMode: .fit)
        .frame(maxWidth: 190)
    }
}

// MARK: - Приборы

/// Осциллограф яркости и вектороскоп по кадру под маркером (уже с цветокоррекцией)
struct MScopesView: View {
    @ObservedObject var m: MontageModel
    @State private var wave: [Float] = []
    @State private var vec: [Float] = []
    @State private var busy = false
    @State private var dirty = false
    @State private var last = Date.distantPast

    private static let cols = 128, levels = 96, grid = 96

    private var token: MColorAdj? { m.gradeTarget?.color }

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            VStack(spacing: 3) {
                Text(T("Осциллограф")).font(.caption).foregroundColor(.secondary)
                waveCanvas.frame(maxWidth: .infinity).aspectRatio(1.0, contentMode: .fit)
            }
            VStack(spacing: 3) {
                Text(T("Вектороскоп")).font(.caption).foregroundColor(.secondary)
                vecCanvas.frame(maxWidth: .infinity).aspectRatio(1.0, contentMode: .fit)
            }
        }
        .onAppear { refresh() }
        .onChange(of: m.playhead) { _ in refresh() }
        // при проигрывании маркер в модели меняется без оповещения — приборы обновляются по таймеру
        .onReceive(Timer.publish(every: 0.15, on: .main, in: .common).autoconnect()) { _ in
            if m.playerURL != nil && m.isPlaying { refresh() }
        }
        .onChange(of: token) { _ in
            refresh()
            // новым движком кадр с новым цветом появляется на мониторе чуть позже — смотрим ещё раз
            if m.engineActive { DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { refresh() } }
        }
        .onChange(of: m.project.clips.count) { _ in refresh() }
    }

    private var waveCanvas: some View {
        Canvas { ctx, size in
            ctx.fill(Path(CGRect(origin: .zero, size: size)), with: .color(.black))
            for i in 0...4 {
                let y = size.height * CGFloat(i) / 4
                var p = Path(); p.move(to: CGPoint(x: 0, y: y)); p.addLine(to: CGPoint(x: size.width, y: y))
                ctx.stroke(p, with: .color(.white.opacity(0.22)), lineWidth: 0.5)
            }
            guard wave.count == Self.cols * Self.levels else { return }
            let cw = size.width / CGFloat(Self.cols), ch = size.height / CGFloat(Self.levels)
            for x in 0..<Self.cols {
                for l in 0..<Self.levels {
                    let v = wave[x * Self.levels + l]
                    if v > 0.02 {
                        ctx.fill(Path(CGRect(x: CGFloat(x) * cw, y: size.height - CGFloat(l + 1) * ch, width: cw + 0.3, height: ch + 0.3)),
                                 with: .color(Color(red: 0.3, green: 1, blue: 0.4).opacity(Double(min(1, v)))))
                    }
                }
            }
        }
        .overlay(Rectangle().stroke(Color.primary.opacity(0.3), lineWidth: 1))
    }

    /// Положение цвета (0…1 по каждому каналу) на вектороскопе: x — Cb, y — Cr (BT.709), центр — серый
    private static func vecPoint(_ r: Double, _ g: Double, _ b: Double) -> (Double, Double) {
        let y = 0.2126 * r + 0.7152 * g + 0.0722 * b
        return ((b - y) / 1.8556, (r - y) / 1.5748)
    }

    private var vecCanvas: some View {
        Canvas { ctx, size in
            let s = size.width
            ctx.fill(Path(CGRect(origin: .zero, size: size)), with: .color(.black))
            let c = CGPoint(x: s / 2, y: s / 2)
            func pt(_ cb: Double, _ cr: Double) -> CGPoint { CGPoint(x: c.x + CGFloat(cb / 0.5) * s / 2, y: c.y - CGFloat(cr / 0.5) * s / 2) }
            let ring = Path(ellipseIn: CGRect(x: 1, y: 1, width: s - 2, height: s - 2))
            ctx.stroke(ring, with: .color(.white.opacity(0.25)), lineWidth: 0.6)
            ctx.stroke(Path(ellipseIn: CGRect(x: s * 0.25, y: s * 0.25, width: s * 0.5, height: s * 0.5)), with: .color(.white.opacity(0.15)), lineWidth: 0.5)
            var axes = Path()
            axes.move(to: CGPoint(x: 0, y: c.y)); axes.addLine(to: CGPoint(x: s, y: c.y))
            axes.move(to: CGPoint(x: c.x, y: 0)); axes.addLine(to: CGPoint(x: c.x, y: s))
            ctx.stroke(axes, with: .color(.white.opacity(0.15)), lineWidth: 0.5)
            // линия цвета кожи (123° от оси Cb)
            let a = 123.0 * Double.pi / 180
            var skin = Path(); skin.move(to: c); skin.addLine(to: CGPoint(x: c.x + CGFloat(cos(a)) * s / 2, y: c.y - CGFloat(sin(a)) * s / 2))
            ctx.stroke(skin, with: .color(Color.orange.opacity(0.55)), style: StrokeStyle(lineWidth: 0.8, dash: [3, 2]))
            // метки основных цветов (75 %)
            for (r, g, b, col) in [(1.0, 0.0, 0.0, Color.red), (0.0, 1.0, 0.0, Color.green), (0.0, 0.0, 1.0, Color.blue),
                                   (0.0, 1.0, 1.0, Color.cyan), (1.0, 0.0, 1.0, Color.pink), (1.0, 1.0, 0.0, Color.yellow)] {
                let v = Self.vecPoint(r * 0.75, g * 0.75, b * 0.75), p = pt(v.0, v.1)
                ctx.stroke(Path(CGRect(x: p.x - 3.5, y: p.y - 3.5, width: 7, height: 7)), with: .color(col.opacity(0.8)), lineWidth: 0.9)
            }
            guard vec.count == Self.grid * Self.grid else { return }
            let cell = s / CGFloat(Self.grid)
            for gy in 0..<Self.grid {
                for gx in 0..<Self.grid {
                    let v = vec[gy * Self.grid + gx]
                    if v > 0.02 {
                        ctx.fill(Path(CGRect(x: CGFloat(gx) * cell, y: CGFloat(gy) * cell, width: cell + 0.3, height: cell + 0.3)),
                                 with: .color(Color(red: 0.5, green: 1, blue: 0.9).opacity(Double(min(1, v)))))
                    }
                }
            }
        }
        .overlay(Rectangle().stroke(Color.primary.opacity(0.3), lineWidth: 1))
    }

    private func refresh() {
        if busy { dirty = true; return }
        // при воспроизведении: новым движком — до 10 раз в секунду (кадр берётся с монитора), старым путём — не чаще двух раз
        let gap = m.engineActive ? 0.1 : 0.6
        if m.isPlaying && m.playerURL != nil && Date().timeIntervalSince(last) < gap { return }
        busy = true; last = Date()
        m.scopeFrame { img in
            if let img = img { compute(img) }
            busy = false
            if dirty { dirty = false; refresh() }
        }
    }

    private func compute(_ img: NSImage) {
        guard let cg = img.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return }
        let W = Self.cols, H = max(8, Int((Double(W) * Double(cg.height) / Double(max(1, cg.width))).rounded()))
        var buf = [UInt8](repeating: 0, count: W * H * 4)
        guard let ctx = CGContext(data: &buf, width: W, height: H, bitsPerComponent: 8, bytesPerRow: W * 4,
                                  space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return }
        ctx.interpolationQuality = .medium
        ctx.draw(cg, in: CGRect(x: 0, y: 0, width: W, height: H))
        var w = [Float](repeating: 0, count: Self.cols * Self.levels)
        var v = [Float](repeating: 0, count: Self.grid * Self.grid)
        for y in 0..<H {
            for x in 0..<W {
                let i = (y * W + x) * 4
                let r = Double(buf[i]) / 255, g = Double(buf[i + 1]) / 255, b = Double(buf[i + 2]) / 255
                let l = 0.2126 * r + 0.7152 * g + 0.0722 * b
                let li = min(Self.levels - 1, max(0, Int(l * Double(Self.levels - 1) + 0.5)))
                w[x * Self.levels + li] += 1
                let p = Self.vecPoint(r, g, b)
                let gx = min(Self.grid - 1, max(0, Int((p.0 / 0.5 * 0.5 + 0.5) * Double(Self.grid))))
                let gy = min(Self.grid - 1, max(0, Int((0.5 - p.1 / 0.5 * 0.5) * Double(Self.grid))))
                v[gy * Self.grid + gx] += 1
            }
        }
        // плотность → яркость точки (корень, чтобы редкие точки тоже были видны)
        let wm = Float(H) * 0.3, vm = Float(W * H) * 0.004
        wave = w.map { sqrt(min(1, $0 / wm)) }
        vec = v.map { sqrt(min(1, $0 / vm)) }
    }
}

// MARK: - Окно «Цветокоррекция»

final class MGradeWindow: NSObject, NSWindowDelegate {
    static let shared = MGradeWindow()
    private var window: NSWindow?

    func show(_ m: MontageModel) {
        if let w = window {
            w.makeKeyAndOrderFront(nil)
            return
        }
        // по умолчанию — узкое высокое окно: первичная коррекция, колёса и кривые в одной колонке (ширина ряда ползунков — 340 pt и больше)
        let maxH = (NSScreen.main?.visibleFrame.height ?? 900) - 60
        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 370, height: min(752, maxH)),
                         styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
        w.title = T("Цветокоррекция")
        w.contentView = NSHostingView(rootView: MGradeView(m: m))
        w.minSize = NSSize(width: 340, height: 480)
        w.isReleasedWhenClosed = false
        w.level = .floating
        w.collectionBehavior = [.fullScreenAuxiliary, .moveToActiveSpace]
        w.delegate = self
        if !MWindowPlace.apply(w, "MontageGradeWindow") { w.center() }
        window = w
        w.makeKeyAndOrderFront(nil)
    }

    func windowWillClose(_ notification: Notification) { window = nil }
}

/// Содержимое окна: цвет выбранного клипа (колёса, кривые, таблица цвета) и приборы
struct MGradeView: View {
    @ObservedObject var m: MontageModel
    @State private var curveChannel = 0
    @State private var tab = 0

    private func editColor(_ f: @escaping (inout MColorAdj) -> Void) {
        guard let id = m.gradeTarget?.id else { return }
        m.editClip(id) { var k = $0.color ?? MColorAdj(); f(&k); $0.color = k.isActive ? k : nil }
    }

    private func wheelBinding(_ id: UUID, _ kp: WritableKeyPath<MColorAdj, MWheel?>) -> Binding<MWheel> {
        Binding(get: { (m.project.clips.first(where: { $0.id == id })?.color ?? MColorAdj())[keyPath: kp] ?? MWheel() },
                set: { v in editColor { $0[keyPath: kp] = v.isActive ? v : nil } })
    }

    private func curveBinding(_ id: UUID, _ kp: WritableKeyPath<MCurves, [MPt]>) -> Binding<[MPt]> {
        Binding(get: { (m.project.clips.first(where: { $0.id == id })?.color?.curves ?? MCurves())[keyPath: kp] },
                set: { v in editColor { var cv = $0.curves ?? MCurves(); cv[keyPath: kp] = v; $0.curves = cv.isActive ? cv : nil } })
    }

    private func pickLUT() {
        let p = NSOpenPanel()
        let types = ["cube", "3dl"].compactMap { UTType(filenameExtension: $0) }
        if !types.isEmpty { p.allowedContentTypes = types }
        p.allowsMultipleSelection = false
        p.message = T("Таблица цвета (LUT): файл .cube или .3dl")
        if p.runModal() == .OK, let u = p.url { editColor { $0.lut = u.path } }
    }

    private enum AdjKind { case pct, ev }

    private func adjRow(_ id: UUID, _ name: String, _ kp: WritableKeyPath<MColorAdj, Double>, _ range: ClosedRange<Double>, _ def: Double, kind: AdjKind = .pct) -> some View {
        let b = Binding<Double>(
            get: { (m.project.clips.first(where: { $0.id == id })?.color ?? MColorAdj())[keyPath: kp] },
            set: { v in
                // около значения по умолчанию ползунок прилипает к нему
                let near = abs(v - def) < (range.upperBound - range.lowerBound) * 0.012
                editColor { $0[keyPath: kp] = near ? def : v }
            })
        let v = b.wrappedValue
        let text = kind == .ev ? String(format: "%+.1f EV", v) : "\(Int((v * 100).rounded()))%"
        return HStack(spacing: 8) {
            Text(name).frame(width: 110, alignment: .trailing).foregroundColor(.secondary).font(.callout)
            Slider(value: b, in: range)
            Text(text).mNum(10.5).frame(width: 60, alignment: .trailing)
            Button { b.wrappedValue = def } label: { Image(systemName: "arrow.counterclockwise") }
                .buttonStyle(.plain).foregroundColor(.secondary).help(T("Сбросить"))
        }
    }

    private func title(_ s: String) -> some View {
        Text(s).font(.headline).padding(.top, 4)
    }

    var body: some View {
        if let c = m.gradeTarget {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    HStack {
                        Text(c.name).font(.callout).foregroundColor(.secondary).lineLimit(1).truncationMode(.middle)
                        Spacer()
                        if c.color?.isActive == true {
                            Button(T("Сбросить цвет")) { m.editClip(c.id) { $0.color = nil } }.controlSize(.small)
                        }
                    }
                    Picker("", selection: $tab) {
                        Text(T("Первичная")).tag(0)
                        Text(T("Вторичная")).tag(1)
                    }
                    .pickerStyle(.segmented).labelsHidden()
                    if tab == 1 { MSecondaryTab(m: m, id: c.id) }
                    if tab == 0 {
                    title(T("Первичная коррекция"))
                    adjRow(c.id, T("Экспозиция"), \.exposure, -3...3, 0, kind: .ev)
                    adjRow(c.id, T("Контраст"), \.contrast, 0.2...2, 1).disabled(c.animCon)
                    adjRow(c.id, T("Чёрная точка"), \.blackPoint, 0...0.5, 0)
                    adjRow(c.id, T("Белая точка"), \.whitePoint, 0.5...1, 1)
                    Text(T("Баланс белого")).font(.callout).foregroundColor(.secondary)
                    adjRow(c.id, T("Температура"), \.warmth, -1...1, 0).disabled(c.animWarm)
                    adjRow(c.id, T("Тон"), \.tint, -1...1, 0)
                    Divider()
                    title(T("Колёса цвета"))
                    HStack(alignment: .top, spacing: 16) {
                        MWheelView(title: T("Тени"), w: wheelBinding(c.id, \.lift))
                        MWheelView(title: T("Средние"), w: wheelBinding(c.id, \.mid))
                        MWheelView(title: T("Света"), w: wheelBinding(c.id, \.gain))
                    }
                    .help(T("Перетащите точку, чтобы подкрасить тени, средние тона или света; ползунок под колесом меняет их яркость. Двойной щелчок по колесу сбрасывает оттенок."))
                    Divider()
                    title(T("Кривые"))
                    Picker("", selection: $curveChannel) {
                        Text(T("Общая")).tag(0)
                        Text(T("Красная")).tag(1)
                        Text(T("Зелёная")).tag(2)
                        Text(T("Синяя")).tag(3)
                    }
                    .pickerStyle(.segmented).labelsHidden()
                    let kp: WritableKeyPath<MCurves, [MPt]> = [\.master, \.red, \.green, \.blue][min(3, max(0, curveChannel))]
                    let tint: Color = [Color.primary, .red, .green, .blue][min(3, max(0, curveChannel))]
                    HStack(alignment: .top, spacing: 14) {
                        MCurveEditor(pts: curveBinding(c.id, kp), tint: tint).id(curveChannel)
                        VStack(alignment: .leading, spacing: 8) {
                            Text(T("Щелчок по линии добавляет точку, перетаскивание двигает её, щелчок с ⌥ удаляет."))
                                .font(.caption).foregroundColor(.secondary).fixedSize(horizontal: false, vertical: true)
                            Button(T("Сбросить кривую")) { curveBinding(c.id, kp).wrappedValue = [] }
                                .controlSize(.small)
                                .disabled((c.color?.curves ?? MCurves())[keyPath: kp].isEmpty)
                        }
                    }
                    Divider()
                    title(T("Таблица цвета (LUT)"))
                    HStack(spacing: 8) {
                        Button(T("Выбрать…")) { pickLUT() }.controlSize(.small)
                        if let lp = c.color?.lut {
                            Text((lp as NSString).lastPathComponent).font(.caption).lineLimit(1).truncationMode(.middle)
                                .foregroundColor(FileManager.default.fileExists(atPath: lp) ? .primary : .red)
                                .help(FileManager.default.fileExists(atPath: lp) ? lp : T("Файл не найден: таблица не применяется"))
                            Button { editColor { $0.lut = nil } } label: { Image(systemName: "xmark.circle.fill") }
                                .buttonStyle(.plain).foregroundColor(.secondary).help(T("Убрать таблицу цвета"))
                        } else {
                            Text(T("не выбрана")).font(.caption).foregroundColor(.secondary)
                        }
                        Spacer(minLength: 0)
                    }
                    .help(T("Готовая таблица цвета (.cube, .3dl): например, перевод лог-профиля камеры в обычный вид или стиль «киноплёнка». Применяется первой, остальная правка идёт после неё."))
                    }
                    Divider()
                    title(T("Осциллограф и вектороскоп"))
                    MScopesView(m: m)
                    Text(T("Показывают кадр под маркером уже с цветокоррекцией. На осциллографе яркие места выше, тёмные ниже; на вектороскопе цвет уходит от центра тем дальше, чем он насыщеннее, а оранжевая линия — цвет кожи."))
                        .font(.caption).foregroundColor(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                .padding(16)
            }
        } else {
            VStack { Spacer(); Text(T("Поставьте указатель на видео или картинку: цвет правится у клипа под указателем.")).foregroundColor(.secondary).multilineTextAlignment(.center).padding(); Spacer() }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}

// MARK: - Вторичная коррекция: таблицы цвета (LUT) для ffmpeg

extension MontageRender {
    /// Файл таблицы цвета для вторичной коррекции: weight — серая маска выбора по цвету (белое — выбрано), иначе — сама правка цвета
    static func secondaryLUT(_ s: MSecondary, weight: Bool) -> String? {
        let fm = FileManager.default
        let dir = MontageModel.projectDir.appendingPathComponent("Luts", isDirectory: true)
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        let key = weight
            ? "w|\(s.hue)|\(s.hueWidth)|\(s.satMin)|\(s.satMax)|\(s.lumMin)|\(s.lumMax)|\(s.soft)"
            : "a|\(s.exposure)|\(s.saturation)|\(s.hueShift)|\(s.warmth)|\(s.tint)"
        let h = SHA256.hash(data: Data(("sec1|" + key).utf8)).prefix(8).map { String(format: "%02x", $0) }.joined()
        let dst = dir.appendingPathComponent("sec-\(h).cube")
        if fm.fileExists(atPath: dst.path) { return dst.path }
        let N = weight ? 45 : 33
        var out = "LUT_3D_SIZE \(N)\n"
        out.reserveCapacity(N * N * N * 28)
        let k = 1.0 / Double(N - 1)
        for bi in 0..<N {
            for gi in 0..<N {
                for ri in 0..<N {
                    let r = Double(ri) * k, g = Double(gi) * k, b = Double(bi) * k
                    if weight {
                        let w = secWeight(s, r, g, b)
                        out += String(format: "%.4f %.4f %.4f\n", w, w, w)
                    } else {
                        let c = secAdjust(s, r, g, b)
                        out += String(format: "%.4f %.4f %.4f\n", c.0, c.1, c.2)
                    }
                }
            }
        }
        do { try out.write(to: dst, atomically: true, encoding: .utf8) } catch { return nil }
        return dst.path
    }

    private static func clamp01(_ v: Double) -> Double { min(1, max(0, v)) }

    /// 1 внутри [lo, hi], плавно до 0 на расстоянии f за краями
    private static func band(_ v: Double, _ lo: Double, _ hi: Double, _ f: Double) -> Double {
        if f < 0.0001 { return (v >= lo && v <= hi) ? 1 : 0 }
        let t = clamp01(min((v - (lo - f)) / f, ((hi + f) - v) / f))
        return t * t * (3 - 2 * t)
    }

    /// Насколько цвет входит в выбор по оттенку, насыщенности и яркости (HSL), 0 … 1
    static func secWeight(_ s: MSecondary, _ r: Double, _ g: Double, _ b: Double) -> Double {
        let mx = max(r, g, b), mn = min(r, g, b), d = mx - mn
        let l = (mx + mn) / 2
        let sat = d < 0.00001 ? 0 : d / (1 - abs(2 * l - 1) + 0.00001)
        var h = 0.0
        if d > 0.00001 {
            if mx == r { h = (g - b) / d + (g < b ? 6 : 0) } else if mx == g { h = (b - r) / d + 2 } else { h = (r - g) / d + 4 }
            h *= 60
        }
        var wh = 1.0
        if s.hueWidth < 359 {
            var dh = abs(h - s.hue).truncatingRemainder(dividingBy: 360)
            if dh > 180 { dh = 360 - dh }
            let hw = s.hueWidth / 2, f = max(1, s.soft * 60)
            wh = clamp01((hw + f - dh) / f)
            wh = wh * wh * (3 - 2 * wh)
            let t = clamp01((sat - 0.03) / 0.12)          // у почти серых цветов оттенка нет — они в выбор по оттенку не попадают
            wh *= t * t * (3 - 2 * t)
        }
        let f = s.soft * 0.25
        return wh * band(sat, s.satMin, s.satMax, f) * band(l, s.lumMin, s.lumMax, f)
    }

    /// Правка цвета выбранной части: экспозиция, насыщенность, сдвиг оттенка, температура и тон
    static func secAdjust(_ s: MSecondary, _ r0: Double, _ g0: Double, _ b0: Double) -> (Double, Double, Double) {
        var r = r0, g = g0, b = b0
        if abs(s.exposure) > 0.001 { let f = pow(2, s.exposure); r *= f; g *= f; b *= f }
        if abs(s.saturation - 1) > 0.001 {
            let y = 0.2126 * r + 0.7152 * g + 0.0722 * b
            r = y + (r - y) * s.saturation; g = y + (g - y) * s.saturation; b = y + (b - y) * s.saturation
        }
        if abs(s.hueShift) > 0.01 {
            let a = s.hueShift * Double.pi / 180, c = cos(a), sn = sin(a)
            let nr = r * (0.213 + 0.787 * c - 0.213 * sn) + g * (0.715 - 0.715 * c - 0.715 * sn) + b * (0.072 - 0.072 * c + 0.928 * sn)
            let ng = r * (0.213 - 0.213 * c + 0.143 * sn) + g * (0.715 + 0.285 * c + 0.140 * sn) + b * (0.072 - 0.072 * c - 0.283 * sn)
            let nb = r * (0.213 - 0.213 * c - 0.787 * sn) + g * (0.715 - 0.715 * c + 0.715 * sn) + b * (0.072 + 0.928 * c + 0.072 * sn)
            r = nr; g = ng; b = nb
        }
        r += s.warmth * 0.15 + s.tint * 0.075
        b += -s.warmth * 0.15 + s.tint * 0.075
        g += -s.tint * 0.15
        return (clamp01(r), clamp01(g), clamp01(b))
    }
}

// MARK: - Вторичная коррекция: вкладка окна

/// Полоса оттенков с отметкой выбранного диапазона
struct MHueBar: View {
    let center: Double, width: Double
    private static let hues: [Color] = (0...12).map { Color(hue: Double($0) / 12, saturation: 1, brightness: 1) }
    var body: some View {
        GeometryReader { g in
            ZStack(alignment: .leading) {
                RoundedRectangle(cornerRadius: 3).fill(LinearGradient(gradient: Gradient(colors: Self.hues), startPoint: .leading, endPoint: .trailing))
                if width < 359 {
                    let lo = center - width / 2, hi = center + width / 2
                    ForEach(Array([(lo, hi), (lo + 360, hi + 360), (lo - 360, hi - 360)].enumerated()), id: \.offset) { _, r in
                        let a = max(0, r.0), b = min(360, r.1)
                        if b > a {
                            RoundedRectangle(cornerRadius: 2).stroke(Color.white, lineWidth: 2)
                                .background(RoundedRectangle(cornerRadius: 2).stroke(Color.black.opacity(0.6), lineWidth: 3.5))
                                .frame(width: g.size.width * CGFloat((b - a) / 360)).offset(x: g.size.width * CGFloat(a / 360))
                        }
                    }
                }
            }
        }
        .frame(height: 12)
    }
}

/// Схема области поправки: кадр под маркером и выбранная часть (жёлтым). Показывает, где примерно действует градиент или овал
struct MAreaPreview: View {
    let sec: MSecondary
    let aspect: CGFloat
    let image: NSImage?

    var body: some View {
        GeometryReader { g in
            let w = g.size.width, h = g.size.height
            ZStack {
                Color.black
                if let img = image { Image(nsImage: img).resizable().aspectRatio(contentMode: .fill).frame(width: w, height: h).clipped() }
                area(w, h)
                    .fill(Color.yellow.opacity(0.35), style: FillStyle(eoFill: true))
                outline(w, h).stroke(Color.yellow, lineWidth: 1.5)
            }
            .frame(width: w, height: h)
            .clipShape(RoundedRectangle(cornerRadius: 4))
        }
        .aspectRatio(aspect, contentMode: .fit)
        .frame(maxWidth: 260)
        .help(T("Схема: жёлтым выделена часть кадра, которую затронет поправка (для овала с галочкой «снаружи» — всё, кроме овала). Мягкость края на схеме не показана."))
    }

    private func oval(_ w: CGFloat, _ h: CGFloat) -> CGRect {
        let rw = CGFloat(sec.oW) * w, rh = CGFloat(sec.oH) * h
        return CGRect(x: CGFloat(sec.oX) * w - rw / 2, y: CGFloat(sec.oY) * h - rh / 2, width: rw, height: rh)
    }

    /// Граница градиента: линия, перпендикулярная (sin a, cos a), на расстоянии gPos от центра; выбрана сторона «меньше»
    private func grad(_ w: CGFloat, _ h: CGFloat) -> (line: Path, area: Path) {
        let a = sec.gAngle * Double.pi / 180
        let n = CGPoint(x: sin(a), y: cos(a)), t = CGPoint(x: -cos(a), y: sin(a))
        let p0 = CGPoint(x: 0.5 + CGFloat(sec.gPos) * n.x, y: 0.5 + CGFloat(sec.gPos) * n.y)
        func pt(_ k: CGFloat, _ d: CGFloat) -> CGPoint { CGPoint(x: (p0.x + t.x * k - n.x * d) * w, y: (p0.y + t.y * k - n.y * d) * h) }
        var line = Path(); line.move(to: pt(-3, 0)); line.addLine(to: pt(3, 0))
        var area = Path(); area.move(to: pt(-3, 0)); area.addLine(to: pt(3, 0)); area.addLine(to: pt(3, 3)); area.addLine(to: pt(-3, 3)); area.closeSubpath()
        return (line, area)
    }

    private func area(_ w: CGFloat, _ h: CGFloat) -> Path {
        switch sec.shape {
        case 1: return grad(w, h).area
        case 2:
            var p = Path()
            if sec.oOut { p.addRect(CGRect(x: 0, y: 0, width: w, height: h)) }
            p.addEllipse(in: oval(w, h))
            return p
        default: return Path(CGRect(x: 0, y: 0, width: w, height: h))
        }
    }

    private func outline(_ w: CGFloat, _ h: CGFloat) -> Path {
        switch sec.shape {
        case 1: return grad(w, h).line
        case 2: return Path(ellipseIn: oval(w, h))
        default: return Path()
        }
    }
}

struct MSecondaryTab: View {
    @ObservedObject var m: MontageModel
    let id: UUID
    @State private var sel: UUID?

    private var list: [MSecondary] { m.project.clips.first(where: { $0.id == id })?.color?.secondary ?? [] }
    private var cur: MSecondary? { list.first(where: { $0.id == sel }) ?? list.first }

    private func edit(_ f: @escaping (inout [MSecondary]) -> Void) {
        m.editClip(id) { var k = $0.color ?? MColorAdj(); var a = k.secondary ?? []; f(&a); k.secondary = a.isEmpty ? nil : a; $0.color = k.isActive ? k : nil }
    }

    private func bind<V>(_ kp: WritableKeyPath<MSecondary, V>, _ def: V) -> Binding<V> {
        Binding(get: { cur?[keyPath: kp] ?? def },
                set: { v in
                    let target = cur?.id
                    edit { a in if let i = a.firstIndex(where: { $0.id == target }) { a[i][keyPath: kp] = v } }
                })
    }

    private func add(_ s: MSecondary) {
        guard list.count < 4 else { return }
        edit { $0.append(s) }
        sel = s.id
    }

    private func presetMenu() -> some View {
        Menu {
            Button(T("Пустая")) { add(MSecondary()) }
            Divider()
            Button(T("Небо")) { add(MSecondary(hue: 210, hueWidth: 70, satMin: 0.12, lumMin: 0.1, soft: 0.35)) }
            Button(T("Трава и листва")) { add(MSecondary(hue: 100, hueWidth: 90, satMin: 0.12, lumMin: 0.05, soft: 0.35)) }
            Button(T("Кожа")) { add(MSecondary(hue: 20, hueWidth: 40, satMin: 0.12, satMax: 0.8, lumMin: 0.15, lumMax: 0.95, soft: 0.4)) }
            Divider()
            Button(T("Затемнить небо градиентом")) { add(MSecondary(useColor: false, shape: 1, gSoft: 0.5, exposure: -0.7)) }
            Button(T("Виньетка")) { add(MSecondary(useColor: false, shape: 2, oW: 0.9, oH: 0.9, oSoft: 0.5, oOut: true, exposure: -1)) }
        } label: { Label(T("Добавить"), systemImage: "plus") }
        .menuStyle(.borderlessButton).fixedSize()
        .disabled(list.count >= 4)
    }

    private func srow(_ title: String, _ kp: WritableKeyPath<MSecondary, Double>, _ range: ClosedRange<Double>, _ def: Double,
                      _ fmt: @escaping (Double) -> String) -> some View {
        let b = bind(kp, def)
        return HStack(spacing: 8) {
            Text(title).frame(width: 110, alignment: .trailing).foregroundColor(.secondary).font(.callout)
            Slider(value: b, in: range)
            Text(fmt(b.wrappedValue)).mNum(10.5).frame(width: 60, alignment: .trailing)
            Button { b.wrappedValue = def } label: { Image(systemName: "arrow.counterclockwise") }
                .buttonStyle(.plain).foregroundColor(.secondary).help(T("Сбросить"))
        }
    }

    private func pct(_ v: Double) -> String { "\(Int((v * 100).rounded()))%" }
    private func deg(_ v: Double) -> String { "\(Int(v.rounded()))°" }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(T("Правка только части изображения: по цвету (небо, трава, кожа) и/или по области (градиент, виньетка). Можно добавить до четырёх поправок.")).font(.caption).foregroundColor(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            HStack {
                presetMenu()
                Spacer()
            }
            ForEach(Array(list.enumerated()), id: \.element.id) { i, s in
                HStack(spacing: 8) {
                    Toggle("", isOn: Binding(get: { s.on }, set: { v in edit { a in if let k = a.firstIndex(where: { $0.id == s.id }) { a[k].on = v } } }))
                        .toggleStyle(.checkbox).labelsHidden()
                    Button { sel = s.id } label: {
                        Text(T("Поправка") + " \(i + 1)").fontWeight((cur?.id == s.id) ? .semibold : .regular)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }.buttonStyle(.plain)
                    Button { edit { a in a.removeAll { $0.id == s.id } }; if sel == s.id { sel = nil } } label: { Image(systemName: "minus.circle") }
                        .buttonStyle(.plain).foregroundColor(.secondary).help(T("Удалить поправку"))
                }
                .padding(.horizontal, 8).padding(.vertical, 4)
                .background(RoundedRectangle(cornerRadius: 6).fill(cur?.id == s.id ? Color.accentColor.opacity(0.18) : Color.primary.opacity(0.05)))
            }
            if cur != nil {
                Divider()
                Toggle(T("Выбирать по цвету"), isOn: bind(\.useColor, true)).toggleStyle(.checkbox)
                if cur?.useColor == true {
                    MHueBar(center: cur?.hue ?? 0, width: cur?.hueWidth ?? 360)
                    srow(T("Оттенок"), \.hue, 0...360, 120, deg)
                    srow(T("Ширина"), \.hueWidth, 5...360, 60, { $0 >= 359 ? T("любой") : "\(Int($0.rounded()))°" })
                    srow(T("Насыщ. от"), \.satMin, 0...1, 0, pct)
                    srow(T("Насыщ. до"), \.satMax, 0...1, 1, pct)
                    srow(T("Яркость от"), \.lumMin, 0...1, 0, pct)
                    srow(T("Яркость до"), \.lumMax, 0...1, 1, pct)
                    srow(T("Мягкость"), \.soft, 0...1, 0.3, pct)
                }
                Divider()
                HStack {
                    Text(T("Область")).foregroundColor(.secondary).font(.callout).frame(width: 110, alignment: .trailing)
                    Picker("", selection: bind(\.shape, 0)) {
                        Text(T("Весь кадр")).tag(0)
                        Text(T("Градиент")).tag(1)
                        Text(T("Овал")).tag(2)
                    }.pickerStyle(.segmented).labelsHidden()
                }
                if let c0 = cur, c0.shape != 0 {
                    MAreaPreview(sec: c0, aspect: CGFloat(max(1, m.project.width)) / CGFloat(max(1, m.project.height)), image: m.previewImage)
                        .frame(maxWidth: .infinity)
                }
                if cur?.shape == 1 {
                    srow(T("Угол"), \.gAngle, -180...180, 0, deg)
                    srow(T("Граница"), \.gPos, -0.5...0.5, 0, pct)
                    srow(T("Мягкость"), \.gSoft, 0.02...1, 0.3, pct)
                    Text(T("При угле 0° выбрана верхняя часть кадра.")).font(.caption).foregroundColor(.secondary)
                } else if cur?.shape == 2 {
                    srow(T("Центр по горизонтали"), \.oX, 0...1, 0.5, pct)
                    srow(T("Центр по вертикали"), \.oY, 0...1, 0.5, pct)
                    srow(T("Ширина"), \.oW, 0.1...2, 0.6, pct)
                    srow(T("Высота"), \.oH, 0.1...2, 0.6, pct)
                    srow(T("Мягкость"), \.oSoft, 0.02...1, 0.4, pct)
                    Toggle(T("Выбрать то, что снаружи (виньетка)"), isOn: bind(\.oOut, false)).toggleStyle(.checkbox)
                }
                Divider()
                Text(T("Что сделать с выбранным")).font(.callout).foregroundColor(.secondary)
                srow(T("Экспозиция"), \.exposure, -3...3, 0, { String(format: "%+.1f EV", $0) })
                srow(T("Насыщенность"), \.saturation, 0...3, 1, pct)
                srow(T("Сдвиг оттенка"), \.hueShift, -180...180, 0, deg)
                srow(T("Температура"), \.warmth, -1...1, 0, pct)
                srow(T("Тон"), \.tint, -1...1, 0, pct)
                Toggle(T("Показать маску"), isOn: bind(\.showMask, false)).toggleStyle(.checkbox)
                    .help(T("Белое — то, что выбрано и будет исправлено, чёрное — не затрагивается"))
            }
        }
    }
}
