import SwiftUI
import AppKit

// Расширенная анимация: готовые пути, плавная кривая через ключи (сплайн), кривая скорости на каждом отрезке,
// путь с перетаскиваемыми точками в окне просмотра.

extension MontageModel {
    /// Центр клипа или титра (в пикселях кадра проекта) по ключу
    func keyCenter(_ c: MClip, _ k: MKey) -> CGPoint {
        let W = Double(project.width), H = Double(project.height)
        if c.kind == .title {
            let sz = titleTextSize(c, size: k.tsize ?? c.textSize)
            return CGPoint(x: 24 + (W - Double(sz.width) - 48) * k.x + Double(sz.width) / 2,
                           y: 24 + (H - Double(sz.height) - 48) * k.y + Double(sz.height) / 2)
        }
        return CGPoint(x: (k.x + k.w / 2) * W, y: (k.y + k.h / 2) * H)
    }

    /// Поставить центр ключа в точку p (пиксели кадра)
    func setKeyCenter(_ c: inout MClip, key: UUID, to p: CGPoint) {
        guard var ks = c.keys, let i = ks.firstIndex(where: { $0.id == key }) else { return }
        let W = Double(project.width), H = Double(project.height)
        if c.kind == .title {
            let sz = titleTextSize(c, size: ks[i].tsize ?? c.textSize)
            ks[i].x = min(1, max(0, (Double(p.x) - Double(sz.width) / 2 - 24) / max(1, W - Double(sz.width) - 48)))
            ks[i].y = min(1, max(0, (Double(p.y) - Double(sz.height) / 2 - 24) / max(1, H - Double(sz.height) - 48)))
        } else {
            ks[i].x = Double(p.x) / W - ks[i].w / 2
            ks[i].y = Double(p.y) / H - ks[i].h / 2
        }
        c.keys = ks
    }

    /// Рамка вокруг всего пути (линии и точек ключей), пиксели кадра
    func pathBounds(_ c: MClip) -> CGRect? {
        let pts = pathSamples(c) + (c.keys ?? []).map { keyCenter(c, $0) }
        guard pts.count >= 2, let x0 = pts.map({ $0.x }).min(), let x1 = pts.map({ $0.x }).max(),
              let y0 = pts.map({ $0.y }).min(), let y1 = pts.map({ $0.y }).max() else { return nil }
        return CGRect(x: x0, y: y0, width: x1 - x0, height: y1 - y0)
    }

    /// Растянуть или сжать путь вокруг точки anchor: двигаются только центры ключей, размер клипа в каждом ключе прежний
    func scalePathKeys(_ c: inout MClip, sx: Double, sy: Double, anchor: CGPoint) {
        guard let ks = c.keys else { return }
        for k in ks {
            let p = keyCenter(c, k)
            setKeyCenter(&c, key: k.id, to: CGPoint(x: Double(anchor.x) + (Double(p.x) - Double(anchor.x)) * sx,
                                                    y: Double(anchor.y) + (Double(p.y) - Double(anchor.y)) * sy))
        }
    }

    /// «Размах» на уже стоящем пути: путь растягивается в f раз вокруг своего центра
    func scalePath(_ id: UUID, by f: Double) {
        guard let c = clip(id), !isLocked(c), c.hasMotion, f > 0, abs(f - 1) > 0.0001, let b = pathBounds(c) else { return }
        edit(id) { cc in scalePathKeys(&cc, sx: f, sy: f, anchor: CGPoint(x: b.midX, y: b.midY)) }
    }

    /// Путь центра клипа по всей анимации (точки в пикселях кадра)
    func pathSamples(_ c: MClip, count: Int = 160) -> [CGPoint] {
        guard let ks0 = c.keys, ks0.count >= 2 else { return [] }
        let ks = ks0.sorted { $0.t < $1.t }
        let W = Double(project.width), H = Double(project.height)
        let sp = c.pathSpline == true
        let t0 = ks.first!.t, t1 = ks.last!.t
        var out: [CGPoint] = []
        for i in 0...count {
            let t = t0 + (t1 - t0) * Double(i) / Double(count)
            if c.kind == .title {
                let e = c.linearKeys != true
                var k = MKey(t: t, x: mkInterp(ks, t, ease: e, spline: sp) { $0.x }, y: mkInterp(ks, t, ease: e, spline: sp) { $0.y })
                if c.animSize { k.tsize = mkInterp(ks, t, ease: e) { $0.tsize ?? c.textSize } }
                out.append(keyCenter(c, k))
            } else {
                let x = mkInterp(ks, t, ease: true, spline: sp) { $0.x }, y = mkInterp(ks, t, ease: true, spline: sp) { $0.y }
                let w = mkInterp(ks, t, ease: true) { $0.w }, h = mkInterp(ks, t, ease: true) { $0.h }
                out.append(CGPoint(x: (x + w / 2) * W, y: (y + h / 2) * H))
            }
        }
        return out
    }
}

// MARK: - Путь в окне просмотра

/// Путь клипа поверх кадра: точки — ключи, их можно тянуть мышью
struct MPathEditor: View {
    @ObservedObject var m: MontageModel
    let id: UUID
    @State private var live: (UUID, CGPoint)?
    @State private var pscale: (sx: Double, sy: Double, anchor: CGPoint)?     // пока тянут квадратик рамки пути
    private let space = "mpe"

    private func liveClip(_ c: MClip) -> MClip {
        var c = c
        if let l = live { m.setKeyCenter(&c, key: l.0, to: l.1) }
        if let p = pscale { m.scalePathKeys(&c, sx: p.sx, sy: p.sy, anchor: p.anchor) }
        return c
    }

    /// Квадратик рамки пути: растягивает путь от противоположной стороны (угол — по обеим осям, ⇧ — равномерно)
    private func pathHandle(_ b: CGRect, hx: CGFloat, hy: CGFloat, s: CGFloat, ox: CGFloat, oy: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 1, coordinateSpace: .named(space))
            .onChanged { v in
                let p = CGPoint(x: (v.location.x - ox) / s, y: (v.location.y - oy) / s)
                let ax = hx == 0 ? b.maxX : (hx == 1 ? b.minX : b.midX), ay = hy == 0 ? b.maxY : (hy == 1 ? b.minY : b.midY)
                let ex = hx == 0 ? b.minX : b.maxX, ey = hy == 0 ? b.minY : b.maxY
                var sx = (hx == 0.5 || abs(ex - ax) < 2) ? 1.0 : Double((p.x - ax) / (ex - ax))
                var sy = (hy == 0.5 || abs(ey - ay) < 2) ? 1.0 : Double((p.y - ay) / (ey - ay))
                sx = min(20, max(0.02, sx)); sy = min(20, max(0.02, sy))
                if NSEvent.modifierFlags.contains(.shift), hx != 0.5, hy != 0.5 { let u = max(sx, sy); sx = u; sy = u }
                pscale = (sx, sy, CGPoint(x: ax, y: ay))
            }
            .onEnded { _ in
                if let p = pscale {
                    m.checkpoint()
                    m.edit(id) { cc in m.scalePathKeys(&cc, sx: p.sx, sy: p.sy, anchor: p.anchor) }
                }
                pscale = nil
            }
    }

    var body: some View {
        GeometryReader { g in
            let W = CGFloat(m.project.width), H = CGFloat(m.project.height)
            let s = min(g.size.width / W, g.size.height / H)
            let ox = (g.size.width - W * s) / 2, oy = (g.size.height - H * s) / 2
            if let c0 = m.clip(id), (c0.keys?.count ?? 0) >= 2 {
                let c = liveClip(c0)
                let pts = m.pathSamples(c)
                ZStack(alignment: .topLeading) {
                    Path { p in
                        for (i, q) in pts.enumerated() {
                            let pt = CGPoint(x: ox + q.x * s, y: oy + q.y * s)
                            if i == 0 { p.move(to: pt) } else { p.addLine(to: pt) }
                        }
                    }
                    .stroke(Color.orange, style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round, dash: [6, 4]))
                    .allowsHitTesting(false)
                    // рамка всего пути: квадратики меняют размах пути, картинка своего размера не меняет
                    if let b0 = m.pathBounds(c0), b0.width > 4 || b0.height > 4 {
                        let rb = CGRect(x: ox + b0.minX * s, y: oy + b0.minY * s, width: b0.width * s, height: b0.height * s).insetBy(dx: -10, dy: -10)
                        Rectangle().stroke(Color.orange.opacity(0.7), style: StrokeStyle(lineWidth: 1, dash: [3, 3]))
                            .frame(width: rb.width, height: rb.height).offset(x: rb.minX, y: rb.minY)
                            .allowsHitTesting(false)
                        ForEach(0..<8, id: \.self) { i in
                            let hx = [0, 0.5, 1, 1, 1, 0.5, 0, 0][i], hy = [0, 0, 0, 0.5, 1, 1, 1, 0.5][i]
                            if (hx == 0.5 && b0.height <= 4) || (hy == 0.5 && b0.width <= 4) { EmptyView() } else {
                                Rectangle().fill(Color.orange).overlay(Rectangle().stroke(Color.white, lineWidth: 1))
                                    .frame(width: 9, height: 9)
                                    .offset(x: rb.minX + rb.width * CGFloat(hx) - 4.5, y: rb.minY + rb.height * CGFloat(hy) - 4.5)
                                    .gesture(pathHandle(b0, hx: CGFloat(hx), hy: CGFloat(hy), s: s, ox: ox, oy: oy))
                                    .help(T("Размах пути: тяните, чтобы растянуть или сжать путь; размер картинки не меняется. ⇧ — равномерно"))
                            }
                        }
                    }
                    ForEach(c.keys?.sorted { $0.t < $1.t } ?? []) { k in
                        let q = m.keyCenter(c, k)
                        Circle().fill(Color.white)
                            .overlay(Circle().stroke(Color.orange, lineWidth: 2.5))
                            .frame(width: 13, height: 13)
                            .position(x: ox + q.x * s, y: oy + q.y * s)
                            .gesture(DragGesture(minimumDistance: 0, coordinateSpace: .named(space))
                                .onChanged { v in
                                    live = (k.id, CGPoint(x: (v.location.x - ox) / s, y: (v.location.y - oy) / s))
                                }
                                .onEnded { _ in
                                    if let l = live {
                                        m.checkpoint()
                                        m.edit(id) { cc in m.setKeyCenter(&cc, key: l.0, to: l.1) }
                                    }
                                    live = nil
                                })
                            .help(T("Точка пути: тяните, чтобы изменить путь"))
                    }
                }
                .coordinateSpace(name: space)
            }
        }
    }
}

// MARK: - Окно «Анимация»

final class MAnimWindow: NSObject, NSWindowDelegate {
    static let shared = MAnimWindow()
    private var window: NSWindow?

    func show(_ m: MontageModel) {
        if let w = window { w.makeKeyAndOrderFront(nil); return }
        let maxH = (NSScreen.main?.visibleFrame.height ?? 900) - 60
        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 380, height: min(740, maxH)),
                         styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
        w.title = T("Анимация")
        w.contentView = NSHostingView(rootView: MAnimView(m: m))
        w.minSize = NSSize(width: 340, height: 420)
        w.isReleasedWhenClosed = false
        w.level = .floating
        w.collectionBehavior = [.fullScreenAuxiliary, .moveToActiveSpace]
        w.delegate = self
        if !MWindowPlace.apply(w, "MontageAnimWindow") { w.center() }
        window = w
        w.makeKeyAndOrderFront(nil)
    }

    func windowWillClose(_ notification: Notification) { window = nil }
}

struct MAnimView: View {
    @ObservedObject var m: MontageModel
    @State private var amp = 0.2
    @State private var turns = 1.0
    @State private var from = 0.0
    @State private var to = 1.0
    @State private var openKey: UUID?

    private static let presets: [(Int, String, String)] = [
        (0, "Круг", "circle"), (1, "Овал", "oval"), (2, "Восьмёрка", "infinity"), (3, "Волна", "water.waves"),
        (4, "Зигзаг", "bolt"), (5, "Спираль", "tornado"), (6, "Отскок", "arrow.up.and.down"), (7, "Облёт", "globe")]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                if let c = m.selected, c.kind == .video || c.kind == .image || c.kind == .title {
                    content(c)
                } else {
                    Text(T("Выберите фото, видео или титр на столе: здесь настраиваются путь и плавность его анимации"))
                        .font(.callout).foregroundColor(.secondary)
                }
            }
            .padding(12)
        }
    }

    private func pct(_ v: Double) -> String { "\(Int((v * 100).rounded()))%" }

    private func content(_ c0: MClip) -> some View {
        let c = m.clip(c0.id) ?? c0
        let ks = (c.keys ?? []).sorted { $0.t < $1.t }
        return VStack(alignment: .leading, spacing: 10) {
            pathSection()
            smoothSection(c, ks)
            keysSection(c, ks)
        }
    }

    private func pathSection() -> some View {
        VStack(alignment: .leading, spacing: 10) {
        Text(T("Путь по фигуре")).font(.headline)
        Text(T("Ключи сами лягут по траектории вокруг текущего положения. Старая анимация клипа заменится."))
            .font(.caption).foregroundColor(.secondary)
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 82), spacing: 6)], spacing: 6) {
            ForEach(Self.presets, id: \.0) { p in
                Button { m.applyPath(p.0, turns: turns, amount: amp, from: from, to: to) } label: {
                    VStack(spacing: 2) { Image(systemName: p.2); Text(T(p.1)).font(.caption) }.frame(maxWidth: .infinity)
                }.buttonStyle(MButtonStyle())
            }
        }
        HStack { Text(T("Размах")).frame(width: 90, alignment: .leading); Slider(value: $amp, in: 0.05...0.6); Text(pct(amp)).mNum(11).frame(width: 44, alignment: .trailing) }
        HStack { Text(T("Оборотов")).frame(width: 90, alignment: .leading); Slider(value: $turns, in: 0.5...8, step: 0.5); Text(String(format: "%g", turns)).mNum(11).frame(width: 44, alignment: .trailing) }
        HStack { Text(T("Начало")).frame(width: 90, alignment: .leading); Slider(value: $from, in: 0...0.9); Text(pct(from)).mNum(11).frame(width: 44, alignment: .trailing) }
        HStack { Text(T("Конец")).frame(width: 90, alignment: .leading); Slider(value: $to, in: 0.1...1); Text(pct(to)).mNum(11).frame(width: 44, alignment: .trailing) }
        Text(T("Начало и конец — какая часть клипа движется по пути; до и после клип стоит на месте.")).font(.caption).foregroundColor(.secondary)

        }
    }

    private func smoothSection(_ c: MClip, _ ks: [MKey]) -> some View {
        VStack(alignment: .leading, spacing: 10) {
        Divider()
        Text(T("Плавность")).font(.headline)
        Toggle(T("Плавная кривая через ключи"), isOn: Binding(
            get: { c.pathSpline == true },
            set: { v in m.checkpoint(); m.edit(c.id) { $0.pathSpline = v ? true : nil } }))
            .toggleStyle(.checkbox)
            .disabled(ks.count < 3)
            .help(T("Вместо ломаной между ключами положение идёт по гладкой кривой (сплайн). Нужно хотя бы три ключа"))
        Text(T("В окне просмотра путь нарисован пунктиром: тяните белые точки, чтобы изменить путь.")).font(.caption).foregroundColor(.secondary)

        }
    }

    private func keysSection(_ c: MClip, _ ks: [MKey]) -> some View {
        VStack(alignment: .leading, spacing: 10) {
        Divider()
        HStack {
            Text(T("Ключи и скорость")).font(.headline)
            Spacer()
            Menu(T("Все отрезки")) {
                ForEach(MEase.names.filter { $0.0 != 5 }, id: \.0) { e in
                    Button(T(e.1)) { setAllEase(c.id, e.0) }
                }
            }.menuStyle(.borderlessButton).fixedSize().disabled(ks.count < 2)
        }
        HStack {
            Button { m.addKey(c.id) } label: { Label(T("Ключ на маркере"), systemImage: "diamond") }.buttonStyle(MButtonStyle())
            if !ks.isEmpty {
                Button(T("Убрать анимацию")) { m.clearKeys(c.id) }.buttonStyle(MButtonStyle())
            }
        }
        if ks.isEmpty {
            Text(T("Ключей пока нет. Поставьте маркер и нажмите «Ключ на маркере» или выберите готовый путь выше.")).font(.caption).foregroundColor(.secondary)
        }
        ForEach(Array(ks.enumerated()), id: \.element.id) { i, k in
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Image(systemName: "diamond.fill").foregroundColor(.orange).font(.caption)
                    Button(mtTime(k.t)) { m.playhead = c.start + k.t }.buttonStyle(.link).help(T("Перейти к этому ключу"))
                    Spacer()
                    if i < ks.count - 1 {
                        Picker("", selection: Binding(get: { k.ease ?? (c.linearKeys == true ? 0 : 1) },
                                                      set: { v in setEase(c.id, k.id, v) })) {
                            ForEach(MEase.names, id: \.0) { e in Text(T(e.1)).tag(e.0) }
                        }.labelsHidden().fixedSize().help(T("Как идёт отрезок от этого ключа к следующему"))
                    } else {
                        Text(T("конец")).font(.caption).foregroundColor(.secondary)
                    }
                    Button { m.deleteKey(c.id, k.id) } label: { Image(systemName: "xmark.circle") }
                        .buttonStyle(.plain).foregroundColor(.secondary).help(T("Убрать ключ"))
                }
                if i < ks.count - 1, (k.ease ?? -1) == 5 {
                    MBezierEditor(points: Binding(get: { k.bz ?? MEase.defaultBezier },
                                                  set: { v in m.editKey(c.id, k.id) { $0.bz = v } }),
                                  begin: { m.checkpoint() })
                }
            }
            .mKeyMark(abs(k.t - m.keyLocal(c)) < 0.04)
        }
        }
    }

    private func setEase(_ id: UUID, _ key: UUID, _ e: Int) {
        m.checkpoint()
        m.editKey(id, key) { $0.ease = e; if e == 5 && $0.bz == nil { $0.bz = MEase.defaultBezier } }
    }

    private func setAllEase(_ id: UUID, _ e: Int) {
        m.checkpoint()
        m.edit(id) { c in
            guard var ks = c.keys else { return }
            for i in ks.indices { ks[i].ease = e }
            c.keys = ks
        }
    }
}

/// Редактор кривой скорости: две ручки кубической кривой Безье
struct MBezierEditor: View {
    @Binding var points: [Double]
    var begin: () -> Void
    @State private var dragging = false
    private let side: CGFloat = 150
    private let lo = -0.5, hi = 1.5      // диапазон по вертикали: кривая может «перелетать»

    private func pt(_ x: Double, _ y: Double) -> CGPoint {
        CGPoint(x: CGFloat(x) * side, y: side - CGFloat((y - lo) / (hi - lo)) * side)
    }

    private func drag(_ which: Int) -> some Gesture {
        DragGesture(minimumDistance: 0, coordinateSpace: .named("bz"))
            .onChanged { v in
                if !dragging { begin(); dragging = true }
                var p = points.count == 4 ? points : MEase.defaultBezier
                let x = min(1, max(0, Double(v.location.x / side)))
                let y = min(hi, max(lo, lo + Double((side - v.location.y) / side) * (hi - lo)))
                p[which * 2] = x; p[which * 2 + 1] = y
                points = p
            }
            .onEnded { _ in dragging = false }
    }

    var body: some View {
        let p = points.count == 4 ? points : MEase.defaultBezier
        HStack(alignment: .top, spacing: 10) {
            ZStack(alignment: .topLeading) {
                Rectangle().fill(Color.secondary.opacity(0.08))
                Path { q in
                    q.move(to: pt(0, 0)); q.addLine(to: pt(1, 1))
                }.stroke(Color.secondary.opacity(0.35), style: StrokeStyle(lineWidth: 1, dash: [3, 3]))
                Path { q in
                    q.move(to: pt(0, 0)); q.addLine(to: pt(p[0], p[1]))
                    q.move(to: pt(1, 1)); q.addLine(to: pt(p[2], p[3]))
                }.stroke(Color.secondary, lineWidth: 1)
                Path { q in
                    for i in 0...48 {
                        let u = Double(i) / 48
                        let a = pt(u, MEase.bezier(u, p))
                        if i == 0 { q.move(to: a) } else { q.addLine(to: a) }
                    }
                }.stroke(Color.orange, lineWidth: 2)
                ForEach(0..<2, id: \.self) { i in
                    Circle().fill(Color.white).overlay(Circle().stroke(Color.orange, lineWidth: 2))
                        .frame(width: 13, height: 13)
                        .position(pt(p[i * 2], p[i * 2 + 1]))
                        .gesture(drag(i))
                }
            }
            .frame(width: side, height: side)
            .coordinateSpace(name: "bz")
            .clipped()
            VStack(alignment: .leading, spacing: 4) {
                Text(T("Горизонталь — время отрезка, вертикаль — путь. Ручки меняют скорость.")).font(.caption).foregroundColor(.secondary)
                Button(T("Плавно")) { begin(); points = [0.42, 0, 0.58, 1] }.controlSize(.small)
                Button(T("Рывок и торможение")) { begin(); points = [0.1, 0.9, 0.3, 1] }.controlSize(.small)
                Button(T("С перелётом")) { begin(); points = [0.3, 1.5, 0.6, 1] }.controlSize(.small)
            }
        }
    }
}
