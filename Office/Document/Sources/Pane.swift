// Окошко текста: набор, Enter, Tab и удаление с учётом списков и таблиц.
import AppKit

extension NSTextView {
    /// Столбец текста: само окошко шире него на правое поле
    var body: NSRect { NSRect(x: frame.minX, y: frame.minY, width: textContainer?.size.width ?? frame.width, height: frame.height) }
}

final class TextPane: NSTextView {
    override var textContainerOrigin: NSPoint { .zero }
    /// Система рисует только в пределах столбца. Часть таблицы, вышедшая на поле, дорисовывается здесь
    override func draw(_ r: NSRect) {
        super.draw(r)
        if CapBox.any { capTail(r) }
        guard let c = textContainer, let l = layoutManager, c.size.width < bounds.width - 0.5 else { return }
        let edge = NSRect(x: c.size.width, y: 0, width: bounds.width - c.size.width, height: bounds.height).intersection(r)
        guard !edge.isEmpty else { return }
        let g = l.glyphRange(for: c)
        guard g.length > 0 else { return }
        NSGraphicsContext.saveGraphicsState()
        NSBezierPath(rect: edge).addClip()
        l.drawBackground(forGlyphRange: g, at: .zero); l.drawGlyphs(forGlyphRange: g, at: .zero)
        NSGraphicsContext.restoreGraphicsState()
    }
    /// Если рисуется только низ буквицы, её строка в этот кусок не попадает — буква дорисовывается отдельно
    private func capTail(_ r: NSRect) {
        guard let l = layoutManager, let c = textContainer, let s = textStorage, r.minY > 0 else { return }
        let up = NSRect(x: 0, y: max(0, r.minY - 260), width: bounds.width, height: min(260, r.minY)), g = l.glyphRange(forBoundingRect: up, in: c)
        guard g.length > 0 else { return }
        s.enumerateAttribute(.dxCap, in: l.characterRange(forGlyphRange: g, actualGlyphRange: nil)) { v, q, _ in
            guard v is CapBox else { return }
            let k = l.glyphRange(forCharacterRange: q, actualCharacterRange: nil)
            guard k.length > 0, l.lineFragmentRect(forGlyphAt: k.location, effectiveRange: nil).maxY < r.minY else { return }
            l.drawGlyphs(forGlyphRange: k, at: .zero)
        }
    }
    override func setNeedsDisplay(_ r: NSRect, avoidAdditionalLayout f: Bool) {
        var q = r
        // Буквица свисает ниже своей строки: перерисовывается вместе с ней
        if CapBox.any { let up = min(260, r.minY); q.origin.y -= up; q.size.height += up }
        if let w = textContainer?.size.width, r.maxX >= w - 2, bounds.maxX > r.maxX { q.size.width = bounds.maxX - r.minX }
        super.setNeedsDisplay(q, avoidAdditionalLayout: f)
    }
    weak var editor: Editor?
    weak var box: TBox?                                // окошко таблицы, стоящей отдельно
    var level = 0.0, seated = ""                        // слой и место надписи
    var walls = ""                                     // какое обтекание сейчас стоит в этом столбце

    func setup(_ e: Editor) {
        editor = e
        delegate = e
        isRichText = true; importsGraphics = false; allowsUndo = false          // отмену ведёт Undo.swift
        drawsBackground = false; isVerticallyResizable = false; isHorizontallyResizable = false
        textContainerInset = .zero; insertionPointColor = .black
        usesFontPanel = false; usesRuler = false; usesFindBar = false
        smartInsertDeleteEnabled = false; isAutomaticLinkDetectionEnabled = false; isAutomaticDataDetectionEnabled = false
        isAutomaticQuoteSubstitutionEnabled = Habit.flag("quotes", true); isAutomaticDashSubstitutionEnabled = Habit.flag("dashes", true)
        isAutomaticSpellingCorrectionEnabled = Habit.flag("fixes", false); isContinuousSpellCheckingEnabled = Habit.flag("spell", true)
        isGrammarCheckingEnabled = false; isAutomaticTextReplacementEnabled = false
        linkTextAttributes = [:]
        selectedTextAttributes = [.backgroundColor: PageLayout.band]
        appearance = NSAppearance(named: .aqua)
    }

    // MARK: Клавиши

    override func insertNewline(_ s: Any?) {
        guard let e = editor else { return }
        e.dropLead()
        if e.leaveList() || e.leavePlain() { return }
        super.insertNewline(s)
        e.startedParagraph()
        e.numberTyped()
    }
    override func insertTab(_ s: Any?) { if editor?.tab(1) != true { super.insertTab(s) } }
    override func insertBacktab(_ s: Any?) { if editor?.tab(-1) != true { super.insertBacktab(s) } }
    override func insertLineBreak(_ s: Any?) { insertText("\u{2028}", replacementRange: selectedRange()) }
    // Выбранный маркер стирается и заменяется набором, как любая буква
    override func insertText(_ s: Any, replacementRange r: NSRange) {
        if let e = editor, !e.own { e.dropLead(); e.toText(typed: true) }
        super.insertText(s, replacementRange: r)
    }
    override func deleteForward(_ s: Any?) {
        editor?.toText(typed: true)
        if editor?.dropLead() == true, selectedRange().length == 0 { return }
        super.deleteForward(s)
    }
    // Стрелка влево в начале пункта выбирает его маркер, следующая уходит дальше
    override func moveLeft(_ s: Any?) { if !stepOnMark() { super.moveLeft(s) } }
    override func moveRight(_ s: Any?) {
        if let e = editor, e.onlyMark { take(selectedRange(), nil); return }
        super.moveRight(s)
    }
    override func moveLeftAndModifySelection(_ s: Any?) { if !stepOnMark() { keepingLead { super.moveLeftAndModifySelection(s) } } }
    override func moveRightAndModifySelection(_ s: Any?) { keepingLead { super.moveRightAndModifySelection(s) } }
    override func moveDownAndModifySelection(_ s: Any?) { keepingLead { super.moveDownAndModifySelection(s) } }
    override func moveUpAndModifySelection(_ s: Any?) { keepingLead { super.moveUpAndModifySelection(s) } }
    private func stepOnMark() -> Bool {
        guard let e = editor, selectedRange().length == 0, !e.onlyMark, e.marked(selectedRange().location) else { return false }
        take(selectedRange(), selectedRange().location)
        return true
    }
    private func keepingLead(_ f: () -> Void) {
        let was = editor?.leadOn
        f()
        if let k = was, selectedRange().location == k { take(selectedRange(), k) }
    }
    override func selectAll(_ s: Any?) { super.selectAll(s); wholeMark() }
    /// Абзац выбран целиком — значит, и с маркером
    private func wholeMark() { let r = selectedRange(); if r.length > 0, editor?.marked(r.location) == true { take(r, r.location) } }
    private var taking = false
    /// Выделение вместе с маркером абзаца lead или без него
    func take(_ r: NSRange, _ lead: Int?, still: Bool = false) {
        taking = true
        editor?.lead = lead
        setSelectedRange(r, affinity: .downstream, stillSelecting: still)
        taking = false
        if !still { editor?.update() }
    }
    override func setSelectedRanges(_ r: [NSValue], affinity a: NSSelectionAffinity, stillSelecting s: Bool) {
        if !taking { editor?.lead = nil }
        super.setSelectedRanges(r, affinity: a, stillSelecting: s)
    }
    override func deleteBackward(_ s: Any?) {
        editor?.toText(typed: true)
        if editor?.dropLead() == true, selectedRange().length == 0 { return }
        if editor?.backspace() != true { super.deleteBackward(s) }
    }
    // Esc в надписи выбирает её целиком
    override func cancelOperation(_ s: Any?) { if editor?.head != nil { editor?.closeHead() } else if box?.isNote == true, let n = editor?.noteSpot { editor?.pick(n.box.uid) } }

    override func shouldChangeText(in r: NSRange, replacementString s: String?) -> Bool {
        editor?.enter(self)
        // При записи исправлений ничего не стирается: текст только помечается убранным
        if let e = editor, !e.own, e.tracking, let t = s, r.length > 0, !hasMarkedText(), undoManager?.isUndoing != true, undoManager?.isRedoing != true { e.strike(r, t, self); return false }
        if let e = editor, !e.own, !e.allows(r, s, self) { return false }
        guard super.shouldChangeText(in: r, replacementString: s) else { return false }
        editor?.willChange(r, s)
        return true
    }

    // MARK: Буфер

    override func copy(_ s: Any?) {
        if let e = editor, e.onlyMark { e.copyMark(); return }
        super.copy(s); editor?.keepClip()
    }
    override func validateUserInterfaceItem(_ i: NSValidatedUserInterfaceItem) -> Bool {
        if editor?.onlyMark == true, i.action == #selector(NSText.copy(_:)) || i.action == #selector(NSText.cut(_:)) { return true }
        return super.validateUserInterfaceItem(i)
    }
    override func cut(_ s: Any?) {
        if editor?.onlyMark == true { copy(s); editor?.dropLead(); return }
        guard selectedRange().length > 0 else { return }
        copy(s); insertText("", replacementRange: selectedRange())
    }
    override func paste(_ s: Any?) { editor?.dropLead(); editor?.paste(plain: false) }
    override func pasteAsPlainText(_ s: Any?) { editor?.dropLead(); editor?.paste(plain: true) }
    override func pasteAsRichText(_ s: Any?) { editor?.dropLead(); editor?.paste(plain: false) }
    override var readablePasteboardTypes: [NSPasteboard.PasteboardType] { [.rtf, .string, .png, .tiff, .fileURL] }
    override func performDragOperation(_ d: NSDraggingInfo) -> Bool {
        let u = d.draggingPasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []
        if !u.isEmpty, let e = editor {
            setSelectedRange(NSRange(location: characterIndexForInsertion(at: convert(d.draggingLocation, from: nil)), length: 0))
            var done = false
            for f in u { if let x = try? Data(contentsOf: f), e.insertPicture(x, f.pathExtension) { done = true } }
            return done
        }
        if let e = editor, let t = d.draggingPasteboard.string(forType: .string), t.hasPrefix(IconInsert.prefix) {
            setSelectedRange(NSRange(location: characterIndexForInsertion(at: convert(d.draggingLocation, from: nil)), length: 0))
            return IconInsert.add(t, to: e, at: d.draggingLocation)
        }
        return super.performDragOperation(d)
    }

    // MARK: Мышь

    override func mouseDown(with ev: NSEvent) {
        guard let e = editor else { return }
        if e.head != nil, e.head?.pane !== self { e.closeHead() }
        // Формула на листе — объект: внутрь неё курсор не ставится
        if let b = box, b.isNote, let s = e.pages.spots.first(where: { $0.box.note === b }), s.box.math != nil { e.pressed(s.box.uid, ev); return }
        // Рисунок за текстом выбирается там, где нет букв
        if e.head == nil, box == nil, let b = e.pages.behind(ev.locationInWindow), !onLetter(ev.locationInWindow) { e.pressed(b.box.uid, ev); return }
        e.unpick()
        let i = characterIndexForInsertion(at: convert(ev.locationInWindow, from: nil))
        // Рисунок выбирается щелчком, двойной открывает его правку
        if let s = textStorage, ev.clickCount < 3, !ev.modifierFlags.contains(.shift), let m = layoutManager, let c = textContainer {
            let p = convert(ev.locationInWindow, from: nil)
            for k in [i, i - 1] where k >= 0 && k < s.length && (s.at(.dxObj, k) as OBox?).map({ $0.drawing != nil || $0.formula }) == true {
                let g = m.glyphRange(forCharacterRange: NSRange(location: k, length: 1), actualCharacterRange: nil)
                if m.boundingRect(forGlyphRange: g, in: c).contains(p) {
                    window?.makeFirstResponder(self); setSelectedRange(NSRange(location: k, length: 1))
                    if e.formula != nil { e.toText(typed: true); if ev.clickCount == 2 { DispatchQueue.main.async { e.editFormula() } } else if ev.clickCount == 1 { pullFormula(ev) }; return }
                    e.openTab("picture")
                    if ev.clickCount == 2, let o: OBox = s.at(.dxObj, k), o.picture != nil || o.chart { e.adjustPicture() } else if ev.clickCount == 1 { pull(ev) }
                    return
                }
            }
            // ⌘-щелчок открывает ссылку
            if ev.clickCount == 1, ev.modifierFlags.contains(.command), let l = (s.at(.dxIn, min(i, s.length - 1)) as InPath?)?.link { e.follow(l); return }
            // Нажал и потянул — выделяется сразу. На уже выделенном и с ⌃⌥⇧ работает система: перенос текста, меню, столбцы
            let r = selectedRange(), held = !mark(ev.locationInWindow, i).hit && r.length > 0 && NSLocationInRange(i, r)
            if ev.clickCount == 1, !held, ev.modifierFlags.intersection([.control, .option]).isEmpty { track(ev, from: i); return }
        }
        if e.led { e.toText() }
        super.mouseDown(with: ev)
        if ev.clickCount > 2 { wholeMark() }
        e.toText()
    }
    /// Потянули рисунок из строки — он выходит из неё и становится объектом на листе
    private func pull(_ ev: NSEvent) {
        guard let w = window, let e = editor, e.home, !e.state.pic.locked else { return }
        while let x = w.nextEvent(matching: [.leftMouseDragged, .leftMouseUp]) {
            if x.type == .leftMouseUp { return }
            if hypot(x.locationInWindow.x - ev.locationInWindow.x, x.locationInWindow.y - ev.locationInWindow.y) < 5 { continue }
            let c = e.pictureSpot().map { s -> NSPoint in let r = e.pages.convert(s.rect, from: s.view); return NSPoint(x: r.midX, y: r.midY) }
            if e.fromLine() != nil { e.frame.move(ev, from: c) }
            return
        }
    }
    /// Формулу из строки — так же. В колонтитуле и внутри надписи объектов нет: там она встаёт слева, посередине или справа
    private func pullFormula(_ ev: NSEvent) {
        guard let w = window, let e = editor else { return }
        if !e.home { e.slideFormula(ev); return }
        while let x = w.nextEvent(matching: [.leftMouseDragged, .leftMouseUp]) {
            if x.type == .leftMouseUp { return }
            if hypot(x.locationInWindow.x - ev.locationInWindow.x, x.locationInWindow.y - ev.locationInWindow.y) < 5 { continue }
            let c = e.formulaSpot.map { s -> NSPoint in let r = e.pages.convert(s.rect, from: s.view); return NSPoint(x: r.midX, y: r.midY) }
            if e.mathFromLine() != nil { e.frame.move(ev, from: c) }
            return
        }
    }
    private func onLetter(_ p: NSPoint) -> Bool {
        guard let l = layoutManager, let c = textContainer, l.numberOfGlyphs > 0 else { return false }
        let q = convert(p, from: nil), g = l.glyphIndex(for: q, in: c)
        return l.boundingRect(forGlyphRange: NSRange(location: g, length: 1), in: c).contains(q)
    }
    /// Выделение мышью от места нажатия: через листы, с прокруткой у края окна
    func track(_ ev: NSEvent, from a: Int) {
        guard let w = window, let e = editor else { return }
        if e.led { e.toText() }
        if w.firstResponder !== self { w.makeFirstResponder(self) }
        if hasMarkedText() { unmarkText() }
        // Маркер списка выбирается щелчком по нему и попадает в выделение, если его задели
        let on = mark(ev.locationInWindow, a)
        var end = a, drag: NSEvent? = nil, r = NSRange(location: a, length: 0), lead: Int? = on.hit ? a : nil
        take(r, lead)
        NSEvent.startPeriodicEvents(afterDelay: 0.1, withPeriod: 0.05)
        while let x = w.nextEvent(matching: [.leftMouseDragged, .leftMouseUp, .periodic]) {
            if x.type == .leftMouseUp { break }
            if x.type == .leftMouseDragged { drag = x }
            guard let d = drag else { continue }
            let moved = superview?.autoscroll(with: d) ?? false
            if x.type == .periodic, !moved { continue }
            let k = e.head == nil && box == nil ? e.pages.spot(d.locationInWindow) : near(d.locationInWindow)
            let now = mark(d.locationInWindow, k).before, low = min(a, k)
            var touch = k < a ? now : on.before
            if k == a { touch = on.hit || on.before != now }
            let q = e.stretch(a, k), l: Int? = q.location != low ? q.location : (touch ? low : nil)
            if k == end, l == lead { continue }
            end = k; r = q; lead = l
            take(r, lead, still: true)
        }
        NSEvent.stopPeriodicEvents()
        if r.length > 0 || lead != nil { take(r, lead) } else { e.update() }
        e.toText()
    }
    /// Указатель левее текста пункта (before) или прямо на его маркере (hit)
    private func mark(_ p: NSPoint, _ i: Int) -> (before: Bool, hit: Bool) {
        guard let l = layoutManager as? PageLayout, let s = textStorage, i < s.length, s.par(i).location == i, let b = l.markBox(i), let v = l.view(i) else { return (before: false, hit: false) }
        let q = v.convert(p, from: nil)
        return (before: q.x < b.maxX, hit: b.insetBy(dx: -4, dy: 0).contains(q))
    }
    /// Ближайшее место в тексте, даже если указатель за краем окошка
    func near(_ p: NSPoint) -> Int {
        let q = convert(p, from: nil), b = bounds
        return characterIndexForInsertion(at: NSPoint(x: min(max(q.x, b.minX + 1), b.maxX - 1), y: min(max(q.y, b.minY + 1), b.maxY - 1)))
    }
    // Пока в руке перо, указатель ставит лист для рисования
    override func cursorUpdate(with ev: NSEvent) { if editor?.tool == nil { super.cursorUpdate(with: ev) } }
    override func resetCursorRects() { if editor?.tool == nil { super.resetCursorRects() } }
    override func mouseMoved(with ev: NSEvent) {
        if editor?.tool != nil { return }
        if let c = editor?.frame.cursor(at: ev.locationInWindow) { c.set(); return }
        editor?.hover(self, ev.locationInWindow)
        super.mouseMoved(with: ev)
    }
    override func menu(for ev: NSEvent) -> NSMenu? {
        if let e = editor, let b = box, b.isNote, let s = e.pages.spots.first(where: { $0.box.note === b }), s.box.math != nil { e.pick(s.box.uid); return e.pictureMenu() }
        let m = super.menu(for: ev) ?? NSMenu()
        // Системные пункты про шрифт и направление письма здесь ни к чему: этим занимается лента
        for i in m.items.reversed() where i.submenu != nil && i.submenu!.items.contains(where: { $0.action == #selector(NSFontManager.orderFrontFontPanel(_:)) || $0.action == #selector(NSTextView.changeLayoutOrientation(_:)) || $0.action == #selector(NSResponder.makeBaseWritingDirectionNatural(_:)) }) { m.removeItem(i) }
        guard let e = editor else { return m }
        m.addItem(.separator())
        if e.formula != nil { m.addItem(ActionItem(T("Изменить формулу…")) { e.editFormula() }) }
        m.addItem(ActionItem(T("Ссылка…"), key: "k") { e.editLink() })
        return m
    }
    override func becomeFirstResponder() -> Bool {
        let r = super.becomeFirstResponder()
        if r { editor?.focused(self) }
        return r
    }
}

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
