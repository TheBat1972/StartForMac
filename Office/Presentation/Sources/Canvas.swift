// Рабочее поле: слайд, рамки выделения, перетаскивание, набор текста прямо на слайде.
import AppKit
import Combine
import SwiftUI

/// Держит слайд по центру, когда он меньше окна
final class CenterClip: NSClipView {
    override func constrainBoundsRect(_ r: NSRect) -> NSRect {
        var b = super.constrainBoundsRect(r)
        guard let d = documentView else { return b }
        if b.width > d.frame.width { b.origin.x = (d.frame.width - b.width) / 2 }
        if b.height > d.frame.height { b.origin.y = (d.frame.height - b.height) / 2 }
        return b
    }
}

final class CanvasScroll: NSScrollView {
    weak var editor: Editor?
    var fits = true          // масштаб следует за размером окна, пока его не изменили вручную
    private var watching = false

    func setup() {
        guard !watching else { return }
        watching = true
        NotificationCenter.default.addObserver(forName: NSScrollView.didEndLiveMagnifyNotification, object: self, queue: .main) { [weak self] _ in
            guard let s = self else { return }
            s.fits = false; s.editor?.zoom = Double(s.magnification); s.documentView?.needsDisplay = true
        }
    }
    override func layout() { super.layout(); if fits { fit() } }

    func fit() {
        guard let d = editor?.deck.size, contentSize.width > 40, contentSize.height > 40 else { return }
        fits = true
        let m = min((contentSize.width - 36) / d.width, (contentSize.height - 36) / d.height)
        set(m)
    }
    func set(_ m: CGFloat) {
        guard let c = documentView as? CanvasView else { return }
        let v = min(max(m, minMagnification), maxMagnification)
        if abs(v - magnification) > 0.0005 { setMagnification(v, centeredAt: NSPoint(x: c.bounds.midX, y: c.bounds.midY)) }
        contentView.scroll(to: contentView.constrainBoundsRect(NSRect(x: c.bounds.midX - contentView.bounds.width / 2, y: c.bounds.midY - contentView.bounds.height / 2,
                                                                      width: contentView.bounds.width, height: contentView.bounds.height)).origin)
        reflectScrolledClipView(contentView)
        let e = editor
        DispatchQueue.main.async { if let e = e, abs(e.zoom - Double(v)) > 0.0005 { e.zoom = Double(v) } }
        c.needsDisplay = true
    }
    func zoom(_ m: Double) { fits = false; set(CGFloat(m)) }

    // Колёсико листает слайды, как в PowerPoint; с ⌘ меняет масштаб. Увеличенный слайд сначала прокручивается до края
    private var pager = WheelPager()
    override func scrollWheel(with ev: NSEvent) {
        guard let e = editor, let c = documentView as? CanvasView else { super.scrollWheel(with: ev); return }
        if c.ink.glide(ev) { return }        // при рисовании на трекпаде два пальца двигают перо
        let dy = ev.scrollingDeltaY
        if ev.modifierFlags.contains(.command) {
            guard dy != 0 else { return }
            zoom(Double(magnification) * (ev.hasPreciseScrollingDeltas ? exp(Double(dy) * 0.006) : (dy > 0 ? 1.1 : 1 / 1.1)))
            return
        }
        // Пальцы на трекпаде (и на Magic Mouse) только двигают поле, листает лишь настоящее колёсико
        if !ev.phase.isEmpty || !ev.momentumPhase.isEmpty { super.scrollWheel(with: ev); return }
        if abs(ev.scrollingDeltaX) > abs(dy) || !ev.modifierFlags.intersection([.shift, .option, .control]).isEmpty { super.scrollWheel(with: ev); return }
        let see = contentView.bounds, top = CanvasView.margin, low = top + e.deck.size.height
        let whole = see.height >= e.deck.size.height - 1
        guard whole || (dy < 0 && see.maxY >= low - 1) || (dy > 0 && see.minY <= top + 1) else { super.scrollWheel(with: ev); return }
        let d = pager.turn(ev), was = e.index
        guard d != 0 else { return }
        e.go(e.index + d)
        // Следующий слайд начинается сверху, предыдущий — снизу
        if !whole, e.index != was {
            contentView.scroll(to: NSPoint(x: see.minX, y: d > 0 ? top - 12 : low - see.height + 12))
            reflectScrolledClipView(contentView)
        }
        c.needsDisplay = true
    }
}

/// Превращает вращение колёсика или движение по трекпаду в шаги по одному слайду
struct WheelPager {
    private var sum = 0.0, last = 0.0
    /// 1 — вперёд, −1 — назад, 0 — ещё рано
    mutating func turn(_ ev: NSEvent) -> Int {
        let dy = Double(ev.scrollingDeltaY), fine = ev.hasPreciseScrollingDeltas
        guard ev.momentumPhase.isEmpty, dy != 0 else { return 0 }       // по инерции слайды не пролетают
        if fine {
            if ev.phase == .began { sum = 0 }
            sum += dy
            guard abs(sum) >= 40 else { return 0 }
        } else { sum = dy }
        guard ev.timestamp - last > (fine ? 0.25 : 0.08) else { return 0 }
        let r = sum < 0 ? 1 : -1
        last = ev.timestamp; sum = 0
        return r
    }
}

/// Поле набора поверх слайда; команды форматирования идут через ленту, чтобы попадать в разметку файла
final class SlideTextView: NSTextView {
    weak var canvas: CanvasView?
    override func keyDown(with e: NSEvent) {
        if e.keyCode == 53 {
            if canvas?.e.tool == "painter" { canvas?.e.tool = nil } else { canvas?.commitText(keepSelection: true) }
            return
        }
        super.keyDown(with: e)
    }
    override func mouseDown(with e: NSEvent) {
        if e.clickCount == 2, canvas?.openMath(convert(e.locationInWindow, from: nil)) == true { return }
        super.mouseDown(with: e)          // возвращается, когда мышь отпустили: выделение уже готово
        canvas?.paintSelection()
    }
    override func insertTab(_ sender: Any?) {
        // В начале абзаца Tab меняет уровень списка, в таблице ведёт в следующую ячейку
        if let c = canvas, c.editingCell { c.nextCell(1); return }
        if atParagraphStart { canvas?.apply(para: .level(1)) } else { super.insertTab(sender) }
    }
    override func insertBacktab(_ sender: Any?) {
        if let c = canvas, c.editingCell { c.nextCell(-1) } else { canvas?.apply(para: .level(-1)) }
    }
    private var atParagraphStart: Bool {
        let r = selectedRange(), s = string as NSString
        return s.paragraphRange(for: NSRange(location: r.location, length: 0)).location == r.location
    }
    override var spellCheckerDocumentTag: Int { Spelling.tag }     // пропущенные слова общие со всей презентацией
    /// При наборе действуют те же правила, что и на слайде: названия вроде iPhone и английские слова в русской фразе не подчёркиваются
    override func setSpellingState(_ value: Int, range r: NSRange) {
        var v = value
        let s = string as NSString
        if v != 0, r.length > 0, NSMaxRange(r) <= s.length {
            let p = s.paragraphRange(for: r)
            let bad = Spelling.errors(s.substring(with: p)).contains { NSIntersectionRange(NSRange(location: $0.location + p.location, length: $0.length), r).length > 0 }
            if !bad { v = 0 }
        }
        super.setSpellingState(v, range: r)
    }
    /// Ошибки в уже набранном тексте видны сразу; сам текст при этом не меняется
    @objc func markErrors() {
        let n = (string as NSString).length
        guard n > 0 else { return }
        super.setSpellingState(0, range: NSRange(location: 0, length: n))
        guard Spelling.live else { return }
        for f in Spelling.flaws(string) where NSMaxRange(f.range) <= n {
            let look: NSAttributedString.SpellingState = f.kind == .word ? .spelling : .grammar
            super.setSpellingState(look.rawValue, range: f.range)
        }
    }
    override func paste(_ sender: Any?) {
        if let x = NSPasteboard.general.string(forType: FormulaModel.clip), let c = canvas {
            let look = (typingAttributes[.pxRun] as? XBox).flatMap { Equation.run($0.node) }
            c.putMath(Equation.node(OMML.read(XNode.make(x)), look, alone: false), selectedRange())
            return
        }
        pasteAsPlainText(sender)
    }
    /// Выбранная формула копируется формулой, а для других программ — записью LaTeX
    override func copy(_ sender: Any?) {
        let r = selectedRange()
        guard r.length == 1, let n = canvas?.math(at: r.location) else { super.copy(sender); return }
        FormulaModel(Equation.root(n), alone: false).copy()
    }
    override func cut(_ sender: Any?) {
        let r = selectedRange()
        guard r.length == 1, canvas?.math(at: r.location) != nil else { super.cut(sender); return }
        copy(sender); insertText("", replacementRange: r)
    }
    override var isOpaque: Bool { false }
    override func changeFont(_ sender: Any?) {}
    override func changeColor(_ sender: Any?) {}
}

final class CanvasView: NSView, NSTextViewDelegate {
    unowned let e: Editor
    static let margin: CGFloat = 400
    private var slideSize: CGSize { e.deck.size }
    var k: CGFloat { max(0.05, enclosingScrollView?.magnification ?? 1) }

    private var badges: [(box: CGRect, index: Int)] = [], wayEnd: CGPoint?       // значки эффектов на слайде; конец пути, который тянут
    private enum Drag { case none, way(Int), move, resize(Int), rotate, marquee, create, pending(Int), crop(Int) }
    private var drag = Drag.none
    private var start = CGPoint.zero, last = CGPoint.zero
    private var startFrames: [Int: Frame] = [:]
    private var overrides: [Int: Frame] = [:]
    private var guides: [(CGPoint, CGPoint)] = []
    private var plug: Wires.Site?, socket: Wires.Site?      // к чему прилип конец линии и откуда она начата
    private var baseSelection = Set<Int>()
    private(set) lazy var films = FilmStage(self)
    private var filmPress = false
    private(set) lazy var ink = InkHand(self)
    func takeFocus() { window?.makeFirstResponder(self); needsDisplay = true }

    init(_ e: Editor) {
        self.e = e
        super.init(frame: .zero)
        registerForDraggedTypes([.fileURL, .png, .tiff, .string])
        allowedTouchTypes = [.indirect]       // пальцы на трекпаде: для рисования
        camWatch = Cam.shared.$live.removeDuplicates().dropFirst().receive(on: DispatchQueue.main).sink { [weak self] _ in self?.syncCam() }
        resize()
    }
    required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    private func resize() {
        let s = slideSize, f = NSRect(x: 0, y: 0, width: s.width + 2 * CanvasView.margin, height: s.height + 2 * CanvasView.margin)
        if f.size != frame.size { frame = f; (enclosingScrollView as? CanvasScroll)?.fit() }
    }

    private var transit: TransitView?
    private var acting: AnimView?
    func stopPreview() { transit?.close(); transit = nil; acting?.close(); acting = nil }
    func preview(_ s: AnimStage) {
        let v = AnimView(NSRect(origin: CGPoint(x: CanvasView.margin, y: CanvasView.margin), size: slideSize))
        addSubview(v)
        acting = v
        v.run(s)
    }
    func preview(_ p: TransitPlay, _ scale: CGFloat) {
        let v = TransitView(NSRect(origin: CGPoint(x: CanvasView.margin, y: CanvasView.margin), size: slideSize))
        addSubview(v)
        transit = v
        v.run(p, scale: scale)
    }

    func reload() { stopPreview(); resize(); needsDisplay = true; window?.invalidateCursorRects(for: self); syncFilm() }

    /// Плеер есть, пока на слайде выбрано одно видео; стоит он ровно на месте объекта
    func syncFilm() {
        syncCam()
        guard window != nil, crop == nil, e.selection.count == 1, let i = e.selection.first, let n = node(i), n.local == "pic", [.video, .sound].contains(ObjectKind.of(n)),
              let r = makeRenderer(), let it = r.items().first(where: { $0.path == [i] }) else { films.close(); return }
        films.show(it, r)
    }
    /// Живая камера на месте камео, пока её попросили показать
    func syncCam() {
        guard window != nil, crop == nil, e.liveCam, Show.current == nil, let i = e.cameo, let n = node(i), !Cameo.isTaken(n), let r = makeRenderer(), let it = r.items().first(where: { $0.path == [i] }) else {
            if !cams.hollow.isEmpty { needsDisplay = true }
            cams.close()
            return
        }
        let was = cams.hollow
        cams.show(it, r)
        if was != cams.hollow { needsDisplay = true }
    }
    private(set) lazy var cams = CamStage(self)
    private var camWatch: AnyCancellable?
    override func viewWillMove(toWindow w: NSWindow?) { super.viewWillMove(toWindow: w); if w == nil { films.close(); cams.close() } }

    /// Щелчок по значку в середине видео запускает его, двойной щелчок в любом месте — пуск и пауза
    private func startsFilm(_ ev: NSEvent, _ p: CGPoint, _ r: Renderer) -> Bool {
        guard e.tool == nil, let it = r.hit(p, r.items()), it.path.count == 1, [.video, .sound].contains(ObjectKind.of(it.node)) else { return false }
        let f = it.frame, q = p.applying(f.transform(flip: false).inverted())
        if hypot(q.x - f.center.x, q.y - f.center.y) < CGFloat(min(f.w, f.h) * 0.09) + 4 / k {
            return ev.clickCount == 1 && !(e.selection == [it.path[0]] && films.film?.playing == true)
        }
        return ev.clickCount == 2
    }

    func toSlide(_ ev: NSEvent) -> CGPoint {
        let p = convert(ev.locationInWindow, from: nil)
        return CGPoint(x: p.x - CanvasView.margin, y: p.y - CanvasView.margin)
    }

    private func makeRenderer() -> Renderer? {
        let r = e.renderer
        r?.overrides = overrides
        r?.hidden = target
        r?.skip = crop?.index
        r?.hollow = films.hollow.union(cams.hollow)
        return r
    }

    // MARK: Рисование

    override func draw(_ dirty: NSRect) {
        guard let cg = NSGraphicsContext.current?.cgContext else { return }
        let dark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        cg.setFillColor(NSColor(white: dark ? 0.13 : 0.90, alpha: 1).cgColor); cg.fill(dirty)
        let s = CGRect(origin: CGPoint(x: CanvasView.margin, y: CanvasView.margin), size: slideSize)
        guard let r = makeRenderer() else {
            let a = NSAttributedString(string: T("Нажмите «Создать слайд», чтобы добавить первый слайд"), attributes: [.font: NSFont.systemFont(ofSize: 20), .foregroundColor: NSColor.secondaryLabelColor])
            a.draw(at: NSPoint(x: s.midX - a.size().width / 2, y: s.midY)); return
        }
        cg.saveGState()
        cg.setShadow(offset: CGSize(width: 0, height: -2), blur: 10, color: NSColor.black.withAlphaComponent(dark ? 0.6 : 0.28).cgColor)
        cg.setFillColor(NSColor.white.cgColor); cg.fill(s)
        cg.restoreGState()
        cg.saveGState()
        cg.translateBy(x: s.minX, y: s.minY)
        findSpelling(r)
        r.fine = Double(k * (window?.backingScaleFactor ?? 2))      // с учётом увеличения холста
        r.draw(cg, slideSize)
        FindPanel.model(e)?.paint(cg, r)
        overlay(cg, r)
        cg.restoreGState()
    }

    private static let accent = NSColor(srgbRed: 0.86, green: 0.38, blue: 0.10, alpha: 1)

    /// Точки, к которым крепится линия
    private func drawSites(_ cg: CGContext, _ u: CGFloat) {
        var on = false, skip: Int?
        if case .create = drag, Shapes.line(e.tool ?? "") != nil { on = true }
        if case .resize(let h) = drag, h >= 8, let i = baseSelection.first, node(i)?.local == "cxnSp" { on = true; skip = i }
        if case .none = drag, Shapes.line(e.tool ?? "") != nil { on = true }
        guard on else { return }
        var p = last
        if case .none = drag, let w = window { let q = convert(w.mouseLocationOutsideOfEventStream, from: nil); p = CGPoint(x: q.x - CanvasView.margin, y: q.y - CanvasView.margin) }
        for s in e.sites(p, 16 * u, except: skip) { dot(cg, s.p, u, fill: plug.map { $0.index == s.index && $0.no == s.no } == true ? NSColor.systemGreen : .white) }
        if let s = socket { dot(cg, s.p, u, fill: .systemGreen) }
    }
    private func overlay(_ cg: CGContext, _ r: Renderer) {
        defer { drawSites(cg, 1 / k) }
        let u = 1 / k
        if let c = crop { drawCrop(cg, r, c, u); return }
        // Пунктир пустых заполнителей
        for it in r.items() where it.path.count == 1 && Ctx.ph(it.node) != nil && !e.selection.contains(it.path[0]) && target?.path != it.path {
            guard it.node.first("txBody").map({ b in b.all("p").allSatisfy { !$0.elements.contains { !["pPr", "endParaRPr"].contains($0.local) } } }) ?? false else { continue }
            cg.saveGState()
            cg.concatenate(it.frame.transform(flip: false))
            cg.setStrokeColor(NSColor(white: 0.55, alpha: 0.8).cgColor); cg.setLineWidth(u); cg.setLineDash(phase: 0, lengths: [3 * u, 3 * u])
            cg.stroke(it.frame.rect)
            cg.restoreGState()
        }
        for i in e.selection {
            guard let f = r.topFrame(i) else { continue }
            cg.saveGState()
            cg.concatenate(f.transform(flip: false))
            cg.setStrokeColor(NSColor(white: 0.45, alpha: 1).cgColor); cg.setLineWidth(u)
            if isEditing { cg.setLineDash(phase: 0, lengths: [4 * u, 3 * u]) }
            let box = visualBox(i, f, r)
            if !isLine(i) { cg.stroke(box) }
            cg.setLineDash(phase: 0, lengths: [])
            for (_, p) in handles(i, f, r) { dot(cg, p, u) }
            if e.selection.count == 1, !isLine(i), !isTable(i) {
                let p = rotatePoint(box)
                cg.strokeLineSegments(between: [CGPoint(x: box.midX, y: box.minY), p])
                dot(cg, p, u, fill: CanvasView.accent)
            }
            cg.restoreGState()
        }
        // Подпись типа у рамки: сразу видно, рисунок это, надпись или фигура
        if case .none = drag, !isEditing, e.selection.count == 1, let i = e.selection.first, let f = r.topFrame(i), let n = node(i) {
            let b = visualBox(i, f, r).applying(f.transform(flip: false))
            let s = NSAttributedString(string: ObjectKind.of(n).title, attributes: [.font: NSFont.systemFont(ofSize: 10.5 * u, weight: .medium), .foregroundColor: NSColor.white])
            let z = s.size(), box = CGRect(x: b.minX, y: b.minY - z.height - 11 * u, width: z.width + 10 * u, height: z.height + 3 * u)
            let kind = ObjectKind.of(n)   // цвет подписи — цвет типа, как на ленте
            cg.setFillColor(kind.ns.cgColor)
            cg.addPath(CGPath(roundedRect: box, cornerWidth: 3 * u, cornerHeight: 3 * u, transform: nil)); cg.fillPath()
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = NSGraphicsContext(cgContext: cg, flipped: true)
            s.draw(at: NSPoint(x: box.minX + 5 * u, y: box.minY + 1.5 * u))
            NSGraphicsContext.restoreGraphicsState()
        }
        drawAnims(cg, r, u)
        drawRemarks(cg, u)
        cg.setStrokeColor(NSColor.systemPink.cgColor); cg.setLineWidth(u)
        for g in guides { cg.strokeLineSegments(between: [g.0, g.1]) }
        if case .marquee = drag {
            let m = rect(start, last)
            cg.setFillColor(CanvasView.accent.withAlphaComponent(0.12).cgColor); cg.fill(m)
            cg.setStrokeColor(CanvasView.accent.cgColor); cg.stroke(m)
        }
        if case .create = drag {
            cg.setStrokeColor(CanvasView.accent.cgColor); cg.setLineWidth(1.5 * u)
            if Shapes.line(e.tool ?? "") != nil { cg.strokeLineSegments(between: [start, last]) }
            else {
                let m = rect(start, last)
                cg.translateBy(x: m.minX, y: m.minY)
                for p in Geometry.preset(e.tool == "text" ? "rect" : e.tool ?? "rect", Double(m.width), Double(m.height), [:]).parts { cg.addPath(p.path) }
                cg.strokePath()
            }
        }
    }

    // MARK: Анимация на слайде

    private func pathOf(_ a: Anim, _ r: Renderer) -> [CGPoint]? {
        guard let s = a.path, let o = e.animObject(a.spid), let f = r.topFrame(o) else { return nil }
        let z = slideSize, c = f.center
        return AnimPath.points(s).map { CGPoint(x: c.x + $0.x * z.width, y: c.y + $0.y * z.height) }
    }
    /// Путь выбранного эффекта, конец которого можно тянуть; замкнутый путь тянуть не за что
    private func way(_ r: Renderer) -> (index: Int, end: CGPoint)? {
        guard e.tab == "anim" || e.showAnims, let i = e.currentAnim else { return nil }
        let l = e.anims
        guard i < l.count, let p = pathOf(l[i], r), let a = p.first, let z = p.last, hypot(a.x - z.x, a.y - z.y) > 4 else { return nil }
        return (i, z)
    }
    /// Путь поворачивается и растягивается вслед за своим концом
    private func stretched(_ p: [CGPoint], _ to: CGPoint) -> [CGPoint] {
        guard let a = p.first, let z = p.last else { return p }
        let ux = z.x - a.x, uy = z.y - a.y, vx = to.x - a.x, vy = to.y - a.y, d = ux * ux + uy * uy
        guard d > 0.01 else { return p }
        let c = (ux * vx + uy * vy) / d, s = (ux * vy - uy * vx) / d
        return p.map { q in let x = q.x - a.x, y = q.y - a.y; return CGPoint(x: a.x + x * c - y * s, y: a.y + x * s + y * c) }
    }
    private func stretchWay(_ i: Int, _ to: CGPoint, _ r: Renderer) {
        var l = e.anims
        guard i < l.count, let p = pathOf(l[i], r), let a = p.first else { return }
        let z = slideSize
        l[i] = l[i].moving(AnimPath.text(stretched(p, to).map { CGPoint(x: ($0.x - a.x) / z.width, y: ($0.y - a.y) / z.height) }))
        e.setAnims("Анимация", l, pick: i)
    }

    /// Номера щелчков у объектов, как в PowerPoint, и пути перемещения
    private var bubbles: [(box: CGRect, id: String)] = []
    /// Примечания на слайде: облачко с инициалами. В показ и в PDF они не попадают
    private func drawRemarks(_ cg: CGContext, _ u: CGFloat) {
        bubbles = []
        guard e.tab == "review" || e.side == .remarks, !isEditing else { return }
        for r in e.remarks where !r.done || e.showDone || r.id == e.remark {
            let q = r.at ?? CGPoint(x: 8, y: 8), on = r.id == e.remark, w = (on ? 27 : 23) * u, h = (on ? 22 : 19) * u
            let box = CGRect(x: min(max(0, q.x), slideSize.width - w), y: min(max(0, q.y), slideSize.height - h), width: w, height: h)
            bubbles.append((box, r.id))
            let c = Face.tint(r.author), p = CGMutablePath()
            p.addPath(CGPath(roundedRect: box, cornerWidth: 6 * u, cornerHeight: 6 * u, transform: nil))
            p.addLines(between: [CGPoint(x: box.minX + 5 * u, y: box.maxY - u), CGPoint(x: box.minX + 5 * u, y: box.maxY + 5.5 * u), CGPoint(x: box.minX + 12 * u, y: box.maxY - u)]); p.closeSubpath()
            cg.saveGState()
            cg.setAlpha(r.done ? 0.5 : 1)
            cg.setShadow(offset: CGSize(width: 0, height: -1), blur: 3, color: CGColor(gray: 0, alpha: 0.35))
            cg.setFillColor(c.cgColor); cg.addPath(p); cg.fillPath()
            cg.setShadow(offset: .zero, blur: 0, color: nil)
            if on { cg.setStrokeColor(CGColor(gray: 1, alpha: 1)); cg.setLineWidth(1.6 * u); cg.addPath(CGPath(roundedRect: box.insetBy(dx: 1.6 * u, dy: 1.6 * u), cornerWidth: 4.5 * u, cornerHeight: 4.5 * u, transform: nil)); cg.strokePath() }
            let t = NSAttributedString(string: r.initials, attributes: [.font: NSFont.systemFont(ofSize: 10 * u, weight: .bold), .foregroundColor: NSColor.white]), z = t.size()
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = NSGraphicsContext(cgContext: cg, flipped: true)
            t.draw(at: NSPoint(x: box.midX - z.width / 2, y: box.midY - z.height / 2))
            NSGraphicsContext.restoreGraphicsState()
            cg.restoreGState()
        }
    }
    private func drawAnims(_ cg: CGContext, _ r: Renderer, _ u: CGFloat) {
        badges = []
        guard e.tab == "anim" || e.showAnims, !isEditing else { return }
        let l = e.anims, plan = AnimPlan(l, e.part.flatMap { e.deck.tree($0) }), now = e.currentAnim
        var used: [String: Int] = [:]
        for (n, s) in plan.steps.enumerated() {
            for x in s {
                guard let o = e.animObject(x.anim.spid), let f = r.topFrame(o) else { continue }
                let c = x.anim.cls.ns, on = x.index == now
                if var p = pathOf(x.anim, r), p.count > 1 {
                    if on, case .way = drag, let q = wayEnd { p = stretched(p, q) }
                    cg.saveGState()
                    cg.setStrokeColor(c.withAlphaComponent(on ? 1 : 0.55).cgColor); cg.setLineWidth((on ? 2 : 1.3) * u); cg.setLineDash(phase: 0, lengths: [5 * u, 3.5 * u]); cg.setLineJoin(.round)
                    cg.addLines(between: p); cg.strokePath()
                    cg.restoreGState()
                    if let a = p.first, let z = p.last { dot(cg, a, u, fill: Tint.greenNS); dot(cg, z, u * (on ? 1.4 : 1), fill: Tint.redNS) }
                }
                // Одинаковые номера одного объекта, например абзацы одного щелчка, показываются одним значком
                let key = x.anim.spid, k = used[key] ?? 0
                guard k < 6 else { continue }
                used[key] = k + 1
                let b = f.rect.applying(f.transform(flip: false)), w = 19 * u, h = 16 * u
                let box = CGRect(x: max(2 * u, b.minX - w - 5 * u), y: max(2 * u, b.minY) + CGFloat(k) * (h + 2 * u), width: w, height: h)
                badges.append((box, x.index))
                cg.setFillColor((on ? c : c.blended(withFraction: 0.72, of: .white) ?? c).cgColor)
                cg.addPath(CGPath(roundedRect: box, cornerWidth: 4 * u, cornerHeight: 4 * u, transform: nil)); cg.fillPath()
                cg.setStrokeColor(c.cgColor); cg.setLineWidth(u)
                cg.addPath(CGPath(roundedRect: box, cornerWidth: 4 * u, cornerHeight: 4 * u, transform: nil)); cg.strokePath()
                let t = NSAttributedString(string: String(plan.number(n)), attributes: [.font: NSFont.systemFont(ofSize: 10.5 * u, weight: .bold), .foregroundColor: on ? NSColor.white : NSColor(white: 0.15, alpha: 1)]), z = t.size()
                NSGraphicsContext.saveGraphicsState()
                NSGraphicsContext.current = NSGraphicsContext(cgContext: cg, flipped: true)
                t.draw(at: NSPoint(x: box.midX - z.width / 2, y: box.midY - z.height / 2))
                NSGraphicsContext.restoreGraphicsState()
            }
        }
    }

    private func dot(_ cg: CGContext, _ p: CGPoint, _ u: CGFloat, fill: NSColor = .white) {
        let q = CGRect(x: p.x - 4 * u, y: p.y - 4 * u, width: 8 * u, height: 8 * u)
        cg.setFillColor(fill.cgColor); cg.fillEllipse(in: q)
        cg.setStrokeColor(NSColor(white: 0.35, alpha: 1).cgColor); cg.setLineWidth(u); cg.strokeEllipse(in: q)
    }
    private func rect(_ a: CGPoint, _ b: CGPoint) -> CGRect { CGRect(x: min(a.x, b.x), y: min(a.y, b.y), width: abs(a.x - b.x), height: abs(a.y - b.y)) }
    private func rotatePoint(_ b: CGRect) -> CGPoint { CGPoint(x: b.midX, y: b.minY - 24 / k) }

    private func node(_ i: Int) -> XNode? { e.spTree.flatMap { i < $0.kids.count ? $0.kids[i] : nil } }
    private func isLine(_ i: Int) -> Bool { guard let n = node(i) else { return false }; return n.local == "cxnSp" || n.at("spPr/prstGeom")?["prst"] == "line" }
    private func isTable(_ i: Int) -> Bool { node(i)?.at("graphic/graphicData/tbl") != nil }

    private func visualBox(_ i: Int, _ f: Frame, _ r: Renderer) -> CGRect {
        var b = f.rect
        if let n = node(i), Ink.isInk(n) { return b.insetBy(dx: -4, dy: -4) }      // линия бывает совсем плоской, а рамка должна быть видна
        if isTable(i), let it = r.items().first(where: { $0.path == [i] }), let t = r.table(it) { b.size = CGSize(width: t.xs.last ?? f.w, height: t.ys.last ?? f.h) }
        return b
    }

    /// Номера: 0…7 по часовой стрелке от левого верхнего
    private func handles(_ i: Int, _ f: Frame, _ r: Renderer) -> [(Int, CGPoint)] {
        let b = visualBox(i, f, r)
        if isLine(i) {
            // Отражение уже учтено: ручки стоят на концах линии
            let a = CGPoint(x: f.flipH ? b.maxX : b.minX, y: f.flipV ? b.maxY : b.minY), z = CGPoint(x: f.flipH ? b.minX : b.maxX, y: f.flipV ? b.minY : b.maxY)
            return [(8, a), (9, z)]
        }
        return [(0, CGPoint(x: b.minX, y: b.minY)), (1, CGPoint(x: b.midX, y: b.minY)), (2, CGPoint(x: b.maxX, y: b.minY)), (3, CGPoint(x: b.maxX, y: b.midY)),
                (4, CGPoint(x: b.maxX, y: b.maxY)), (5, CGPoint(x: b.midX, y: b.maxY)), (6, CGPoint(x: b.minX, y: b.maxY)), (7, CGPoint(x: b.minX, y: b.midY))]
    }

    private func handleHit(_ p: CGPoint, _ r: Renderer) -> (obj: Int, handle: Int)? {
        let d = 7 / k
        for i in e.selection {
            guard let f = r.topFrame(i) else { continue }
            let q = p.applying(f.transform(flip: false).inverted())
            if e.selection.count == 1, !isLine(i), !isTable(i) {
                let t = rotatePoint(visualBox(i, f, r))
                if hypot(q.x - t.x, q.y - t.y) < d { return (i, -1) }
            }
            for (h, c) in handles(i, f, r) where hypot(q.x - c.x, q.y - c.y) < d { return (i, h) }
        }
        return nil
    }

    // MARK: Мышь

    override func mouseDown(with ev: NSEvent) {
        stopPreview()
        let p = toSlide(ev)
        if e.picked.count > 1, let s = e.part { e.picked = [s] }      // щелчок по самому слайду: дальше речь только о нём
        guard var r = makeRenderer() else { return }
        start = p; last = p; guides = []; overrides = [:]; drag = .none
        filmPress = crop == nil && startsFilm(ev, p, r)
        if let c = crop {
            let q = c.local(p)
            if let h = cropHandle(q, c) { startCrop = c; drag = .crop(h); return }
            if c.box.contains(q) { startCrop = c; drag = .crop(8); NSCursor.closedHand.set(); return }
            applyCrop()   // щелчок мимо рисунка — готово
            return
        }
        if InkHand.on(e.tool) { commitText(); if e.tool != InkHand.way { e.selection = [] }; window?.makeFirstResponder(self); _ = ink.down(ev); return }
        if let t = e.tool, t != "painter" {
            commitText(); drag = .create; e.selection = []
            plug = nil; socket = nil
            if Shapes.line(t) != nil { socket = e.site(p, 11 / k, except: nil); if let s = socket { start = s.p; last = s.p } }
            return
        }
        if let b = bubbles.last(where: { $0.box.insetBy(dx: -3 / k, dy: -3 / k).contains(p) }) { commitText(); e.remark = b.id; e.side = .remarks; return }
        if let b = badges.last(where: { $0.box.insetBy(dx: -2 / k, dy: -2 / k).contains(p) }) {
            commitText()
            if let a = e.anims.indices.contains(b.index) ? e.anims[b.index] : nil, let o = e.animObject(a.spid) { e.selection = [o]; e.animPick = b.index; if e.tab != "anim" { e.tab = "anim" } }
            needsDisplay = true
            return
        }
        if let w = way(r), hypot(p.x - w.end.x, p.y - w.end.y) < 9 / k { commitText(); wayEnd = p; drag = .way(w.index); return }
        if let h = handleHit(p, r) {
            commitText()
            startFrames = Dictionary(uniqueKeysWithValues: e.selection.compactMap { i in r.topFrame(i).map { (i, $0) } })
            drag = h.handle == -1 ? .rotate : .resize(h.handle)
            updateCursor(p)
            baseSelection = [h.obj]
            return
        }
        // Щелчок внутри блока, где уже идёт набор: ставим курсор и выделяем, даже если мышь не точно на буквах
        if let tv = textView, let t = target, let it = r.items().first(where: { $0.path == t.path }), inside(it, p, r), cellMatches(it, p, r) {
            tv.mouseDown(with: ev)
            return
        }
        commitText()
        window?.makeFirstResponder(self)
        if let fresh = makeRenderer() { r = fresh }   // после фиксации текста состав слайда мог измениться
        let hit = r.hit(p, r.items(), tol: 4 / k)
        let add = ev.modifierFlags.contains(.shift) || ev.modifierFlags.contains(.command)
        guard let it = hit else {
            // Двойной щелчок по пустому месту — новая надпись, можно сразу печатать
            if ev.clickCount == 2, !add, e.tool == nil, CGRect(origin: .zero, size: slideSize).contains(p) {
                e.newText(at: p)
                if let q = makeRenderer(), let i = e.selection.first, let new = q.items().first(where: { $0.path == [i] }) { beginEdit(new, at: nil, in: q) }
                return
            }
            if e.tool == "painter" { e.tool = nil }
            baseSelection = add ? e.selection : []
            e.selection = baseSelection
            drag = .marquee; needsDisplay = true
            return
        }
        let i = it.path[0]
        if e.tool == "painter" {
            // По тексту кистью можно провести, выделяя слова; щелчок за рамку красит объект целиком
            let words = e.painter?.run != nil && inside(it, p, r) && (textFirst(it) || (e.painter?.fromText == true && it.node.first("txBody") != nil))
            e.selection = [i]
            if words, beginEdit(it, at: p, in: r) { textView?.mouseDown(with: ev); return }
            e.applyFormat(); needsDisplay = true; return
        }
        if ev.clickCount == 2, it.node.local == "pic", it.path.count == 1, ObjectKind.of(it.node) == .picture { e.selection = [i]; toggleCrop(); return }
        if ev.clickCount == 2, it.node.at("graphic/graphicData/chart") != nil { e.selection = [i]; if e.chart != nil { DispatchQueue.main.async { [e] in e.editChart() } }; return }
        if ev.clickCount == 2 { e.selection = [i]; beginEdit(it, at: p, in: r); return }
        if add { if e.selection.contains(i) { e.selection.remove(i) } else { e.selection.insert(i) }; drag = .none; needsDisplay = true; return }
        // Надпись, заполнитель, таблица: внутри — сразу текст (можно тут же выделять), за рамку — перетаскивание
        if !(e.selection.count > 1 && e.selection.contains(i)), textFirst(it), inside(it, p, r) {
            e.selection = [i]
            if beginEdit(it, at: p, in: r) { textView?.mouseDown(with: ev); return }
        }
        let was = e.selection == [i]
        if !e.selection.contains(i) { e.selection = [i] }
        startFrames = Dictionary(uniqueKeysWithValues: e.selection.compactMap { j in r.topFrame(j).map { (j, $0) } })
        // Щелчок по рамке надписи выбирает её целиком; у фигуры повторный щелчок открывает текст, перетаскивание двигает
        drag = .pending(was && !textFirst(it) && e.selection.count == 1 ? 1 : 0)
        needsDisplay = true
    }

    // MARK: Курсоры и зоны

    /// Блоки, где главное — текст: набор начинается с первого щелчка
    private func textFirst(_ it: Item) -> Bool {
        if it.node.at("graphic/graphicData/tbl") != nil { return true }
        guard it.node.local == "sp", it.node.at("nvSpPr/cNvSpPr/spLocks")?.flag("noTextEdit") != true else { return false }
        return Ctx.ph(it.node) != nil || it.node.at("nvSpPr/cNvSpPr")?["txBox"] == "1"
    }

    /// Внутри блока, а не на его рамке. За рамку блок перетаскивают
    private func inside(_ it: Item, _ p: CGPoint, _ r: Renderer) -> Bool {
        guard it.node.local == "sp" || it.node.at("graphic/graphicData/tbl") != nil else { return false }
        let q = p.applying(it.outer.inverted()).applying(it.frame.transform(flip: false).inverted())
        var box = it.frame.rect
        if let t = r.table(it) { box.size = CGSize(width: t.xs.last ?? it.frame.w, height: t.ys.last ?? it.frame.h) }
        // Текст бывает длиннее самого блока: он тоже считается «внутри»
        if let tv = textView, target?.path == it.path, tv.frame.offsetBy(dx: -CanvasView.margin, dy: -CanvasView.margin).contains(p) { return true }
        let edge = min(6 / k, min(box.width, box.height) * 0.2)
        return box.insetBy(dx: edge, dy: edge).contains(q)
    }
    private func cellMatches(_ it: Item, _ p: CGPoint, _ r: Renderer) -> Bool {
        guard let c = target?.cell else { return true }
        let q = p.applying(it.outer.inverted())
        return r.table(it)?.cells.first(where: { $0.rect.contains(q) }).map { $0.row == c.row && $0.col == c.col } ?? false
    }

    private static func cursor(_ symbol: String, _ angle: Double = 0) -> NSCursor {
        let conf = NSImage.SymbolConfiguration(pointSize: 15, weight: .semibold)
        guard let s = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?.withSymbolConfiguration(conf) else { return .arrow }
        func tint(_ c: NSColor) -> NSImage {
            NSImage(size: s.size, flipped: false) { b in
                s.draw(in: b)
                c.set(); b.fill(using: .sourceAtop)
                return true
            }
        }
        let black = tint(.black), white = tint(.white)
        let img = NSImage(size: NSSize(width: 28, height: 28), flipped: false) { b in
            guard let cg = NSGraphicsContext.current?.cgContext else { return false }
            cg.translateBy(x: b.midX, y: b.midY); cg.rotate(by: CGFloat(-angle * .pi / 180))
            func put(_ i: NSImage, _ dx: CGFloat, _ dy: CGFloat) { i.draw(in: NSRect(x: dx - i.size.width / 2, y: dy - i.size.height / 2, width: i.size.width, height: i.size.height)) }
            for (x, y) in [(-1.2, 0.0), (1.2, 0.0), (0.0, -1.2), (0.0, 1.2), (-0.9, -0.9), (0.9, 0.9), (-0.9, 0.9), (0.9, -0.9)] { put(white, CGFloat(x), CGFloat(y)) }   // белая обводка видна на любом фоне
            put(black, 0, 0)
            return true
        }
        return NSCursor(image: img, hotSpot: NSPoint(x: 14, y: 14))
    }
    private static let moveCursor = CanvasView.cursor("arrow.up.and.down.and.arrow.left.and.right")
    private static let brushCursor = CanvasView.cursor("paintbrush.fill")
    private static let turnCursor = CanvasView.cursor("arrow.clockwise")
    private static let sizeCursors = [0.0, 45.0, 90.0, 135.0].map { CanvasView.cursor("arrow.left.and.right", $0) }

    private func updateCursor(_ p: CGPoint) {
        if let c = crop {
            let q = c.local(p)
            if let h = cropHandle(q, c) { CanvasView.sizeCursors[[1, 2, 3, 0, 1, 2, 3, 0][h]].set() }
            else if c.box.contains(q) { NSCursor.openHand.set() } else { NSCursor.arrow.set() }
            return
        }
        if e.tool == "painter" { CanvasView.brushCursor.set(); return }
        if let c = ink.cursor() { c.set(); return }
        if e.tool != nil { NSCursor.crosshair.set(); return }
        guard let r = makeRenderer() else { NSCursor.arrow.set(); return }
        if let h = handleHit(p, r) {
            if h.handle == -1 { CanvasView.turnCursor.set(); return }
            if h.handle >= 8 { NSCursor.crosshair.set(); return }
            // Стрелка идёт вдоль направления растягивания, с учётом поворота объекта
            let base = [45.0, 90, 135, 0, 45, 90, 135, 0][h.handle] + (r.topFrame(h.obj)?.rot ?? 0)
            let n = Int((base / 45).rounded()) % 4
            CanvasView.sizeCursors[(n + 4) % 4].set()
            return
        }
        guard let it = r.hit(p, r.items(), tol: 4 / k) else { NSCursor.arrow.set(); return }
        let typing = target?.path == it.path
        let several = e.selection.count > 1 && e.selection.contains(it.path[0])
        if !several, typing || textFirst(it), inside(it, p, r) { NSCursor.iBeam.set() } else { CanvasView.moveCursor.set() }
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        for a in trackingAreas where a.owner === self { removeTrackingArea(a) }
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .cursorUpdate, .activeInKeyWindow, .inVisibleRect], owner: self, userInfo: nil))
    }
    override func mouseMoved(with ev: NSEvent) { ink.moved(ev); updateCursor(toSlide(ev)); if Shapes.line(e.tool ?? "") != nil { needsDisplay = true } }
    override func touchesBegan(with ev: NSEvent) { ink.touch(ev) }
    override func touchesEnded(with ev: NSEvent) { ink.touch(ev) }
    override func touchesCancelled(with ev: NSEvent) { ink.touch(ev) }
    override func cursorUpdate(with ev: NSEvent) { updateCursor(toSlide(ev)) }
    override func mouseExited(with ev: NSEvent) { NSCursor.arrow.set() }

    override func mouseDragged(with ev: NSEvent) {
        if ink.busy { ink.drag(ev); return }
        let p = toSlide(ev), shift = ev.modifierFlags.contains(.shift)
        last = p
        autoscroll(with: ev)
        let dx = Double(p.x - start.x), dy = Double(p.y - start.y)
        switch drag {
        case .pending: if hypot(dx, dy) > Double(3 / k) { drag = .move; CanvasView.moveCursor.set(); mouseDragged(with: ev) }
        case .move:
            var mx = dx, my = dy
            if shift { if abs(mx) > abs(my) { my = 0 } else { mx = 0 } }
            if !ev.modifierFlags.contains(.command) { (mx, my) = snap(mx, my) } else { guides = [] }
            overrides = startFrames.mapValues { var f = $0; f.x += mx; f.y += my; return f }
            overrides.merge(e.wires(overrides)) { a, _ in a }
        case .resize(let h):
            plug = nil
            if h >= 8, let i = baseSelection.first, node(i)?.local == "cxnSp", let f = startFrames[i] {
                // Конец линии прилипает к сторонам фигур
                plug = e.site(p, 11 / k, except: i)
                var q = Wires.ends(f)
                if let s = plug { if h == 8 { q.a = s.p } else { q.z = s.p } } else {
                    var g = CGPoint(x: (h == 8 ? q.a.x : q.z.x) + CGFloat(dx), y: (h == 8 ? q.a.y : q.z.y) + CGFloat(dy))
                    let o = h == 8 ? q.z : q.a
                    if shift || abs(g.x - o.x) < 3 / k || abs(g.y - o.y) < 3 / k { if abs(g.x - o.x) < abs(g.y - o.y) { g.x = o.x } else { g.y = o.y } }
                    if h == 8 { q.a = g } else { q.z = g }
                }
                overrides = [i: Wires.frame(q.a, q.z, rot: node(i).map { Wires.isBent($0) } == true ? f.rot : 0)]
            } else {
                overrides = resized(h, dx, dy, keep: shift, center: ev.modifierFlags.contains(.option))
                overrides.merge(e.wires(overrides)) { a, _ in a }
            }
        case .rotate:
            guard let i = baseSelection.first, var f = startFrames[i] else { break }
            var a = atan2(Double(p.y - f.center.y), Double(p.x - f.center.x)) * 180 / .pi + 90
            if shift { a = (a / 15).rounded() * 15 } else { for q in stride(from: -360.0, through: 360, by: 90) where abs(a - q) < 2 { a = q } }
            f.rot = a
            overrides = [i: f]
            overrides.merge(e.wires(overrides)) { a, _ in a }
        case .create:
            if shift { constrain(&last) }
            if Shapes.line(e.tool ?? "") != nil { plug = e.site(p, 11 / k, except: nil); if let s = plug { last = s.p } }
        case .crop(let h): moveCrop(h, p)
        case .way: wayEnd = p
        default: break
        }
        needsDisplay = true
        if films.film != nil || e.liveCam { syncFilm() }
    }

    private func constrain(_ q: inout CGPoint) {
        let dx = Double(q.x - start.x), dy = Double(q.y - start.y)
        if Shapes.line(e.tool ?? "") != nil {
            let a = (atan2(dy, dx) / (.pi / 4)).rounded() * .pi / 4, l = hypot(dx, dy)
            q = P(Double(start.x) + l * cos(a), Double(start.y) + l * sin(a))
        } else {
            // Обычная фигура становится ровной, своя сохраняет пропорции
            let o = Shapes.own[e.tool ?? ""], r = o.map { $0.h / max($0.w, 1) } ?? 1
            let m = max(abs(dx), abs(dy) / max(r, 0.01)), n = m * r
            q = P(Double(start.x) + (dx < 0 ? -m : m), Double(start.y) + (dy < 0 ? -n : n))
        }
    }

    /// Прилипание к центру и краям слайда и к соседним объектам
    private func snap(_ dx: Double, _ dy: Double) -> (Double, Double) {
        guides = []
        guard let a = startFrames.values.first else { return (dx, dy) }
        var box = a.rect
        for f in startFrames.values { box = box.union(f.rect) }
        box = box.offsetBy(dx: CGFloat(dx), dy: CGFloat(dy))
        let s = slideSize, tol = 5 / k
        var vx: [CGFloat] = [0, s.width / 2, s.width], vy: [CGFloat] = [0, s.height / 2, s.height]
        if let r = e.renderer { for i in (e.spTree?.kids ?? []).indices where startFrames[i] == nil { if let f = r.topFrame(i), f.w > 0 || f.h > 0 { vx += [f.rect.minX, f.rect.midX, f.rect.maxX]; vy += [f.rect.minY, f.rect.midY, f.rect.maxY] } } }
        func best(_ mine: [CGFloat], _ lines: [CGFloat]) -> (CGFloat, CGFloat)? {
            var b: (CGFloat, CGFloat)?
            for m in mine { for l in lines where abs(l - m) < tol && (b == nil || abs(l - m) < abs(b!.0)) { b = (l - m, l) } }
            return b
        }
        var ox = dx, oy = dy
        if let b = best([box.minX, box.midX, box.maxX], vx) { ox += Double(b.0); guides.append((CGPoint(x: b.1, y: 0), CGPoint(x: b.1, y: s.height))) }
        if let b = best([box.minY, box.midY, box.maxY], vy) { oy += Double(b.0); guides.append((CGPoint(x: 0, y: b.1), CGPoint(x: s.width, y: b.1))) }
        return (ox, oy)
    }

    private func resized(_ h: Int, _ dx0: Double, _ dy0: Double, keep: Bool, center: Bool) -> [Int: Frame] {
        guard let i = baseSelection.first, let f = startFrames[i] else { return [:] }
        if h >= 8 {   // концы линии
            var a = CGPoint(x: f.flipH ? f.x + f.w : f.x, y: f.flipV ? f.y + f.h : f.y), z = CGPoint(x: f.flipH ? f.x : f.x + f.w, y: f.flipV ? f.y : f.y + f.h)
            let t = f.transform(flip: false)
            a = a.applying(t); z = z.applying(t)
            var q = CGPoint(x: (h == 8 ? a.x : z.x) + CGFloat(dx0), y: (h == 8 ? a.y : z.y) + CGFloat(dy0))
            let o = h == 8 ? z : a
            if keep || abs(q.x - o.x) < 3 / k || abs(q.y - o.y) < 3 / k { if abs(q.x - o.x) < abs(q.y - o.y) { q.x = o.x } else { q.y = o.y } }
            if h == 8 { a = q } else { z = q }
            return [i: CanvasView.lineFrame(a, z)]
        }
        // Сдвиг мыши — в осях самого объекта
        let c = cos(-f.rot * .pi / 180), s = sin(-f.rot * .pi / 180)
        let dx = dx0 * c - dy0 * s, dy = dx0 * s + dy0 * c
        let left = [0, 6, 7].contains(h), right = [2, 3, 4].contains(h), top = [0, 1, 2].contains(h), bottom = [4, 5, 6].contains(h)
        let m = center ? 2.0 : 1.0
        var w = f.w + (right ? dx : (left ? -dx : 0)) * m, hh = f.h + (bottom ? dy : (top ? -dy : 0)) * m
        w = max(1, w); hh = max(1, hh)
        let corner = (left || right) && (top || bottom)
        let hand = node(i).map { Ink.isInk($0) } ?? false, pic = hand || node(i)?.local == "pic"
        if corner, keep || pic, f.w > 0, f.h > 0 {   // рисунок за угол всегда меняется пропорционально
            let q = hand ? (f.w >= f.h ? w / f.w : hh / f.h) : max(w / f.w, hh / f.h); w = f.w * q; hh = f.h * q
        }
        var g = f
        g.w = w; g.h = hh
        // Противоположная сторона остаётся на месте и у повёрнутого объекта
        let ax = center ? 0 : (left ? 0.5 : (right ? -0.5 : 0)), ay = center ? 0 : (top ? 0.5 : (bottom ? -0.5 : 0))
        let r = f.rot * .pi / 180
        let ox = ax * f.w - ax * w, oy = ay * f.h - ay * hh
        let cx = Double(f.center.x) + ox * cos(r) - oy * sin(r), cy = Double(f.center.y) + ox * sin(r) + oy * cos(r)
        g.x = cx - w / 2; g.y = cy - hh / 2
        var out = [i: g]
        for (j, o) in startFrames where j != i && f.w > 0 && f.h > 0 { var q = o; q.w = o.w * w / f.w; q.h = o.h * hh / f.h; out[j] = q }
        return out
    }

    static func lineFrame(_ a: CGPoint, _ z: CGPoint) -> Frame {
        Frame(x: Double(min(a.x, z.x)), y: Double(min(a.y, z.y)), w: Double(abs(a.x - z.x)), h: Double(abs(a.y - z.y)), flipH: z.x < a.x, flipV: z.y < a.y)
    }

    override func mouseUp(with ev: NSEvent) {
        if ink.busy { ink.up(ev); return }
        let d = drag, ov = overrides
        drag = .none; overrides = [:]; guides = []
        defer { plug = nil; socket = nil }
        switch d {
        case .move: e.setFrames("Перемещение", ov)
        case .way(let i): if let r = e.renderer, let q = wayEnd { stretchWay(i, q, r) }; wayEnd = nil
        case .resize:
            if ov.isEmpty { break }
            if case .resize(let h) = d, h >= 8, ov.count == 1, let i = ov.keys.first, let f = ov[i], node(i)?.local == "cxnSp" {
                let q = Wires.ends(f), s = plug
                e.edit("Размер") { e.attach(i, q.a, q.z, from: h == 8 ? s : nil, to: h == 9 ? s : nil, keep: (h == 9, h == 8)) }
                plug = nil
                break
            }
            e.edit("Размер") { e.scaleFormulas(startFrames, ov); e.setFrames("Размер", ov); refit(Array(ov.keys)) }
        case .rotate: e.setFrames("Поворот", ov)
        case .pending(let q):
            if q == 1, ev.clickCount == 1, let r = makeRenderer(), let it = r.hit(start, r.items()) { beginEdit(it, at: start, in: r) }
            else if e.selection.count > 1, let r = makeRenderer(), let it = r.hit(start, r.items()) { e.selection = [it.path[0]] }
        case .marquee:
            let m = rect(start, last)
            if m.width > 2 || m.height > 2, let r = makeRenderer() {
                for i in (e.spTree?.kids ?? []).indices { if let f = r.topFrame(i), m.contains(f.rect) { baseSelection.insert(i) } }
                e.selection = baseSelection
            }
        case .create: finishCreate()
        case .crop, .none: break
        }
        needsDisplay = true
        if films.film != nil || e.liveCam { syncFilm() }
        if filmPress, hypot(last.x - start.x, last.y - start.y) < 3 / k { films.film?.toggle() }
        filmPress = false
        updateCursor(toSlide(ev))
    }

    private func refit(_ ids: [Int]) {
        guard let r = e.renderer, let p = e.part else { return }
        let t = e.deck.edit(p).at("cSld/spTree")
        for i in ids { if let n = t.flatMap({ i < $0.kids.count ? $0.kids[i] : nil }), let b = n.first("txBody") { Editor.fit(r.ctx, n, b) } }
    }

    private func finishCreate() {
        guard let t = e.tool else { return }
        e.tool = nil
        let small = hypot(last.x - start.x, last.y - start.y) < 4
        let m = rect(start, last)
        if t == "text" {
            e.addShape("text", small ? Frame(x: Double(start.x), y: Double(start.y) - 3.6 - (Double(Habit.text("size") ?? "") ?? 18) * 0.6, w: 10, h: 29) : Frame(x: Double(m.minX), y: Double(m.minY), w: max(40, Double(m.width)), h: 29))
            if let r = makeRenderer(), let i = e.selection.first, let it = r.items().first(where: { $0.path == [i] }) { beginEdit(it, at: nil, in: r) }
        } else if Shapes.line(t) != nil {
            let a = start, z = small ? CGPoint(x: start.x + 120, y: start.y) : last, one = socket, two = small ? nil : plug
            e.edit("Линия") {
                e.addShape(t, CanvasView.lineFrame(a, z))
                if let i = e.selection.first, one != nil || two != nil { e.attach(i, a, z, from: one, to: two) }
            }
        } else { let z = Shapes.size(t); e.addShape(t, small ? Frame(x: Double(start.x), y: Double(start.y), w: Double(z.width), h: Double(z.height)) : Frame(x: Double(m.minX), y: Double(m.minY), w: Double(m.width), h: Double(m.height))) }
    }


    // MARK: Обрезка рисунка

    /// Всё в осях самого рисунка: поворот учитывается вокруг его прежней середины
    struct Crop {
        let index: Int, frame: Frame, fill: XNode
        var full: CGRect      // рисунок целиком
        var box: CGRect       // что останется видно
        func local(_ p: CGPoint) -> CGPoint { p.applying(frame.transform(flip: false).inverted()) }
    }
    private var crop: Crop?
    private var startCrop: Crop?
    private var firstFull = CGRect.zero   // с чего начали: чтобы не записывать правку без изменений

    func toggleCrop() {
        if crop != nil { applyCrop(); return }
        commitText()
        guard e.selection.count == 1, let i = e.selection.first, let n = node(i), n.local == "pic", let bf = n.first("blipFill"), bf.first("tile") == nil,
              let f = e.renderer?.topFrame(i), f.w > 1, f.h > 1 else { return }
        let s = bf.first("srcRect")
        var l = (s?.dbl("l") ?? 0) / 100000, r = (s?.dbl("r") ?? 0) / 100000, t = (s?.dbl("t") ?? 0) / 100000, b = (s?.dbl("b") ?? 0) / 100000
        if f.flipH { swap(&l, &r) }
        if f.flipV { swap(&t, &b) }
        let w = f.w / max(0.001, 1 - l - r), h = f.h / max(0.001, 1 - t - b)
        crop = Crop(index: i, frame: f, fill: bf, full: R(f.x - w * l, f.y - h * t, w, h), box: f.rect)
        startCrop = crop
        firstFull = crop?.full ?? .zero
        e.cropping = true
        syncFilm()       // на время обрезки плеер уходит
        window?.makeFirstResponder(self)
        needsDisplay = true
    }

    private func cancelCrop() {
        guard crop != nil else { return }
        crop = nil; drag = .none
        e.cropping = false
        syncFilm()
        needsDisplay = true
    }

    private func applyCrop() {
        guard let c = crop else { return }
        cancelCrop()
        let same = abs(c.box.minX - c.frame.rect.minX) < 0.05 && abs(c.box.minY - c.frame.rect.minY) < 0.05 && abs(c.box.width - c.frame.rect.width) < 0.05
            && abs(c.box.height - c.frame.rect.height) < 0.05 && abs(c.full.minX - firstFull.minX) < 0.05 && abs(c.full.minY - firstFull.minY) < 0.05
        if same { return }
        let w = Double(c.full.width), h = Double(c.full.height)
        var l = Double(c.box.minX - c.full.minX) / w, r = Double(c.full.maxX - c.box.maxX) / w
        var t = Double(c.box.minY - c.full.minY) / h, b = Double(c.full.maxY - c.box.maxY) / h
        if c.frame.flipH { swap(&l, &r) }
        if c.frame.flipV { swap(&t, &b) }
        // Середина оставшейся части — на своём месте на слайде, даже у повёрнутого рисунка
        let m = CGPoint(x: c.box.midX, y: c.box.midY).applying(c.frame.transform(flip: false))
        var f = c.frame
        f.w = Double(c.box.width); f.h = Double(c.box.height)
        f.x = Double(m.x) - f.w / 2; f.y = Double(m.y) - f.h / 2
        e.applyCrop(c.index, l: l, t: t, r: r, b: b, f)
    }

    private func cropPoints(_ b: CGRect) -> [CGPoint] {
        [CGPoint(x: b.minX, y: b.minY), CGPoint(x: b.midX, y: b.minY), CGPoint(x: b.maxX, y: b.minY), CGPoint(x: b.maxX, y: b.midY),
         CGPoint(x: b.maxX, y: b.maxY), CGPoint(x: b.midX, y: b.maxY), CGPoint(x: b.minX, y: b.maxY), CGPoint(x: b.minX, y: b.midY)]
    }

    private func cropHandle(_ q: CGPoint, _ c: Crop) -> Int? {
        let d = 10 / k, pts = cropPoints(c.box)
        if let i = pts.indices.first(where: { hypot(pts[$0].x - q.x, pts[$0].y - q.y) < d }) { return i }
        // Край берётся за любое место, не только за середину
        let e = 5 / k, b = c.box
        if q.y > b.minY, q.y < b.maxY { if abs(q.x - b.minX) < e { return 7 }; if abs(q.x - b.maxX) < e { return 3 } }
        if q.x > b.minX, q.x < b.maxX { if abs(q.y - b.minY) < e { return 1 }; if abs(q.y - b.maxY) < e { return 5 } }
        return nil
    }

    private func moveCrop(_ h: Int, _ p: CGPoint) {
        guard var c = startCrop else { return }
        let a = c.local(start), q = c.local(p)
        let dx = q.x - a.x, dy = q.y - a.y
        if h == 8 {   // двигаем рисунок под неподвижной рамкой, не дальше его краёв
            let x = min(max(c.full.minX + dx, c.box.maxX - c.full.width), c.box.minX), y = min(max(c.full.minY + dy, c.box.maxY - c.full.height), c.box.minY)
            c.full.origin = CGPoint(x: x, y: y)
        } else {
            var x0 = c.box.minX, x1 = c.box.maxX, y0 = c.box.minY, y1 = c.box.maxY
            let least: CGFloat = 6
            if [0, 6, 7].contains(h) { x0 = min(max(x0 + dx, min(c.full.minX, x0)), x1 - least) }
            if [2, 3, 4].contains(h) { x1 = max(min(x1 + dx, max(c.full.maxX, x1)), x0 + least) }
            if [0, 1, 2].contains(h) { y0 = min(max(y0 + dy, min(c.full.minY, y0)), y1 - least) }
            if [4, 5, 6].contains(h) { y1 = max(min(y1 + dy, max(c.full.maxY, y1)), y0 + least) }
            c.box = CGRect(x: x0, y: y0, width: x1 - x0, height: y1 - y0)
        }
        crop = c
    }

    private func drawCrop(_ cg: CGContext, _ r: Renderer, _ c: Crop, _ u: CGFloat) {
        cg.saveGState()
        cg.concatenate(c.frame.transform(flip: false))
        func whole() {
            cg.saveGState()
            // Отражение — вокруг середины самого рисунка
            cg.translateBy(x: c.full.midX, y: c.full.midY); cg.scaleBy(x: c.frame.flipH ? -1 : 1, y: c.frame.flipV ? -1 : 1); cg.translateBy(x: -c.full.midX, y: -c.full.midY)
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = NSGraphicsContext(cgContext: cg, flipped: true)
            r.wholePicture(cg, c.fill, c.full)
            NSGraphicsContext.restoreGraphicsState()
            cg.restoreGState()
        }
        whole()
        // Отрезаемое затемнено
        cg.saveGState()
        cg.addRect(c.full.union(c.box)); cg.addRect(c.box); cg.clip(using: .evenOdd)
        cg.setFillColor(NSColor.black.withAlphaComponent(0.55).cgColor); cg.fill(c.full)
        cg.restoreGState()
        cg.setStrokeColor(NSColor.white.withAlphaComponent(0.6).cgColor); cg.setLineWidth(0.75 * u)
        for i in 1...2 {   // линии третей помогают кадрировать
            let x = c.box.minX + c.box.width * CGFloat(i) / 3, y = c.box.minY + c.box.height * CGFloat(i) / 3
            cg.strokeLineSegments(between: [CGPoint(x: x, y: c.box.minY), CGPoint(x: x, y: c.box.maxY), CGPoint(x: c.box.minX, y: y), CGPoint(x: c.box.maxX, y: y)])
        }
        let len = min(16 * u, min(c.box.width, c.box.height) / 3), b = c.box
        for (color, width) in [(NSColor.white, 5.5 * u), (NSColor.black, 3 * u)] {
            cg.setStrokeColor(color.cgColor); cg.setLineWidth(width); cg.setLineCap(.square)
            for (x, sx) in [(b.minX, CGFloat(1)), (b.maxX, CGFloat(-1))] {
                for (y, sy) in [(b.minY, CGFloat(1)), (b.maxY, CGFloat(-1))] {
                    cg.beginPath(); cg.addLines(between: [CGPoint(x: x + sx * len, y: y), CGPoint(x: x, y: y), CGPoint(x: x, y: y + sy * len)]); cg.strokePath()
                }
            }
            for x in [b.minX, b.maxX] { cg.strokeLineSegments(between: [CGPoint(x: x, y: b.midY - len / 2), CGPoint(x: x, y: b.midY + len / 2)]) }
            for y in [b.minY, b.maxY] { cg.strokeLineSegments(between: [CGPoint(x: b.midX - len / 2, y: y), CGPoint(x: b.midX + len / 2, y: y)]) }
        }
        cg.restoreGState()
    }

    override func menu(for ev: NSEvent) -> NSMenu? {
        guard let r = makeRenderer() else { return nil }
        if let it = r.hit(toSlide(ev), r.items()) { if !e.selection.contains(it.path[0]) { commitText(); e.selection = [it.path[0]]; needsDisplay = true } }
        else { commitText(); e.selection = []; needsDisplay = true }
        let m = NSMenu()
        func add(_ t: String, _ f: @escaping () -> Void) {
            let k = Keys.of(T(t))
            m.addItem(ActionItem(T(t), key: k?.key ?? "", k?.mask ?? .command) { f() })
        }
        // Щелчок по подчёркнутому слову: сначала варианты исправления
        let at = toSlide(ev)
        let top = r.hit(at, r.items())?.path      // слово под картинкой не в счёт
        if Spelling.live, let k = r.spellMarks().marks.last(where: { $0.path == top && $0.rect.insetBy(dx: -2, dy: -2).contains(at.applying($0.t.inverted())) }) {
            if k.flaw.kind != .word {
                let i = NSMenuItem(title: T(k.flaw.title), action: nil, keyEquivalent: ""); i.isEnabled = false; m.addItem(i)
                if let x = k.flaw.fix { add(k.flaw.kind == .comma ? "Поставить запятую" : "Исправить") { [e] in e.fixWord(k, x) } }
                add("Больше не показывать") { Punctuation.skip(k.flaw) }
            } else {
            let g = Spelling.guesses(k.flaw.word).prefix(6)
            for w in g {
                let i = ActionItem(w) { [e] in e.fixWord(k, w) }
                i.attributedTitle = NSAttributedString(string: w, attributes: [.font: NSFont.menuFont(ofSize: 0).bold])
                m.addItem(i)
            }
            if g.isEmpty { let i = NSMenuItem(title: T("Похожих слов нет"), action: nil, keyEquivalent: ""); i.isEnabled = false; m.addItem(i) }
            m.addItem(.separator())
            add("Добавить в словарь") { Spelling.learn(k.flaw.word) }
            add("Пропускать везде") { Spelling.ignore(k.flaw.word) }
            }
            add("Проверить всю презентацию…") { [e] in SpellPanel.open(e) }
            m.addItem(.separator())
        }
        add("Вырезать") { [e] in e.cut() }; add("Копировать") { [e] in e.copy() }; add("Вставить") { [e] in e.paste() }
        m.addItem(.separator())
        if let h = r.links().last(where: { $0.contains(at) })?.node { add("Перейти по ссылке") { [e] in e.follow(h) } }
        if !e.selection.isEmpty { add("Ссылка…") { [e] in e.editLink() } }
        if let f = films.film, !f.failed {
            m.addItem(.separator())
            for (t, icon, run) in [(f.playing ? "Пауза" : "Воспроизвести", f.playing ? "pause.fill" : "play.fill", { f.toggle() }),
                                   ("Вырезать и отрезать…", "scissors", { [e] in e.editFilm() }),
                                   ("Этот кадр — заставка", "camera.fill", { [e] in e.posterFromFrame() }),
                                   ("Заставка из файла…", "photo", { [e] in e.posterFromFile() }),
                                   ("Сохранить видео в файл…", "square.and.arrow.up", { [e] in e.saveVideo() })] as [(String, String, () -> Void)] {
                add(t, run)
                m.items.last?.image = NSImage(systemSymbolName: icon, accessibilityDescription: nil)?.withSymbolConfiguration(NSImage.SymbolConfiguration(paletteColors: [Tint.pinkNS]))
            }
        }
        if e.chart != nil { add("Изменить данные…") { [e] in e.editChart() } }
        if e.hasShape {
            m.addItem(.separator())
            add("Убрать форму") { [e] in e.clearShape() }
            m.items.last?.image = NSImage(systemSymbolName: "arrow.uturn.backward", accessibilityDescription: nil)?.withSymbolConfiguration(NSImage.SymbolConfiguration(paletteColors: [Tint.redNS]))
        }
        if !e.selection.isEmpty {
            m.addItem(.separator())
            // Сначала сразу на самый верх и вперёд на шаг, затем то же вниз
            for (t, icon, how) in [("На передний план", "square.3.layers.3d.top.filled", "front"), ("Переместить вперёд", "square.2.stack.3d.top.filled", "up"),
                                   ("Переместить назад", "square.2.stack.3d.bottom.filled", "down"), ("На задний план", "square.3.layers.3d.bottom.filled", "back")] {
                add(t) { [e] in e.order(how) }
                m.items.last?.image = NSImage(systemSymbolName: icon, accessibilityDescription: nil)?.withSymbolConfiguration(NSImage.SymbolConfiguration(paletteColors: [Tint.violetNS]))
            }
            if e.selection.count > 1 || e.selection.contains(where: { node($0)?.local == "grpSp" }) { m.addItem(.separator()) }
            if e.selection.count > 1 { add("Группировать") { [e] in e.group() } }
            if e.selection.contains(where: { node($0)?.local == "grpSp" }) { add("Разгруппировать") { [e] in e.ungroup() } }
            if let i = e.selection.first, isTable(i) {
                m.addItem(.separator())
                for (t, a) in [("Вставить строку выше", "row^"), ("Вставить строку ниже", "row+"), ("Вставить столбец слева", "col<"), ("Вставить столбец справа", "col+"), ("Удалить строку", "row-"), ("Удалить столбец", "col-")] { add(t) { [e] in e.tableEdit(a) } }
            }
            m.addItem(.separator())
            add("Удалить") { [e] in e.deleteSelected() }
        }
        return m
    }

    // MARK: Клавиатура

    override func keyDown(with ev: NSEvent) {
        if crop != nil {
            if [36, 76].contains(ev.keyCode) { applyCrop() } else if ev.keyCode == 53 { cancelCrop() }
            return
        }
        let cmd = ev.modifierFlags.contains(.command), step = ev.modifierFlags.contains(.shift) || ev.modifierFlags.contains(.control) ? 0.5 : 6.0
        switch ev.keyCode {
        case 51 where InkHand.on(e.tool), 117 where InkHand.on(e.tool): NSSound.beep()        // с пером в руке слайд случайно не удалить
        case 51, 117: if e.selection.isEmpty { e.deleteSlide() } else { e.deleteSelected() }
        case 123: e.selection.isEmpty ? e.go(e.index - 1) : e.nudge(-step, 0)
        case 124: e.selection.isEmpty ? e.go(e.index + 1) : e.nudge(step, 0)
        case 125 where e.selection.isEmpty && ev.modifierFlags.contains(.shift): if e.index + 1 < e.slides.count { e.pick(e.index + 1, .shift) }      // ⇧ со стрелкой добавляет слайд к выбору
        case 126 where e.selection.isEmpty && ev.modifierFlags.contains(.shift): if e.index > 0 { e.pick(e.index - 1, .shift) }
        case 125: e.selection.isEmpty ? e.go(e.index + 1) : e.nudge(0, step)
        case 126: e.selection.isEmpty ? e.go(e.index - 1) : e.nudge(0, -step)
        case 96: Actions.show(e, from: ev.modifierFlags.contains(.shift) ? e.index : 0)   // F5
        case 116: e.go(e.index - 1)
        case 121: e.go(e.index + 1)
        case 53 where e.tool == nil && e.selection.isEmpty && !e.cutting.isEmpty: e.cancelCut()
        case 53: e.tool = nil; e.selection = []; needsDisplay = true; window?.invalidateCursorRects(for: self)
        case 48:   // Tab — следующий объект
            let ids = (e.spTree?.kids ?? []).indices.filter { ["sp", "pic", "grpSp", "graphicFrame", "cxnSp", "AlternateContent"].contains(node($0)?.local ?? "") }
            guard !ids.isEmpty else { return }
            let i = e.selection.first.flatMap { ids.firstIndex(of: $0) }
            let n = ev.modifierFlags.contains(.shift) ? ((i ?? 0) + ids.count - 1) % ids.count : ((i ?? -1) + 1) % ids.count
            e.selection = [ids[n]]; needsDisplay = true
        case 49 where films.film != nil && !cmd: films.film?.toggle()     // пробел — пуск и пауза
        case 36, 76, 120:
            if let it = single(), let r = makeRenderer() { beginEdit(it, at: nil, in: r); textView?.selectAll(nil) }
        default:
            // Набор на выбранной фигуре заменяет её текст
            if !cmd, let c = ev.characters, let u = c.unicodeScalars.first, u.value >= 32, u.value < 0xF700, let it = single(), let r = makeRenderer(), beginEdit(it, at: nil, in: r), let tv = textView {
                tv.selectAll(nil); tv.keyDown(with: ev)
            } else { super.keyDown(with: ev) }
        }
    }
    private func single() -> Item? {
        guard e.selection.count == 1, let i = e.selection.first else { return nil }
        return makeRenderer()?.items().first(where: { $0.path[0] == i && ($0.node.local == "sp" || $0.node.at("graphic/graphicData/tbl") != nil) })
    }

    // MARK: Набор текста

    private(set) var textView: SlideTextView?
    private(set) var target: TextTarget?
    private(set) var style: TextStyle?
    private var item: Item?, boxInfo: Renderer.TextBox?, cellInfo: TableLayout.Cell?
    private var textChanged = false, slidePart = ""
    private let textUndo = UndoManager()
    var isEditing: Bool { textView != nil }
    var editingCell: Bool { target?.cell != nil }
    var currentAttributes: [NSAttributedString.Key: Any]? {
        guard let tv = textView, let s = tv.textStorage else { return nil }
        let r = tv.selectedRange()
        return r.length > 0 && r.location < s.length ? s.attributes(at: r.location, effectiveRange: nil) : tv.typingAttributes
    }

    @discardableResult
    private func beginEdit(_ it: Item, at p: CGPoint?, in r: Renderer, cell want: TextTarget.Cell? = nil) -> Bool {
        commitText()
        guard let part = e.part else { return false }
        let st: TextStyle, body: XNode
        boxInfo = nil; cellInfo = nil
        if it.node.at("graphic/graphicData/tbl") != nil {
            guard let tl = r.table(it) else { return false }
            let q = p?.applying(it.outer.inverted())
            let found = want != nil ? tl.cells.first(where: { $0.row == want!.row && $0.col == want!.col }) : (q.flatMap { z in tl.cells.first(where: { $0.rect.contains(z) }) } ?? tl.cells.first)
            guard let c = found else { return false }
            cellInfo = c; st = c.style; body = c.node.first("txBody") ?? XNode("a:txBody", [], [XNode("a:p")])
            target = TextTarget(path: it.path, cell: TextTarget.Cell(row: c.row, col: c.col))
        } else if it.node.local == "sp" {
            guard it.node.at("nvSpPr/cNvSpPr/spLocks")?.flag("noTextEdit") != true else { return false }
            body = it.node.first("txBody") ?? XNode("p:txBody", [], [XNode("a:bodyPr", [(k: "anchor", v: "ctr")]), XNode("a:p", [], [XNode("a:pPr", [(k: "algn", v: "ctr")])])])
            let b = r.textBox(it, body)
            boxInfo = b; st = b.style
            target = TextTarget(path: it.path, cell: nil)
        } else { return false }
        item = it; style = st; slidePart = part; textChanged = false

        let storage = NSTextStorage(attributedString: st.string(body, editing: true, slideNumber: e.index + 1))
        let lm = SlideLayoutManager(); lm.usesFontLeading = true
        let tc = NSTextContainer(size: NSSize(width: 100, height: 1e6)); tc.lineFragmentPadding = 0; tc.widthTracksTextView = false
        storage.addLayoutManager(lm); lm.addTextContainer(tc)
        let tv = SlideTextView(frame: NSRect(x: 0, y: 0, width: 100, height: 20), textContainer: tc)
        tv.canvas = self
        tv.delegate = self
        tv.isRichText = true; tv.importsGraphics = false; tv.allowsUndo = true
        tv.drawsBackground = false; tv.backgroundColor = .clear; tv.textContainerInset = .zero
        tv.isAutomaticQuoteSubstitutionEnabled = false; tv.isAutomaticDashSubstitutionEnabled = false; tv.isAutomaticTextReplacementEnabled = false
        tv.isContinuousSpellCheckingEnabled = Spelling.live; tv.isAutomaticSpellingCorrectionEnabled = Spelling.fixes
        tv.usesFontPanel = false; tv.usesRuler = false
        tv.isVerticallyResizable = false; tv.isHorizontallyResizable = false
        let last = body.all("p").last
        let endPr = last?.first("endParaRPr") ?? last?.elements.last(where: { $0.local == "r" })?.first("rPr")
        tail = attributes(endPr, last?.first("pPr"))
        if storage.length == 0 { tv.typingAttributes = tail }
        let ink = st.runAttributes(nil, nil)[.foregroundColor] as? NSColor
        tv.insertionPointColor = ink ?? .black
        tv.selectedTextAttributes = [.backgroundColor: NSColor.selectedTextBackgroundColor.withAlphaComponent(0.6)]
        addSubview(tv)
        textView = tv
        textUndo.removeAllActions()
        placeText()
        window?.makeFirstResponder(tv)
        if let q = p {
            let l = tv.convert(CGPoint(x: q.x + CanvasView.margin, y: q.y + CanvasView.margin), from: self)
            tv.setSelectedRange(NSRange(location: tv.characterIndexForInsertion(at: l), length: 0))
        } else { tv.setSelectedRange(NSRange(location: storage.length, length: 0)) }
        if storage.length == 0 { tv.typingAttributes = tail }
        e.textMode = true
        tv.markErrors()
        needsDisplay = true
        return true
    }

    private var tail: [NSAttributedString.Key: Any] = [:]
    private func attributes(_ rPr: XNode?, _ pPr: XNode?) -> [NSAttributedString.Key: Any] {
        guard let st = style else { return [:] }
        // У поля (номер слайда) свойства символов лежат внутри него
        let src = rPr.flatMap { Equation.run($0) }
        let c = src?.copy() ?? XNode("a:rPr", [(k: "lang", v: "ru-RU")]); c.name = "a:rPr"
        var a = st.runAttributes(c, pPr)
        a[.pxRun] = XBox(c); a[.pxPara] = XBox(pPr ?? XNode("a:pPr"))
        let ps = st.paragraphStyle(pPr, size: Double((a[.font] as? NSFont)?.pointSize ?? 18))
        a[.paragraphStyle] = ps.0
        if let b = ps.1 { a[.pxBullet] = b }
        return a
    }

    /// Поле набора стоит ровно там, где рисуется текст
    private func placeText() {
        guard let tv = textView, let lm = tv.layoutManager, let tc = tv.textContainer, let st = tv.textStorage else { return }
        var r: CGRect
        func height() -> Double {
            lm.ensureLayout(for: tc)
            var h = Double(lm.usedRect(for: tc).height)
            if st.length == 0 { h = max(h, Double(lm.defaultLineHeight(for: tail[.font] as? NSFont ?? NSFont.systemFont(ofSize: 18)))) }
            return h
        }
        if let b = boxInfo {
            var w = b.width
            if !b.wrap { w = max(4, Double(st.boundingRect(with: NSSize(width: 1e6, height: 1e6), options: [.usesLineFragmentOrigin, .usesFontLeading]).width.rounded(.up)) + 4) }
            tc.size = NSSize(width: w, height: 1e6)
            r = Renderer.place(b, natural: w, height: height())
        } else if let c = cellInfo {
            tc.size = NSSize(width: max(1, Double(c.rect.width) - c.insets.l - c.insets.r), height: 1e6)
            r = Renderer.cellTextRect(c, height: height())
        } else { return }
        r.size.width = max(r.width, 2); r.size.height = max(r.height, 8)
        tv.frame = r.offsetBy(dx: CanvasView.margin, dy: CanvasView.margin)
        tv.needsDisplay = true
    }

    func applySpelling() {
        guard let tv = textView else { return }
        tv.isContinuousSpellCheckingEnabled = Spelling.live
        tv.isAutomaticSpellingCorrectionEnabled = Spelling.fixes
        tv.markErrors()
    }

    /// Проверка идёт после рисования, чтобы слайд не ждал словарь
    private var checking = false
    private func findSpelling(_ r: Renderer) {
        guard Spelling.live, crop == nil, overrides.isEmpty else { return }
        let f = r.spellMarks()
        r.marks = f.marks
        guard !f.fresh.isEmpty, !checking else { return }
        checking = true
        DispatchQueue.main.async { [weak self] in
            for s in f.fresh { _ = Spelling.flaws(s) }
            self?.checking = false
            self?.needsDisplay = true
        }
    }

    func undoManager(for view: NSTextView) -> UndoManager? { textUndo }

    func textDidChange(_ n: Notification) {
        guard let tv = textView, let s = tv.textStorage, let st = style else { return }
        // Набранное после знака-вложения (номер слайда) не должно наследовать само вложение
        s.enumerateAttribute(.attachment, in: NSRange(location: 0, length: s.length), options: []) { v, r, _ in
            guard v != nil else { return }
            for i in r.location..<NSMaxRange(r) where (s.string as NSString).character(at: i) != 0xFFFC {
                let one = NSRange(location: i, length: 1)
                s.removeAttribute(.attachment, range: one)
                let rp = (s.attribute(.pxRun, at: i, effectiveRange: nil) as? XBox).flatMap { Equation.run($0.node) }?.copy() ?? XNode("a:rPr")
                s.addAttribute(.pxRun, value: XBox(rp), range: one)
            }
        }
        st.applyParagraphs(s)
        placeText()
        markChanged()
        // Пунктуацию система сама не перепроверяет: отметки обновляются, когда набор приостановился
        NSObject.cancelPreviousPerformRequests(withTarget: tv, selector: #selector(SlideTextView.markErrors), object: nil)
        tv.perform(#selector(SlideTextView.markErrors), with: nil, afterDelay: 0.9)
    }
    private func markChanged() { if !textChanged { textChanged = true; e.document?.updateChangeCount(.changeDone) } }
    /// Набранное после ссылки в неё не попадает: ни пробел, ни следующие слова
    func textView(_ tv: NSTextView, shouldChangeTypingAttributes old: [String: Any] = [:], toAttributes new: [NSAttributedString.Key: Any] = [:]) -> [NSAttributedString.Key: Any] {
        guard let n = (new[.pxRun] as? XBox)?.node, n.local == "rPr", n.first("hlinkClick") != nil, let s = tv.textStorage else { return new }
        let i = NSMaxRange(tv.selectedRange())
        if tv.selectedRange().length > 0 || (i < s.length && (s.attribute(.pxRun, at: i, effectiveRange: nil) as? XBox)?.node.first("hlinkClick") != nil && (s.string as NSString).character(at: i) != 10) { return new }
        let c = n.copy()
        c.kids.removeAll { $0.local == "hlinkClick" }
        return attributes(c, (new[.pxPara] as? XBox)?.node)
    }
    func textViewDidChangeSelection(_ n: Notification) { DispatchQueue.main.async { [weak self] in self?.e.objectWillChange.send() } }

    func apply(run ed: RunEdit) {
        guard let tv = textView, let s = tv.textStorage, let st = style else { return }
        defer { if window?.firstResponder !== tv { window?.makeFirstResponder(tv) } }   // после выбора в ленте курсор возвращается в текст
        var r = tv.selectedRange()
        func change(_ box: XBox?, _ font: Any?) -> XBox {
            if let m = box?.node, Equation.isMath(m) { return XBox(Equation.changed(m, ed, Double((font as? NSFont)?.pointSize ?? 18) / max(0.01, st.scale))) }
            let n = box?.node.copy() ?? XNode("a:rPr")
            let t = n.local == "rPr" ? n : n.ensure("a:rPr", before: ["pPr", "t"])
            ed.apply(t, currentSize: Double((font as? NSFont)?.pointSize ?? 18) / max(0.01, st.scale))
            return XBox(n)
        }
        // Курсор просто стоит в ссылке: цвет получает она вся
        if case .color = ed, r.length == 0, [r.location, r.location - 1].contains(where: { hasLink($0) }), let l = linkPlace() { r = l.range }
        if r.length == 0 {
            // Без выделения меняется то, что будет набрано дальше; в пустом тексте — весь блок
            let b = change(tv.typingAttributes[.pxRun] as? XBox, tv.typingAttributes[.font])
            let pp = (tv.typingAttributes[.pxPara] as? XBox)?.node
            let a = attributes(b.node, pp)
            if s.length == 0 { tail = a }
            tv.typingAttributes = a
            markChanged(); placeText(); e.objectWillChange.send()
            return
        }
        r = NSIntersectionRange(r, NSRange(location: 0, length: s.length))
        s.beginEditing()
        s.enumerateAttributes(in: r, options: []) { at, q, _ in s.addAttribute(.pxRun, value: change(at[.pxRun] as? XBox, at[.font]), range: q) }
        st.refresh(s, r)
        s.endEditing()
        after()
    }

    /// Формула встаёт на место r набираемого текста. Отдельная — в свой абзац
    func putMath(_ n: XNode, _ r0: NSRange) {
        guard let tv = textView, let s = tv.textStorage, let st = style else { return }
        let r = NSIntersectionRange(r0, NSRange(location: 0, length: s.length)).length == r0.length ? r0 : NSRange(location: s.length, length: 0)
        let ns = s.string as NSString, p = ns.paragraphRange(for: r)
        let pp = (r.location < s.length ? s.attribute(.pxPara, at: r.location, effectiveRange: nil) : tv.typingAttributes[.pxPara]) as? XBox
        let old = (r.location < s.length ? s.attribute(.pxRun, at: r.location, effectiveRange: nil) : tv.typingAttributes[.pxRun]) as? XBox
        let near = attributes(old.flatMap { Equation.run($0.node) }, pp?.node), out = NSMutableAttributedString(), wide = Equation.alone(n)
        var a = st.math(n, pp?.node)
        a[.pxPara] = pp ?? XBox(XNode("a:pPr"))
        if wide, r.location > p.location { out.append(NSAttributedString(string: "\n", attributes: near)) }
        out.append(NSAttributedString(string: "\u{FFFC}", attributes: a))
        let end = NSMaxRange(p) - (ns.substring(with: p).hasSuffix("\n") ? 1 : 0)
        if wide, NSMaxRange(r) < end { out.append(NSAttributedString(string: "\n", attributes: near)) }
        s.replaceCharacters(in: r, with: out)
        st.applyParagraphs(s)
        tv.setSelectedRange(NSRange(location: r.location + out.length, length: 0))
        tv.typingAttributes = near
        after()
        window?.makeFirstResponder(tv)
    }

    func hasLink(_ i: Int) -> Bool {
        guard let s = textView?.textStorage, i >= 0, i < s.length, let n = (s.attribute(.pxRun, at: i, effectiveRange: nil) as? XBox)?.node else { return false }
        return (n.first("hlinkClick") ?? n.first("rPr")?.first("hlinkClick")) != nil
    }
    /// Что станет ссылкой: выделенное, вся ссылка под курсором или слово. nil — текст сейчас не правится
    func linkPlace() -> (range: NSRange, text: String, link: XNode?)? {
        guard let tv = textView, let s = tv.textStorage else { return nil }
        func link(_ i: Int) -> XNode? {
            guard i >= 0, i < s.length, let n = (s.attribute(.pxRun, at: i, effectiveRange: nil) as? XBox)?.node else { return nil }
            return n.first("hlinkClick") ?? n.first("rPr")?.first("hlinkClick")
        }
        func same(_ a: XNode?, _ b: XNode) -> Bool { a.map { $0.rAttr("id") == b.rAttr("id") && $0["action"] == b["action"] } ?? false }
        var r = tv.selectedRange()
        if r.length == 0 {
            if let i = [r.location, r.location - 1].first(where: { link($0) != nil }), let h = link(i) {
                var a = i, b = i + 1
                while a > 0, same(link(a - 1), h) { a -= 1 }
                while b < s.length, same(link(b), h) { b += 1 }
                r = NSRange(location: a, length: b - a)
            } else {
                selectWordIfNeeded()
                r = tv.selectedRange()
            }
        }
        let ns = s.string as NSString
        // Ссылка может стоять и на одних пробелах: её тоже нужно видеть, менять и удалять
        let now = (r.location..<max(r.location, NSMaxRange(r))).lazy.compactMap { link($0) }.first
        let blank = ns.substring(with: r).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        while r.length > 0, let c = ns.substring(with: NSRange(location: NSMaxRange(r) - 1, length: 1)).first, c.isNewline || (c.isWhitespace && now == nil && !blank) { r.length -= 1 }
        return (range: r, text: ns.substring(with: r), link: now)
    }
    func applyLink(_ h: XNode?, _ text: String, _ r: NSRange, _ tone: LinkTone) {
        guard let tv = textView, let s = tv.textStorage, NSMaxRange(r) <= s.length else { return }
        var place = r
        if h != nil, !text.isEmpty, text != (s.string as NSString).substring(with: r) {
            var a = r.length > 0 ? s.attributes(at: r.location, effectiveRange: nil) : tv.typingAttributes
            a[.attachment] = nil
            s.replaceCharacters(in: r, with: NSAttributedString(string: text, attributes: a))
            place = NSRange(location: r.location, length: (text as NSString).length)
        }
        guard place.length > 0 else { return }
        tv.setSelectedRange(place)
        apply(run: .link(h))
        guard h != nil else { return }
        switch tone {
        case .keep: break
        case .theme: apply(run: .linkColor(nil))
        case .own(let c): apply(run: .linkColor(c))
        }
    }

    /// Мазок кистью «Формат по образцу» по выделенным словам
    func paintSelection() {
        guard e.tool == "painter", let tv = textView, let f = e.painter, let run = f.run else { return }
        if tv.selectedRange().length == 0, !f.fromText {   // просто щёлкнули, а стиль взят у целого блока — красим весь блок
            commitText(keepSelection: true)
            e.applyFormat()
            return
        }
        selectWordIfNeeded()
        guard tv.selectedRange().length > 0 else { return }
        apply(run: .replace(run))
        e.painted()
    }
    /// Без выделения стиль получает слово под курсором
    func selectWordIfNeeded() {
        guard let tv = textView, tv.selectedRange().length == 0, let s = tv.textStorage, s.length > 0 else { return }
        let w = tv.selectionRange(forProposedRange: tv.selectedRange(), granularity: .selectByWord)
        let t = (s.string as NSString).substring(with: w)
        if !t.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { tv.setSelectedRange(w) }
    }

    func apply(para ed: ParaEdit) {
        guard let tv = textView, let s = tv.textStorage, let st = style, let it = item else { return }
        let body = Editor.isBody(it.node)
        if s.length == 0 {
            let p = (tail[.pxPara] as? XBox)?.node.copy() ?? XNode("a:pPr")
            ed.apply(p, inheritedIndent: body)
            tail = attributes((tail[.pxRun] as? XBox)?.node, p)
            tv.typingAttributes = tail
            markChanged(); placeText(); e.objectWillChange.send()
            return
        }
        let ns = s.string as NSString, r = ns.paragraphRange(for: tv.selectedRange())
        s.beginEditing()
        var pos = r.location
        while pos < NSMaxRange(r) {
            let q = ns.paragraphRange(for: NSRange(location: pos, length: 0))
            let p = (s.attribute(.pxPara, at: q.location, effectiveRange: nil) as? XBox)?.node.copy() ?? XNode("a:pPr")
            ed.apply(p, inheritedIndent: body)
            s.addAttribute(.pxPara, value: XBox(p), range: q)
            for i in q.location..<NSMaxRange(q) { if let m = math(at: i) { s.addAttribute(.pxRun, value: XBox(Equation.sided(m, ed)), range: NSRange(location: i, length: 1)) } }
            pos = NSMaxRange(q)
        }
        // Последний пустой абзац не имеет своих знаков: его свойства живут в tail и в «наборе»
        let atEnd = ns.hasSuffix("\n") && NSMaxRange(tv.selectedRange()) == ns.length
        if atEnd {
            let p = (tv.typingAttributes[.pxPara] as? XBox)?.node.copy() ?? XNode("a:pPr")
            ed.apply(p, inheritedIndent: body)
            tail = attributes((tv.typingAttributes[.pxRun] as? XBox)?.node, p)
            tv.typingAttributes = tail
        }
        if r.length > 0 { st.refresh(s, r) }
        s.endEditing()
        after()
        if !atEnd, tv.selectedRange().length == 0, let b = tv.typingAttributes[.pxRun] as? XBox {
            let i = min(r.location, s.length - 1)
            tv.typingAttributes = attributes(b.node, (s.attribute(.pxPara, at: i, effectiveRange: nil) as? XBox)?.node)
        }
    }
    private func after() { textUndo.removeAllActions(); markChanged(); placeText(); needsDisplay = true; e.objectWillChange.send() }

    func nextCell(_ d: Int) {
        guard let t = target, let c = t.cell, let i = t.path.first else { return }
        commitText()
        guard let r = makeRenderer(), let it = r.items().first(where: { $0.path[0] == i }), let tl = r.table(it), let k = tl.cells.firstIndex(where: { $0.row == c.row && $0.col == c.col }) else { return }
        if k + d >= tl.cells.count { e.selection = [i]; e.tableEdit("row+"); if let r2 = makeRenderer(), let it2 = r2.items().first(where: { $0.path[0] == i }) { beginEdit(it2, at: nil, in: r2, cell: TextTarget.Cell(row: c.row + 1, col: 0)) }; return }
        guard k + d >= 0 else { return }
        beginEdit(it, at: nil, in: r, cell: TextTarget.Cell(row: tl.cells[k + d].row, col: tl.cells[k + d].col))
        textView?.selectAll(nil)
    }

    private func closeText() {
        let tv = textView
        textView = nil; target = nil; item = nil; boxInfo = nil; cellInfo = nil
        tv?.delegate = nil; tv?.removeFromSuperview()
        textUndo.removeAllActions()
        if window?.firstResponder == nil || window?.firstResponder === window { window?.makeFirstResponder(self) }
        if e.textMode { e.textMode = false }
        needsDisplay = true
    }
    func cancelText() { cancelCrop(); if isEditing { closeText() } }

    func commitText(keepSelection: Bool = false) {
        applyCrop()
        guard let tv = textView, let t = target, let s = tv.textStorage else { return }
        let changed = textChanged, part = slidePart
        // Конец последнего абзаца: при наборе новых строк его свойства — у курсора
        if s.length > 0, (s.string as NSString).hasSuffix("\n"), tv.selectedRange().location == s.length, tv.typingAttributes[.pxRun] != nil { tail = tv.typingAttributes }
        let paras = changed ? TextStyle.paragraphs(s, tail: tail) : []
        let empty = s.length == 0
        closeText()
        style = nil
        let box = t.cell == nil && t.path.count == 1 && e.deck.tree(part)?.at("cSld/spTree").flatMap { t.path[0] < $0.kids.count ? $0.kids[t.path[0]] : nil }?.at("nvSpPr/cNvSpPr")?["txBox"] == "1"
        if !changed && !(empty && box) { return }
        e.edit("Ввод текста") {
            guard let tree = e.deck.edit(part).at("cSld/spTree") else { return }
            var n: XNode? = tree
            for i in t.path { n = n.flatMap { i < $0.kids.count ? $0.kids[i] : nil } }
            guard let sp = n else { return }
            // Пустая надпись, в которой ничего не набрали, исчезает, как в PowerPoint
            if empty, box { tree.kids.remove(at: t.path[0]); e.selection = []; return }
            var holder = sp
            var tag = "p:txBody", before = ["extLst"]
            if let c = t.cell {
                guard let rows = sp.at("graphic/graphicData/tbl")?.all("tr"), c.row < rows.count, c.col < rows[c.row].all("tc").count else { return }
                holder = rows[c.row].all("tc")[c.col]; tag = "a:txBody"; before = ["tcPr", "extLst"]
            }
            let body: XNode
            if let b = holder.first("txBody") { body = b } else {
                body = XNode(tag, [], [XNode("a:bodyPr", t.cell == nil ? [(k: "anchor", v: "ctr")] : []), XNode("a:lstStyle")])
                holder.insert(body, before: before)
            }
            body.kids.removeAll { $0.local == "p" }
            body.kids += paras.isEmpty ? [XNode("a:p")] : paras
            if t.cell == nil, t.path.count == 1 { Editor.fit(Ctx(e.deck, part), sp, body) }
        }
        if !keepSelection && !e.selection.isEmpty { needsDisplay = true }
    }

    // MARK: Файлы, брошенные на слайд

    private func dropped(_ i: NSDraggingInfo) -> [URL] {
        ((i.draggingPasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL]) ?? [])
            .filter { ["png", "jpg", "jpeg", "gif", "bmp", "tif", "tiff", "heic", "webp", "pdf"].contains($0.pathExtension.lowercased()) || VideoFile.fits($0) || SoundFile.fits($0) }
    }
    override func draggingEntered(_ s: NSDraggingInfo) -> NSDragOperation {
        if s.draggingPasteboard.string(forType: .string)?.hasPrefix(IconInsert.prefix) == true { return .copy }
        return dropped(s).isEmpty && s.draggingPasteboard.data(forType: .png) == nil ? [] : .copy
    }
    override func performDragOperation(_ s: NSDraggingInfo) -> Bool {
        let p = convert(s.draggingLocation, from: nil), q = CGPoint(x: p.x - CanvasView.margin, y: p.y - CanvasView.margin)
        if let t = s.draggingPasteboard.string(forType: .string), t.hasPrefix(IconInsert.prefix) { IconInsert.add(t, to: e, at: q); return true }
        let u = dropped(s)
        for f in u { if VideoFile.fits(f) { e.addVideo(f, at: q) } else if SoundFile.fits(f) { e.insertSound(f, at: q) } else if let d = try? Data(contentsOf: f) { e.addPicture(d, f.pathExtension, at: q) } }
        if u.isEmpty, let d = s.draggingPasteboard.data(forType: .png) { e.addPicture(d, "png", at: q) }
        return true
    }
}

/// Пункт меню с замыканием
final class ActionItem: NSMenuItem {
    private let run: () -> Void
    init(_ t: String, key: String = "", _ mask: NSEvent.ModifierFlags = .command, _ f: @escaping () -> Void) {
        run = f
        super.init(title: t, action: #selector(fire), keyEquivalent: key)
        keyEquivalentModifierMask = mask
        target = self
    }
    required init(coder: NSCoder) { fatalError() }
    @objc private func fire() { run() }
}

struct CanvasHost: NSViewRepresentable {
    let editor: Editor
    func makeNSView(context: Context) -> CanvasScroll {
        let s = CanvasScroll()
        let clip = CenterClip()
        clip.drawsBackground = false
        s.contentView = clip
        s.editor = editor
        s.hasVerticalScroller = true; s.hasHorizontalScroller = true
        s.autohidesScrollers = true
        s.allowsMagnification = true; s.minMagnification = 0.1; s.maxMagnification = 5
        s.drawsBackground = false
        let c = CanvasView(editor)
        s.documentView = c
        editor.canvas = c; editor.scroll = s
        s.setup()
        DispatchQueue.main.async { s.fit(); c.window?.makeFirstResponder(c) }
        return s
    }
    func updateNSView(_ v: CanvasScroll, context: Context) {}
}
