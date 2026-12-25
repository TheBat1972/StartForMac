// Таблица как объект на листе: её можно тащить, а текст её обтекает. Внутри — обычная таблица со своим окошком текста.
// В файле это таблица с w:tblpPr, привязанная к следующему абзацу, — так же хранит её Word.
import AppKit

/// Прописные вместо строчных в окошке таблицы: та же подмена, что и на листах
final class Caps: NSObject, NSLayoutManagerDelegate {
    func layoutManager(_ l: NSLayoutManager, shouldUseTemporaryAttributes a: [NSAttributedString.Key: Any] = [:], forDrawingToScreen on: Bool, atCharacterIndex i: Int, effectiveRange r: NSRangePointer?) -> [NSAttributedString.Key: Any]? { (l as? PageLayout)?.mild(a) ?? a }
    func layoutManager(_ l: NSLayoutManager, shouldGenerateGlyphs g: UnsafePointer<CGGlyph>, properties p: UnsafePointer<NSLayoutManager.GlyphProperty>, characterIndexes c: UnsafePointer<Int>, font f: NSFont, forGlyphRange r: NSRange) -> Int {
        PagesView.glyphs(l, g, p, c, f, r)
    }
}

/// Таблица, вынутая из текста: своя строка, своя раскладка и своё окошко
final class TBox {
    let story: Story, layout = PageLayout()
    private let box = NSTextContainer(size: NSSize(width: 100, height: 100000)), caps = Caps()
    private var made: TextPane?
    private(set) var size = NSSize(width: 100, height: 20)
    var table: DTable? { isNote ? nil : story.store.path(0).cells.first?.table }
    // Текст внутри фигуры, а не таблица
    let isNote: Bool
    var wide = 100.0, stamp = 0, grown = false, now = CGSize.zero          // ширина строк; сколько раз правили; текст перерос фигуру; размер фигуры на экране

    init?(_ b: Book, _ part: String, _ tbl: XNode, _ room: Double) {
        let t = tbl.copy()
        for k in ["tblpPr", "tblOverlap", "tblInd", "jc"] { t.first("tblPr")?.remove(k) }
        isNote = false
        story = Story(b, part, XNode("w:body", [], [t]), room: room)
        guard story.store.path(0).cell != nil else { return nil }
        // Абзац после таблицы нужен формату, но на листе его не видно
        let s = story.store, end = NSRange(location: s.length - 1, length: 1)
        s.addAttributes([.dxPara: XBox(W("pPr", nil, [], [W("spacing", nil, [("before", "0"), ("after", "0"), ("line", "20"), ("lineRule", "exact")])])), .dxRun: XBox(W("rPr", nil, [], [W("sz", "2")]))], range: end)
        story.dress(end)
        wire()
    }
    /// Текст надписи: рисунки и таблицы внутри него идут строкой
    init(note c: XNode, _ b: Book, _ part: String) {
        isNote = true
        story = Story(b, part, XNode("w:body", [], c.kids), room: 150, flat: true)
        wire()
    }
    private func wire() {
        layout.delegate = caps; layout.usesFontLeading = true; layout.allowsNonContiguousLayout = false
        box.lineFragmentPadding = 0; box.widthTracksTextView = false; box.heightTracksTextView = false
        layout.addTextContainer(box)
        story.store.addLayoutManager(layout)
        fit()
    }
    func pane(_ e: Editor) -> TextPane {
        if let p = made { return p }
        let p = TextPane(frame: NSRect(origin: .zero, size: size), textContainer: box)
        p.box = self
        p.setup(e)
        e.watch(story.store)
        made = p
        return p
    }
    /// Размер по содержимому. true — изменился
    @discardableResult func fit() -> Bool {
        let w = isNote ? wide : (table?.widths.reduce(0, +) ?? 100) + 3
        if abs(Double(box.size.width) - w) > 0.1 { box.size = NSSize(width: w, height: 100000); story.room = w }
        layout.ensureLayout(for: box)
        if isNote {
            let z = NSSize(width: w, height: Double(max(10, layout.usedRect(for: box).maxY)) + 1)
            defer { size = z }
            return abs(z.width - size.width) > 0.1 || abs(z.height - size.height) > 0.1
        }
        let g = layout.glyphIndexForCharacter(at: story.store.length - 1)
        let h = g < layout.numberOfGlyphs ? layout.lineFragmentRect(forGlyphAt: g, effectiveRange: nil).minY : layout.usedRect(for: box).height
        let z = NSSize(width: w, height: Double(max(10, h)) + 1)
        defer { size = z }
        return abs(z.width - size.width) > 0.1 || abs(z.height - size.height) > 0.1
    }
    func draw(at p: NSPoint) {
        let g = layout.glyphRange(for: box), was = layout.signs
        layout.signs = false
        layout.drawBackground(forGlyphRange: g, at: p); layout.drawGlyphs(forGlyphRange: g, at: p)
        layout.signs = was
    }
    /// Таблица для файла. nil вместо места — обычная, в строке
    func node(_ p: Place?) -> [XNode] {
        Writer(story.store).write().filter { $0.local == "tbl" }.map { n in
            guard let q = p else { return n }
            let t = n.copy(), pr = t.first("tblPr") ?? W("tblPr")
            if t.first("tblPr") == nil { t.kids.insert(pr, at: 0) }
            q.writeTable(pr)
            return t
        }
    }
}

extension Place {
    static func readTable(_ t: XNode) -> Place {
        var p = Place()
        guard let a = t.first("tblPr")?.first("tblpPr") else { return p }
        p.left = a.tw("leftFromText") ?? 0; p.right = a.tw("rightFromText") ?? 0; p.top = a.tw("topFromText") ?? 0; p.bottom = a.tw("bottomFromText") ?? 0
        func rel(_ k: String?, _ text: String, _ other: String) -> String { switch k { case "text": return text; case "margin", "page": return k!; default: return other } }
        p.hRel = rel(a["w:horzAnchor"], "column", "column"); p.vRel = rel(a["w:vertAnchor"], "paragraph", "margin")
        p.x = a.tw("tblpX") ?? 0; p.y = a.tw("tblpY") ?? 0
        p.hAlign = a["w:tblpXSpec"]; p.vAlign = a["w:tblpYSpec"].flatMap { $0 == "inline" ? nil : $0 }
        return p
    }
    func writeTable(_ pr: XNode) {
        func tw(_ v: Double) -> String { String(Int((v * 20).rounded())) }
        var a = [("leftFromText", tw(max(0, left))), ("rightFromText", tw(max(0, right))), ("topFromText", tw(max(0, top))), ("bottomFromText", tw(max(0, bottom)))]
        a.append(("vertAnchor", moves ? "text" : (vRel == "margin" ? "margin" : "page")))
        a.append(("horzAnchor", hRel == "page" ? "page" : (hRel == "margin" ? "margin" : "text")))
        if let h = hAlign { a.append(("tblpXSpec", h)) } else { a.append(("tblpX", tw(x))) }
        // Ноль Word читает как «место не задано»
        if let v = vAlign { a.append(("tblpYSpec", v)) } else { a.append(("tblpY", Int((y * 20).rounded()) == 0 ? "1" : tw(y))) }
        pr.set(W("tblpPr", nil, a), "tblpPr", Order.table)
        pr.set(W("tblOverlap", "never"), "tblOverlap", Order.table)
    }
}

extension Editor {
    /// Курсор в обычном тексте, не в колонтитуле и не в отдельной таблице
    var home: Bool { head == nil && last?.box == nil }
    /// Возвращает работу в основной текст
    func goHome() { if last?.box != nil { last = trunk ?? pages.sheets.first?.views.first } }
    /// Правка идёт в этом окошке, даже если курсор был в другом: так бывает при отмене
    func enter(_ p: TextPane) { if head == nil, p.box !== last?.box { last = p } }
    /// Действие над основным текстом, после которого курсор остаётся где был
    func inMain(_ f: () -> Void) {
        let was = last
        goHome()
        f()
        if was?.box != nil { last = was }
    }
    private var isle: FSpot? { last?.box.flatMap { b in pages.spots.first { $0.box.table === b } } }
    /// Таблица на листе, с которой работают: выбранная целиком или та, где курсор
    var tableSpot: FSpot? { if let s = spot { return s.box.table != nil ? s : nil }; return head == nil ? isle : nil }

    /// Внешняя таблица из основного текста, где стоит этот знак
    func outer(_ i: Int) -> DTable? { (scene.store.path(i).list.first as? DCell)?.table }
    /// Таблица, за которую сейчас можно взяться: под мышью или с курсором
    func grip() -> (rect: NSRect, uid: Int?, table: DTable?)? {
        guard head == nil, let all = pages else { return nil }
        func at(_ s: FSpot) -> (rect: NSRect, uid: Int?, table: DTable?)? {
            guard all.sheets.indices.contains(s.sheet) else { return nil }
            let f = all.sheets[s.sheet].frame
            return (rect: s.rect.offsetBy(dx: f.minX, dy: f.minY), uid: s.box.uid, table: s.box.table?.table)
        }
        if let b = hoverBox, let s = all.spots.first(where: { $0.box.table === b }) { return at(s) }
        if let t = hoverTable, let r = place(of: t) { return (rect: r, uid: nil, table: t) }
        if let s = isle { return at(s) }
        guard home, let t = outer(sel.location), let r = place(of: t) else { return nil }
        return (rect: r, uid: nil, table: t)
    }
    func hover(_ p: TextPane, _ at: NSPoint) {
        guard head == nil else { return }
        let i = p.near(at)
        let b = p.box, t = b == nil ? outer(min(i, scene.store.length - 1)) : nil
        if b !== hoverBox || t !== hoverTable { hoverBox = b; hoverTable = t; frame.placeSoon() }
    }
    /// Где на листах видна таблица из текста: та её часть, что на первой странице
    private func place(of t: DTable) -> NSRect? {
        let l = pages.layout, s = scene.store
        var whole: NSRange?
        s.enumerateAttribute(.dxPath, in: NSRange(location: 0, length: s.length)) { v, q, _ in if (v as? BPath)?.cells.first?.table === t { whole = whole.map { NSUnionRange($0, q) } ?? q } }
        guard let w = whole, w.length > 0 else { return nil }
        let g = l.glyphRange(forCharacterRange: w, actualCharacterRange: nil)
        guard g.length > 0, let c = l.textContainer(forGlyphAt: g.location, effectiveRange: nil), let v = c.textView else { return nil }
        let part = NSIntersectionRange(g, l.glyphRange(for: c))
        guard part.length > 0 else { return nil }
        let a = l.lineFragmentRect(forGlyphAt: part.location, effectiveRange: nil), z = l.lineFragmentRect(forGlyphAt: NSMaxRange(part) - 1, effectiveRange: nil)
        var r = NSRect(x: CGFloat(t.inset(Double(c.size.width))), y: a.minY, width: CGFloat(t.widths.reduce(0, +)), height: max(8, z.maxY - a.minY))
        // Рамки и отступы ячеек точнее знает сама раскладка
        if let k = (s.at(.paragraphStyle, w.location) as NSParagraphStyle?)?.textBlocks.first {
            let first = l.glyphRange(forCharacterRange: cellRange(s, w.location, t), actualCharacterRange: nil), q = l.boundsRect(for: k, glyphRange: first)
            if q.height > 1 { r.size.height += r.minY - q.minY; r.origin.y = q.minY; r.origin.x = q.minX }
        }
        return pages.convert(r, from: v)
    }
    private func cellRange(_ s: NSTextStorage, _ i: Int, _ t: DTable) -> NSRange {
        let c = s.path(i).cells.first
        var b = i
        while b < s.length, s.path(b).cells.first === c { b = NSMaxRange(s.par(b)) }
        return NSRange(location: i, length: max(1, b - i))
    }

    // MARK: Из текста и обратно

    /// Таблица выходит из текста и становится объектом на листе в том же месте
    @discardableResult func tableFromLine(_ t0: DTable? = nil) -> Int? {
        goHome()
        guard head == nil, let t = t0 ?? outer(sel.location), let at = place(of: t), let r = range(of: t) else { NSSound.beep(); return nil }
        guard let tbl = Writer(scene.store).write(r).first(where: { $0.local == "tbl" }), let b = TBox(book, scene.part, tbl, scene.room) else { NSSound.beep(); return nil }
        if Double(b.size.height) > book.tall {
            let a = NSAlert()
            a.messageText = T("Таблица длиннее страницы")
            a.informativeText = T("Такая таблица идёт вместе с текстом и переходит со страницы на страницу. Перетаскивать можно таблицу, которая помещается на одном листе.")
            if let w = pane?.window { a.beginSheetModal(for: w) } else { a.runModal() }
            return nil
        }
        let i = pages.sheets.indices.min { abs(pages.sheets[$0].frame.midY - at.minY) < abs(pages.sheets[$1].frame.midY - at.minY) } ?? 0
        let sheet = pages.sheets.firstIndex { $0.frame.contains(NSPoint(x: $0.frame.midX, y: at.minY + 1)) } ?? i, f = pages.sheets[sheet].frame
        var p = Place()
        p.top = 6; p.bottom = 6
        let new = FBox(b, p), u = undo
        u?.beginUndoGrouping()
        // Сначала новое место, потом удаление прежнего: если что-то не прошло, таблица не теряется
        attachBox(new, min(NSMaxRange(r), scene.store.length - 1))
        guard pages.spots.contains(where: { $0.box.uid == new.uid }) else { u?.endUndoGrouping(); NSSound.beep(); return nil }
        guard replace(r, NSAttributedString(), "Перемещение таблицы") else {
            if let s = pages.spots.first(where: { $0.box.uid == new.uid }) { detachBox(s) }
            u?.endUndoGrouping(); NSSound.beep(); return nil
        }
        if let s = pages.spots.first(where: { $0.box.uid == new.uid }) { land("Перемещение таблицы", s, sheet: sheet, rect: NSRect(origin: NSPoint(x: at.minX - f.minX, y: at.minY - f.minY), size: b.size), angle: 0) }
        u?.endUndoGrouping()
        hoverTable = nil; hoverBox = nil
        pick(new.uid)
        return new.uid
    }
    /// Таблица снова идёт строкой в тексте
    func tableToLine(_ s: FSpot, caret: Bool = false) {
        guard let t = s.box.table, let n = t.node(nil).first else { return }
        let keep = caret ? t.pane(self).selectedRange().location : 0
        let m = Reader(book, scene.part, room: scene.room).read(XNode("w:body", [], [n]))
        if m.length > 1 { m.deleteCharacters(in: NSRange(location: m.length - 1, length: 1)) }          // абзац после таблицы уже есть в тексте
        let u = undo
        u?.beginUndoGrouping()
        picked = nil
        goHome()
        // Таблица встаёт в текст и только потом убирается с листа
        let at = scene.store.par(s.par).location
        guard replace(NSRange(location: at, length: 0), m, "Таблица в тексте") else { u?.endUndoGrouping(); NSSound.beep(); return }
        if let q = pages.spots.first(where: { $0.box.uid == s.box.uid }) { detachBox(q) }
        u?.endUndoGrouping()
        focusText()
        pane?.setSelectedRange(NSRange(location: min(at + keep, scene.store.length - 1), length: 0))
        update()
    }
    func tableWrap(_ on: Bool) {
        if let s = tableSpot { if !on { tableToLine(s) } } else if on { tableFromLine() }
    }
    /// Таблица выросла больше листа: целиком она уже не помещается и возвращается в текст
    func overgrown(_ b: TBox) {
        guard head == nil, Double(b.size.height) > book.tall, let s = pages.spots.first(where: { $0.box.table === b }) else { return }
        tableToLine(s, caret: true)
    }
    func tableMoves(_ on: Bool) { guard let s = tableSpot else { return }; moveMode(s, on, "Привязка таблицы") }
    func tableGap(_ v: Double) { guard let s = tableSpot else { return }; setFloat("Расстояние до текста", s) { _, p in p.left = v; p.right = v; p.top = v; p.bottom = v } }
    /// Щелчок по ручке: вся таблица выделена
    func takeTable(_ t: DTable) {
        goHome()
        guard let r = range(of: t) else { return }
        focusText()
        pane?.setSelectedRange(NSRange(location: r.location, length: max(0, r.length - 1)))
        openTab("table")
    }
    /// Общая ширина: столбцы меняются вместе, пропорции прежние
    func tableWidth(_ v: Double, _ uid: Int?, _ t: DTable?) {
        if let k = uid, let b = pages.spots.first(where: { $0.box.uid == k })?.box.table { picked = nil; last = b.pane(self); if let x = b.table { scaleTable(x, v) }; b.fit(); pages.flowAll(); focusText() } else if let x = t {
            goHome()
            scaleTable(x, v)
            focusText()
        }
    }
}
