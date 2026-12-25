// Сравнение двух версий презентации: что изменилось на каждом слайде, и перенос отмеченного одной правкой.
import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct Change: Identifiable {
    enum Kind { case changed, added, removed, back, trans, anim, notes, shown, newSlide, goneSlide, moved }
    enum Piece { case same(String), out(String), into(String) }
    let id: String, kind: Kind, title: String
    var tags: [String] = [], diff: [Piece] = []
    var a: CGRect?, b: CGRect?                  // где объект сейчас и где он в другой версии
    var idA = "", idB = ""
    var tint: Color { [.added, .newSlide].contains(kind) ? Tint.green : ([.removed, .goneSlide].contains(kind) ? Tint.red : Tint.orange) }
    var icon: String {
        switch kind {
        case .added, .newSlide: return "plus.circle.fill"
        case .removed, .goneSlide: return "minus.circle.fill"
        case .changed: return "pencil.circle.fill"
        case .back: return "paintpalette.fill"
        case .trans: return "square.on.square.fill"
        case .anim: return "star.circle.fill"
        case .notes: return "note.text"
        case .shown: return "eye.slash.fill"
        case .moved: return "arrow.up.arrow.down.circle.fill"
        }
    }
}
struct Pair: Identifiable {
    let id: Int, a: String?, b: String?         // части в нашей и в другой презентации
    let numA: Int, numB: Int
    var pairs: [String: String] = [:]           // номера объектов: другая версия → наша
    var changes: [Change] = []
}

final class Compare {
    let a: Deck, b: Deck
    private var known: [String: String] = [:]
    private(set) var links: [String: String] = [:]      // слайд другой версии → наш, и те, где ничего не изменилось
    init(_ a: Deck, _ b: Deck) { self.a = a; self.b = b }

    // MARK: Отпечатки

    private static let noise: Set<String> = ["lang", "altLang", "dirty", "err", "smtClean", "noProof", "smtId", "bmk", "kumimoji"]
    /// Содержание узла без случайных отличий: язык, пометки проверки, номера ссылок, деление текста на куски
    private func sig(_ d: Deck, _ p: String, _ n: XNode?, drop: Set<String> = [], depth: Int = 0) -> String {
        guard let n = n, depth < 60 else { return "" }
        if n.name == "#text" { return n.innerText }
        if ["extLst", "endParaRPr", "creationId"].contains(n.local) || drop.contains(n.local) { return "" }
        if n.name == "a:p" {
            var s = "[p" + sig(d, p, n.first("pPr"), depth: depth + 1), last: String?
            for k in n.elements where !["pPr", "endParaRPr"].contains(k.local) {
                if k.local == "r" || k.local == "fld" {
                    let look = sig(d, p, k.first("rPr"), depth: depth + 1)
                    if look != last { s += "{" + look + "}"; last = look }
                    s += k.first("t")?.innerText ?? ""
                } else { s += sig(d, p, k, depth: depth + 1) }
            }
            return s + "]"
        }
        var at: [String] = []
        for x in n.attrs where !x.k.hasPrefix("xmlns") && !Compare.noise.contains(x.k) {
            if x.k.contains(":"), !x.v.isEmpty { at.append(x.k.split(separator: ":").last.map(String.init)! + "=" + target(d, p, x.v, depth)) } else { at.append(x.k + "=" + x.v) }
        }
        let kids = n.kids.map { sig(d, p, $0, drop: drop, depth: depth + 1) }.joined()
        if at.isEmpty, kids.isEmpty, ["rPr", "pPr", "lstStyle"].contains(n.local) { return "" }
        return "<" + n.local + " " + at.sorted().joined(separator: " ") + ">" + kids + "</>"
    }
    private func target(_ d: Deck, _ p: String, _ id: String, _ depth: Int) -> String {
        guard let r = d.rel(p, id: id) else { return id }
        if r.external { return r.target }
        let key = (d === a ? "a" : "b") + r.target
        if let k = known[key] { return k }
        known[key] = "loop"
        var s = d.blob(r.target).map { "\($0.crc)" } ?? "none"
        if r.kind == "slide" { s = "slide" } else if r.target.hasSuffix(".xml"), let t = d.tree(r.target) { s = String(sig(d, r.target, t, depth: depth + 1).hashValue) }
        known[key] = s
        return s
    }
    static func text(_ n: XNode?) -> String {
        var l: [String] = []
        n?.walk { if $0.name == "a:p" { l.append($0.elements.map { $0.local == "br" ? "\n" : ($0.first("t")?.innerText ?? "") }.joined()) } }
        return l.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
    }
    private static func words(_ s: String) -> Set<String> { Set(s.lowercased().components(separatedBy: CharacterSet.alphanumerics.inverted).filter { $0.count > 1 }) }
    private static func close(_ a: Set<String>, _ b: Set<String>) -> Double { let u = a.union(b).count; return u == 0 ? 0 : Double(a.intersection(b).count) / Double(u) }
    private static func objects(_ d: Deck, _ p: String) -> [XNode] { d.tree(p)?.at("cSld/spTree")?.kids.filter { ["sp", "pic", "grpSp", "graphicFrame", "cxnSp", "AlternateContent", "contentPart"].contains($0.local) } ?? [] }

    // MARK: Слайды

    func run() -> [Pair] {
        struct Face { let part: String, made: String?, id: String?, words: Set<String> }
        func faces(_ d: Deck) -> [Face] {
            let rel = Dictionary(d.rels(d.presPart).map { ($0.id, $0.target) }, uniquingKeysWith: { x, _ in x })
            var ids: [String: String] = [:]
            for s in d.pres.first("sldIdLst")?.all("sldId") ?? [] { if let r = s.rAttr("id"), let t = rel[r] { ids[t] = s["id"] } }
            return d.slides.map { p in
                var w = Compare.words(Compare.text(d.tree(p)?.first("cSld")))
                for n in Compare.objects(d, p) where n.local == "pic" { w.insert("img" + target(d, p, n.at("blipFill/blip")?.rAttr("embed") ?? "", 0)) }
                return Face(part: p, made: d.tree(p)?.at("cSld/extLst")?.descend("creationId")?["val"], id: ids[p], words: w)
            }
        }
        let fa = faces(a), fb = faces(b)
        var scores: [(s: Double, i: Int, j: Int)] = []
        for (i, x) in fa.enumerated() {
            for (j, y) in fb.enumerated() {
                let c = Compare.close(x.words, y.words), same = x.made != nil && x.made == y.made, near = x.id != nil && x.id == y.id
                guard same || c >= 0.35 || (near && (c >= 0.15 || (x.words.isEmpty && y.words.isEmpty))) else { continue }
                var s: Double = c - Double(abs(i - j)) * 0.001
                if same { s += 2 }
                if near { s += 0.4 }
                scores.append((s: s, i: i, j: j))
            }
        }
        var toB: [Int: Int] = [:], toA: [Int: Int] = [:]
        for s in scores.sorted(by: { $0.s > $1.s }) where toB[s.i] == nil && toA[s.j] == nil { toB[s.i] = s.j; toA[s.j] = s.i }

        for (j, i) in toA { links[fb[j].part] = fa[i].part }

        // Какие слайды остались по порядку: остальные считаются переставленными
        let line = fb.indices.compactMap { toA[$0] }, keep = Set(Compare.rising(line))
        var out: [Pair] = [], n = 0
        func push(_ i: Int?, _ j: Int?) {
            var p = Pair(id: n, a: i.map { fa[$0].part }, b: j.map { fb[$0].part }, numA: i.map { $0 + 1 } ?? 0, numB: j.map { $0 + 1 } ?? 0)
            if let i = i, let j = j {
                if !keep.contains(i) { p.changes.append(Change(id: "\(n)#move", kind: .moved, title: Tf("Слайд стоит на другом месте: сейчас %@, в другой версии %@", String(i + 1), String(j + 1)))) }
                inside(&p, fa[i].part, fb[j].part)
            } else if j != nil { p.changes = [Change(id: "\(n)#new", kind: .newSlide, title: T("Новый слайд: в этой презентации его нет"))] }
            else { p.changes = [Change(id: "\(n)#gone", kind: .goneSlide, title: T("В другой версии этого слайда нет"))] }
            out.append(p)
            n += 1
        }
        // Порядок списка — как в другой версии; пропавшие слайды стоят там, где они были у нас
        var next = 0
        for j in fb.indices {
            if let i = toA[j], keep.contains(i) { while next < i { if toB[next] == nil { push(next, nil) }; next += 1 }; next = max(next, i + 1) }
            push(toA[j], j)
        }
        while next < fa.count { if toB[next] == nil { push(next, nil) }; next += 1 }
        return out.filter { !$0.changes.isEmpty }
    }
    /// Самая длинная возрастающая часть
    private static func rising(_ v: [Int]) -> [Int] {
        var best = [Int](repeating: 1, count: v.count), from = [Int](repeating: -1, count: v.count)
        for i in v.indices { for j in 0..<i where v[j] < v[i] && best[j] + 1 > best[i] { best[i] = best[j] + 1; from[i] = j } }
        guard var k = best.indices.max(by: { best[$0] < best[$1] }) else { return [] }
        var r: [Int] = []
        while k >= 0 { r.append(v[k]); k = from[k] }
        return r
    }

    // MARK: Объекты

    private func inside(_ p: inout Pair, _ pa: String, _ pb: String) {
        let oa = Compare.objects(a, pa), ob = Compare.objects(b, pb), ra = Renderer(Ctx(a, pa), number: p.numA), rb = Renderer(Ctx(b, pb), number: p.numB)
        let ka = ra.ctx.slide.at("cSld/spTree")?.kids ?? [], kb = rb.ctx.slide.at("cSld/spTree")?.kids ?? []
        func frame(_ r: Renderer, _ k: [XNode], _ n: XNode) -> Frame? { k.firstIndex { $0 === n }.flatMap { r.topFrame($0) } }
        func box(_ f: Frame?) -> CGRect? { f.map { $0.rect.applying($0.transform(flip: false)) } }
        let id = Editor.animID
        func name(_ n: XNode) -> String { n.descend("cNvPr")?["name"] ?? "" }
        let ta = oa.map { Compare.text($0) }, tb = ob.map { Compare.text($0) }, fa = oa.map { frame(ra, ka, $0) }, fb = ob.map { frame(rb, kb, $0) }
        var scores: [(s: Double, i: Int, j: Int)] = []
        for i in oa.indices {
            for j in ob.indices where oa[i].local == ob[j].local {
                var s = 0.0
                if id(oa[i]) == id(ob[j]) { s += 1 }
                if name(oa[i]) == name(ob[j]) { s += 0.6 }
                if !ta[i].isEmpty, !tb[j].isEmpty { s += ta[i] == tb[j] ? 1.5 : Compare.close(Compare.words(ta[i]), Compare.words(tb[j])) }
                if let x = Ctx.ph(oa[i]), let y = Ctx.ph(ob[j]), Ctx.samePh(x, y) { s += 1 }
                if oa[i].local == "pic", target(a, pa, oa[i].at("blipFill/blip")?.rAttr("embed") ?? "", 0) == target(b, pb, ob[j].at("blipFill/blip")?.rAttr("embed") ?? "", 0) { s += 1.2 }
                if let x = fa[i], let y = fb[j] { var d: Double = abs(x.x - y.x) + abs(x.y - y.y); d += abs(x.w - y.w) + abs(x.h - y.h); if d < 1 { s += 1 } else if d < 60 { s += 0.4 } }
                if s >= 1.5 { scores.append((s: s, i: i, j: j)) }
            }
        }
        var toA: [Int: Int] = [:], used = Set<Int>()
        for s in scores.sorted(by: { $0.s > $1.s }) where toA[s.j] == nil && !used.contains(s.i) { toA[s.j] = s.i; used.insert(s.i) }

        func title(_ n: XNode, _ t: String) -> String { t.isEmpty ? ObjectKind.of(n).title : String(t.replacingOccurrences(of: "\n", with: " ").prefix(70)) }
        for j in ob.indices {
            guard let i = toA[j] else {
                p.changes.append(Change(id: "\(p.id)#+\(id(ob[j]))", kind: .added, title: title(ob[j], tb[j]), tags: [T("Добавлено")], b: box(fb[j]), idB: id(ob[j])))
                continue
            }
            let x = oa[i], y = ob[j]
            p.pairs[id(y)] = id(x)
            var tags: [String] = [], diff: [Change.Piece] = []
            if ta[i] != tb[j] { tags.append(T("Текст")); diff = Compare.diff(ta[i], tb[j]) }
            else if sig(a, pa, x.first("txBody")) != sig(b, pb, y.first("txBody")) { tags.append(T("Вид текста")) }
            if let f = fa[i], let g = fb[j] {
                let p0 = f.center, p1 = g.center
                if abs(p0.x - p1.x) > 1 || abs(p0.y - p1.y) > 1 { tags.append(T("Место")) }
                if abs(f.w - g.w) > 1 || abs(f.h - g.h) > 1 { tags.append(T("Размер")) }
                if abs(f.rot - g.rot) > 0.5 { tags.append(T("Поворот")) }
            }
            if sig(a, pa, x.first("blipFill")) != sig(b, pb, y.first("blipFill")) { tags.append(T("Картинка")) }
            let rest: Set<String> = ["txBody", "blipFill", "xfrm", "cNvPr", "nvSpPr", "nvPicPr", "nvCxnSpPr", "nvGrpSpPr", "nvGraphicFramePr"]
            if sig(a, pa, x, drop: x.local == "grpSp" ? [] : rest) != sig(b, pb, y, drop: y.local == "grpSp" ? [] : rest) {
                if x.local == "grpSp" || x.local == "AlternateContent" { if tags.isEmpty { tags.append(T("Содержимое")) } } else { tags.append(T(x.local == "graphicFrame" ? "Содержимое" : "Оформление")) }
            }
            if !tags.isEmpty { p.changes.append(Change(id: "\(p.id)#\(id(x))", kind: .changed, title: title(y, tb[j].isEmpty ? ta[i] : tb[j]), tags: tags, diff: diff, a: box(fa[i]), b: box(fb[j]), idA: id(x), idB: id(y))) }
        }
        for i in oa.indices where !used.contains(i) { p.changes.append(Change(id: "\(p.id)#-\(id(oa[i]))", kind: .removed, title: title(oa[i], ta[i]), tags: [T("Удалено")], a: box(fa[i]), idA: id(oa[i]))) }

        let sa = ra.ctx.slide, sb = rb.ctx.slide, n = p.id
        if sig(a, pa, sa.at("cSld/bg")) != sig(b, pb, sb.at("cSld/bg")) { p.changes.append(Change(id: "\(n)#bg", kind: .back, title: T("Фон слайда"))) }
        let x = Transit.read(sa), y = Transit.read(sb)
        if x.id != y.id || x.opt != y.opt || x.click != y.click || abs(x.dur - y.dur) > 0.05 || abs((x.after ?? -1) - (y.after ?? -1)) > 0.05 { p.changes.append(Change(id: "\(n)#tr", kind: .trans, title: T("Переход к слайду"))) }
        if moves(a, pa, sa, [:]) != moves(b, pb, sb, p.pairs) { p.changes.append(Change(id: "\(n)#an", kind: .anim, title: T("Анимация"))) }
        let u = a.notesText(pa), v = b.notesText(pb)
        if u != v { p.changes.append(Change(id: "\(n)#no", kind: .notes, title: T("Заметки"), diff: Compare.diff(u, v))) }
        if a.isHidden(pa) != b.isHidden(pb) { p.changes.append(Change(id: "\(n)#hi", kind: .shown, title: T(b.isHidden(pb) ? "Слайд скрыт" : "Слайд снова показывается"))) }
    }
    /// Анимация без номеров узлов; объекты названы так, как они зовутся у нас
    private func moves(_ d: Deck, _ p: String, _ s: XNode, _ map: [String: String]) -> String {
        Anims.list(s).map { e in
            let n = e.node.copy()
            n.walk { x in if x.local == "cTn" { x["id"] = nil; x["grpId"] = nil }; if x.local == "spTgt", let i = x["spid"] { x["spid"] = map[i] ?? i } }
            return sig(d, p, n)
        }.joined(separator: "|")
    }

    /// Какие слова ушли и какие появились
    static func diff(_ a: String, _ b: String) -> [Change.Piece] {
        func cut(_ s: String) -> [String] {
            var r: [String] = [], w = ""
            for c in s { if c == " " || c == "\n" { if !w.isEmpty { r.append(w); w = "" }; r.append(String(c)) } else { w.append(c) } }
            if !w.isEmpty { r.append(w) }
            return r
        }
        let x = cut(a), y = cut(b)
        guard x.count * y.count < 640_000 else { return [.out(String(a.prefix(400))), .into(String(b.prefix(400)))] }
        let W = y.count + 1
        var t = [Int32](repeating: 0, count: (x.count + 1) * W)
        for i in stride(from: x.count - 1, through: 0, by: -1) { for j in stride(from: y.count - 1, through: 0, by: -1) { t[i * W + j] = x[i] == y[j] ? t[(i + 1) * W + j + 1] + 1 : max(t[(i + 1) * W + j], t[i * W + j + 1]) } }
        var out: [Change.Piece] = [], i = 0, j = 0
        func add(_ p: Change.Piece) {
            switch (out.last, p) {
            case (.some(.same(let q)), .same(let s)): out[out.count - 1] = .same(q + s)
            case (.some(.out(let q)), .out(let s)): out[out.count - 1] = .out(q + s)
            case (.some(.into(let q)), .into(let s)): out[out.count - 1] = .into(q + s)
            default: out.append(p)
            }
        }
        while i < x.count || j < y.count {
            if i < x.count, j < y.count, x[i] == y[j] { add(.same(x[i])); i += 1; j += 1 }
            else if i < x.count, j == y.count || t[(i + 1) * W + j] >= t[i * W + j + 1] { add(.out(x[i])); i += 1 }
            else { add(.into(y[j])); j += 1 }
        }
        return out
    }
}

// MARK: - Перенос отмеченного

extension Editor {
    func accept(_ other: Deck, _ rows: [Pair], _ links: [String: String], _ picked: Set<String>) {
        commit()
        let mover = Transfer(from: other, to: deck)
        edit("Правки из другой версии") {
            for r in rows {
                guard let pa = r.a, let pb = r.b, deck.exists(pa), let tb = other.tree(pb) else { continue }
                let l = r.changes.filter { picked.contains($0.id) && $0.kind != .moved }
                if !l.isEmpty { merge(mover, other, l, r.pairs, pa, pb, tb) }
            }
            var partner = links
            for r in rows { if let p = r.a, r.changes.contains(where: { $0.kind == .goneSlide && picked.contains($0.id) }), slides.count > 1, let i = slides.firstIndex(of: p) { Remarks.drop(deck, p); deck.removeSlide(i) } }
            let order = other.slides
            for (j, pb) in order.enumerated() {
                guard let r = rows.first(where: { $0.b == pb }) else { continue }
                // Место — сразу после ближайшего предыдущего слайда, который есть в обеих версиях
                let before = order[..<j].reversed().compactMap { partner[$0] }.first { slides.contains($0) }, at = before.flatMap { slides.firstIndex(of: $0) }.map { $0 + 1 } ?? 0
                if r.a == nil { if r.changes.contains(where: { picked.contains($0.id) }), let new = mover.slide(pb, at: at) { partner[pb] = new } }
                else if let p = r.a, r.changes.contains(where: { $0.kind == .moved && picked.contains($0.id) }), let i = slides.firstIndex(of: p) { deck.moveSlide(from: i, to: at) }
            }
            index = min(index, max(0, slides.count - 1)); selection = []
        }
    }

    private func merge(_ mover: Transfer, _ other: Deck, _ list: [Change], _ pairs: [String: String], _ pa: String, _ pb: String, _ tb: XNode) {
        let s = deck.edit(pa)
        guard let t = s.at("cSld/spTree"), let from = tb.at("cSld/spTree") else { return }
        var ids = pairs, used = Set<String>()
        t.walk { if $0.local == "cNvPr", let i = $0["id"] { used.insert(i) } }
        /// Номера объектов на слайде не должны повторяться; старшему достаётся номер top
        func settle(_ n: XNode, _ old: String, _ top: String) {
            var map = [old: top], free = Editor.freeID(s)
            n.walk { x in
                guard x.local == "cNvPr", let i = x["id"] else { return }
                if map[i] == nil { if used.contains(i) { while used.contains(String(free)) { free += 1 }; map[i] = String(free) } else { map[i] = i } }
                x["id"] = map[i]; used.insert(map[i] ?? i)
            }
            n.walk { x in if ["stCxn", "endCxn"].contains(x.local), let i = x["id"], let v = map[i] ?? ids[i] { x["id"] = v } }
        }
        for c in list {
            switch c.kind {
            case .changed:
                guard let i = t.kids.firstIndex(where: { Editor.animID($0) == c.idA }), let y = from.kids.first(where: { Editor.animID($0) == c.idB }) else { continue }
                t.kids[i].walk { if $0.local == "cNvPr", let k = $0["id"] { used.remove(k) } }
                let n = mover.node(y, from: pb, to: pa)
                settle(n, c.idB, c.idA)
                t.kids[i] = n
            case .added:
                guard let k = from.kids.firstIndex(where: { Editor.animID($0) == c.idB }) else { continue }
                let n = mover.node(from.kids[k], from: pb, to: pa), id = used.contains(c.idB) ? String(Editor.freeID(s)) : c.idB
                settle(n, c.idB, id)
                // Слой — над тем же соседом, что и в другой версии
                let under = from.kids[..<k].reversed().compactMap { ids[Editor.animID($0)] }.first, at = under.flatMap { u in t.kids.firstIndex { Editor.animID($0) == u } }
                let end = t.kids.firstIndex(where: { $0.local == "extLst" }) ?? t.kids.count
                let start = t.kids.firstIndex(where: { !["nvGrpSpPr", "grpSpPr"].contains($0.local) }) ?? end
                t.kids.insert(n, at: at.map { $0 + 1 } ?? (k <= 2 ? start : end))
                ids[c.idB] = id
            case .removed:
                t.kids.removeAll { Editor.animID($0) == c.idA && !c.idA.isEmpty }
                Editor.cleanTiming(s, [c.idA])
            case .back:
                guard let sld = s.first("cSld") else { continue }
                sld.remove("bg")
                if let g = tb.at("cSld/bg") { sld.kids.insert(mover.node(g, from: pb, to: pa), at: 0) }
            case .trans:
                s.kids.removeAll { Transit.isTransition($0) }
                if let x = tb.kids.first(where: { Transit.isTransition($0) }) { s.insert(mover.node(x, from: pb, to: pa), before: ["timing", "extLst"]) }
            case .notes: deck.setNotes(pa, other.notesText(pb))
            case .shown: s["show"] = other.isHidden(pb) ? "0" : nil
            default: break
            }
        }
        // Анимация — последней, когда уже известно, какие объекты теперь на слайде
        if list.contains(where: { $0.kind == .anim }) {
            s.remove("timing")
            if let x = tb.first("timing") {
                let n = mover.node(x, from: pb, to: pa), ghost = "4000000000"
                n.walk { k in if k.local == "spTgt" || k.local.hasPrefix("bld"), let i = k["spid"] { let v = ids[i]; k["spid"] = v.flatMap { q in t.kids.contains { Editor.animID($0) == q } ? q : nil } ?? ghost } }
                s.insert(n, before: ["extLst"])
                Editor.cleanTiming(s, [ghost])
            }
        }
        deck.pruneImages(pa)
    }
}
// MARK: - Окно

final class CompareModel: ObservableObject {
    let e: Editor, other: Deck, name: String, rows: [Pair], links: [String: String]
    @Published var picked = Set<String>()
    @Published var row = 0
    @Published var hot: String?
    private var images: [String: NSImage] = [:]
    init(_ e: Editor, _ d: Deck, _ name: String) {
        self.e = e; other = d; self.name = name
        let c = Compare(e.deck, d)
        rows = c.run(); links = c.links
    }
    var total: Int { rows.reduce(0) { $0 + $1.changes.count } }
    func image(_ mine: Bool, _ part: String, _ n: Int) -> NSImage? {
        let k = (mine ? "a" : "b") + part
        if let i = images[k] { return i }
        let i = Renderer.image(mine ? e.deck : other, part, number: n, width: 620)
        if images.count > 40 { images = [:] }
        images[k] = i
        return i
    }
    func set(_ l: [Change], _ on: Bool) { for c in l { if on { picked.insert(c.id) } else { picked.remove(c.id) } } }
}

struct CompareView: View {
    @ObservedObject var m: CompareModel
    let mine: String, cancel: () -> Void, done: () -> Void

    var body: some View {
        let r = m.rows[min(m.row, m.rows.count - 1)]
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Sym("arrow.left.arrow.right.square.fill").font(.system(size: 21)).foregroundColor(Tint.violet)
                VStack(alignment: .leading, spacing: 1) {
                    Text(T("Сравнение версий")).font(.system(size: 14, weight: .bold))
                    Text(Tf("Отличий: %@, слайдов с отличиями: %@", String(m.total), String(m.rows.count))).font(.system(size: 11.5)).foregroundColor(.secondary)
                }
                Spacer()
                Button(T("Отметить все")) { m.set(m.rows.flatMap { $0.changes }, true) }
                Button(T("Снять отметки")) { m.picked = [] }.disabled(m.picked.isEmpty)
            }.padding(.horizontal, 16).frame(height: 54)
            Rectangle().fill(Theme.line).frame(height: 1)
            HStack(spacing: 0) {
                list.frame(width: 218).background(Theme.side)
                Rectangle().fill(Theme.line).frame(width: 1)
                VStack(spacing: 0) {
                    HStack(alignment: .top, spacing: 14) {
                        side(T("Сейчас"), mine, true, r.a, r.numA, r)
                        side(T("Другая версия"), m.name, false, r.b, r.numB, r)
                    }.padding(14)
                    Rectangle().fill(Theme.line).frame(height: 1)
                    ScrollView { VStack(alignment: .leading, spacing: 6) { ForEach(r.changes) { c in change(c) } }.padding(12) }.id(r.id)
                }
            }
            Rectangle().fill(Theme.line).frame(height: 1)
            HStack(spacing: 10) {
                Text(T("Отмеченное перейдёт в эту презентацию, остальное останется как есть. Другой файл не меняется.")).font(.system(size: 11.5)).foregroundColor(.secondary).lineLimit(2)
                Spacer()
                Button(T("Отмена"), action: cancel).keyboardShortcut(.cancelAction)
                Button(Tf("Перенести отмеченные: %@", String(m.picked.count)), action: done).keyboardShortcut(.defaultAction).disabled(m.picked.isEmpty)
            }.padding(.horizontal, 16).frame(height: 52)
        }.background(Theme.bar)
    }

    private var list: some View {
        ScrollView {
            VStack(spacing: 6) {
                ForEach(Array(m.rows.enumerated()), id: \.element.id) { x in
                    let r = x.element, on = x.offset == m.row, n = r.changes.filter { m.picked.contains($0.id) }.count
                    Button { m.row = x.offset; m.hot = nil } label: {
                        HStack(spacing: 9) {
                            Group { if let i = r.a.flatMap({ Thumbs.image(m.e.deck, $0, r.numA) }) ?? r.b.flatMap({ Thumbs.image(m.other, $0, r.numB) }) { Image(nsImage: i).resizable().scaledToFit() } else { Color.white } }
                                .frame(width: 88).clipShape(RoundedRectangle(cornerRadius: 4)).overlay(RoundedRectangle(cornerRadius: 4).stroke(Theme.line))
                            VStack(alignment: .leading, spacing: 4) {
                                Text(r.a == nil ? T("Новый") : (r.b == nil ? T("Удалён") : Tf("Слайд %@", String(r.numA)))).font(.system(size: 11.5, weight: .semibold)).foregroundColor(r.a == nil ? Tint.green : (r.b == nil ? Tint.red : .primary))
                                HStack(spacing: 4) {
                                    Text(String(r.changes.count)).font(.system(size: 10, weight: .bold)).foregroundColor(.white).padding(.horizontal, 6).padding(.vertical, 1).background(Capsule().fill(Tint.orange))
                                    if n > 0 { Sym("checkmark.circle.fill").font(.system(size: 11)).foregroundColor(Tint.green); Text(String(n)).font(.system(size: 10.5)) }
                                }
                            }
                            Spacer(minLength: 0)
                        }.padding(6).background(RoundedRectangle(cornerRadius: 8).fill(on ? Tint.violet.opacity(0.18) : Color.clear)).contentShape(Rectangle())
                    }.buttonStyle(.plain)
                }
            }.padding(8)
        }
    }

    private func side(_ title: String, _ file: String, _ ours: Bool, _ part: String?, _ n: Int, _ r: Pair) -> some View {
        let z = ours ? m.e.deck.size : m.other.size
        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Text(title).font(.system(size: 12, weight: .semibold))
                Text(file).font(.system(size: 11)).foregroundColor(.secondary).lineLimit(1).truncationMode(.middle)
                Spacer(minLength: 0)
                if part != nil { Text(Tf("Слайд %@", String(n))).font(.system(size: 11)).foregroundColor(.secondary).fixedSize() }
            }
            ZStack {
                if let p = part, let i = m.image(ours, p, n) {
                    Image(nsImage: i).resizable().interpolation(.high).overlay {
                        GeometryReader { g in
                            let k = g.size.width / max(1, z.width)
                            ForEach(r.changes) { c in
                                if let q = ours ? c.a : c.b {
                                    let on = m.hot == c.id
                                    RoundedRectangle(cornerRadius: 3).fill(c.tint.opacity(on ? 0.22 : 0.05)).overlay(RoundedRectangle(cornerRadius: 3).stroke(c.tint, lineWidth: on ? 2.5 : 1.3))
                                        .frame(width: max(8, q.width * k + 6), height: max(8, q.height * k + 6)).position(x: q.midX * k, y: q.midY * k)
                                }
                            }
                        }
                    }
                } else {
                    RoundedRectangle(cornerRadius: 4).fill(Color.gray.opacity(0.10)).overlay(Text(T("Этого слайда здесь нет")).font(.system(size: 12)).foregroundColor(.secondary))
                }
            }.aspectRatio(z.width / max(1, z.height), contentMode: .fit).clipShape(RoundedRectangle(cornerRadius: 4)).overlay(RoundedRectangle(cornerRadius: 4).stroke(Theme.line))
        }.frame(maxWidth: .infinity)
    }

    private func change(_ c: Change) -> some View {
        let on = m.picked.contains(c.id)
        return HStack(alignment: .top, spacing: 10) {
            Toggle("", isOn: Binding(get: { on }, set: { m.set([c], $0) })).toggleStyle(.checkbox).labelsHidden()
            Sym(c.icon).font(.system(size: 15)).foregroundColor(c.tint).frame(width: 20)
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Text(c.title).font(.system(size: 12, weight: .medium)).lineLimit(1)
                    ForEach(c.tags, id: \.self) { t in Text(t).font(.system(size: 10, weight: .semibold)).foregroundColor(c.tint).padding(.horizontal, 6).padding(.vertical, 1.5).background(Capsule().fill(c.tint.opacity(0.14))) }
                }
                if !c.diff.isEmpty { words(c.diff).font(.system(size: 12)).fixedSize(horizontal: false, vertical: true) }
            }
            Spacer(minLength: 0)
        }
        .padding(8).background(RoundedRectangle(cornerRadius: 8).fill(m.hot == c.id ? c.tint.opacity(0.10) : Theme.card)).contentShape(Rectangle())
        .onHover { m.hot = $0 ? c.id : (m.hot == c.id ? nil : m.hot) }
        .onTapGesture { m.set([c], !on) }
    }
    private func words(_ l: [Change.Piece]) -> Text {
        l.reduce(Text("")) { t, p in
            switch p {
            case .same(let s): return t + Text(s.count > 160 ? String(s.prefix(70)) + " … " + String(s.suffix(70)) : s).foregroundColor(.secondary)
            case .out(let s): return t + Text(s).foregroundColor(Tint.red).strikethrough()
            case .into(let s): return t + Text(s).foregroundColor(Tint.green).bold()
            }
        }
    }
}

extension Editor {
    func compare() {
        commit()
        guard let win = canvas?.window, let (d, name) = Editor.openOther(T("Выберите другую версию этой презентации")) else { return }
        let m = CompareModel(self, d, name)
        guard !m.rows.isEmpty else {
            let a = NSAlert()
            a.messageText = T("Отличий нет")
            a.informativeText = T("Слайды, объекты, заметки, переходы и анимация в обоих файлах одинаковые.")
            a.beginSheetModal(for: win)
            return
        }
        let w = Editor.sheet(win, 1180, 780)
        func close() { win.endSheet(w); DispatchQueue.main.async { w.contentView = nil } }
        w.contentView = NSHostingView(rootView: CompareView(m: m, mine: document?.displayName ?? "", cancel: { close() }, done: { [weak self] in close(); self?.accept(m.other, m.rows, m.links, m.picked) }))
        win.beginSheet(w)
    }
    static func sheet(_ win: NSWindow, _ w: CGFloat, _ h: CGFloat) -> NSWindow {
        let r = NSRect(x: 0, y: 0, width: min(w, max(820, win.frame.width - 40)), height: min(h, max(520, win.frame.height - 60)))
        let s = NSWindow(contentRect: r, styleMask: [.titled, .resizable], backing: .buffered, defer: false)
        s.isReleasedWhenClosed = false
        s.minSize = NSSize(width: 760, height: 480)
        return s
    }
    /// Другая презентация: открывается только для чтения, сам файл не меняется
    static func openOther(_ message: String) -> (Deck, String)? {
        let o = NSOpenPanel()
        o.allowedContentTypes = ["pptx", "pptm", "potx", "ppsx"].compactMap { UTType(filenameExtension: $0) }
        o.message = message
        guard o.runModal() == .OK, let u = o.url else { return nil }
        do {
            let d = try Deck(data: Data(contentsOf: u, options: .mappedIfSafe))
            return (d, u.lastPathComponent)
        } catch {
            let a = NSAlert()
            a.messageText = T("Файл не открылся")
            a.informativeText = (error as? PptxError)?.localizedDescription ?? error.localizedDescription
            a.runModal()
            return nil
        }
    }
}
