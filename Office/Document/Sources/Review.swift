// Исправления: что вписано и что убрано, кем и когда. Хранятся так же, как в Word: вписанное и убранное лежат в своих обёртках прямо в тексте.
import AppKit

enum ReviewMode: String, CaseIterable { case all, new, old }

/// Знак конца абзаца, который вписали или убрали
final class EditMark: NSObject { let color: NSColor, gone: Bool; init(_ c: NSColor, _ g: Bool) { color = c; gone = g } }
extension NSAttributedString.Key { static let dxEdit = NSAttributedString.Key("dx.edit") }

extension InBox {
    var added: Bool { shell.local == "ins" || shell.local == "moveTo" }
    var gone: Bool { shell.local == "del" || shell.local == "moveFrom" }
    var by: String { shell["w:author"] ?? "" }
}

struct Edit: Identifiable, Equatable {
    enum Kind: String { case add, cut, look }
    let kind: Kind, author: String, date: Date?
    var range: NSRange, text: String
    var id: String { "\(kind.rawValue)\(range.location)" }
}

enum Review {
    static var me: String { let s = DocInfo.owner; return s.isEmpty ? T("Автор") : s }
    private static let tints: [NSColor] = [Tint.redNS, Tint.blueNS, Tint.greenNS, Tint.violetNS, Tint.pinkNS, Tint.tealNS]
    /// У каждого автора свой цвет, у вас всегда первый. На бумаге он берётся светлым вариантом темы
    static func tint(_ n: String) -> NSColor { n == me ? tints[0] : tints[1 + Int(n.unicodeScalars.reduce(UInt32(7)) { ($0 &* 31) &+ $1.value } % UInt32(tints.count - 1))] }
    static func onPaper(_ n: String) -> NSColor {
        let c = tint(n)
        var o = c
        NSAppearance(named: .aqua)?.performAsCurrentDrawingAppearance { o = c.usingColorSpace(.sRGB) ?? c }
        return o
    }
    static func initials(_ n: String) -> String { let s = n.split(separator: " ").prefix(2).compactMap { $0.first }.map { String($0) }.joined(); return s.isEmpty ? "?" : s.uppercased() }
    private static let clock: DateFormatter = { let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "yyyy-MM-dd'T'HH:mm:ss"; return f }()
    /// Word пишет местное время, хотя и ставит в конце Z
    static var stamp: String { clock.string(from: Date()) + "Z" }
    static func date(_ s: String?) -> Date? { s.flatMap { clock.date(from: String($0.prefix(19))) } }
    static func attrs() -> [(String, String)] { [("id", String(Int.random(in: 100_000...2_000_000_000))), ("author", me), ("date", stamp)] }
    static func box(_ k: String) -> InBox { InBox(W(k, nil, attrs())) }
    /// Вид вписанного и убранного на экране
    static func paint(_ p: InPath, _ m: ReviewMode, _ v: inout [NSAttributedString.Key: Any]) {
        guard let b = p.list.last(where: { $0.gone }) ?? p.list.last(where: { $0.added }) else { return }
        switch m {
        case .all:
            let c = onPaper(b.by)
            v[.foregroundColor] = c
            if b.gone { v[.strikethroughStyle] = NSUnderlineStyle.single.rawValue; v[.strikethroughColor] = c } else { v[.underlineStyle] = NSUnderlineStyle.single.rawValue; v[.underlineColor] = c }
        case .new: if b.gone { v[.dxHide] = true }
        case .old: if !b.gone { v[.dxHide] = true }
        }
    }
    /// Копия текста для вставки: чужие правки и примечания в новое место не переходят
    static func washed(_ s: NSAttributedString) -> NSAttributedString {
        let m = NSMutableAttributedString(attributedString: s), all = NSRange(location: 0, length: m.length)
        var boxes: [(NSRange, InPath?)] = [], cut: [NSRange] = [], marks: [(NSRange, Marks?)] = [], runs: [(NSRange, XBox)] = []
        m.enumerateAttribute(.dxIn, in: all) { v, r, _ in
            guard let p = v as? InPath, p.list.contains(where: { $0.added || $0.gone }) else { return }
            if p.list.contains(where: { $0.gone }) { cut.append(r) } else { let l = p.list.filter { !$0.added }; boxes.append((r, l.isEmpty ? nil : InPath(l))) }
        }
        m.enumerateAttribute(.dxObj, in: all) { v, r, _ in if (v as? OBox)?.node.first("commentReference") != nil { cut.append(r) } }
        m.enumerateAttribute(.dxMarks, in: all) { v, r, _ in
            guard let k = v as? Marks, k.nodes.contains(where: { $0.local.hasPrefix("commentRange") }) else { return }
            let l = k.nodes.filter { !$0.local.hasPrefix("commentRange") }
            marks.append((r, l.isEmpty ? nil : Marks(l)))
        }
        m.enumerateAttribute(.dxRun, in: all) { v, r, _ in if let n = (v as? XBox)?.node, let c = bare(n) { runs.append((r, XBox(c))) } }
        if boxes.isEmpty, cut.isEmpty, marks.isEmpty, runs.isEmpty { return s }
        for (r, b) in boxes { if let x = b { m.addAttribute(.dxIn, value: x, range: r) } else { m.removeAttribute(.dxIn, range: r) } }
        for (r, b) in marks { if let x = b { m.addAttribute(.dxMarks, value: x, range: r) } else { m.removeAttribute(.dxMarks, range: r) } }
        for (r, b) in runs { m.addAttribute(.dxRun, value: b, range: r) }
        for r in cut.sorted(by: { $0.location > $1.location }) { m.deleteCharacters(in: r) }
        return m
    }
    private static let own = ["ins", "del", "moveFrom", "moveTo", "rPrChange"]
    /// Свойства букв без следов правки. nil — их и не было
    static func bare(_ n: XNode) -> XNode? {
        guard n.kids.contains(where: { own.contains($0.local) }) else { return nil }
        let c = n.copy(); c.kids.removeAll { own.contains($0.local) }
        return c
    }
    static func markOf(_ n: XNode?) -> (node: XNode, gone: Bool)? {
        if let x = n?.first("del") ?? n?.first("moveFrom") { return (node: x, gone: true) }
        return (n?.first("ins") ?? n?.first("moveTo")).map { (node: $0, gone: false) }
    }
}

// MARK: - Запись исправлений

extension Editor {
    var trackingInFile: Bool { book.pack.related(book.pack.main, "settings").flatMap { book.pack.tree($0) }?.first("trackRevisions")?.isOn == true }
    func setTracking(_ on: Bool) {
        guard on != tracking else { return }
        tracking = on
        if on, reviewMode == .old { setMode(.all) }
        let main = book.pack.main
        if book.pack.related(main, "settings") == nil {
            book.pack.put("word/settings.xml", Root.w("settings"), type: Pack.ct + "settings+xml")
            book.pack.addRel(main, kind: "settings", target: "word/settings.xml")
        }
        guard let p = book.pack.related(main, "settings"), let s = book.pack.tree(p)?.copy() else { return }
        s.remove("trackRevisions")
        if on {
            let before = Set(["writeProtection", "view", "zoom", "removePersonalInformation", "removeDateAndTime", "doNotDisplayPageBoundaries", "displayBackgroundShape", "printPostScriptOverText", "printFractionalCharacterWidth", "printFormsData", "embedTrueTypeFonts", "embedSystemFonts", "saveSubsetFonts", "saveFormsData", "mirrorMargins", "alignBordersAndEdges", "bordersDoNotSurroundHeader", "bordersDoNotSurroundFooter", "gutterAtTop", "hideSpellingErrors", "hideGrammaticalErrors", "activeWritingStyle", "proofState", "formsDesign", "attachedTemplate", "linkStyles", "stylePaneFormatFilter", "stylePaneSortMethod", "documentType", "mailMerge", "revisionView"])
            s.kids.insert(W("trackRevisions"), at: s.kids.firstIndex { !before.contains($0.local) } ?? s.kids.count)
        }
        book.pack.put(p, s)
        document?.updateChangeCount(.changeDone)
    }
    func setMode(_ m: ReviewMode) {
        guard m != reviewMode else { return }
        reviewMode = m; book.review = m
        scene.dress(NSRange(location: 0, length: scene.store.length)); scene.settle()
        for b in pages.spots { if let t = b.box.isle { t.story.dress(NSRange(location: 0, length: t.story.store.length)); t.fit() } }
        pages.flowAll(); update()
    }

    /// Правка с клавиатуры, которая что-то стирает: своё недавнее исчезает, остальное только помечается
    func strike(_ r: NSRange, _ s: String, _ p: TextPane) {
        if reviewMode == .old { setMode(.all) }
        let caret = p.selectedRange(), back = caret.length > 0 || r.location < caret.location, u = p.undoManager
        u?.beginUndoGrouping(); defer { u?.endUndoGrouping() }
        let end = cross(r)
        if s.isEmpty { p.setSelectedRange(NSRange(location: back ? r.location : end, length: 0)); return }
        let at = NSRange(location: end, length: 0)
        p.setSelectedRange(at)
        p.insertText(s, replacementRange: at)
    }
    /// Помечает кусок убранным. Возвращает, где он теперь кончается
    @discardableResult func cross(_ r: NSRange) -> Int {
        let box = Review.box("del"), me = Review.me
        var end = NSMaxRange(r)
        for p in store.pars(r).reversed() {
            let tail = NSRange(location: NSMaxRange(p) - 1, length: 1)
            if NSLocationInRange(tail.location, r), joins(tail.location) {
                let n = (store.at(.dxRun, tail.location) as XBox?)?.node, m = Review.markOf(n)
                if let x = m, !x.gone, x.node["w:author"] == me { if replace(tail, NSAttributedString(), "Удаление") { end -= 1 } } else if m?.gone != true { mark(tail, "del") }
            }
            let q = NSIntersectionRange(r, NSRange(location: p.location, length: p.length - 1))
            guard q.length > 0 else { continue }
            var parts: [(NSRange, [InBox])] = []
            store.enumerateAttribute(.dxIn, in: q) { v, k, _ in parts.append((k, (v as? InPath)?.list ?? [])) }
            for (k, l) in parts.reversed() {
                if l.contains(where: { $0.gone }) { continue }
                if l.contains(where: { $0.added && $0.by == me }) { if replace(k, NSAttributedString(), "Удаление") { end -= k.length }; continue }
                change(k, "Удаление") { s in s.addAttribute(.dxIn, value: InPath(l + [box]), range: k); self.now.dress(k) }
            }
        }
        reviewSoon()
        return end
    }
    /// Можно ли соединить этот абзац со следующим
    private func joins(_ i: Int) -> Bool { i + 1 < store.length && store.path(i) == store.path(i + 1) }
    private func mark(_ r: NSRange, _ k: String) {
        change(r, "Набор") { s in
            let n = (s.at(.dxRun, r.location) as XBox?)?.node.copy() ?? XNode("w:rPr")
            n.kids.removeAll { ["ins", "del"].contains($0.local) }
            n.kids.insert(W(k, nil, Review.attrs()), at: 0)
            s.addAttribute(.dxRun, value: XBox(n), range: r); self.now.dress(r)
        }
    }
    /// Новый текст: при записи исправлений он помечается вписанным, без неё — не попадает внутрь чужих правок
    func entered(_ r0: NSRange) {
        let r = NSIntersectionRange(r0, NSRange(location: 0, length: store.length)), me = Review.me
        guard r.length > 0 else { return }
        if tracking, reviewMode == .old { setMode(.all) }
        // Продолжение только что вписанного идёт в ту же обёртку
        let near = r.location > 0 ? (store.at(.dxIn, r.location - 1) as InPath?)?.list.last { $0.added && $0.by == me } : nil
        var fresh: InBox?, jobs: [(NSRange, [InBox])] = []
        store.enumerateAttribute(.dxIn, in: r) { v, q, _ in
            let l = (v as? InPath)?.list ?? []
            var n = l.filter { !$0.gone && !($0.added && (!tracking || $0.by != me)) }
            if tracking, !n.contains(where: { $0.added }) { let b = near ?? fresh ?? Review.box("ins"); fresh = b; n.append(b) }
            if n.count != l.count || !zip(n, l).allSatisfy({ $0 === $1 }) { jobs.append((q, n)) }
        }
        let t = store.string as NSString
        for (q, l) in jobs {
            for p in store.pars(q) {
                let k = NSIntersectionRange(q, t.character(at: NSMaxRange(p) - 1) == 10 ? NSRange(location: p.location, length: p.length - 1) : p)
                if k.length > 0 { change(k, "Набор") { s in if l.isEmpty { s.removeAttribute(.dxIn, range: k) } else { s.addAttribute(.dxIn, value: InPath(l), range: k) }; self.now.dress(k) } }
            }
        }
        for p in store.pars(r) where NSLocationInRange(NSMaxRange(p) - 1, r) {
            let e = NSRange(location: NSMaxRange(p) - 1, length: 1), n = (store.at(.dxRun, e.location) as XBox?)?.node, m = Review.markOf(n)
            if tracking { if m == nil || m!.gone || m!.node["w:author"] != me { mark(e, "ins") } } else if m != nil, let c = n.flatMap({ Review.bare($0) }) {
                change(e, "Набор") { s in s.addAttribute(.dxRun, value: XBox(c), range: e); self.now.dress(e) }
            }
        }
        if !jobs.isEmpty { freshTyping() }
        if tracking { reviewSoon() }
    }
    /// Прежнее оформление букв или абзаца, чтобы его можно было вернуть
    func noteLook(_ n: XNode, _ was: XNode, para: Bool) {
        let k = para ? "pPr" : "rPr", skip = para ? ["rPr", "sectPr", "pPrChange"] : ["rPrChange", "ins", "del", "moveFrom", "moveTo"]
        func text(_ x: XNode) -> String { var o = ""; for i in x.kids where !skip.contains(i.local) { i.write(&o) }; return o }
        guard n.first(k + "Change") == nil, text(n) != text(was) else { return }
        n.kids.append(W(k + "Change", nil, Review.attrs(), [XNode("w:" + k, [], was.kids.filter { !skip.contains($0.local) }.map { $0.copy() })]))
    }

    // MARK: Список

    func findEdits() -> [Edit] {
        let s = scene.store, t = s.string as NSString
        var out: [Edit] = [], looks: [Edit] = []
        func add(_ k: Edit.Kind, _ a: String, _ d: String?, _ r: NSRange, _ l: inout [Edit]) {
            let w = t.substring(with: r).replacingOccurrences(of: "\u{FFFC}", with: "").replacingOccurrences(of: "\n", with: "¶")
            if let x = l.last, x.kind == k, x.author == a, NSMaxRange(x.range) == r.location { l[l.count - 1].range.length += r.length; l[l.count - 1].text += w } else { l.append(Edit(kind: k, author: a, date: Review.date(d), range: r, text: w)) }
        }
        for p in s.pars(NSRange(location: 0, length: s.length)) {
            s.enumerateAttribute(.dxIn, in: p) { v, r, _ in
                guard let l = (v as? InPath)?.list, let b = l.last(where: { $0.gone }) ?? l.last(where: { $0.added }) else { return }
                add(b.gone ? .cut : .add, b.by, b.shell["w:date"], r, &out)
            }
            s.enumerateAttribute(.dxRun, in: p) { v, r, _ in if let c = (v as? XBox)?.node.first("rPrChange") { add(.look, c["w:author"] ?? "", c["w:date"], r, &looks) } }
            if let c = (s.at(.dxPara, p.location) as XBox?)?.node.first("pPrChange"), looks.last.map({ NSMaxRange($0.range) < NSMaxRange(p) }) ?? true { add(.look, c["w:author"] ?? "", c["w:date"], p, &looks) }
            let e = NSRange(location: NSMaxRange(p) - 1, length: 1)
            if let m = Review.markOf((s.at(.dxRun, e.location) as XBox?)?.node) { add(m.gone ? .cut : .add, m.node["w:author"] ?? "", m.node["w:date"], e, &out) }
        }
        return (out + looks).sorted { $0.range.location < $1.range.location }
    }

    // MARK: Решение

    func resolve(_ e: Edit, accept: Bool) { resolve([e], accept: accept, accept ? "Правка принята" : "Правка отклонена") }
    func resolveAll(accept: Bool) {
        let l = findEdits()
        guard !l.isEmpty else { NSSound.beep(); return }
        let a = NSAlert()
        a.messageText = Tf(accept ? "Принять все исправления: %@?" : "Отклонить все исправления: %@?", String(l.count))
        a.informativeText = T(accept ? "Вписанное станет обычным текстом, убранное исчезнет. Это касается всего документа, шаг можно отменить." : "Вписанное исчезнет, убранное вернётся. Это касается всего документа, шаг можно отменить.")
        a.addButton(withTitle: T(accept ? "Принять все" : "Отклонить все")); a.addButton(withTitle: T("Отмена"))
        if a.runModal() == .alertFirstButtonReturn { resolve(l, accept: accept, accept ? "Правки приняты" : "Правки отклонены") }
    }
    func resolve(_ l: [Edit], accept: Bool, _ name: String) {
        closeHead(); unpick(); goHome()
        let u = undo, many = l.count > 1, at = sel.location
        u?.beginUndoGrouping(); defer { u?.endUndoGrouping(); u?.setActionName(T(name)); reviewNow() }
        if many { bulk = true }
        // С конца: сделанное не сдвигает то, что впереди
        for e in l.sorted(by: { $0.range.location == $1.range.location ? $0.kind == .look && $1.kind != .look : $0.range.location > $1.range.location }) where NSMaxRange(e.range) <= store.length {
            switch e.kind {
            case .look: relook(e.range, accept, name)
            case .add: accept ? keep(e.range, name) : drop(e.range, false, name)
            case .cut: accept ? drop(e.range, true, name) : keep(e.range, name)
            }
        }
        if many { endBulk() }
        pane?.setSelectedRange(NSRange(location: min(at, max(0, store.length - 1)), length: 0))
    }
    /// Текст остаётся, пометки снимаются
    private func keep(_ r: NSRange, _ name: String) {
        change(r, name) { s in
            var l: [(NSRange, [InBox])] = [], runs: [(NSRange, XNode)] = []
            s.enumerateAttribute(.dxIn, in: r) { v, q, _ in if let p = v as? InPath { l.append((q, p.list)) } }
            s.enumerateAttribute(.dxRun, in: r) { v, q, _ in if let n = (v as? XBox)?.node, Review.markOf(n) != nil { runs.append((q, n)) } }
            for (q, b) in l {
                // Чужое вписанное, которое потом убрали: возвращённое остаётся вписанным
                let n = b.contains { $0.gone } ? b.filter { !$0.gone } : b.filter { !$0.added }
                if n.isEmpty { s.removeAttribute(.dxIn, range: q) } else { s.addAttribute(.dxIn, value: InPath(n), range: q) }
            }
            for (q, n) in runs { let c = n.copy(); c.kids.removeAll { ["ins", "del", "moveFrom", "moveTo"].contains($0.local) }; s.addAttribute(.dxRun, value: XBox(c), range: q) }
            self.now.dress(r)
        }
    }
    /// Текст уходит вместе с пометками
    private func drop(_ r: NSRange, _ gone: Bool, _ name: String) {
        for p in store.pars(r).reversed() {
            let tail = NSRange(location: NSMaxRange(p) - 1, length: 1), q = NSIntersectionRange(r, NSRange(location: p.location, length: p.length - 1))
            if NSLocationInRange(tail.location, r) { if joins(tail.location) { replace(tail, NSAttributedString(), name) } else { keep(tail, name) } }
            if q.length > 0 { let risk = atRisk(q); replace(q, NSAttributedString(), name); if !risk.isEmpty { rescue(risk, q.location) } }
        }
    }
    private func relook(_ r: NSRange, _ accept: Bool, _ name: String) {
        change(r, name) { s in
            var runs: [(NSRange, XNode)] = []
            s.enumerateAttribute(.dxRun, in: r) { v, q, _ in if let n = (v as? XBox)?.node, n.first("rPrChange") != nil { runs.append((q, n)) } }
            for (q, n) in runs {
                let c = n.copy(), old = c.first("rPrChange")?.first("rPr")
                if accept { c.remove("rPrChange") } else { c.kids = c.kids.filter { ["ins", "del", "moveFrom", "moveTo"].contains($0.local) } + (old?.kids ?? []) }
                s.addAttribute(.dxRun, value: XBox(c), range: q)
            }
            for p in s.pars(r) {
                guard let n = (s.at(.dxPara, p.location) as XBox?)?.node, let x = n.first("pPrChange"), NSMaxRange(p) <= NSMaxRange(r) else { continue }
                let c = n.copy()
                if accept { c.remove("pPrChange") } else { c.kids = (x.first("pPr")?.kids.map { $0.copy() } ?? []) + c.kids.filter { ["rPr", "sectPr"].contains($0.local) } }
                s.addAttribute(.dxPara, value: XBox(c), range: p)
            }
            self.now.dress(r)
        }
    }

    // MARK: Переход

    func jump(_ r: NSRange) {
        closeHead(); unpick(); goHome()
        guard let p = pane else { return }
        p.setSelectedRange(NSRange(location: min(r.location, max(0, store.length - 1)), length: 0))
        p.scrollRangeToVisible(NSRange(location: r.location, length: min(r.length, max(0, store.length - r.location))))
        p.window?.makeFirstResponder(p)
        update()
    }
    /// Правка, на которой стоит курсор
    var editHere: Edit? { let i = sel.location; return changes.first { NSLocationInRange(i, $0.range) } ?? changes.first { NSMaxRange($0.range) == i } }
    func stepEdit(_ d: Int) {
        let i = sel.location, now = editHere
        let next = d > 0 ? changes.first { $0.range.location > i && $0 != now } : changes.last { $0.range.location < i && $0 != now }
        guard let e = next ?? (d > 0 ? changes.first : changes.last) else { NSSound.beep(); return }
        jump(e.range)
    }
    func decide(_ accept: Bool) {
        reviewNow()
        guard let e = editHere else { stepEdit(1); return }
        resolve(e, accept: accept)
        if let n = changes.first(where: { $0.range.location >= e.range.location }) ?? changes.first { jump(n.range) }
    }
    func reviewSoon() {
        guard !reviewing else { return }
        reviewing = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { [weak self] in self?.reviewing = false; self?.reviewNow() }
    }
    func reviewNow() {
        let e = findEdits(), r = findRemarks()
        if e != changes { changes = e }
        if r != remarks { remarks = r }
        let l = r.map { (range: $0.range, color: Review.onPaper($0.author), strong: $0.id == focus) }
        pages.layout.tints = l
        for s in pages.sheets { for v in s.views { v.needsDisplay = true } }
    }
}
