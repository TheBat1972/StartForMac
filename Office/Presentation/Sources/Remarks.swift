// Примечания: чтение и запись обоих форматов PowerPoint.
// Прежний (commentAuthors.xml, comments/comment1.xml) открывают все версии, новый (authors.xml, modernComment_….xml) — PowerPoint 365.
// В одном файле оба жить не могут, поэтому пишется тот, что в презентации уже есть, а если примечаний нет — прежний.
import AppKit

struct Remark: Identifiable, Equatable {
    let id: String                 // у прежних — «автор:номер», у новых — GUID
    var author: String, initials: String, date: Date?, text: String
    var at: CGPoint?               // в пунктах слайда
    var done = false
    var replies: [Remark] = []
}

enum Remarks {
    private static let p188 = "http://schemas.microsoft.com/office/powerpoint/2018/8/main", rels18 = "http://schemas.microsoft.com/office/2018/10/relationships/"
    private static let threadURI = "{C676402C-5697-4E1C-873F-D02D1690AC5C}", ownURI = "{5B0F3C1E-7C52-4B7B-9A51-6D3E0B9A2F47}", creationURI = "{BB962C8B-B14F-4D97-AF65-F5344CB8AC3E}"

    static var me: String {
        get { let s = UserDefaults.standard.string(forKey: "reviewName") ?? ""; return s.isEmpty ? NSFullUserName() : s }
        set { UserDefaults.standard.set(newValue.trimmingCharacters(in: .whitespaces), forKey: "reviewName") }
    }
    static func initials(_ n: String) -> String { let s = n.split(separator: " ").prefix(2).compactMap { $0.first }.map { String($0) }.joined().uppercased(); return s.isEmpty ? "?" : s }

    // MARK: Время

    private static func clock(_ f: String, utc: Bool) -> DateFormatter { let d = DateFormatter(); d.locale = Locale(identifier: "en_US_POSIX"); d.dateFormat = f; if utc { d.timeZone = TimeZone(identifier: "UTC") }; return d }
    private static let local = clock("yyyy-MM-dd'T'HH:mm:ss", utc: false), world = clock("yyyy-MM-dd'T'HH:mm:ss", utc: true)
    private static func date(_ s: String?, utc: Bool) -> Date? { s.flatMap { (utc ? world : local).date(from: String($0.prefix(19))) } }

    // MARK: Чтение

    static func isModern(_ d: Deck) -> Bool {
        d.rels(d.presPart).contains { $0.kind == "authors" } || d.slides.contains { s in d.rels(s).contains { $0.kind == "comments" && $0.type.contains("/2018/") } }
    }
    static func any(_ d: Deck, _ slide: String) -> Bool { d.rels(slide).contains { $0.kind == "comments" } }

    static func list(_ d: Deck, _ slide: String) -> [Remark] {
        guard let p = d.related(slide, "comments"), let t = d.tree(p) else { return [] }
        return t.namespaced18 ? modern(d, t) : old(d, t)
    }
    private static func old(_ d: Deck, _ t: XNode) -> [Remark] {
        var names: [String: (String, String)] = [:]
        for a in d.related(d.presPart, "commentAuthors").flatMap({ d.tree($0) })?.all("cmAuthor") ?? [] { names[a["id"] ?? ""] = (a["name"] ?? "", a["initials"] ?? "") }
        var out: [Remark] = [], place: [String: Int] = [:]
        for c in t.all("cm") {
            let a = names[c["authorId"] ?? ""] ?? (T("Без имени"), "?")
            var at: CGPoint?
            if let p = c.first("pos"), let x = p.dbl("x"), let y = p.dbl("y") { at = CGPoint(x: x / 8, y: y / 8) }       // 576 долей в дюйме
            let r = Remark(id: key(c), author: a.0, initials: a.1.isEmpty ? initials(a.0) : a.1, date: date(c["dt"], utc: false), text: c.first("text")?.innerText ?? "", at: at,
                           done: c.descend("review")?.flag("done") ?? false)
            if let p = c.descend("parentCm"), let i = place[(p["authorId"] ?? "") + ":" + (p["idx"] ?? "")] { out[i].replies.append(r); place[r.id] = i } else { place[r.id] = out.count; out.append(r) }
        }
        return out
    }
    private static func key(_ c: XNode) -> String { (c["authorId"] ?? "") + ":" + (c["idx"] ?? "") }

    private static func modern(_ d: Deck, _ t: XNode) -> [Remark] {
        var names: [String: (String, String)] = [:]
        for a in d.related(d.presPart, "authors").flatMap({ d.tree($0) })?.all("author") ?? [] { names[a["id"] ?? ""] = (a["name"] ?? "", a["initials"] ?? "") }
        func one(_ c: XNode) -> Remark {
            let a = names[c["authorId"] ?? ""] ?? (T("Без имени"), "?")
            var at: CGPoint?
            if let p = c.first("pos"), let x = p.dbl("x"), let y = p.dbl("y") { at = CGPoint(x: x / 12700, y: y / 12700) }
            let words = c.first("txBody")?.all("p").map { p in p.elements.map { $0.local == "br" ? "\n" : ($0.first("t")?.innerText ?? "") }.joined() }.joined(separator: "\n") ?? ""
            return Remark(id: c["id"] ?? "", author: a.0, initials: a.1.isEmpty ? initials(a.0) : a.1, date: date(c["created"], utc: true), text: words, at: at, done: ["resolved", "closed"].contains(c["status"] ?? ""))
        }
        return t.all("cm").map { c in
            var r = one(c)
            r.replies = c.first("replyLst")?.all("reply").map { one($0) } ?? []
            // Новое примечание бывает привязано к объекту, а не к точке
            if r.at == nil, let o = c.first("deMkLst")?.descend("spMk")?["id"] { r.at = spot(d, t, o) }
            return r
        }
    }
    private static func spot(_ d: Deck, _ t: XNode, _ id: String) -> CGPoint? {
        for s in d.slides where d.related(s, "comments").flatMap({ d.tree($0) }) === t {
            guard let n = d.tree(s)?.at("cSld/spTree")?.kids.first(where: { Editor.animID($0) == id }), let f = Frame(n.at("spPr/xfrm") ?? n.first("xfrm")) else { return nil }
            return CGPoint(x: f.x, y: f.y)
        }
        return nil
    }

    // MARK: Запись. Всё вызывается внутри правки

    private static func guid() -> String { "{" + UUID().uuidString + "}" }
    private static func body(_ s: String) -> String {
        "<p188:txBody><a:bodyPr/><a:lstStyle/>" + s.components(separatedBy: "\n").map { "<a:p>" + ($0.isEmpty ? "" : "<a:r><a:rPr lang=\"ru-RU\"/><a:t>\(Snip.esc($0))</a:t></a:r>") + "</a:p>" }.joined() + "</p188:txBody>"
    }
    private static let spaces = "xmlns:a=\"http://schemas.openxmlformats.org/drawingml/2006/main\" xmlns:r=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships\" "

    /// Часть с примечаниями слайда, новая или уже имеющаяся
    private static func file(_ d: Deck, _ slide: String) -> XNode {
        if let p = d.related(slide, "comments") { return d.edit(p) }
        let dir = Deck.dir(d.presPart) + "comments/"
        if isModern(d) {
            let n = d.freeName(like: dir + "modernComment_1.xml")
            d.putXML(n, XNode.make("<p188:cmLst \(spaces)xmlns:p188=\"\(p188)\"/>"), contentType: "application/vnd.ms-powerpoint.comments+xml")
            d.addRel(slide, kind: "comments", target: n, fullType: rels18 + "comments")
            return d.edit(n)
        }
        let n = d.freeName(like: dir + "comment1.xml")
        d.putXML(n, XNode.make("<p:cmLst \(spaces)xmlns:p=\"http://schemas.openxmlformats.org/presentationml/2006/main\"/>"), contentType: Deck.ctPre + "comments+xml")
        d.addRel(slide, kind: "comments", target: n)
        return d.edit(n)
    }
    private static func author(_ d: Deck, _ modern: Bool) -> XNode {
        let kind = modern ? "authors" : "commentAuthors", name = me
        if d.related(d.presPart, kind) == nil {
            let n = Deck.dir(d.presPart) + kind + ".xml"
            if modern {
                d.putXML(n, XNode.make("<p188:authorLst \(spaces)xmlns:p188=\"\(p188)\"/>"), contentType: "application/vnd.ms-powerpoint.authors+xml")
                d.addRel(d.presPart, kind: kind, target: n, fullType: rels18 + kind)
            } else {
                d.putXML(n, XNode.make("<p:cmAuthorLst \(spaces)xmlns:p=\"http://schemas.openxmlformats.org/presentationml/2006/main\"/>"), contentType: Deck.ctPre + "commentAuthors+xml")
                d.addRel(d.presPart, kind: kind, target: n)
            }
        }
        let t = d.edit(d.related(d.presPart, kind) ?? "")
        if let a = t.elements.first(where: { $0["name"] == name }) { return a }
        let a: XNode
        if modern { a = XNode("p188:author", [(k: "id", v: guid()), (k: "name", v: name), (k: "initials", v: initials(name)), (k: "userId", v: name), (k: "providerId", v: "None")]) } else {
            let id = (t.elements.compactMap { $0.int("id") }.max() ?? -1) + 1
            a = XNode("p:cmAuthor", [(k: "id", v: String(id)), (k: "name", v: name), (k: "initials", v: initials(name)), (k: "lastIdx", v: "0"), (k: "clrIdx", v: String(id % 8))])
        }
        t.kids.append(a)
        return a
    }

    /// parent — ответ на это примечание
    @discardableResult static func add(_ d: Deck, _ slide: String, _ text: String, at q: CGPoint, parent: String? = nil) -> String? {
        let t = file(d, slide), new = t.namespaced18, a = author(d, new), who = a["id"] ?? "0"
        if new {
            let id = guid(), now = world.string(from: Date()) + ".000"
            if let p = parent {
                guard let c = t.all("cm").first(where: { $0["id"] == p }) else { return nil }
                c.ensure("p188:replyLst", before: ["txBody", "extLst"]).kids.append(XNode.make("<p188:reply id=\"\(id)\" authorId=\"\(who)\" created=\"\(now)\">\(body(text))</p188:reply>"))
                return id
            }
            let m = moniker(d, slide)
            t.insert(XNode.make("<p188:cm id=\"\(id)\" authorId=\"\(who)\" created=\"\(now)\"><pc:sldMkLst xmlns:pc=\"http://schemas.microsoft.com/office/powerpoint/2013/main/command\"><pc:docMk/><pc:sldMk cId=\"\(m.0)\" sldId=\"\(m.1)\"/></pc:sldMkLst><p188:pos x=\"\(emu(Double(q.x)))\" y=\"\(emu(Double(q.y)))\"/>\(body(text))</p188:cm>"), before: ["extLst"])
            return id
        }
        let idx = max(a.int("lastIdx") ?? 0, t.all("cm").filter { $0["authorId"] == who }.compactMap { $0.int("idx") }.max() ?? 0) + 1
        a["lastIdx"] = String(idx)
        let up = parent.map { p -> String in let v = p.split(separator: ":").map(String.init); return v.count == 2 ? "<p15:parentCm authorId=\"\(v[0])\" idx=\"\(v[1])\"/>" : "" } ?? ""
        let bias = -TimeZone.current.secondsFromGMT() / 60
        let n = XNode.make("<p:cm authorId=\"\(who)\" dt=\"\(local.string(from: Date())).000\" idx=\"\(idx)\"><p:pos x=\"\(Int(q.x * 8))\" y=\"\(Int(q.y * 8))\"/><p:text>\(Snip.esc(text))</p:text><p:extLst><p:ext uri=\"\(threadURI)\"><p15:threadingInfo xmlns:p15=\"http://schemas.microsoft.com/office/powerpoint/2012/main\" timeZoneBias=\"\(bias)\">\(up)</p15:threadingInfo></p:ext></p:extLst></p:cm>")
        t.insert(n, before: ["extLst"])
        return key(n)
    }
    /// Как новый формат узнаёт слайд: номер в презентации и метка внутри самого слайда
    private static func moniker(_ d: Deck, _ slide: String) -> (String, String) {
        let rid = d.rels(d.presPart).first { $0.kind == "slide" && $0.target == slide }?.id
        let id = d.pres.first("sldIdLst")?.all("sldId").first { $0.rAttr("id") == rid }?["id"] ?? "256"
        if let c = d.tree(slide)?.at("cSld/extLst")?.descend("creationId")?["val"] { return (c, id) }
        let c = String(UInt32.random(in: 1...UInt32.max))
        d.edit(slide).first("cSld")?.ensure("p:extLst").kids.append(XNode.make("<p:ext uri=\"\(creationURI)\"><p14:creationId xmlns:p14=\"http://schemas.microsoft.com/office/powerpoint/2010/main\" val=\"\(c)\"/></p:ext>"))
        return (c, id)
    }

    private static func find(_ t: XNode, _ id: String) -> XNode? {
        if !t.namespaced18 { return t.all("cm").first { key($0) == id } }
        for c in t.all("cm") { if c["id"] == id { return c }; if let r = c.first("replyLst")?.all("reply").first(where: { $0["id"] == id }) { return r } }
        return nil
    }
    static func edit(_ d: Deck, _ slide: String, _ id: String, _ text: String) {
        guard let p = d.related(slide, "comments") else { return }
        let t = d.edit(p)
        guard let c = find(t, id) else { return }
        if t.namespaced18 { c.remove("txBody"); c.insert(XNode.make(body(text)), before: ["extLst"]) } else { c.first("text")?.kids = [.textNode(text)] }
    }
    static func done(_ d: Deck, _ slide: String, _ id: String, _ on: Bool) {
        guard let p = d.related(slide, "comments") else { return }
        let t = d.edit(p)
        guard let c = find(t, id) else { return }
        if t.namespaced18 { c["status"] = on ? "resolved" : nil; return }
        // В прежнем формате отметки «решено» нет: она хранится рядом, и видит её только эта программа
        c.first("extLst")?.kids.removeAll { $0["uri"] == ownURI }
        if on { c.ensure("p:extLst").kids.append(XNode.make("<p:ext uri=\"\(ownURI)\"><rv:review xmlns:rv=\"urn:presentation:review\" done=\"1\"/></p:ext>")) }
        if c.first("extLst")?.elements.isEmpty == true { c.remove("extLst") }
    }
    static func remove(_ d: Deck, _ slide: String, _ ids: Set<String>) {
        guard let p = d.related(slide, "comments") else { return }
        let t = d.edit(p)
        if t.namespaced18 {
            t.kids.removeAll { $0.local == "cm" && ids.contains($0["id"] ?? "") }
            for c in t.all("cm") { if let l = c.first("replyLst") { l.kids.removeAll { ids.contains($0["id"] ?? "") }; if l.elements.isEmpty { c.remove("replyLst") } } }
        } else {
            // Вместе с примечанием уходят и ответы на него
            var gone = ids
            for c in t.all("cm") { if let q = c.descend("parentCm"), gone.contains((q["authorId"] ?? "") + ":" + (q["idx"] ?? "")) { gone.insert(key(c)) } }
            t.kids.removeAll { $0.local == "cm" && gone.contains(key($0)) }
        }
        if t.all("cm").isEmpty { drop(d, slide) }
    }
    /// Пустой список примечаний в файле не остаётся
    static func drop(_ d: Deck, _ slide: String) {
        for r in d.rels(slide) where r.kind == "comments" { d.removeRel(slide, id: r.id); d.removePart(r.target) }
    }
}

extension XNode {
    /// Список примечаний нового формата
    var namespaced18: Bool { attrs.contains { $0.k.hasPrefix("xmlns") && $0.v.contains("/powerpoint/2018/8/main") && (name.hasPrefix($0.k.dropFirst(6) + ":") || $0.k == "xmlns") } }
}

// MARK: - Действия

extension Editor {
    var remarks: [Remark] { part.map { Remarks.list(deck, $0) } ?? [] }

    /// Место нового примечания: у выбранного объекта, а без него — лесенкой от левого верхнего угла
    private var remarkSpot: CGPoint {
        if let i = selection.first, let f = renderer?.topFrame(i) { return CGPoint(x: min(max(4, f.x + f.w - 10), Double(deck.size.width) - 24), y: max(4, f.y - 10)) }
        let n = Double(remarks.count % 8)
        return CGPoint(x: 8 + n * 14, y: 8 + n * 14)
    }
    func addRemark(_ s: String, to parent: String? = nil) {
        let text = s.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let p = part, !text.isEmpty else { return }
        commit()
        let q = parent == nil ? remarkSpot : remarks.first { $0.id == parent }?.at ?? .zero
        var id: String?
        edit(parent == nil ? "Примечание" : "Ответ на примечание") { id = Remarks.add(deck, p, text, at: q, parent: parent) }
        remark = parent ?? id
    }
    func changeRemark(_ id: String, _ s: String) {
        let text = s.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let p = part, !text.isEmpty else { return }
        edit("Правка примечания") { Remarks.edit(deck, p, id, text) }
    }
    func resolveRemark(_ id: String, _ on: Bool) { guard let p = part else { return }; edit(on ? "Примечание решено" : "Примечание открыто снова") { Remarks.done(deck, p, id, on) } }
    func removeRemark(_ id: String) { guard let p = part else { return }; edit("Удаление примечания") { Remarks.remove(deck, p, [id]) }; if remark == id { remark = nil } }

    enum RemarkScope { case done, slide, all }
    func removeRemarks(_ w: RemarkScope) {
        let list = w == .slide ? [part].compactMap { $0 } : slides
        var gone: [(String, Set<String>)] = [], n = 0
        for p in list { let ids = Remarks.list(deck, p).filter { w != .done || $0.done }.map { $0.id }; if !ids.isEmpty { gone.append((p, Set(ids))); n += ids.count } }
        guard n > 0 else { NSSound.beep(); return }
        let a = NSAlert()
        a.messageText = Tf("Удалить примечания: %@?", String(n))
        a.informativeText = T(w == .slide ? "Будут удалены все примечания этого слайда вместе с ответами. Это можно отменить: ⌘Z." : (w == .done ? "Будут удалены решённые примечания во всей презентации. Это можно отменить: ⌘Z." : "Будут удалены все примечания во всей презентации вместе с ответами. Это можно отменить: ⌘Z."))
        a.addButton(withTitle: T("Удалить")); a.addButton(withTitle: T("Отмена"))
        guard a.runModal() == .alertFirstButtonReturn else { return }
        edit("Удаление примечаний") { for g in gone { Remarks.remove(deck, g.0, g.1) } }
        remark = nil
    }

    /// К следующему или предыдущему открытому примечанию, по всей презентации по кругу
    func nextRemark(_ d: Int) {
        let all = slides.enumerated().flatMap { s in Remarks.list(deck, s.element).filter { !$0.done || showDone }.map { (slide: s.offset, id: $0.id) } }
        guard !all.isEmpty else { NSSound.beep(); return }
        var to: Int
        if let i = all.firstIndex(where: { $0.slide == index && $0.id == remark }) { to = (i + d + all.count) % all.count }
        else if d > 0 { to = all.firstIndex { $0.slide >= index } ?? 0 } else { to = all.lastIndex { $0.slide <= index } ?? all.count - 1 }
        to = min(max(0, to), all.count - 1)
        if all[to].slide != index { go(all[to].slide) }
        remark = all[to].id
        side = .remarks
    }
}
