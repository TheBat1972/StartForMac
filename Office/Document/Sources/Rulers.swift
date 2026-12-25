// Линейки: сверху — поля и отступы абзаца, слева — верх и низ листа. Поля и отступы двигаются мышью.
import AppKit
import SwiftUI

/// Знак табуляции: уголок показывает, в какую сторону от неё идёт текст
enum TabMark {
    static let kinds = ["left", "center", "right", "decimal"], names = ["left": "По левому краю", "center": "По центру", "right": "По правому краю", "decimal": "По запятой в числе"]
    static func path(_ kind: String, _ x: CGFloat, _ low: CGFloat) -> CGPath {
        let p = CGMutablePath()
        p.move(to: CGPoint(x: x, y: low - 8)); p.addLine(to: CGPoint(x: x, y: low))
        p.move(to: CGPoint(x: ["left", "start", "num"].contains(kind) ? x : x - 5, y: low)); p.addLine(to: CGPoint(x: ["right", "end"].contains(kind) ? x : x + 5, y: low))
        if kind == "decimal" { p.addEllipse(in: CGRect(x: x + 2.6, y: low - 5.6, width: 1.4, height: 1.4)) }
        return p
    }
}
/// Угол между линейками: какую табуляцию поставит щелчок
struct TabKindButton: View {
    @ObservedObject var e: Editor
    init(e: Editor) { self.e = e }
    var body: some View {
        Button { let l = TabMark.kinds; e.tabKind = l[((l.firstIndex(of: e.tabKind) ?? 0) + 1) % l.count] } label: {
            Path(TabMark.path(e.tabKind, 13, 17)).stroke(Tint.violet, lineWidth: 1.8).frame(width: RulerView.size, height: RulerView.size).background(Theme.side).contentShape(Rectangle())
        }.buttonStyle(.plain).help(T("Табуляция") + ": " + T(TabMark.names[e.tabKind] ?? "По левому краю") + ". " + T("Щелчок меняет вид. Чтобы поставить, щёлкните по верхней линейке"))
    }
}

struct RulerHost: NSViewRepresentable {
    let e: Editor, tall: Bool
    func makeNSView(context: Context) -> RulerView {
        let v = RulerView(e, tall: tall)
        if tall { e.rulerV = v } else { e.rulerH = v }
        return v
    }
    func updateNSView(_ v: RulerView, context: Context) { v.needsDisplay = true }
}

final class RulerView: NSView {
    static let size: CGFloat = 26
    private weak var e: Editor?
    private let tall: Bool
    private enum Part { case first, hang, both, right, marginA, marginB }
    /// Что сейчас тянут: место в пунктах листа
    private var drag: (part: Part, at: Double, sheet: Sheet)?
    private let guide = NSView()
    /// Табуляция в руке: откуда взята (nil — новая), где сейчас, вид, заполнитель; off — унесена с линейки и будет убрана
    private var tab: (from: Double?, at: Double, kind: String, lead: String?, off: Bool)?

    init(_ e: Editor, tall: Bool) {
        self.e = e; self.tall = tall
        super.init(frame: .zero)
        guide.wantsLayer = true
        guide.layer?.backgroundColor = Tint.blueNS.withAlphaComponent(0.7).cgColor
    }
    required init?(coder: NSCoder) { fatalError() }
    override var isFlipped: Bool { true }

    // MARK: Где что стоит

    /// Полоса текста с курсором: лист, начало и ширина столбца или ячейки на нём, отступы абзаца
    private struct Lane { let sheet: Sheet, x: Double, width: Double, look: ParaLook }
    private func lane() -> Lane? {
        guard let e = e, let p = e.pane, e.store.length > 0, let l = p.layoutManager as? PageLayout else { return nil }
        let par = e.store.par(e.sel.location), look = e.now.look(par.location)
        guard let v = l.view(par.location), let s = v.superview as? Sheet else { return nil }
        let line = l.lineFragmentRect(forGlyphAt: l.glyphIndexForCharacter(at: par.location), effectiveRange: nil)
        // Рисунок рядом сдвигает строку, но не поля абзаца: вне таблицы счёт идёт от столбца
        if e.store.path(par.location).cell == nil { return Lane(sheet: s, x: Double(v.frame.minX), width: Double(v.body.width), look: look) }
        return Lane(sheet: s, x: Double(v.frame.minX + line.minX), width: Double(line.width), look: look)
    }
    /// Пункты листа → место на линейке и обратно
    private func pos(_ s: Sheet, _ v: Double) -> CGFloat {
        let q = convert(s.convert(tall ? NSPoint(x: 0, y: v) : NSPoint(x: v, y: 0), to: nil), from: nil)
        return tall ? q.y : q.x
    }
    private func back(_ s: Sheet, _ p: NSPoint) -> Double {
        let q = s.convert(convert(p, to: nil), from: nil)
        return Double(tall ? q.y : q.x)
    }
    private func shown() -> [Sheet] {
        guard let e = e else { return [] }
        if !tall { return lane().map { [$0.sheet] } ?? [] }
        let see = e.pages.visibleRect
        return e.pages.sheets.filter { $0.frame.intersects(see) }
    }
    private func ends(_ s: Sheet) -> (Double, Double) {
        let g = s.geo
        var a = tall ? g.top : g.left, b = tall ? g.h - g.bottom : g.w - g.right
        if let d = drag, d.sheet === s { if d.part == .marginA { a = d.at }; if d.part == .marginB { b = d.at } }
        return (a, b)
    }
    /// Отступы от начала столбца с учётом того, что тянут
    private func marks(_ l: Lane) -> (first: Double, left: Double, right: Double) {
        var first = l.look.left + l.look.first, left = l.look.left, right = l.width - l.look.right
        if let d = drag {
            let v = d.at - l.x
            switch d.part {
            case .first: first = v
            case .hang: left = v
            case .both: first += v - left; left = v
            case .right: right = v
            default: break
            }
        }
        return (first: first, left: left, right: right)
    }

    // MARK: Рисование

    override func draw(_ r: NSRect) {
        NSBezierPath(rect: bounds).addClip()
        NSColor(Theme.side).setFill(); bounds.fill()
        for s in shown() { scale(s) }
        if !tall, let l = lane() { handles(l) }
        NSColor(Theme.line).setFill()
        (tall ? NSRect(x: bounds.maxX - 1, y: 0, width: 1, height: bounds.height) : NSRect(x: 0, y: bounds.maxY - 1, width: bounds.width, height: 1)).fill(using: .sourceOver)
    }
    private func band(_ a: CGFloat, _ b: CGFloat) -> NSRect {
        tall ? NSRect(x: 5, y: a, width: bounds.width - 10, height: b - a) : NSRect(x: a, y: 5, width: b - a, height: bounds.height - 10)
    }
    private func scale(_ s: Sheet) {
        let (a, b) = ends(s), long = tall ? s.geo.h : s.geo.w
        NSColor.labelColor.withAlphaComponent(0.10).setFill()
        band(pos(s, 0), pos(s, long)).fill(using: .sourceOver)
        NSColor.controlBackgroundColor.setFill()
        band(pos(s, a), pos(s, b)).fill()
        // Сантиметры считаются от поля в обе стороны
        let cm = 72 / 2.54, px = Double(pos(s, cm) - pos(s, 0))
        guard px > 1 else { return }
        let step = px >= 60 ? 0.25 : (px >= 24 ? 0.5 : 1), every = px >= 18 ? 1 : (px >= 9 ? 2 : 5)
        let font = NSFont.systemFont(ofSize: 8.5), ink = NSColor.secondaryLabelColor
        let from = Int((-a / cm / step).rounded(.up)), to = Int(((long - a) / cm / step).rounded(.down))
        guard from <= to else { return }
        for i in from...to where i != 0 {
            let v = Double(i) * step, p = pos(s, a + v * cm)
            if p < -20 || p > (tall ? bounds.height : bounds.width) + 20 { continue }
            let whole = v == v.rounded()
            if whole, Int(v) % every == 0 {
                let t = NSAttributedString(string: String(abs(Int(v))), attributes: [.font: font, .foregroundColor: ink]), z = t.size()
                t.draw(at: tall ? NSPoint(x: (bounds.width - z.width) / 2, y: p - z.height / 2) : NSPoint(x: p - z.width / 2, y: (bounds.height - z.height) / 2))
            } else {
                let h: CGFloat = whole || step * 2 == 1 || (v * 2).rounded() == v * 2 ? 5 : 3
                ink.withAlphaComponent(0.7).setFill()
                (tall ? NSRect(x: (bounds.width - h) / 2, y: p, width: h, height: 0.75) : NSRect(x: p, y: (bounds.height - h) / 2, width: 0.75, height: h)).fill(using: .sourceOver)
            }
        }
    }
    private func handles(_ l: Lane) {
        let m = marks(l), base = bounds.height - 1
        func shape(_ pts: [(CGFloat, CGFloat)]) {
            let p = NSBezierPath()
            for (i, q) in pts.enumerated() { if i == 0 { p.move(to: NSPoint(x: q.0, y: q.1)) } else { p.line(to: NSPoint(x: q.0, y: q.1)) } }
            p.close(); p.lineWidth = 0.75
            Tint.blueNS.setFill(); p.fill()
            NSColor.white.withAlphaComponent(0.9).setStroke(); p.stroke()
        }
        let f = pos(l.sheet, l.x + m.first), a = pos(l.sheet, l.x + m.left), b = pos(l.sheet, l.x + m.right)
        for t in l.look.tabs where tab?.from.map({ abs($0 - t.pos) > 0.6 }) ?? true { mark(l, t.pos, t.kind, t.lead) }
        if let t = tab, !t.off { mark(l, t.at, t.kind, t.lead) }
        shape([(f - 4.5, 0.5), (f + 4.5, 0.5), (f + 4.5, 3), (f, 7.5), (f - 4.5, 3)])
        shape([(a, base - 11.5), (a + 4.5, base - 7), (a + 4.5, base - 5), (a - 4.5, base - 5), (a - 4.5, base - 7)])
        shape([(a - 4.5, base - 4), (a + 4.5, base - 4), (a + 4.5, base), (a - 4.5, base)])
        shape([(b, base - 11.5), (b + 4.5, base - 7), (b + 4.5, base), (b - 4.5, base), (b - 4.5, base - 7)])
    }

    private func mark(_ l: Lane, _ v: Double, _ kind: String, _ lead: String?) {
        guard let cg = NSGraphicsContext.current?.cgContext else { return }
        let x = pos(l.sheet, l.x + v), low = bounds.height - 7
        cg.saveGState()
        cg.addPath(TabMark.path(kind, x, low)); cg.setStrokeColor(Tint.violetNS.cgColor); cg.setLineWidth(1.8); cg.strokePath()
        // Точки слева: место до табуляции чем-то заполнено
        if lead != nil { cg.setFillColor(Tint.violetNS.cgColor); for i in 1...3 { cg.fillEllipse(in: CGRect(x: x - 5 - CGFloat(i) * 3, y: low - 1.5, width: 1.5, height: 1.5)) } }
        cg.restoreGState()
    }

    // MARK: Табуляция

    private func tabHit(_ p: NSPoint) -> (pos: Double, kind: String, lead: String?)? {
        guard !tall, let l = lane(), p.y > 6 else { return nil }
        return l.look.tabs.first { abs(pos(l.sheet, l.x + $0.pos) - p.x) <= 5 }
    }
    /// Пустое место линейки над текстом
    private func free(_ p: NSPoint) -> Bool {
        guard !tall, p.y > 6, let l = lane() else { return false }
        return p.x > pos(l.sheet, l.x) + 3 && p.x < pos(l.sheet, l.x + l.width) - 3
    }
    private func holdTab(_ ev: NSEvent, _ had: (pos: Double, kind: String, lead: String?)?, _ l: Lane) {
        guard let e = e, let w = window else { return }
        let start = convert(ev.locationInWindow, from: nil), cm = 72 / 2.54
        func at(_ p: NSPoint, _ loose: Bool) -> Double {
            var v = back(l.sheet, p) - l.x
            if !loose { v = (v / cm * 4).rounded() / 4 * cm }
            return min(max(v, 1), l.width)
        }
        let kind = had?.kind ?? e.tabKind, lead = had?.lead
        tab = (from: had?.pos, at: had?.pos ?? at(start, ev.modifierFlags.contains(.option)), kind: kind, lead: lead, off: false)
        var moved = had == nil
        display()
        while let x = w.nextEvent(matching: [.leftMouseDragged, .leftMouseUp]) {
            if x.type == .leftMouseUp { break }
            let p = convert(x.locationInWindow, from: nil)
            if !moved, abs(p.x - start.x) + abs(p.y - start.y) < 3 { continue }
            moved = true
            tab?.at = at(p, x.modifierFlags.contains(.option))
            tab?.off = p.y > bounds.height + 16 || p.y < -16
            (tab?.off == true ? NSCursor.disappearingItem : NSCursor.resizeLeftRight).set()
            display()
        }
        let t = tab
        tab = nil
        NSCursor.arrow.set()
        needsDisplay = true
        guard moved, let k = t, !(k.off && k.from == nil), k.off || k.from == nil || abs((k.from ?? 0) - k.at) > 0.3 else { return }
        e.setTab(from: k.from, to: k.off ? nil : k.at, kind, lead)
    }
    override func menu(for ev: NSEvent) -> NSMenu? {
        guard let t = tabHit(convert(ev.locationInWindow, from: nil)), let e = e else { return nil }
        let m = NSMenu()
        for k in TabMark.kinds {
            let i = ActionItem(T(TabMark.names[k] ?? k)) { e.setTab(from: t.pos, to: t.pos, k, t.lead) }
            i.state = k == t.kind ? .on : .off
            m.addItem(i)
        }
        m.addItem(.separator())
        for (k, n) in [(nil as String?, "Без заполнения"), ("dot", "Точки до табуляции"), ("hyphen", "Штрихи до табуляции"), ("underscore", "Линия до табуляции")] {
            let i = ActionItem(T(n)) { e.setTab(from: t.pos, to: t.pos, t.kind, k) }
            i.state = k == t.lead ? .on : .off
            m.addItem(i)
        }
        m.addItem(.separator())
        m.addItem(ActionItem(T("Убрать табуляцию")) { e.setTab(from: t.pos, to: nil, t.kind, nil) })
        m.addItem(ActionItem(T("Убрать все в этом абзаце")) { e.clearTabs() })
        return m
    }

    // MARK: Мышь

    private func hit(_ p: NSPoint) -> (part: Part, at: Double, sheet: Sheet)? {
        guard let e = e else { return nil }
        if !tall, let l = lane() {
            let m = marks(l), base = bounds.height - 1
            func near(_ v: Double) -> Bool { abs(pos(l.sheet, l.x + v) - p.x) <= 5 }
            if p.y < 8, near(m.first) { return (part: .first, at: l.x + m.first, sheet: l.sheet) }
            if p.y > base - 4.5, near(m.left) { return (part: .both, at: l.x + m.left, sheet: l.sheet) }
            if p.y > base - 12, near(m.left) { return (part: .hang, at: l.x + m.left, sheet: l.sheet) }
            if p.y > base - 12, near(m.right) { return (part: .right, at: l.x + m.right, sheet: l.sheet) }
        }
        if e.head != nil { return nil }
        for s in shown() {
            let (a, b) = ends(s), c = tall ? p.y : p.x
            if abs(pos(s, a) - c) <= 4 { return (part: .marginA, at: a, sheet: s) }
            if abs(pos(s, b) - c) <= 4 { return (part: .marginB, at: b, sheet: s) }
        }
        return nil
    }
    private func name(_ p: Part) -> String {
        switch p {
        case .first: return T("Отступ первой строки")
        case .hang: return T("Отступ остальных строк")
        case .both: return T("Отступ слева")
        case .right: return T("Отступ справа")
        case .marginA: return tall ? T("Верхнее поле") : T("Левое поле")
        case .marginB: return tall ? T("Нижнее поле") : T("Правое поле")
        }
    }
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach { removeTrackingArea($0) }
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self, userInfo: nil))
    }
    override func mouseMoved(with ev: NSEvent) {
        let p = convert(ev.locationInWindow, from: nil), h = hit(p), t0 = h == nil ? tabHit(p) : nil
        (h == nil && t0 == nil ? NSCursor.arrow : (tall ? NSCursor.resizeUpDown : NSCursor.resizeLeftRight)).set()
        let t = h.map { name($0.part) } ?? (t0 != nil ? T("Табуляция: потяните, чтобы сдвинуть, или стащите с линейки. Правая кнопка — вид и заполнение") : (free(p) ? T("Щёлкните, чтобы поставить табуляцию") : nil))
        if toolTip != t { toolTip = t }
    }
    override func mouseExited(with ev: NSEvent) { NSCursor.arrow.set() }

    override func mouseDown(with ev: NSEvent) {
        let start = convert(ev.locationInWindow, from: nil)
        if hit(start) == nil, let l = lane(), tabHit(start) != nil || free(start) { holdTab(ev, tabHit(start), l); return }
        guard let h = hit(start), let w = window, let e = e else { return }
        let grab = h.at - back(h.sheet, start), l = tall ? nil : lane(), cm = 72 / 2.54
        var moved = false
        while let x = w.nextEvent(matching: [.leftMouseDragged, .leftMouseUp]) {
            if x.type == .leftMouseUp { break }
            let p = convert(x.locationInWindow, from: nil)
            if !moved, abs(p.x - start.x) + abs(p.y - start.y) < 2 { continue }
            moved = true
            // Шаг четверть сантиметра, с ⌥ — свободно
            let zero: Double
            switch h.part { case .marginA: zero = 0; case .marginB: zero = tall ? h.sheet.geo.h : h.sheet.geo.w; case .right: zero = (l?.x ?? 0) + (l?.width ?? 0); default: zero = l?.x ?? 0 }
            var v = back(h.sheet, p) + grab - zero
            if !x.modifierFlags.contains(.option) { v = (v / cm * 4).rounded() / 4 * cm }
            drag = (part: h.part, at: limit(h.part, v + zero, h.sheet, l), sheet: h.sheet)
            line(); display()
        }
        guide.removeFromSuperview()
        guard moved, let d = drag else { drag = nil; return }
        let m = l.map { marks($0) }
        drag = nil
        apply(d, l, m, e)
        needsDisplay = true
    }
    /// Дальше некуда: текст не уже сантиметра и не уходит за край листа
    private func limit(_ k: Part, _ v: Double, _ s: Sheet, _ l: Lane?) -> Double {
        let g = s.geo, long = tall ? g.h : g.w, (a, b) = tall ? (g.top, g.h - g.bottom) : (g.left, g.w - g.right), least = 28.35
        switch k {
        case .marginA: return min(max(v, 0), b - least)
        case .marginB: return max(min(v, long), a + least)
        case .right: return l.map { max(min(v, $0.x + $0.width), $0.x + max($0.look.left, $0.look.left + $0.look.first) + least) } ?? v
        default: return l.map { min(max(v, $0.x), $0.x + $0.width - $0.look.right - least) } ?? v
        }
    }
    private func apply(_ d: (part: Part, at: Double, sheet: Sheet), _ l: Lane?, _ m: (first: Double, left: Double, right: Double)?, _ e: Editor) {
        let g = d.sheet.geo
        switch d.part {
        case .marginA: e.margins(tall ? d.at : g.top, g.bottom, tall ? g.left : d.at, g.right)
        case .marginB: e.margins(g.top, tall ? g.h - d.at : g.bottom, g.left, tall ? g.right : g.w - d.at)
        case .right: if let l = l { e.indents(left: nil, right: l.x + l.width - d.at, first: nil) }
        default: if let m = m { e.indents(left: max(0, m.left), right: nil, first: m.first - max(0, m.left)) }
        }
    }
    /// Черта через весь лист, пока тянут
    private func line() {
        guard let e = e, let d = drag else { return }
        if guide.superview !== e.pages { e.pages.addSubview(guide) }
        let f = d.sheet.frame, t = 1 / max(0.25, CGFloat(e.zoom))
        guide.frame = tall ? NSRect(x: f.minX, y: f.minY + CGFloat(d.at), width: f.width, height: t) : NSRect(x: f.minX + CGFloat(d.at), y: f.minY, width: t, height: f.height)
    }
}
