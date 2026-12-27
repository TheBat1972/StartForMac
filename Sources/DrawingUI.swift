import AppKit
import SwiftUI
import UniformTypeIdentifiers

// «Рисунок»: холст с прокруткой и окно с лентой как в Paint из Windows, оформленное как остальные инструменты «Пуска».

final class DTextView: NSTextView {
    var onEsc: (() -> Void)?
    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 { onEsc?() } else { super.keyDown(with: event) }
    }
    override func didChangeText() {
        super.didChangeText()
        if let lm = layoutManager, let tc = textContainer {
            lm.ensureLayout(for: tc)
            let r = lm.usedRect(for: tc)
            setFrameSize(NSSize(width: max(60, ceil(r.width) + 12), height: max(frame.height, ceil(r.height) + 2)))
        }
    }
}

final class DCanvasView: NSView {
    let m = DModel.shared
    let pad: CGFloat = 14
    private var textView: DTextView?
    private var textAt = CGPoint.zero
    private var textColor = NSColor.black
    private var textIndex: Int?
    private enum Handle { case right, bottom, corner }
    private var handle: Handle?
    private var newSize: CGSize?
    private var scaleDrag = false
    private var trackArea: NSTrackingArea?
    private var panStart: NSPoint?
    private var panOrigin = NSPoint.zero

    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }
    private var z: CGFloat { m.zoom }
    private var canvasRect: NSRect { NSRect(x: pad, y: pad, width: CGFloat(m.width) * z, height: CGFloat(m.height) * z) }

    init() {
        super.init(frame: .zero)
        m.onChange = { [weak self] in self?.needsDisplay = true }
        m.onLayout = { [weak self] in self?.relayout() }
        m.beginText = { [weak self] p, c, i in self?.startText(p, c, i) }
        m.finishText = { [weak self] in self?.commitText() }
        m.onTextStyle = { [weak self] in self?.updateTextStyle() }
        relayout()
    }
    required init?(coder: NSCoder) { fatalError() }

    func relayout() {
        commitText()
        setFrameSize(NSSize(width: canvasRect.maxX + pad + 8, height: canvasRect.maxY + pad + 8))
        needsDisplay = true
    }

    private func point(_ l: NSPoint) -> CGPoint { CGPoint(x: (l.x - pad) / z, y: (l.y - pad) / z) }

    private func handleRects() -> [(Handle, NSRect)] {
        let r = canvasRect, s: CGFloat = 7
        return [(.right, NSRect(x: r.maxX + 1, y: r.midY - s / 2, width: s, height: s)),
                (.bottom, NSRect(x: r.midX - s / 2, y: r.maxY + 1, width: s, height: s)),
                (.corner, NSRect(x: r.maxX + 1, y: r.maxY + 1, width: s, height: s))]
    }

    // MARK: рисование

    override func draw(_ dirtyRect: NSRect) {
        guard let g = NSGraphicsContext.current?.cgContext else { return }
        var r = canvasRect
        if scaleDrag, let ns = newSize { r = NSRect(x: r.minX, y: r.minY, width: ns.width * z, height: ns.height * z) }
        g.saveGState()
        g.setShadow(offset: CGSize(width: 0, height: 1.5), blur: 4, color: NSColor.black.withAlphaComponent(0.3).cgColor)
        g.setFillColor(NSColor.white.cgColor)
        g.fill(r)
        g.restoreGState()
        if let img = m.currentImage() {
            g.saveGState()
            g.interpolationQuality = z >= 2 ? .none : .high
            dDrawImage(g, img, r)
            g.restoreGState()
        }
        if !m.texts.isEmpty {
            g.saveGState()
            g.translateBy(x: r.minX, y: r.minY)
            g.scaleBy(x: r.width / CGFloat(m.width), y: r.height / CGFloat(m.height))
            m.drawTexts(m.texts, in: g, skip: textView != nil ? textIndex : nil)
            g.restoreGState()
        }
        if let s = m.sel {
            let sr = NSRect(x: pad + s.rect.minX * z, y: pad + s.rect.minY * z, width: s.rect.width * z, height: s.rect.height * z)
            if let fi = s.image {
                g.saveGState()
                g.interpolationQuality = z >= 2 ? .none : .high
                dDrawImage(g, fi, sr)
                g.restoreGState()
            }
            g.saveGState()
            g.setLineWidth(1)
            g.setStrokeColor(NSColor.white.cgColor); g.stroke(sr)
            g.setStrokeColor(NSColor.black.cgColor); g.setLineDash(phase: 0, lengths: [4, 4]); g.stroke(sr)
            g.restoreGState()
        }
        for (_, hr) in handleRects() {
            g.setFillColor(NSColor.white.cgColor); g.fill(hr)
            g.setStrokeColor(NSColor.gray.cgColor); g.setLineWidth(0.75); g.stroke(hr.insetBy(dx: 0.4, dy: 0.4))
        }
        if let ns = newSize {
            g.saveGState()
            g.setStrokeColor(NSColor.black.cgColor); g.setLineWidth(1); g.setLineDash(phase: 0, lengths: [4, 3])
            g.stroke(NSRect(x: pad, y: pad, width: ns.width * z, height: ns.height * z))
            g.restoreGState()
        }
    }

    // MARK: мышь

    override func mouseDown(with e: NSEvent) { press(e, right: false) }
    override func rightMouseDown(with e: NSEvent) { press(e, right: true) }
    override func mouseDragged(with e: NSEvent) { move(e) }
    override func rightMouseDragged(with e: NSEvent) { move(e) }
    override func mouseUp(with e: NSEvent) { release(e) }
    override func rightMouseUp(with e: NSEvent) { release(e) }

    override func flagsChanged(with e: NSEvent) {
        if handle != nil {
            scaleDrag = e.modifierFlags.contains(.shift)
            needsDisplay = true
        } else {
            super.flagsChanged(with: e)
        }
    }

    private func press(_ e: NSEvent, right: Bool) {
        let l = convert(e.locationInWindow, from: nil)
        if textView == nil || m.tool != .text { window?.makeFirstResponder(self) }
        if !right {
            for (h, r) in handleRects() where r.insetBy(dx: -3, dy: -3).contains(l) {
                m.settle()
                handle = h
                newSize = CGSize(width: m.width, height: m.height)
                return
            }
        }
        if m.tool == .hand, let clip = enclosingScrollView?.contentView {
            panStart = e.locationInWindow
            panOrigin = clip.bounds.origin
            NSCursor.closedHand.set()
            return
        }
        m.down(point(l), right: right, shift: e.modifierFlags.contains(.shift))
    }

    private func move(_ e: NSEvent) {
        if let st = panStart, let sv = enclosingScrollView {
            let clip = sv.contentView
            let proposed = NSRect(x: panOrigin.x - (e.locationInWindow.x - st.x), y: panOrigin.y + (e.locationInWindow.y - st.y),
                                  width: clip.bounds.width, height: clip.bounds.height)
            clip.scroll(to: clip.constrainBoundsRect(proposed).origin)
            sv.reflectScrolledClipView(clip)
            return
        }
        let l = convert(e.locationInWindow, from: nil)
        let p = point(l)
        if let h = handle, var ns = newSize {
            scaleDrag = e.modifierFlags.contains(.shift)
            if h != .bottom { ns.width = CGFloat(min(16000, max(1, Int(p.x.rounded())))) }
            if h != .right { ns.height = CGFloat(min(16000, max(1, Int(p.y.rounded())))) }
            newSize = ns
            needsDisplay = true
            return
        }
        m.drag(p, shift: e.modifierFlags.contains(.shift))
        updateCursorInfo(p)
    }

    private func release(_ e: NSEvent) {
        if panStart != nil {
            panStart = nil
            refreshCursor(e)
            return
        }
        if handle != nil {
            if let ns = newSize {
                // с Shift меняется размер картинки (она растягивается), без Shift — размер поля
                if scaleDrag { m.scaleImage(Int(ns.width), Int(ns.height)) }
                else { m.resizeCanvas(Int(ns.width), Int(ns.height)) }
            }
            handle = nil; newSize = nil; scaleDrag = false
            needsDisplay = true
            refreshCursor(e)
            return
        }
        m.up(point(convert(e.locationInWindow, from: nil)))
        refreshCursor(e)
    }

    private func updateCursorInfo(_ p: CGPoint) {
        let inside = p.x >= 0 && p.y >= 0 && p.x < CGFloat(m.width) && p.y < CGFloat(m.height)
        m.status.cursor = inside ? CGPoint(x: p.x.rounded(.down), y: p.y.rounded(.down)) : nil
    }

    /// Курсор инструмента только над самим листом, во всех остальных местах — обычная стрелка
    private func refreshCursor(_ e: NSEvent) {
        let l = convert(e.locationInWindow, from: nil)
        updateCursorInfo(point(l))
        if visibleRect.contains(l) && m.status.cursor != nil { currentCursor().set() } else { NSCursor.arrow.set() }
    }

    override func mouseMoved(with e: NSEvent) { refreshCursor(e) }
    override func mouseEntered(with event: NSEvent) { refreshCursor(event) }

    // MARK: курсоры

    private var cursorCache: [String: NSCursor] = [:]

    private func tinted(_ i: NSImage, _ c: NSColor) -> NSImage {
        let n = i.copy() as! NSImage
        n.lockFocus()
        c.set()
        NSRect(origin: .zero, size: n.size).fill(using: .sourceAtop)
        n.unlockFocus()
        n.isTemplate = false
        return n
    }

    /// Курсор из значка: чёрный с белой каймой, чтобы был виден на любом фоне
    private func symbolCursor(_ name: String, hot: (CGFloat, CGFloat)) -> NSCursor? {
        guard let sym = NSImage(systemSymbolName: name, accessibilityDescription: nil)?
            .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 20, weight: .regular)) else { return nil }
        let w = sym.size.width + 4, h = sym.size.height + 4
        let img = NSImage(size: NSSize(width: w, height: h))
        img.lockFocus()
        let white = tinted(sym, .white), black = tinted(sym, .black)
        for dx in 0...2 { for dy in 0...2 where !(dx == 1 && dy == 1) {
            white.draw(at: NSPoint(x: CGFloat(dx) + 1, y: CGFloat(dy) + 1), from: .zero, operation: .sourceOver, fraction: 1)
        } }
        black.draw(at: NSPoint(x: 2, y: 2), from: .zero, operation: .sourceOver, fraction: 1)
        img.unlockFocus()
        return NSCursor(image: img, hotSpot: NSPoint(x: hot.0 * w, y: hot.1 * h))
    }

    private func circleCursor(_ d: CGFloat) -> NSCursor {
        let dd = min(max(d, 6), 240), s = dd + 4
        let img = NSImage(size: NSSize(width: s, height: s))
        img.lockFocus()
        let r = NSRect(x: 2, y: 2, width: dd, height: dd)
        NSColor.white.setStroke()
        let o = NSBezierPath(ovalIn: r.insetBy(dx: -0.5, dy: -0.5)); o.lineWidth = 1; o.stroke()
        NSColor.black.setStroke()
        let i = NSBezierPath(ovalIn: r.insetBy(dx: 0.5, dy: 0.5)); i.lineWidth = 1; i.stroke()
        img.unlockFocus()
        return NSCursor(image: img, hotSpot: NSPoint(x: s / 2, y: s / 2))
    }

    /// Ведёрко с краской, как значок инструмента: остриё курсора — капля слева внизу
    private func bucketCursor() -> NSCursor {
        let k: CGFloat = 1.5, side = DBucket.box * k
        let img = NSImage(size: NSSize(width: side, height: side))
        img.lockFocus()
        if let g = NSGraphicsContext.current?.cgContext {
            g.translateBy(x: 0, y: side)
            g.scaleBy(x: k, y: -k)
            g.setLineCap(.round); g.setLineJoin(.round)
            g.setStrokeColor(NSColor.white.cgColor); g.setFillColor(NSColor.white.cgColor)
            g.setLineWidth(3.6)
            g.addPath(DBucket.outline); g.strokePath()
            g.addPath(DBucket.fills); g.fillPath()
            g.setStrokeColor(NSColor.black.cgColor); g.setFillColor(NSColor.black.cgColor)
            g.setLineWidth(1.5)
            g.addPath(DBucket.outline); g.strokePath()
            g.addPath(DBucket.fills); g.fillPath()
        }
        img.unlockFocus()
        return NSCursor(image: img, hotSpot: NSPoint(x: 1.6 * k, y: 17.2 * k))
    }

    /// Курсор кисти по форме мазка: круг, квадрат маркера, пунктирный круг распылителя, косая черта пера
    private func brushCursor(_ b: DBrush, _ d: CGFloat) -> NSCursor {
        let dd = min(max(d, 6), 240), s = dd + 6
        let img = NSImage(size: NSSize(width: s, height: s))
        img.lockFocus()
        let r = NSRect(x: 3, y: 3, width: dd, height: dd)
        func path() -> NSBezierPath {
            switch b {
            case .round, .spray: return NSBezierPath(ovalIn: r)
            case .marker: return NSBezierPath(rect: r)
            case .calligraphy:
                let p = NSBezierPath()
                p.move(to: NSPoint(x: r.minX, y: r.minY)); p.line(to: NSPoint(x: r.maxX, y: r.maxY))
                return p
            }
        }
        for (c, w) in [(NSColor.white, CGFloat(3)), (NSColor.black, CGFloat(1))] {
            c.setStroke()
            let p = path()
            p.lineWidth = w
            if b == .spray { p.setLineDash([3, 3], count: 2, phase: 0) }
            p.stroke()
        }
        img.unlockFocus()
        return NSCursor(image: img, hotSpot: NSPoint(x: s / 2, y: s / 2))
    }

    private func currentCursor() -> NSCursor {
        switch m.tool {
        case .brush:
            let sz = CGFloat(m.size)
            let d: CGFloat
            switch m.brush {
            case .round: d = sz * z
            case .marker: d = sz * 1.8 * z
            case .spray: d = sz * 3.2 * z
            case .calligraphy: d = sz * z
            }
            let key = "b\(m.brush.rawValue)\(Int(min(max(d, 6), 240)))"
            if let c = cursorCache[key] { return c }
            let c = brushCursor(m.brush, d); cursorCache[key] = c; return c
        case .text: return .iBeam
        case .hand: return .openHand
        case .eraser:
            let d = max(6, CGFloat(m.size) * 2) * z
            let key = "e\(Int(min(max(d, 6), 240)))"
            if let c = cursorCache[key] { return c }
            let c = circleCursor(d); cursorCache[key] = c; return c
        case .picker:
            if let c = cursorCache["picker"] { return c }
            guard let c = symbolCursor("eyedropper", hot: (0.08, 0.92)) else { return .crosshair }
            cursorCache["picker"] = c; return c
        case .magnifier:
            if let c = cursorCache["mag"] { return c }
            guard let c = symbolCursor("magnifyingglass", hot: (0.4, 0.4)) else { return .crosshair }
            cursorCache["mag"] = c; return c
        case .fill:
            if let c = cursorCache["fill"] { return c }
            let c = bucketCursor(); cursorCache["fill"] = c; return c
        default: return .crosshair
        }
    }

    override func mouseExited(with event: NSEvent) {
        m.status.cursor = nil
        NSCursor.arrow.set()
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let t = trackArea { removeTrackingArea(t) }
        let t = NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self, userInfo: nil)
        addTrackingArea(t)
        trackArea = t
    }

    override func magnify(with event: NSEvent) { m.setZoom(z * (1 + event.magnification)) }

    // MARK: клавиши

    override func performKeyEquivalent(with e: NSEvent) -> Bool {
        if window?.firstResponder is NSTextView { return super.performKeyEquivalent(with: e) }
        let f = e.modifierFlags.intersection(.deviceIndependentFlagsMask)
        guard f.contains(.command), let ch = e.charactersIgnoringModifiers?.lowercased() else { return super.performKeyEquivalent(with: e) }
        let shift = f.contains(.shift)
        switch ch {
        case "z": if shift { m.redo() } else { m.undo() }
        case "y": m.redo()
        case "x": m.cut()
        case "c": m.copy()
        case "v": m.paste()
        case "a": m.selectAll()
        case "s": if shift { m.saveAs() } else { m.save() }
        case "o": m.open()
        case "n": m.newDocument()
        case "=", "+": m.setZoom(m.zoom * 2)
        case "-": m.setZoom(m.zoom / 2)
        case "0": m.setZoom(1)
        default: return super.performKeyEquivalent(with: e)
        }
        return true
    }

    override func keyDown(with e: NSEvent) {
        switch e.keyCode {
        case 51, 117: m.deleteSelection()
        case 53: m.commitSelection()
        default: super.keyDown(with: e)
        }
    }

    // MARK: текст

    private func startText(_ p: CGPoint, _ c: NSColor, _ idx: Int?) {
        commitText()
        textAt = p; textColor = c; textIndex = idx
        let font = NSFont(descriptor: m.makeFont().fontDescriptor, size: CGFloat(m.fontSize) * z) ?? NSFont.systemFont(ofSize: CGFloat(m.fontSize) * z)
        let tv = DTextView(frame: NSRect(x: pad + p.x * z, y: pad + p.y * z, width: 160, height: ceil(font.boundingRectForFont.height) + 2))
        tv.isRichText = false
        tv.drawsBackground = false
        tv.textContainerInset = .zero
        tv.textContainer?.lineFragmentPadding = 0
        tv.textContainer?.widthTracksTextView = false
        tv.textContainer?.containerSize = NSSize(width: 10000, height: 10000)
        tv.isHorizontallyResizable = true
        tv.isVerticallyResizable = true
        tv.font = font
        if let i = idx, i < m.texts.count { tv.string = m.texts[i].s; tv.frame.size.width = max(160, m.texts[i].rect.width * z + 20) }
        tv.textColor = c
        tv.insertionPointColor = c
        tv.wantsLayer = true
        tv.layer?.borderWidth = 0.5
        tv.layer?.borderColor = NSColor.gray.cgColor
        tv.onEsc = { [weak self] in self?.cancelText() }
        addSubview(tv)
        window?.makeFirstResponder(tv)
        textView = tv
        needsDisplay = true
    }

    /// Смена цвета, шрифта или размера прямо во время ввода
    private func updateTextStyle() {
        guard let tv = textView else { return }
        textColor = m.color1
        let font = NSFont(descriptor: m.makeFont().fontDescriptor, size: CGFloat(m.fontSize) * z) ?? NSFont.systemFont(ofSize: CGFloat(m.fontSize) * z)
        tv.font = font
        tv.textColor = textColor
        tv.insertionPointColor = textColor
        tv.sizeToFit()
        tv.needsDisplay = true
    }

    private func cancelText() {
        textView?.removeFromSuperview()
        textView = nil
        textIndex = nil
        window?.makeFirstResponder(self)
        needsDisplay = true
    }

    func commitText() {
        guard let tv = textView else { return }
        textView = nil
        let s = tv.string
        tv.removeFromSuperview()
        window?.makeFirstResponder(self)
        let idx = textIndex
        textIndex = nil
        m.commitText(s, at: textAt, color: textColor, index: idx)
        needsDisplay = true
    }
}

struct DCanvasScroll: NSViewRepresentable {
    func makeNSView(context: Context) -> NSScrollView {
        let sv = NSScrollView()
        sv.hasVerticalScroller = true
        sv.hasHorizontalScroller = true
        sv.autohidesScrollers = true
        sv.drawsBackground = true
        sv.backgroundColor = NSColor.underPageBackgroundColor
        sv.documentView = DCanvasView()
        return sv
    }
    func updateNSView(_ nsView: NSScrollView, context: Context) {}
}

// MARK: - Лента

private struct DRibbonStyle: ButtonStyle {
    var on = false
    func makeBody(configuration: Configuration) -> some View { DRibbonBody(configuration: configuration, on: on) }
}

private struct DRibbonBody: View {
    let configuration: ButtonStyle.Configuration
    let on: Bool
    @Environment(\.isEnabled) private var enabled
    @State private var hover = false
    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 6, style: .continuous)
        let idle: Double = configuration.isPressed ? 0.14 : ((hover && enabled) ? 0.07 : 0)
        configuration.label
            .background(shape.fill(on ? Color.accentColor.opacity(0.18) : Color.primary.opacity(idle)))
            .overlay(shape.strokeBorder(on ? Color.accentColor.opacity(0.55) : Color.clear, lineWidth: 0.75))
            .contentShape(Rectangle())
            .opacity(enabled ? 1 : 0.4)
            .onHover { h in hover = h }
    }
}

/// Ведёрко с краской, из которого краска льётся влево вниз. Рисуется в квадрате 20×20 (начало слева сверху), общий для значка и курсора
enum DBucket {
    static let box: CGFloat = 20
    /// Контур: ведёрко со скруглёнными углами, наклонённое влево, и струйка
    static var outline: CGPath {
        let a = CGPoint(x: 11.2, y: 2.0), b = CGPoint(x: 2.6, y: 10.2), c = CGPoint(x: 10.4, y: 18.0), d = CGPoint(x: 18.4, y: 10.2)
        let p = CGMutablePath()
        p.move(to: CGPoint(x: (a.x + b.x) / 2, y: (a.y + b.y) / 2))
        p.addArc(tangent1End: b, tangent2End: c, radius: 2.8)
        p.addArc(tangent1End: c, tangent2End: d, radius: 2.8)
        p.addArc(tangent1End: d, tangent2End: a, radius: 2.8)
        p.addArc(tangent1End: a, tangent2End: b, radius: 2.8)
        p.closeSubpath()
        // струйка краски из левого края
        p.move(to: CGPoint(x: 2.9, y: 11.4))
        p.addCurve(to: CGPoint(x: 2.5, y: 14.6), control1: CGPoint(x: 2.6, y: 12.6), control2: CGPoint(x: 2.5, y: 13.6))
        return p
    }
    /// Закрашенное: краска у кромки и капля
    static var fills: CGPath {
        let p = CGMutablePath()
        p.move(to: CGPoint(x: 10.2, y: 3.6))
        p.addCurve(to: CGPoint(x: 4.3, y: 9.0), control1: CGPoint(x: 11.4, y: 7.2), control2: CGPoint(x: 8.6, y: 10.2))
        p.addLine(to: CGPoint(x: 3.6, y: 8.2))
        p.closeSubpath()
        p.addEllipse(in: CGRect(x: 1.0, y: 14.4, width: 3.0, height: 3.4))
        return p
    }
}

struct DBucketIcon: View {
    var body: some View {
        ZStack {
            Path(DBucket.outline).stroke(Color.primary, style: StrokeStyle(lineWidth: 1.5, lineCap: .round, lineJoin: .round))
            Path(DBucket.fills).fill(Color.primary)
        }
        .frame(width: DBucket.box, height: DBucket.box)
        .scaleEffect(0.85)
        .frame(width: 15, height: 15)
    }
}

/// Значок режима заливки фигуры: только контур, контур с заливкой, только заливка
struct DFillIcon: View {
    let mode: DFill
    var body: some View {
        let r = RoundedRectangle(cornerRadius: 2, style: .continuous)
        ZStack {
            switch mode {
            case .outline:
                r.stroke(Color.primary, lineWidth: 1.4)
            case .both:
                r.fill(Color.primary.opacity(0.35))
                r.stroke(Color.primary, lineWidth: 1.4)
            case .solid:
                r.fill(Color.primary)
            }
        }
        .frame(width: 14, height: 14)
    }
}

struct DShapeIcon: View {
    let shape: DShape
    var body: some View {
        Path(shape.path(a: CGPoint(x: 2, y: 14), b: CGPoint(x: 14, y: 2), size: 0))
            .stroke(Color.primary, style: StrokeStyle(lineWidth: 1.2, lineCap: .round, lineJoin: .round))
            .frame(width: 16, height: 16)
    }
}

struct DPanel: View {
    @ObservedObject var m: DModel
    @State private var dropTargeted = false
    @State private var showSizes = false

    private static let fontList: [String] = {
        let have = Set(NSFontManager.shared.availableFontFamilies)
        let wanted = ["Helvetica Neue", "Arial", "Times New Roman", "Georgia", "Verdana", "Courier New", "Menlo", "Comic Sans MS", "Impact", "Avenir"]
        return wanted.filter { have.contains($0) }
    }()
    private static let sizes = [8, 10, 12, 14, 18, 24, 36, 48, 72, 96]
    private static let widths = [1, 2, 3, 5, 8, 12, 16, 24, 32, 48]

    // MARK: кирпичики

    private func big(_ symbol: String, _ title: String, on: Bool = false, enabled: Bool = true, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 2) {
                Image(systemName: symbol).font(.system(size: 20)).frame(height: 24)
                Text(title).font(.system(size: 10)).lineLimit(1)
            }
            .frame(minWidth: 54).padding(.vertical, 4).padding(.horizontal, 3)
        }
        .buttonStyle(DRibbonStyle(on: on)).disabled(!enabled)
    }

    private func small(_ symbol: String, _ title: String, enabled: Bool = true, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Image(systemName: symbol).font(.system(size: 12)).frame(width: 16)
                Text(title).font(.system(size: 11)).lineLimit(1).fixedSize()
            }
            .padding(.horizontal, 5).padding(.vertical, 3)
        }
        .buttonStyle(DRibbonStyle()).disabled(!enabled)
    }

    private func cell<V: View>(on: Bool = false, enabled: Bool = true, help: String, action: @escaping () -> Void, @ViewBuilder _ label: () -> V) -> some View {
        Button(action: action) { label().frame(width: 26, height: 24) }
            .buttonStyle(DRibbonStyle(on: on)).disabled(!enabled).help(help)
    }

    private func toolCell(_ t: DTool, _ symbol: String, _ help: String) -> some View {
        cell(on: m.tool == t, help: help, action: { m.tool = t }) { Image(systemName: symbol).font(.system(size: 14)) }
    }

    private func shapeCell(_ s: DShape) -> some View {
        cell(on: m.tool == .shape && m.shape == s, help: s.title, action: { m.shape = s; m.tool = .shape }) { DShapeIcon(shape: s) }
    }

    private func group<V: View>(_ title: String, @ViewBuilder _ content: () -> V) -> some View {
        content().frame(height: 66, alignment: .top)
            .padding(.horizontal, 6)
            .accessibilityLabel(title)
    }

    private var sep: some View { Rectangle().fill(MTheme.hairline).frame(width: 0.5).padding(.vertical, 4) }

    // MARK: группы ленты

    private func icon(_ symbol: String, _ help: String, enabled: Bool = true, _ action: @escaping () -> Void) -> some View {
        cell(enabled: enabled, help: help, action: action) { Image(systemName: symbol).font(.system(size: 13)) }
    }

    private var fileGroup: some View {
        group(T("Файл")) {
            VStack(spacing: 2) {
                HStack(spacing: 2) {
                    icon("doc", T("Новый")) { m.newDocument() }
                    icon("folder", T("Открыть…")) { m.open() }
                    icon("square.and.arrow.down", T("Сохранить")) { m.save() }
                }
                HStack(spacing: 2) {
                    icon("square.and.arrow.down.on.square", T("Сохранить как…")) { m.saveAs() }
                    icon("arrow.uturn.backward", T("Отменить"), enabled: m.undoCount > 0) { m.undo() }
                    icon("arrow.uturn.forward", T("Вернуть"), enabled: m.redoCount > 0) { m.redo() }
                }
            }
            .padding(.top, 4)
        }
    }

    private var clipGroup: some View {
        group(T("Буфер обмена")) {
            HStack(alignment: .top, spacing: 2) {
                big("doc.on.clipboard", T("Вставить")) { m.paste() }
                VStack(spacing: 2) {
                    icon("scissors", T("Вырезать"), enabled: m.hasSel) { m.cut() }
                    icon("doc.on.doc", T("Копировать")) { m.copy() }
                }
                .padding(.top, 4)
            }
        }
    }

    private var imageGroup: some View {
        group(T("Изображение")) {
            HStack(alignment: .top, spacing: 2) {
                big("rectangle.dashed", T("Выделить"), on: m.tool == .select) { m.tool = .select }
                VStack(spacing: 2) {
                    HStack(spacing: 2) {
                        icon("crop", T("Обрезать"), enabled: m.hasSel) { m.cropToSelection() }
                        icon("arrow.up.left.and.arrow.down.right", T("Размер…")) {
                            if let s = m.askSize(T("Размер изображения"), m.width, m.height) { m.scaleImage(s.0, s.1) }
                        }
                    }
                    HStack(spacing: 2) {
                        Menu {
                            Button(T("Повернуть вправо на 90°")) { m.transform(0) }
                            Button(T("Повернуть влево на 90°")) { m.transform(1) }
                            Button(T("Повернуть на 180°")) { m.transform(2) }
                            Divider()
                            Button(T("Отразить сверху вниз")) { m.transform(3) }
                            Button(T("Отразить слева направо")) { m.transform(4) }
                            Divider()
                            Button(T("Инвертировать цвета")) { m.invertColors() }
                        } label: {
                            Image(systemName: "rotate.right").font(.system(size: 13)).frame(width: 26, height: 20)
                        }
                        .menuStyle(.borderlessButton).fixedSize().help(T("Повернуть"))
                        toolCell(.hand, "hand.raised", T("Рука: двигает холст"))
                    }
                }
                .padding(.top, 4)
            }
        }
    }

    private var toolsGroup: some View {
        group(T("Инструменты")) {
            VStack(spacing: 2) {
                HStack(spacing: 2) {
                    toolCell(.pencil, "pencil", T("Карандаш"))
                    cell(on: m.tool == .fill, help: T("Заливка"), action: { m.tool = .fill }) { DBucketIcon() }
                    toolCell(.text, "textformat", T("Текст"))
                }
                HStack(spacing: 2) {
                    toolCell(.eraser, "eraser", T("Ластик"))
                    toolCell(.picker, "eyedropper", T("Выбор цвета"))
                    toolCell(.magnifier, "magnifyingglass", T("Масштаб"))
                }
            }
            .padding(.top, 4)
        }
    }

    private func brushCell(_ b: DBrush) -> some View {
        cell(on: m.tool == .brush && m.brush == b, help: b.title, action: { m.brush = b; m.tool = .brush }) {
            Image(systemName: b.symbol).font(.system(size: 14))
        }
    }

    private var brushGroup: some View {
        group(T("Кисти")) {
            VStack(spacing: 2) {
                HStack(spacing: 2) { brushCell(.round); brushCell(.calligraphy) }
                HStack(spacing: 2) { brushCell(.spray); brushCell(.marker) }
            }
            .padding(.top, 4)
        }
    }

    private var fillTitle: String {
        switch m.fillMode {
        case .outline: return T("Контур")
        case .both: return T("Контур и заливка")
        case .solid: return T("Заливка")
        }
    }

    private var shapesGroup: some View {
        group(T("Фигуры")) {
            HStack(alignment: .top, spacing: 6) {
                VStack(spacing: 2) {
                    HStack(spacing: 2) { ForEach(Array(DShape.allCases.prefix(5)), id: \.self) { shapeCell($0) } }
                    HStack(spacing: 2) { ForEach(Array(DShape.allCases.suffix(5)), id: \.self) { shapeCell($0) } }
                }
                .padding(.top, 4)
                VStack(spacing: 3) {
                    fillCell(.outline, T("Контур"))
                    fillCell(.both, T("Контур и заливка"))
                    fillCell(.solid, T("Заливка"))
                }
                .padding(3)
                .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(MTheme.fieldFill))
                .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(MTheme.hairlineStrong, lineWidth: 1))
            }
        }
    }

    private func fillCell(_ f: DFill, _ help: String) -> some View {
        Button { m.fillMode = f } label: { DFillIcon(mode: f).frame(width: 18, height: 18) }
            .buttonStyle(DRibbonStyle(on: m.fillMode == f)).help(help)
    }

    private var sizeGroup: some View {
        Button { showSizes.toggle() } label: {
            VStack(spacing: 4) {
                VStack(spacing: 2) {
                    ForEach([2, 3, 5, 8], id: \.self) { h in
                        Rectangle()
                            .fill(LinearGradient(colors: [Color(red: 0.50, green: 0.62, blue: 0.82), Color(red: 0.36, green: 0.47, blue: 0.70)], startPoint: .top, endPoint: .bottom))
                            .frame(width: 42, height: CGFloat(h))
                    }
                }
                .frame(height: 30, alignment: .center)
                Image(systemName: "chevron.down").font(.system(size: 7, weight: .bold)).foregroundColor(.secondary)
            }
            .padding(.horizontal, 6)
            .frame(height: 66, alignment: .top)
        }
        .buttonStyle(DRibbonStyle())
        .help(T("Толщина") + ": \(m.size) " + T("пикс."))
        .popover(isPresented: $showSizes, arrowEdge: .bottom) {
            VStack(spacing: 2) {
                ForEach(Self.widths, id: \.self) { n in
                    Button { m.size = n; showSizes = false } label: {
                        HStack(spacing: 10) {
                            Rectangle().fill(Color.primary).frame(width: 64, height: CGFloat(min(n, 24))).frame(height: 26)
                            Text("\(n) " + T("пикс.")).frame(width: 60, alignment: .leading)
                        }
                        .padding(.horizontal, 8)
                    }
                    .buttonStyle(DRibbonStyle(on: m.size == n))
                }
            }
            .padding(8)
        }
    }

    private func swatch(_ n: Int) -> some View {
        let c = n == 1 ? m.color1 : m.color2
        let shape = RoundedRectangle(cornerRadius: 5, style: .continuous)
        return Button { m.slot = n } label: {
            shape.fill(Color(nsColor: c)).frame(width: 30, height: 30)
                .overlay(shape.strokeBorder(m.slot == n ? Color.accentColor : MTheme.hairlineStrong, lineWidth: m.slot == n ? 2 : 0.75))
        }
        .buttonStyle(.plain)
        .help(n == 1 ? T("Цвет 1: основной, левая кнопка мыши") : T("Цвет 2: фон, правая кнопка мыши"))
    }

    private var activeColor: Binding<Color> {
        Binding(get: { Color(nsColor: m.slot == 1 ? m.color1 : m.color2) },
                set: { c in m.setColor(NSColor(c).usingColorSpace(.sRGB) ?? NSColor(c)) })
    }

    private var colorsGroup: some View {
        group(T("Цвета")) {
            HStack(alignment: .top, spacing: 10) {
                VStack(spacing: 2) {
                    HStack(spacing: 4) { swatch(1); swatch(2) }
                    HStack(spacing: 4) {
                        Text(T("Цвет 1")).lineLimit(1).minimumScaleFactor(0.7).frame(width: 30)
                        Text(T("Цвет 2")).lineLimit(1).minimumScaleFactor(0.7).frame(width: 30)
                    }
                    .font(.system(size: 9)).foregroundColor(.secondary)
                }
                VStack(spacing: 2) {
                    ForEach(0..<DPalette.rows.count, id: \.self) { r in
                        HStack(spacing: 2) {
                            ForEach(0..<DPalette.rows[r].count, id: \.self) { i in
                                let c = DPalette.rows[r][i]
                                Button { m.setColor(c) } label: {
                                    Rectangle().fill(Color(nsColor: c)).frame(width: 16, height: 16)
                                        .overlay(Rectangle().strokeBorder(MTheme.hairlineStrong, lineWidth: 0.5))
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                }
                .padding(.top, 2)
                VStack(spacing: 4) {
                    ColorPicker("", selection: activeColor, supportsOpacity: false).labelsHidden().help(T("Другие цвета"))
                    icon("arrow.left.arrow.right", T("Поменять цвета")) { m.swapColors() }
                }
                .padding(.top, 2)
            }
        }
    }

    /// То же окно коррекции, что у рисунков в «Офисе»
    private var adjustGroup: some View {
        group(T("Коррекция")) {
            Button { if let w = DrawingWindowController.shared.host { m.adjust(over: w) } } label: {
                VStack(spacing: 2) {
                    Image(systemName: "slider.horizontal.3").font(.system(size: 20)).foregroundColor(DTint.orange).frame(height: 24)
                    Text(T("Коррекция")).font(.system(size: 10)).lineLimit(1).fixedSize()
                }
                .frame(minWidth: 58).padding(.vertical, 4).padding(.horizontal, 3)
            }
            .buttonStyle(DRibbonStyle())
            .help(T("Коррекция: свет, цвет, фильтры, объём и поворот. Правится весь рисунок или выделенная часть"))
        }
    }

    private var ribbon: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(alignment: .top, spacing: 0) {
                fileGroup; sep
                clipGroup; sep
                imageGroup; sep
                toolsGroup; sep
                brushGroup; sep
                shapesGroup; sep
                sizeGroup; sep
                colorsGroup; sep
                adjustGroup
            }
            .padding(.horizontal, 6).padding(.vertical, 6)
        }
        .frame(height: 80)
        .mZone()
    }

    private var textBar: some View {
        HStack(spacing: 10) {
            Text(T("Шрифт")).font(.system(size: 11)).foregroundColor(.secondary)
            Picker("", selection: $m.fontName) {
                ForEach(Self.fontList.contains(m.fontName) ? Self.fontList : [m.fontName] + Self.fontList, id: \.self) { Text($0).tag($0) }
            }
            .labelsHidden().fixedSize()
            Picker("", selection: $m.fontSize) {
                ForEach(Self.sizes.contains(m.fontSize) ? Self.sizes : (Self.sizes + [m.fontSize]).sorted(), id: \.self) { Text("\($0)").tag($0) }
            }
            .labelsHidden().fixedSize()
            Toggle(isOn: $m.bold) { Text("Ж").fontWeight(.bold).frame(width: 14) }.toggleStyle(.button)
            Toggle(isOn: $m.italic) { Text("К").italic().frame(width: 14) }.toggleStyle(.button)
            Spacer()
        }
        .padding(.horizontal, 10).padding(.vertical, 6)
        .mZone()
    }

    var body: some View {
        VStack(spacing: 8) {
            ribbon
            if m.tool == .text { textBar }
            DCanvasScroll()
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(MTheme.hairline, lineWidth: 0.75).allowsHitTesting(false))
            DStatusBar(m: m, st: m.status)
        }
        .padding(10)
        .frame(minWidth: 900, minHeight: 560)
        .background(MTheme.window)
        .onDrop(of: [UTType.fileURL], isTargeted: $dropTargeted) { providers in
            if let p = providers.first { loadDroppedFile(p) { u in DispatchQueue.main.async { m.open(url: u) } } }
            return true
        }
        .overlay {
            if dropTargeted {
                RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Color.accentColor, style: StrokeStyle(lineWidth: 2, dash: [8, 5])).padding(4).allowsHitTesting(false)
            }
        }
    }
}

struct DStatusBar: View {
    @ObservedObject var m: DModel
    @ObservedObject var st: DStatus

    var body: some View {
        HStack(spacing: 16) {
            HStack(spacing: 4) {
                Image(systemName: "scope").foregroundColor(.secondary)
                Text(st.cursor.map { "\(Int($0.x)), \(Int($0.y)) " + T("пикс.") } ?? "")
            }
            .frame(width: 130, alignment: .leading)
            HStack(spacing: 4) {
                Image(systemName: "rectangle.dashed").foregroundColor(.secondary)
                Text(st.selSize.map { "\(Int($0.width)) × \(Int($0.height)) " + T("пикс.") } ?? "")
            }
            .frame(width: 130, alignment: .leading)
            HStack(spacing: 4) {
                Image(systemName: "photo").foregroundColor(.secondary)
                Text("\(m.width) × \(m.height) " + T("пикс."))
            }
            Spacer()
            Button { m.setZoom(m.zoom / 1.25) } label: { Image(systemName: "minus") }.buttonStyle(MIconButtonStyle())
            Slider(value: Binding(get: { log2(Double(m.zoom)) }, set: { m.setZoom(CGFloat(pow(2, $0))) }), in: -3...3).frame(width: 150)
            Button { m.setZoom(m.zoom * 1.25) } label: { Image(systemName: "plus") }.buttonStyle(MIconButtonStyle())
            Text("\(Int((m.zoom * 100).rounded()))%").frame(width: 48, alignment: .trailing)
            Button("1:1") { m.setZoom(1) }.buttonStyle(MIconButtonStyle(side: 28))
        }
        .font(.system(size: 11).monospacedDigit())
        .padding(.horizontal, 12).padding(.vertical, 6)
        .mZone()
    }
}

// MARK: - Окно

final class DrawingWindowController: NSObject, NSWindowDelegate {
    static let shared = DrawingWindowController()
    private var window: NSWindow?
    var host: NSWindow? { window }

    func show(files: [URL] = []) {
        if window == nil {
            let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1260, height: 800),
                             styleMask: [.titled, .closable, .miniaturizable, .resizable],
                             backing: .buffered, defer: false)
            w.isReleasedWhenClosed = false
            w.minSize = NSSize(width: 900, height: 560)
            w.contentView = NSHostingView(rootView: LangRefresh { DPanel(m: DModel.shared) }.mToolStyle())
            w.delegate = self
            if !w.setFrameUsingName("DrawingWindow") { w.center() }
            w.setFrameAutosaveName("DrawingWindow")
            window = w
            DModel.shared.onTitle = { [weak self] in self?.window?.title = DModel.shared.title }
            NotificationCenter.default.addObserver(self, selector: #selector(languageChanged), name: .languageChanged, object: nil)
        }
        window?.title = DModel.shared.title
        NSApp.windows.compactMap { $0 as? PopupWindow }.forEach { $0.orderOut(nil) }
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
        if let f = files.first { DModel.shared.open(url: f) }
    }

    @objc private func languageChanged() { window?.title = DModel.shared.title }

    func windowWillClose(_ notification: Notification) {
        DModel.shared.saveState(final: true)
        DModel.shared.onTitle = nil
        NotificationCenter.default.removeObserver(self, name: .languageChanged, object: nil)
        let w = window
        window = nil
        unloadClosedWindow(w)
    }
}

