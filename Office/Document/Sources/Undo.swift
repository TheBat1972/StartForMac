// Отмена. Ведётся здесь, а не системой: macOS запоминает правку за окошком листа, а листы у нас появляются и исчезают,
// таблицы выходят из текста и возвращаются — и её записи начинали указывать не туда.
// Здесь запоминается сам текст: что было на этом месте. Что бы ни стало с листами, вернётся ровно оно.
import AppKit

/// Одна правка: на месте [at, at + new) раньше стояло old
final class Step {
    let store: NSTextStorage, box: TBox?
    var at: Int, new: Int, old: NSAttributedString, time = Date()
    init(_ s: NSTextStorage, _ b: TBox?, at a: Int, new n: Int, old o: NSAttributedString) { store = s; box = b; at = a; new = n; old = o }
}

extension Editor {
    /// Начинает следить за текстом: рядом хранится его копия, каким он был до очередной правки
    func watch(_ s: NSTextStorage) {
        s.delegate = self
        mirrors.setObject(NSMutableAttributedString(attributedString: s), forKey: s)
    }
    func listen() {
        for n in [NSNotification.Name.NSUndoManagerDidUndoChange, .NSUndoManagerDidRedoChange] { NotificationCenter.default.addObserver(self, selector: #selector(undoEnded(_:)), name: n, object: nil) }
    }
    private func manager(_ s: NSTextStorage) -> UndoManager? { if let h = head, h.scene.store === s { return h.undo }; return undo }
    private func box(of s: NSTextStorage) -> TBox? {
        if let b = last?.box, b.story.store === s { return b }
        return pages?.spots.first { $0.box.isle?.story.store === s }?.box.isle
    }

    /// Вызывается на каждую правку текста. r — место после правки, d — на сколько изменилась длина
    func record(_ s: NSTextStorage, _ r: NSRange, _ d: Int) {
        guard let m = mirrors.object(forKey: s) else { watch(s); return }
        let was = NSRange(location: r.location, length: r.length - d)
        guard was.length >= 0, NSMaxRange(was) <= m.length, m.length + d == s.length, NSMaxRange(r) <= s.length else { m.setAttributedString(s); open = nil; return }
        if Story.quiet == 0 { edits += 1; editedAt = Date() }
        let old = m.attributedSubstring(from: was), new = s.attributedSubstring(from: r)
        m.replaceCharacters(in: was, with: new)
        // Номера списков, вид букв и прочее вычисляется заново: в отмену идёт только то, что сделал пользователь
        if Story.quiet == 0, s !== scene.store, let b = box(of: s) { b.stamp += 1 }
        if restoring || Story.quiet > 0 { return }
        guard let u = manager(s) else { return }
        // Диктовка поправляет только что вписанное: это всё ещё один шаг
        if speaking, !own, let o = open, o.store === s, was.location >= o.at, NSMaxRange(was) <= o.at + o.new { o.new += d; o.time = Date(); return }
        if !own, let o = open, o.store === s, Date().timeIntervalSince(o.time) < 1.2 {
            // Набор и стирание подряд отменяются одним шагом
            if old.length == 0, o.old.length == 0, o.at + o.new == r.location, !new.string.contains("\n") { o.new += r.length; o.time = Date(); return }
            if r.length == 0, o.new == 0, NSMaxRange(was) == o.at, !old.string.contains("\n") {
                let t = NSMutableAttributedString(attributedString: old)
                t.append(o.old)
                o.old = NSAttributedString(attributedString: t); o.at = was.location; o.time = Date()
                return
            }
        }
        let step = Step(s, box(of: s), at: r.location, new: r.length, old: old)
        u.registerUndo(withTarget: self) { $0.restore(step) }
        if !own { u.setActionName(T("Набор")) }
        open = own ? nil : step
    }

    private func restore(_ t: Step) {
        open = nil
        let r = NSRange(location: t.at, length: t.new)
        guard NSMaxRange(r) <= t.store.length, let u = manager(t.store) else { return }
        let back = Step(t.store, t.box, at: t.at, new: t.old.length, old: t.store.attributedSubstring(from: r))
        restoring = true
        t.store.replaceCharacters(in: r, with: t.old)
        restoring = false
        u.registerUndo(withTarget: self) { $0.restore(back) }
        undone.append(back)
    }

    /// Весь шаг возвращён: раскладка, номера, рисунки и таблицы пересчитываются один раз
    @objc func undoEnded(_ n: Notification) {
        guard let u = n.object as? UndoManager, u === undo || u === head?.undo, !undone.isEmpty else { return }
        let list = undone
        undone = []; lead = nil
        for t in list { if let b = t.box { b.story.settle(); b.fit() } }
        if let h = head { h.scene.settle(); h.fit() }
        scene.settle()
        pages.sectionsChanged(); pages.flowAll(); pages.headsChanged()
        if let k = picked, !pages.spots.contains(where: { $0.box.uid == k }) { picked = nil }
        if !many.isEmpty { many = many.filter { k in pages.spots.contains { $0.box.uid == k } } }
        inkTick += 1
        // Курсор встаёт туда, где что-то изменилось
        if let t = list.last, head == nil {
            let b = t.box.flatMap { x in pages.spots.contains { $0.box.isle === x } ? x : nil }
            if let x = b { last = x.pane(self) } else { goHome(); if last == nil || last?.box != nil { last = pages.sheets.first?.views.first } }
            if picked == nil, tool == nil, t.store === scene.store || b != nil, let p = pane {
                p.setSelectedRange(NSRange(location: min(t.at + t.new, max(0, store.length - 1)), length: 0))
                p.scrollRangeToVisible(p.selectedRange())
                p.window?.makeFirstResponder(p)
            }
        }
        update(); recount(); pages.markSoon()
        frame.placeSoon()
    }
}
