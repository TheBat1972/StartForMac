// Рисование на слайде: перья, ластик, лассо и трекпад. Набор перьев запоминается.
import AppKit
import SwiftUI

final class InkBox: ObservableObject {
    static let shared = InkBox()
    private static let first = [InkBrush(look: .pen, hex: "000000", width: 2), InkBrush(look: .pen, hex: "E02B20", width: 2.5), InkBrush(look: .galaxy, hex: "3A6EA5", width: 6),
                                InkBrush(look: .pencil, hex: "555B63", width: 3), InkBrush(look: .marker, hex: "FFF200", width: 18)]
    @Published var pens: [InkBrush] { didSet { if let d = try? JSONEncoder().encode(pens) { UserDefaults.standard.set(d, forKey: "inkPens") } } }
    @Published var now: Int { didSet { UserDefaults.standard.set(now, forKey: "inkPen") } }
    @Published var whole: Bool { didSet { UserDefaults.standard.set(!whole, forKey: "inkParts") } }     // ластик убирает линию целиком
    @Published var rubber: Double { didSet { UserDefaults.standard.set(rubber, forKey: "inkRubber") } }
    @Published var shapes = Habit.flag("ink.shapes", false) { didSet { Habit.set("ink.shapes", shapes) } }   // нарисованное сразу становится фигурой
    @Published var pad = false                 // рисование пальцем по трекпаду

    private init() {
        let u = UserDefaults.standard
        let saved = u.data(forKey: "inkPens").flatMap { try? JSONDecoder().decode([InkBrush].self, from: $0) } ?? []
        pens = saved.isEmpty ? InkBox.first : saved
        now = u.integer(forKey: "inkPen")
        whole = !u.bool(forKey: "inkParts")
        rubber = u.object(forKey: "inkRubber") as? Double ?? 14
    }
    var pen: InkBrush { pens.indices.contains(now) ? pens[now] : (pens.first ?? InkBrush()) }
}

/// Лёгкий слой с тем, что рисуют прямо сейчас: слайд под ним не перерисовывается, поэтому перо не отстаёт
private final class InkLive: NSView {
    var paint: ((CGContext) -> Void)?
    override var isFlipped: Bool { true }
    override var isOpaque: Bool { false }
    override func hitTest(_ p: NSPoint) -> NSView? { nil }
    override func draw(_ dirty: NSRect) {
        guard let cg = NSGraphicsContext.current?.cgContext else { return }
        cg.translateBy(x: CanvasView.margin - frame.minX, y: CanvasView.margin - frame.minY)
        paint?(cg)
    }
}

final class InkHand {
    static let pen = "ink:pen", rub = "ink:rub", lasso = "ink:lasso", way = "ink:way"      // way — путь перемещения для анимации
    static func on(_ tool: String?) -> Bool { tool?.hasPrefix("ink:") ?? false }

    private unowned let v: CanvasView
    private enum Mode { case idle, pen, rub, lasso, way }
    private var mode = Mode.idle
    private var pts: [InkPoint] = [], from = CGPoint.zero, path: CGPath?, live: InkLive?
    private var changed = false, fingers = 0, byPad = false
    private var box: InkBox { InkBox.shared }

    init(_ v: CanvasView) { self.v = v }
    var busy: Bool { mode != .idle }

    // MARK: Мышь и перо планшета

    func down(_ ev: NSEvent) -> Bool {
        guard InkHand.on(v.e.tool) else { return false }
        if busy { return true }                 // линию уже ведут пальцем по трекпаду
        byPad = false
        begin(v.toSlide(ev), force(ev))
        return true
    }
    func drag(_ ev: NSEvent) { step(v.toSlide(ev), force(ev), straight: ev.modifierFlags.contains(.shift)) }
    func up(_ ev: NSEvent) { finish() }
    private func force(_ ev: NSEvent) -> Double { ev.subtype == .tabletPoint ? min(max(Double(ev.pressure), 0.02), 1) : 0.75 }

    private func begin(_ p: CGPoint, _ f: Double) {
        NSEvent.isMouseCoalescingEnabled = false          // нужны все точки, а не только последние перед перерисовкой
        pts = [InkPoint(p, f)]; from = p; changed = false
        switch v.e.tool ?? "" {
        case InkHand.rub:
            mode = .rub
            Ink.rubbed = []
            v.e.merging = "ink-" + UUID().uuidString      // весь путь ластика — одна отмена
            rub(p, p)
            return
        case InkHand.lasso: mode = .lasso
        case InkHand.way: mode = .way
        default: mode = .pen
        }
        let l = InkLive(frame: v.visibleRect)
        l.paint = { [weak self] in self?.paint($0) }
        v.addSubview(l)
        live = l
        path = mode == .pen ? Ink.outline(InkTrace(pts: pts, brush: box.pen)) : nil
        l.needsDisplay = true
    }

    private func step(_ p: CGPoint, _ f: Double, straight: Bool = false) {
        guard let last = pts.last else { return }
        switch mode {
        case .idle: return
        case .rub:
            rub(last.p, p)
            pts = [InkPoint(p, f)]
        case .pen where straight:
            let a = (atan2(Double(p.y - from.y), Double(p.x - from.x)) / (.pi / 12)).rounded() * .pi / 12, l = hypot(Double(p.x - from.x), Double(p.y - from.y))
            pts = [InkPoint(from), InkPoint(P(Double(from.x) + l * cos(a), Double(from.y) + l * sin(a)))]
            path = Ink.outline(InkTrace(pts: pts, brush: box.pen))
            live?.needsDisplay = true
        case .pen, .lasso, .way:
            guard hypot(p.x - last.p.x, p.y - last.p.y) > max(0.25, 0.7 / v.k) else { return }
            pts.append(InkPoint(p, f))
            if mode == .pen { path = Ink.outline(InkTrace(pts: pts, brush: box.pen)) }
            // Обновляется только место вокруг последних точек
            guard let l = live else { return }
            if mode != .pen { l.needsDisplay = true; return }
            let near = InkTrace.bounds([InkTrace(pts: Array(pts.suffix(4)), brush: box.pen)]).insetBy(dx: CGFloat(-box.pen.width - 3), dy: CGFloat(-box.pen.width - 3))
            l.setNeedsDisplay(near.offsetBy(dx: CanvasView.margin - l.frame.minX, dy: CanvasView.margin - l.frame.minY))
        }
    }

    private func finish(cancel: Bool = false) {
        guard busy else { return }
        NSEvent.isMouseCoalescingEnabled = true
        let was = mode, list = pts
        mode = .idle; pts = []; path = nil
        live?.removeFromSuperview(); live = nil
        switch was {
        case .pen where !cancel:
            let t = InkTrace(pts: smooth(list), brush: box.pen)
            if !(box.shapes && v.e.addShape(from: t)) { v.e.addInk([t]) }
        case .rub:
            if changed { v.e.finishErasing() }
            v.e.merging = nil
        case .lasso where !cancel: catchAll(list.map { $0.p })
        case .way: v.e.tool = nil; v.e.addAnimPath(smooth(list).map { $0.p })
        default: break
        }
        v.needsDisplay = true
    }

    /// Убирает дрожание руки, концы линии остаются на месте
    private func smooth(_ p: [InkPoint]) -> [InkPoint] {
        guard p.count > 4 else { return p }
        var o = p
        for i in 1..<(p.count - 1) {
            o[i].x = p[i].x * 0.5 + (p[i - 1].x + p[i + 1].x) * 0.25
            o[i].y = p[i].y * 0.5 + (p[i - 1].y + p[i + 1].y) * 0.25
            o[i].f = p[i].f * 0.5 + (p[i - 1].f + p[i + 1].f) * 0.25
        }
        return o
    }

    private func rub(_ a: CGPoint, _ b: CGPoint) {
        if v.e.eraseInk(a, b, box.whole ? Double(5 / v.k) : box.rubber / 2, whole: box.whole) { changed = true }
    }

    private func paint(_ cg: CGContext) {
        if mode == .pen, let p = path { Ink.paint(cg, p, box.pen, alone: true); return }
        guard pts.count > 1 else { return }
        let u = 1 / v.k
        if mode == .way {
            cg.addLines(between: pts.map { $0.p })
            cg.setStrokeColor(Tint.blueNS.cgColor); cg.setLineWidth(3 * u); cg.setLineCap(.round); cg.setLineJoin(.round); cg.strokePath()
            return
        }
        guard mode == .lasso else { return }
        cg.addLines(between: pts.map { $0.p })
        cg.closePath()
        cg.setFillColor(Tint.violetNS.withAlphaComponent(0.10).cgColor); cg.fillPath()
        cg.addLines(between: pts.map { $0.p })
        cg.setStrokeColor(Tint.violetNS.cgColor); cg.setLineWidth(1.5 * u); cg.setLineDash(phase: 0, lengths: [5 * u, 4 * u]); cg.strokePath()
    }

    /// Лассо: рисунок выбран, если внутри большая часть линий, остальное — если внутри целиком
    private func catchAll(_ p: [CGPoint]) {
        guard p.count > 3, let r = v.e.renderer else { return }
        let area = CGMutablePath()
        area.addLines(between: p); area.closeSubpath()
        var s = Set<Int>()
        for i in (v.e.spTree?.kids ?? []).indices {
            if let t = v.e.inkTraces(i) {
                let all = t.flatMap { $0.pts }
                if all.filter({ area.contains($0.p) }).count * 10 >= all.count * 6 { s.insert(i) }
            } else if let f = r.topFrame(i) {
                let b = f.rect, m = f.transform(flip: false)
                let c = [CGPoint(x: b.minX, y: b.minY), CGPoint(x: b.maxX, y: b.minY), CGPoint(x: b.maxX, y: b.maxY), CGPoint(x: b.minX, y: b.maxY)]
                if c.allSatisfy({ area.contains($0.applying(m)) }) { s.insert(i) }
            }
        }
        guard !s.isEmpty else { return }
        v.e.tool = nil                          // выбранное сразу можно двигать
        v.e.selection = s
    }

    // MARK: Трекпад

    private var padOn: Bool { box.pad && v.e.tool == InkHand.pen }

    /// Один палец рисует, два — двигают перо
    func touch(_ ev: NSEvent) {
        guard padOn else { fingers = 0; return }
        fingers = ev.touches(matching: .touching, in: v).count
        guard byPad, busy, fingers != 1 else { return }
        let l = InkShape.length(pts.map { $0.p }) * Double(v.k)
        finish(cancel: l < 3 || (fingers > 1 && l < 12))      // касание перед жестом двумя пальцами — не штрих
    }
    func moved(_ ev: NSEvent) {
        guard padOn, fingers == 1 else { return }
        if busy { step(v.toSlide(ev), 0.75, straight: ev.modifierFlags.contains(.shift)) } else { byPad = true; begin(v.toSlide(ev), 0.75) }
    }
    func glide(_ ev: NSEvent) -> Bool {
        guard padOn, ev.hasPreciseScrollingDeltas, !ev.modifierFlags.contains(.command) else { return false }
        guard ev.momentumPhase.isEmpty, let at = CGEvent(source: nil)?.location else { return true }
        let s: CGFloat = ev.isDirectionInvertedFromDevice ? 1.6 : -1.6
        CGWarpMouseCursorPosition(CGPoint(x: at.x + ev.scrollingDeltaX * s, y: at.y + ev.scrollingDeltaY * s))
        CGAssociateMouseAndMouseCursorPosition(1)
        return true
    }

    // MARK: Указатель

    private static var cursors: [String: NSCursor] = [:]
    func cursor() -> NSCursor? {
        switch v.e.tool ?? "" {
        case InkHand.lasso, InkHand.way: return .crosshair
        case InkHand.pen:
            let b = box.pen
            return dot(b.nib, b.look.own ? NSColor.systemPurple : (RGBA(hex: b.hex) ?? .black).ns, b.look == .marker)
        case InkHand.rub: return box.whole ? dot(CGSize(width: 12 / v.k, height: 12 / v.k), .white, false) : dot(CGSize(width: box.rubber, height: box.rubber), .white, false)
        default: return nil
        }
    }
    /// Кружок в натуральную толщину пера
    private func dot(_ z: CGSize, _ c: NSColor, _ flat: Bool) -> NSCursor {
        let w = min(max(z.width * v.k, 3), 90), h = min(max(z.height * v.k, 3), 90)
        let key = "\(Int(w * 2)) \(Int(h * 2)) \(c.usingColorSpace(.sRGB)?.description ?? "") \(flat)"
        if let k = InkHand.cursors[key] { return k }
        if InkHand.cursors.count > 60 { InkHand.cursors = [:] }
        let size = NSSize(width: w + 6, height: h + 6)
        let img = NSImage(size: size, flipped: false) { b in
            let r = b.insetBy(dx: 3, dy: 3), p = flat ? NSBezierPath(rect: r) : NSBezierPath(ovalIn: r)
            c.withAlphaComponent(0.85).setFill(); p.fill()
            NSColor.white.setStroke(); p.lineWidth = 2.5; p.stroke()
            NSColor(white: 0.25, alpha: 1).setStroke(); p.lineWidth = 1; p.stroke()
            return true
        }
        let k = NSCursor(image: img, hotSpot: NSPoint(x: size.width / 2, y: size.height / 2))
        InkHand.cursors[key] = k
        return k
    }
}
