// Рисование поверх ячеек: перья, ластик, лассо и трекпад. Набор перьев запоминается.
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

/// Лёгкий слой с тем, что рисуют прямо сейчас: сетка под ним не перерисовывается, поэтому перо не отстаёт
private final class InkLive: NSView {
    var paint: ((CGContext) -> Void)?
    override var isFlipped: Bool { true }
    override var isOpaque: Bool { false }
    override func hitTest(_ p: NSPoint) -> NSView? { nil }
    override func draw(_ dirty: NSRect) { if let cg = NSGraphicsContext.current?.cgContext { paint?(cg) } }
}

/// Прозрачный лист над ячейками: пока в руке перо, мышь попадает сюда, а не в сетку
final class InkDesk: NSView {
    unowned let e: Editor
    private(set) lazy var hand = InkHand(self)
    init(_ e: Editor) {
        self.e = e
        super.init(frame: .zero)
        allowedTouchTypes = [.indirect]        // пальцы на трекпаде: для рисования
    }
    required init?(coder: NSCoder) { fatalError() }
    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }
    /// Точек экрана в одном пункте листа
    var k: CGFloat { max(0.1, CGFloat(e.sheet.zoom) * 4 / 3) }

    override func mouseDown(with ev: NSEvent) { window?.makeFirstResponder(self); hand.down(ev) }
    override func mouseDragged(with ev: NSEvent) { hand.drag(ev) }
    override func mouseUp(with ev: NSEvent) { hand.up() }
    override func rightMouseDown(with ev: NSEvent) {}
    override func scrollWheel(with ev: NSEvent) { if !hand.busy, !hand.glide(ev) { super.scrollWheel(with: ev) } }
    override func magnify(with ev: NSEvent) { if !hand.busy { super.magnify(with: ev); window?.invalidateCursorRects(for: self) } }
    override func touchesBegan(with ev: NSEvent) { hand.touch(ev) }
    override func touchesEnded(with ev: NSEvent) { hand.touch(ev) }
    override func touchesCancelled(with ev: NSEvent) { hand.touch(ev) }
    override func mouseMoved(with ev: NSEvent) { hand.moved(ev); hand.cursor()?.set() }
    override func cursorUpdate(with ev: NSEvent) { hand.cursor()?.set() }
    override func resetCursorRects() { if let c = hand.cursor() { addCursorRect(visibleRect, cursor: c) } }
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach { removeTrackingArea($0) }
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .cursorUpdate, .activeInKeyWindow, .inVisibleRect], owner: self, userInfo: nil))
    }
    override func keyDown(with ev: NSEvent) {
        if ev.modifierFlags.contains(.command) { super.keyDown(with: ev); return }
        if ev.keyCode == 53 { e.tool = nil } else { NSSound.beep() }        // с пером в руке ячейку случайно не изменить
    }
}

final class InkHand {
    static let pen = "ink:pen", rub = "ink:rub", lasso = "ink:lasso", shape = "shape:"      // за shape: идёт имя фигуры
    static func on(_ tool: String?) -> Bool { tool.map { $0.hasPrefix("ink:") || $0.hasPrefix(shape) } ?? false }

    private unowned let v: InkDesk
    private enum Mode { case idle, pen, rub, lasso, shape }
    private var mode = Mode.idle
    private var zero = CGPoint.zero, k: CGFloat = 1             // начало листа на экране и масштаб: у закреплённой части начало своё
    private var pts: [InkPoint] = [], from = CGPoint.zero, path: CGPath?, live: InkLive?
    private var fingers = 0, byPad = false, form = "", even = false
    private var rest: [Int: [InkTrace]] = [:]        // что осталось от рисунков, которых коснулся ластик
    private var box: InkBox { InkBox.shared }

    init(_ v: InkDesk) { self.v = v }
    var busy: Bool { mode != .idle }

    // MARK: Мышь и перо планшета

    /// Место на листе, в пунктах. Линия принадлежит той части листа, где её начали
    private func place(_ ev: NSEvent) -> CGPoint {
        let p = v.convert(ev.locationInWindow, from: nil)
        if !busy { zero = v.e.grid?.origin(at: p, in: v) ?? .zero; k = v.k }
        return CGPoint(x: max(0, (p.x - zero.x) / k), y: max(0, (p.y - zero.y) / k))
    }
    func down(_ ev: NSEvent) {
        if busy { return }                      // линию уже ведут пальцем по трекпаду
        byPad = false
        begin(place(ev), force(ev))
    }
    func drag(_ ev: NSEvent) { if busy { step(place(ev), force(ev), straight: ev.modifierFlags.contains(.shift)) } }
    func up() { finish() }
    func stop() { finish(cancel: true) }
    private func force(_ ev: NSEvent) -> Double { ev.subtype == .tabletPoint ? min(max(Double(ev.pressure), 0.02), 1) : 0.75 }

    private func begin(_ p: CGPoint, _ f: Double) {
        NSEvent.isMouseCoalescingEnabled = false          // нужны все точки, а не только последние перед перерисовкой
        pts = [InkPoint(p, f)]; from = p
        if v.e.tool == InkHand.rub { mode = .rub; rest = [:]; rub(p, p); return }
        mode = v.e.tool == InkHand.lasso ? .lasso : .pen
        if let t = v.e.tool, t.hasPrefix(InkHand.shape) { mode = .shape; form = String(t.dropFirst(InkHand.shape.count)); even = false }
        let l = InkLive(frame: v.bounds)
        l.paint = { [weak self] in self?.paint($0) }
        v.addSubview(l)
        live = l
        path = mode == .pen ? InkKit.outline(InkTrace(pts: pts, brush: box.pen)) : nil
        l.needsDisplay = true
    }

    private func step(_ p: CGPoint, _ f: Double, straight: Bool = false) {
        guard let last = pts.last else { return }
        switch mode {
        case .idle: return
        case .rub:
            rub(last.p, p)
            pts = [InkPoint(p, f)]
        case .shape:
            pts = [InkPoint(from), InkPoint(p)]; even = straight
            live?.needsDisplay = true
        case .pen where straight:
            let a = (atan2(Double(p.y - from.y), Double(p.x - from.x)) / (.pi / 12)).rounded() * .pi / 12, l = hypot(Double(p.x - from.x), Double(p.y - from.y))
            pts = [InkPoint(from), InkPoint(P(max(0, Double(from.x) + l * cos(a)), max(0, Double(from.y) + l * sin(a))))]
            path = InkKit.outline(InkTrace(pts: pts, brush: box.pen))
            live?.needsDisplay = true
        case .pen, .lasso:
            guard hypot(p.x - last.p.x, p.y - last.p.y) > max(0.25, 0.7 / k) else { return }
            pts.append(InkPoint(p, f))
            if mode == .pen { path = InkKit.outline(InkTrace(pts: pts, brush: box.pen)) }
            // Обновляется только место вокруг последних точек
            guard let l = live else { return }
            if mode != .pen { l.needsDisplay = true; return }
            let pad = CGFloat(-box.pen.width - 3), near = InkTrace.bounds([InkTrace(pts: Array(pts.suffix(4)), brush: box.pen)]).insetBy(dx: pad, dy: pad)
            l.setNeedsDisplay(NSRect(x: zero.x + near.minX * k, y: zero.y + near.minY * k, width: near.width * k, height: near.height * k))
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
            let l = rest
            rest = [:]
            if !l.isEmpty { if cancel { v.e.dropErasing(l) } else { v.e.finishErasing(l) } }
        case .lasso where !cancel: v.e.catchAll(list.map { $0.p })
        case .shape where !cancel:
            let f = shapeFrame(list.last?.p ?? from), id = form
            v.e.tool = nil
            v.e.addFigure(id, f)
        default: break
        }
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

    private func rub(_ a: CGPoint, _ b: CGPoint) { v.e.eraseInk(a, b, box.whole ? Double(5 / k) : box.rubber / 2, whole: box.whole, &rest) }

    /// Место фигуры: от нажатия до мыши. Простой щелчок даёт обычный размер, ⇧ — ровную линию или родные пропорции
    private func shapeFrame(_ p0: CGPoint) -> Frame {
        var p = p0
        let line = Shapes.line(form) != nil, z = form == "note" ? CGSize(width: 170, height: 40) : Shapes.size(form), small = hypot(p.x - from.x, p.y - from.y) < 5 / k
        if line {
            if small { p = CGPoint(x: from.x + 110, y: from.y) } else if even {
                let a = (atan2(Double(p.y - from.y), Double(p.x - from.x)) / (.pi / 12)).rounded() * .pi / 12, l = hypot(Double(p.x - from.x), Double(p.y - from.y))
                p = P(Double(from.x) + l * cos(a), Double(from.y) + l * sin(a))
            }
            return Frame(x: Double(min(from.x, p.x)), y: Double(min(from.y, p.y)), w: max(0.03, Double(abs(p.x - from.x))), h: max(0.03, Double(abs(p.y - from.y))), flipH: p.x < from.x, flipV: p.y < from.y)
        }
        if small { return Frame(x: Double(from.x), y: Double(from.y), w: Double(z.width), h: Double(z.height)) }
        var w = abs(p.x - from.x), h = abs(p.y - from.y)
        if even { let k = max(w / z.width, h / z.height); w = z.width * k; h = z.height * k }
        w = max(4, w); h = max(4, h)
        return Frame(x: Double(p.x < from.x ? from.x - w : from.x), y: Double(p.y < from.y ? from.y - h : from.y), w: Double(w), h: Double(h))
    }
    private func paint(_ cg: CGContext) {
        cg.translateBy(x: zero.x, y: zero.y); cg.scaleBy(x: k, y: k)
        if mode == .pen, let p = path { InkKit.paint(cg, p, box.pen, alone: true); return }
        if mode == .shape {
            guard pts.count > 1, let q = pts.last?.p else { return }
            let f = shapeFrame(q)
            cg.saveGState()
            cg.concatenate(f.transform(flip: true)); cg.translateBy(x: CGFloat(f.x), y: CGFloat(f.y)); cg.setAlpha(0.75)
            Figure(Figure.fresh(form, f.w, f.h), nil, v.e.book.styles).draw(cg, f.w, f.h)
            cg.restoreGState()
            return
        }
        guard mode == .lasso, pts.count > 1 else { return }
        let u = 1 / k
        cg.addLines(between: pts.map { $0.p })
        cg.closePath()
        cg.setFillColor(Tint.violetNS.withAlphaComponent(0.10).cgColor); cg.fillPath()
        cg.addLines(between: pts.map { $0.p })
        cg.setStrokeColor(Tint.violetNS.cgColor); cg.setLineWidth(1.5 * u); cg.setLineDash(phase: 0, lengths: [5 * u, 4 * u]); cg.strokePath()
    }

    // MARK: Трекпад

    private var padOn: Bool { box.pad && v.e.tool == InkHand.pen }

    /// Один палец рисует, два — двигают перо
    func touch(_ ev: NSEvent) {
        guard padOn else { fingers = 0; return }
        fingers = ev.touches(matching: .touching, in: v).count
        guard byPad, busy, fingers != 1 else { return }
        let l = InkShape.length(pts.map { $0.p }) * Double(k)
        finish(cancel: l < 3 || (fingers > 1 && l < 12))      // касание перед жестом двумя пальцами — не штрих
    }
    func moved(_ ev: NSEvent) {
        guard padOn, fingers == 1 else { return }
        if busy { step(place(ev), 0.75, straight: ev.modifierFlags.contains(.shift)) } else { byPad = true; begin(place(ev), 0.75) }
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
        case InkHand.lasso: return .crosshair
        case let t where t.hasPrefix(InkHand.shape): return .crosshair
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
