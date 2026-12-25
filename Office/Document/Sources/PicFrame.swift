// Рамка выбранного рисунка: размер, поворот, перетаскивание с направляющими, стрелки.
import AppKit

/// Направляющие видны, только пока рисунок тянут
final class GuideView: NSView {
    var lines: [(a: NSPoint, b: NSPoint, gap: Bool)] = [] { didSet { needsDisplay = true } }
    override var isFlipped: Bool { true }
    override func hitTest(_ p: NSPoint) -> NSView? { nil }
    override func draw(_ d: NSRect) {
        let k = max(0.2, enclosingScrollView?.magnification ?? 1)
        for l in lines {
            let p = NSBezierPath()
            p.move(to: l.a); p.line(to: l.b)
            p.lineWidth = 1 / k
            if l.gap {
                // Одинаковые промежутки: отрезок с засечками
                let across = abs(l.a.y - l.b.y) < 0.5, t = 4 / k
                for q in [l.a, l.b] { p.move(to: NSPoint(x: q.x - (across ? 0 : t), y: q.y - (across ? t : 0))); p.line(to: NSPoint(x: q.x + (across ? 0 : t), y: q.y + (across ? t : 0))) }
                Tint.pinkNS.setStroke()
            } else { Tint.orangeNS.setStroke() }
            p.stroke()
        }
    }
}

/// Углы сохраняют пропорции (с ⇧ — нет), стороны растягивают, кружок сверху поворачивает
final class PicFrame: NSView, NSUserInterfaceValidations {
    private weak var e: Editor?
    private var body = NSRect.zero, angle = 0.0        // рисунок до поворота в координатах поля с листами
    private var free = false, locked = false           // стоит на листе; заблокирован
    private var art: NSImage?, ghost = false           // ghost — растягивается рисунок в строке: показать его поверх
    private var busy = false, waiting = false, tip: String?
    private let guides = GuideView()
    /// Рамка таблицы: ручка в углу и ширина. whole — таблица выбрана целиком, как объект
    private var tab: (uid: Int?, table: DTable?)?, whole = false
    private var math = false                           // формула: только углы, меняется размер букв
    private var still = false                          // диаграмма не поворачивается
    private var note = false                           // внутри текст: рамка берётся за край, а щелчок внутри ставит курсор
    init(_ e: Editor) { self.e = e; super.init(frame: .zero); isHidden = true }
    required init?(coder: NSCoder) { fatalError() }
    override var isFlipped: Bool { true }

    private var k: CGFloat { max(0.2, enclosingScrollView?.magnification ?? 1) }
    private var pad: CGFloat { 32 / k }

    func placeSoon() {
        guard !waiting else { return }
        waiting = true
        DispatchQueue.main.async { [weak self] in self?.waiting = false; self?.placeNow() }
    }
    func placeNow() {
        guard let e = e, !busy, let pages = e.pages else { return }
        if e.tool != nil || !e.many.isEmpty { if !isHidden { isHidden = true }; return }
        note = false; math = false
        if let s = e.spot ?? (e.pictureBox == nil ? e.noteSpot : nil), pages.sheets.indices.contains(s.sheet) {
            let f = pages.sheets[s.sheet].frame
            math = s.box.math != nil; note = s.box.note != nil && !math; still = s.box.chart
            if math { art = (s.box.note?.story.store.at(.attachment, 0) as NSTextAttachment?)?.image }
            body = s.rect.offsetBy(dx: f.minX, dy: f.minY); angle = s.place.angle; free = true; locked = s.place.locked
            tab = s.box.table.map { (uid: s.box.uid, table: $0.table) }; whole = true
        } else if e.picked == nil, let s = e.pictureSpot(), let n = e.pictureBox?.node {
            still = Chart.link(n) != nil
            let r = pages.convert(s.rect, from: s.view), p = Place.read(n)
            angle = (n.descend("xfrm")?.dbl("rot") ?? 0) / 60000
            // В строке стоит прямоугольник вокруг повёрнутого рисунка, а рамка — по самому рисунку
            let z = Art.size(n) ?? r.size, b = Place.bound(Double(z.width), Double(z.height), angle), q = CGFloat(min(1, Double(r.width) / max(1, b.0)))
            body = NSRect(x: r.midX - z.width * q / 2, y: r.midY - z.height * q / 2, width: z.width * q, height: z.height * q)
            free = false; locked = p.locked || Place.isLocked(n); art = s.image; tab = nil
        } else if e.picked == nil, let s = e.formulaSpot {
            body = pages.convert(s.rect, from: s.view); math = true; still = true
            angle = 0; free = false; locked = false; art = s.image; tab = nil
        } else if e.picked == nil, let g = e.grip() {
            body = g.rect; angle = 0; free = false; locked = false; tab = (uid: g.uid, table: g.table); whole = false
        } else { if !isHidden { isHidden = true }; return }
        if superview !== pages || pages.subviews.last !== self {
            let focused = window != nil && window?.firstResponder === self
            pages.addSubview(self, positioned: .above, relativeTo: nil)
            if focused { window?.makeFirstResponder(self) }
        }
        isHidden = false
        show()
    }
    private func show() {
        let f = Place.hull(body, angle).insetBy(dx: -pad, dy: -pad)
        if frame != f { frame = f }
        needsDisplay = true
        window?.invalidateCursorRects(for: self)
    }

    // MARK: Ручки

    private static let signs: [(x: CGFloat, y: CGFloat)] = [(-1, -1), (0, -1), (1, -1), (1, 0), (1, 1), (0, 1), (-1, 1), (-1, 0)]
    private static let knob = 8, inside = 9, grab = 10
    private var c: CGFloat { CGFloat(cos(angle * .pi / 180)) }
    private var s: CGFloat { CGFloat(sin(angle * .pi / 180)) }
    /// От середины рисунка → на лист и обратно
    private func out(_ x: CGFloat, _ y: CGFloat) -> NSPoint { NSPoint(x: body.midX + x * c - y * s, y: body.midY + x * s + y * c) }
    private func into(_ dx: CGFloat, _ dy: CGFloat) -> NSPoint { NSPoint(x: dx * c + dy * s, y: -dx * s + dy * c) }
    private func center(_ i: Int) -> NSPoint {
        if i == PicFrame.grab { return NSPoint(x: body.minX - 14 / k, y: body.minY - 14 / k) }
        if i == PicFrame.knob { return out(0, -body.height / 2 - 22 / k) }
        return out(PicFrame.signs[i].x * body.width / 2, PicFrame.signs[i].y * body.height / 2)
    }
    private func handle(_ p: NSPoint) -> Int? {
        if tab != nil {
            let q = center(PicFrame.grab), w = center(3)
            if abs(p.x - q.x) <= 11 / k, abs(p.y - q.y) <= 11 / k { return PicFrame.grab }
            if abs(p.x - w.x) <= 6 / k, abs(p.y - w.y) <= 8 / k { return 3 }
            return whole && body.contains(p) ? PicFrame.inside : nil
        }
        if !locked {
            for i in [0, 2, 4, 6, 1, 3, 5, 7, PicFrame.knob] where !(still && i == PicFrame.knob) && !(math && i % 2 == 1) { let q = center(i); if abs(p.x - q.x) <= 7.5 / k, abs(p.y - q.y) <= 7.5 / k { return i } }
        }
        if note {
            let r = body.insetBy(dx: 3 / k, dy: 3 / k)
            return FloatView.inside(p, body.insetBy(dx: -5 / k, dy: -5 / k), angle) && (r.isNull || !FloatView.inside(p, r, angle)) ? PicFrame.inside : nil
        }
        return free && FloatView.inside(p, body, angle) ? PicFrame.inside : nil
    }
    private func cursor(_ i: Int) -> NSCursor {
        if i == PicFrame.knob { return .crosshair }
        if i == PicFrame.grab { return .openHand }
        if i == PicFrame.inside { return locked ? .arrow : .openHand }
        // Ручка повёрнута вместе с рисунком — стрелка тоже
        let base: Double = [45, 90, 135, 0, 45, 90, 135, 0][i]
        let a: Double = (base + angle + 360).truncatingRemainder(dividingBy: 180), step = Int((a / 45).rounded()) % 4
        switch step { case 0: return .resizeLeftRight; case 1: return PicFrame.down; case 2: return .resizeUpDown; default: return PicFrame.up }
    }
    private static let down = diagonal(45), up = diagonal(-45)
    private static func diagonal(_ a: CGFloat) -> NSCursor {
        let i = NSImage(size: NSSize(width: 24, height: 24), flipped: false) { b in
            guard let cg = NSGraphicsContext.current?.cgContext else { return false }
            cg.translateBy(x: b.midX, y: b.midY); cg.rotate(by: -a * .pi / 180)
            let p = NSBezierPath()
            for s in [CGFloat(1), -1] {
                p.move(to: NSPoint(x: 0, y: 0)); p.line(to: NSPoint(x: 8 * s, y: 0))
                p.move(to: NSPoint(x: 4.5 * s, y: 3.5)); p.line(to: NSPoint(x: 8 * s, y: 0)); p.line(to: NSPoint(x: 4.5 * s, y: -3.5))
            }
            p.lineCapStyle = .round; p.lineJoinStyle = .round
            p.lineWidth = 4.5; NSColor.white.setStroke(); p.stroke()
            p.lineWidth = 2; NSColor.black.setStroke(); p.stroke()
            return true
        }
        return NSCursor(image: i, hotSpot: NSPoint(x: 12, y: 12))
    }
    /// Курсор над рамкой; текст под ней спрашивает об этом, чтобы не ставить свой
    func cursor(at p: NSPoint) -> NSCursor? {
        guard !isHidden, let v = superview else { return nil }
        return handle(v.convert(p, from: nil)).map { cursor($0) }
    }
    override func hitTest(_ p: NSPoint) -> NSView? { isHidden || handle(p) == nil ? nil : self }
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach { removeTrackingArea($0) }
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .activeInKeyWindow, .inVisibleRect], owner: self, userInfo: nil))
    }
    override func mouseMoved(with ev: NSEvent) { cursor(at: ev.locationInWindow)?.set() }

    // MARK: Рисование

    override func draw(_ d: NSRect) {
        guard let g = NSGraphicsContext.current?.cgContext else { return }
        if tab != nil { drawTable(); hint(); return }
        g.saveGState()
        g.translateBy(x: bounds.midX, y: bounds.midY); g.rotate(by: CGFloat(angle * .pi / 180))
        let r = NSRect(x: -body.width / 2, y: -body.height / 2, width: body.width, height: body.height)
        if ghost, angle == 0 { art?.draw(in: r, from: .zero, operation: .sourceOver, fraction: 0.8, respectFlipped: true, hints: nil) }
        let ink = locked ? Tint.grayNS : Tint.orangeNS
        let line = NSBezierPath(rect: r)
        if !locked, !still { line.move(to: NSPoint(x: 0, y: r.minY)); line.line(to: NSPoint(x: 0, y: r.minY - 22 / k)) }
        line.lineWidth = 1.25 / k; ink.setStroke(); line.stroke()
        func dot(_ x: CGFloat, _ y: CGFloat, _ z: CGFloat, _ fill: NSColor) {
            let o = NSBezierPath(ovalIn: NSRect(x: x - z / 2, y: y - z / 2, width: z, height: z))
            fill.setFill(); o.fill(); o.lineWidth = 1.5 / k; ink.setStroke(); o.stroke()
        }
        if locked {
            // Крестики вместо ручек, как в Pages
            let x = NSBezierPath(), t = 3.5 / k
            for q in PicFrame.signs {
                let p = NSPoint(x: q.x * r.width / 2, y: q.y * r.height / 2)
                x.move(to: NSPoint(x: p.x - t, y: p.y - t)); x.line(to: NSPoint(x: p.x + t, y: p.y + t)); x.move(to: NSPoint(x: p.x + t, y: p.y - t)); x.line(to: NSPoint(x: p.x - t, y: p.y + t))
            }
            x.lineWidth = 3.5 / k; NSColor.white.setStroke(); x.stroke(); x.lineWidth = 1.5 / k; ink.setStroke(); x.stroke()
        } else {
            for q in PicFrame.signs where !math || (q.x != 0 && q.y != 0) { dot(q.x * r.width / 2, q.y * r.height / 2, 9 / k, .white) }
            if !still { dot(0, r.minY - 22 / k, 10 / k, ink) }
        }
        g.restoreGState()
        hint()
    }
    /// Таблица: ручка со стрелками в углу, кружок ширины справа, рамка — только когда она в руке или выбрана целиком
    private func drawTable() {
        func local(_ p: NSPoint) -> NSPoint { NSPoint(x: p.x - frame.minX, y: p.y - frame.minY) }
        let r = body.offsetBy(dx: -frame.minX, dy: -frame.minY)
        if whole || busy {
            let l = NSBezierPath(rect: r.insetBy(dx: -2 / k, dy: -2 / k))
            l.lineWidth = 1.5 / k; Tint.tealNS.setStroke(); l.stroke()
        }
        let c = local(center(PicFrame.grab)), z = 20 / k, b = NSRect(x: c.x - z / 2, y: c.y - z / 2, width: z, height: z)
        let o = NSBezierPath(roundedRect: b, xRadius: 5 / k, yRadius: 5 / k)
        (whole || busy ? Tint.tealNS : NSColor.white).setFill(); o.fill()
        o.lineWidth = 1 / k; Tint.tealNS.setStroke(); o.stroke()
        let a = NSBezierPath(), n = 6 / k, t = 2.2 / k
        for (x, y) in [(CGFloat(1), CGFloat(0)), (-1, 0), (0, 1), (0, -1)] {
            let e = NSPoint(x: c.x + x * n, y: c.y + y * n)
            a.move(to: c); a.line(to: e)
            a.move(to: NSPoint(x: e.x - x * t - y * t, y: e.y - y * t - x * t)); a.line(to: e); a.line(to: NSPoint(x: e.x - x * t + y * t, y: e.y - y * t + x * t))
        }
        a.lineWidth = 1.4 / k; a.lineCapStyle = .round; a.lineJoinStyle = .round
        (whole || busy ? NSColor.white : Tint.tealNS).setStroke(); a.stroke()
        let w = local(center(3)), d = NSBezierPath(ovalIn: NSRect(x: w.x - 4.5 / k, y: w.y - 4.5 / k, width: 9 / k, height: 9 / k))
        NSColor.white.setFill(); d.fill(); d.lineWidth = 1.5 / k; Tint.tealNS.setStroke(); d.stroke()
    }
    private func hint() {
        guard let t = tip else { return }
        let a = NSAttributedString(string: t, attributes: [.font: NSFont.monospacedDigitSystemFont(ofSize: 11 / k, weight: .semibold), .foregroundColor: NSColor.white]), z = a.size()
        let b = NSRect(x: bounds.midX - z.width / 2 - 6 / k, y: bounds.midY - z.height / 2 - 3 / k, width: z.width + 12 / k, height: z.height + 6 / k)
        NSColor.black.withAlphaComponent(0.65).setFill(); NSBezierPath(roundedRect: b, xRadius: 5 / k, yRadius: 5 / k).fill()
        a.draw(at: NSPoint(x: b.minX + 6 / k, y: b.minY + 3 / k))
    }
    private func cm(_ a: CGFloat, _ b: CGFloat, _ mid: String) -> String {
        let t = String(format: "%.1f", Double(a) * 2.54 / 72) + mid + String(format: "%.1f ", Double(b) * 2.54 / 72)
        return (Loc.english ? t : t.replacingOccurrences(of: ".", with: ",")) + T("см")
    }

    // MARK: Мышь

    override func menu(for ev: NSEvent) -> NSMenu? { if note, let e = e, e.picked == nil, let s = e.noteSpot { e.pick(s.box.uid) }; return free ? e?.pictureMenu() : nil }
    override func mouseDown(with ev: NSEvent) {
        guard let e = e, let v = superview, let h = handle(v.convert(ev.locationInWindow, from: nil)) else { return }
        if tab != nil { if h == PicFrame.grab { take(ev) } else if h == 3 { widen(ev) } else if ev.clickCount == 2 { e.unpick(); e.focusText(); e.toText(typed: true) } else { move(ev) }; return }
        if note || math, e.picked == nil, let s = e.noteSpot { e.pick(s.box.uid) }
        if free { window?.makeFirstResponder(self) }
        if ev.clickCount == 2 { if math { if !locked { DispatchQueue.main.async { e.editFormula() } } } else if !locked, e.pictureBox != nil { e.adjustPicture() } else if e.writable { e.writeInto() }; return }
        if h == PicFrame.inside { move(ev) } else if h == PicFrame.knob { turn(ev) } else { stretch(ev, h) }
    }
    /// Живое обтекание: текст перестраивается, пока рисунок ещё в руке
    private func hold(_ sheet: Int) {
        guard let e = e, let id = e.picked, let pages = e.pages, pages.sheets.indices.contains(sheet) else { return }
        let f = pages.sheets[sheet].frame
        pages.hold = FHold(uid: id, sheet: sheet, rect: body.offsetBy(dx: -f.minX, dy: -f.minY), angle: angle)
        pages.settleFloats()
    }
    private func nearest(_ r: NSRect) -> Int {
        guard let l = e?.pages.sheets else { return 0 }
        return l.indices.min { abs(l[$0].frame.midY - r.midY) < abs(l[$1].frame.midY - r.midY) } ?? 0
    }
    /// Конец движения: одна запись в отмене на всё перетаскивание. Esc возвращает как было
    private func finish(_ moved: Bool, _ was: (NSRect, Double), _ name: String) {
        guides.removeFromSuperview()
        tip = nil; ghost = false; busy = false
        guard let e = e, let pages = e.pages else { return }
        let to = (body, angle), i = pages.hold?.sheet ?? 0
        pages.hold = nil
        if moved, free, let s = e.spot, pages.sheets.indices.contains(i) {
            let f = pages.sheets[i].frame
            if math, abs(to.0.width - was.0.width) > 0.5 { e.scaleMath(Double(to.0.width / max(1, was.0.width)), to.0.offsetBy(dx: -f.minX, dy: -f.minY)) } else { e.land(name, s, sheet: i, rect: to.0.offsetBy(dx: -f.minX, dy: -f.minY), angle: to.1) }
        } else if moved, !free {
            if math { e.size(Double((CGFloat(e.formulaSize) * to.0.width / max(1, was.0.width) * 2).rounded() / 2)) } else if to.1 != was.1 { e.setAngle(to.1) } else { e.resizePicture(Double(to.0.width), Double(to.0.height)) }
        } else { body = was.0; angle = was.1 }
        pages.settleFloats()
        placeNow()
    }
    /// Прокрутка при перетаскивании начинается заранее, пока до края окна ещё есть место, и ускоряется к самому краю.
    /// Взяли объект уже у края — лист стоит, пока рука не пошла в эту сторону
    private func creep(_ p: NSPoint, _ start: NSPoint) -> Bool {
        guard let v = superview, let sv = v.enclosingScrollView else { return false }
        let c = sv.contentView, b = c.bounds, q = c.convert(p, from: nil), s = c.convert(start, from: nil)
        func step(_ at: CGFloat, _ from: CGFloat, _ lo: CGFloat, _ hi: CGFloat, _ most: CGFloat) -> CGFloat {
            let zone: CGFloat = min(most / k, (hi - lo) / 4), go: CGFloat = 4 / k
            guard zone > 1 else { return 0 }
            func speed(_ deep: CGFloat) -> CGFloat { let t: CGFloat = min(1.4, deep / zone); return (2 + 24 * t * t) / k }
            if at > hi - zone, at > from + go { return speed(at - hi + zone) }
            if at < lo + zone, at < from - go { return -speed(lo + zone - at) }
            return 0
        }
        var to = b
        to.origin.x += step(q.x, s.x, b.minX, b.maxX, 60)
        to.origin.y += step(q.y, s.y, b.minY, b.maxY, 150)
        let o = c.constrainBoundsRect(to).origin
        guard abs(o.x - b.minX) > 0.1 || abs(o.y - b.minY) > 0.1 else { return false }
        c.scroll(to: o)
        sv.reflectScrolledClipView(c)
        return true
    }
    /// Общий цикл: step получает место мыши в координатах листов. nil в ответ — отменено клавишей Esc
    private func loop(_ ev: NSEvent, scroll: Bool, _ step: (NSPoint, NSEvent.ModifierFlags) -> Void) -> Bool {
        guard let w = window, let v = superview else { return false }
        let start = ev.locationInWindow
        var moved = false, last: NSEvent?
        busy = true
        if scroll { NSEvent.startPeriodicEvents(afterDelay: 0.1, withPeriod: 0.04) }
        defer { if scroll { NSEvent.stopPeriodicEvents() } }
        while let x = w.nextEvent(matching: [.leftMouseDragged, .leftMouseUp, .keyDown, .flagsChanged, .periodic]) {
            if x.type == .leftMouseUp { break }
            if x.type == .keyDown { if x.keyCode == 53 { return false }; continue }
            if x.type == .leftMouseDragged { last = x }
            guard let d = last else { continue }
            if !moved, hypot(d.locationInWindow.x - start.x, d.locationInWindow.y - start.y) < 3 { continue }
            if x.type == .periodic { if !creep(d.locationInWindow, start) { continue } }
            moved = true
            step(v.convert(d.locationInWindow, from: nil), x.type == .periodic ? d.modifierFlags : x.modifierFlags)
            show(); displayIfNeeded()
        }
        return moved
    }

    /// Ручка таблицы: щелчок выбирает её целиком, потянули — таблица едет. Из текста она при этом выходит сама
    private func take(_ ev: NSEvent) {
        guard let e = e, let w = window, let t = tab else { return }
        if let id = t.uid { e.pick(id); move(ev); return }
        while let x = w.nextEvent(matching: [.leftMouseDragged, .leftMouseUp]) {
            if x.type == .leftMouseUp { if let d = t.table { e.takeTable(d) }; return }
            if hypot(x.locationInWindow.x - ev.locationInWindow.x, x.locationInWindow.y - ev.locationInWindow.y) < 5 { continue }
            let c = NSPoint(x: body.midX, y: body.midY)
            if e.tableFromLine(t.table) != nil { move(ev, from: c) }
            return
        }
    }
    private func widen(_ ev: NSEvent) {
        guard let e = e, let v = superview, let t = tab else { return }
        let r = body, start = v.convert(ev.locationInWindow, from: nil), most = CGFloat(e.geo.w)
        let moved = loop(ev, scroll: false) { p, _ in
            body.size.width = min(most, max(40, r.width + p.x - start.x))
            tip = cm(body.width, body.height, " × ")
        }
        let w = body.width
        body = r; tip = nil; busy = false
        if moved { e.tableWidth(Double(w), t.uid, t.table) }
        placeSoon(); needsDisplay = true
    }
    private func stretch(_ ev: NSEvent, _ h: Int) {
        guard let e = e, let v = superview else { return }
        let q = PicFrame.signs[h], r = body, was = (body, angle), start = v.convert(ev.locationInWindow, from: nil), sheet = e.spot?.sheet ?? 0
        let mid = NSPoint(x: r.midX, y: r.midY), maxW = CGFloat(e.geo.w), maxH = free ? CGFloat(e.geo.h) : CGFloat(e.book.tall)
        ghost = !free || math
        let moved = loop(ev, scroll: false) { p, keys in
            let d = into(p.x - start.x, p.y - start.y)
            var w = max(min(8, r.width), r.width + q.x * d.x), h = max(min(8, r.height), r.height + q.y * d.y)
            if q.x != 0, q.y != 0, math || !keys.contains(.shift), min(r.width, r.height) > 4 {
                let z = min(max(w / r.width, h / r.height), maxW / r.width, maxH / r.height)
                w = r.width * z; h = r.height * z
            } else { w = min(w, maxW); h = min(h, maxH) }
            // Противоположный край остаётся на месте
            let x = q.x * (w - r.width) / 2, y = q.y * (h - r.height) / 2, o = NSPoint(x: mid.x + x * c - y * s, y: mid.y + x * s + y * c)
            body = NSRect(x: o.x - w / 2, y: o.y - h / 2, width: w, height: h)
            tip = math ? String(format: "%g ", (e.formulaSize * Double(w / max(1, r.width)) * 2).rounded() / 2) + T("пт") : cm(w, h, " × ")
            if free { hold(sheet) }
        }
        finish(moved, was, "Размер рисунка")
    }

    private func turn(_ ev: NSEvent) {
        let was = (body, angle), mid = NSPoint(x: body.midX, y: body.midY), sheet = e?.spot?.sheet ?? 0
        let moved = loop(ev, scroll: false) { p, keys in
            var a = Double(atan2(p.x - mid.x, mid.y - p.y)) * 180 / .pi
            if a < 0 { a += 360 }
            if keys.contains(.shift) { a = (a / 15).rounded() * 15 } else if abs((a / 45).rounded() * 45 - a) < 2.5 { a = (a / 45).rounded() * 45 }
            angle = a.rounded() == 360 ? 0 : a.rounded()
            tip = String(format: "%.0f°", angle)
            if free { hold(sheet) }
        }
        finish(moved, was, "Поворот рисунка")
    }

    /// Перетаскивание. ⇧ — строго по горизонтали или вертикали, ⌘ — без прилипания
    /// from — где объект был на глазах, если он только что вышел из строки: он не должен отскочить от руки
    func move(_ ev: NSEvent, from: NSPoint? = nil) {
        guard let v = superview, let pages = e?.pages, free else { return }
        if locked { NSSound.beep(); return }
        if let c = from { body.origin = NSPoint(x: c.x - body.width / 2, y: c.y - body.height / 2) }
        let r = body, was = (body, angle), start = v.convert(ev.locationInWindow, from: nil)
        NSCursor.closedHand.set()
        let moved = loop(ev, scroll: true) { p, keys in
            var dx = p.x - start.x, dy = p.y - start.y
            if keys.contains(.shift) { if abs(dx) > abs(dy) { dy = 0 } else { dx = 0 } }
            var n = r.offsetBy(dx: dx, dy: dy)
            let i = nearest(n)
            guard pages.sheets.indices.contains(i) else { return }
            if guides.superview !== pages { pages.addSubview(guides, positioned: .below, relativeTo: self) }
            guides.frame = pages.bounds
            if keys.contains(.command) { guides.lines = [] } else {
                let z = snap(Place.hull(n, angle), i)
                n = n.offsetBy(dx: z.dx, dy: z.dy)
                guides.lines = z.lines
            }
            body = n
            let f = pages.sheets[i].frame
            tip = cm(n.minX - f.minX, n.minY - f.minY, " ; ")
            hold(i)
            NSCursor.closedHand.set()
        }
        finish(moved, was, tab != nil ? "Перемещение таблицы" : "Перемещение рисунка")
    }
    /// Притягивание: края и середина листа, поля, края и середины других рисунков, одинаковые промежутки
    private func snap(_ r: NSRect, _ i: Int) -> (dx: CGFloat, dy: CGFloat, lines: [(a: NSPoint, b: NSPoint, gap: Bool)]) {
        guard let e = e, let pages = e.pages else { return (dx: 0, dy: 0, lines: []) }
        let sheet = pages.sheets[i], f = sheet.frame, g = sheet.geo, near = 6 / k
        let others = pages.spots.filter { $0.sheet == i && $0.box.uid != e.picked }.map { Place.hull($0.rect, $0.place.angle).offsetBy(dx: f.minX, dy: f.minY) }
        var xs: [CGFloat] = [f.minX, f.midX, f.maxX, f.minX + CGFloat(g.left), f.maxX - CGFloat(g.right)], ys: [CGFloat] = [f.minY, f.midY, f.maxY, f.minY + CGFloat(g.top), f.maxY - CGFloat(g.bottom)]
        for v in sheet.views where g.cols > 1 { xs += [f.minX + v.frame.minX, f.minX + v.body.maxX] }
        for o in others { xs += [o.minX, o.midX, o.maxX]; ys += [o.minY, o.midY, o.maxY] }
        func best(_ at: [CGFloat], _ to: [CGFloat]) -> (d: CGFloat, v: CGFloat)? {
            var b: (d: CGFloat, v: CGFloat)?
            for a in at { for t in to where abs(t - a) <= near && (b == nil || abs(t - a) < abs(b!.d)) { b = (d: t - a, v: t) } }
            return b
        }
        var dx: CGFloat = 0, dy: CGFloat = 0, lines: [(a: NSPoint, b: NSPoint, gap: Bool)] = []
        if let b = best([r.minX, r.midX, r.maxX], xs) { dx = b.d; lines.append((a: NSPoint(x: b.v, y: f.minY), b: NSPoint(x: b.v, y: f.maxY), gap: false)) } else if let q = even(r.minX, r.width, others.filter { $0.maxY > r.minY && $0.minY < r.maxY }.map { ($0.minX, $0.maxX) }, near) {
            dx = q.d
            for (a, b) in q.gaps { lines.append((a: NSPoint(x: a, y: r.midY), b: NSPoint(x: b, y: r.midY), gap: true)) }
        }
        if let b = best([r.minY, r.midY, r.maxY], ys) { dy = b.d; lines.append((a: NSPoint(x: f.minX, y: b.v), b: NSPoint(x: f.maxX, y: b.v), gap: false)) } else if let q = even(r.minY, r.height, others.filter { $0.maxX > r.minX && $0.minX < r.maxX }.map { ($0.minY, $0.maxY) }, near) {
            dy = q.d
            for (a, b) in q.gaps { lines.append((a: NSPoint(x: r.midX, y: a), b: NSPoint(x: r.midX, y: b), gap: true)) }
        }
        return (dx: dx, dy: dy, lines: lines)
    }
    /// Место, где промежутки до двух соседей одинаковы
    private func even(_ at: CGFloat, _ size: CGFloat, _ l0: [(CGFloat, CGFloat)], _ near: CGFloat) -> (d: CGFloat, gaps: [(CGFloat, CGFloat)])? {
        let l = l0.sorted { $0.0 < $1.0 }
        guard l.count > 1 else { return nil }
        for i in 1..<l.count {
            let a = l[i - 1], b = l[i], gap = b.0 - a.1
            guard gap > 0 else { continue }
            let after = b.1 + gap, before = a.0 - gap - size, mid = a.1 + (gap - size) / 2
            if abs(after - at) <= near { return (d: after - at, gaps: [(a.1, b.0), (b.1, after)]) }
            if abs(before - at) <= near { return (d: before - at, gaps: [(before + size, a.0), (a.1, b.0)]) }
            if gap > size, abs(mid - at) <= near { return (d: mid - at, gaps: [(a.1, mid), (mid + size, b.0)]) }
        }
        return nil
    }

    // MARK: Клавиши

    override var acceptsFirstResponder: Bool { free }
    override func keyDown(with ev: NSEvent) {
        guard let e = e else { return }
        let far: CGFloat = ev.modifierFlags.contains(.shift) ? 10 : 1
        switch ev.keyCode {
        case 123: e.nudge(-far, 0)
        case 124: e.nudge(far, 0)
        case 125: e.nudge(0, far)
        case 126: e.nudge(0, -far)
        case 51, 117: e.deletePicture()
        case 53: e.unpick(); e.focusText(); e.toText(typed: true)
        case 36: if tab != nil { e.unpick(); e.focusText(); e.toText(typed: true) } else if math { if !locked { e.editFormula() } } else if !locked, e.pictureBox != nil { e.adjustPicture() } else if e.writable { e.writeInto() }
        default:
            // Начали печатать — ввод возвращается в текст
            if ev.modifierFlags.contains(.command) { super.keyDown(with: ev); return }
            if e.writable { e.writeInto(); e.pane?.keyDown(with: ev); return }
            e.unpick(); e.focusText(); e.toText(typed: true); e.pane?.keyDown(with: ev)
        }
    }
    @objc func copy(_ s: Any?) { e?.copyPicture() }
    @objc func cut(_ s: Any?) { guard !locked else { NSSound.beep(); return }; e?.copyPicture(); e?.deletePicture() }
    @objc func paste(_ s: Any?) { e?.paste(plain: false) }
    @objc override func selectAll(_ s: Any?) { e?.unpick(); e?.focusText(); e?.pane?.selectAll(s) }
    func validateUserInterfaceItem(_ i: NSValidatedUserInterfaceItem) -> Bool { i.action == #selector(PicFrame.cut(_:)) ? !locked : true }
}
