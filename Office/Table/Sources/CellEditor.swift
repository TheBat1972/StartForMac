// Набор в ячейке и строка формул. Оба поля показывают один и тот же текст; щелчок по листу вставляет в формулу адрес.
import AppKit
import SwiftUI

final class TypeView: NSTextView {
    weak var owner: CellEditor?
    /// Отмена набора живёт вместе с полем. В общей отмене книги она пережила бы поле, и ⌘Z обратился бы к тому, чего уже нет
    private let typed = UndoManager()
    override var undoManager: UndoManager? { typed }
    override var string: String { didSet { typed.removeAllActions() } }
    override func paste(_ s: Any?) { pasteAsPlainText(s) }
    override func keyDown(with ev: NSEvent) { if owner?.key(ev) == true { return }; super.keyDown(with: ev) }
    override func mouseDown(with ev: NSEvent) { if let o = owner { o.taken(self) } else { (delegate as? FormulaBar)?.start() }; super.mouseDown(with: ev) }
}

final class CellEditor: NSView, NSTextViewDelegate {
    static let colors: [NSColor] = [Tint.blueNS, Tint.redNS, Tint.violetNS, Tint.tealNS, Tint.orangeNS, Tint.pinkNS]
    private unowned let grid: GridView, e: Editor
    let home: Sheet, at: Pos, was: String
    private let begun: String                          // с чего начали: пусто — набор с нуля, а не правка прежнего
    let text = TypeView(frame: NSRect(x: 0, y: 0, width: 100, height: 20))
    private(set) var refs: [(sheet: Sheet, area: Area)] = []
    var anchor: Pos?
    private var pointed: NSRange?                      // адрес, вставленный щелчком: следующий щелчок заменяет его
    private let hints = HintList()
    private var look: Look, cell = NSRect.zero, room = NSRect.zero
    private var inBar = false, echo = false

    init(_ g: GridView, _ e: Editor, _ s: Sheet, _ p: Pos, _ t: String) {
        grid = g; self.e = e; home = s; at = p; was = e.source(s, p); begun = t
        look = e.book.styles.look(s.d.style(p.r, p.c))
        super.init(frame: .zero)
        wantsLayer = true
        layer?.backgroundColor = (look.fill ?? .white).cg
        layer?.borderColor = NSColor(srgbRed: 0.10, green: 0.50, blue: 0.29, alpha: 1).cgColor; layer?.borderWidth = 2
        shadow = { let k = NSShadow(); k.shadowBlurRadius = 4; k.shadowOffset = NSSize(width: 0, height: -1); k.shadowColor = NSColor.black.withAlphaComponent(0.25); return k }()
        CellEditor.setup(text)
        text.owner = self; text.delegate = self
        text.appearance = NSAppearance(named: .aqua)                 // лист всегда светлый
        text.string = t
        addSubview(text)
        style()
        text.setSelectedRange(NSRange(location: (t as NSString).length, length: 0))
        changed()
    }
    required init?(coder: NSCoder) { fatalError() }
    override var isFlipped: Bool { true }
    static func setup(_ t: NSTextView) {
        t.isRichText = false; t.allowsUndo = true; t.drawsBackground = false
        t.isAutomaticQuoteSubstitutionEnabled = false; t.isAutomaticDashSubstitutionEnabled = false; t.isAutomaticTextReplacementEnabled = false; t.isAutomaticSpellingCorrectionEnabled = false; t.isContinuousSpellCheckingEnabled = false
        t.textContainerInset = .zero; t.textContainer?.lineFragmentPadding = 0
    }
    private func style() {
        let f = Fonts.font(look.font, look.size * 4 / 3 * Double(grid.z), bold: look.bold, italic: look.italic)
        text.font = f
        text.textColor = (look.color ?? .black).ns
        text.insertionPointColor = .black
        text.alignment = look.h == "right" && !text.string.hasPrefix("=") ? .right : (look.h == "center" && !text.string.hasPrefix("=") ? .center : .left)
    }
    func taken(_ v: NSTextView) { inBar = v !== text }
    func focus() { inBar = false; window?.makeFirstResponder(text) }
    func end() { let n = (text.string as NSString).length; (inBar ? e.bar?.text : text)?.setSelectedRange(NSRange(location: n, length: 0)) }
    func close() { hints.hide(); e.bar?.show() }

    /// Поле растёт вправо и вниз вместе с текстом
    func put(_ r: NSRect, _ rm: NSRect) {
        cell = r; room = rm
        style()
        let long = NSMutableAttributedString(string: text.string.isEmpty ? " " : text.string, attributes: [.font: text.font ?? .systemFont(ofSize: 13)])
        let most = max(r.width, rm.maxX - r.minX - 4), one = long.boundingRect(with: NSSize(width: 100_000, height: 100_000), options: [.usesLineFragmentOrigin, .usesFontLeading]).width + 12
        let w = look.wrap ? max(r.width, 60) : min(most, max(r.width, one)), pad: CGFloat = 2.5 * grid.z
        text.textContainer?.containerSize = NSSize(width: max(10, w - pad * 2), height: 100_000); text.textContainer?.widthTracksTextView = false
        text.layoutManager?.ensureLayout(for: text.textContainer!)
        let h = max(r.height, (text.layoutManager?.usedRect(for: text.textContainer!).height ?? 20) + 3)
        frame = NSRect(x: r.minX - 1, y: r.minY - 1, width: w + 1, height: min(h + 1, max(r.height, rm.maxY - r.minY)))
        let inner = text.layoutManager?.usedRect(for: text.textContainer!).height ?? 18
        text.frame = NSRect(x: pad + 1, y: max(1, look.v == "top" || inner > r.height ? 1 : (look.v == "center" ? (frame.height - inner) / 2 : frame.height - inner - 1.5)), width: w - pad * 2, height: max(inner, 18))
    }

    // MARK: Текст

    func textDidChange(_ n: Notification) { if echo { return }; pointed = nil; changed(); sync(false) }
    func textViewDidChangeSelection(_ n: Notification) { if let p = pointed, text.selectedRange() != NSRange(location: NSMaxRange(p), length: 0), !echo { pointed = nil } }
    /// Набрали в строке формул
    func typed(_ s: String) {
        echo = true; text.string = s; echo = false
        pointed = nil
        changed()
    }
    /// Показать текст в строке формул. focus — курсор переходит туда
    func sync(_ focus: Bool) {
        guard let b = e.bar else { return }
        b.set(text.string, refs.count > 0 ? paint() : [])
        if focus { inBar = true; b.window?.makeFirstResponder(b.text) }
    }
    private var field: NSTextView { inBar ? e.bar?.text ?? text : text }
    private func changed() {
        refs = []
        let t = text.string
        if t.hasPrefix("="), let l = try? Lexer.read(String(t.dropFirst()), at, loc: !Loc.english) {
            for k in l {
                switch k {
                case .ref(let n, let r): let p = r.at(at); if let s = n == nil ? home : e.book.sheet(n!), p.r >= 0, p.c >= 0 { refs.append((s, Area(p))) }
                case .area(let n, let a, let b, _): let p = a.at(at), q = b.at(at); if let s = n == nil ? home : e.book.sheet(n!), min(p.r, q.r) >= 0, min(p.c, q.c) >= 0 { refs.append((s, Area(p, q))) }
                default: break
                }
            }
        }
        echo = true
        let full = NSRange(location: 0, length: (t as NSString).length)
        text.textStorage?.addAttribute(.foregroundColor, value: (look.color ?? .black).ns, range: full)
        for (r, c) in paint() where NSMaxRange(r) <= full.length { text.textStorage?.addAttribute(.foregroundColor, value: c, range: r) }
        echo = false
        if cell.width > 0 { put(cell, room) }
        hint()
        grid.needsDisplay = true
    }
    /// Адреса в формуле того же цвета, что рамки на листе
    private func paint() -> [(NSRange, NSColor)] {
        let t = text.string as NSString
        guard t.hasPrefix("="), let r = try? NSRegularExpression(pattern: "\"[^\"]*\"|(?:'[^']+'!|[\\p{L}\\p{N}_.]+!)?\\$?[A-Za-z]{1,3}\\$?[0-9]+(?::\\$?[A-Za-z]{1,3}\\$?[0-9]+)?(?![\\p{L}\\p{N}_(])|(?:'[^']+'!|[\\p{L}\\p{N}_.]+!)?\\$?[A-Za-z]{1,3}:\\$?[A-Za-z]{1,3}(?![\\p{L}\\p{N}_(])") else { return [] }
        var i = 0, out: [(NSRange, NSColor)] = []
        for m in r.matches(in: t as String, range: NSRange(location: 0, length: t.length)) where t.character(at: m.range.location) != 34 {
            if m.range.location > 0, let u = UnicodeScalar(t.character(at: m.range.location - 1)), CharacterSet.alphanumerics.contains(u) { continue }
            out.append((m.range, CellEditor.colors[i % CellEditor.colors.count])); i += 1
        }
        return out
    }
    func insert(_ s: String) { field.insertText(s, replacementRange: field.selectedRange()) }

    // MARK: Адреса щелчком

    /// Щелчок по листу сейчас вставит адрес: курсор стоит после знака, скобки или разделителя
    var wantsRef: Bool {
        let f = field, t = f.string as NSString
        guard t.hasPrefix("=") else { return false }
        if pointed != nil { return true }
        let i = f.selectedRange().location
        if f.selectedRange().length > 0 { return i > 0 }
        var k = i - 1
        while k > 0, t.character(at: k) == 32 { k -= 1 }
        return k >= 0 && "=(+-*/^&<>;,:{".utf16.contains(t.character(at: k))
    }
    func point(_ a: Area, _ s: Sheet) {
        let name = s === home ? "" : { let x = [Tok.ref(s.name, Ref(r: 0, c: 0, ra: true, ca: true))].text(at, .local); return String(x[...(x.lastIndex(of: "!") ?? x.startIndex)]) }()
        let t = name + a.text, f = field, r = pointed ?? f.selectedRange()
        guard NSMaxRange(r) <= (f.string as NSString).length else { return }
        echo = true
        f.insertText(t, replacementRange: r)
        echo = false
        let n = NSRange(location: r.location, length: (t as NSString).length)
        if f !== text { typed(f.string) } else { changed(); sync(false) }
        pointed = n
        f.setSelectedRange(NSRange(location: NSMaxRange(n), length: 0))
        pointed = n
    }
    /// F4: A1 → $A$1 → A$1 → $A1
    private func pin() {
        let f = field, t = f.string as NSString, c = f.selectedRange().location
        guard let r = try? NSRegularExpression(pattern: "\\$?[A-Za-z]{1,3}\\$?[0-9]+"), let m = r.matches(in: t as String, range: NSRange(location: 0, length: t.length)).first(where: { $0.range.location <= c && NSMaxRange($0.range) >= c }) else { NSSound.beep(); return }
        // У области A1:B9 меняются оба угла
        var all = [m.range]
        for q in r.matches(in: t as String, range: NSRange(location: 0, length: t.length)) where q.range != m.range { if NSMaxRange(q.range) + 1 == m.range.location, t.character(at: NSMaxRange(q.range)) == 58 { all.insert(q.range, at: 0) } else if NSMaxRange(m.range) + 1 == q.range.location, t.character(at: NSMaxRange(m.range)) == 58 { all.append(q.range) } }
        let w = t.substring(with: m.range), a = w.hasPrefix("$"), b = w.dropFirst().contains("$")
        let to = !a && !b ? (true, true) : (a && b ? (false, true) : (b ? (true, false) : (false, false)))
        let span = NSRange(location: all[0].location, length: NSMaxRange(all[all.count - 1]) - all[0].location)
        let new = t.substring(with: span).components(separatedBy: ":").map { x -> String in
            let p = x.replacingOccurrences(of: "$", with: ""), l = p.prefix { !$0.isNumber }, d = p.dropFirst(l.count)
            return (to.0 ? "$" : "") + l + (to.1 ? "$" : "") + d
        }.joined(separator: ":")
        f.insertText(new, replacementRange: span)
    }

    // MARK: Клавиши

    func key(_ ev: NSEvent) -> Bool {
        if field.hasMarkedText() { return false }
        let k = ev.modifierFlags.intersection([.shift, .command, .option, .control])
        if hints.shown {
            switch ev.keyCode {
            case 125: hints.step(1); return true
            case 126: hints.step(-1); return true
            case 48: take(); return true
            case 36, 76: if hints.chosen { take(); return true }
            case 53: hints.hide(); return true
            default: break
            }
        }
        switch ev.keyCode {
        case 36, 76:
            if k == .option { field.insertText("\n", replacementRange: field.selectedRange()); return true }
            if k == [.command, .shift] || k == [.control, .shift] { grid.finish(array: true); return true }
            if k == .command || k == .control { grid.finish(fill: true); return true }
            if grid.finish() { grid.next(k.contains(.shift) ? -1 : 1, 0) }
            return true
        case 48: if grid.finish() { grid.next(0, k.contains(.shift) ? -1 : 1) }; return true
        case 53: grid.finish(false); return true
        case 118: pin(); return true
        case 17 where k == .command: pin(); return true
        case 123...126:
            // Пока набирают новое, стрелки заканчивают ввод, а в формуле — выбирают ячейку
            if k.contains(.command) || k.contains(.option) || inBar { return false }
            let d = [123: (0, -1), 124: (0, 1), 125: (1, 0), 126: (-1, 0)][Int(ev.keyCode)] ?? (0, 0)
            if wantsRef {
                let p = anchor.flatMap { pointed == nil ? nil : $0 } ?? at, q = Pos(max(0, p.r + d.0), max(0, p.c + d.1))
                anchor = q
                point(e.sheet.d.grown(Area(q)), e.sheet)
                grid.reveal(q)
                return true
            }
            if !begun.isEmpty || text.string.hasPrefix("=") { return false }
            if grid.finish(), k.isEmpty { e.go(Pos(e.active.r + d.0, e.active.c + d.1)) }
            return true
        default: return false
        }
    }

    // MARK: Подсказки функций

    private func hint() {
        let f = field, t = f.string as NSString, c = min(f.selectedRange().location, t.length)
        guard t.hasPrefix("="), window != nil else { hints.hide(); return }
        var a = c
        while a > 1, let u = UnicodeScalar(t.character(at: a - 1)), CharacterSet.letters.contains(u) || u == "." || u == "_" || (CharacterSet.decimalDigits.contains(u)) { a -= 1 }
        let w = t.substring(with: NSRange(location: a, length: c - a))
        let quotes = t.substring(to: a).filter { $0 == "\"" }.count
        guard w.count >= 1, quotes % 2 == 0, w.first?.isLetter == true, a <= 1 || !"!:$".utf16.contains(t.character(at: a - 1)) else { hints.hide(); return }
        // Имена областей идут первыми; пометка отличает их от функций
        let own = e.ownNames.map { $0.n.name }.filter { $0.lowercased().hasPrefix(w.lowercased()) && $0.count > w.count }.prefix(5).map { HintList.mark + $0 }
        let l = own + Names.hints(w).prefix(9 - own.count)
        if l.isEmpty { hints.hide(); return }
        hints.show(l, under: f, at: a) { [weak self] in self?.take() }
        hints.range = NSRange(location: a, length: c - a)
    }
    private func take() {
        guard let n = hints.name else { return }
        let r = hints.range
        hints.hide()
        guard NSMaxRange(r) <= (field.string as NSString).length else { return }
        if n.hasPrefix(HintList.mark) { field.insertText(String(n.dropFirst()), replacementRange: r); return }
        field.insertText((Loc.english ? n : Names.local(n)) + "(", replacementRange: r)
    }
}

/// Список подходящих функций под курсором
final class HintList: NSObject, NSTableViewDataSource, NSTableViewDelegate {
    private var panel: NSPanel? = nil, table: NSTableView? = nil, list: [String] = [], pick: (() -> Void)? = nil
    var range = NSRange(location: 0, length: 0)
    static let mark = "\u{1}"
    private(set) var chosen = false
    var shown: Bool { panel?.isVisible == true }
    var name: String? { guard let t = table, list.indices.contains(max(0, t.selectedRow)) else { return nil }; return list[max(0, t.selectedRow)] }
    func show(_ l: [String], under v: NSTextView, at i: Int, _ f: @escaping () -> Void) {
        list = l; pick = f; chosen = false
        if panel == nil {
            let p = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 230, height: 100), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
            p.isFloatingPanel = true; p.hasShadow = true; p.level = .popUpMenu
            let t = NSTableView(), c = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("n"))
            c.width = 210
            t.addTableColumn(c); t.headerView = nil; t.rowHeight = 20; t.dataSource = self; t.delegate = self
            t.target = self; t.action = #selector(click)
            let s = NSScrollView()
            s.documentView = t; s.borderType = .lineBorder
            p.contentView = s
            panel = p; table = t
        }
        table?.reloadData()
        table?.selectRowIndexes([0], byExtendingSelection: false)
        guard let w = v.window, let p = panel else { return }
        let r = v.firstRect(forCharacterRange: NSRange(location: i, length: 0), actualRange: nil), h = CGFloat(l.count) * 22 + 6
        p.setFrame(NSRect(x: r.minX - 6, y: r.minY - h - 4, width: 230, height: h), display: true)
        if p.parent == nil { w.addChildWindow(p, ordered: .above) }
        p.orderFront(nil)
    }
    func hide() { if let p = panel, p.isVisible { p.parent?.removeChildWindow(p); p.orderOut(nil) } }
    func step(_ d: Int) { guard let t = table, !list.isEmpty else { return }; chosen = true; let i = (t.selectedRow + d + list.count) % list.count; t.selectRowIndexes([i], byExtendingSelection: false); t.scrollRowToVisible(i) }
    @objc private func click() { pick?() }
    func numberOfRows(in t: NSTableView) -> Int { list.count }
    func tableView(_ t: NSTableView, viewFor c: NSTableColumn?, row i: Int) -> NSView? {
        if list[i].hasPrefix(HintList.mark) {
            let s = NSMutableAttributedString(string: String(list[i].dropFirst()), attributes: [.font: NSFont.systemFont(ofSize: 12, weight: .medium), .foregroundColor: Tint.orangeNS])
            s.append(NSAttributedString(string: "   " + T("имя"), attributes: [.font: NSFont.systemFont(ofSize: 10), .foregroundColor: NSColor.secondaryLabelColor]))
            return NSTextField(labelWithAttributedString: s)
        }
        let n = Loc.english ? list[i] : Names.local(list[i]), s = NSMutableAttributedString(string: n, attributes: [.font: NSFont.systemFont(ofSize: 12, weight: .medium)])
        if n != list[i] { s.append(NSAttributedString(string: "   " + list[i], attributes: [.font: NSFont.systemFont(ofSize: 10), .foregroundColor: NSColor.secondaryLabelColor])) }
        return NSTextField(labelWithAttributedString: s)
    }
}

/// Строка формул: адрес слева, содержимое ячейки справа
final class FormulaBar: NSView, NSTextViewDelegate, NSTextFieldDelegate {
    private unowned let e: Editor
    let text = TypeView(frame: NSRect(x: 0, y: 0, width: 400, height: 20))
    private let name = NSTextField(string: ""), fx = NSButton(), holder = NSScrollView()
    private var echo = false
    init(_ e: Editor) {
        self.e = e
        super.init(frame: NSRect(x: 0, y: 0, width: 800, height: 28))
        name.controlSize = .small; name.font = .systemFont(ofSize: 12); name.alignment = .center; name.delegate = self; name.target = self; name.action = #selector(jump)
        name.toolTip = T("Адрес ячейки. Введите адрес или имя, чтобы перейти")
        (name.cell as? NSTextFieldCell)?.sendsActionOnEndEditing = false
        addSubview(name)
        fx.bezelStyle = .inline; fx.isBordered = false; fx.image = NSImage(systemSymbolName: "function", accessibilityDescription: nil); fx.contentTintColor = Tint.blueNS; fx.target = self; fx.action = #selector(functions)
        addSubview(fx)
        CellEditor.setup(text)
        text.font = .systemFont(ofSize: 13); text.textColor = .labelColor; text.delegate = self
        text.isVerticallyResizable = true; text.autoresizingMask = [.width]; text.textContainerInset = NSSize(width: 4, height: 3)
        holder.documentView = text; holder.hasVerticalScroller = true; holder.autohidesScrollers = true; holder.drawsBackground = true; holder.backgroundColor = .textBackgroundColor; holder.borderType = .lineBorder
        addSubview(holder)
        e.bar = self
        show()
    }
    required init?(coder: NSCoder) { fatalError() }
    override var isFlipped: Bool { true }
    override func layout() {
        super.layout()
        name.frame = NSRect(x: 8, y: 4, width: 92, height: 21); fx.frame = NSRect(x: 104, y: 4, width: 24, height: 20)
        holder.frame = NSRect(x: 132, y: 3, width: max(50, bounds.width - 140), height: bounds.height - 6)
    }
    private var k: CellEditor? { e.grid?.editor }
    func show() {
        if let q = k { set(q.text.string, []); return }
        let s = e.sheet, a = e.area
        if name.currentEditor() == nil { name.stringValue = a.one || s.d.merge(a.r0, a.c0) == a ? e.active.text : (a.wholeCols || a.wholeRows ? a.text : "\(a.high) × \(a.wide)") }
        set(e.source(s, s.d.merge(e.active.r, e.active.c)?.start ?? e.active), [])
        fx.toolTip = T("Вставить функцию"); name.toolTip = T("Адрес ячейки. Введите адрес или имя, чтобы перейти")
    }
    func set(_ t: String, _ c: [(NSRange, NSColor)]) {
        echo = true
        if text.string != t { text.string = t }
        let n = (t as NSString).length
        text.textStorage?.addAttributes([.foregroundColor: NSColor.labelColor, .font: NSFont.systemFont(ofSize: 13)], range: NSRange(location: 0, length: n))
        for (r, x) in c where NSMaxRange(r) <= n { text.textStorage?.addAttribute(.foregroundColor, value: x, range: r) }
        echo = false
    }
    /// Щёлкнули в строке формул: правка начинается здесь
    func start() {
        guard k == nil else { k?.sync(true); text.owner = k; return }
        e.grid?.begin(inBar: true)
        text.owner = k
    }
    func textDidChange(_ n: Notification) { if echo { return }; if k == nil { let t = text.string; e.grid?.begin(inBar: true); text.owner = k; k?.typed(t); return }; k?.typed(text.string) }
    @objc private func functions() {
        let m = NSMenu()
        for (t, l) in FunctionMenu.groups { let i = NSMenuItem(title: T(t), action: nil, keyEquivalent: ""), q = NSMenu(); for f in l { q.addItem(ActionItem(Loc.english ? f : Names.local(f)) { [weak self] in FunctionMenu.put(self?.e, f) }) }; i.submenu = q; m.addItem(i) }
        m.popUp(positioning: nil, at: NSPoint(x: 0, y: fx.bounds.maxY + 4), in: fx)
    }
    @objc private func jump() {
        let t = name.stringValue.trimmingCharacters(in: .whitespaces)
        defer { window?.makeFirstResponder(e.grid) }
        guard !t.isEmpty else { show(); return }
        var s = e.sheet, a = Area(t.uppercased())
        if a == nil, let i = t.lastIndex(of: "!") { let n = t[..<i].replacingOccurrences(of: "'", with: ""); if let q = e.book.sheet(n) { s = q; a = Area(String(t[t.index(after: i)...]).uppercased()) } }
        if a == nil, let f = e.book.name(t, e.sheet.name), let q = e.book.engine.sources(f, e.sheet, Pos(0, 0)).first { s = q.sheet; a = q.area }
        if a == nil {
            // Новое слово — имя для выделенного
            guard t.range(of: "^[\\p{L}_][\\p{L}\\p{N}_.]*$", options: .regularExpression) != nil, A1.pos(t) == nil else { NSSound.beep(); show(); return }
            e.define(t); show(); return
        }
        if let i = e.book.sheets.firstIndex(where: { $0 === s }) { e.open(i) }
        if let q = a { e.select([e.sheet.d.grown(q)], q.start) }
    }
    func control(_ c: NSControl, textView: NSTextView, doCommandBy s: Selector) -> Bool { if s == #selector(cancelOperation(_:)) { show(); window?.makeFirstResponder(e.grid); return true }; return false }
}

enum FunctionMenu {
    static let groups: [(String, [String])] = [
        ("Частые", ["SUM", "AVERAGE", "COUNT", "COUNTA", "MIN", "MAX", "IF", "VLOOKUP", "XLOOKUP", "SUMIFS", "COUNTIFS", "IFERROR", "ROUND"]),
        ("Итоги", ["SUM", "SUMIF", "SUMIFS", "SUMPRODUCT", "AVERAGE", "AVERAGEIF", "AVERAGEIFS", "COUNT", "COUNTA", "COUNTBLANK", "COUNTIF", "COUNTIFS", "MIN", "MAX", "MINIFS", "MAXIFS", "MEDIAN", "LARGE", "SMALL", "RANK.EQ", "STDEV.S", "SUBTOTAL"]),
        ("Логика", ["IF", "IFS", "AND", "OR", "NOT", "IFERROR", "IFNA", "SWITCH", "CHOOSE"]),
        ("Поиск", ["VLOOKUP", "HLOOKUP", "XLOOKUP", "INDEX", "MATCH", "OFFSET", "INDIRECT", "ROW", "COLUMN", "HYPERLINK"]),
        ("Текст", ["CONCAT", "TEXTJOIN", "LEFT", "RIGHT", "MID", "LEN", "FIND", "SEARCH", "SUBSTITUTE", "REPLACE", "UPPER", "LOWER", "PROPER", "TRIM", "TEXT", "VALUE"]),
        ("Даты", ["TODAY", "NOW", "DATE", "YEAR", "MONTH", "DAY", "WEEKDAY", "EDATE", "EOMONTH", "DATEDIF", "NETWORKDAYS", "WORKDAY"]),
        ("Числа", ["ROUND", "ROUNDUP", "ROUNDDOWN", "INT", "MOD", "ABS", "POWER", "SQRT", "RAND", "RANDBETWEEN"]),
        ("Деньги", ["PMT", "PV", "FV", "NPER", "RATE", "NPV", "IRR", "IPMT", "PPMT"])]
    static func put(_ e: Editor?, _ f: String) {
        guard let g = e?.grid else { return }
        let n = (Loc.english ? f : Names.local(f)) + "("
        if g.editor == nil { g.begin("=" + n) } else { g.editor?.insert(g.editor?.text.string.isEmpty == true ? "=" + n : n) }
        g.editor?.focus()
        g.editor?.end()
    }
}

struct BarView: NSViewRepresentable {
    let e: Editor
    func makeNSView(context: Context) -> FormulaBar { FormulaBar(e) }
    func updateNSView(_ v: FormulaBar, context: Context) {}
}
struct GridHost: NSViewRepresentable {
    let e: Editor
    func makeNSView(context: Context) -> GridView { let g = GridView(e); DispatchQueue.main.async { g.window?.makeFirstResponder(g); g.moved() }; return g }
    func updateNSView(_ v: GridView, context: Context) {}
}

extension Editor {
    func define(_ n: String) {
        let s = sheet, a = area
        edit("Имя", all: true) {
            let t: Tok = a.one ? .ref(s.name, Ref(r: a.r0, c: a.c0, ra: true, ca: true)) : .area(s.name, Ref(r: a.r0, c: a.c0, ra: true, ca: true), Ref(r: a.r1, c: a.c1, ra: true, ca: true), a.wholeCols ? 1 : (a.wholeRows ? 2 : 0))
            book.names.removeAll { $0.name.caseInsensitiveCompare(n) == .orderedSame && $0.sheet == nil }
            book.names.append(DefName(name: n, sheet: nil, node: XNode("definedName"), f: Formula.of([t])))
        }
        note = Tf("Имя «%@» теперь означает %@", n, a.text)
    }
}
