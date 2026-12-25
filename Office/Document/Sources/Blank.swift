// Пустые страницы: кнопка прямо на листе и удаление всех сразу.
import AppKit

/// Кнопка на верхнем поле пустого листа. В печать и PDF не попадает: их рисует не экран
final class BlankButton: NSButton {
    private let run: () -> Void
    init(_ f: @escaping () -> Void) {
        run = f
        super.init(frame: .zero)
        bezelStyle = .rounded; controlSize = .small; font = .systemFont(ofSize: 11)
        image = NSImage(systemSymbolName: "trash", accessibilityDescription: nil); imagePosition = .imageLeading
        contentTintColor = Tint.redNS
        target = self; action = #selector(fire)
    }
    required init?(coder: NSCoder) { fatalError() }
    @objc private func fire() { run() }
    override func resetCursorRects() { addCursorRect(bounds, cursor: .arrow) }
}

extension PagesView {
    private static let marks = CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: "\u{0C}\u{2028}"))
    /// Знаки, которые стоят на листе
    func range(_ i: Int) -> NSRange {
        let n = scene.store.length, a = min(sheets[i].char, n), b = i + 1 < sheets.count ? min(sheets[i + 1].char, n) : n
        return NSRange(location: a, length: max(0, b - a))
    }
    /// На листе только пустые строки и разрывы: ни букв, ни таблиц, ни рисунков
    func isBlank(_ i: Int) -> Bool {
        guard sheets.count > 1, sheets.indices.contains(i) else { return false }
        let s = scene.store, r = range(i), t = s.string as NSString
        guard r.length > 0, t.rangeOfCharacter(from: PagesView.marks.inverted, options: [], range: r).location == NSNotFound else { return false }
        if spots.contains(where: { $0.sheet == i || ($0.place.moves && NSLocationInRange($0.par, r)) }) { return false }
        for p in s.pars(r) where s.path(p.location).cell != nil { return false }
        return true
    }
    /// Показывает кнопки на пустых листах. Считается чуть позже правки, чтобы не мешать набору
    func markSoon() {
        guard !marking else { return }
        marking = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { [weak self] in self?.marking = false; self?.markBlank() }
    }
    func markBlank() {
        layout.ensureLayout(forCharacterRange: NSRange(location: 0, length: scene.store.length))
        trim()
        sync()
        var n = 0
        for (i, s) in sheets.enumerated() {
            guard editor.head == nil, isBlank(i) else { s.trash?.removeFromSuperview(); s.trash = nil; continue }
            n += 1
            let b = s.trash ?? BlankButton { [weak self, weak s] in if let p = self, let x = s, let k = p.sheets.firstIndex(where: { $0 === x }) { p.editor.dropBlank(k) } }
            b.title = T("Удалить пустую страницу")
            b.sizeToFit()
            b.setFrameOrigin(NSPoint(x: s.bounds.width - b.frame.width - 14, y: 12))
            if s.trash == nil { s.trash = b; s.addSubview(b) }
        }
        if editor.blanks != n { editor.blanks = n }
    }
}

extension Editor {
    /// Одна пустая страница
    func dropBlank(_ i: Int) {
        closeHead(); goHome()
        pages.sync()
        guard pages.isBlank(i) else { return }
        undo?.beginUndoGrouping()
        erase(i)
        undo?.endUndoGrouping()
        focusText()
    }
    /// Все пустые страницы документа. Идём с конца: удаление одной не сдвигает те, что выше
    func dropBlanks() {
        closeHead(); goHome()
        pages.sync()
        var i = pages.sheets.count - 1, any = false
        undo?.beginUndoGrouping()
        while i >= 0 {
            if pages.isBlank(i), erase(i) { any = true; pages.sync() }
            i = min(i - 1, pages.sheets.count - 1)
        }
        undo?.endUndoGrouping()
        if any { focusText() } else { NSSound.beep() }
    }
    @discardableResult private func erase(_ i: Int) -> Bool {
        let r = pages.range(i), s = scene.store, t = s.string as NSString, was = s.length
        if NSMaxRange(r) >= s.length { eraseEnd(r) } else {
            let b = NSMaxRange(r), from = s.par(r.location).location
            var cut = [r]
            if from < r.location, t.character(at: b - 1) != 0x0C {
                // Лист начинается с хвоста абзаца, в котором стоял разрыв страницы, а следующий лист начат сам по себе: лишний — этот разрыв
                let head = t.substring(with: NSRange(location: from, length: r.location - from))
                if head.trimmingCharacters(in: CharacterSet(charactersIn: " \t\u{A0}\u{0C}\u{2028}")).isEmpty, !sections(NSRange(location: from, length: b - from)) { cut = [NSRange(location: from, length: b - from)] } else {
                    let end = NSMaxRange(s.par(r.location))
                    cut = [NSRange(location: r.location - 1, length: end - r.location)]
                    if b > end { cut.append(NSRange(location: end, length: b - end)) }
                    if t.character(at: r.location - 1) != 0x0C { return false }
                }
            }
            // Абзац с границей раздела мог один переехать на новый лист: граница остаётся у текста перед ним
            var carry: XNode?
            if from == r.location, from > 0, pages.section(from) == pages.section(from - 1), let p = s.pars(r).first(where: { (s.at(.dxPara, $0.location) as XBox?)?.node.first("sectPr") != nil }) {
                if s.path(from - 1).cell != nil { return false }
                carry = (s.at(.dxPara, p.location) as XBox?)?.node.first("sectPr")
            }
            for c in cut.reversed() where c.length > 0 { wipe(c) }
            if let n = carry { para("Удаление пустой страницы", NSRange(location: from - 1, length: 0)) { x, _ in x.set(n.copy(), "sectPr", Order.para) } }
        }
        return s.length < was
    }
    private func sections(_ r: NSRange) -> Bool { scene.store.pars(r).contains { (scene.store.at(.dxPara, $0.location) as XBox?)?.node.first("sectPr") != nil } }
    private func wipe(_ r: NSRange) {
        let risk = atRisk(r)
        replace(r, NSAttributedString(), "Удаление пустой страницы")
        if !risk.isEmpty { rescue(risk, r.location) }
    }
    /// Пустой конец документа. Последний абзац обязателен, поэтому убирается всё пустое перед ним
    private func eraseEnd(_ r: NSRange) {
        let s = scene.store, t = s.string as NSString, end = s.length - 1
        var a = r.location
        while a > 0, let c = UnicodeScalar(t.character(at: a - 1)), CharacterSet.whitespacesAndNewlines.contains(c) || c.value == 0x0C || c.value == 0x2028 {
            // Пустые строки внутри таблицы и абзацы с рисунками остаются
            if s.path(a - 1).cell != nil || (c == "\n" && !floats(a - 1).isEmpty) { break }
            a -= 1
        }
        // Раздел, который кончался перед пустым листом, становится последним: его поля и поворот листа сохраняются
        var keep: XNode?
        if a < end { for p in s.pars(NSRange(location: a, length: end - a)) where p.location < end { if let n = (s.at(.dxPara, p.location) as XBox?)?.node.first("sectPr") { keep = n; break } } }
        if a < end { wipe(NSRange(location: a, length: end - a)) }
        if let n = keep {
            let last = NSRange(location: s.length - 1, length: 0)
            if (s.at(.dxPara, last.location) as XBox?)?.node.first("sectPr") != nil { para("Удаление пустой страницы", last) { x, _ in x.remove("sectPr") } }
            lastPage(n)
        }
        // После таблицы во весь лист обязательный абзац сам занимает новую страницу — он становится почти невидимым
        let k = pages.sheets.count - 1
        pages.sync()
        if pages.isBlank(k), pages.range(k).length == 1 {
            let p = NSRange(location: s.length - 1, length: 1)
            para("Удаление пустой страницы", NSRange(location: p.location, length: 0)) { n, _ in
                n.set(W("spacing", nil, [("before", "0"), ("after", "0"), ("line", "20"), ("lineRule", "exact")]), "spacing", Order.para)
            }
            change(p, "Удаление пустой страницы") { s in
                let n = (s.at(.dxRun, p.location) as XBox?)?.node.copy() ?? XNode("w:rPr")
                n.set(W("sz", "2"), "sz", Order.run); n.set(W("szCs", "2"), "szCs", Order.run)
                s.addAttribute(.dxRun, value: XBox(n), range: p)
                self.now.dress(p)
            }
        }
    }
}
