// Сетка. Рисуется только видимая часть листа, поэтому сто строк и миллион прокручиваются одинаково.
import AppKit
import SwiftUI

/// Начала столбцов или строк: где стоит каждый и какой сейчас под указателем
struct Axis {
    private var ends: [CGFloat] = [0], usual: CGFloat = 20
    private let total: Int
    init(_ t: Int) { total = t }
    init(cols d: SheetData, digit: CGFloat) {
        total = maxCol
        usual = Axis.wide(d.defW, digit)
        var l = [CGFloat](), at: CGFloat = 0
        l.reserveCapacity(maxCol + 1); l.append(0)
        var i = 0
        for x in d.cols {
            while i < x.a { at += usual; l.append(at); i += 1 }
            let w = x.hidden ? 0 : (x.w == nil ? usual : Axis.wide(x.w, digit))
            while i <= x.b, i < maxCol { at += w; l.append(at); i += 1 }
        }
        ends = l
    }
    init(rows d: SheetData) {
        total = maxRow
        usual = (CGFloat(d.defH) * 4 / 3).rounded()
        var l = [CGFloat](), at: CGFloat = 0
        l.reserveCapacity(d.rows.count + 1); l.append(0)
        for r in d.rows {
            if let i = r.info { at += i.hidden ? 0 : (i.h.map { (CGFloat($0) * 4 / 3).rounded() } ?? usual) } else { at += usual }
            l.append(at)
        }
        ends = l
    }
    /// Ширина в знаках → в точках экрана, по правилу Excel
    static func wide(_ w: Double?, _ digit: CGFloat) -> CGFloat {
        guard let w = w else { return (((8 * digit + 5) / 8).rounded(.up) * 8) }
        let k = Double(digit)
        return CGFloat((((256 * w + (128 / k).rounded(.down)) / 256) * k).rounded(.down))
    }
    func pos(_ i: Int) -> CGFloat { i < ends.count ? ends[max(0, i)] : ends[ends.count - 1] + CGFloat(i - ends.count + 1) * usual }
    func size(_ i: Int) -> CGFloat { pos(i + 1) - pos(i) }
    func at(_ p: CGFloat) -> Int {
        if p <= 0 { var i = 0; while i + 1 < ends.count, ends[i + 1] <= 0 { i += 1 }; return i }
        if let l = ends.last, p >= l { return min(total - 1, ends.count - 1 + Int((p - l) / max(1, usual))) }
        var a = 0, b = ends.count - 1
        while b - a > 1 { let m = (a + b) / 2; if ends[m] <= p { a = m } else { b = m } }
        return a
    }
    var end: CGFloat { pos(total) }
}

extension Art {
    /// Место на листе в точках при масштабе 100%
    func home(_ cols: Axis, _ rows: Axis) -> NSRect {
        let u = CGFloat(Art.unit)
        func side(_ x: Axis, _ i: Int, _ d: Int) -> CGFloat { x.pos(i) + min(CGFloat(d) / u, x.size(i)) }
        let fx = min(CGFloat(from.dx) / u, to == nil ? .greatestFiniteMagnitude : cols.size(from.c)), fy = min(CGFloat(from.dy) / u, to == nil ? .greatestFiniteMagnitude : rows.size(from.r))
        let l = cols.pos(from.c) + fx, t = rows.pos(from.r) + fy
        var w = CGFloat(wide) / u, h = CGFloat(high) / u
        if let e = to { w = side(cols, e.c, e.dx) - l; h = side(rows, e.r, e.dy) - t }
        return NSRect(x: l, y: t, width: max(0, w), height: max(0, h))
    }
}

final class GridView: NSView, NSUserInterfaceValidations {
    unowned let e: Editor
    private var cols = Axis(maxCol), rows = Axis(maxRow), made = (sheet: -1, rev: -1)
    private let across = NSScroller(frame: NSRect(x: 0, y: 0, width: 100, height: 15)), down = NSScroller(frame: NSRect(x: 0, y: 0, width: 15, height: 100))
    private(set) var editor: CellEditor?
    private var popover: NSPopover?
    let digit: CGFloat
    private var hover: NSCursor = .arrow
    // Что тянут мышью
    private var ghost: Area? = nil, line: (col: Bool, at: CGFloat)? = nil, dropping: Area? = nil

    init(_ e: Editor) {
        self.e = e
        let l = e.book.styles.look(0)
        // Ширина цифры основного шрифта: от неё Excel считает столбцы
        let known: [String: CGFloat] = ["Calibri|11": 7, "Arial|10": 7, "Arial|11": 8, "Arial|12": 9, "Aptos Narrow|11": 7, "Aptos Narrow|12": 8, "Calibri|12": 8, "Calibri|10": 6, "Verdana|10": 8, "Times New Roman|12": 8, "Times New Roman|10": 7, "Tahoma|8": 6, "Arial Cyr|10": 7, "Helvetica Neue|10": 7]
        digit = known["\(l.font)|\(String(format: "%g", l.size))"] ?? max(5, ("0" as NSString).size(withAttributes: [.font: Fonts.font(l.font, l.size * 4 / 3, bold: false, italic: false)]).width.rounded())
        super.init(frame: NSRect(x: 0, y: 0, width: 800, height: 600))
        for s in [across, down] {
            s.scrollerStyle = .legacy; s.isEnabled = true
            s.target = self; s.action = #selector(dragged(_:))
            addSubview(s)
        }
        e.grid = self
        registerForDraggedTypes([.fileURL, .string])
        NotificationCenter.default.addObserver(self, selector: #selector(fonts), name: .fontsReady, object: nil)
    }
    required init?(coder: NSCoder) { fatalError() }
    @objc private func fonts() { Ink.fresh(); needsDisplay = true }
    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }
    override var isOpaque: Bool { true }

    // MARK: Размеры

    var z: CGFloat { CGFloat(e.sheet.zoom) }
    private var s: Sheet { e.sheet }
    /// Поля для кнопок групп: слева от номеров строк и над буквами столбцов
    private var rowFolds: [Bunch] = [], colFolds: [Bunch] = [], edgeL: CGFloat = 0, edgeT: CGFloat = 0
    private var topBar: CGFloat { edgeT + (20 * max(0.75, min(z, 1.6))).rounded() }
    private var sideBar: CGFloat {
        let last = rows.at(from.y + bounds.height / z) + 1, n = max(3, String(last).count)
        return edgeL + (CGFloat(n) * 7.4 * max(0.75, min(z, 1.6)) + 14).rounded()
    }
    private static let bar: CGFloat = 15
    /// Место под ячейки
    private var room: NSRect { NSRect(x: sideBar, y: topBar, width: max(10, bounds.width - sideBar - GridView.bar), height: max(10, bounds.height - topBar - GridView.bar)) }
    private func sync() {
        guard made.sheet != s.id || made.rev != s.d.rev else { return }
        made = (s.id, s.d.rev)
        cols = Axis(cols: s.d, digit: digit); rows = Axis(rows: s.d)
        rowFolds = s.d.folds(rows: true); colFolds = s.d.folds(rows: false)
        func room(_ l: [Bunch]) -> CGFloat { l.map { CGFloat($0.level + 1) * 14 + 2 }.max() ?? 0 }
        edgeL = room(rowFolds); edgeT = room(colFolds)
    }
    private var ice: CGPoint { CGPoint(x: cols.pos(s.d.freeze.c), y: rows.pos(s.d.freeze.r)) }          // закреплённая часть, в точках листа
    private var from: CGPoint { get { s.scroll } set { s.scroll = newValue } }                           // сколько прокручено за закреплённой частью

    override func layout() {
        super.layout()
        across.frame = NSRect(x: 0, y: bounds.height - GridView.bar, width: bounds.width - GridView.bar, height: GridView.bar)
        down.frame = NSRect(x: bounds.width - GridView.bar, y: 0, width: GridView.bar, height: bounds.height - GridView.bar)
        clamp()
    }
    private var limit: CGPoint {
        // Прокрутка до конца данных и ещё на экран, а не сразу на миллион строк
        let u = s.d.used, r = max(u?.r1 ?? 0, s.active.r, rows.at(from.y + ice.y + room.height / z)), c = max(u?.c1 ?? 0, s.active.c, cols.at(from.x + ice.x + room.width / z))
        return CGPoint(x: max(0, min(cols.end, cols.pos(min(maxCol, c + 8))) - ice.x), y: max(0, min(rows.end, rows.pos(min(maxRow, r + 40))) - ice.y))
    }
    private var most: CGPoint { CGPoint(x: max(0, cols.end - ice.x - room.width / z), y: max(0, rows.end - ice.y - room.height / z)) }
    private var limits = CGPoint.zero, limited = (sheet: -1, rev: -1)
    private func clamp() {
        sync()
        from = CGPoint(x: min(max(0, from.x), most.x), y: min(max(0, from.y), most.y))
        if limited.sheet != s.id || limited.rev != s.d.rev || from.x + room.width / z > limits.x || from.y + room.height / z > limits.y { limits = limit; limited = (s.id, s.d.rev) }
        let v = CGSize(width: room.width / z, height: room.height / z)
        across.knobProportion = min(1, max(0.03, v.width / max(1, limits.x))); down.knobProportion = min(1, max(0.03, v.height / max(1, limits.y)))
        across.doubleValue = Double(from.x / max(1, limits.x - v.width)); down.doubleValue = Double(from.y / max(1, limits.y - v.height))
        if let d = desk, d.frame != room { d.frame = room }
    }
    /// Сменился лист, масштаб или размеры
    func moved() { made = (-1, -1); clamp(); place(); needsDisplay = true; window?.invalidateCursorRects(for: self) }
    private func scroll(to p: CGPoint) {
        let was = from
        from = p
        clamp()
        if was != from { popover?.close(); place(); needsDisplay = true }
    }
    @objc private func dragged(_ b: NSScroller) {
        let v = CGSize(width: room.width / z, height: room.height / z), side = b === across
        var p = from
        switch b.hitPart {
        case .decrementPage: if side { p.x -= v.width } else { p.y -= v.height }
        case .incrementPage: if side { p.x += v.width } else { p.y += v.height }
        case .knob, .knobSlot: if side { p.x = CGFloat(b.doubleValue) * max(0, limits.x - v.width) } else { p.y = CGFloat(b.doubleValue) * max(0, limits.y - v.height) }
        default: return
        }
        scroll(to: snapped(p))
    }
    private func snapped(_ p: CGPoint) -> CGPoint { p }
    override func scrollWheel(with ev: NSEvent) {
        if ev.modifierFlags.contains(.command) { if abs(ev.scrollingDeltaY) > 0.5 { e.zoom(e.sheet.zoom * (ev.scrollingDeltaY > 0 ? 1.05 : 1 / 1.05)) }; return }
        let k: CGFloat = ev.hasPreciseScrollingDeltas ? 1 : 20
        // Длинный срез листается сам, пока есть куда
        let at = convert(ev.locationInWindow, from: nil)
        if editor == nil, let a = s.d.arts.last(where: { $0.kind == .slicer && rect(of: $0).contains(at) }), let x = a.slice {
            let n = sliceList(a.id, x).count, most = SliceArt.most(n, x, Double(rect(of: a).height / z))
            if most > 0 { shifts[a.id] = max(0, min(most, shift(a, x, n) - Double(ev.scrollingDeltaY * k / z))); needsDisplay = true; return }
        }
        var dx = ev.scrollingDeltaX * k, dy = ev.scrollingDeltaY * k
        if ev.modifierFlags.contains(.shift), dx == 0 { dx = dy; dy = 0 }
        // Пальцы редко ведут строго вниз: слабое боковое движение не считается
        if ev.hasPreciseScrollingDeltas { if abs(dy) > abs(dx) * 2.5 { dx = 0 } else if abs(dx) > abs(dy) * 2.5 { dy = 0 } }
        scroll(to: CGPoint(x: from.x - dx / z, y: from.y - dy / z))
    }
    override func magnify(with ev: NSEvent) { e.zoom(e.sheet.zoom * Double(1 + ev.magnification)) }

    // MARK: Места ячеек

    private func x(_ c: Int) -> CGFloat { let p = cols.pos(c); return sideBar + (c < s.d.freeze.c || (c == s.d.freeze.c && from.x == 0) ? p : p - from.x) * z }
    private func y(_ r: Int) -> CGFloat { let p = rows.pos(r); return topBar + (r < s.d.freeze.r || (r == s.d.freeze.r && from.y == 0) ? p : p - from.y) * z }
    func rect(_ a: Area) -> NSRect {
        let l = x(a.c0), t = y(a.r0)
        // Конец закреплённого столбца — это не начало следующего: тот мог уехать
        let r = x(a.c1) + cols.size(a.c1) * z, b = y(a.r1) + rows.size(a.r1) * z
        return NSRect(x: l, y: t, width: max(0, r - l), height: max(0, b - t))
    }
    private func col(_ px: CGFloat) -> Int { let p = (px - sideBar) / z; return p < ice.x ? cols.at(max(0, p)) : cols.at(p + from.x) }
    private func row(_ py: CGFloat) -> Int { let p = (py - topBar) / z; return p < ice.y ? rows.at(max(0, p)) : rows.at(p + from.y) }
    private func cell(_ p: NSPoint) -> Pos { Pos(min(maxRow - 1, max(0, row(p.y))), min(maxCol - 1, max(0, col(p.x)))) }
    func reveal(_ p: Pos) {
        sync()
        var q = from
        let v = CGSize(width: room.width / z - ice.x, height: room.height / z - ice.y), a = s.d.merge(p.r, p.c) ?? Area(p)
        if p.c >= s.d.freeze.c { let l = cols.pos(a.c0) - ice.x, r = cols.pos(a.c1 + 1) - ice.x; if l < q.x || r - l > v.width { q.x = l } else if r > q.x + v.width { q.x = r - v.width } }
        if p.r >= s.d.freeze.r { let t = rows.pos(a.r0) - ice.y, b = rows.pos(a.r1 + 1) - ice.y; if t < q.y || b - t > v.height { q.y = t } else if b > q.y + v.height { q.y = b - v.height } }
        scroll(to: q)
        clamp()
    }

    // MARK: Рисование

    override func draw(_ dirty: NSRect) {
        guard let g = NSGraphicsContext.current?.cgContext else { return }
        sync()
        NSColor.white.setFill(); room.fill()
        let r = room, f = s.d.freeze, fx = min(r.maxX, r.minX + ice.x * z), fy = min(r.maxY, r.minY + ice.y * z)
        let c0 = cols.at(ice.x + from.x), c1 = cols.at(ice.x + from.x + max(0, r.maxX - fx) / z), r0 = rows.at(ice.y + from.y), r1 = rows.at(ice.y + from.y + max(0, r.maxY - fy) / z)
        let painter = SheetPainter(s, e.book, z: z, x: { [unowned self] in self.x($0) }, y: { [unowned self] in self.y($0) }, w: { [unowned self] in self.cols.size($0) * self.z }, h: { [unowned self] in self.rows.size($0) * self.z })
        painter.arrows = e.arrows(s)
        painter.hide = editor.map { $0.home === s ? $0.at : nil } ?? nil
        func part(_ clip: NSRect, _ a: Area) {
            guard clip.width > 0, clip.height > 0 else { return }
            g.saveGState(); g.clip(to: clip)
            painter.draw(g, a)
            marks(g, a)
            corners(a)
            drawArts(g, clip)
            if Editor.borders { sheetsOfPaper(g, a) }
            g.restoreGState()
        }
        part(NSRect(x: fx, y: fy, width: r.maxX - fx, height: r.maxY - fy), Area(max(f.r, r0), max(f.c, c0), max(f.r, r1), max(f.c, c1)))
        if f.r > 0 { part(NSRect(x: fx, y: r.minY, width: r.maxX - fx, height: fy - r.minY), Area(0, max(f.c, c0), f.r - 1, max(f.c, c1))) }
        if f.c > 0 { part(NSRect(x: r.minX, y: fy, width: fx - r.minX, height: r.maxY - fy), Area(max(f.r, r0), 0, max(f.r, r1), f.c - 1)) }
        if f.r > 0, f.c > 0 { part(NSRect(x: r.minX, y: r.minY, width: fx - r.minX, height: fy - r.minY), Area(0, 0, f.r - 1, f.c - 1)) }
        NSColor(white: 0.45, alpha: 0.8).setFill()
        if f.c > 0 { NSRect(x: fx - 0.5, y: r.minY, width: 1, height: r.height).fill() }
        if f.r > 0 { NSRect(x: r.minX, y: fy - 0.5, width: r.width, height: 1).fill() }
        heads(g, r, fx, fy, c0, c1, r0, r1)
        if let l = line { Tint.greenNS.setFill(); (l.col ? NSRect(x: l.at - 0.75, y: 0, width: 1.5, height: r.maxY) : NSRect(x: 0, y: l.at - 0.75, width: r.maxX, height: 1.5)).fill() }
    }
    // MARK: Диаграммы и рисунки

    private var arts: [Int: (key: Int, art: ChartArt)] = [:]
    private var pulled: (id: Int, r: NSRect)? = nil                  // место, пока тянут мышью
    private var lugged: CGPoint?                                      // сдвиг выделенного лассо, пока его тянут
    var live: [Int: [InkTrace]] = [:]                                // рисунки, которые прямо сейчас стирают или перекрашивают
    private var desk: InkDesk?
    /// Место на листе в точках при масштабе 100%, без прокрутки
    func home(_ a: Art) -> NSRect {
        sync()
        return a.home(cols, rows)
    }
    private func rect(of a: Art) -> NSRect {
        if let p = pulled, p.id == a.id { return p.r }
        let q = home(a), r = NSRect(x: x(a.from.c) + (q.minX - cols.pos(a.from.c)) * z, y: y(a.from.r) + (q.minY - rows.pos(a.from.r)) * z, width: q.width * z, height: q.height * z)
        if let d = lugged, e.many.contains(a.id) { return r.offsetBy(dx: d.x, dy: d.y) }
        return r
    }
    /// Вместе с толщиной пера
    private func hull(_ a: Art) -> NSRect {
        let r = rect(of: a)
        if a.kind == .shape || a.kind == .picture {
            let f = a.spin(Frame(x: Double(r.minX), y: Double(r.minY), w: Double(r.width), h: Double(r.height)))
            return f.rect.applying(f.transform(flip: false)).insetBy(dx: a.kind == .shape ? -2 : 0, dy: a.kind == .shape ? -2 : 0)
        }
        guard a.kind == .ink else { return r }
        let w = CGFloat(live[a.id].map { InkTrace.reach($0) } ?? InkKit.drawing(e.book.pack, a.part).map { InkTrace.reach($0.traces) } ?? 1) * z * 4 / 3 + 3
        return r.insetBy(dx: -w, dy: -w)
    }
    func sees(_ a: Art) -> Bool { hull(a).intersects(room) }
    /// Точка листа → ячейка и сдвиг в ней
    func peg(sheet p: CGPoint) -> Peg {
        sync()
        let c = min(maxCol - 1, max(0, cols.at(p.x))), r = min(maxRow - 1, max(0, rows.at(p.y)))
        return Peg(r: r, c: c, dy: max(0, Int((p.y - rows.pos(r)) * CGFloat(Art.unit))), dx: max(0, Int((p.x - cols.pos(c)) * CGFloat(Art.unit))))
    }
    /// Где на экране начинается лист для той части, в которой лежит точка: закреплённая часть не прокручивается
    func origin(at p: NSPoint, in v: NSView) -> CGPoint {
        sync()
        let q = convert(p, from: v), o = NSPoint(x: sideBar - ((q.x - sideBar) / z < ice.x ? 0 : from.x * z), y: topBar - ((q.y - topBar) / z < ice.y ? 0 : from.y * z))
        return v.convert(o, from: self)
    }
    /// Перо взяли или положили
    func arm() {
        guard InkHand.on(e.tool) else {
            guard let d = desk else { return }
            desk = nil
            d.hand.stop(); d.removeFromSuperview()
            window?.invalidateCursorRects(for: self)
            if window?.firstResponder === window || window?.firstResponder === d { window?.makeFirstResponder(self) }
            return
        }
        if editor != nil, !finish() { DispatchQueue.main.async { [weak self] in self?.e.tool = nil }; return }
        popover?.close()
        let d = desk ?? InkDesk(e)
        if desk == nil { desk = d; addSubview(d) }
        d.frame = room
        d.hand.stop()
        window?.makeFirstResponder(d)
        window?.invalidateCursorRects(for: d)
        needsDisplay = true
    }
    private func drawInk(_ g: CGContext, _ a: Art, _ r: NSRect) {
        let k = z * 4 / 3
        g.saveGState()
        defer { g.restoreGState() }
        if let l = live[a.id] {
            let h = home(a)
            g.translateBy(x: r.minX - h.minX * z, y: r.minY - h.minY * z); g.scaleBy(x: k, y: k)
            for t in l { InkKit.paint(g, InkKit.outline(t), t.brush) }
        } else if let d = InkKit.drawing(e.book.pack, a.part) {
            let f = a.spin(Frame(x: 0, y: 0, w: Double(r.width / k), h: Double(r.height / k)))
            g.translateBy(x: r.minX, y: r.minY); g.scaleBy(x: k, y: k); g.concatenate(f.transform(flip: true))
            for q in d.shapes(f.w, f.h) { InkKit.paint(g, q.path, q.brush) }
        }
    }
    private func drawShape(_ g: CGContext, _ a: Art, _ r: NSRect) {
        guard let x = Figure.node(a.anchor), let p = x.first("spPr") else { return }
        let k = z * 4 / 3, f = a.spin(Frame(x: 0, y: 0, w: Double(r.width / k), h: Double(r.height / k)))
        g.saveGState()
        g.translateBy(x: r.minX, y: r.minY); g.scaleBy(x: k, y: k)
        g.saveGState()
        g.concatenate(f.transform(flip: true)); g.translateBy(x: CGFloat(f.x), y: CGFloat(f.y))
        Figure(p, x.first("style"), e.book.styles).draw(g, f.w, f.h)
        g.restoreGState()
        if writing != a.id {
            // Текст поворачивается вместе с фигурой, но не отражается
            g.concatenate(f.transform(flip: false)); g.translateBy(x: CGFloat(f.x), y: CGFloat(f.y))
            ShapeText.draw(g, x, f.w, f.h, e.book.styles)
        }
        g.restoreGState()
    }
    private var writing: Int?
    /// Текст фигуры правится прямо в ней
    func writeShape(_ id: Int) {
        guard let a = s.d.arts.first(where: { $0.id == id }), let x = Figure.node(a.anchor), x.local == "sp", writing == nil else { return }
        if Equation.sole(x) != nil { e.pickArt(id); e.editEquation(); return }
        let r = rect(of: a), k = z * 4 / 3, l = ShapeText.look(x), st = e.book.styles, body = ShapeText.room(x, Double(r.width / k), Double(r.height / k))
        let v = ShapeWriter(frame: NSRect(x: r.minX + body.minX * k, y: r.minY + body.minY * k, width: max(60, body.width * k), height: max(24, body.height * k)))
        let name = l?.first("latin")?["typeface"] ?? "+mn-lt", ink = ShapeText.ink(l, x, st)
        v.isRichText = false; v.allowsUndo = true; v.drawsBackground = true
        v.backgroundColor = ink.hsl.l > 0.6 ? NSColor(white: 0.25, alpha: 0.96) : NSColor(white: 1, alpha: 0.96)
        v.textColor = ink.ns; v.insertionPointColor = ink.ns
        v.font = Fonts.font(name.hasPrefix("+") ? st.minor : name, (l?.dbl("sz") ?? 1100) / 100 * Double(k), bold: l?.flag("b") == true, italic: l?.flag("i") == true)
        let side = ShapeText.side(x)
        v.alignment = side == "ctr" ? .center : (side == "r" ? .right : .left)
        v.string = ShapeText.plain(x)
        v.done = { [weak self, weak v] t in
            guard let g = self else { return }
            g.writing = nil
            DispatchQueue.main.async { v?.removeFromSuperview(); if g.window?.firstResponder === g.window { g.window?.makeFirstResponder(g) } }
            if let q = t { g.e.setShapeText(id, q) }
            g.needsDisplay = true
        }
        writing = id
        addSubview(v)
        window?.makeFirstResponder(v)
        v.selectAll(nil)
        needsDisplay = true
    }
    /// Видимая часть листа, в точках при масштабе 100%
    var seen: CGRect { sync(); let r = room; return CGRect(x: ice.x + from.x, y: ice.y + from.y, width: max(50, r.width / z - ice.x), height: max(50, r.height / z - ice.y)) }

    // MARK: Картинки мышью

    private func dropped(_ i: NSDraggingInfo) -> (urls: [URL], tag: String?) {
        let b = i.draggingPasteboard, l = (b.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []).filter { ["png", "jpg", "jpeg", "gif", "tif", "tiff", "heic", "webp", "bmp", "svg", "pdf"].contains($0.pathExtension.lowercased()) }
        let t = b.string(forType: .string)
        return (l, t?.hasPrefix(IconInsert.prefix) == true ? t : nil)
    }
    override func draggingEntered(_ i: NSDraggingInfo) -> NSDragOperation { let d = dropped(i); return d.urls.isEmpty && d.tag == nil ? [] : .copy }
    override func draggingUpdated(_ i: NSDraggingInfo) -> NSDragOperation { draggingEntered(i) }
    override func performDragOperation(_ i: NSDraggingInfo) -> Bool {
        let d = dropped(i), p = convert(i.draggingLocation, from: nil), o = origin(at: p, in: self), q = CGPoint(x: (p.x - o.x) / z, y: (p.y - o.y) / z)
        if let t = d.tag { return IconInsert.add(t, to: e, at: q) }
        for u in d.urls { e.insertPicture(u, at: q) }
        return !d.urls.isEmpty
    }
    /// Щелчок по рисунку от руки — это щелчок по самой линии, а не по пустому месту вокруг неё
    private func touches(_ a: Art, _ p: NSPoint) -> Bool {
        guard hull(a).contains(p) else { return false }
        guard a.kind == .ink || a.kind == .shape, e.artID != a.id else { return true }
        if a.kind == .shape {
            guard let x = Figure.node(a.anchor), let sp = x.first("spPr"), ShapeText.plain(x).isEmpty, Equation.sole(x) == nil else { return true }
            let r = rect(of: a), k = z * 4 / 3, f = a.spin(Frame(x: 0, y: 0, w: Double(r.width / k), h: Double(r.height / k)))
            let q = CGPoint(x: (p.x - r.minX) / k, y: (p.y - r.minY) / k).applying(f.transform(flip: true).inverted())
            return Figure(sp, x.first("style"), e.book.styles).near(CGPoint(x: Double(q.x) - f.x, y: Double(q.y) - f.y), f.w, f.h, Double(4 / k))
        }
        let o = origin(at: p, in: self), k = z * 4 / 3, q = CGPoint(x: (p.x - o.x) / k, y: (p.y - o.y) / k), far = Double(4 / k)
        return e.inkTraces(a)?.contains { $0.near(q, q, $0.brush.width / 2 + far) } ?? false
    }
    /// Рамка вокруг всего, что обвели лассо
    private var crowd: NSRect? {
        let l = e.bunch
        return l.isEmpty ? nil : l.dropFirst().reduce(hull(l[0])) { $0.union(hull($1)) }.insetBy(dx: -3, dy: -3)
    }
    private func lug(_ ev: NSEvent) {
        let p0 = convert(ev.locationInWindow, from: nil)
        NSCursor.closedHand.set()
        let went = hold(ev) { p, x in
            var d = CGPoint(x: p.x - p0.x, y: p.y - p0.y)
            if x.modifierFlags.contains(.shift) { if abs(d.x) > abs(d.y) { d.y = 0 } else { d.x = 0 } }
            lugged = d
            needsDisplay = true
        }
        let d = lugged ?? .zero
        lugged = nil
        needsDisplay = true
        if went { shiftMany(d.x / z, d.y / z) }
    }
    /// Сдвиг выделенного лассо, в точках листа
    private func shiftMany(_ dx: CGFloat, _ dy: CGFloat) {
        let l = e.bunch.filter { $0.movable }.map { (id: $0.id, r: home($0)) }
        // Всё вместе не заходит левее и выше первой ячейки
        let x = max(dx, -(l.map { $0.r.minX }.min() ?? 0)), y = max(dy, -(l.map { $0.r.minY }.min() ?? 0))
        var a: [Int: Peg] = [:], b: [Int: Peg] = [:]
        for q in l { a[q.id] = peg(sheet: CGPoint(x: q.r.minX + x, y: q.r.minY + y)); b[q.id] = peg(sheet: CGPoint(x: q.r.maxX + x, y: q.r.maxY + y)) }
        e.moveMany(a, b)
    }
    /// Точка экрана → ячейка и сдвиг в ней
    private func peg(_ p: NSPoint) -> Peg {
        let c = min(maxCol - 1, max(0, col(p.x))), r = min(maxRow - 1, max(0, row(p.y)))
        return Peg(r: r, c: c, dy: max(0, Int((p.y - y(r)) / z * CGFloat(Art.unit))), dx: max(0, Int((p.x - x(c)) / z * CGFloat(Art.unit))))
    }
    /// Правый нижний угол рисунка, если в файле записан только его размер
    func corner(_ a: Art) -> Peg { let r = rect(of: a); return peg(NSPoint(x: r.maxX, y: r.maxY)) }
    /// Место для новой диаграммы: справа от данных, но так, чтобы её было видно
    func room(for a: Area) -> (from: Peg, to: Peg)? {
        sync()
        let v = room, w = min(500 * z, v.width - 30), h = min(300 * z, v.height - 30), q = rect(a)
        let left = max(v.minX + 10, min(q.maxX + 18, v.maxX - w - 14)), top = max(v.minY + 10, min(q.minY + 6, v.maxY - h - 14))
        return (peg(NSPoint(x: left, y: top)), peg(NSPoint(x: left + w, y: top + h)))
    }
    private func drawArts(_ g: CGContext, _ clip: NSRect) {
        for a in s.d.arts where a.kind != .other {
            let r = rect(of: a)
            guard a.kind == .ink || a.kind == .shape || (r.width > 1 && r.height > 1), hull(a).intersects(clip) else { continue }
            if a.kind == .ink { drawInk(g, a, r) } else if a.kind == .shape { drawShape(g, a, r) } else if a.kind == .chart, let t = a.tree {
                let k = SheetData.count &* 1009 &+ e.book.engine.stamp
                if arts[a.id]?.key != k { arts[a.id] = (key: k, art: ChartArt(t, ChartFeed(book: e.book, sheet: s))) }
                g.saveGState()
                g.clip(to: r.insetBy(dx: -1, dy: -1)); g.translateBy(x: r.minX, y: r.minY); g.scaleBy(x: z, y: z)
                arts[a.id]?.art.draw(g, Double(r.width / z), Double(r.height / z))
                g.restoreGState()
            } else if a.kind == .slicer, let x = a.slice {
                let l = sliceList(a.id, x)
                g.saveGState()
                g.translateBy(x: r.minX, y: r.minY); g.scaleBy(x: z, y: z)
                SliceArt.draw(g, x, l, Double(r.width / z), Double(r.height / z), shift(a, x, l.count), many.contains(a.id), e.book.styles)
                g.restoreGState()
            } else if a.kind == .picture { a.drawPicture(g, e.book.pack, r) }
            if e.artID == a.id {
                let r = hull(a)
                outline(r, GridView.green, 1.5)
                if a.kind == .chart { drawPart(a) }
                if a.movable { for q in grips(r) { NSColor.white.setFill(); let o = NSBezierPath(ovalIn: q); o.fill(); GridView.green.setStroke(); o.lineWidth = 1.5; o.stroke() } }
            }
        }
        if let q = crowd {
            let b = NSBezierPath(roundedRect: q, xRadius: 4, yRadius: 4)
            Tint.violetNS.withAlphaComponent(0.06).setFill(); b.fill()
            b.lineWidth = 1.5; b.setLineDash([5, 4], count: 2, phase: 0); Tint.violetNS.setStroke(); b.stroke()
        }
    }
    /// Восемь точек по краям: слева направо, сверху вниз
    private func grips(_ r: NSRect) -> [NSRect] {
        [(0.0, 0.0), (0.5, 0.0), (1.0, 0.0), (0.0, 0.5), (1.0, 0.5), (0.0, 1.0), (0.5, 1.0), (1.0, 1.0)].map { (k: (Double, Double)) -> NSRect in NSRect(x: r.minX + r.width * CGFloat(k.0) - 4.5, y: r.minY + r.height * CGFloat(k.1) - 4.5, width: 9, height: 9) }
    }
    /// Что под указателем: grip 0…7 — точка на краю, 8 — сама диаграмма
    private func artAt(_ p: NSPoint) -> (art: Art, grip: Int)? {
        guard !s.d.arts.isEmpty, room.contains(p), editor == nil else { return nil }
        if let a = e.art, a.movable, let i = grips(hull(a)).firstIndex(where: { $0.insetBy(dx: -3, dy: -3).contains(p) }) { return (a, i) }
        return s.d.arts.last { $0.kind != .other && touches($0, p) }.map { ($0, 8) }
    }
    // MARK: Срезы

    private var sliced: [Int: (key: Int, list: [SliceItem])] = [:], shifts: [Int: Double] = [:], many = Set<Int>()
    private func sliceList(_ id: Int, _ x: Slice) -> [SliceItem] {
        let k = SheetData.count &* 1009 &+ e.book.engine.stamp
        if let q = sliced[id], q.key == k { return q.list }
        let l = e.sliceItems(x)
        sliced[id] = (key: k, list: l)
        return l
    }
    private func shift(_ a: Art, _ x: Slice, _ n: Int) -> Double { min(shifts[a.id] ?? 0, SliceArt.most(n, x, Double(rect(of: a).height / z))) }
    private func sliceHit(_ a: Art, _ p: NSPoint) -> SliceArt.Hit? {
        guard let x = a.slice else { return nil }
        let r = rect(of: a), n = sliceList(a.id, x).count
        return SliceArt.hit(CGPoint(x: (p.x - r.minX) / z, y: (p.y - r.minY) / z), n, x, Double(r.width / z), Double(r.height / z), shift(a, x, n))
    }
    private func sliceDown(_ a: Art, _ p: NSPoint, _ ev: NSEvent) -> Bool {
        guard let x = a.slice, let h = sliceHit(a, p) else { return false }
        switch h {
        case .head: return false
        case .clear: e.clearSlice(x)
        case .many: if many.contains(a.id) { many.remove(a.id) } else { many.insert(a.id) }
        case .item(let i): let l = sliceList(a.id, x); if l.indices.contains(i) { e.pickSlice(x, l[i].key, add: many.contains(a.id) || ev.modifierFlags.contains(.command)) }
        }
        needsDisplay = true
        return true
    }

    // MARK: Части диаграммы

    private var partPull: NSRect?                                    // рамка части, пока её тянут
    /// Точка или рамка диаграммы — в точки экрана
    private func onScreen(_ q: CGRect, _ a: Art) -> NSRect { let r = rect(of: a); return NSRect(x: r.minX + q.minX * z, y: r.minY + q.minY * z, width: q.width * z, height: q.height * z) }
    private func partGrips(_ r: NSRect) -> [NSRect] { grips(r).map { $0.insetBy(dx: 1, dy: 1) } }
    private func drawPart(_ a: Art) {
        guard let p = e.chartPart, let k = arts[a.id]?.art.spots else { return }
        let gray = NSColor(white: 0.45, alpha: 1)
        func frame(_ q: NSRect) { let b = NSBezierPath(rect: q); b.lineWidth = 1; gray.setStroke(); b.stroke() }
        if let q = partPull { NSColor.white.withAlphaComponent(0.35).setFill(); q.fill(); let b = NSBezierPath(rect: q); b.lineWidth = 1.25; b.setLineDash([4, 3], count: 2, phase: 0); GridView.green.setStroke(); b.stroke(); return }
        let l = k.members(p)
        if case .labels = p { for q in l { frame(onScreen(q.r, a).insetBy(dx: -2, dy: -1)) }; return }
        // Столбики и доли обводятся по своей форме
        if l.contains(where: { $0.path != nil }), let g = NSGraphicsContext.current?.cgContext {
            let r = rect(of: a)
            g.saveGState(); g.translateBy(x: r.minX, y: r.minY); g.scaleBy(x: z, y: z)
            for q in l { if let f = q.path {
                g.addPath(f); g.setStrokeColor(NSColor.white.cgColor); g.setLineWidth(3 / z); g.strokePath()
                g.addPath(f); g.setStrokeColor(NSColor(white: 0.2, alpha: 1).cgColor); g.setLineWidth(1.25 / z); g.strokePath()
            } }
            g.restoreGState()
            return
        }
        guard let c = k.rect(p) else { return }
        let q = onScreen(c, a).insetBy(dx: p.sized ? 0 : -3, dy: p.sized ? 0 : -2)
        frame(q)
        if p.sized { for o in partGrips(q) { NSColor.white.setFill(); o.fill(); frame(o) } }
    }
    /// Щелчок внутри выделенной диаграммы: сначала целая часть, потом её доля
    private func chartDown(_ a: Art, _ p: NSPoint, _ ev: NSEvent) -> Bool {
        guard let k = arts[a.id]?.art.spots else { return false }
        let r = rect(of: a), q = CGPoint(x: (p.x - r.minX) / z, y: (p.y - r.minY) / z), free = a.movable && !e.chartIsX
        if free, let c = e.chartPart, c.sized, let o = k.rect(c), let i = partGrips(onScreen(o, a)).firstIndex(where: { $0.insetBy(dx: -3, dy: -3).contains(p) }) { pullPart(a, c, i, ev); return true }
        guard let hit = k.hit(q) else { e.chartPart = nil; needsDisplay = true; return false }
        if ev.clickCount == 2 { e.chartPart = hit; needsDisplay = true; writePart(hit); return true }
        let same = e.chartPart?.group == hit.group, target = same ? hit : hit.group
        var mover = target
        if case .entry = target { mover = .legend }
        if free, mover.movable, same || mover.texty {
            e.chartPart = target; needsDisplay = true
            pullPart(a, mover, 8, ev)
            return true
        }
        if a.movable, pull(a, 8, ev) { return true }
        e.chartPart = target; needsDisplay = true
        return true
    }
    private func pullPart(_ a: Art, _ part: ChartPart, _ grip: Int, _ ev: NSEvent) {
        guard let k = arts[a.id]?.art.spots, let c = k.rect(part) else { return }
        let r0 = onScreen(c, a), home = rect(of: a), p0 = convert(ev.locationInWindow, from: nil)
        let went = hold(ev) { p, _ in
            let dx = p.x - p0.x, dy = p.y - p0.y
            var q = r0
            if grip == 8 { q.origin.x = max(home.minX, min(home.maxX - q.width, q.minX + dx)); q.origin.y = max(home.minY, min(home.maxY - q.height, q.minY + dy)) } else {
                let kx = [0, 1, 2, 0, 2, 0, 1, 2][grip], ky = [0, 0, 0, 1, 1, 2, 2, 2][grip]
                var l = q.minX, t = q.minY, rr = q.maxX, b = q.maxY
                if kx == 0 { l = max(home.minX, min(l + dx, rr - 20)) }
                if kx == 2 { rr = min(home.maxX, max(rr + dx, l + 20)) }
                if ky == 0 { t = max(home.minY, min(t + dy, b - 14)) }
                if ky == 2 { b = min(home.maxY, max(b + dy, t + 14)) }
                q = NSRect(x: l, y: t, width: rr - l, height: b - t)
            }
            partPull = q; needsDisplay = true
        }
        let q = partPull
        partPull = nil; needsDisplay = true
        guard went, let n = q, n != r0 else { return }
        let w = Double(home.width), h = Double(home.height)
        e.movePart(part, ChartPlace(x: Double(n.minX - home.minX) / w, y: Double(n.minY - home.minY) / h, w: Double(n.width) / w, h: Double(n.height) / h), by: CGPoint(x: Double(n.minX - r0.minX) / w, y: Double(n.minY - r0.minY) / h))
    }
    func partBold(_ p: ChartPart) -> Bool { e.artID.flatMap { arts[$0]?.art.looks[p.key]?.bold } ?? false }
    /// Правка текста прямо на диаграмме; у долей и столбиков — выбор цвета
    func writePart(_ p: ChartPart) {
        guard let a = e.art, a.kind == .chart, let k = arts[a.id]?.art.spots else { return }
        if !p.texty {
            if e.chartIsX { return }
            tintPart(p); return
        }
        let one = k.list.last { $0.part == p && $0.path == nil }
        guard let spot = one, let t = e.partText(p, spot.s) else {
            switch p {
            case .legend, .labels, .cats: e.note = T("Щёлкните ещё раз по нужной надписи, затем дважды — чтобы исправить её")
            case .values: Habit.set("chart.pane", true); Habit.set("chart.fields", false); e.note = T("Вид чисел и границы оси настраиваются справа: «Ось значений»"); e.objectWillChange.send()
            default: if e.note.isEmpty { e.note = T("Эта надпись берётся из данных: исправьте её в таблице") }
            }
            return
        }
        let q = onScreen(spot.r, a), w = max(130, q.width + 36), f = PartField(frame: NSRect(x: max(sideBar + 2, min(q.midX - w / 2, room.maxX - w - 4)), y: q.midY - 12, width: w, height: 24))
        f.stringValue = t; f.font = .systemFont(ofSize: 13)
        f.done = { [weak self, weak f] s in
            guard let g = self else { return }
            DispatchQueue.main.async {
                f?.removeFromSuperview()
                g.window?.makeFirstResponder(g)
                if let x = s, x != t { g.e.setPartText(p, x) }
                g.needsDisplay = true
            }
        }
        addSubview(f)
        window?.makeFirstResponder(f)
        f.selectText(nil)
    }
    /// Палитра рядом с выделенной частью
    func tintPart(_ p: ChartPart) {
        guard let a = e.art, let k = arts[a.id]?.art.spots, let c = k.rect(p) else { return }
        let o = NSPopover()
        o.behavior = .transient
        o.contentViewController = NSHostingController(rootView: Palette(e: e, none: nil) { [weak self, weak o] c in o?.close(); if let g = self, let x = c { g.e.colorPart(p, g.e.book.rgb(x).hex) } }.padding(4))
        o.show(relativeTo: onScreen(c, a).intersection(bounds), of: self, preferredEdge: .maxX)
    }
    @discardableResult private func pull(_ a: Art, _ grip: Int, _ ev: NSEvent) -> Bool {
        let r0 = rect(of: a), p0 = convert(ev.locationInWindow, from: nil), ratio = r0.width / max(1, r0.height)
        let went = hold(ev) { p, x in
            let d = CGPoint(x: p.x - p0.x, y: p.y - p0.y)
            var q = r0
            if grip == 8 { q.origin.x = max(sideBar, q.minX + d.x); q.origin.y = max(topBar, q.minY + d.y) } else {
                let kx = [0, 1, 2, 0, 2, 0, 1, 2][grip], ky = [0, 0, 0, 1, 1, 2, 2, 2][grip]
                var l = q.minX, t = q.minY, rr = q.maxX, b = q.maxY
                if kx == 0 { l = min(max(sideBar, l + d.x), rr - 24) }
                if kx == 2 { rr = max(rr + d.x, l + 24) }
                if ky == 0 { t = min(max(topBar, t + d.y), b - 24) }
                if ky == 2 { b = max(b + d.y, t + 24) }
                // Рисунок за угол тянется без искажений, диаграмма — с ⇧
                if kx != 1, ky != 1, (a.kind != .chart && a.kind != .shape) || x.modifierFlags.contains(.shift) { let h = (rr - l) / ratio; if ky == 0 { t = b - h } else { b = t + h } }
                q = NSRect(x: l, y: t, width: rr - l, height: b - t)
            }
            pulled = (id: a.id, r: q)
            needsDisplay = true
        }
        let q = pulled?.r
        pulled = nil
        needsDisplay = true
        guard went, let r = q else { return false }
        let u = CGFloat(Art.unit) / z
        e.placeArt(a.id, peg(NSPoint(x: r.minX, y: r.minY)), peg(NSPoint(x: r.maxX, y: r.maxY)), Int(r.width * u), Int(r.height * u))
        return true
    }
    private func artMenu(_ a: Art) -> NSMenu {
        let m = NSMenu()
        func add(_ t: String, _ key: String = "", _ f: @escaping (Editor) -> Void) { m.addItem(ActionItem(T(t), key: key, []) { [weak self] in if let g = self { f(g.e) } }) }
        if a.kind == .picture {
            // Окно открывается, когда меню уже закрылось
            add("Коррекция…") { e in DispatchQueue.main.async { e.adjustPicture() } }
            add("Обрезать…") { e in DispatchQueue.main.async { e.adjustPicture(crop: true) } }
            add("Удалить фон…") { e in DispatchQueue.main.async { e.removePictureBackground() } }
            add("Заменить…") { e in DispatchQueue.main.async { e.replacePicture() } }
            if e.canRevertPicture { add("Вернуть исходный") { $0.revertPicture() } }
            m.addItem(.separator())
        }
        if a.kind == .slicer, let x = a.slice {
            add("Снять выбор") { $0.clearSlice(x) }
            for n in 1...4 { let i = ActionItem(Tf("Столбцов: %@", String(n)), key: "", []) { [weak self] in self?.e.changeSlice { $0.columns = n } }; i.state = x.columns == n ? .on : .off; m.addItem(i) }
            m.addItem(.separator())
        }
        if a.kind == .chart, let p = e.chartPart {
            let t = NSMenuItem(title: T(p.name), action: nil, keyEquivalent: ""); t.isEnabled = false; m.addItem(t)
            if p.texty { add("Изменить текст…") { e in DispatchQueue.main.async { e.grid?.writePart(p) } } }
            if !e.chartIsX || p.texty { add("Цвет…") { e in DispatchQueue.main.async { e.grid?.tintPart(p) } } }
            if p.texty { add("Удалить надпись", "\u{8}") { $0.dropPart(p) } }
            if !e.chartIsX { add("Вернуть как было") { $0.resetPart(p) } }
            m.addItem(.separator())
        }
        add("На передний план") { $0.stackArt(front: true) }
        add("На задний план") { $0.stackArt(front: false) }
        m.addItem(.separator())
        add(a.kind == .chart ? "Удалить диаграмму" : "Удалить", a.kind == .chart && e.chartPart?.texty == true ? "" : "\u{8}") { $0.dropArt() }
        return m
    }

    private var paper: (sheet: ObjectIdentifier, rev: Int, cuts: (rows: [Int], cols: [Int]))?
    /// Где на бумаге кончаются страницы
    private func sheetsOfPaper(_ g: CGContext, _ a: Area) {
        if paper?.sheet != ObjectIdentifier(s) || paper?.rev != s.d.rev { paper = (sheet: ObjectIdentifier(s), rev: s.d.rev, cuts: PrintSheet(e, s, PageLook(s, e.book)).cuts) }
        guard let q = paper?.cuts, let r0 = q.rows.first, let r1 = q.rows.last, let c0 = q.cols.first, let c1 = q.cols.last else { return }
        g.saveGState()
        g.setStrokeColor(Tint.blueNS.cgColor); g.setLineWidth(1.25); g.setLineDash(phase: 0, lengths: [6, 4])
        let top = y(max(r0, a.r0)), low = y(min(r1, a.r1 + 1)), left = x(max(c0, a.c0)), right = x(min(c1, a.c1 + 1))
        if low > top { for c in q.cols where c >= a.c0 && c <= a.c1 + 1 { let p = x(c); g.move(to: CGPoint(x: p, y: top)); g.addLine(to: CGPoint(x: p, y: low)) } }
        if right > left { for r in q.rows where r >= a.r0 && r <= a.r1 + 1 { let p = y(r); g.move(to: CGPoint(x: left, y: p)); g.addLine(to: CGPoint(x: right, y: p)) } }
        g.strokePath()
        g.restoreGState()
    }
    /// Замочек у защищённых и открытых ячеек, уголок снизу у ячеек с проверкой данных
    private func signs(_ a: Area) {
        guard z > 0.45 else { return }
        for q in e.ruleAreas(s) {
            guard let v = q.cut(a) else { continue }
            Tint.tealNS.setFill()
            for r in v.r0...v.r1 where rows.size(r) > 3 { for c in v.c0...v.c1 where cols.size(c) > 3 {
                let m = s.d.merges.isEmpty ? nil : s.d.merge(r, c)
                if let x = m, x.r0 != r || x.c0 != c { continue }
                let b = rect(m ?? Area(Pos(r, c))), k = min(7, max(4, 6 * z)), p = NSBezierPath()
                p.move(to: NSPoint(x: b.maxX - 1, y: b.maxY - 1 - k)); p.line(to: NSPoint(x: b.maxX - 1, y: b.maxY - 1)); p.line(to: NSPoint(x: b.maxX - 1 - k, y: b.maxY - 1)); p.close(); p.fill()
            } }
        }
        // На защищённом листе закрыто почти всё: замок стоит только там, где что-то написано
        let shut = e.shieldOf(s) != nil
        var known: [Int32: Bool] = [:]
        s.d.each(a) { r, x in
            let locked = known[x.s] ?? e.book.styles.look(Int(x.s)).locked
            known[x.s] = locked
            if locked, !shut || x.blank { return }
            let c = Int(x.c)
            guard rows.size(r) > 3, cols.size(c) > 14 else { return }
            let m = s.d.merges.isEmpty ? nil : s.d.merge(r, c)
            if let q = m, q.r0 != r || q.c0 != c { return }
            let b = rect(m ?? Area(Pos(r, c)))
            // Замок стоит с той стороны, где нет букв: у текста справа, у чисел слева
            let k = min(1.15, max(0.75, z * 0.9)), h = e.book.styles.look(Int(x.s)).h, left = h == "left" || h == "general" && x.v.string != nil
            padlock(NSPoint(x: left ? b.maxX - 7.5 * k - 1.5 : b.minX + 1.5, y: b.minY + 1.5), k, open: !locked)
        }
    }
    /// Маленький замок: закрытый серый, открытый зелёный
    private func padlock(_ o: NSPoint, _ k: CGFloat, open: Bool) {
        let ink = open ? Tint.greenNS : NSColor(white: 0.5, alpha: 1), bow = NSBezierPath()
        let x = o.x + (open ? 2.6 : 0) * k                               // у открытого дужка сдвинута вбок
        bow.move(to: NSPoint(x: x + 1.2 * k, y: o.y + 3.2 * k)); bow.line(to: NSPoint(x: x + 1.2 * k, y: o.y + 2 * k))
        bow.curve(to: NSPoint(x: x + 4 * k, y: o.y + 2 * k), controlPoint1: NSPoint(x: x + 1.2 * k, y: o.y + 0.2 * k), controlPoint2: NSPoint(x: x + 4 * k, y: o.y + 0.2 * k))
        if !open { bow.line(to: NSPoint(x: x + 4 * k, y: o.y + 3.2 * k)) }
        bow.lineWidth = 0.9 * k; ink.setStroke(); bow.stroke()
        ink.setFill(); NSBezierPath(roundedRect: NSRect(x: o.x, y: o.y + 3 * k, width: 5.2 * k, height: 3.9 * k), xRadius: 0.8 * k, yRadius: 0.8 * k).fill()
    }

    /// Уголок у ячейки с примечанием и стрелка выпадающего списка
    private func corners(_ a: Area) {
        if Editor.marks { signs(a) }
        // Отличия от другой версии книги
        for q in e.compared?.spots[s.name.lowercased()] ?? [] {
            guard let v = q.area.cut(a) else { continue }
            let r = rect(v)
            q.tint.withAlphaComponent(0.16).setFill(); r.fill(using: .sourceOver)
            if q.area.one { q.tint.withAlphaComponent(0.8).setStroke(); let b = NSBezierPath(rect: r.insetBy(dx: 1, dy: 1)); b.lineWidth = 1.5; b.stroke() }
        }
        for m in s.d.remarks where a.has(m.at.r, m.at.c) && (!m.done || e.showDone) {
            let q = rect(s.d.merge(m.at.r, m.at.c) ?? Area(m.at)), k = min(8, max(5, 7 * z)), p = NSBezierPath()
            guard q.width > 3, q.height > 3 else { continue }
            p.move(to: NSPoint(x: q.maxX - 1 - k, y: q.minY)); p.line(to: NSPoint(x: q.maxX - 1, y: q.minY)); p.line(to: NSPoint(x: q.maxX - 1, y: q.minY + k)); p.close()
            (m.done ? NSColor(white: 0.6, alpha: 1) : (m.note ? Tint.redNS : Tint.violetNS)).setFill(); p.fill()
        }
        if let q = listButton, editor == nil, a.has(s.active.r, s.active.c) {
            let p = NSBezierPath(roundedRect: q, xRadius: 3, yRadius: 3), t = NSBezierPath(), k = q.width / 16
            NSColor.white.setFill(); p.fill(); GridView.green.setStroke(); p.lineWidth = 1; p.stroke()
            t.move(to: NSPoint(x: q.minX + 4.5 * k, y: q.minY + 6.3 * k)); t.line(to: NSPoint(x: q.minX + 11.5 * k, y: q.minY + 6.3 * k)); t.line(to: NSPoint(x: q.minX + 8 * k, y: q.minY + 10.5 * k)); t.close()
            GridView.green.setFill(); t.fill()
        }
    }
    /// Кнопка списка — у правого края выделенной ячейки
    private var listButton: NSRect? {
        guard e.ruleAt(s, s.active)?.node["type"] == "list", e.ruleAt(s, s.active)?.node.flag("showDropDown") != true else { return nil }
        return SheetPainter.arrow(rect(s.d.merge(s.active.r, s.active.c) ?? Area(s.active)), z)
    }
    func openList() {
        guard let l = e.choices(s, s.active), !l.isEmpty else { NSSound.beep(); return }
        let m = NSMenu(), now = e.shown(s, s.active.r, s.active.c), p = s.active, r = rect(s.d.merge(p.r, p.c) ?? Area(p))
        for t in l.prefix(500) {
            let i = ActionItem(t.isEmpty ? " " : t) { [weak self] in
                guard let g = self else { return }
                do { try g.e.enter(Typed.read(t) == nil && t.hasPrefix("=") ? "'" + t : t, g.s, p) } catch { g.e.note = (error as? Editor.Wrong)?.text ?? ""; NSSound.beep() }
            }
            i.state = t == now ? .on : .off
            m.addItem(i)
        }
        m.minimumWidth = r.width
        m.popUp(positioning: nil, at: NSPoint(x: r.minX, y: r.maxY + 2), in: self)
    }
    /// Где в ячейке стоит флажок
    private func checkBox(_ c: Pos) -> NSRect? {
        guard e.isCheck(s, c), let v = s.d.cell(c.r, c.c)?.v, case .bool = v else { return nil }
        return SheetPainter.box(rect(s.d.merge(c.r, c.c) ?? Area(c)), e.book.styles.look(s.d.style(c.r, c.c)), z)
    }

    private static let green = NSColor(srgbRed: 0.10, green: 0.50, blue: 0.29, alpha: 1)
    /// Выделение, скопированное, ссылки набираемой формулы
    private func marks(_ g: CGContext, _ a: Area) {
        let on = window?.firstResponder === self || editor != nil
        for q in s.sel where q.meets(a) {
            let r = rect(q)
            if !(q.one || s.d.merge(q.r0, q.c0) == q) || s.sel.count > 1 {
                g.saveGState()
                // Активная ячейка остаётся светлой
                let p = NSBezierPath(rect: r.intersection(bounds.insetBy(dx: -20, dy: -20)))
                if q.has(s.active.r, s.active.c) { p.append(NSBezierPath(rect: rect(s.d.merge(s.active.r, s.active.c) ?? Area(s.active)))); p.windingRule = .evenOdd }
                GridView.green.withAlphaComponent(0.12).setFill(); p.fill()
                g.restoreGState()
            }
            if editor == nil { outline(r, GridView.green.withAlphaComponent(on ? 1 : 0.5), 2) }
        }
        if editor == nil, s.sel.count == 1, let q = s.sel.last {
            let k = knob(q)
            NSColor.white.setFill(); k.insetBy(dx: -1, dy: -1).fill(); GridView.green.setFill(); k.fill()
        }
        if let c = Clip.now, c.sheet === s, c.area.meets(a) { let p = NSBezierPath(rect: rect(c.area).insetBy(dx: 1, dy: 1)); p.lineWidth = 1.5; p.setLineDash([5, 3], count: 2, phase: 0); GridView.green.setStroke(); p.stroke() }
        if let q = ghost { outline(rect(q), NSColor(white: 0.4, alpha: 1), 1.5) }
        if let q = dropping { outline(rect(q), Tint.orangeNS, 2) }
        if let k = editor { for (i, x) in k.refs.enumerated() where x.sheet === s && x.area.meets(a) { let c = CellEditor.colors[i % CellEditor.colors.count], r = rect(x.area); c.withAlphaComponent(0.09).setFill(); r.intersection(bounds.insetBy(dx: -20, dy: -20)).fill(); outline(r, c, 1.5) } }
    }
    private func outline(_ r: NSRect, _ c: NSColor, _ w: CGFloat) {
        // Огромная рамка обрезается: иначе система рисует её неточно
        let b = r.intersection(bounds.insetBy(dx: -50, dy: -50))
        guard !b.isNull else { return }
        let p = NSBezierPath(rect: b.insetBy(dx: 0, dy: 0).offsetBy(dx: -0.5, dy: -0.5))
        p.lineWidth = w; c.setStroke(); p.stroke()
    }
    private func knob(_ q: Area) -> NSRect {
        let r = rect(q)
        if q.wholeCols { return NSRect(x: r.maxX - 4, y: topBar + 1, width: 6, height: 6) }
        if q.wholeRows { return NSRect(x: sideBar + 1, y: r.maxY - 4, width: 6, height: 6) }
        return NSRect(x: r.maxX - 4, y: r.maxY - 4, width: 6, height: 6)
    }
    /// Скрытые строки или столбцы у границы: i — видимый перед ними или один из них
    private func gap(_ x: Axis, _ i: Int, _ most: Int) -> (a: Int, b: Int)? {
        var a = x.size(i) > 0 ? i + 1 : i
        guard a < most, x.size(a) == 0 else { return nil }
        var b = a
        while a > 0, x.size(a - 1) == 0 { a -= 1 }
        while b + 1 < most, x.size(b + 1) == 0 { b += 1 }
        return (a, b)
    }
    /// Место, где что-то скрыто: двойная черта и стрелки в обе стороны
    private func seam(_ at: CGFloat, col: Bool, _ back: NSColor) {
        let c = Tint.blueNS, k: CGFloat = 4.5 * max(0.8, min(z, 1.4)), long = col ? topBar : sideBar, mid = long - k - 4
        back.setFill(); (col ? NSRect(x: at - 2.5, y: 0, width: 5, height: long) : NSRect(x: 0, y: at - 2.5, width: long, height: 5)).fill()
        c.setFill()
        for d in [CGFloat(-2.5), 1] { (col ? NSRect(x: at + d, y: 0, width: 1.5, height: long) : NSRect(x: 0, y: at + d, width: long, height: 1.5)).fill() }
        for s in [CGFloat(-1), 1] {
            let p = NSBezierPath(), base = at + s * 4, tip = base + s * k
            if col { p.move(to: NSPoint(x: base, y: mid - k)); p.line(to: NSPoint(x: base, y: mid + k)); p.line(to: NSPoint(x: tip, y: mid)) } else { p.move(to: NSPoint(x: mid - k, y: base)); p.line(to: NSPoint(x: mid + k, y: base)); p.line(to: NSPoint(x: mid, y: tip)) }
            p.close(); p.fill()
        }
    }
    /// Двойной щелчок по такой границе возвращает скрытое
    private func reveal(hidden q: (a: Int, b: Int), cols: Bool) {
        e.select([cols ? Area(0, q.a, maxRow - 1, q.b) : Area(q.a, 0, q.b, maxCol - 1)], cols ? Pos(0, q.a) : Pos(q.a, 0), show: false)
        e.hide(false, cols: cols)
    }
    private func hidden(_ q: (a: Int, b: Int), cols: Bool) -> String {
        let n = q.b - q.a + 1, name = cols ? A1.col(q.a) + (n > 1 ? "–" + A1.col(q.b) : "") : String(q.a + 1) + (n > 1 ? "–" + String(q.b + 1) : "")
        return Tf(cols ? "Скрыты столбцы: %@. Двойной щелчок покажет их" : "Скрыты строки: %@. Двойной щелчок покажет их", name)
    }
    private func heads(_ g: CGContext, _ r: NSRect, _ fx: CGFloat, _ fy: CGFloat, _ c0: Int, _ c1: Int, _ r0: Int, _ r1: Int) {
        let dark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        let back = NSColor(white: dark ? 0.19 : 0.955, alpha: 1), ink = NSColor(white: dark ? 0.78 : 0.30, alpha: 1), rim = NSColor(white: dark ? 0.32 : 0.80, alpha: 1), lit = GridView.green.withAlphaComponent(dark ? 0.45 : 0.18), full = GridView.green
        back.setFill()
        NSRect(x: 0, y: 0, width: bounds.width, height: topBar).fill(); NSRect(x: 0, y: 0, width: sideBar, height: bounds.height).fill()
        NSRect(x: bounds.width - GridView.bar, y: bounds.height - GridView.bar, width: GridView.bar, height: GridView.bar).fill()
        let font = NSFont.systemFont(ofSize: 11 * max(0.75, min(z, 1.6))), sel = s.sel, f = s.d.freeze
        func label(_ t: String, _ q: NSRect, _ on: Bool, _ whole: Bool, _ filtered: Bool) {
            if whole { full.setFill(); q.fill() } else if on { lit.setFill(); q.fill() }
            let a: [NSAttributedString.Key: Any] = [.font: on ? NSFont.systemFont(ofSize: font.pointSize, weight: .semibold) : font, .foregroundColor: whole ? NSColor.white : (filtered ? Tint.blueNS : (on ? (dark ? NSColor.white : GridView.green) : ink))]
            let w = (t as NSString).size(withAttributes: a)
            (t as NSString).draw(at: NSPoint(x: q.midX - w.width / 2, y: q.midY - w.height / 2), withAttributes: a)
        }
        func lane(_ clip: NSRect, _ f: () -> Void) { guard clip.width > 0, clip.height > 0 else { return }; g.saveGState(); g.clip(to: clip); f(); g.restoreGState() }
        func colHeads(_ a: Int, _ b: Int) {
            guard a <= b else { return }
            for c in a...b where cols.size(c) > 0 {
                let q = NSRect(x: x(c), y: edgeT, width: cols.size(c) * z, height: topBar - edgeT)
                label(A1.col(c), q, sel.contains { $0.c0 <= c && $0.c1 >= c }, sel.contains { $0.wholeCols && $0.c0 <= c && $0.c1 >= c }, false)
                rim.setFill(); NSRect(x: q.maxX - 1, y: edgeT, width: 1, height: topBar - edgeT).fill()
            }
            for c in a...b where cols.size(c) > 0 {
                if gap(cols, c, maxCol) != nil { seam(x(c) + cols.size(c) * z, col: true, back) }
                if c > 0, cols.pos(c) == 0 { seam(x(c) + 3, col: true, back) }
            }
        }
        func rowHeads(_ a: Int, _ b: Int) {
            guard a <= b else { return }
            let hot = e.arrows(s).filter { !$0.rules.isEmpty }.map { $0.area }
            for i in a...b where rows.size(i) > 0 {
                let q = NSRect(x: edgeL, y: y(i), width: sideBar - edgeL, height: rows.size(i) * z)
                label(String(i + 1), q, sel.contains { $0.r0 <= i && $0.r1 >= i }, sel.contains { $0.wholeRows && $0.r0 <= i && $0.r1 >= i }, hot.contains { i > $0.r0 && i <= $0.r1 })
                rim.setFill(); NSRect(x: edgeL, y: q.maxY - 1, width: sideBar - edgeL, height: 1).fill()
            }
            for i in a...b where rows.size(i) > 0 {
                if gap(rows, i, s.d.rows.count) != nil { seam(y(i) + rows.size(i) * z, col: false, back) }
                if i > 0, rows.pos(i) == 0 { seam(y(i) + 3, col: false, back) }
            }
        }
        lane(NSRect(x: fx, y: 0, width: r.maxX - fx, height: topBar)) { colHeads(max(f.c, c0), max(f.c, c1)) }
        lane(NSRect(x: r.minX, y: 0, width: fx - r.minX, height: topBar)) { colHeads(0, f.c - 1) }
        lane(NSRect(x: 0, y: fy, width: sideBar, height: r.maxY - fy)) { rowHeads(max(f.r, r0), max(f.r, r1)) }
        lane(NSRect(x: 0, y: r.minY, width: sideBar, height: fy - r.minY)) { rowHeads(0, f.r - 1) }
        back.setFill(); NSRect(x: 0, y: 0, width: sideBar, height: topBar).fill()
        let t = NSBezierPath()
        t.move(to: NSPoint(x: sideBar - 4, y: topBar - 14)); t.line(to: NSPoint(x: sideBar - 4, y: topBar - 4)); t.line(to: NSPoint(x: sideBar - 14, y: topBar - 4)); t.close()
        rim.setFill(); t.fill()
        rim.setFill(); NSRect(x: 0, y: topBar - 1, width: bounds.width, height: 1).fill(); NSRect(x: sideBar - 1, y: 0, width: 1, height: bounds.height).fill()
        guard edgeL > 0 || edgeT > 0 else { return }
        // Скобки развёрнутых групп
        let bar = dark ? NSColor(white: 0.62, alpha: 1) : NSColor(white: 0.45, alpha: 1)
        func brackets(_ l: [Bunch], _ clip: NSRect, _ from: Int, _ to: Int) {
            lane(clip) {
                bar.setFill()
                for q in l where !q.shut && q.b >= from && q.a <= to {
                    let m = CGFloat(q.level - 1) * 14 + 7, a = max(q.a, from), b = min(q.b, to)
                    if q.rows {
                        let t = y(a) + (q.a >= from ? 3 : 0), e = y(b) + rows.size(b) * z - (q.head > q.b ? 0 : 3)
                        NSRect(x: m - 0.75, y: t, width: 1.5, height: max(0, e - t)).fill()
                        if q.a >= from { NSRect(x: m - 0.75, y: t, width: 5, height: 1.5).fill() }
                        if q.head < q.a, q.b <= to { NSRect(x: m - 0.75, y: e - 1.5, width: 5, height: 1.5).fill() }
                    } else {
                        let t = x(a) + (q.a >= from ? 3 : 0), e = x(b) + cols.size(b) * z - (q.head > q.b ? 0 : 3)
                        NSRect(x: t, y: m - 0.75, width: max(0, e - t), height: 1.5).fill()
                        if q.a >= from { NSRect(x: t, y: m - 0.75, width: 1.5, height: 5).fill() }
                        if q.head < q.a, q.b <= to { NSRect(x: e - 1.5, y: m - 0.75, width: 1.5, height: 5).fill() }
                    }
                }
            }
        }
        brackets(rowFolds, NSRect(x: 0, y: fy, width: edgeL, height: r.maxY - fy), max(f.r, r0), max(f.r, r1))
        brackets(rowFolds, NSRect(x: 0, y: r.minY, width: edgeL, height: fy - r.minY), 0, f.r - 1)
        brackets(colFolds, NSRect(x: fx, y: 0, width: r.maxX - fx, height: edgeT), max(f.c, c0), max(f.c, c1))
        brackets(colFolds, NSRect(x: r.minX, y: 0, width: fx - r.minX, height: edgeT), 0, f.c - 1)
        for b in foldButtons() {
            let p = NSBezierPath(roundedRect: b.r.insetBy(dx: 0.5, dy: 0.5), xRadius: 3, yRadius: 3)
            (dark ? NSColor(white: 0.28, alpha: 1) : NSColor.white).setFill(); p.fill(); bar.setStroke(); p.lineWidth = 1; p.stroke()
            let a: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 9, weight: .bold), .foregroundColor: dark ? NSColor.white : NSColor(white: 0.25, alpha: 1)]
            if b.sign == "+" || b.sign == "−" {
                (dark ? NSColor.white : NSColor(white: 0.25, alpha: 1)).setFill()
                NSRect(x: b.r.midX - 3, y: b.r.midY - 0.75, width: 6, height: 1.5).fill()
                if b.sign == "+" { NSRect(x: b.r.midX - 0.75, y: b.r.midY - 3, width: 1.5, height: 6).fill() }
            } else { let w = (b.sign as NSString).size(withAttributes: a); (b.sign as NSString).draw(at: NSPoint(x: b.r.midX - w.width / 2, y: b.r.midY - w.height / 2), withAttributes: a) }
        }
    }
    /// Кнопки групп: «плюсики» и номера уровней в углу
    private func foldButtons() -> [(r: NSRect, sign: String, act: () -> Void)] {
        var out: [(r: NSRect, sign: String, act: () -> Void)] = []
        func box(_ x: CGFloat, _ y: CGFloat) -> NSRect { NSRect(x: (x - 6).rounded(), y: (y - 6).rounded(), width: 12, height: 12) }
        let f = s.d.freeze, r = room, fx = r.minX + ice.x * z, fy = r.minY + ice.y * z
        for q in rowFolds + colFolds {
            let i = q.head, side = q.rows ? rows : cols, m = CGFloat(q.level - 1) * 14 + 7
            guard i >= 0, side.size(i) > 0 else { continue }
            let half = min(side.size(i) * z, 22) / 2, p = (q.rows ? y(i) : x(i)) + half
            if q.rows ? (p < r.minY || p > r.maxY || (i >= f.r && p < fy)) : (p < r.minX || p > r.maxX || (i >= f.c && p < fx)) { continue }
            out.append((r: q.rows ? box(m, p) : box(p, m), sign: q.shut ? "+" : "−", act: { [weak self] in self?.e.toggle(q) }))
        }
        for (l, k) in [(rowFolds, true), (colFolds, false)] {
            guard let deep = l.map({ $0.level }).max() else { continue }
            for n in 1...(deep + 1) {
                let m = CGFloat(n - 1) * 14 + 7
                out.append((r: k ? box(m, (edgeT + topBar) / 2) : box((edgeL + sideBar) / 2, m), sign: String(n), act: { [weak self] in self?.e.showLevel(n, rows: k) }))
            }
        }
        return out
    }

    // MARK: Мышь

    private enum Spot { case cell, col(Int), row(Int), all, colEdge(Int), rowEdge(Int), knob, rim, arrow(Filter, Int) }
    private func spot(_ p: NSPoint) -> Spot {
        if p.x < edgeL || p.y < edgeT { return .all }
        if p.x < sideBar, p.y < topBar { return .all }
        if p.y < topBar {
            let c = col(p.x)
            if abs(p.x - (x(c) + cols.size(c) * z)) < 4 { var k = c; while k + 1 < maxCol, cols.size(k + 1) == 0, p.x > x(c) + cols.size(c) * z { k += 1 }; return .colEdge(k) }
            if c > 0, p.x - x(c) < 4 { var k = c - 1; if cols.size(k) > 0 { return .colEdge(k) }; while k > 0, cols.size(k) == 0 { k -= 1 }; return .colEdge(p.x - x(c) >= 0 ? c - 1 : k) }
            return .col(c)
        }
        if p.x < sideBar {
            let r = row(p.y)
            if abs(p.y - (y(r) + rows.size(r) * z)) < 3.5 { return .rowEdge(r) }
            if r > 0, p.y - y(r) < 3.5 { return .rowEdge(r - 1) }
            return .row(r)
        }
        if editor == nil, s.sel.count == 1, let q = s.sel.last {
            if knob(q).insetBy(dx: -4, dy: -4).contains(p) { return .knob }
            let c = cell(p)
            for f in e.arrows(s) where f.area.r0 == c.r && c.c >= f.area.c0 && c.c <= f.area.c1 { if SheetPainter.arrow(rect(Area(c)), z).insetBy(dx: -1, dy: -1).contains(p) { return .arrow(f, c.c - f.area.c0) } }
            let r = rect(q)
            if r.insetBy(dx: -3, dy: -3).contains(p), !r.insetBy(dx: 3, dy: 3).contains(p), !q.wholeCols, !q.wholeRows { return .rim }
        }
        return .cell
    }
    private static let cross: NSCursor = {
        let i = NSImage(size: NSSize(width: 20, height: 20), flipped: false) { _ in
            for (w, c) in [(CGFloat(6), NSColor.black), (4, .white)] { let p = NSBezierPath(); p.move(to: NSPoint(x: 10, y: 2 + (6 - w) / 4)); p.line(to: NSPoint(x: 10, y: 18 - (6 - w) / 4)); p.move(to: NSPoint(x: 2 + (6 - w) / 4, y: 10)); p.line(to: NSPoint(x: 18 - (6 - w) / 4, y: 10)); p.lineWidth = w; c.setStroke(); p.stroke() }
            return true
        }
        return NSCursor(image: i, hotSpot: NSPoint(x: 10, y: 10))
    }()
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach { removeTrackingArea($0) }
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self, userInfo: nil))
    }
    override func mouseMoved(with ev: NSEvent) {
        let p = convert(ev.locationInWindow, from: nil)
        guard room.union(NSRect(x: 0, y: 0, width: room.maxX, height: room.maxY)).contains(p) else { NSCursor.arrow.set(); return }
        if let k = editor, k.frame.contains(p) { NSCursor.iBeam.set(); return }
        if let q = crowd, q.contains(p), room.contains(p) { hint(nil); NSCursor.openHand.set(); return }
        if let h = artAt(p) {
            hint(nil)
            if h.art.kind == .slicer, h.grip == 8, let q = sliceHit(h.art, p), q != .head { NSCursor.pointingHand.set(); if q == .many { hint(T("Выбирать сразу несколько")) } else if q == .clear { hint(T("Снять выбор")) }; return }
            switch h.grip { case 3, 4: NSCursor.resizeLeftRight.set(); case 1, 6: NSCursor.resizeUpDown.set(); case 8: (e.artID == h.art.id ? NSCursor.openHand : NSCursor.arrow).set(); default: NSCursor.crosshair.set() }
            return
        }
        switch spot(p) {
        case .colEdge(let c): hint(gap(cols, c, maxCol).map { hidden($0, cols: true) }); NSCursor.resizeLeftRight.set()
        case .rowEdge(let r): hint(gap(rows, r, s.d.rows.count).map { hidden($0, cols: false) }); NSCursor.resizeUpDown.set()
        case .knob: NSCursor.crosshair.set()
        case .rim: NSCursor.openHand.set()
        case .arrow: NSCursor.pointingHand.set()
        case .col, .row, .all: hint(nil); NSCursor.arrow.set()
        case .cell:
            let c = cell(p)
            if let q = linkAt(p) { NSCursor.pointingHand.set(); hint(e.address(q)); return }
            if ev.modifierFlags.contains(.command), link(c) { NSCursor.pointingHand.set(); hint(e.address(c)); return }
            if let m = s.d.remark(c.r, c.c) { hint(([m] + m.replies).map { $0.author + ": " + $0.text }.joined(separator: "\n\n")) } else { hint(nil) }
            if checkBox(c)?.contains(p) == true { NSCursor.pointingHand.set(); return }
            (e.painter != nil ? NSCursor.dragCopy : GridView.cross).set()
        }
    }
    override func mouseExited(with ev: NSEvent) { NSCursor.arrow.set() }
private func link(_ p: Pos) -> Bool { e.address(p) != nil }
    /// Ссылка под указателем. Считается только сам текст: пустое место ячейки остаётся для выделения
    private func linkAt(_ p: NSPoint) -> Pos? {
        guard e.painter == nil, editor == nil else { return nil }
        var c = cell(p), m = s.d.merge(c.r, c.c)
        if let a = m { c = a.start }
        if s.d.cell(c.r, c.c)?.v.isEmpty ?? true {
            // Длинный адрес заходит на пустых соседей справа
            var k = c.c - 1
            while k >= 0, c.c - k < 30, s.d.cell(c.r, k)?.v.isEmpty ?? true { k -= 1 }
            guard k >= 0, c.c - k < 30, s.d.cell(c.r, k)?.v.string != nil else { return nil }
            c.c = k; m = s.d.merge(c.r, k)
            if m != nil { return nil }
        }
        guard let v = s.d.cell(c.r, c.c)?.v, link(c) else { return nil }
        let l = e.book.styles.look(s.d.style(c.r, c.c)), box = rect(m ?? Area(c))
        if l.wrap || l.turn != 0 { return box.contains(p) ? c : nil }
        let w = Ink.width(e.shown(s, c.r, c.c), l, z) + 8 * z, hh = min(box.height, Ink.line(l) * z)
        var side = l.h
        if side == "general" { switch v { case .num: side = "right"; case .bool, .err: side = "center"; default: side = "left" } }
        let left = side == "right" ? box.maxX - w : (side == "center" || side == "centerContinuous" ? box.midX - w / 2 : box.minX + CGFloat(l.indent) * 9 * z)
        let top = l.v == "top" ? box.minY : (l.v == "center" ? box.midY - hh / 2 : box.maxY - hh)
        return NSRect(x: left, y: top, width: w, height: hh).contains(p) ? c : nil
    }
    private func hint(_ t: String?) { if toolTip != t { toolTip = t } }

    override func mouseDown(with ev: NSEvent) {
        let p = convert(ev.locationInWindow, from: nil), keys = ev.modifierFlags
        guard p.x < room.maxX, p.y < room.maxY else { return }
        popover?.close()
        if p.x < edgeL || p.y < edgeT {
            if editor != nil, !finish() { return }
            window?.makeFirstResponder(self)
            foldButtons().first { $0.r.insetBy(dx: -2, dy: -2).contains(p) }?.act()
            return
        }
        if !e.many.isEmpty, editor == nil {
            if let q = crowd, q.contains(p), room.contains(p) { window?.makeFirstResponder(self); lug(ev); return }
            e.many = []; needsDisplay = true
        }
        if let h = artAt(p) {
            window?.makeFirstResponder(self)
            if h.art.kind == .slicer, h.grip == 8, sliceDown(h.art, p, ev) { return }
            if h.art.kind == .chart, h.grip == 8, e.artID == h.art.id, chartDown(h.art, p, ev) { return }
            e.pickArt(h.art.id)
            if ev.clickCount == 2, h.art.kind == .shape { writeShape(h.art.id); return }
            if ev.clickCount == 2, h.art.kind == .picture { e.adjustPicture(); return }
            if h.art.movable { pull(h.art, h.grip, ev) }
            return
        }
        if editor == nil, let q = listButton, q.contains(p), room.contains(p) { window?.makeFirstResponder(self); openList(); return }
        let k = spot(p)
        // Пока набирают формулу, щелчок вставляет адрес, а не уводит из ячейки
        if let x = editor, x.wantsRef {
            switch k { case .cell, .knob, .rim, .arrow: pickRef(x, cell(p), ev); return; case .col(let c): x.point(Area(0, c, maxRow - 1, c), s); return; case .row(let r): x.point(Area(r, 0, r, maxCol - 1), s); return; default: break }
        }
        if editor != nil, !finish() { return }
        window?.makeFirstResponder(self)
        switch k {
        case .all: e.select([Area(0, 0, maxRow - 1, maxCol - 1)], s.active, show: false)
        case .colEdge(let c): if ev.clickCount == 2, let q = gap(cols, c, maxCol) { reveal(hidden: q, cols: true) } else if ev.clickCount == 2 { if !(s.sel.contains { $0.wholeCols && $0.c0 <= c && $0.c1 >= c }) { e.select([Area(0, c, maxRow - 1, c)], Pos(0, c), show: false) }; e.autofit(cols: true) } else { widen(c, ev) }
        case .rowEdge(let r): if ev.clickCount == 2, let q = gap(rows, r, s.d.rows.count) { reveal(hidden: q, cols: false) } else if ev.clickCount == 2 { if !(s.sel.contains { $0.wholeRows && $0.r0 <= r && $0.r1 >= r }) { e.select([Area(r, 0, r, maxCol - 1)], Pos(r, 0), show: false) }; e.autofit(cols: false) } else { heighten(r, ev) }
        case .col(let c): sweep(ev, Pos(rows.at(from.y + ice.y), c), cols: true)
        case .row(let r): sweep(ev, Pos(r, cols.at(from.x + ice.x)), rows: true)
        case .arrow(let f, let i): openFilter(f, i)
        case .knob: if ev.clickCount == 2 { pour() } else { fill(ev) }
        case .rim: if ev.clickCount == 2 { edge(p) } else { carry(ev, keys.contains(.option)) }
        case .cell:
            let c = cell(p)
            if keys.contains(.command), ev.clickCount == 1, link(c), e.follow(c) { return }
            if keys.intersection([.command, .shift]).isEmpty, let q = checkBox(c), q.insetBy(dx: -3, dy: -3).contains(p) { if !(s.sel.contains { $0.has(c.r, c.c) }) { e.go(c) }; e.flipChecks(c); return }
            if ev.clickCount == 2 { if e.pivotAt(s, c) != nil { e.drill(c) } else { begin() }; return }
            // Щелчок по тексту ссылки открывает её; протянуть или задержать кнопку — просто выделение
            let q = keys.intersection([.command, .shift, .option, .control]).isEmpty ? linkAt(p) : nil, t0 = ev.timestamp
            let moved = sweep(ev, c)
            if let k = q, !moved, ProcessInfo.processInfo.systemUptime - t0 < 0.6 { e.follow(k) }
        }
    }
    override func rightMouseDown(with ev: NSEvent) {
        let p = convert(ev.locationInWindow, from: nil)
        if editor != nil, !finish() { return }
        window?.makeFirstResponder(self)
        if p.x < edgeL || p.y < edgeT { return }
        if let q = crowd, q.contains(p), room.contains(p) {
            let m = NSMenu()
            m.addItem(ActionItem(T("Удалить"), key: "\u{8}", []) { [weak self] in self?.e.deleteInk() })
            NSMenu.popUpContextMenu(m, with: ev, for: self)
            return
        }
        if !e.many.isEmpty { e.many = []; needsDisplay = true }
        if let h = artAt(p) {
            let same = e.artID == h.art.id
            e.pickArt(h.art.id)
            if h.art.kind == .chart, let k = arts[h.art.id]?.art.spots {
                let r = rect(of: h.art), q = k.hit(CGPoint(x: (p.x - r.minX) / z, y: (p.y - r.minY) / z))
                if !(same && e.chartPart != nil && e.chartPart == q?.group) { e.chartPart = q == .plot ? nil : q }
                needsDisplay = true
            }
            NSMenu.popUpContextMenu(artMenu(h.art), with: ev, for: self); return
        }
        switch spot(p) {
        case .col(let c), .colEdge(let c): if !(s.sel.contains { $0.wholeCols && $0.c0 <= c && $0.c1 >= c }) { e.select([Area(0, c, maxRow - 1, c)], Pos(0, c), show: false) }
        case .row(let r), .rowEdge(let r): if !(s.sel.contains { $0.wholeRows && $0.r0 <= r && $0.r1 >= r }) { e.select([Area(r, 0, r, maxCol - 1)], Pos(r, 0), show: false) }
        case .all: e.select([Area(0, 0, maxRow - 1, maxCol - 1)], s.active, show: false)
        default: let c = cell(p); if !(s.sel.contains { $0.has(c.r, c.c) }) { e.go(c) }
        }
        NSMenu.popUpContextMenu(menuFor(), with: ev, for: self)
    }
    private func menuFor() -> NSMenu {
        let m = NSMenu(), a = e.area
        func add(_ t: String, _ f: @escaping () -> Void) { let k = Keys.of(T(t)); m.addItem(ActionItem(T(t), key: k?.key ?? "", k?.mask ?? .command) { f() }) }
        add("Вырезать") { [weak self] in self?.e.take(cut: true) }; add("Копировать") { [weak self] in self?.e.take() }; add("Вставить") { [weak self] in self?.e.paste() }
        add("Вставить только значения") { [weak self] in self?.e.paste(.values) }
        m.addItem(.separator())
        add("Формат ячеек…") { [weak self] in self?.e.formatCells() }
        m.addItem(.separator())
        if !a.wholeCols { add("Вставить строки") { [weak self] in self?.e.insertRows() }; add("Удалить строки") { [weak self] in self?.e.deleteRows() } }
        if !a.wholeRows { add("Вставить столбцы") { [weak self] in self?.e.insertCols() }; add("Удалить столбцы") { [weak self] in self?.e.deleteCols() } }
        add("Очистить") { [weak self] in self?.e.clear() }
        m.addItem(.separator())
        if a.wholeCols { add("Подобрать ширину") { [weak self] in self?.e.autofit(cols: true) }; add("Скрыть столбцы") { [weak self] in self?.e.hide(true, cols: true) }; add("Показать столбцы") { [weak self] in self?.e.hide(false, cols: true) } }
        else if a.wholeRows { add("Подобрать высоту") { [weak self] in self?.e.autofit(cols: false) }; add("Скрыть строки") { [weak self] in self?.e.hide(true, cols: false) }; add("Показать строки") { [weak self] in self?.e.hide(false, cols: false) } }
        else { add("Сортировка по возрастанию") { [weak self] in self?.e.sort(up: true) }; add("Сортировка по убыванию") { [weak self] in self?.e.sort(up: false) }; 
            if let f = e.filterHere { add("Убрать фильтр") { [weak self] in if let g = self { g.e.removeFilter(g.s, f.table) } } }
            m.addItem(.separator())
            let c = e.active
            if e.address(c) != nil { add("Открыть ссылку") { [weak self] in self?.e.follow(c) }; add("Копировать адрес ссылки") { [weak self] in self?.e.copyLink(c) } }
            add("Ссылка…") { [weak self] in self?.e.editLink() }
            add(s.d.remark(c.r, c.c) == nil ? "Примечание…" : "Открыть примечание") { [weak self] in self?.e.startRemark() }
            add("Проверка данных…") { [weak self] in self?.e.editRule() }
            if e.sparkHere != nil { add("Убрать график из ячейки") { [weak self] in self?.e.dropSparks() } } }
        if a.wholeCols || a.wholeRows { m.addItem(.separator()); add("Сгруппировать") { [weak self] in self?.e.group(1) }; add("Разгруппировать") { [weak self] in self?.e.group(-1) } }
        return m
    }
    /// Пока держат кнопку: шаг на каждое движение, у края лист едет сам
    private func hold(_ ev: NSEvent, _ f: (NSPoint, NSEvent) -> Void) -> Bool {
        guard let w = window else { return false }
        var last = ev, moved = false
        NSEvent.startPeriodicEvents(afterDelay: 0.15, withPeriod: 0.04)
        defer { NSEvent.stopPeriodicEvents() }
        while let x = w.nextEvent(matching: [.leftMouseDragged, .leftMouseUp, .periodic, .keyDown]) {
            if x.type == .leftMouseUp { break }
            if x.type == .keyDown { if x.keyCode == 53 { return false }; continue }
            if x.type == .leftMouseDragged { last = x }
            let p = convert(last.locationInWindow, from: nil), r = room
            if x.type == .periodic {
                guard moved else { continue }
                var d = CGPoint.zero
                if p.x > r.maxX { d.x = min(60, p.x - r.maxX) } else if p.x < r.minX + ice.x * z, from.x > 0 { d.x = max(-60, p.x - r.minX - ice.x * z) }
                if p.y > r.maxY { d.y = min(60, p.y - r.maxY) } else if p.y < r.minY + ice.y * z, from.y > 0 { d.y = max(-60, p.y - r.minY - ice.y * z) }
                if d == .zero { continue }
                scroll(to: CGPoint(x: from.x + d.x / z, y: from.y + d.y / z))
            } else if hypot(last.locationInWindow.x - ev.locationInWindow.x, last.locationInWindow.y - ev.locationInWindow.y) < 3, !moved { continue }
            moved = true
            f(NSPoint(x: min(max(p.x, r.minX - 5), r.maxX - 1), y: min(max(p.y, r.minY - 5), r.maxY - 1)), last)
            displayIfNeeded()
        }
        return moved
    }
    @discardableResult private func sweep(_ ev: NSEvent, _ c: Pos, cols: Bool = false, rows: Bool = false) -> Bool {
        let keys = ev.modifierFlags, add = keys.contains(.command), start = keys.contains(.shift) ? s.active : c, before = add ? s.sel : []
        func area(_ q: Pos) -> Area { cols ? Area(0, start.c, maxRow - 1, q.c) : (rows ? Area(start.r, 0, q.r, maxCol - 1) : s.d.grown(Area(start, q))) }
        func set(_ q: Pos) { e.select(before + [area(q)], cols ? Pos(s.d.freeze.r > 0 && !keys.contains(.shift) ? 0 : start.r, start.c) : start, show: false) }
        set(c)
        let went = hold(ev) { p, _ in set(cell(p)) }
        if e.painter != nil { e.paint() } else if !cols, !rows { reveal(area(c) == s.sel.last ? c : s.active) }
        return went
    }
    private func pickRef(_ x: CellEditor, _ c: Pos, _ ev: NSEvent) {
        let start = ev.modifierFlags.contains(.shift) ? x.anchor ?? c : c
        x.anchor = start
        x.point(s.d.grown(Area(start, c)), s)
        _ = hold(ev) { p, _ in x.point(s.d.grown(Area(start, cell(p))), s) }
        x.focus()
    }
    private func widen(_ c: Int, _ ev: NSEvent) {
        let p0 = convert(ev.locationInWindow, from: nil).x, w0 = cols.size(c) * z, left = x(c)
        line = (true, left + w0); needsDisplay = true
        var w = w0
        let done = hold(ev) { p, _ in w = max(0, w0 + p.x - p0); line = (true, left + w); needsDisplay = true }
        line = nil; needsDisplay = true
        guard done else { return }
        let l = s.sel.contains { $0.wholeCols && $0.c0 <= c && $0.c1 >= c } ? s.sel.filter { $0.wholeCols } : [Area(0, c, 0, c)]
        if w / z < 3 { if l.count == 1, l[0].wide == 1 { e.select([Area(0, c, maxRow - 1, c)], Pos(0, c), show: false) }; e.hide(true, cols: true); return }
        let chars = Double(((w / z - 5) / digit * 100).rounded() / 100) + Double(5 / digit)
        for a in l { e.widths(a.c0, a.c1, (chars * 256).rounded(.down) / 256) }
    }
    private func heighten(_ r: Int, _ ev: NSEvent) {
        let p0 = convert(ev.locationInWindow, from: nil).y, h0 = rows.size(r) * z, top = y(r)
        line = (false, top + h0); needsDisplay = true
        var h = h0
        let done = hold(ev) { p, _ in h = max(0, h0 + p.y - p0); line = (false, top + h); needsDisplay = true }
        line = nil; needsDisplay = true
        guard done else { return }
        let l = s.sel.contains { $0.wholeRows && $0.r0 <= r && $0.r1 >= r } ? s.sel.filter { $0.wholeRows } : [Area(r, 0, r, 0)]
        if h / z < 3 { if l.count == 1, l[0].high == 1 { e.select([Area(r, 0, r, maxCol - 1)], Pos(r, 0), show: false) }; e.hide(true, cols: false); return }
        for a in l { e.heights(a.r0, a.r1, min(409, Double((h / z).rounded()) * 0.75)) }
    }
    /// Протягивание за уголок
    private func fill(_ ev: NSEvent) {
        guard let a = s.sel.last else { return }
        var to = a
        let done = hold(ev) { p, _ in
            let c = cell(p), dr = c.r > a.r1 ? c.r - a.r1 : (c.r < a.r0 ? c.r - a.r0 : 0), dc = c.c > a.c1 ? c.c - a.c1 : (c.c < a.c0 ? c.c - a.c0 : 0)
            let tall = abs(dr) * Int(rows.size(max(0, a.r0))), broad = abs(dc) * Int(cols.size(max(0, a.c0)))
            if dr == 0, dc == 0 { to = a } else if tall >= broad { to = Area(min(a.r0, c.r), a.c0, max(a.r1, c.r), a.c1) } else { to = Area(a.r0, min(a.c0, c.c), a.r1, max(a.c1, c.c)) }
            ghost = to == a ? nil : to
            needsDisplay = true
        }
        ghost = nil; needsDisplay = true
        if done, to != a { e.stretch(a, to, copy: NSEvent.modifierFlags.contains(.option)) }
    }
    /// Двойной щелчок по уголку: заполнить до конца соседнего столбца
    private func pour() {
        guard let a = s.sel.last else { return }
        let d = s.d
        func full(_ r: Int, _ c: Int) -> Bool { c >= 0 && !(d.cell(r, c)?.blank ?? true) }
        var r = a.r1
        let side = full(a.r1 + 1, a.c0 - 1) ? a.c0 - 1 : a.c1 + 1
        while full(r + 1, side) { r += 1 }
        if r > a.r1 { e.stretch(a, Area(a.r0, a.c0, r, a.c1)) } else { NSSound.beep() }
    }
    /// Двойной щелчок по краю рамки — прыжок к концу данных, как в Excel
    private func edge(_ p: NSPoint) {
        guard let q = s.sel.last else { return }
        let r = rect(q)
        if abs(p.y - r.maxY) < 4 { e.go(jump(s.active, 1, 0)) } else if abs(p.y - r.minY) < 4 { e.go(jump(s.active, -1, 0)) } else if abs(p.x - r.maxX) < 4 { e.go(jump(s.active, 0, 1)) } else { e.go(jump(s.active, 0, -1)) }
    }
    /// Перенос выделенного за рамку. ⌥ — копия
    private func carry(_ ev: NSEvent, _ copy: Bool) {
        guard let a = s.sel.last else { return }
        let c0 = cell(convert(ev.locationInWindow, from: nil)), g = Pos(min(max(c0.r, a.r0), a.r1), min(max(c0.c, a.c0), a.c1))
        var to = a
        NSCursor.closedHand.set()
        let done = hold(ev) { p, _ in
            let c = cell(p), dr = max(-a.r0, min(maxRow - 1 - a.r1, c.r - g.r)), dc = max(-a.c0, min(maxCol - 1 - a.c1, c.c - g.c))
            to = a.moved(dr, dc)
            dropping = to == a ? nil : to
            needsDisplay = true
        }
        dropping = nil; needsDisplay = true
        guard done, to != a else { if !done { e.go(c0) }; return }
        var busy = false
        s.d.each(to) { r, x in if !x.v.isEmpty, copy || !a.has(r, Int(x.c)) { busy = true } }
        if busy {
            let q = NSAlert()
            q.messageText = T("Заменить содержимое ячеек?"); q.informativeText = Tf("В области %@ уже есть данные. Они будут заменены.", to.text)
            q.addButton(withTitle: T("Заменить")); q.addButton(withTitle: T("Отмена"))
            if q.runModal() != .alertFirstButtonReturn { return }
        }
        let keep = NSPasteboard.general.string(forType: .string)
        e.take(cut: !copy)
        e.select([Area(to.start)], to.start, show: false)
        e.paste()
        // Перетаскивание не должно портить буфер
        Clip.held = nil
        NSPasteboard.general.clearContents()
        if let k = keep { NSPasteboard.general.setString(k, forType: .string) }
        needsDisplay = true
    }

    // MARK: Клавиши

    /// ⌘ со стрелкой: до края блока данных
    func jump(_ p: Pos, _ dr: Int, _ dc: Int) -> Pos {
        let d = s.d
        func full(_ r: Int, _ c: Int) -> Bool { !(d.cell(r, c)?.blank ?? true) }
        var r = p.r, c = p.c
        let end = dr != 0 ? (dr > 0 ? maxRow - 1 : 0) : (dc > 0 ? maxCol - 1 : 0), far = dr > 0 ? max(d.rows.count, p.r) : (dc > 0 ? max(d.used.map { $0.c1 + 1 } ?? 0, p.c) : 0)
        func gone() -> Bool { dr != 0 ? (dr > 0 ? r >= far : r <= 0) : (dc > 0 ? c >= far : c <= 0) }
        func stop() -> Pos { dr != 0 ? Pos(end, c) : Pos(r, end) }
        if gone() { return stop() }
        r += dr; c += dc
        if full(p.r, p.c), full(r, c) { while !gone(), full(r + dr, c + dc) { r += dr; c += dc }; return Pos(r, c) }
        while !full(r, c) { if gone() { return stop() }; r += dr; c += dc }
        return Pos(r, c)
    }
    private func step(_ p: Pos, _ dr: Int, _ dc: Int) -> Pos {
        // Скрытые строки и столбцы пропускаются, объединённая ячейка проходится за шаг
        let m = s.d.merge(p.r, p.c)
        var r = dr > 0 ? (m?.r1 ?? p.r) + 1 : (dr < 0 ? (m?.r0 ?? p.r) - 1 : p.r), c = dc > 0 ? (m?.c1 ?? p.c) + 1 : (dc < 0 ? (m?.c0 ?? p.c) - 1 : p.c)
        while dr != 0, r > 0, r < maxRow - 1, rows.size(r) == 0 { r += dr }
        while dc != 0, c > 0, c < maxCol - 1, cols.size(c) == 0 { c += dc }
        if r < 0 || c < 0 || r >= maxRow || c >= maxCol || rows.size(r) == 0 || cols.size(c) == 0 { return p }
        return Pos(r, c)
    }
    private func arrow(_ dr: Int, _ dc: Int, _ keys: NSEvent.ModifierFlags) {
        if keys.contains(.shift), let a = s.sel.last {
            // Двигается угол, противоположный активной ячейке
            let p = s.active, m = s.d.merge(p.r, p.c) ?? Area(p)
            var far = Pos(a.r0 < m.r0 ? a.r0 : a.r1, a.c0 < m.c0 ? a.c0 : a.c1)
            let q = keys.contains(.command) ? jump(Pos(dr != 0 ? far.r : p.r, dc != 0 ? far.c : p.c), dr, dc) : step(far, dr, dc)
            if dr != 0 { far.r = q.r } else { far.c = q.c }
            let x = a.wholeCols && dr == 0 ? Area(0, m.c0, maxRow - 1, far.c).union(Area(0, m.c1, maxRow - 1, m.c1)) : (a.wholeRows && dc == 0 ? Area(m.r0, 0, far.r, maxCol - 1).union(Area(m.r1, 0, m.r1, maxCol - 1)) : s.d.grown(m.union(Area(far))))
            e.select(Array(s.sel.dropLast()) + [x], p, show: false)
            reveal(far)
            return
        }
        e.go(keys.contains(.command) ? jump(s.active, dr, dc) : step(s.active, dr, dc))
    }
    /// Enter и Tab: внутри выделенного ходят по кругу
    func next(_ dr: Int, _ dc: Int) {
        guard let a = s.sel.last, !(a.one || s.d.merge(a.r0, a.c0) == a), !a.wholeCols, !a.wholeRows else { e.go(step(s.active, dr, dc)); return }
        var p = s.active
        for _ in 0..<min(a.count, 100_000) {
            if dr != 0 { p.r += dr; if p.r > a.r1 { p.r = a.r0; p.c = p.c >= a.c1 ? a.c0 : p.c + 1 }; if p.r < a.r0 { p.r = a.r1; p.c = p.c <= a.c0 ? a.c1 : p.c - 1 } }
            else { p.c += dc; if p.c > a.c1 { p.c = a.c0; p.r = p.r >= a.r1 ? a.r0 : p.r + 1 }; if p.c < a.c0 { p.c = a.c1; p.r = p.r <= a.r0 ? a.r1 : p.r - 1 } }
            if rows.size(p.r) > 0, cols.size(p.c) > 0, s.d.merge(p.r, p.c).map({ $0.start == p }) ?? true { break }
        }
        e.select(s.sel, p)
    }
    override func keyDown(with ev: NSEvent) {
        let k = ev.modifierFlags.intersection([.shift, .command, .option, .control]), page = max(1, row(room.maxY - 1) - row(room.minY + ice.y * z + 1))
        if !e.bunch.isEmpty, !k.contains(.command) {
            let n: CGFloat = k.contains(.shift) ? 10 : 1
            switch ev.keyCode {
            case 123: shiftMany(-n, 0); return
            case 124: shiftMany(n, 0); return
            case 125: shiftMany(0, n); return
            case 126: shiftMany(0, -n); return
            case 51, 117: e.deleteInk(); return
            case 53: e.unpick(); return
            default: e.many = []; needsDisplay = true
            }
        }
        if e.artID != nil {
            if ev.keyCode == 51 || ev.keyCode == 117 { if e.chartPart != nil { e.dropPart() } else { e.dropArt() }; return }
            if ev.keyCode == 53 { if e.chartPart != nil { e.chartPart = nil; needsDisplay = true } else { e.pickArt(nil) }; return }
        }
        switch ev.keyCode {
        case 126: arrow(-1, 0, k)
        case 125: if k.contains(.option), let f = e.arrows(s).first(where: { $0.area.r0 == s.active.r && $0.area.has(s.active.r, s.active.c) }) { openFilter(f, s.active.c - f.area.c0) } else if k.contains(.option), listButton != nil { openList() } else { arrow(1, 0, k) }
        case 123: arrow(0, -1, k)
        case 124: arrow(0, 1, k)
        case 36, 76: next(k.contains(.shift) ? -1 : 1, 0)
        case 48: next(0, k.contains(.shift) ? -1 : 1)
        case 51, 117: e.clear()
        case 53: if Clip.held != nil { Clip.held = nil; needsDisplay = true }; if e.painter != nil { e.pickFormat() }
        case 120: begin()                              // F2
        case 116, 121:
            let up = ev.keyCode == 116
            if k.contains(.option) || k.contains(.control) { turnSheet(up ? -1 : 1); return }
            scroll(to: CGPoint(x: from.x, y: from.y + (up ? -1 : 1) * (room.height / z - ice.y) * 0.95))
            let q = Pos(min(maxRow - 1, max(0, s.active.r + (up ? -page : page))), s.active.c)
            if k.contains(.shift) { e.select([s.d.grown(Area(s.active, q))], s.active, show: false) } else { e.go(q) }
        case 115: e.go(k.contains(.command) || k.contains(.control) ? Pos(s.d.freeze.r, s.d.freeze.c) : Pos(s.active.r, s.d.freeze.c))
        case 119: if let u = s.d.used { e.go(Pos(u.r1, u.c1)) }
        case 49 where k.isEmpty && e.isCheck(s, s.active): e.flipChecks(s.active)
        default:
            if k == .control, ev.charactersIgnoringModifiers == ";" { type(Loc.english ? NumFmt.of("dd.mm.yyyy").show(.num(Days.now(Date()).rounded(.down))).text : NumFmt.of("dd.mm.yyyy").show(.num(Days.now(Date()).rounded(.down))).text); return }
            guard !k.contains(.command), !k.contains(.control), let t = ev.characters, let u = t.unicodeScalars.first, u.value >= 32, u.value < 0xF700 || u.value > 0xF8FF else { super.keyDown(with: ev); return }
            // Первая буква сразу начинает набор. Событие уходит в поле, чтобы работали диктовка и сложные раскладки
            begin("")
            editor?.text.keyDown(with: ev)
        }
    }
    func turnSheet(_ d: Int) {
        var i = e.at + d
        while e.book.sheets.indices.contains(i), e.book.sheets[i].hidden { i += d }
        e.open(i)
    }
    @objc func copy(_ x: Any?) { e.take() }
    @objc func cut(_ x: Any?) { e.take(cut: true) }
    @objc func paste(_ x: Any?) { e.paste() }
    @objc override func selectAll(_ x: Any?) {
        // Сначала блок данных, повторное нажатие — весь лист
        let b = e.block(s.active)
        if s.sel == [b] || b.one { e.select([Area(0, 0, maxRow - 1, maxCol - 1)], s.active, show: false) } else { e.select([b], s.active, show: false) }
    }
    @objc func delete(_ x: Any?) { e.clear() }
    func validateUserInterfaceItem(_ i: NSValidatedUserInterfaceItem) -> Bool { true }
    override func becomeFirstResponder() -> Bool { needsDisplay = true; return true }
    override func resignFirstResponder() -> Bool { needsDisplay = true; return true }

    // MARK: Правка ячейки

    /// t — с чего начать; nil — с того, что в ячейке
    func begin(_ t: String? = nil, inBar: Bool = false) {
        if editor != nil { return }
        if e.tool != nil { e.tool = nil }
        if e.pivotAt(s, s.active) != nil { _ = e.locked(s, [Area(s.active)]); return }
        if e.guarded(s, [Area(s.active)]) { return }
        let p = s.d.merge(s.active.r, s.active.c)?.start ?? s.active
        reveal(p)
        let k = CellEditor(self, e, s, p, t ?? e.source(s, p))
        editor = k
        addSubview(k)
        place()
        if inBar { k.sync(true) } else { k.focus() }
        needsDisplay = true
    }
    /// Начать набор с готового текста: автосумма, вставка функции
    func type(_ t: String) { if editor != nil { editor?.insert(t) } else { begin(t) } ; editor?.end() }
    func place() {
        guard let k = editor else { return }
        k.isHidden = k.home !== s
        guard k.home === s else { return }
        let r = rect(s.d.merge(k.at.r, k.at.c) ?? Area(k.at))
        k.put(r, NSRect(x: room.minX, y: room.minY, width: room.width, height: room.height))
    }
    /// Закончить правку. false — в формуле ошибка, правка продолжается
    @discardableResult func finish(_ keep: Bool = true, fill: Bool = false, array: Bool = false) -> Bool {
        guard let k = editor else { return true }
        let t = k.text.string
        if keep, t != k.was || fill || array {
            do { try e.enter(t, k.home, k.at, fill: fill, array: array) } catch {
                let q = NSAlert()
                q.messageText = T("Значение не записано"); q.informativeText = (error as? Editor.Wrong)?.text ?? error.localizedDescription
                q.addButton(withTitle: T("Исправить")); q.addButton(withTitle: T("Отменить ввод"))
                if q.runModal() == .alertFirstButtonReturn { if k.home !== s, let i = e.book.sheets.firstIndex(where: { $0 === k.home }) { e.open(i) }; k.focus(); return false }
            }
        }
        editor = nil
        k.close()
        k.removeFromSuperview()
        if k.home !== s, let i = e.book.sheets.firstIndex(where: { $0 === k.home }) { e.open(i) }
        window?.makeFirstResponder(self)
        e.refresh()
        sync(); clamp()
        return true
    }

    // MARK: Подбор размеров

    /// Ширина столбца по содержимому, в знаках
    func broad(_ s: Sheet, _ c: Int) -> Double {
        var w: CGFloat = 0
        for r in s.d.rows.indices {
            if s.d.rows[r].hidden { continue }
            let q = s.d.rows[r].find(c)
            guard q.hit, !s.d.rows[r].cells[q.i].v.isEmpty, s.d.merge(r, c).map({ $0.wide == 1 }) ?? true else { continue }
            let l = e.book.styles.look(Int(s.d.rows[r].cells[q.i].s))
            if l.wrap { continue }
            let t = e.shown(s, r, c), extra: CGFloat = e.arrows(s).contains { $0.area.r0 == r && $0.area.c0 <= c && $0.area.c1 >= c } ? 20 : 0
            // Длинное меряется, только если оно может оказаться самым широким
            if CGFloat(t.count) * CGFloat(l.size) * 1.6 + extra < w { continue }
            for x in t.split(separator: "\n", omittingEmptySubsequences: true) { w = max(w, Ink.width(String(x), l, 1) + extra + CGFloat(l.indent) * 9) }
        }
        return w == 0 ? s.d.defW ?? 9.140625 : min(255, Double(((w + 6) / digit * 256).rounded(.up) / 256))
    }
    /// Высота строки по содержимому, в пунктах
    func tall(_ s: Sheet, _ r: Int) -> Double {
        sync()
        guard r < s.d.rows.count else { return s.d.defH }
        var h = s.d.defH
        for x in s.d.rows[r].cells {
            let l = e.book.styles.look(Int(x.s)), c = Int(x.c)
            if s.d.merge(r, c) != nil { continue }
            let one = Double(Ink.line(l)) * 0.75
            if x.v.isEmpty { h = max(h, one); continue }
            if l.wrap, let t = x.v.string { h = max(h, Double(Ink.height(t, l, max(8, Axis(cols: s.d, digit: digit).size(c) - 5))) * 0.75 + 1) } else { h = max(h, one) }
        }
        return min(409, (h * 4).rounded(.up) / 4)
    }

    // MARK: Фильтр

    func openFilter(_ f: Filter, _ i: Int) {
        let p = NSPopover(), r = SheetPainter.arrow(rect(Area(Pos(f.area.r0, f.area.c0 + i))), z)
        p.behavior = .transient
        p.contentViewController = NSHostingController(rootView: FilterPanel(e: e, sheet: s, filter: f, col: i) { [weak p] in p?.close() })
        popover = p
        p.show(relativeTo: r, of: self, preferredEdge: .maxY)
    }
}
