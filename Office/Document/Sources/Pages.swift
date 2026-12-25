// Страницы. Текст один на весь документ, а страницы — окошки, через которые он перетекает.
import AppKit

/// Размер листа, поля и столбцы раздела
struct Geo: Equatable {
    var w = 595.3, h = 841.9, top = 56.7, bottom = 56.7, left = 85.0, right = 42.5, head = 35.4, foot = 35.4, cols = 1, gap = 35.4
    init() {}
    init(_ s: XNode?) {
        if let z = s?.first("pgSz") { w = z.tw("w") ?? w; h = z.tw("h") ?? h }
        if let m = s?.first("pgMar") {
            top = abs(m.tw("top") ?? top); bottom = abs(m.tw("bottom") ?? bottom); left = (m.tw("left") ?? left) + (m.tw("gutter") ?? 0); right = m.tw("right") ?? right
            head = m.tw("header") ?? head; foot = m.tw("footer") ?? foot
        }
        if let c = s?.first("cols") { cols = max(1, min(6, c.int("w:num") ?? c.all("col").count)); gap = c.tw("space") ?? gap }
    }
    var width: Double { max(40, w - left - right) }
    var column: Double { max(30, (width - gap * Double(cols - 1)) / Double(cols)) }
    static let mm = 72 / 25.4
}

/// Рисует то, чего нет в самом тексте: номера списков, рамки абзацев, знаки форматирования
final class PageLayout: NSLayoutManager {
    /// Мерки таблиц и счётчик правок: после правки они считаются заново
    var lays: [ObjectIdentifier: GridLay] = [:], beat = 0
    override func processEditing(for s: NSTextStorage, edited m: NSTextStorageEditActions, range r: NSRange, changeInLength d: Int, invalidatedRange i: NSRange) {
        beat += 1
        super.processEditing(for: s, edited: m, range: r, changeInLength: d, invalidatedRange: i)
    }
    var signs = false
    /// Места с примечаниями: подкрашены на экране, в печать не идут
    var tints: [(range: NSRange, color: NSColor, strong: Bool)] = []
    /// Абзац, у которого маркер или номер выбран вместе с текстом (или сам по себе)
    var lead: Int? { didSet { if lead != oldValue { for i in [oldValue, lead] { if let k = i { view(k)?.needsDisplay = true } } } } }
    func view(_ i: Int) -> NSTextView? {
        guard let n = textStorage?.length, i < n else { return nil }
        let g = glyphIndexForCharacter(at: i)
        return g < numberOfGlyphs ? textContainer(forGlyphAt: g, effectiveRange: nil)?.textView : nil
    }
    /// Где стоит маркер абзаца, который начинается в этом месте
    func markBox(_ i: Int) -> NSRect? {
        guard let m: Mark = textStorage?.at(.dxMark, i) else { return nil }
        let g = glyphIndexForCharacter(at: i)
        guard g < numberOfGlyphs else { return nil }
        let line = lineFragmentRect(forGlyphAt: g, effectiveRange: nil), w = NSAttributedString(string: m.text, attributes: m.look).size().width
        // Текст первой строки начинается с отступа, номер стоит левее него на заданную ширину
        var x = line.minX + CGFloat(m.x)
        if m.align == "right" || m.align == "end" { x -= w } else if m.align == "center" { x -= w / 2 }
        return NSRect(x: x, y: line.minY, width: w, height: line.height)
    }
    // За последним концом абзаца ещё одной строки нет
    override func setExtraLineFragmentRect(_ r: NSRect, usedRect u: NSRect, textContainer c: NSTextContainer) {}

    override func drawBackground(forGlyphRange g: NSRange, at o: NSPoint) {
        if let s = textStorage {
            let chars = characterRange(forGlyphRange: g, actualGlyphRange: nil)
            s.enumerateAttribute(.dxFrame, in: chars) { v, r, _ in
                guard let b = v as? ParaBox, r.length > 0 else { return }
                let gr = glyphRange(forCharacterRange: r, actualCharacterRange: nil)
                guard gr.length > 0, let c = textContainer(forGlyphAt: gr.location, effectiveRange: nil) else { return }
                var box = NSRect.null
                enumerateLineFragments(forGlyphRange: NSIntersectionRange(gr, g)) { line, used, _, _, _ in box = box.union(NSRect(x: line.minX, y: used.minY, width: line.width, height: used.height)) }
                guard !box.isNull else { return }
                let inTable = !s.path(r.location).cells.isEmpty
                let wide = inTable ? Double(box.width) : Double(c.size.width)
                box.origin.x = (inTable ? box.minX : 0) + CGFloat(b.left); box.size.width = CGFloat(max(4, wide - b.left - b.right))
                func sp(_ k: String) -> CGFloat { CGFloat(b.edges[k].map { $0.space + $0.width / 2 } ?? 0) }
                let f = NSRect(x: box.minX - sp("left"), y: box.minY - sp("top"), width: box.width + sp("left") + sp("right"), height: box.height + sp("top") + sp("bottom")).offsetBy(dx: o.x, dy: o.y)
                if let c = b.shade { c.ns.setFill(); f.fill() }
                for (k, e) in b.edges where e.width > 0 && k != "between" && k != "bar" {
                    e.color.ns.setStroke()
                    let p = NSBezierPath()
                    p.lineWidth = CGFloat(e.width)
                    if e.kind.hasPrefix("dash") { p.setLineDash([4, 3], count: 2, phase: 0) } else if e.kind.hasPrefix("dot") { p.setLineDash([1, 2], count: 2, phase: 0) }
                    switch k {
                    case "top": p.move(to: NSPoint(x: f.minX, y: f.minY)); p.line(to: NSPoint(x: f.maxX, y: f.minY))
                    case "bottom": p.move(to: NSPoint(x: f.minX, y: f.maxY)); p.line(to: NSPoint(x: f.maxX, y: f.maxY))
                    case "left": p.move(to: NSPoint(x: f.minX, y: f.minY)); p.line(to: NSPoint(x: f.minX, y: f.maxY))
                    default: p.move(to: NSPoint(x: f.maxX, y: f.minY)); p.line(to: NSPoint(x: f.maxX, y: f.maxY))
                    }
                    p.stroke()
                }
            }
        }
        super.drawBackground(forGlyphRange: g, at: o)
        if !tints.isEmpty, NSGraphicsContext.current?.isDrawingToScreen == true, g.length > 0, let c = textContainer(forGlyphAt: g.location, effectiveRange: nil) {
            let chars = characterRange(forGlyphRange: g, actualGlyphRange: nil)
            for t in tints {
                let r = NSIntersectionRange(t.range, chars)
                guard r.length > 0 else { continue }
                let n = NSIntersectionRange(glyphRange(forCharacterRange: r, actualCharacterRange: nil), g)
                enumerateLineFragments(forGlyphRange: n) { line, used, box, whole, _ in
                    let p = NSIntersectionRange(whole, n)
                    guard box === c, p.length > 0 else { return }
                    let f = self.span(p, whole, line, used).offsetBy(dx: o.x, dy: o.y)
                    guard f.width > 0.5 else { return }
                    t.color.withAlphaComponent(t.strong ? 0.24 : 0.12).setFill(); f.fill(using: .sourceOver)
                    if t.strong { t.color.withAlphaComponent(0.7).setFill(); NSRect(x: f.minX, y: f.maxY - 1, width: f.width, height: 1).fill(using: .sourceOver) }
                }
            }
        }
        if NSGraphicsContext.current?.isDrawingToScreen == true { drawChosen(g, o) }
        // Выбранный маркер подсвечен так же, как буквы
        if let i = lead, NSGraphicsContext.current?.isDrawingToScreen == true, let b = markBox(i) {
            let k = glyphIndexForCharacter(at: i)
            if NSLocationInRange(k, g) {
                let text = lineFragmentRect(forGlyphAt: k, effectiveRange: nil).minX + location(forGlyphAt: k).x
                let wide = (view(i)?.selectedRange().length ?? 0) > 0
                PageLayout.band.setFill()
                NSRect(x: o.x + b.minX - 2, y: o.y + b.minY, width: wide ? max(b.width + 4, text - b.minX + 2) : b.width + 4, height: b.height).fill(using: .sourceOver)
            }
        }
    }

    /// Полоса выделения немного прозрачная: под ней видны заливка абзаца и цвет фона букв
    static let band = NSColor(name: nil) { _ in
        // Бумага белая и в тёмной теме, поэтому цвет всегда берётся светлый
        var c = NSColor.selectedTextBackgroundColor
        NSAppearance(named: .aqua)?.performAsCurrentDrawingAppearance { c = NSColor.selectedTextBackgroundColor.usingColorSpace(.sRGB) ?? c }
        return c.withAlphaComponent(0.8)
    }
    /// Под выделением система не рисует фон букв, поэтому он кладётся заново, а полоса — поверх него
    private func drawChosen(_ g: NSRange, _ o: NSPoint) {
        guard let s = textStorage, g.length > 0, let c = textContainer(forGlyphAt: g.location, effectiveRange: nil), let v = c.textView else { return }
        let chars = characterRange(forGlyphRange: g, actualGlyphRange: nil), active = v.window?.isKeyWindow ?? true
        let top = active ? PageLayout.band : NSColor.unemphasizedSelectedTextBackgroundColor.withAlphaComponent(0.8)
        for x in v.selectedRanges {
            let r = NSIntersectionRange(x.rangeValue, chars)
            if r.length == 0 { continue }
            s.enumerateAttribute(.backgroundColor, in: r) { a, q, _ in
                guard let ink = a as? NSColor else { return }
                let k = glyphRange(forCharacterRange: q, actualCharacterRange: nil)
                enumerateEnclosingRects(forGlyphRange: k, withinSelectedGlyphRange: NSRange(location: NSNotFound, length: 0), in: c) { b, _ in
                    let f = b.offsetBy(dx: o.x, dy: o.y)
                    ink.setFill(); f.fill()
                    top.setFill(); f.fill(using: .sourceOver)
                }
            }
        }
    }

    // Ошибки: системные ярко-красные точки снимаются на время рисования, вместо них ставятся свои, мягче
    private var spelling = false
    func mild(_ a: [NSAttributedString.Key: Any]) -> [NSAttributedString.Key: Any] {
        guard a[.spellingState] != nil else { return a }
        spelling = true
        var b = a
        b[.spellingState] = nil
        return b
    }
    private static let flaw = NSColor(srgbRed: 0.93, green: 0.30, blue: 0.26, alpha: 0.8)
    private func drawFlaws(_ chars: NSRange, _ o: NSPoint) {
        var i = chars.location
        PageLayout.flaw.setFill()
        while i < NSMaxRange(chars) {
            var r = NSRange()
            let on = (temporaryAttribute(.spellingState, atCharacterIndex: i, longestEffectiveRange: &r, in: chars) as? Int) ?? 0
            i = max(i + 1, NSMaxRange(r))
            if on == 0 || r.length == 0 { continue }
            let g = glyphRange(forCharacterRange: r, actualCharacterRange: nil)
            enumerateLineFragments(forGlyphRange: g) { line, used, _, whole, _ in
                let part = NSIntersectionRange(whole, g)
                guard part.length > 0 else { return }
                let box = self.span(part, whole, line, used), y: CGFloat = o.y + line.minY + self.location(forGlyphAt: part.location).y + 1.6
                let dots = NSBezierPath()
                var x: CGFloat = o.x + box.minX + 0.4
                while x + 1.8 <= o.x + box.maxX { dots.appendOval(in: NSRect(x: x, y: y, width: 1.8, height: 1.8)); x += 3.3 }
                dots.fill()
            }
        }
    }

    /// Место самих слов в строке. Системный прямоугольник в ячейке таблицы захватывает её всю
    private func span(_ r: NSRange, _ whole: NSRange, _ line: NSRect, _ used: NSRect) -> NSRect {
        let a = line.minX + location(forGlyphAt: r.location).x, z = NSMaxRange(r) < NSMaxRange(whole) ? line.minX + location(forGlyphAt: NSMaxRange(r)).x : used.maxX
        return NSRect(x: a, y: used.minY, width: max(0, z - a), height: used.height)
    }
    override func drawGlyphs(forGlyphRange g: NSRange, at o: NSPoint) {
        spelling = false
        super.drawGlyphs(forGlyphRange: g, at: o)
        guard let s = textStorage else { return }
        let chars = characterRange(forGlyphRange: g, actualGlyphRange: nil)
        if spelling, NSGraphicsContext.current?.isDrawingToScreen == true { drawFlaws(chars, o) }
        guard chars.length > 0 else { return }
        for p in s.pars(chars) where p.location >= chars.location {
            guard let m: Mark = s.at(.dxMark, p.location), let b = markBox(p.location) else { continue }
            let gi = glyphIndexForCharacter(at: p.location)
            guard gi < numberOfGlyphs else { continue }
            let line = lineFragmentRect(forGlyphAt: gi, effectiveRange: nil), at = location(forGlyphAt: gi)
            let t = NSAttributedString(string: m.text, attributes: m.look)
            let f = m.look[.font] as? NSFont ?? .systemFont(ofSize: 11)
            t.draw(at: NSPoint(x: o.x + b.minX, y: o.y + line.minY + at.y - f.ascender))
        }
        for p in s.pars(chars) {
            // Вписанный или убранный конец абзаца виден своим знаком
            let e = NSMaxRange(p) - 1
            guard NSLocationInRange(e, chars), let m: EditMark = s.at(.dxEdit, e) else { continue }
            let k = glyphIndexForCharacter(at: e)
            guard k < numberOfGlyphs else { continue }
            let line = lineFragmentRect(forGlyphAt: k, effectiveRange: nil), at = location(forGlyphAt: k), f = NSFont.systemFont(ofSize: ((s.at(.font, e) as NSFont?)?.pointSize ?? 11) * 0.85)
            var a: [NSAttributedString.Key: Any] = [.font: f, .foregroundColor: m.color]
            if m.gone { a[.strikethroughStyle] = NSUnderlineStyle.single.rawValue }
            "¶".draw(at: NSPoint(x: o.x + line.minX + at.x + 1, y: o.y + line.minY + at.y - f.ascender), withAttributes: a)
        }
        drawLeads(s, chars, o)
        if signs { drawSigns(s, chars, o) }
    }
    /// Точки или черта перед номером страницы в оглавлении
    private func drawLeads(_ s: NSTextStorage, _ r: NSRange, _ o: NSPoint) {
        let t = s.string as NSString
        var i = r.location
        while i < NSMaxRange(r) {
            let f = t.range(of: "\t", options: .literal, range: NSRange(location: i, length: NSMaxRange(r) - i))
            if f.location == NSNotFound { return }
            i = f.location + 1
            guard let ps: NSParagraphStyle = s.at(.paragraphStyle, f.location), ps.tabStops.contains(where: { $0.options[.dxLead] != nil }) else { continue }
            let g = glyphIndexForCharacter(at: f.location)
            guard g + 1 < numberOfGlyphs else { continue }
            let line = lineFragmentRect(forGlyphAt: g, effectiveRange: nil), a = location(forGlyphAt: g), next = lineFragmentRect(forGlyphAt: g + 1, effectiveRange: nil)
            guard abs(next.minY - line.minY) < 0.5, let stop = ps.tabStops.first(where: { $0.location > a.x + 1 }), let k = stop.options[.dxLead] as? String else { continue }
            let z = location(forGlyphAt: g + 1), size = (s.at(.font, f.location) as NSFont?)?.pointSize ?? 11, ink = (s.at(.foregroundColor, f.location) as NSColor?) ?? .black
            ink.setFill()
            let y = o.y + line.minY + a.y
            if k == "underscore" || k == "heavy" { NSRect(x: o.x + line.minX + a.x + 2, y: y + 1, width: max(0, z.x - a.x - 4), height: 0.7).fill(); continue }
            let step = size * (k == "hyphen" ? 0.42 : 0.3), d = size * 0.085
            // Точки соседних строк стоят друг под другом
            var x = ceil((a.x + 3) / step) * step
            while x + d < z.x - 3 {
                let q = NSRect(x: o.x + line.minX + x, y: k == "hyphen" ? y - size * 0.25 : y - d, width: k == "hyphen" ? size * 0.22 : d, height: k == "hyphen" ? 0.7 : d)
                if k == "hyphen" { q.fill() } else { NSBezierPath(ovalIn: q).fill() }
                x += step
            }
        }
    }
    private func drawSigns(_ s: NSTextStorage, _ r: NSRange, _ o: NSPoint) {
        let t = s.string as NSString
        for i in r.location..<NSMaxRange(r) {
            let c = t.character(at: i), k: String
            switch c { case 32: k = "·"; case 0xA0: k = "°"; case 9: k = "→"; case 10: k = "¶"; case 0x2028: k = "↵"; case 0x0C: k = "┄┄ " + T("Разрыв страницы") + " ┄┄"; default: continue }
            let gi = glyphIndexForCharacter(at: i)
            guard gi < numberOfGlyphs else { continue }
            let line = lineFragmentRect(forGlyphAt: gi, effectiveRange: nil), p = location(forGlyphAt: gi)
            let size = (s.at(.font, i) as NSFont?)?.pointSize ?? 11, f = NSFont.systemFont(ofSize: c == 0x0C ? 8 : size * 0.8)
            k.draw(at: NSPoint(x: o.x + line.minX + p.x, y: o.y + line.minY + p.y - f.ascender), withAttributes: [.font: f, .foregroundColor: Tint.blueNS.withAlphaComponent(0.55)])
        }
    }
}

/// Один лист: белая бумага и колонтитулы. Сам текст — в окошках поверх
final class Sheet: NSView {
    unowned let pages: PagesView
    var trash: BlankButton?
    var index = 0, char = 0, geo = Geo(), views: [TextPane] = []
    var lid: Lid?, foot: CGFloat = 0, feet: [Foot] = [], keep: CGFloat = 0      // занято сверху шапкой таблицы, снизу сносками; keep — освобождено, чтобы не разрывать
    init(_ p: PagesView) { pages = p; super.init(frame: .zero); wantsLayer = true; layer?.masksToBounds = false; shadow = NSShadow(); layer?.shadowOpacity = 0.22; layer?.shadowRadius = 4; layer?.shadowOffset = CGSize(width: 0, height: -1); appearance = NSAppearance(named: .aqua) }
    required init?(coder: NSCoder) { fatalError() }
    override var isFlipped: Bool { true }

    override func draw(_ r: NSRect) {
        NSColor.white.setFill(); bounds.fill()
        pages.paper(self, color: true)
        let busy = pages.editor.head
        for k in [true, false] {
            guard let a = pages.headArt(self, top: k) else { continue }
            a.draw(geo, top: k, dim: true, text: !(busy?.sheet === self && busy?.top == k))
        }
        pages.drawEnds(self)
    }
    override func mouseDown(with ev: NSEvent) {
        let p = convert(ev.locationInWindow, from: nil)
        if ev.clickCount == 2, p.y < geo.top || p.y > geo.h - geo.bottom { pages.editor.openHead(self, top: p.y < geo.h / 2); return }
        if ev.clickCount == 2, let id = pages.foot(self, p) { pages.editor.editFoot(id); return }
        pages.editor.unpick()
        // Щелчок по полям ставит курсор в ближайшую строку, а если потянуть — выделяет от неё
        pages.editor.closeHead()
        if let v = views.min(by: { abs($0.frame.midX - p.x) < abs($1.frame.midX - p.x) }) {
            v.track(ev, from: v.near(ev.locationInWindow))
        }
    }
    override func resetCursorRects() { if pages.editor.tool == nil { addCursorRect(bounds, cursor: .arrow) } }
}

/// Колонтитул, готовый к рисованию
final class HeadArt {
    private let store: NSTextStorage, lay = PageLayout(), box: NSTextContainer
    let height: Double
    private var pics: [(place: Place, image: NSImage, y: Double)] = []
    init(_ s: NSAttributedString, _ width: Double, _ b: Book, _ part: String) {
        store = NSTextStorage(attributedString: s)
        box = NSTextContainer(size: NSSize(width: width, height: 100000))
        box.lineFragmentPadding = 0
        lay.addTextContainer(box); store.addLayoutManager(lay)
        lay.ensureLayout(for: box)
        height = Double(lay.usedRect(for: box).height)
        for p in store.pars(NSRange(location: 0, length: store.length)) {
            for f in (store.at(.dxFloat, NSMaxRange(p) - 1) as FList?)?.list ?? [] {
                pics.append((place: f.place, image: Art.drawn(f.node, b, part), y: Double(lay.lineFragmentRect(forGlyphAt: lay.glyphIndexForCharacter(at: p.location), effectiveRange: nil).minY)))
            }
        }
        pics.sort { $0.place.z < $1.place.z }
    }
    /// На своём месте листа вместе с рисунками колонтитула
    func draw(_ g: Geo, top: Bool, dim: Bool, text: Bool = true) {
        let y = top ? g.head : g.h - g.foot - height
        func show(_ behind: Bool) { for p in pics where p.place.behind == behind { p.place.draw(p.image, p.place.rect(g, col: (x: g.left, w: g.width), y0: y + p.y), dim ? 0.6 : 1) } }
        show(true)
        if text { draw(at: NSPoint(x: g.left, y: y), dim: dim) }
        show(false)
    }
    func draw(at p: NSPoint, dim: Bool) {
        let g = lay.glyphRange(for: box), cg = NSGraphicsContext.current?.cgContext
        cg?.saveGState()
        if dim { cg?.setAlpha(0.6); cg?.beginTransparencyLayer(auxiliaryInfo: nil) }
        lay.drawBackground(forGlyphRange: g, at: p); lay.drawGlyphs(forGlyphRange: g, at: p)
        if dim { cg?.endTransparencyLayer() }
        cg?.restoreGState()
    }
}

/// Столбец листа. Обтекание действует на обычный текст: в ячейках таблицы ему нельзя мешать, иначе их содержимое пропадает
final class Column: NSTextContainer {
    private var capAt: (par: Int, top: CGFloat)?
    /// Первые строки абзаца с буквицей начинаются правее неё
    private func beside(_ p: NSRect, _ i: Int, _ s: NSTextStorage) -> NSRect {
        let q = s.par(i)
        guard q.location > 0, let cap: CapBox = s.at(.dxCap, q.location - 1) else { return p }
        if i == q.location { capAt = (par: q.location, top: p.minY) }
        guard let t = capAt, t.par == q.location else { return p }
        let line = CapBox.step(s, q.location).line
        guard p.minY < t.top + line * (CGFloat(cap.lines) - 0.5) else { return p }
        let w = min(cap.width(s, s.par(q.location - 1)), size.width * 0.7)
        // Продолжение той же строки за рисунком уже стоит правее буквицы
        let edge = max(p.minX, (capLeft(w, t.top, line * CGFloat(cap.lines)) ?? 0) + w)
        var x = edge
        // Между буквицей и объектом осталась узкая щель: слова идут дальше, за объектом
        for _ in 0..<4 {
            guard let o = solids.first(where: { $0.minY < p.maxY && $0.maxY > p.minY && $0.maxX > x && $0.minX - Column.air - x < Place.slot }) else { break }
            x = o.maxX + Column.air
        }
        // Справа тоже нет места — строка уходит под объект обычным порядком
        if x > p.maxX - 1 { x = edge }
        return NSRect(x: x, y: p.minY, width: max(1, p.maxX - x), height: p.height)
    }
    /// Объекты листа, которые текст обходит, в координатах столбца. Буквица смотрит на них сама: ей хватает и щели, узкой для слов
    var solids: [NSRect] = []
    private static let air: CGFloat = 9
    /// Левый край буквицы: у поля, а если там объект — сразу за ним. nil — в столбце ей рядом с объектами места нет
    private func capLeft(_ w: CGFloat, _ y: CGFloat, _ h: CGFloat) -> CGFloat? {
        var x: CGFloat = 0
        for _ in 0..<12 {
            let r = NSRect(x: x, y: y + 1, width: max(1, w), height: max(1, h - 2))
            guard let o = solids.first(where: { $0.intersects(r) }) else { return x + w <= size.width ? x : nil }
            x = o.maxX + Column.air
        }
        return nil
    }
    /// Строка самой буквицы
    private func capRow(_ p: NSRect, _ i: Int, _ s: NSTextStorage) -> NSRect? {
        guard !solids.isEmpty, let cap: CapBox = s.at(.dxCap, i) else { return nil }
        let q = s.par(i), next = min(NSMaxRange(q), s.length - 1), w = min(cap.width(s, q), size.width * 0.7)
        guard p.maxY <= size.height, let x = capLeft(w, p.minY, CapBox.step(s, next).line * CGFloat(cap.lines)) else { return nil }
        return NSRect(x: p.minX + x, y: p.minY, width: max(1, p.width - x), height: p.height)
    }
    private static var refused: (char: Int, box: ObjectIdentifier)?
    override func lineFragmentRect(forProposedRect p: NSRect, at i: Int, writingDirection d: NSWritingDirection, remaining r: UnsafeMutablePointer<NSRect>?) -> NSRect {
        // Ширину ячейки держит блок таблицы. Если блока нет (ячейку меряют отдельно), строку обрезает само окошко
        guard let s = layoutManager?.textStorage, i < s.length, (s.at(.paragraphStyle, i) as NSParagraphStyle?)?.textBlocks.isEmpty == false else {
            if CapBox.any, let s = layoutManager?.textStorage, i < s.length, let k = capRow(p, i, s) { r?.pointee = .zero; return k }
            if CapBox.any, let s = layoutManager?.textStorage, i < s.length { return super.lineFragmentRect(forProposedRect: beside(p, i, s), at: i, writingDirection: d, remaining: r) }
            return super.lineFragmentRect(forProposedRect: p, at: i, writingDirection: d, remaining: r) }
        r?.pointee = .zero
        // Таблица бывает шире столбца текста, как и в Word: справа её ячейки не урезаются
        var q = p
        q.size.width = max(1, p.width)
        guard p.maxY > size.height + 0.01 else { return q }
        // На новом листе та же строка опять просится ниже края: ставится вверху, иначе листы добавлялись бы без конца
        let id = ObjectIdentifier(self)
        if let was = Column.refused, was.char == i, was.box != id { Column.refused = nil; q.origin.y = 0; return q }
        Column.refused = (char: i, box: id)
        return .zero
    }
}

final class PagesView: NSView, NSLayoutManagerDelegate {
    unowned let editor: Editor
    let layout = PageLayout()
    private(set) var sheets: [Sheet] = []
    static let gap: CGFloat = 18, side: CGFloat = 40
    private var sections: [(end: Int, node: XNode?)] = []
    private var stale = true
    private var arts: [String: HeadArt] = [:], heights: [String: Double] = [:]
    var lineSums: [String: Int] = [:]                    // сколько строк прошло до листа: для сквозных номеров
    var ending = false, footArts: [String: HeadArt] = [:]
    // Рисунки на листах: где стоят, их картинки и тот, что сейчас в руке
    var marking = false
    var spots: [FSpot] = [], floats: [Int: FloatView] = [:], isles: [Int: TBox] = [:], calm: [Int: CGFloat] = [:], hold: FHold?
    /// На сколько таблицы из текста опущены под объекты: сколько нужно и сколько вышло
    var pushes: [ObjectIdentifier: CGFloat] = [:], pushed: [ObjectIdentifier: CGFloat] = [:]
    var scene: Story { editor.scene }

    private var desk: InkDesk?
    /// Лист для рисования кладётся поверх страниц, пока в руке перо, ластик или лассо
    func syncDesk() {
        if editor.tool != nil {
            let d = desk ?? InkDesk(editor)
            desk = d
            d.frame = bounds
            if d.superview !== self || subviews.last !== d { addSubview(d, positioned: .above, relativeTo: nil) }
            window?.makeFirstResponder(d)
        } else if let d = desk { d.removeFromSuperview(); desk = nil }
        window?.resetCursorRects()
        editor.frame.placeSoon()
    }
    init(_ e: Editor) {
        editor = e
        super.init(frame: NSRect(x: 0, y: 0, width: 700, height: 900))
        layout.delegate = self
        layout.allowsNonContiguousLayout = false
        layout.usesFontLeading = true
        attach()
    }
    required init?(coder: NSCoder) { fatalError() }
    override var isFlipped: Bool { true }
    override func mouseDown(with ev: NSEvent) { editor.closeHead(); editor.unpick() }
    /// Место в тексте под указателем или ближайшее к нему
    func spot(_ p: NSPoint) -> Int {
        let q = convert(p, from: nil)
        func far(_ r: NSRect) -> CGFloat { q.y < r.minY ? r.minY - q.y : max(0, q.y - r.maxY) }
        guard let s = sheets.min(by: { far($0.frame) < far($1.frame) }) else { return 0 }
        let x = q.x - s.frame.minX
        return s.views.min(by: { abs($0.frame.midX - x) < abs($1.frame.midX - x) })?.near(p) ?? 0
    }

    /// Подключает текст документа (новый или заново прочитанный)
    func attach() {
        layout.textStorage?.removeLayoutManager(layout)
        for s in sheets { s.removeFromSuperview() }
        while !layout.textContainers.isEmpty { layout.removeTextContainer(at: layout.textContainers.count - 1) }
        layout.lays = [:]; layout.beat += 1
        sheets = []; stale = true; arts = [:]; heights = [:]; spots = []; floats = [:]; isles = [:]; pushes = [:]; pushed = [:]
        addSheet(geo(0), 0)
        scene.store.addLayoutManager(layout)
        flowAll()
    }
    func flowAll() {
        let all = NSRange(location: 0, length: scene.store.length)
        // Прежняя раскладка по кусочкам не чинится: строки таблиц на границе листов оставались бы на старых местах
        layout.invalidateLayout(forCharacterRange: all, actualCharacterRange: nil)
        layout.ensureLayout(forCharacterRange: all)
        var less = shorten()
        settleFloats()
        if settleEnds(0) { layout.ensureLayout(forCharacterRange: all); if shorten() { less = true }; settleFloats() }
        if !spots.isEmpty { layout.ensureLayout(forCharacterRange: all); if shorten() { less = true; settleFloats() } }
        if straighten() { settleEnds(0); layout.ensureLayout(forCharacterRange: all); if shorten() { less = true }; settleFloats() }
        place()
        if less { editor.queueRefresh() }
    }

    /// Проверка: каждая ячейка стоит там, где её строка. Система иногда сдвигает готовые строки, не спрашивая таблицу, — такая таблица раскладывается с чистого листа
    @discardableResult func straighten() -> Bool {
        let s = scene.store
        var any = false
        for _ in 0..<3 {
            var bad: NSRange?
            for (t, r) in tableRuns() where NSMaxRange(r) <= s.length {
                var i = r.location
                while i < NSMaxRange(r) {
                    let p = s.par(i), c = s.path(i).cells.first
                    var e = NSMaxRange(p)
                    while e < NSMaxRange(r), s.path(e).cells.first === c { e = NSMaxRange(s.par(e)) }
                    let g = layout.glyphIndexForCharacter(at: i)
                    if g < layout.numberOfGlyphs, let box = layout.textContainer(forGlyphAt: g, effectiveRange: nil), let k = layout.grid(t.ns, i), let st: NSParagraphStyle = s.at(.paragraphStyle, i), let b = st.textBlocks.first as? CellBlock {
                        let y = layout.lineFragmentRect(forGlyphAt: g, effectiveRange: nil).minY
                        // Вложенная таблица начинается ниже: её первая строка — не строка этой ячейки
                        if !k.right(b, y, st.textBlocks.count > 1 ? 10000 : st.paragraphSpacingBefore, box) { bad = r; break }
                    }
                    i = e
                }
                if bad != nil { break }
            }
            guard let r = bad else { return any }
            any = true
            let rest = NSRange(location: r.location, length: s.length - r.location)
            layout.invalidateGlyphs(forCharacterRange: rest, changeInLength: 0, actualCharacterRange: nil)
            layout.invalidateLayout(forCharacterRange: rest, actualCharacterRange: nil)
            layout.ensureLayout(forCharacterRange: rest)
        }
        return any
    }

    // MARK: Разделы

    func sectionsChanged() { stale = true }
    private func refresh() {
        guard stale else { return }
        stale = false
        sections = []
        let s = scene.store
        s.enumerateAttribute(.dxPara, in: NSRange(location: 0, length: s.length)) { v, r, _ in
            if let n = (v as? XBox)?.node.first("sectPr") { sections.append((end: NSMaxRange(s.par(r.location)), node: n)) }
        }
        sections.append((end: Int.max, node: editor.lastSection))
    }
    func section(_ char: Int) -> Int { refresh(); return sections.firstIndex { char < $0.end } ?? sections.count - 1 }
    func node(_ i: Int) -> XNode? { refresh(); return sections.indices.contains(i) ? sections[i].node : nil }
    var sectionCount: Int { refresh(); return sections.count }
    func geo(_ char: Int) -> Geo { refresh(); return Geo(node(section(char))) }
    /// Начало листа в тексте
    func start(_ s: Sheet) -> Int { s.char }
    /// Пока идёт раскладка, спрашивать её саму нельзя, поэтому начала листов запоминаются
    func sync() {
        for s in sheets {
            guard let c = s.views.first?.textContainer else { continue }
            let g = layout.glyphRange(for: c)
            s.char = g.length > 0 ? layout.characterIndexForGlyph(at: g.location) : scene.store.length
        }
    }

    // MARK: Листы

    private func addSheet(_ g: Geo, _ char: Int) {
        let s = Sheet(self)
        s.char = char
        s.index = sheets.count
        s.geo = g
        s.lid = lid(char, g)
        sheets.append(s)
        addSubview(s)
        build(s)
        editor.queueRefresh()
    }
    /// Окошки листа: по одному на столбец. Верхний колонтитул, если он высокий, отодвигает текст
    private func build(_ s: Sheet) {
        let g = s.geo, i = sheets.count - 1 == s.index ? layout.textContainers.count : 0
        for c in 0..<g.cols {
            let t = Column(size: NSSize(width: g.column, height: bodyHeight(s)))
            t.lineFragmentPadding = 0
            t.widthTracksTextView = false; t.heightTracksTextView = false
            layout.insertTextContainer(t, at: i + c)
            let v = TextPane(frame: .zero, textContainer: t)
            v.setup(editor)
            s.views.append(v)
            s.addSubview(v)
        }
        fit(s)
    }
    private func bodyTop(_ s: Sheet) -> Double { Double(s.lid?.height ?? 0) + max(s.geo.top, headHeight(s, top: true).map { s.geo.head + $0 } ?? 0) }
    func lowEdge(_ s: Sheet) -> Double { max(s.geo.bottom, headHeight(s, top: false).map { s.geo.foot + $0 } ?? 0) }
    func bodyHeight(_ s: Sheet) -> CGFloat { CGFloat(max(40, s.geo.h - bodyTop(s) - lowEdge(s))) - s.foot - s.keep }
    private func fit(_ s: Sheet) {
        let g = s.geo, top = bodyTop(s), h = bodyHeight(s)
        for (c, v) in s.views.enumerated() { 
            // Окошко шире столбца: таблица, вышедшая на правое поле, видна целиком
            let more = c == g.cols - 1 ? max(0, g.right - 4) : 0
            v.frame = NSRect(x: g.left + Double(c) * (g.column + g.gap), y: top, width: g.column + more, height: h)
        }
    }
    /// Размер листа зависит от раздела, который на нём начинается
    private func check(_ i: Int, _ char: Int) {
        guard sheets.indices.contains(i) else { return }
        let s = sheets[i], g = geo(char)
        s.char = char
        let was = s.lid?.height
        s.lid = lid(char, g)
        if s.geo == g {
            let h = bodyHeight(s)
            if s.lid?.height != was { fit(s); s.needsDisplay = true }
            for v in s.views { if let c = v.textContainer, abs(c.size.height - h) > 0.5 { c.size = NSSize(width: g.column, height: h) } }
            return
        }
        if s.geo.cols == g.cols {
            s.geo = g
            let z = NSSize(width: g.column, height: bodyHeight(s))
            for v in s.views { v.textContainer?.size = z }
        } else {
            // Другое число столбцов: этот лист и все после него собираются заново
            drop(from: i)
            addSheet(g, char)
        }
        fit(s)
    }
    private func drop(from i: Int) {
        while sheets.count > i {
            let s = sheets.removeLast(), near = sheets.last?.views.last
            for v in s.views {
                // Курсор переходит на лист, который остался
                if editor.last === v { editor.last = near }
                if editor.trunk === v { editor.trunk = near }
                if let c = v.textContainer, let k = layout.textContainers.firstIndex(where: { $0 === c }) { layout.removeTextContainer(at: k) }
            }
            s.removeFromSuperview()
        }
    }
    /// Расставляет листы сверху вниз
    func place() {
        sync()
        let w = (sheets.map { CGFloat($0.geo.w) }.max() ?? 600) + PagesView.side * 2
        var y = PagesView.gap
        for (i, s) in sheets.enumerated() {
            s.index = i
            fit(s)
            let f = NSRect(x: ((w - CGFloat(s.geo.w)) / 2).rounded(), y: y, width: CGFloat(s.geo.w), height: CGFloat(s.geo.h))
            if s.frame != f { s.frame = f; s.needsDisplay = true }
            y = f.maxY + PagesView.gap
        }
        let z = NSSize(width: w, height: y)
        if frame.size != z { setFrameSize(z); (enclosingScrollView as? PageScroll)?.sized() }
        if let d = desk, d.frame != bounds { d.frame = bounds }
        editor.group.sync()
        editor.measured()
        markSoon()
        linesChanged()
    }

    // MARK: Раскладка

    private var placing = false
    private func placeSoon() {
        guard !placing else { return }
        placing = true
        DispatchQueue.main.async { [weak self] in self?.placing = false; self?.place(); self?.editor.queueRefresh() }
    }
    func layoutManager(_ l: NSLayoutManager, didCompleteLayoutFor c: NSTextContainer?, atEnd end: Bool) {
        let all = l.textContainers
        if let c = c, let k = all.firstIndex(where: { $0 === c }) {
            let g = l.glyphRange(for: c), next = NSMaxRange(g)
            guard let i = sheets.firstIndex(where: { s in s.views.contains { $0.textContainer === c } }) else { return }
            if end {
                if i < sheets.count - 1 { DispatchQueue.main.async { [weak self] in self?.trim() } }
                return
            }
            guard next < l.numberOfGlyphs else { return }
            let char = l.characterIndexForGlyph(at: next), closing = sheets[i].views.last?.textContainer === c
            guard closing else { return }
            if k == all.count - 1 { if sheets.count < 5000 { addSheet(geo(char), char); placeSoon() } } else { check(i + 1, char) }
        } else if c == nil, !end, sheets.count < 5000 {
            addSheet(sheets.last?.geo ?? Geo(), l.firstUnlaidCharacterIndex()); placeSoon()
        }
    }
    /// Лишние листы после укоротившегося текста
    func trim() {
        guard shorten() else { return }
        if !spots.isEmpty { settleFloats() }
        place()
        editor.queueRefresh()
    }
    /// Убирает листы, до которых текст уже не доходит. Система сообщает об этом не всегда, поэтому проверка идёт после каждой правки
    private func shorten() -> Bool {
        guard sheets.count > 1, layout.firstUnlaidCharacterIndex() >= scene.store.length else { return false }
        var last = sheets.count - 1
        while last > 0, sheets[last].views.allSatisfy({ v in v.textContainer.map { layout.glyphRange(for: $0).length == 0 } ?? true }) { last -= 1 }
        guard last < sheets.count - 1 else { return false }
        if let v = window?.firstResponder as? TextPane, let s = v.superview as? Sheet, s.index > last { window?.makeFirstResponder(sheets[last].views[0]) }
        drop(from: last + 1)
        return true
    }
    /// Рисунок делит строку на куски, а отступ перед абзацем система даёт только первому: второй вставал выше, следующая строка
    /// наезжала на первую. Куски одной строки получают одну высоту и одну линию букв
    private var piece: (box: NSTextContainer, rect: NSRect, base: CGFloat, end: Int)?
    func layoutManager(_ l: NSLayoutManager, shouldSetLineFragmentRect r: UnsafeMutablePointer<NSRect>, lineFragmentUsedRect u: UnsafeMutablePointer<NSRect>, baselineOffset b: UnsafeMutablePointer<CGFloat>, in c: NSTextContainer, forGlyphRange g: NSRange) -> Bool {
        // Строка буквицы почти без высоты: следующий абзац начинается рядом с ней
        if CapBox.any, g.length > 0, let cap: CapBox = scene.store.at(.dxCap, l.characterIndexForGlyph(at: g.location)) {
            b.pointee = capBase(l.characterIndexForGlyph(at: g.location), cap) + max(0, u.pointee.minY - r.pointee.minY)
            r.pointee.size.height = max(0, u.pointee.minY - r.pointee.minY) + 0.5; u.pointee.size.height = 0.5
            piece = nil
            return true
        }
        var changed = false
        // У соседних ячеек верх тоже один, но это разные строки
        if let p = piece, p.box === c, p.end == g.location, scene.store.path(l.characterIndexForGlyph(at: g.location)).cell == nil, abs(p.rect.minY - r.pointee.minY) < 0.5, r.pointee.minX > p.rect.minX + 0.5 {
            let more = p.rect.height - r.pointee.height
            if more > 0.01 { r.pointee.size.height += more; u.pointee.size.height += more; changed = true }
            if p.base > b.pointee + 0.01 { b.pointee = p.base; changed = true }
        }
        // Последняя строка перед таблицей, которой мешает объект: пустота под ней опускает таблицу целиком
        if !pushes.isEmpty, g.length > 0 {
            let s = scene.store, i = l.characterIndexForGlyph(at: NSMaxRange(g) - 1)
            if i + 1 < s.length, (s.string as NSString).character(at: i) == 10, s.path(i).cell == nil, let t = s.path(i + 1).cells.first?.table, let need = pushes[ObjectIdentifier(t)] {
                let more = max(0, min(need, c.size.height - r.pointee.maxY))
                pushed[ObjectIdentifier(t)] = more
                if more > 0.01 { r.pointee.size.height += more; changed = true }
            }
        }
        piece = (box: c, rect: r.pointee, base: b.pointee, end: NSMaxRange(g))
        return changed
    }
    func layoutManager(_ l: NSLayoutManager, shouldUseTemporaryAttributes a: [NSAttributedString.Key: Any] = [:], forDrawingToScreen on: Bool, atCharacterIndex i: Int, effectiveRange r: NSRangePointer?) -> [NSAttributedString.Key: Any]? { (l as? PageLayout)?.mild(a) ?? a }
    func layoutManager(_ l: NSLayoutManager, shouldUse a: NSLayoutManager.ControlCharacterAction, forControlCharacterAt i: Int) -> NSLayoutManager.ControlCharacterAction {
        if let on: Bool = scene.store.at(.dxBreak, i), on { return (scene.store.string as NSString).character(at: i) == 0x0C ? .zeroAdvancement : [.paragraphBreak, .containerBreak] }
        return a
    }
    /// Прописные вместо строчных и скрытый текст: в файле остаются обычные буквы
    func layoutManager(_ l: NSLayoutManager, shouldGenerateGlyphs g: UnsafePointer<CGGlyph>, properties p: UnsafePointer<NSLayoutManager.GlyphProperty>, characterIndexes c: UnsafePointer<Int>, font f: NSFont, forGlyphRange r: NSRange) -> Int { PagesView.glyphs(l, g, p, c, f, r) }
    static func glyphs(_ l: NSLayoutManager, _ g: UnsafePointer<CGGlyph>, _ p: UnsafePointer<NSLayoutManager.GlyphProperty>, _ c: UnsafePointer<Int>, _ f: NSFont, _ r: NSRange) -> Int {
        guard let s = l.textStorage, r.length > 0 else { return 0 }
        var any = false
        for i in 0..<r.length where s.attribute(.dxCaps, at: c[i], effectiveRange: nil) != nil || s.attribute(.dxHide, at: c[i], effectiveRange: nil) != nil { any = true; break }
        guard any else { return 0 }
        var gs = Array(UnsafeBufferPointer(start: g, count: r.length)), ps = Array(UnsafeBufferPointer(start: p, count: r.length))
        let t = s.string as NSString
        for i in 0..<r.length {
            if s.attribute(.dxHide, at: c[i], effectiveRange: nil) != nil, t.character(at: c[i]) != 10 { ps[i] = .null; continue }
            guard s.attribute(.dxCaps, at: c[i], effectiveRange: nil) != nil else { continue }
            let u = Array(t.substring(with: NSRange(location: c[i], length: 1)).uppercased().utf16)
            guard u.count == 1 else { continue }
            var x: CGGlyph = 0
            if CTFontGetGlyphsForCharacters(f as CTFont, u, &x, 1), x != 0 { gs[i] = x }
        }
        l.setGlyphs(gs, properties: ps, characterIndexes: c, font: f, forGlyphRange: r)
        return r.length
    }

    // MARK: Колонтитулы

    func headsChanged() { markSoon(); arts = [:]; heights = [:]; footArts = [:]; for s in sheets { s.needsDisplay = true } }
    /// Часть с колонтитулом для листа. own — только записанная в самом разделе
    func headPart(_ s: Sheet, top: Bool) -> String? {
        let sec = s.index == 0 ? 0 : section(start(s))
        let kind = headKind(s, sec)
        let tag = top ? "headerReference" : "footerReference"
        for i in stride(from: sec, through: 0, by: -1) {
            if let r = node(i)?.all(tag).first(where: { ($0["w:type"] ?? "default") == kind }) { return scene.book.pack.rel(scene.book.pack.main, r.rAttr("id"))?.target }
        }
        return nil
    }
    func headKind(_ s: Sheet, _ sec: Int) -> String {
        let first = s.index == 0 || section(start(sheets[s.index - 1])) != sec
        if first, node(sec)?.first("titlePg")?.isOn == true { return "first" }
        if number(s) % 2 == 0, scene.book.pack.related(scene.book.pack.main, "settings").flatMap({ scene.book.pack.tree($0) })?.first("evenAndOddHeaders")?.isOn == true { return "even" }
        return "default"
    }
    /// Номер, который печатается на листе
    func number(_ s: Sheet) -> Int {
        var n = 1
        for (i, x) in sheets.enumerated() {
            if i > 0 { n += 1 }
            if sectionCount > 1 || i == 0 {
                let sec = i == 0 ? 0 : section(start(x))
                if i == 0 || section(start(sheets[i - 1])) != sec, let v = node(sec)?.first("pgNumType")?.int("w:start") { n = v }
            }
            if x === s { break }
        }
        return n
    }
    /// Высота колонтитула от номера страницы не зависит, поэтому считается один раз, а не для каждого листа
    private func headHeight(_ s: Sheet, top: Bool) -> Double? {
        guard sheets.contains(where: { $0 === s }), let p = headPart(s, top: top) else { return nil }
        let key = "\(p)|\(s.geo.width)"
        if let h = heights[key] { return h }
        guard let a = headArt(s, top: top) else { return nil }
        heights[key] = a.height
        return a.height
    }
    /// Стало другим только число листов: сами колонтитулы прежние
    func countChanged() { markSoon(); for s in sheets { s.needsDisplay = true } }
    func headArt(_ s: Sheet, top: Bool) -> HeadArt? {
        guard sheets.contains(where: { $0 === s }), let p = headPart(s, top: top), let root = scene.book.pack.tree(p) else { return nil }
        var usesNumber = false, usesTotal = false
        root.walk { n in
            let c = n.local == "instrText" ? n.innerText : (n["w:instr"] ?? "")
            if c.contains("NUMPAGES") || c.contains("SECTIONPAGES") { usesTotal = true } else if c.contains("PAGE") { usesNumber = true }
        }
        let num = usesNumber ? number(s) : 0, total = usesTotal ? sheets.count : 0, key = "\(p)|\(num)|\(total)|\(s.geo.width)"
        if let a = arts[key] { return a }
        let t = Story(scene.book, p, root, room: s.geo.width).store
        let m = NSMutableAttributedString(attributedString: t)
        var jobs: [(NSRange, String)] = []
        m.enumerateAttribute(.dxIn, in: NSRange(location: 0, length: m.length)) { v, r, _ in
            guard let c = (v as? InPath)?.list.last(where: { !$0.command.isEmpty })?.command else { return }
            let x = c == "PAGE" ? String(num) : (["NUMPAGES", "SECTIONPAGES"].contains(c) ? String(total) : nil)
            guard let y = x else { return }
            if let l = jobs.last, NSMaxRange(l.0) == r.location { jobs[jobs.count - 1].0.length += r.length } else { jobs.append((r, y)) }
        }
        for (r, x) in jobs.reversed() {
            var a = m.attributes(at: r.location, effectiveRange: nil)
            a[.attachment] = nil
            m.replaceCharacters(in: r, with: NSAttributedString(string: x, attributes: a))
        }
        let a = HeadArt(m, s.geo.width, scene.book, p)
        if arts.count > 600 { arts = [:] }
        arts[key] = a
        return a
    }
    /// PDF: каждый лист рисуется так же, как на экране
    func pdf(color: Bool = true) -> Data? {
        flowAll()
        let out = NSMutableData()
        guard let c = CGDataConsumer(data: out as CFMutableData), let cg = CGContext(consumer: c, mediaBox: nil, nil) else { return nil }
        for s in sheets {
            var box = CGRect(x: 0, y: 0, width: s.geo.w, height: s.geo.h)
            cg.beginPage(mediaBox: &box)
            cg.translateBy(x: 0, y: box.height); cg.scaleBy(x: 1, y: -1)
            let ns = NSGraphicsContext(cgContext: cg, flipped: true)
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = ns
            paper(s, color: color)
            for k in [true, false] { headArt(s, top: k)?.draw(s.geo, top: k, dim: false) }
            drawFloats(s.index, behind: true)
            let was = layout.signs
            layout.signs = false
            drawEnds(s)
            for v in s.views {
                guard let t = v.textContainer else { continue }
                let g = layout.glyphRange(for: t)
                layout.drawBackground(forGlyphRange: g, at: v.frame.origin); layout.drawGlyphs(forGlyphRange: g, at: v.frame.origin)
            }
            layout.signs = was
            drawFloats(s.index, behind: false)
            NSGraphicsContext.restoreGraphicsState()
            cg.endPage()
        }
        cg.closePDF()
        return out as Data
    }
}

/// Поле с листами: масштаб и прокрутка
final class PageScroll: NSScrollView {
    weak var editor: Editor?
    private var wide = false
    func setup(_ e: Editor) {
        editor = e
        let c = CenterClip()
        contentView = c
        documentView = e.pages
        hasVerticalScroller = true; hasHorizontalScroller = true; autohidesScrollers = true
        allowsMagnification = true; minMagnification = 0.25; maxMagnification = 5
        backgroundColor = NSColor(name: nil) { $0.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? NSColor(white: 0.12, alpha: 1) : NSColor(white: 0.9, alpha: 1) }
        drawsBackground = true
        magnification = CGFloat(e.zoom)
        contentView.postsBoundsChangedNotifications = true
        NotificationCenter.default.addObserver(forName: NSScrollView.didEndLiveMagnifyNotification, object: self, queue: .main) { [weak self] _ in self?.told() }
        NotificationCenter.default.addObserver(forName: NSView.boundsDidChangeNotification, object: contentView, queue: .main) { [weak self] _ in self?.editor?.scrolled() }
    }
    private func told() { editor?.zoom = Double(magnification) }
    func zoom(_ m: Double) {
        let v = CGFloat(min(5, max(0.25, m))), see = contentView.bounds
        setMagnification(v, centeredAt: NSPoint(x: pagesMid, y: see.midY))
        told()
    }
    private var pagesMid: CGFloat { documentView?.bounds.midX ?? 0 }
    func fitWidth() { if let s = editor?.pages.sheets.first { zoom(Double((contentSize.width - 30) / CGFloat(s.geo.w))) } }
    func fitPage() { if let s = editor?.pages.sheets.first { zoom(Double(min((contentSize.width - 30) / CGFloat(s.geo.w), (contentSize.height - 24) / CGFloat(s.geo.h)))) } }
    func sized() { reflectScrolledClipView(contentView) }
    override func scrollWheel(with ev: NSEvent) {
        if ev.modifierFlags.contains(.command), ev.scrollingDeltaY != 0 { zoom(Double(magnification) * (ev.hasPreciseScrollingDeltas ? exp(Double(ev.scrollingDeltaY) * 0.006) : (ev.scrollingDeltaY > 0 ? 1.1 : 1 / 1.1))); return }
        super.scrollWheel(with: ev)
    }
}
/// Листы уже окна стоят посередине
final class CenterClip: NSClipView {
    override func constrainBoundsRect(_ b: NSRect) -> NSRect {
        var r = super.constrainBoundsRect(b)
        if let d = documentView, d.frame.width < r.width { r.origin.x = (d.frame.width - r.width) / 2 }
        return r
    }
}
