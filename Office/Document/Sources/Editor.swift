// Состояние открытого документа и всё, что с ним можно сделать.
import AppKit
import SwiftUI
import UniformTypeIdentifiers
import ImageIO

/// Что стоит под курсором — для ленты
struct TextState: Equatable {
    var font = "", size = "", bold = false, italic = false, under = false, strike = false, vert = "", align = "left", style = "", list = "", level = 0
    var line = 240.0, rule = "auto", before = 0.0, after = 0.0, link = false, table = false, picture = false, box = CGSize.zero, pic = PicState()
    var figure = ""                                    // выбрана фигура: shape, line, note или диаграмма chart
    var note: NoteState?                               // внутри есть текст
    var math = false                                   // выбрана формула, стоящая на листе
    var apart = false, stay = false, gap = 0.0         // таблица стоит отдельно; остаётся на странице; расстояние до текста
}

/// Выбранный рисунок — для ленты
struct PicState: Equatable { var wrap = Wrap.inline, moves = true, locked = false, angle = 0.0, gap = 0.0, behind = false }

final class Editor: NSObject, ObservableObject, NSTextViewDelegate, NSTextStorageDelegate {
    let book: Book
    private(set) var scene: Story
    private(set) var pages: PagesView!
    weak var document: WDoc?
    weak var scroll: PageScroll?
    var lastSection: XNode?                         // свойства последнего раздела: в файле они стоят в конце

    @Published private(set) var state = TextState()
    @Published var tab = "home"
    /// Перо, ластик или лассо в руке. nil — обычная работа с текстом
    @Published var tool: String? { didSet { if tool != oldValue { if tool != nil { closeHead(); unpick() }; pages.syncDesk() } } }
    @Published var many: Set<Int> = [] { didSet { if many != oldValue { DispatchQueue.main.async { [weak self] in self?.group.sync() } } } }      // несколько объектов, выбранных лассо
    @Published var inkTick = 0
    private(set) lazy var group = InkGroup(self)
    var styling: [Int: [InkTrace]] = [:], stylist: DispatchWorkItem?              // новый вид линий: виден сразу, записывается, когда ползунок отпустили
    var led = false                                 // вкладку «Таблица» или «Рисунок» открыла программа, а не пользователь
    @Published var zoom = Habit.number("zoom", 1.25) { didSet { Habit.set("zoom", zoom) } }
    @Published private(set) var page = 1
    @Published private(set) var total = 1
    @Published private(set) var words = 0
    // Рецензирование
    @Published var tracking = false                // исправления записываются
    @Published var reviewMode = ReviewMode.all
    @Published var side = false                    // список справа открыт
    @Published var drafting = false                // пишется новое примечание
    @Published var focus: String?                  // выбранное примечание
    @Published var remarks: [Remark] = []
    @Published var changes: [Edit] = []
    var reviewing = false, bulk = false
    var edits = 0, editedAt = Date()               // счётчик правок: по нему видно, что копия на случай сбоя устарела
    private var typed: NSRange?                    // только что набранное с клавиатуры
    @Published var blanks = 0                      // сколько пустых страниц
    @Published private(set) var savedAt: Date?
    @Published private(set) var stylesTick = 0
    @Published var signs = false { didSet { pages.layout.signs = signs; pages.sheets.forEach { $0.views.forEach { $0.needsDisplay = true } } } }
    @Published var rulers = Habit.flag("rulers", true) { didSet { Habit.set("rulers", rulers) } }
    weak var rulerH: RulerView?, rulerV: RulerView?
    @Published var outline = Habit.flag("outline", false)          // список заголовков слева
    @Published var heads: [Place2] = []
    @Published var headNow: Int?                    // раздел, где стоит курсор
    @Published var tabKind = "left"                 // какую табуляцию ставит щелчок по линейке
    private(set) lazy var frame = PicFrame(self)
    @Published var picked: Int?                     // рисунок на листе, выбранный мышью
    // Отмена: копии текстов до правки, шаг, к которому ещё добавляются буквы, и то, что возвращено сейчас
    // Ключ — сам объект, а не его содержимое: иначе после первой же буквы копия не находится
    let mirrors = NSMapTable<NSTextStorage, NSMutableAttributedString>(keyOptions: [.weakMemory, .objectPointerPersonality], valueOptions: .strongMemory)
    var open: Step?, undone: [Step] = [], restoring = false
    private var lost: [FBox] = [], lostAt = 0      // рисунки абзацев, чьи концы сейчас удаляются
    @Published private(set) var head: HeadEdit?
    @Published var painter: XNode?                  // «Формат по образцу»: ждёт, куда применить

    weak var last: TextPane?                        // где курсор: столбец листа или таблица, стоящая отдельно
    weak var trunk: TextPane?                       // последний столбец основного текста
    weak var hoverTable: DTable?, hoverBox: TBox?   // таблица под мышью
    var own = false                                 // правит сама программа: проверки набора не нужны
    private var touched: NSRange?, deep = false

    init(_ p: Pack) {
        book = Book(p)
        let body = p.tree(p.main)?.first("body") ?? XNode("w:body")
        lastSection = body.first("sectPr")
        book.tall = Editor.tall(Geo(body.first("sectPr")))
        scene = Story(book, p.main, body, room: Geo(body.first("sectPr")).width)
        super.init()
        pages = PagesView(self)
        watch(scene.store)
        listen()
        tracking = trackingInFile
        reviewSoon()
    }

    // MARK: Где курсор

    /// Лист с курсором мог исчезнуть, когда текст стал короче: его окошко уже ни к чему не подключено, и правка через него терялась бы
    var pane: TextPane? {
        if let h = head { return h.pane }
        for p in [last, trunk] { if let v = p, v.layoutManager != nil { return v } }
        return pages?.sheets.first?.views.first
    }
    var now: Story { head?.scene ?? last?.box?.story ?? scene }
    var store: NSTextStorage { now.store }
    var sel: NSRange { if wholeNote, let n = pane?.textStorage?.length { return NSRange(location: 0, length: max(0, n - 1)) }; return pane?.selectedRange() ?? NSRange(location: 0, length: 0) }
    var undo: UndoManager? { document?.undoManager }
    func focused(_ p: TextPane) { if head == nil { last = p; if p.box == nil { trunk = p } }; picked = nil; many = []; update() }
    /// Начало пункта, у которого выбран и маркер. Маркера в тексте нет, поэтому он помнится отдельно
    var lead: Int? { didSet { if lead != oldValue { (pane?.layoutManager as? PageLayout)?.lead = lead } } }
    func marked(_ i: Int) -> Bool { let m: Mark? = store.at(.dxMark, i); return m != nil && store.par(i).location == i }
    var leadOn: Int? { if let a = lead, sel.location == a, marked(a) { return a }; return nil }
    var onlyMark: Bool { leadOn != nil && sel.length == 0 }
    /// Пункты, чьи маркеры выбраны: первый — если его задели, остальные — если выделение прошло через них
    private var chosenMarks: [NSRange] {
        let r = sel
        var out: [NSRange] = []
        if let a = leadOn { out.append(store.par(a)) }
        if r.length > 0 { for p in store.pars(r) where p.location > r.location && p.location < NSMaxRange(r) && marked(p.location) { out.append(p) } }
        return out
    }
    /// Перед удалением или заменой выбранного: пункт теряет маркер. false — маркер не выбран или абзац уходит целиком
    @discardableResult func dropLead() -> Bool {
        guard let a = leadOn else { return false }
        let r = sel
        lead = nil
        var places = [a]
        if r.length > 0 {
            let b = store.par(NSMaxRange(r)).location
            if b == NSMaxRange(r) { return false }
            if b != a, marked(b) { places.append(b) }
        }
        for p in places { noList(NSRange(location: p, length: 0)) }
        pane?.setSelectedRange(r)
        return true
    }
    func copyMark() {
        guard let a = leadOn, let m: Mark = store.at(.dxMark, a) else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(m.text, forType: .string)
    }
    /// Вид, записанный в самом уровне списка, в Word сильнее вида отдельного маркера. Чтобы поменялся только выбранный,
    /// это свойство убирается из уровня, а остальным пунктам передаётся прежнее значение
    private func freeLevels(_ chosen: [NSRange], _ name: String, _ f: (XNode) -> Void) -> [(NSRange, [XNode])] {
        guard head == nil, !chosen.isEmpty, let tree = book.pack.tree(book.numberPart) else { return [] }
        let probe = XNode("w:rPr")
        f(probe)
        let keys = Set(probe.kids.map { $0.local })
        var levels: [(node: XNode, old: [XNode])] = []
        for p in chosen {
            let l = now.look(p.location)
            guard let n = l.num, let v = book.level(n, l.level), !levels.contains(where: { $0.node === v }) else { continue }
            let bullet = v.first("numFmt")?.val == "bullet"
            let old = (v.first("rPr")?.kids ?? []).filter { keys.contains($0.local) && !(bullet && $0.local == "rFonts") }
            if !old.isEmpty { levels.append((node: v, old: old)) }
        }
        guard !levels.isEmpty else { return [] }
        let skip = Set(chosen.map { $0.location })
        var rest: [(NSRange, [XNode])] = []
        for p in store.pars(NSRange(location: 0, length: store.length)) where !skip.contains(p.location) && marked(p.location) {
            let l = now.look(p.location)
            guard let n = l.num, let v = book.level(n, l.level), let k = levels.first(where: { $0.node === v }) else { continue }
            rest.append((NSRange(location: NSMaxRange(p) - 1, length: 1), k.old))
        }
        // Дерево заменяется копией: место уровня в ней то же самое
        func clean(_ from: XNode, _ to: XNode, _ depth: Int) {
            for (i, x) in from.kids.enumerated() {
                if let k = levels.first(where: { $0.node === x }) { for o in k.old { to.kids[i].first("rPr")?.remove(o.local) } } else if depth > 0 { clean(x, to.kids[i], depth - 1) }
            }
        }
        book.pack.edit(book.numberPart) { t in clean(tree, t, 2) }
        book.load()
        outside(name) { e in e.swapNumbers(tree, name) }
        return rest
    }
    private func swapNumbers(_ t: XNode, _ name: String) {
        guard let was = book.pack.tree(book.numberPart) else { return }
        book.pack.put(book.numberPart, t)
        book.load()
        now.settle()
        outside(name) { e in e.swapNumbers(was, name) }
    }
    /// Выделение от места до места. Вышло за ячейку — ячейки берутся целиком
    func stretch(_ a: Int, _ b: Int) -> NSRange {
        var from = min(a, b), to = max(a, b)
        let x = store.path(from).cell, y = store.path(min(to, store.length - 1)).cell
        if x !== y {
            if let c = x, let q = range(of: c) { from = min(from, q.location) }
            if let c = y, let q = range(of: c) { to = max(to, NSMaxRange(q) - 1) }
        }
        return NSRange(location: from, length: to - from)
    }
    var speaking = false                            // текст пишет диктовка
    func undoManager(for view: NSTextView) -> UndoManager? { head?.pane === view ? head?.undo : undo }

    // MARK: Правка

    /// Правка оформления: шрифты, абзацы
    func change(_ r: NSRange, _ name: String, _ f: (NSTextStorage) -> Void) {
        guard let p = pane, r.length > 0 else { return }
        let was = own
        own = true; defer { own = was }
        guard p.shouldChangeText(in: r, replacementString: nil) else { return }
        store.beginEditing(); f(store); store.endEditing()
        p.didChangeText()
        p.undoManager?.setActionName(T(name))
    }
    /// false — правка не прошла, текст прежний
    @discardableResult func replace(_ r: NSRange, _ t: NSAttributedString, _ name: String) -> Bool {
        guard let p = pane else { return false }
        let was = own
        own = true; defer { own = was }
        guard p.shouldChangeText(in: r, replacementString: t.string) else { return false }
        store.replaceCharacters(in: r, with: t)
        if t.length > 0 { now.dress(NSRange(location: r.location, length: t.length)) }          // на новом месте вид может быть другим
        deep = true
        p.didChangeText()
        p.undoManager?.setActionName(T(name))
        return true
    }
    /// Правка того, что лежит вне текста: стили, поля страницы
    func outside(_ name: String, _ back: @escaping (Editor) -> Void) {
        open = nil; edits += 1; editedAt = Date()
        undo?.registerUndo(withTarget: self) { back($0) }
        undo?.setActionName(T(name))
        document?.updateChangeCount(.changeDone)
    }

    func willChange(_ r: NSRange, _ s: String?) {
        if s == nil || s!.contains("\n") || (r.length > 0 && (store.string as NSString).substring(with: r).contains("\n")) { deep = true }
        let back = pane?.undoManager?.isUndoing == true || pane?.undoManager?.isRedoing == true
        if s != nil, !own, !back { lost = atRisk(r); lostAt = r.location }
    }
    func textStorage(_ s: NSTextStorage, didProcessEditing m: NSTextStorageEditActions, range r: NSRange, changeInLength d: Int) {
        if s === scene.store { pages?.sectionsChanged() }
        record(s, r, d)
        if restoring { return }
        guard m.contains(.editedCharacters), s === store else { return }
        touched = touched.map { NSUnionRange($0, r) } ?? r
        if !own { typed = typed.map { NSUnionRange($0, r) } ?? r }
        if !changes.isEmpty || !remarks.isEmpty { reviewSoon() }
    }
    func textDidChange(_ n: Notification) { if let p = n.object as? TextPane { enter(p) }; tidy(); update(); recount(); pages.markSoon(); pages.linesChanged() }

    /// После правки: в абзаце всё оформление одно, номера списков и страницы пересчитаны
    private func tidy() {
        if bulk { touched = nil; return }
        let back = pane?.undoManager?.isUndoing == true || pane?.undoManager?.isRedoing == true
        if let t = typed, pane?.hasMarkedText() != true { typed = nil; if !back { entered(t) } }
        if let t = touched { mathNear(t) }
        if let t = touched, !back {
            touched = nil
            for p in store.pars(NSRange(location: min(t.location, max(0, store.length - 1)), length: min(t.length, max(0, store.length - t.location)))) where p.length > 0 {
                let para: XBox = Editor.freed(store.at(.dxPara, p.location) ?? XBox.para, p.length), path = store.path(p.location)
                var bad = false
                store.enumerateAttributes(in: p) { a, _, stop in
                    if a[.dxRun] == nil || (a[.dxPara] as? XBox) !== para || !((a[.dxPath] as? BPath)?.isEqual(path) ?? false) { bad = true; stop.pointee = true }
                }
                if !bad { continue }
                change(p, "Набор") { s in
                    var gaps: [NSRange] = []
                    s.enumerateAttribute(.dxRun, in: p) { v, r, _ in if v == nil { gaps.append(r) } }
                    for g in gaps { s.addAttribute(.dxRun, value: (s.at(.dxRun, g.location - 1) as XBox?) ?? XBox.run, range: g) }
                    s.addAttributes([.dxPara: para, .dxPath: path], range: p)
                    self.now.dress(p)
                }
            }
        }
        touched = nil
        if !lost.isEmpty { let l = lost; lost = []; if !back { rescue(l, lostAt) } }
        if deep { deep = false; now.settle(); if home { pages.sectionsChanged(); pages.flowAll(); pages.headsChanged() } } else if home {
            // Строка таблицы, перенесённая между листами, пересчитывается системой по частям и рассыпается: таблица раскладывается целиком
            if let t = store.path(store.par(sel.location).location).cells.first?.table, let r = range(of: t) { pages.layout.invalidateLayout(forCharacterRange: r, actualCharacterRange: nil) }
            pages.settleFloats()
        }
        if home { pages.endsSoon() }
        if head == nil, let b = last?.box, b.fit() {
            pages.flowAll()
            if Double(b.size.height) > book.tall { DispatchQueue.main.async { [weak self] in self?.overgrown(b) } }
        }
        head?.fit()
        touched = nil
    }

    /// Рядом с формулой набрали или стёрли: одна в абзаце она стоит посередине, с текстом — в строке. Абзац после неё её вид не перенимает
    private func mathNear(_ t: NSRange) {
        guard store.length > 0, pane?.hasMarkedText() != true else { return }
        let r = NSRange(location: min(max(0, t.location - 1), store.length - 1), length: 0), end = min(store.length, NSMaxRange(t) + 1)
        let l = store.pars(NSRange(location: r.location, length: end - r.location))
        guard let a = l.first, let b = l.last else { return }
        let all = NSUnionRange(a, b)
        var any = false
        store.enumerateAttribute(.attachment, in: all) { v, _, stop in if v is MathArt { any = true; stop.pointee = true } }
        guard any else { return }
        now.dress(all)
        // Следующие буквы набираются с видом своего абзаца, а не формулы
        if let p = pane, sel.length == 0, sel.location < store.length, let st: NSParagraphStyle = store.at(.paragraphStyle, store.par(sel.location).location) { p.typingAttributes[.paragraphStyle] = st }
    }

    /// Много правок подряд: всё пересчитывается один раз, в конце
    func endBulk() { bulk = false; touched = NSRange(location: 0, length: store.length); deep = true; tidy(); update(); recount() }
    /// Следующие буквы набираются с видом той, что перед курсором
    func freshTyping() {
        guard let p = pane, sel.length == 0, sel.location > 0, (store.string as NSString).character(at: sel.location - 1) != 10 else { return }
        p.typingAttributes = clean(store.attributes(at: sel.location - 1, effectiveRange: nil))
    }

    // MARK: Состояние для ленты

    func textViewDidChangeSelection(_ n: Notification) {
        if let p = painter, sel.length > 0, NSEvent.pressedMouseButtons == 0 { painter = nil; run("Формат по образцу") { n in n.kids = p.copy().kids } }
        update()
    }
    func textView(_ v: NSTextView, willChangeSelectionFromCharacterRange o: NSRange, toCharacterRange n: NSRange) -> NSRange {
        // За последний конец абзаца курсор не заходит, а из отдельной таблицы не выходит
        let end = max(0, (v.textStorage?.length ?? store.length) - ((v as? TextPane)?.box?.isNote != false ? 1 : 2))
        return NSRange(location: min(n.location, end), length: max(0, min(NSMaxRange(n), end) - min(n.location, end)))
    }
    func textView(_ v: NSTextView, shouldChangeTypingAttributes o: [String: Any], toAttributes n: [NSAttributedString.Key: Any]) -> [NSAttributedString.Key: Any] { clean(n) }
    /// Набранное после рисунка, метки или ссылки не становится их частью
    private func clean(_ a: [NSAttributedString.Key: Any]) -> [NSAttributedString.Key: Any] {
        var a = a
        for k in [NSAttributedString.Key.dxMarks, .dxObj, .attachment, .dxSrc, .dxBreak, .dxFloat] { a[k] = nil }
        if let p = a[.dxIn] as? InPath {
            let next = (store.at(.dxIn, sel.location) as InPath?)?.list ?? []
            // Чужая правка на новый текст не распространяется, своя продолжается
            let keep = p.list.filter { b in !b.gone && (b.added ? tracking && b.by == Review.me : next.contains { $0 === b }) }
            a[.dxIn] = keep.isEmpty ? nil : InPath(keep)
        }
        if let x = a[.dxRun] as? XBox, let c = Review.bare(x.node) { a[.dxRun] = XBox(c) }
        return a
    }
    var typing: [NSAttributedString.Key: Any] {
        guard let p = pane else { return [:] }
        if onlyMark { return store.attributes(at: NSMaxRange(store.par(sel.location)) - 1, effectiveRange: nil) }
        return sel.length > 0 ? store.attributes(at: sel.location, effectiveRange: nil) : p.typingAttributes
    }
    func update() {
        guard pages != nil, store.length > 0 else { return }
        measured()
        let i = min(sel.location, store.length - 1), par = store.par(i), a = typing
        let pPr = (store.at(.dxPara, par.location) as XBox?)?.node, cell = store.path(par.location).cell.map { CellLook($0, book) }
        let l = book.para(pPr, cell)
        var r = book.run((a[.dxRun] as? XBox)?.node, book.base(pPr, cell))
        if onlyMark, let n = l.num { r.add(book.level(n, l.level)?.first("rPr"), book) }
        var s = TextState()
        s.font = r.font; s.size = String(format: "%g", r.size); s.bold = r.bold; s.italic = r.italic; s.under = r.under != nil; s.strike = r.strike; s.vert = r.vert ?? ""
        if let o = formula, let z = Formula.size(o.node) { s.size = String(format: "%g", z) }
        s.align = l.align == "both" ? "both" : (l.align == "start" ? "left" : (l.align == "end" ? "right" : l.align)); s.style = l.style ?? ""
        if let k = formulaSide(par.location) { s.align = k }
        if let n = l.num, let v = book.level(n, l.level) { s.list = v.first("numFmt")?.val == "bullet" ? "bullet" : "number"; s.level = l.level }
        s.line = l.line; s.rule = l.rule; s.before = l.before; s.after = l.after
        s.link = (store.at(.dxIn, i) as InPath?)?.link != nil
        s.table = store.path(par.location).cell != nil
        if let f = aim, f.box.table == nil {
            let p = f.place
            s.picture = !f.box.ink; s.box = f.rect.size
            if let t = f.box.note { s.note = NoteState(turn: f.box.look.turn, hold: f.box.look.hold, auto: f.box.look.auto || t.grown) }
            if f.box.chart { s.figure = "chart" }
            if f.box.shape { s.figure = Geometry.openShapes.contains(Figure.wsp(f.box.node)?.at("spPr/prstGeom")?["prst"] ?? "") ? "line" : (Figure.wsp(f.box.node)?.first("cNvSpPr")?.flag("txBox") == true ? "note" : "shape") }
            s.pic = PicState(wrap: p.wrap, moves: p.moves, locked: p.locked, angle: p.angle, gap: max(p.left, p.right, p.top, p.bottom), behind: p.behind)
            if let m = f.box.math { s.math = true; s.note = nil; if let z = Formula.size(m) { s.size = String(format: "%g", z) } }
            s.align = p.hRel == "margin" ? p.hAlign ?? "" : ""
        } else if picked == nil, let o = pictureBox {
            s.picture = true; s.box = Art.size(o.node) ?? .zero
            if o.chart { s.figure = "chart" }
            s.pic.locked = Place.isLocked(o.node); s.pic.angle = (o.node.descend("xfrm")?.dbl("rot") ?? 0) / 60000
        }
        s.apart = head == nil && last?.box?.isNote == false
        if let q = tableSpot { s.apart = true; s.table = true; s.stay = !q.place.moves; s.gap = max(q.place.left, q.place.right, q.place.top, q.place.bottom) }
        if s != state { state = s }
        outlineHere()
        if side, !drafting, let r = remarks.first(where: { NSLocationInRange(sel.location, $0.range) }), focus != r.id { focus = r.id; reviewSoon() }
        // Вкладку здесь менять нельзя: посреди команды выбор на миг пропадает. Это делают openTab и toText
        if head == nil, let v = last, v.box != nil, let sh = v.superview as? Sheet { if page != sh.index + 1 { page = sh.index + 1 } } else if head == nil, let v = last ?? pane, let sh = v.superview as? Sheet {
            // Лист, на котором стоит курсор, а не тот, где он был раньше
            let g = pages.layout.glyphIndexForCharacter(at: i)
            let c = g < pages.layout.numberOfGlyphs ? pages.layout.textContainer(forGlyphAt: g, effectiveRange: nil) : nil
            let k = pages.sheets.first { x in x.views.contains { $0.textContainer === c } } ?? sh
            if page != k.index + 1 { page = k.index + 1 }
        }
    }
    /// Выбран объект целиком — открывается его вкладка
    func openTab(_ t: String) { if t == "draw", tab == t { return }; led = true; if tab != t { tab = t } }
    /// Работа вернулась к тексту. typed — уже набирают: тогда всегда «Главная».
    /// После простого щелчка вкладка, открытая пользователем, остаётся, пока он в той же таблице
    func toText(typed: Bool = false) {
        if tab == "draw" { if led { led = false; tab = "home" }; return }
        guard tab == "table" || tab == "picture" else { return }
        if typed || led || !(tab == "table" ? state.table : state.picture) { led = false; tab = "home" }
    }
    private var waiting: DispatchWorkItem?
    func recount() {
        waiting?.cancel()
        let w = DispatchWorkItem { [weak self] in
            guard let e = self else { return }
            var n = 0
            let t = e.scene.store.string
            t.enumerateSubstrings(in: t.startIndex..., options: [.byWords, .substringNotRequired]) { _, _, _, _ in n += 1 }
            for b in e.pages.spots { if let t = b.box.isle?.story.store.string { t.enumerateSubstrings(in: t.startIndex..., options: [.byWords, .substringNotRequired]) { _, _, _, _ in n += 1 } } }
            if e.words != n { e.words = n }
            e.outlineNow()
        }
        waiting = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6, execute: w)
    }
    func queueRefresh() { DispatchQueue.main.async { [weak self] in guard let e = self else { return }; if e.total != e.pages.sheets.count { e.total = e.pages.sheets.count; e.pages.countChanged() } } }
    func scrolled() { measured() }
    /// Линейки перерисовываются вслед за курсором, прокруткой и масштабом
    func measured() { rulerH?.needsDisplay = true; rulerV?.needsDisplay = true; frame.placeSoon() }
    func noteSaved() {
        open = nil                                  // набранное после сохранения — уже новый шаг
        let t = Date()
        withAnimation(.easeOut(duration: 0.2)) { savedAt = t }
        DispatchQueue.main.asyncAfter(deadline: .now() + 10) { [weak self] in guard let e = self, e.savedAt == t else { return }; withAnimation(.easeIn(duration: 0.5)) { e.savedAt = nil } }
    }

    // MARK: Буквы

    func run(_ name: String, _ f: @escaping (XNode) -> Void) {
        guard let p = pane else { return }
        let r = sel
        var known: [ObjectIdentifier: XBox] = [:]
        func new(_ b: XBox) -> XBox {
            if let k = known[ObjectIdentifier(b)] { return k }
            let n = b.node.copy(); f(n)
            if tracking, r.length > 0 { noteLook(n, b.node, para: false) }
            let x = XBox(n); known[ObjectIdentifier(b)] = x
            return x
        }
        let chosen = chosenMarks, was = leadOn
        if r.length == 0, chosen.isEmpty {
            // Ничего не выбрано: настройка для того, что сейчас наберут
            var a = p.typingAttributes
            let b = new(a[.dxRun] as? XBox ?? XBox.run), par = store.par(r.location)
            let pPr = (store.at(.dxPara, par.location) as XBox?)?.node, cell = store.path(par.location).cell.map { CellLook($0, book) }
            var v = book.run(b.node, book.base(pPr, cell)).attributes(auto: .black)
            for k in NSAttributedString.Key.dxKeep + [.paragraphStyle] { if let x = a[k] { v[k] = x } }
            v[.dxRun] = b
            if par.length == 1 { change(par, name) { s in s.addAttribute(.dxRun, value: b, range: par); self.now.dress(par) } }
            a = v
            p.typingAttributes = a
            update()
            return
        }
        // Вид маркера записан в конце абзаца. Меняется ровно то, что подсвечено: невыбранный маркер остаётся прежним
        let hit = Set(chosen.map { $0.location })
        var parts: [NSRange] = []
        if r.length > 0 {
            for p in store.pars(r) {
                var q = NSIntersectionRange(p, r)
                if NSMaxRange(q) == NSMaxRange(p), marked(p.location), !hit.contains(p.location) { q.length -= 1 }
                if q.length > 0 { parts.append(q) }
            }
        }
        for p in chosen where NSMaxRange(r) < NSMaxRange(p) { parts.append(NSRange(location: NSMaxRange(p) - 1, length: 1)) }
        guard let one = parts.first else { return }
        let rest = freeLevels(chosen, name, f)
        let all = (parts + rest.map { $0.0 }).reduce(one) { NSUnionRange($0, $1) }
        change(all, name) { s in
            var jobs: [(NSRange, XBox)] = []
            for part in parts { s.enumerateAttribute(.dxRun, in: part) { v, q, _ in jobs.append((q, new(v as? XBox ?? XBox.run))) } }
            for (q, old) in rest {
                let n = (s.at(.dxRun, q.location) as XBox?)?.node.copy() ?? XNode("w:rPr")
                for x in old { n.set(x.copy(), x.local, Order.run) }
                jobs.append((q, XBox(n)))
            }
            for (q, b) in jobs { s.addAttribute(.dxRun, value: b, range: q) }
            self.now.dress(all)
        }
        if let k = was { p.take(r, k) }
        update()
    }
    private func put(_ n: XNode, _ x: XNode?, _ local: String) { n.set(x, local, Order.run) }
    func flag(_ k: String, _ on: Bool, _ name: String) { run(name) { n in self.put(n, on ? W(k) : W(k, "0"), k); self.put(n, on ? W(k + "Cs") : W(k + "Cs", "0"), k + "Cs") } }
    func bold() { flag("b", !state.bold, "Полужирный") }
    func italic() { flag("i", !state.italic, "Курсив") }
    func under(_ k: String?) { run("Подчёркнутый") { n in self.put(n, W("u", k ?? "none"), "u") } }
    func strike() { let on = !state.strike; run("Зачёркнутый") { n in self.put(n, on ? W("strike") : W("strike", "0"), "strike") } }
    func vert(_ k: String) { let on = state.vert != k; run(k == "superscript" ? "Надстрочный" : "Подстрочный") { n in self.put(n, on ? W("vertAlign", k) : W("vertAlign", "baseline"), "vertAlign") } }
    func font(_ f: String) {
        run("Шрифт") { n in
            let x = f.hasPrefix("+") ? W("rFonts", nil, [("asciiTheme", f == "+major" ? "majorHAnsi" : "minorHAnsi"), ("hAnsiTheme", f == "+major" ? "majorHAnsi" : "minorHAnsi")]) : W("rFonts", nil, [("ascii", f), ("hAnsi", f), ("cs", f)])
            self.put(n, x, "rFonts")
        }
        if !f.hasPrefix("+"), !onlyMark { Habit.set("font", f) }
    }
    static let sizes = [8.0, 9, 10, 11, 12, 14, 16, 18, 20, 22, 24, 26, 28, 36, 48, 72]
    func size(_ v: Double) {
        if let s = mathSpot, let m = s.box.math { let z = min(max(v, 1), 1000); reshape(s, Formula.resized(m, z), z, s.rect, "Размер формулы"); return }
        let s = String(Int((min(max(v, 1), 1000) * 2).rounded())), r = sel, math = formula != nil, u = undo
        u?.beginUndoGrouping(); defer { u?.endUndoGrouping() }
        run("Размер шрифта") { n in self.put(n, W("sz", s), "sz"); self.put(n, W("szCs", s), "szCs") }
        sizeFormulas(min(max(v, 1), 1000), r)
        if !math, !onlyMark, !state.table, state.style == book.normal { Habit.set("size", v) }
    }
    func grow(_ d: Int) {
        let v = Double(state.size) ?? 11
        size(d > 0 ? Editor.sizes.first { $0 > v + 0.01 } ?? v + 10 : Editor.sizes.last { $0 < v - 0.01 } ?? max(1, v - 1))
    }
    private static let themes = ["bg1": "background1", "tx1": "text1", "bg2": "background2", "tx2": "text2"]
    /// Цвет в записи Word: точный код и, если он из темы, ссылка на неё
    func colorAttrs(_ c: ColorSpec, _ key: String, _ prefix: String) -> [(String, String)] {
        var a = [(key, book.rgb(c).hex)]
        if case .theme(let n, let m, let o) = c {
            a.append((prefix, Editor.themes[n] ?? n))
            if o > 0 { a.append((prefix.replacingOccurrences(of: "Color", with: "") + "Tint", String(format: "%02X", m * 255 / 100))) } else if m != 100 { a.append((prefix.replacingOccurrences(of: "Color", with: "") + "Shade", String(format: "%02X", m * 255 / 100))) }
        }
        return a
    }
    func color(_ c: ColorSpec?) { let x = c.map { W("color", nil, colorAttrs($0, "val", "themeColor")) } ?? W("color", "auto"); run("Цвет текста") { n in self.put(n, x, "color") } }
    func marker(_ c: ColorSpec?) {
        run("Выделение цветом") { n in
            n.remove("shd")
            guard let c = c else { self.put(n, nil, "highlight"); return }
            let h = self.book.rgb(c).hex
            if let k = RunLook.marker.first(where: { $0.value == h })?.key { self.put(n, W("highlight", k), "highlight") }
            else { self.put(n, nil, "highlight"); self.put(n, W("shd", "clear", [("color", "auto"), ("fill", h)]), "shd") }
        }
    }
    func plainText() { run("Убрать форматирование") { n in n.kids.removeAll { !["lang", "noProof"].contains($0.local) } } }
    enum Case { case upper, lower, title, sentence }
    func change(case k: Case) {
        if sel.length == 0 { pane?.selectWord(nil) }
        let r = sel
        guard r.length > 0 else { return }
        let m = NSMutableAttributedString(attributedString: store.attributedSubstring(from: r)), t = m.string
        var o: String
        switch k {
        case .upper: o = t.uppercased()
        case .lower: o = t.lowercased()
        case .title: o = t.capitalized
        case .sentence:
            o = ""; var first = true
            for c in t.lowercased() { if first, c.isLetter { o += c.uppercased(); first = false } else { o.append(c) }; if ".!?\n".contains(c) { first = true } }
        }
        guard (o as NSString).length == (t as NSString).length else { return }
        // Меняются только буквы: оформление каждой остаётся
        m.enumerateAttributes(in: NSRange(location: 0, length: m.length), options: .reverse) { a, q, _ in m.replaceCharacters(in: q, with: NSAttributedString(string: (o as NSString).substring(with: q), attributes: a)) }
        replace(r, m, "Регистр")
        pane?.setSelectedRange(r)
    }
    func copyFormat() { painter = painter == nil ? ((typing[.dxRun] as? XBox)?.node ?? XNode("w:rPr")) : nil }

    // MARK: Абзацы

    func para(_ name: String, _ r0: NSRange? = nil, _ f: @escaping (XNode, NSRange) -> Void) {
        let list = store.pars(r0 ?? sel)
        guard let a = list.first, let b = list.last else { return }
        let all = NSUnionRange(a, b)
        change(all, name) { s in
            for p in list {
                let n = (s.at(.dxPara, p.location) as XBox?)?.node.copy() ?? XNode("w:pPr"), was = n.copy()
                f(n, p)
                if self.tracking, name != "Набор", !name.hasPrefix("Удаление") { self.noteLook(n, was, para: true) }
                s.addAttribute(.dxPara, value: XBox(n), range: p)
            }
            // Соседей тоже: интервал между абзацами одного стиля зависит от обоих
            self.now.dress(NSRange(location: max(0, all.location - 1), length: min(s.length, NSMaxRange(all) + 1) - max(0, all.location - 1)))
        }
        // Следующие буквы набираются уже по-новому
        if sel.length == 0, let p = pane, sel.location < store.length {
            var t = clean(store.attributes(at: max(sel.location - 1, store.par(sel.location).location), effectiveRange: nil))
            if let r = p.typingAttributes[.dxRun] { t[.dxRun] = r }
            p.typingAttributes = t
        }
        update()
    }
    private func set(_ n: XNode, _ x: XNode?, _ local: String) { n.set(x, local, Order.para) }
    /// Дописывает атрибуты к имеющемуся элементу, не теряя остальных
    private func mix(_ n: XNode, _ local: String, _ a: [(String, String?)]) {
        let x = n.first(local)?.copy() ?? W(local)
        for (k, v) in a { x["w:" + k] = v }
        set(n, x.attrs.isEmpty ? nil : x, local)
    }
    /// Формула, одна в абзаце: её сторона записана в ней самой, выравнивание абзаца Word для неё не читает. nil — такой формулы здесь нет
    func formulaSide(_ i: Int) -> String? {
        guard store.length > 0 else { return nil }
        let p = store.par(min(i, store.length - 1))
        guard p.length == 2, let o: OBox = store.at(.dxObj, p.location), o.formula else { return nil }
        let k = o.node.first("oMathParaPr")?.first("jc")?["m:val"] ?? "center"
        return k == "left" || k == "right" ? k : "center"
    }
    private func sideFormula(_ p: NSRange, _ k: String) {
        guard formulaSide(p.location) != nil, let o: OBox = store.at(.dxObj, p.location) else { return }
        let n = Formula.alone(o.node) ? o.node.copy() : XNode("m:oMathPara", [(k: "xmlns:m", v: OMML.ns)], [o.node.copy()])
        let side = k == "left" || k == "right" ? k : "center"
        n.remove("oMathParaPr")
        n.kids.insert(XNode("m:oMathParaPr", [], [XNode("m:jc", [(k: "m:val", v: side)])]), at: 0)
        store.addAttribute(.dxObj, value: OBox(n), range: NSRange(location: p.location, length: 1))
    }
    func align(_ k: String) {
        if mathSpot != nil { alignPicture(k == "both" ? "center" : k); return }
        let one = formula != nil
        para("Выравнивание") { n, p in
            self.set(n, W("jc", k), "jc")
            self.sideFormula(p, k)
        }
        if one { frame.placeSoon() }
    }
    func style(_ id: String) {
        if book.styles[id]?["w:type"] == "character" { run("Стиль") { n in self.put(n, W("rStyle", id), "rStyle") }; return }
        para("Стиль") { n, _ in
            self.set(n, id == self.book.normal ? nil : W("pStyle", id), "pStyle")
            // Своё оформление абзаца уступает стилю, а список и границы разделов остаются
            for k in ["spacing", "ind", "jc", "outlineLvl", "contextualSpacing", "keepNext", "keepLines", "shd", "pBdr"] { n.remove(k) }
        }
    }
    func spacing(line v: Double) { para("Междустрочный интервал") { n, _ in self.mix(n, "spacing", [("line", String(Int(v))), ("lineRule", "auto")]) } }
    func gaps(before b: Double?, after a: Double?) {
        para("Интервалы абзаца") { n, _ in
            if let b = b { self.mix(n, "spacing", [("before", String(Int(b * 20))), ("beforeAutospacing", nil)]) }
            if let a = a { self.mix(n, "spacing", [("after", String(Int(a * 20))), ("afterAutospacing", nil)]) }
        }
    }
    func indent(_ d: Int) {
        if state.list != "" { level(d); return }
        // Формула стоит у одной из сторон: сначала она переходит к соседней, и только слева у неё есть отступ
        if let k = formulaSide(sel.location), k != "left" {
            if d < 0 { align(k == "right" ? "center" : "left") } else if k == "center" { align("right") }
            return
        }
        para("Отступ") { n, p in
            let l = self.now.look(p.location), v = max(0, l.left + Double(d) * self.book.tabStep)
            self.mix(n, "ind", [("left", String(Int(v * 20))), ("start", nil)])
        }
    }
    func indents(left: Double?, right: Double?, first: Double?) {
        para("Отступ") { n, _ in
            if let v = left { self.mix(n, "ind", [("left", String(Int(v * 20))), ("start", nil)]) }
            if let v = right { self.mix(n, "ind", [("right", String(Int(v * 20))), ("end", nil)]) }
            if let v = first { self.mix(n, "ind", v < 0 ? [("hanging", String(Int(-v * 20))), ("firstLine", nil)] : [("firstLine", String(Int(v * 20))), ("hanging", nil)]) }
        }
    }
    /// Табуляция абзаца: from — где стояла, to — куда встала (nil — убрана)
    func setTab(from: Double?, to: Double?, _ kind: String, _ lead: String?) {
        para("Табуляция") { n, p in
            let t = n.first("tabs")?.copy() ?? W("tabs"), bare = n.copy()
            bare.remove("tabs")
            // Пришедшее из стиля нельзя просто стереть: оно отменяется отдельной записью
            let given = self.book.para(bare, self.store.path(p.location).cell.map { CellLook($0, self.book) }).tabs
            func drop(_ v: Double) { t.kids.removeAll { $0.local == "tab" && abs(($0.tw("pos") ?? -999) - v) < 0.6 } }
            func tw(_ v: Double) -> String { String(Int((v * 20).rounded())) }
            if let v = from { drop(v); if let g = given.first(where: { abs($0.pos - v) < 0.6 }) { t.kids.append(W("tab", "clear", [("pos", tw(g.pos))])) } }
            if let v = to { drop(v); t.kids.append(W("tab", kind, (lead.map { [("leader", $0)] } ?? []) + [("pos", tw(v))])) }
            t.kids.sort { ($0.tw("pos") ?? 0) < ($1.tw("pos") ?? 0) }
            self.set(n, t.kids.isEmpty ? nil : t, "tabs")
        }
        measured()
    }
    func clearTabs() { let l = now.look(store.par(sel.location).location).tabs; for t in l { setTab(from: t.pos, to: nil, t.kind, nil) } }

    // MARK: Переносы

    func setHyphens(_ on: Bool) {
        closeHead(); unpick()
        let main = book.pack.main
        if book.pack.related(main, "settings") == nil {
            book.pack.put("word/settings.xml", Root.w("settings"), type: Pack.ct + "settings+xml")
            book.pack.addRel(main, kind: "settings", target: "word/settings.xml")
        }
        guard let p = book.pack.related(main, "settings"), let s = book.pack.tree(p)?.copy() else { return }
        s.remove("autoHyphenation")
        if on {
            // По схеме переносы идут сразу за шагом табуляции
            let after = Set(["writeProtection", "view", "zoom", "removePersonalInformation", "removeDateAndTime", "doNotDisplayPageBoundaries", "displayBackgroundShape", "printPostScriptOverText", "printFractionalCharacterWidth", "printFormsData", "embedTrueTypeFonts", "embedSystemFonts", "saveSubsetFonts", "saveFormsData", "mirrorMargins", "alignBordersAndEdges", "bordersDoNotSurroundHeader", "bordersDoNotSurroundFooter", "gutterAtTop", "hideSpellingErrors", "hideGrammaticalErrors", "activeWritingStyle", "proofState", "formsDesign", "attachedTemplate", "linkStyles", "stylePaneFormatFilter", "stylePaneSortMethod", "documentType", "mailMerge", "revisionView", "trackRevisions", "doNotTrackMoves", "doNotTrackFormatting", "documentProtection", "autoFormatOverride", "styleLockTheme", "styleLockQFSet", "defaultTabStop"])
            s.kids.insert(W("autoHyphenation"), at: (s.kids.lastIndex { after.contains($0.local) } ?? -1) + 1)
        }
        swapParts([(part: p, tree: s)], "Переносы")
    }
    /// В этом абзаце слова не переносятся
    var solidPara: Bool { now.look(store.par(sel.location).location).solid }
    func setSolid(_ on: Bool) { para("Переносы") { n, _ in self.set(n, on ? W("suppressAutoHyphens") : W("suppressAutoHyphens", "0"), "suppressAutoHyphens") } }

    func paraShade(_ c: ColorSpec?) { para("Заливка абзаца") { n, _ in self.set(n, c.map { W("shd", "clear", [("color", "auto")] + self.colorAttrs($0, "fill", "themeFill")) }, "shd") } }
    func paraBorder(_ sides: [String]) {
        para("Границы") { n, _ in
            self.set(n, sides.isEmpty ? nil : W("pBdr", nil, [], sides.map { W($0, "single", [("sz", "6"), ("space", ["left", "right"].contains($0) ? "4" : "1"), ("color", "auto")]) }), "pBdr")
        }
    }
    func sort() {
        let list = store.pars(sel)
        if let c = cell, cells.count > 1 { let up = Habit.flag("sort.up", true); Habit.set("sort.up", !up); sortTable(c.col, "auto", up: up, head: looksHeaded(c.table)); return }
        guard list.count > 1, Set(list.map { store.path($0.location) }).count == 1, let a = list.first, let b = list.last else { NSSound.beep(); return }
        let m = NSMutableAttributedString(), up = Habit.flag("sort.up", true)
        for p in list.map({ store.attributedSubstring(from: $0) }).sorted(by: { let c = $0.string.localizedStandardCompare($1.string); return up ? c == .orderedAscending : c == .orderedDescending }) { m.append(p) }
        replace(NSUnionRange(a, b), m, "Сортировка")
        Habit.set("sort.up", !up)          // второе нажатие — в обратную сторону
        pane?.setSelectedRange(NSUnionRange(a, b))
    }

    // MARK: Списки

    static let bullets: [(text: String, font: String?)] = [("•", nil), ("–", nil), ("▪", nil), ("◦", nil), ("✓", "Arial Unicode MS"), ("➢", "Arial Unicode MS"), ("★", "Arial Unicode MS")]
    private static let deepMarks: [(fmt: String, text: String)] = (1...9).map { k in (fmt: "decimal", text: (1...k).map { "%\($0)." }.joined()) }
    static let numbers: [(title: String, marks: [(fmt: String, text: String)])] = [
        ("1.", [("decimal", "%1."), ("lowerLetter", "%2."), ("lowerRoman", "%3.")]), ("1)", [("decimal", "%1)"), ("lowerLetter", "%2)"), ("lowerRoman", "%3)")]),
        ("1.1.", deepMarks),
        ("I.", [("upperRoman", "%1."), ("upperLetter", "%2."), ("decimal", "%3.")]), ("A.", [("upperLetter", "%1."), ("decimal", "%2."), ("lowerLetter", "%3.")]),
        ("а)", [("russianLower", "%1)"), ("decimal", "%2)"), ("lowerLetter", "%3)")])]
    func bullet(_ i: Int) {
        Habit.set("list.bullet", Double(i))
        let b = Editor.bullets[i], next = [("–", nil), ("◦", nil)] as [(String, String?)]
        list(([(b.text, b.font)] + next).map { (fmt: "bullet", text: $0.0, font: $0.1) })
    }
    func number(_ i: Int) {
        Habit.set("list.number", Double(i))
        let m = Editor.numbers[i].marks
        list((0..<9).map { k -> (fmt: String, text: String, font: String?) in
            // Уровни глубже описанных повторяют их вид со своим номером
            if k < m.count { return (fmt: m[k].fmt, text: m[k].text, font: nil) }
            let x = m[k % m.count]
            return (fmt: x.fmt, text: x.text.replacingOccurrences(of: "%\(k % m.count + 1)", with: "%\(k + 1)"), font: nil)
        })
    }
    private func list(_ m: [(fmt: String, text: String, font: String?)]) {
        // Новый список считает заново, если прямо перед ним не такой же
        let first = store.par(sel.location), numbered = m[0].fmt != "bullet"
        let same = book.addList(m, fresh: false)
        let prev = first.location > 0 ? now.look(first.location - 1).num : nil
        let near = prev.flatMap { p in book.abstract(p) == book.abstract(same) ? p : nil }
        let used = numbered && near == nil && hasList(same)
        let num = near ?? (used ? book.addList(m, fresh: true) : same)
        para("Список") { n, p in
            let l = max(0, self.now.look(p.location).num == nil ? 0 : self.now.look(p.location).level)
            self.set(n, W("numPr", nil, [], [W("ilvl", String(l)), W("numId", String(num))]), "numPr")
            n.remove("ind")
        }
    }
    private func hasList(_ num: Int) -> Bool {
        let a = book.abstract(num)
        var hit = false
        store.enumerateAttribute(.dxPara, in: NSRange(location: 0, length: store.length)) { v, _, stop in
            if let k = (v as? XBox)?.node.at("numPr/numId")?.int("w:val"), book.abstract(k) == a { hit = true; stop.pointee = true }
        }
        return hit
    }
    func noList(_ at: NSRange? = nil) { para("Список", at) { n, _ in self.set(n, W("numPr", nil, [], [W("ilvl", "0"), W("numId", "0")]), "numPr"); if self.book.chain(self.book.styleID(n)).allSatisfy({ $0.at("pPr/numPr") == nil }) { n.remove("numPr") }; n.remove("ind") } }
    func toggleList(_ kind: String) { if state.list == kind { noList() } else if kind == "bullet" { bullet(min(Editor.bullets.count - 1, Int(Habit.number("list.bullet", 0)))) } else { number(min(Editor.numbers.count - 1, Int(Habit.number("list.number", 0)))) } }
    func level(_ d: Int) {
        para("Уровень списка") { n, p in
            let l = self.now.look(p.location)
            guard let k = l.num else { return }
            self.set(n, W("numPr", nil, [], [W("ilvl", String(min(8, max(0, l.level + d)))), W("numId", String(k))]), "numPr")
            n.remove("ind")
        }
    }

    // MARK: Номер, набранный руками

    /// Начало абзаца вида «1. », «1) », «1.1 », «1.1.2. »
    private struct Typed { let gap: String, nums: [Int], dot: String, sep: String, size: Int, empty: Bool }
    private static let typedMask = try? NSRegularExpression(pattern: "^([ \\t\\x{A0}]*)([0-9]{1,3}(?:\\.[0-9]{1,3})*)([.)]?)([ \\t\\x{A0}]*)")
    private func typed(_ p: NSRange) -> Typed? {
        let t = (store.string as NSString).substring(with: p).trimmingCharacters(in: .newlines) as NSString
        guard let m = Editor.typedMask?.firstMatch(in: t as String, range: NSRange(location: 0, length: t.length)) else { return nil }
        let nums = t.substring(with: m.range(at: 2)).split(separator: ".").compactMap { Int($0) }, dot = t.substring(with: m.range(at: 3)), sep = t.substring(with: m.range(at: 4)), rest = t.substring(from: m.range.length)
        guard !nums.isEmpty, nums.count < 10, !nums.contains(0) else { return nil }
        // «5 минут» и «1.5л» — не номера
        if dot.isEmpty, nums.count == 1 || sep.isEmpty { return nil }
        if sep.isEmpty, let c = rest.first, !c.isLetter { return nil }
        return Typed(gap: t.substring(with: m.range(at: 1)), nums: nums, dot: dot, sep: sep, size: m.range.length, empty: rest.isEmpty)
    }
    /// Номер, который идёт после a на уровне из n чисел
    private static func after(_ a: [Int], _ n: Int) -> [Int]? {
        if n == a.count + 1 { return a + [1] }
        guard n > 0, n <= a.count else { return nil }
        return Array(a.prefix(n - 1)) + [a[n - 1] + 1]
    }
    /// Абзац выше тоже пронумерован обычными буквами, и этот его продолжает
    private func plainRun(_ p: NSRange, _ t: Typed) -> Bool {
        guard p.location > 0, now.look(p.location).num == nil else { return false }
        let q = store.par(p.location - 1)
        guard store.path(q.location).isEqual(store.path(p.location)), now.look(q.location).num == nil, let u = typed(q), u.dot == t.dot || u.nums.count != t.nums.count else { return false }
        return Editor.after(u.nums, t.nums.count) == t.nums
    }
    /// Настоящий список выше, который этот номер продолжает
    private func listAbove(_ p: NSRange, _ t: Typed) -> Int? {
        var at = p.location, left = 300
        while at > 0, left > 0 {
            let q = store.par(at - 1)
            at = q.location; left -= 1
            guard store.path(at).isEqual(store.path(p.location)), let m: Mark = store.at(.dxMark, at), let k = now.look(at).num else { continue }
            let s = m.text.trimmingCharacters(in: CharacterSet(charactersIn: ".) ")), a = s.split(separator: ".").compactMap { Int($0) }
            if a.isEmpty || a.map({ String($0) }).joined(separator: ".") != s { continue }          // маркер или буква
            let n = t.nums.count
            guard Editor.after(a, n) == t.nums, let v = book.level(k, n - 1), (v.first("numFmt")?.val ?? "decimal") == "decimal", let look = v.first("lvlText")?.val else { return nil }
            if n == 1 { return look == "%1" + t.dot ? k : nil }
            return (1...n).allSatisfy { look.contains("%\($0)") } ? k : nil
        }
        return nil
    }
    /// Enter после абзаца с номером, набранным руками: абзац становится пунктом настоящего списка, а новый — следующим.
    /// Делается отдельным шагом: ⌘Z возвращает набранное как было, как и в Word
    func numberTyped() {
        guard Habit.flag("autonum", true), let p = pane, sel.length == 0 else { return }
        let s = store, at = sel.location
        DispatchQueue.main.async { [weak self, weak p] in
            guard let e = self, let v = p, e.pane === v, e.store === s, e.sel.length == 0, e.sel.location == at else { return }
            e.numberNow(v)
        }
    }
    private func numberNow(_ v: TextPane) {
        let low = store.par(sel.location)
        guard low.location > 0, sel.location == low.location else { return }
        let up = store.par(low.location - 1)
        // После заголовка идёт обычный текст, номер ему не нужен
        let a: XBox? = store.at(.dxPara, up.location), b: XBox? = store.at(.dxPara, low.location)
        guard book.styleID(a?.node) == book.styleID(b?.node), let t = typed(up), !t.empty else { return }
        let listed = now.look(up.location).num != nil
        if !listed, plainRun(up, t) {
            // В тексте с номерами из обычных букв так и продолжаем
            if let n = Editor.after(t.nums, t.nums.count) { v.insertText(t.gap + n.map { String($0) }.joined(separator: ".") + t.dot + t.sep, replacementRange: sel) }
            return
        }
        let head = NSRange(location: up.location, length: t.size)
        var busy = false
        store.enumerateAttributes(in: head) { x, _, _ in if x[.dxMarks] != nil || x[.dxObj] != nil { busy = true } }
        if busy { return }
        var num = listAbove(up, t)
        if num == nil {
            // Новый список начинается с набранного номера. «1.5 кг» списком не считается
            guard !listed, t.nums.dropFirst().allSatisfy({ $0 == 1 }) else { return }
            let deep = t.nums.count > 1
            let marks = (1...9).map { k -> (fmt: String, text: String, font: String?) in
                let x = (1...k).map { "%\($0)" }.joined(separator: ".")
                return (fmt: "decimal", text: x + (t.dot == ")" ? ")" : (k == 1 || (deep && t.dot == ".") ? "." : "")), font: nil)
            }
            num = book.addList(marks, fresh: true, from: t.nums)
        }
        guard let k = num else { return }
        let u = undo, level = String(t.nums.count - 1)
        u?.beginUndoGrouping()
        if replace(head, NSAttributedString(), "Нумерация") {
            v.setSelectedRange(NSRange(location: low.location - t.size, length: 0))
            para("Нумерация", NSRange(location: up.location, length: up.length - t.size + 1)) { n, _ in
                self.set(n, W("numPr", nil, [], [W("ilvl", level), W("numId", String(k))]), "numPr")
                n.remove("ind")
            }
        }
        u?.endUndoGrouping()
    }
    /// Enter в строке, где кроме номера ничего нет, заканчивает и такую нумерацию
    func leavePlain() -> Bool {
        let p = store.par(sel.location)
        guard Habit.flag("autonum", true), sel.length == 0, let t = typed(p), t.empty, plainRun(p, t) else { return false }
        pane?.insertText("", replacementRange: NSRange(location: p.location, length: t.size))
        return true
    }

    // MARK: Клавиши в особых местах

    /// Enter в пустом пункте заканчивает список
    func leaveList() -> Bool {
        let p = store.par(sel.location)
        guard sel.length == 0, p.length == 1, now.look(p.location).num != nil else { return false }
        if now.look(p.location).level > 0 { level(-1) } else { noList() }
        return true
    }
    func startedParagraph() {
        let p = store.par(sel.location)
        guard p.location > 0 else { return }
        let up = store.par(p.location - 1), node = (store.at(.dxPara, p.location) as XBox?)?.node
        // Граница раздела остаётся только у нижней половины разделённого абзаца
        if node?.first("sectPr") != nil { para("Набор", NSRange(location: up.location, length: 0)) { n, _ in n.remove("sectPr") } }
        // Маркер верхнего пункта остаётся каким был, а не перекрашивается по последней букве
        if marked(up.location), let b: XBox = store.at(.dxRun, NSMaxRange(p) - 1), let c: XBox = store.at(.dxRun, NSMaxRange(up) - 1), b !== c {
            let t = pane?.typingAttributes
            change(NSRange(location: NSMaxRange(up) - 1, length: 1), "Набор") { s in s.addAttribute(.dxRun, value: b, range: NSRange(location: NSMaxRange(up) - 1, length: 1)); self.now.dress(up) }
            if let t = t { pane?.typingAttributes = t }
        }
        // Рисунок остаётся с тем абзацем, к которому привязан: Enter в конце не уносит его вниз
        if home {
            let low = floats(p.location), high = floats(up.location)
            if up.length > 1 ? !low.isEmpty : !high.isEmpty {
                let t = pane?.typingAttributes, keep = up.length > 1 ? up.location : p.location
                rebind(low + high.filter { h in !low.contains { $0.uid == h.uid } }, from: up.length > 1 ? p.location : up.location, to: keep)
                if let t = t { pane?.typingAttributes = t }
            }
        }
        let next = book.styles[book.styleID(node)]?.first("next")?.val
        if p.length == 1, let k = next, k != book.styleID(node), book.styles[k] != nil {
            para("Набор") { n, _ in n.kids.removeAll { $0.local != "sectPr" }; self.set(n, k == self.book.normal ? nil : W("pStyle", k), "pStyle") }
            change(p, "Набор") { s in s.addAttribute(.dxRun, value: XBox.run, range: p); self.now.dress(p) }
            pane?.typingAttributes = clean(store.attributes(at: p.location, effectiveRange: nil))
        } else if node?.first("pageBreakBefore") != nil { para("Набор") { n, _ in n.remove("pageBreakBefore") } }
        update()
    }
    func tab(_ d: Int) -> Bool {
        let p = store.par(sel.location)
        if let c = store.path(p.location).cell { step(c, d); return true }
        if state.list != "", sel.location == p.location || sel.length > 0 { level(d); return true }
        return false
    }
    /// Backspace в начале пункта сначала снимает маркер, а границу ячейки не переходит
    func backspace() -> Bool {
        let r = sel, p = store.par(r.location)
        guard r.length == 0, r.location == p.location else { return false }
        if now.look(p.location).num != nil { noList(); return true }
        if CapBox.any, backCap() { return true }
        if let k = formulaSide(r.location), k != "left" { align("left"); return true }
        return r.location > 0 && !store.path(r.location - 1).isEqual(store.path(r.location))
    }
    /// Можно ли заменить этот кусок. Таблицы не разрушаются: выбранное поперёк ячеек очищается в каждой
    func allows(_ r: NSRange, _ s: String?, _ v: TextPane) -> Bool {
        guard s != nil, r.length > 0 else { return true }
        if NSMaxRange(r) >= store.length { return false }
        guard (store.string as NSString).substring(with: r).contains("\n") else { return true }
        let a = store.path(r.location), b = store.path(NSMaxRange(r))
        if a.isEqual(b) { return true }
        // Целые абзацы перед таблицей удалить можно
        if store.par(r.location).location == r.location, store.pars(r).allSatisfy({ store.path($0.location).isEqual(a) }), store.par(NSMaxRange(r)).location == NSMaxRange(r), a.list.count < b.list.count { return true }
        own = true
        undo?.beginUndoGrouping()
        for p in store.pars(r).reversed() {
            let q = NSIntersectionRange(r, NSRange(location: p.location, length: p.length - 1))
            if q.length > 0 { replace(q, NSAttributedString(), "Удаление") }
        }
        undo?.endUndoGrouping()
        own = false
        v.setSelectedRange(NSRange(location: r.location, length: 0))
        if let t = s, !t.isEmpty { v.insertText(t, replacementRange: NSRange(location: r.location, length: 0)) }
        return false
    }

    // MARK: Вставка

    /// Кусок готового текста с оформлением места, куда он встаёт
    func piece(_ t: String, _ extra: [NSAttributedString.Key: Any] = [:]) -> NSMutableAttributedString {
        var a = clean(typing)
        for (k, v) in extra { a[k] = v }
        return NSMutableAttributedString(string: t, attributes: a)
    }
    /// Замена текста с учётом записи исправлений: прежний помечается убранным, новый — вписанным
    func exchange(_ r: NSRange, _ s: NSAttributedString, _ name: String) {
        guard tracking else { replace(r, s, name); return }
        let u = pane?.undoManager
        u?.beginUndoGrouping(); defer { u?.endUndoGrouping() }
        let end = r.length > 0 ? cross(r) : r.location
        if replace(NSRange(location: end, length: 0), s, name) { entered(NSRange(location: end, length: s.length)) }
    }
    func put(_ s0: NSAttributedString, _ name: String) {
        if wholeNote { unpick() }          // вставка в выбранную надпись не должна стирать её текст
        var r = sel
        let s = Review.washed(s0), u = pane?.undoManager
        if !tracking { guard allows(r, s.string, pane ?? TextPane()) else { return } }
        u?.beginUndoGrouping(); defer { u?.endUndoGrouping() }
        if tracking, r.length > 0 { r = NSRange(location: cross(r), length: 0) }
        let risk = atRisk(r)
        if replace(r, s, name) { entered(NSRange(location: r.location, length: s.length)) }
        if !risk.isEmpty { rescue(risk, r.location) }
        pane?.setSelectedRange(NSRange(location: r.location + s.length, length: 0))
        if let p = pane { p.scrollRangeToVisible(p.selectedRange()); p.window?.makeFirstResponder(p) }
    }
    func pageBreak() {
        // В конце абзаца, за которым есть ещё текст, новый лист начинается с нового абзаца — туда и встаёт курсор
        let r = sel, p = store.par(r.location), end = NSMaxRange(r) == NSMaxRange(p) - 1 && NSMaxRange(p) < store.length && store.path(r.location).cell == nil
        put(piece(end ? "\u{0C}\n" : "\u{0C}"), "Разрыв страницы")
    }
    func columnBreak() { put(piece("\u{0C}", [.dxObj: OBox(W("r", nil, [], [W("br", nil, [("type", "column")])]), 0x0C)]), "Разрыв столбца") }
    func today(_ k: String) { let f = DateFormatter(); f.locale = Locale(identifier: Loc.english ? "en_US" : "ru_RU"); f.dateFormat = k; put(piece(f.string(from: Date())), "Дата") }

    /// side — наибольшая сторона; alt — описание рисунка для Word
    @discardableResult func insertPicture(_ d: Data, _ ext0: String, side: Double? = nil, alt: String? = nil) -> Bool {
        guard let (data, ext, size) = Editor.prepare(d, ext0) else { return false }
        let target = book.pack.addImage(data, ext), id = book.pack.addRel(now.part, kind: "image", target: target)
        let room = store.path(sel.location).cell.map { $0.width - 12 } ?? now.room
        let wrap = Wrap(rawValue: Habit.text("pic.wrap") ?? "around") ?? .around
        let float = home && store.path(sel.location).cell == nil && wrap != .inline
        // Рядом с рисунком должно остаться место тексту
        let part = float && [.auto, .around, .shape].contains(wrap) ? 0.6 : 1
        let k = min(side.map { $0 / Double(max(size.width, size.height)) } ?? 1, room * part / Double(size.width), 640 * part / Double(size.height)), w = Int(Double(size.width) * k * 12700), h = Int(Double(size.height) * k * 12700)
        let n = Editor.drawing(id, w, h, serial())
        if let t = alt { n.descend("docPr")?["descr"] = t }
        if float { dropFloat(n); return true }
        put(piece("\u{FFFC}", [.dxObj: OBox(W("r", nil, [], [n])), .attachment: Art.object(n, book, now.part, room)]), "Рисунок")
        return true
    }
    private func serial() -> Int {
        var m = 0
        store.enumerateAttribute(.dxObj, in: NSRange(location: 0, length: store.length)) { v, _, _ in if let i = (v as? OBox)?.node.descend("docPr")?.int("id") { m = max(m, i) } }
        for b in pages.boxes() { if let i = b.box.node.descend("docPr")?.int("id") { m = max(m, i) } }
        return m + 1
    }
    /// Формат, который понимает Word, и размер в пунктах
    static func prepare(_ d: Data, _ ext0: String) -> (Data, String, CGSize)? {
        // Снимок с телефона часто лежит на боку, а как его повернуть, записано отдельно: в документ он идёт уже прямым
        if let s = CGImageSourceCreateWithData(d as CFData, nil), let p = CGImageSourceCopyPropertiesAtIndex(s, 0, nil) as? [CFString: Any], let o = (p[kCGImagePropertyOrientation] as? NSNumber)?.intValue, o > 1,
           let w = (p[kCGImagePropertyPixelWidth] as? NSNumber)?.intValue, let h = (p[kCGImagePropertyPixelHeight] as? NSNumber)?.intValue,
           let i = CGImageSourceCreateThumbnailAtIndex(s, 0, [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true, kCGImageSourceThumbnailMaxPixelSize: max(w, h)] as CFDictionary),
           let f = i.packed(alpha: i.hasAlpha) { return (f.0, f.1, CGSize(width: i.width, height: i.height)) }
        guard let r = NSBitmapImageRep(data: d), r.pixelsWide > 0 else { return nil }
        let ext = ext0.lowercased(), z = r.size.width > 1 ? r.size : CGSize(width: r.pixelsWide, height: r.pixelsHigh)
        if d.starts(with: [0x89, 0x50, 0x4E, 0x47]) { return (d, "png", z) }
        if d.starts(with: [0xFF, 0xD8]) { return (d, ext == "jpg" ? "jpg" : "jpeg", z) }
        if d.starts(with: [0x47, 0x49, 0x46]) { return (d, "gif", z) }
        return r.representation(using: .png, properties: [:]).map { ($0, "png", z) }
    }
    static func drawing(_ rid: String, _ w: Int, _ h: Int, _ id: Int) -> XNode {
        XNode.make("""
        <w:drawing><wp:inline xmlns:wp="http://schemas.openxmlformats.org/drawingml/2006/wordprocessingDrawing" distT="0" distB="0" distL="0" distR="0"><wp:extent cx="\(w)" cy="\(h)"/><wp:docPr id="\(id)" name="Picture \(id)"/><wp:cNvGraphicFramePr><a:graphicFrameLocks xmlns:a="http://schemas.openxmlformats.org/drawingml/2006/main" noChangeAspect="1"/></wp:cNvGraphicFramePr><a:graphic xmlns:a="http://schemas.openxmlformats.org/drawingml/2006/main"><a:graphicData uri="http://schemas.openxmlformats.org/drawingml/2006/picture"><pic:pic xmlns:pic="http://schemas.openxmlformats.org/drawingml/2006/picture"><pic:nvPicPr><pic:cNvPr id="\(id)" name="Picture \(id)"/><pic:cNvPicPr/></pic:nvPicPr><pic:blipFill><a:blip xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships" r:embed="\(rid)"/><a:stretch><a:fillRect/></a:stretch></pic:blipFill><pic:spPr><a:xfrm><a:off x="0" y="0"/><a:ext cx="\(w)" cy="\(h)"/></a:xfrm><a:prstGeom prst="rect"><a:avLst/></a:prstGeom></pic:spPr></pic:pic></a:graphicData></a:graphic></wp:inline></w:drawing>
        """)
    }
    func choosePicture() {
        let o = NSOpenPanel()
        o.allowedContentTypes = [.image]; o.allowsMultipleSelection = true
        guard o.runModal() == .OK else { return }
        for u in o.urls { if let d = try? Data(contentsOf: u), !insertPicture(d, u.pathExtension) { NSSound.beep() } }
    }
    func savePicture() {
        guard let o = pictureBox, let r = book.pack.rel(now.part, o.picture?.rAttr("embed")), let d = try? book.pack.blob(r.target)?.bytes() else { NSSound.beep(); return }
        let p = NSSavePanel()
        p.nameFieldStringValue = T("Рисунок") + "." + (r.target as NSString).pathExtension
        if p.runModal() == .OK, let u = p.url { try? d.write(to: u) }
    }

    // MARK: Буфер

    private static var clip: (text: NSAttributedString, stamp: Int, book: Book, part: String)?
    func keepClip() {
        guard sel.length > 0 else { return }
        let hit = chosenMarks.map { $0.location }
        if !hit.isEmpty {
            // Другие программы получат текст вместе с маркерами и номерами
            var o = ""
            for p in store.pars(sel) {
                let q = NSIntersectionRange(p, sel)
                if hit.contains(p.location), let m: Mark = store.at(.dxMark, p.location) { o += m.text + "\t" }
                o += (store.string as NSString).substring(with: q)
            }
            NSPasteboard.general.setString(o, forType: .string)
        }
        Editor.clip = (store.attributedSubstring(from: sel), NSPasteboard.general.changeCount, book, now.part)
    }
    func paste(plain: Bool) {
        let b = NSPasteboard.general
        if !plain, pastePicture() { return }
        if !plain, let c = Editor.clip, c.stamp == b.changeCount { put(adopt(c.text, c.book, c.part), "Вставка"); return }
        if !plain, let d = b.data(forType: .rtf), let s = NSAttributedString(rtf: d, documentAttributes: nil) { put(foreign(s), "Вставка"); return }
        if !plain, let u = (b.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL])?.first, let d = try? Data(contentsOf: u), insertPicture(d, u.pathExtension) { return }
        if !plain, b.string(forType: .string) == nil, let d = b.data(forType: .png) ?? b.data(forType: .tiff), insertPicture(d, "png") { return }
        if let s = b.string(forType: .string) { put(piece(s.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")), "Вставка") }
    }
    /// Скопированное здесь же: таблицы получают собственную копию, рисунки из другого документа переезжают вместе с файлами
    func keepTable(_ t: NSAttributedString, _ stamp: Int) { Editor.clip = (t, stamp, book, scene.part) }
    private func adopt(_ t: NSAttributedString, _ from: Book, _ part: String) -> NSAttributedString {
        let m = NSMutableAttributedString(attributedString: t), all = NSRange(location: 0, length: m.length), host = store.path(sel.location).list
        m.removeAttribute(.dxSrc, range: all); m.removeAttribute(.dxBreak, range: all)
        var made: [ObjectIdentifier: DCell] = [:], whole: [ObjectIdentifier: Bool] = [:]
        var present = Set<ObjectIdentifier>()
        m.enumerateAttribute(.dxPath, in: all) { v, _, _ in for c in (v as? BPath)?.cells ?? [] { present.insert(ObjectIdentifier(c)) } }
        func copy(_ c: DCell) -> DCell? {
            if let k = made[ObjectIdentifier(c)] { return k }
            let t = c.table
            let full = whole[ObjectIdentifier(t)] ?? (t.rows.allSatisfy { $0.cells.allSatisfy { $0.covered || present.contains(ObjectIdentifier($0)) } } && m.string.hasSuffix("\n"))
            whole[ObjectIdentifier(t)] = full
            guard full else { return nil }
            let rows = t.rows.map { r in DRow(r.attrs, r.head, r.cells.map { x in let k = DCell(x.attrs, x.props, cover: x.cover); made[ObjectIdentifier(x)] = k; return k }) }
            let n = DTable(shell: t.shell, rows: rows, room: now.room, wide: t.widths)
            for r in rows { for x in r.cells { x.hold(n) } }
            return made[ObjectIdentifier(c)]
        }
        var paths: [(NSRange, BPath)] = [], objs: [(NSRange, OBox)] = [], paras: [(NSRange, XBox)] = []
        m.enumerateAttribute(.dxPath, in: all) { v, r, _ in paths.append((r, BPath(host + ((v as? BPath)?.cells.compactMap { copy($0) as AnyObject? } ?? [])))) }
        m.enumerateAttribute(.dxPara, in: all) { v, r, _ in
            guard let n = (v as? XBox)?.node else { return }
            if n.first("sectPr") == nil, from === book { return }
            let x = n.copy(); x.remove("sectPr")
            if from !== book { x.remove("numPr"); if let s = x.first("pStyle")?.val, book.styles[s] == nil { x.remove("pStyle") } }
            paras.append((r, XBox(x)))
        }
        if from !== book || part != now.part {
            m.enumerateAttribute(.dxObj, in: all) { v, r, _ in
                guard let o = v as? OBox, let id = o.picture?.rAttr("embed"), let rel = from.pack.rel(part, id), let d = try? from.pack.blob(rel.target)?.bytes() else { return }
                let n = o.node.copy(), new = book.pack.addRel(now.part, kind: "image", target: book.pack.addImage(d, (rel.target as NSString).pathExtension.lowercased()))
                if let b = n.descend("blip") { b.attrs = b.attrs.map { $0.k.hasSuffix(":embed") ? (k: $0.k, v: new) : $0 }; b.remove("extLst") }
                objs.append((r, OBox(n)))
            }
            m.removeAttribute(.dxIn, range: all); m.removeAttribute(.dxMarks, range: all)
        }
        // Рисунки на листе копируются вместе со своими абзацами
        var floats: [(NSRange, FList)] = []
        m.enumerateAttribute(.dxFloat, in: all) { v, r, _ in
            guard let l = v as? FList else { return }
            floats.append((r, FList(l.list.compactMap { (f: FBox) -> FBox? in
                if let t = f.table {
                    guard let n = t.node(nil).first else { return nil }
                    if from !== book || part != now.part { _ = moveImage(n, from, part) }
                    return TBox(book, scene.part, n, scene.room).map { FBox($0, f.place) }
                }
                let n = f.output.copy()
                if from !== book || part != now.part { guard moveImage(n, from, part) else { return nil } }
                return FBox.made(n, book, scene.part)
            })))
        }
        m.removeAttribute(.dxFloat, range: all)
        if home { for (r, v) in floats where !v.list.isEmpty { m.addAttribute(.dxFloat, value: v, range: r) } }
        for (r, v) in paths { m.addAttribute(.dxPath, value: v, range: r) }
        for (r, v) in objs { m.addAttribute(.dxObj, value: v, range: r) }
        for (r, v) in paras { m.addAttribute(.dxPara, value: v, range: r) }
        return m
    }
    /// Из других программ берутся шрифт, размер, начертание и цвет
    private func foreign(_ s: NSAttributedString) -> NSAttributedString {
        let out = NSMutableAttributedString(), host = clean(typing)
        s.enumerateAttributes(in: NSRange(location: 0, length: s.length)) { a, r, _ in
            let t = (s.string as NSString).substring(with: r).replacingOccurrences(of: "\u{FFFC}", with: "").replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
            let n = XNode("w:rPr")
            if let f = a[.font] as? NSFont {
                let name = f.familyName ?? "Arial", tr = NSFontManager.shared.traits(of: f)
                if !name.hasPrefix(".") { self.put(n, W("rFonts", nil, [("ascii", name), ("hAnsi", name), ("cs", name)]), "rFonts") }
                if tr.contains(.boldFontMask) { self.put(n, W("b"), "b") }
                if tr.contains(.italicFontMask) { self.put(n, W("i"), "i") }
                self.put(n, W("sz", String(Int((f.pointSize * 2).rounded()))), "sz")
            }
            if let c = (a[.foregroundColor] as? NSColor)?.usingColorSpace(.sRGB), c.redComponent + c.greenComponent + c.blueComponent > 0.05 { self.put(n, W("color", RGBA(r: Double(c.redComponent), g: Double(c.greenComponent), b: Double(c.blueComponent)).hex), "color") }
            if (a[.underlineStyle] as? Int ?? 0) != 0 { self.put(n, W("u", "single"), "u") }
            if (a[.strikethroughStyle] as? Int ?? 0) != 0 { self.put(n, W("strike"), "strike") }
            var h = host
            h[.dxRun] = XBox(n)
            out.append(NSAttributedString(string: t, attributes: h))
        }
        return out
    }

    // MARK: Ссылки

    func follow(_ b: InBox) {
        if let a = b.shell["w:anchor"], b.shell.rAttr("id") == nil { jump(to: a); return }
        if let r = book.pack.rel(now.part, b.shell.rAttr("id")), let u = URL(string: r.target) { NSWorkspace.shared.open(u) } else { NSSound.beep() }
    }
    func editLink() {
        guard let win = pane?.window else { return }
        let i = sel.location
        var r = sel, old: InBox?
        if let p: InPath = store.at(.dxIn, i) ?? store.at(.dxIn, i - 1), let l = p.link {
            old = l
            let par = store.par(i)
            var a = i, b = i
            while a > par.location, (store.at(.dxIn, a - 1) as InPath?)?.link === l { a -= 1 }
            while b < NSMaxRange(par) - 1, (store.at(.dxIn, b) as InPath?)?.link === l { b += 1 }
            r = NSRange(location: a, length: b - a)
        } else if r.length == 0 { pane?.selectWord(nil); r = sel; let t = (store.string as NSString).substring(with: r); if t.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { r = NSRange(location: i, length: 0) } }
        let line = store.par(r.location)
        r = NSIntersectionRange(r, NSRange(location: line.location, length: line.length - 1))
        if r.length == 0 { r.location = i }
        let m = LinkModel()
        m.text = (store.string as NSString).substring(with: r); m.had = old != nil
        m.address = old.flatMap { book.pack.rel(now.part, $0.shell.rAttr("id"))?.target } ?? ""
        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 440, height: 190), styleMask: [.titled], backing: .buffered, defer: false)
        w.isReleasedWhenClosed = false
        w.contentView = NSHostingView(rootView: LinkView(m: m) { [weak self] act in
            win.endSheet(w)
            guard let e = self, act != .cancel else { return }
            var a = r.length > 0 ? e.clean(e.store.attributes(at: r.location, effectiveRange: nil)) : e.clean(e.typing)
            let n = ((a[.dxRun] as? XBox)?.node.copy()) ?? XNode("w:rPr")
            n.remove("rStyle")
            var p = ((a[.dxIn] as? InPath)?.list ?? []).filter { $0.shell.local != "hyperlink" }
            if act == .set {
                var u = m.address.trimmingCharacters(in: .whitespaces)
                if !u.contains("://"), !u.hasPrefix("mailto:") { u = u.contains("@") ? "mailto:" + u : "https://" + u }
                let id = e.book.pack.addRel(e.now.part, kind: "hyperlink", target: u, external: true)
                if e.book.styles["Hyperlink"] != nil { n.set(W("rStyle", "Hyperlink"), "rStyle", Order.run) } else { n.set(W("color", "0563C1"), "color", Order.run); n.set(W("u", "single"), "u", Order.run) }
                p.append(InBox(XNode("w:hyperlink", [(k: "xmlns:r", v: "http://schemas.openxmlformats.org/officeDocument/2006/relationships"), (k: "r:id", v: id)])))
            }
            a[.dxIn] = p.isEmpty ? nil : InPath(p); a[.dxRun] = XBox(n)
            let t = act == .remove ? (e.store.string as NSString).substring(with: r) : (m.text.isEmpty ? m.address : m.text)
            e.replace(r, NSAttributedString(string: t, attributes: a), "Ссылка")
            e.pane?.setSelectedRange(NSRange(location: r.location + (t as NSString).length, length: 0))
        })
        win.beginSheet(w)
    }

    // MARK: Страница

    /// Меняет раздел, в котором стоит курсор
    func section(_ name: String, _ f: @escaping (XNode) -> Void) {
        closeHead()
        goHome()
        let n = lastSection?.copy() ?? W("sectPr")
        f(n)
        func turn(_ x: XNode?) {
            let was = lastSection
            lastSection = x
            outside(name) { e in e.swapSection(was) }
            relayout()
        }
        // Если разделов несколько, настройка действует на все
        if pages.sectionCount > 1 {
            let list = store.pars(NSRange(location: 0, length: store.length)).filter { (store.at(.dxPara, $0.location) as XBox?)?.node.first("sectPr") != nil }
            undo?.beginUndoGrouping()
            for p in list { para(name, NSRange(location: p.location, length: 0)) { x, _ in if let s = x.first("sectPr") { f(s) } } }
            turn(n)
            undo?.endUndoGrouping()
        } else { turn(n) }
    }
    func lastPage(_ x: XNode) { swapSection(x.copy()) }
    private func swapSection(_ x: XNode?) {
        let was = lastSection
        lastSection = x
        open = nil
        undo?.registerUndo(withTarget: self) { $0.swapSection(was) }
        relayout()
    }
    /// Самый высокий рисунок, который ещё помещается на листе: более высокий листам некуда поставить
    static func tall(_ g: Geo) -> Double { max(40, g.h - g.top - g.bottom - 8) }
    private func refit() {
        let t = Editor.tall(geo)
        guard t != book.tall else { return }
        book.tall = t
        var list: [(NSRange, NSTextAttachment)] = []
        scene.store.enumerateAttribute(.dxObj, in: NSRange(location: 0, length: scene.store.length)) { v, r, _ in
            guard r.length == 1, let o = v as? OBox, o.drawing != nil, let a: NSTextAttachment = scene.store.at(.attachment, r.location), let z = Art.size(o.node) else { return }
            if Double(a.bounds.height) > t || a.bounds.height + 1 < z.height { list.append((r, Art.object(o.node, book, scene.part, max(scene.room, Double(a.bounds.width))))) }
        }
        Story.quiet += 1; defer { Story.quiet -= 1 }
        for (r, a) in list { scene.store.addAttribute(.attachment, value: a, range: r) }
    }
    func relayout() {
        refit()
        goHome()
        scene.room = Geo(lastSection).width
        let at = head == nil ? last?.selectedRange() : nil
        pages.attach()
        last = pages.sheets.first?.views.first
        if let r = at, let v = last { v.setSelectedRange(r); v.scrollRangeToVisible(r); v.window?.makeFirstResponder(v) }
        update(); queueRefresh()
    }
    var geo: Geo { Geo(lastSection) }
    func margins(_ t: Double, _ b: Double, _ l: Double, _ r: Double) {
        section("Поля") { n in
            let m = n.first("pgMar")?.copy() ?? W("pgMar", nil, [("header", "708"), ("footer", "708"), ("gutter", "0")])
            // Место под переплёт хранится отдельно, а здесь левое поле считается вместе с ним
            for (k, v) in [("top", t), ("right", r), ("bottom", b), ("left", max(0, l - (m.tw("gutter") ?? 0)))] { m["w:" + k] = String(Int((v * 20).rounded())) }
            n.set(m, "pgMar", Order.sect)
        }
    }
    func paper(_ w: Double, _ h: Double) {
        section("Размер страницы") { n in
            var a = [("w", String(Int((w * 20).rounded()))), ("h", String(Int((h * 20).rounded())))]
            if w > h { a.append(("orient", "landscape")) }
            n.set(W("pgSz", nil, a), "pgSz", Order.sect)
        }
    }
    func turnPage(_ wide: Bool) { let g = geo; if (g.w > g.h) != wide { paper(g.h, g.w) } }
    func columns(_ c: Int) { section("Столбцы") { n in n.set(W("cols", nil, (c > 1 ? [("num", String(c))] : []) + [("space", "708")]), "cols", Order.sect) } }
    /// Новый раздел с новой страницы: прежние поля остаются в абзаце перед разрывом
    func sectionBreak() {
        guard home else { NSSound.beep(); return }
        guard store.path(sel.location).list.isEmpty else { NSSound.beep(); return }
        let s = lastSection?.copy() ?? W("sectPr")
        put(piece("\n"), "Разрыв раздела")
        para("Разрыв раздела", NSRange(location: max(0, sel.location - 1), length: 0)) { n, _ in self.set(n, s, "sectPr") }
        pages.sectionsChanged(); relayout()
    }

    // MARK: Колонтитулы

    func openHead(_ s: Sheet?, top: Bool) {
        lead = nil; goHome()
        closeHead()
        guard let s = s ?? pages.sheets.first(where: { $0.index == page - 1 }) ?? pages.sheets.first else { return }
        let part = pages.headPart(s, top: top) ?? newHead(top: top, kind: pages.headKind(s, pages.section(s.char)))
        head = HeadEdit(self, s, top: top, part)
        s.needsDisplay = true
        for x in pages.sheets { for v in x.views { v.alphaValue = 0.45 } }
        pages.showFloats()
        head?.pane.window?.makeFirstResponder(head?.pane)
        update()
    }
    func newHead(top: Bool, kind: String) -> String {
        let p = book.pack.free("word/" + (top ? "header" : "footer"), "xml"), id = top ? "Header" : "Footer"
        let body = W("p", nil, [], book.styles[id] != nil ? [W("pPr", nil, [], [W("pStyle", id)])] : [])
        book.pack.put(p, Root.w(top ? "hdr" : "ftr", [body]), type: Pack.ct + (top ? "header+xml" : "footer+xml"))
        let r = book.pack.addRel(book.pack.main, kind: top ? "header" : "footer", target: p)
        let n = lastSection?.copy() ?? W("sectPr"), tag = top ? "headerReference" : "footerReference"
        let ref = XNode("w:" + tag, [(k: "w:type", v: kind), (k: "xmlns:r", v: "http://schemas.openxmlformats.org/officeDocument/2006/relationships"), (k: "r:id", v: r)])
        let after = Array(Order.sect.drop(while: { $0 != tag }).dropFirst())
        n.insert(ref, before: after)
        // Первый раздел задаёт колонтитул всем следующим
        if pages.sectionCount > 1, let q = store.pars(NSRange(location: 0, length: store.length)).first(where: { (store.at(.dxPara, $0.location) as XBox?)?.node.first("sectPr") != nil }) {
            para("Колонтитул", NSRange(location: q.location, length: 0)) { x, _ in x.first("sectPr")?.insert(ref.copy(), before: after) }
        } else { let was = lastSection; lastSection = n; outside("Колонтитул") { e in e.swapSection(was) } }
        pages.sectionsChanged()
        return p
    }
    func closeHead() {
        guard let h = head else { return }
        lead = nil
        let new = h.result()
        head = nil
        h.close()
        for x in pages.sheets { for v in x.views { v.alphaValue = 1 } }
        pages.showFloats()
        if let t = new { swapPart(h.part, t, "Колонтитул") } else { pages.headsChanged() }
        last?.window?.makeFirstResponder(last)
        update()
    }
    private func swapPart(_ p: String, _ t: XNode, _ name: String) {
        guard let was = book.pack.tree(p) else { return }
        book.pack.put(p, t)
        outside(name) { e in e.swapPart(p, was, name) }
        relayout()
    }
    static func field(_ code: String, _ rPr: XNode?) -> InBox {
        let b = InBox(XNode("w:fld"), field: true)
        var head: [XNode] = []
        if let p = rPr, !p.kids.isEmpty { head = [p] }
        func r(_ k: XNode) -> XNode { W("r", nil, [], head + [k]) }
        b.open = [r(W("fldChar", nil, [("fldCharType", "begin")])), r(XNode("w:instrText", [(k: "xml:space", v: "preserve")], [.textNode(" \(code) ")])), r(W("fldChar", nil, [("fldCharType", "separate")]))]
        b.close = [r(W("fldChar", nil, [("fldCharType", "end")]))]
        return b
    }
    /// Поле с номером или числом страниц там, где курсор (имеет смысл в колонтитуле)
    func putField(_ code: String) { put(piece(code == "PAGE" ? String(page) : String(total), [.dxIn: InPath([Editor.field(code, (typing[.dxRun] as? XBox)?.node)])]), "Номер страницы") }
    func pageNumber(top: Bool, _ align: String) {
        openHead(nil, top: top)
        guard head != nil else { return }
        // В пустом колонтитуле номер занимает его строку, иначе встаёт новой строкой ниже
        let n = store.length
        if n > 1 { pane?.setSelectedRange(NSRange(location: n - 1, length: 0)); put(piece("\n"), "Номер страницы") }
        pane?.setSelectedRange(NSRange(location: store.length - 1, length: 0))
        putField("PAGE")
        self.align(align)
        closeHead()
    }

    // MARK: Сохранение

    func serialize() throws -> Data {
        closeHead()
        guard let root = book.pack.tree(book.pack.main) else { throw FileError(T("Файл повреждён: ошибка в XML")) }
        book.pack.put(book.pack.main, whole(root))
        return try book.pack.serialize()
    }
    /// Документ целиком в записи Word
    func whole(_ root: XNode) -> XNode {
        XNode(root.name, root.attrs, root.kids.map { k in
            guard k.local == "body" else { return k }
            return XNode(k.name, k.attrs, Writer(ready()).write() + (lastSection.map { [$0] } ?? []))
        })
    }
    func restyled() { stylesTick += 1; if outline { recount() } }
    func refreshFonts() { Fonts.fresh(); scene.dress(NSRange(location: 0, length: scene.store.length)); scene.settle(); for b in pages.spots { if let t = b.box.isle { t.story.dress(NSRange(location: 0, length: t.story.store.length)); t.fit() } }; pages.headsChanged(); pages.flowAll(); update() }

    // MARK: Таблицы

    /// Диапазон таблицы в тексте
    func range(of t: DTable) -> NSRange? {
        var r: NSRange?
        store.enumerateAttribute(.dxPath, in: NSRange(location: 0, length: store.length)) { v, q, _ in if (v as? BPath)?.cells.contains(where: { $0.table === t }) == true { r = r.map { NSUnionRange($0, q) } ?? q } }
        return r
    }
    func range(of c: DCell) -> NSRange? {
        var r: NSRange?
        store.enumerateAttribute(.dxPath, in: NSRange(location: 0, length: store.length)) { v, q, _ in if (v as? BPath)?.cells.contains(where: { $0 === c }) == true { r = r.map { NSUnionRange($0, q) } ?? q } }
        return r
    }
    var cell: DCell? { store.path(store.par(sel.location).location).cell }
    /// Выбранные ячейки одной таблицы
    var cells: [DCell] {
        guard let c = cell else { return [] }
        var out: [DCell] = []
        for p in store.pars(sel) { if let k = store.path(p.location).cells.first(where: { $0.table === c.table }), !out.contains(where: { $0 === k }) { out.append(k) } }
        return out
    }
    private func step(_ c: DCell, _ d: Int) {
        let l = c.table.rows.flatMap { $0.cells }.filter { !$0.covered }
        guard let i = l.firstIndex(where: { $0 === c }) else { return }
        if i + d >= l.count { row(below: true); return }
        guard i + d >= 0, let r = range(of: l[i + d]) else { return }
        pane?.setSelectedRange(NSRange(location: r.location, length: max(0, r.length - 1)))
    }
}
