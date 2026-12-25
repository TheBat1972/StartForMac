// Примечания. Текст лежит в comments.xml, ответы и отметка «решено» — в commentsExtended.xml, а место в документе помечено в самом тексте.
import AppKit

struct Remark: Identifiable, Equatable {
    var id: String, author: String, initials: String, date: Date?, text: String, range: NSRange, para: String, done = false, replies: [Remark] = []
}

extension Editor {
    private static let w14 = "http://schemas.microsoft.com/office/word/2010/wordml", w15 = "http://schemas.microsoft.com/office/word/2012/wordml"
    private var remarkPart: String? { book.pack.related(book.pack.main, "comments") }
    private var extraPart: String? { book.pack.related(book.pack.main, "commentsExtended") }

    // MARK: Чтение

    private static func plain(_ p: XNode) -> String {
        var o = ""
        for r in p.all("r") {
            for k in r.kids {
                switch k.local {
                case "t": o += k.innerText
                case "br": o += "\n"
                case "tab": o += "\t"
                default: break
                }
            }
        }
        return o
    }

    func findRemarks() -> [Remark] {
        guard let part = remarkPart, let t = book.pack.tree(part) else { return [] }
        let s = scene.store, all = NSRange(location: 0, length: s.length)
        var from: [String: Int] = [:], to: [String: Int] = [:], ref: [String: Int] = [:]
        s.enumerateAttribute(.dxMarks, in: all) { v, r, _ in
            for n in (v as? Marks)?.nodes ?? [] { guard let i = n["w:id"] else { continue }; if n.local == "commentRangeStart" { from[i] = r.location } else if n.local == "commentRangeEnd" { to[i] = r.location } }
        }
        s.enumerateAttribute(.dxObj, in: all) { v, r, _ in if let i = (v as? OBox)?.node.first("commentReference")?["w:id"] { ref[i] = r.location } }
        var done = Set<String>(), up: [String: String] = [:]
        for x in extraPart.flatMap({ book.pack.tree($0) })?.elements ?? [] {
            guard let p = x["w15:paraId"] else { continue }
            if ["1", "true"].contains(x["w15:done"] ?? "") { done.insert(p) }
            if let u = x["w15:paraIdParent"] { up[p] = u }
        }
        var list: [Remark] = []
        for c in t.all("comment") {
            guard let i = c["w:id"], let end = ref[i] ?? to[i] ?? from[i] else { continue }
            let a = from[i] ?? end, z = max(a, to[i] ?? end), ps = c.all("p"), name = c["w:author"] ?? ""
            let words = ps.map { Editor.plain($0) }.joined(separator: "\n")
            let k = ps.last?["w14:paraId"] ?? ""
            list.append(Remark(id: i, author: name, initials: c["w:initials"] ?? Review.initials(name), date: Review.date(c["w:date"]), text: words, range: NSRange(location: a, length: z - a), para: k, done: done.contains(k)))
        }
        let known = Set(list.map { $0.para })
        var top: [Remark] = list.filter { r in
            guard !r.para.isEmpty, let u = up[r.para] else { return true }
            return !known.contains(u)
        }
        for r in list where !r.para.isEmpty {
            guard var u = up[r.para] else { continue }
            while let n = up[u] { u = n }
            if let k = top.firstIndex(where: { $0.para == u && $0.id != r.id }) { top[k].replies.append(r) }
        }
        return top.sorted { a, b in a.range.location != b.range.location ? a.range.location < b.range.location : (Int(a.id) ?? 0) < (Int(b.id) ?? 0) }
    }

    // MARK: Запись

    /// Замена частей без перекладки страниц: на вид текста примечания не влияют
    func swapQuiet(_ l: [(part: String, tree: XNode)], _ name: String) {
        var was: [(part: String, tree: XNode)] = []
        for x in l { if let t = book.pack.tree(x.part) { was.append((part: x.part, tree: t)) }; book.pack.put(x.part, x.tree) }
        outside(name) { e in e.swapQuiet(was, name) }
        pages.feetChanged()
        reviewSoon()
    }
    private func parts() -> (main: String, more: String) {
        let m = book.pack.main
        if remarkPart == nil {
            book.pack.put("word/comments.xml", Root.w("comments"), type: Pack.ct + "comments+xml")
            book.pack.addRel(m, kind: "comments", target: "word/comments.xml")
        }
        if extraPart == nil {
            book.pack.put("word/commentsExtended.xml", XNode("w15:commentsEx", [(k: "xmlns:w15", v: Editor.w15)]), type: Pack.ct + "commentsExtended+xml")
            book.pack.addRel(m, kind: "commentsExtended", target: "word/commentsExtended.xml", type: "http://schemas.microsoft.com/office/2011/relationships/commentsExtended")
        }
        return (main: remarkPart ?? "word/comments.xml", more: extraPart ?? "word/commentsExtended.xml")
    }
    private static func key() -> String { String(format: "%08X", UInt32.random(in: 0x1000_0000...0x7FFF_FFF0)) }
    private static func words(_ s: String, _ k: String) -> [XNode] {
        let l = s.components(separatedBy: "\n")
        return l.enumerated().map { (i, t) -> XNode in
            var kids: [XNode] = []
            if i == 0 { kids.append(W("r", nil, [], [W("annotationRef")])) }
            kids += Writer.runs(t, nil)
            // По метке последнего абзаца Word связывает примечание с ответами
            return XNode("w:p", i == l.count - 1 ? [(k: "xmlns:w14", v: Editor.w14), (k: "w14:paraId", v: k)] : [], kids)
        }
    }
    /// Запись о примечании во второй части. Если у него ещё нет метки, она появляется
    private func entry(_ t: XNode, _ x: XNode, _ id: String) -> XNode? {
        guard let p = t.all("comment").first(where: { $0["w:id"] == id })?.all("p").last else { return nil }
        if p["w14:paraId"] == nil { p.attrs += [(k: "xmlns:w14", v: Editor.w14), (k: "w14:paraId", v: Editor.key())] }
        let k = p["w14:paraId"] ?? ""
        if let e = x.kids.first(where: { $0["w15:paraId"] == k }) { return e }
        let e = XNode("w15:commentEx", [(k: "w15:paraId", v: k), (k: "w15:done", v: "0")])
        x.kids.append(e)
        return e
    }
    func addRemark(_ text: String, to parent: Remark? = nil) {
        let words = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !words.isEmpty else { return }
        closeHead(); goHome()
        let p = parts()
        guard let t = book.pack.tree(p.main)?.copy(), let x = book.pack.tree(p.more)?.copy() else { return }
        var r = parent?.range ?? sel
        if parent == nil, r.length == 0, let v = pane { r = v.selectionRange(forProposedRange: r, granularity: .selectByWord); if (store.string as NSString).substring(with: r).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { r.length = 0 } }
        // Знак конца абзаца в примечание не входит
        while r.length > 0, (store.string as NSString).character(at: NSMaxRange(r) - 1) == 10 { r.length -= 1 }
        let id = String((t.all("comment").compactMap { Int($0["w:id"] ?? "") }.max() ?? -1) + 1)
        t.kids.append(W("comment", nil, [("id", id), ("author", Review.me), ("date", Review.stamp), ("initials", Review.initials(Review.me))], Editor.words(words, Editor.key())))
        guard let e = entry(t, x, id) else { return }
        if let q = parent, let up = entry(t, x, q.id) { e["w15:paraIdParent"] = up["w15:paraId"] ?? "" }
        let u = undo, keep = sel
        u?.beginUndoGrouping(); defer { u?.endUndoGrouping(); u?.setActionName(T("Примечание")) }
        swapQuiet([(part: p.main, tree: t), (part: p.more, tree: x)], "Примечание")
        let start = W("commentRangeStart", nil, [("id", id)]), stop = W("commentRangeEnd", nil, [("id", id)])
        // Ответ встаёт сразу за последним знаком примечания, на которое отвечают
        var at = NSMaxRange(r)
        while at < store.length, (store.at(.dxObj, at) as OBox?)?.node.first("commentReference") != nil { at += 1 }
        let sign = piece("\u{FFFC}", [.dxObj: OBox(W("r", nil, [], [W("commentReference", nil, [("id", id)])])), .attachment: Art.empty(), .dxMarks: Marks(r.length > 0 ? [stop] : [start, stop])])
        sign.removeAttribute(.dxIn, range: NSRange(location: 0, length: 1))
        guard replace(NSRange(location: at, length: 0), sign, "Примечание") else { return }
        if r.length > 0 {
            let one = NSRange(location: r.location, length: 1)
            change(one, "Примечание") { s in s.addAttribute(.dxMarks, value: Marks(((s.at(.dxMarks, one.location) as Marks?)?.nodes ?? []) + [start]), range: one) }
        }
        pane?.setSelectedRange(keep)
        focus = parent?.id ?? id
        reviewNow()
    }
    func editRemark(_ id: String, _ text: String) {
        let p = parts()
        guard let t = book.pack.tree(p.main)?.copy(), let c = t.all("comment").first(where: { $0["w:id"] == id }) else { return }
        let k = c.all("p").last?["w14:paraId"] ?? Editor.key()
        c.kids = Editor.words(text.trimmingCharacters(in: .whitespacesAndNewlines), k)
        swapQuiet([(part: p.main, tree: t)], "Примечание")
        reviewNow()
    }
    func finishRemark(_ id: String, _ on: Bool) {
        let p = parts()
        guard let t = book.pack.tree(p.main)?.copy(), let x = book.pack.tree(p.more)?.copy(), let e = entry(t, x, id) else { return }
        e["w15:done"] = on ? "1" : "0"
        swapQuiet([(part: p.main, tree: t), (part: p.more, tree: x)], on ? "Примечание решено" : "Примечание открыто")
        reviewNow()
    }
    func removeRemarks(_ ids: Set<String>) {
        guard !ids.isEmpty else { return }
        closeHead(); goHome()
        let p = parts()
        guard let t = book.pack.tree(p.main)?.copy(), let x = book.pack.tree(p.more)?.copy() else { return }
        let u = undo, keep = sel.location
        u?.beginUndoGrouping(); defer { u?.endUndoGrouping(); u?.setActionName(T("Удаление примечания")) }
        let dead = Set(t.all("comment").filter { ids.contains($0["w:id"] ?? "") }.compactMap { $0.all("p").last?["w14:paraId"] })
        t.kids.removeAll { $0.local == "comment" && ids.contains($0["w:id"] ?? "") }
        x.kids.removeAll { dead.contains($0["w15:paraId"] ?? "") }
        swapQuiet([(part: p.main, tree: t), (part: p.more, tree: x)], "Удаление примечания")
        func alien(_ n: XNode) -> Bool { !(n.local.hasPrefix("commentRange") && ids.contains(n["w:id"] ?? "")) }
        var signs: [Int] = [], marks: [(NSRange, [XNode])] = []
        let all = NSRange(location: 0, length: store.length)
        store.enumerateAttribute(.dxObj, in: all) { v, r, _ in if let i = (v as? OBox)?.node.first("commentReference")?["w:id"], ids.contains(i) { signs.append(r.location) } }
        store.enumerateAttribute(.dxMarks, in: all) { v, r, _ in if let m = v as? Marks, m.nodes.contains(where: { !alien($0) }) { marks.append((r, m.nodes.filter(alien))) } }
        for (r, l) in marks { change(r, "Удаление примечания") { s in if l.isEmpty { s.removeAttribute(.dxMarks, range: r) } else { s.addAttribute(.dxMarks, value: Marks(l), range: r) } } }
        for i in signs.sorted(by: >) {
            // Метки соседей, стоявшие на этом знаке, переходят к следующему
            let rest = (store.at(.dxMarks, i) as Marks?)?.nodes ?? []
            if !rest.isEmpty, i + 1 < store.length {
                let n = NSRange(location: i + 1, length: 1)
                change(n, "Удаление примечания") { s in s.addAttribute(.dxMarks, value: Marks(rest + ((s.at(.dxMarks, n.location) as Marks?)?.nodes ?? [])), range: n) }
            }
            replace(NSRange(location: i, length: 1), NSAttributedString(), "Удаление примечания")
        }
        pane?.setSelectedRange(NSRange(location: max(0, min(keep - signs.filter { $0 < keep }.count, store.length - 1)), length: 0))
        reviewNow()
    }
    func removeAllRemarks() {
        let ids = Set(remarks.flatMap { [$0.id] + $0.replies.map { $0.id } })
        guard !ids.isEmpty else { NSSound.beep(); return }
        let a = NSAlert()
        a.messageText = T("Удалить все примечания?")
        a.informativeText = Tf("Будут удалены все примечания этого документа вместе с ответами: %@. Текст документа не изменится, шаг можно отменить.", String(ids.count))
        a.addButton(withTitle: T("Удалить")); a.addButton(withTitle: T("Отмена"))
        if a.runModal() == .alertFirstButtonReturn { removeRemarks(ids) }
    }
    func startRemark() { closeHead(); goHome(); side = true; drafting = true }
    func stepRemark(_ d: Int) {
        let i = sel.location, l = remarks
        guard let r = (d > 0 ? l.first { $0.range.location > i } : l.last { $0.range.location < i }) ?? (d > 0 ? l.first : l.last) else { NSSound.beep(); return }
        side = true; focus = r.id
        jump(r.range)
    }
}
