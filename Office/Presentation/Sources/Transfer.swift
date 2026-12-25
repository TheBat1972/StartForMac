// Перенос из одной презентации в другую: объект или слайд уходит вместе со всем, на что ссылается, — картинками, видео, диаграммами.
import AppKit

final class Transfer {
    private let a: Deck, b: Deck           // куда и откуда
    private var memo: [String: String] = [:]
    private static let own: Set<String> = ["slide", "slideLayout", "slideMaster", "notesSlide", "notesMaster", "comments", "presProps", "commentAuthors"]
    init(from: Deck, to: Deck) { a = to; b = from }

    /// Часть файла вместе с тем, что принадлежит ей. Одинаковые картинки второй раз не кладутся
    private func bring(_ p: String) -> String? {
        if let m = memo[p] { return m }
        guard b.exists(p) else { return nil }
        if p.contains("/media/"), let x = b.blob(p), let same = a.state.order.first(where: { q in q.contains("/media/") && (q as NSString).pathExtension.lowercased() == (p as NSString).pathExtension.lowercased() && a.blob(q).map { $0.crc == x.crc && $0.size == x.size } == true }) { memo[p] = same; return same }
        let new = a.freeName(like: p), type = b.contentType(p)
        memo[p] = new
        if type == nil {
            let ext = (p as NSString).pathExtension.lowercased()
            if let d = b.tree("[Content_Types].xml")?.all("Default").first(where: { $0["Extension"]?.lowercased() == ext })?["ContentType"] { a.ensureDefault(ext: ext, type: d) }
        }
        if let x = b.state.xml[p] { a.putXML(new, x.copy(), contentType: type) } else if let x = b.blob(p) { a.put(new, x, contentType: type) }
        let list = b.rels(p)
        guard !list.isEmpty, let t = b.tree(Deck.relsPart(p))?.copy() else { return new }
        var gone = Set<String>(), map: [String: String] = [:]
        for r in list where !r.external {
            if !Transfer.own.contains(r.kind), let q = bring(r.target) { map[r.id] = Deck.relative(new, q) } else { gone.insert(r.id) }
        }
        t.kids.removeAll { gone.contains($0["Id"] ?? "") }
        for k in t.kids { if let q = map[k["Id"] ?? ""] { k["Target"] = q } }
        a.putXML(Deck.relsPart(new), t)
        return new
    }

    /// Копия узла со ссылками, верными на новом месте
    func node(_ n: XNode, from pb: String, to pa: String) -> XNode {
        let c = n.copy(), rels = Dictionary(b.rels(pb).map { ($0.id, $0) }, uniquingKeysWith: { x, _ in x })
        func link(_ x: XNode) -> Rel? { x.rAttr("id").flatMap { rels[$0] } }
        // Ссылка на другой слайд чужой презентации никуда не ведёт
        c.walk { x in x.kids.removeAll { k in ["hlinkClick", "hlinkHover", "hlinkMouseOver"].contains(k.local) && link(k)?.kind == "slide" } }
        var done: [String: String] = [:]
        c.walk { x in
            for i in x.attrs.indices {
                let k = x.attrs[i].k, v = x.attrs[i].v
                guard k.contains(":"), !k.hasPrefix("xmlns"), !k.hasPrefix("xml:"), let r = rels[v] else { continue }
                if let d = done[v] { x.attrs[i].v = d; continue }
                var id: String?
                if r.external { id = a.addRel(pa, kind: r.kind, target: r.target, external: true, fullType: r.type) }
                else if !Transfer.own.contains(r.kind), let q = bring(r.target) { id = a.addRel(pa, kind: r.kind, target: q, fullType: r.type) }
                if let d = id { done[v] = d; x.attrs[i].v = d }
            }
        }
        return c
    }

    private func layout(_ p: String) -> String? {
        let all = a.masters.flatMap { a.layouts($0) }
        guard let l = b.related(p, "slideLayout") else { return all.first }
        let name = b.layoutName(l), type = b.tree(l)?["type"]
        return all.first { a.layoutName($0) == name && a.tree($0)?["type"] == type } ?? all.first { a.layoutName($0) == name } ?? all.first { type != nil && a.tree($0)?["type"] == type } ?? all.first
    }
    /// Макет вместе со своим образцом и темой. Если такой же образец здесь уже есть, второй не добавляется
    private func design(_ p: String) -> String? {
        guard let l = b.related(p, "slideLayout"), let m = b.related(l, "slideMaster") else { return nil }
        if memo[l] == nil {
            func same(_ x: String, _ y: String) -> Bool {
                guard let u = a.blob(x), let v = b.blob(y), a.state.xml[x] == nil else { return false }
                return u.crc == v.crc && u.size == v.size
            }
            if let k = a.masters.first(where: { q in same(q, m) && same(a.related(q, "theme") ?? "", b.related(m, "theme") ?? "") }) {
                for x in b.layouts(m) { if let y = a.layouts(k).first(where: { a.layoutName($0) == b.layoutName(x) }) { memo[x] = y } }
            }
            if memo[l] == nil { copyMaster(m) }
        }
        return memo[l]
    }
    private func copyMaster(_ m: String) {
        guard let tree = b.tree(m), let links = b.tree(Deck.relsPart(m))?.copy() else { return }
        let new = a.freeName(like: m)
        a.putXML(new, tree.copy(), contentType: b.contentType(m))
        /// Ссылки части переписываются на новые места; up — куда теперь ведёт ссылка на образец
        func rewrite(_ part: String, _ t: XNode, _ to: String, _ f: (Rel) -> String?) {
            let list = Dictionary(b.rels(part).map { ($0.id, $0) }, uniquingKeysWith: { x, _ in x })
            t.kids.removeAll { k in
                guard let r = list[k["Id"] ?? ""], !r.external else { return false }
                guard let q = f(r) else { return true }
                k["Target"] = Deck.relative(to, q)
                return false
            }
            a.putXML(Deck.relsPart(to), t)
        }
        rewrite(m, links, new) { r in
            guard r.kind == "slideLayout" else { return Transfer.own.contains(r.kind) ? nil : bring(r.target) }
            guard let x = b.tree(r.target) else { return nil }
            let l = a.freeName(like: r.target)
            memo[r.target] = l
            a.putXML(l, x.copy(), contentType: b.contentType(r.target))
            if let t = b.tree(Deck.relsPart(r.target))?.copy() { rewrite(r.target, t, l) { q in q.kind == "slideMaster" ? new : (Transfer.own.contains(q.kind) ? nil : bring(q.target)) } }
            return l
        }
        // Номера образцов и макетов в презентации общие и не повторяются
        var top = 2_147_483_648
        for x in a.pres.first("sldMasterIdLst")?.elements ?? [] { top = max(top, x.int("id") ?? 0) }
        for x in a.masters where x != new { for l in a.tree(x)?.first("sldLayoutIdLst")?.elements ?? [] { top = max(top, l.int("id") ?? 0) } }
        let rid = a.addRel(a.presPart, kind: "slideMaster", target: new)
        top += 1
        a.edit(a.presPart).ensure("p:sldMasterIdLst", before: ["notesMasterIdLst", "handoutMasterIdLst", "sldIdLst", "sldSz", "notesSz"]).kids.append(XNode("p:sldMasterId", [(k: "id", v: String(top)), (k: "r:id", v: rid)]))
        for l in a.edit(new).first("sldLayoutIdLst")?.elements ?? [] { top += 1; l["id"] = String(top) }
    }

    /// keep — со своим оформлением; иначе слайд принимает оформление этой презентации
    @discardableResult func slide(_ p: String, at i: Int, keep: Bool = false) -> String? {
        guard let t = b.tree(p), let l = (keep ? design(p) : nil) ?? layout(p) else { return nil }
        let new = a.freeName(like: a.slides.first ?? Deck.dir(a.presPart) + "slides/slide1.xml")
        let n = node(t, from: p, to: new)
        a.putXML(new, n, contentType: Deck.ctPre + "slide+xml")
        a.addRel(new, kind: "slideLayout", target: l)
        a.registerSlidePublic(new, at: min(max(0, i), a.slides.count))
        let s = b.notesText(p)
        if !s.isEmpty { a.setNotes(new, s) }
        return new
    }
}
