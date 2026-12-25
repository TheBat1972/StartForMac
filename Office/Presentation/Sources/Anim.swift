// Анимация объектов: список эффектов слайда, их чтение и запись в разметку времени PowerPoint.
import AppKit
import SwiftUI

enum AnimClass: String, CaseIterable {
    case entr, emph, exit, path, media = "mediacall"
    var title: String {
        switch self {
        case .entr: return "Вход"
        case .emph: return "Акцент"
        case .exit: return "Выход"
        case .path: return "Пути перемещения"
        case .media: return "Видео"
        }
    }
    /// Цвета как в PowerPoint: зелёный вход, жёлтый акцент, красный выход, синий путь
    var ns: NSColor {
        switch self {
        case .entr: return Tint.greenNS
        case .emph: return Tint.orangeNS
        case .exit: return Tint.redNS
        case .path: return Tint.blueNS
        case .media: return Tint.pinkNS
        }
    }
    var color: Color { Color(nsColor: ns) }
}

enum AnimStart: String, CaseIterable {
    case click = "clickEffect", with = "withEffect", after = "afterEffect"
    var title: String { self == .click ? "По щелчку" : (self == .with ? "Вместе с предыдущим" : "После предыдущего") }
    var icon: String { self == .click ? "cursorarrow.click" : (self == .with ? "arrow.triangle.merge" : "clock") }
}

/// Один эффект: узел p:par из файла. Узлы не меняются, правка создаёт копию
struct Anim {
    let node: XNode
    private var c: XNode { node.first("cTn") ?? node }

    init?(_ n: XNode) { guard n.local == "par", let c = n.first("cTn"), c["presetClass"] != nil || c["nodeType"]?.hasSuffix("Effect") == true else { return nil }; node = n }
    private init(raw: XNode) { node = raw }

    var cls: AnimClass { AnimClass(rawValue: c["presetClass"] ?? "") ?? .emph }
    var preset: Int { c.int("presetID") ?? 0 }
    var sub: Int { c.int("presetSubtype") ?? 0 }
    var start: AnimStart { AnimStart(rawValue: c["nodeType"] ?? "") ?? .with }
    var group: String? { c["grpId"] }
    var target: XNode? { c.first("childTnLst")?.descend("spTgt") }
    var spid: String { target?["spid"] ?? "" }
    var para: Int? { target?.at("txEl/pRg")?.int("st") }
    var isBack: Bool { target?.first("bg") != nil }
    var delay: Double { (c.at("stCondLst/cond")?.dbl("delay") ?? 0) / 1000 }
    /// nil — без конца
    var times: Double? { c["repeatCount"] == "indefinite" ? nil : (c.dbl("repeatCount") ?? 1000) / 1000 }
    var behaviors: [XNode] { c.first("childTnLst")?.elements ?? [] }
    var path: String? { behaviors.first(where: { $0.local == "animMotion" })?["path"] }

    static func clock(_ b: XNode) -> XNode? { b.at("cBhvr/cTn") ?? b.at("cMediaNode/cTn") }
    /// Длина одного повтора, в секундах
    var dur: Double {
        var m = 0.0
        for b in behaviors {
            guard let t = Anim.clock(b) else { continue }
            m = max(m, (t.at("stCondLst/cond")?.dbl("delay") ?? 0) + (t.dbl("dur") ?? 0) * (t.flag("autoRev") == true ? 2 : 1))
        }
        return m <= 1.5 ? 0 : m / 1000
    }
    /// Текст по словам или буквам: шаг между соседними, в секундах
    var spelled: (words: Bool, step: Double, back: Bool)? {
        guard let i = c.first("iterate"), let t = i["type"], t == "lt" || t == "wd" else { return nil }
        let step = i.first("tmAbs")?.dbl("val").map { $0 / 1000 } ?? (i.first("tmPct")?.dbl("val") ?? 10000) / 100000 * dur
        return (t == "wd", max(0, step), i.flag("backwards") ?? false)
    }
    var whole: Double { dur * (times ?? 1) * (c.flag("autoRev") == true ? 2 : 1) }

    // Правка
    private func with(_ f: (XNode) -> Void) -> Anim { let n = node.copy(); if let c = n.first("cTn") { f(c) }; return Anim(raw: n) }
    func starting(_ s: AnimStart) -> Anim { with { $0["nodeType"] = s.rawValue } }
    func delayed(_ d: Double) -> Anim {
        with { c in
            c.remove("stCondLst")
            c.insert(XNode.make("<p:stCondLst><p:cond delay=\"\(Int((max(0, d) * 1000).rounded()))\"/></p:stCondLst>"), before: ["endCondLst", "endSync", "iterate", "childTnLst", "subTnLst"])
        }
    }
    func repeated(_ n: Double?) -> Anim { with { c in if let v = n { c["repeatCount"] = v == 1 ? nil : String(Int(v * 1000)) } else { c["repeatCount"] = "indefinite" } } }
    func lasting(_ d: Double) -> Anim {
        let old = dur
        guard old > 0, d > 0, cls != .media else { return self }
        let k = d / old
        return with { c in
            for b in c.first("childTnLst")?.elements ?? [] {
                guard let t = Anim.clock(b) else { continue }
                if let v = t.dbl("dur"), v > 1 { t["dur"] = String(max(1, Int((v * k).rounded()))) }
                if let q = t.at("stCondLst/cond"), let v = q.dbl("delay"), v > 0 { q["delay"] = String(b.local == "set" && abs(v / 1000 - old) < 0.003 ? max(0, Int((d * 1000).rounded()) - 1) : Int((v * k).rounded())) }
            }
        }
    }
    /// kind: lt — по буквам, wd — по словам, nil — весь текст сразу
    func spelling(_ kind: String?) -> Anim {
        let step = dur > 0 ? "<p:tmPct val=\"10000\"/>" : "<p:tmAbs val=\"60\"/>"
        return with { c in
            c.remove("iterate")
            if let k = kind { c.insert(XNode.make("<p:iterate type=\"" + k + "\">" + step + "</p:iterate>"), before: ["childTnLst", "subTnLst"]) }
        }
    }
    /// Разбивка по буквам переходит с прежнего эффекта
    func spelling(as a: Anim) -> Anim { a.spelled.map { spelling($0.words ? "wd" : "lt") } ?? self }
    func moving(_ p: String) -> Anim { with { c in c.first("childTnLst")?.elements.first(where: { $0.local == "animMotion" })?["path"] = p } }
    func grouped(_ g: String?) -> Anim { with { $0["grpId"] = g } }
    /// para: nil — объект целиком, −1 — только сама фигура, без текста
    func aimed(_ para: Int?) -> Anim {
        with { c in
            c.first("childTnLst")?.walk { n in
                guard n.local == "spTgt" else { return }
                n.kids = para.map { $0 < 0 ? [XNode("p:bg")] : [XNode.make("<p:txEl><p:pRg st=\"\($0)\" end=\"\($0)\"/></p:txEl>")] } ?? []
            }
        }
    }
}

/// Когда что начинается: шаги по щелчкам, внутри шага у каждого эффекта своё время
struct AnimPlan {
    struct Item { let anim: Anim, index: Int, group: Double, at: Double }
    var steps: [[Item]] = []
    var own = false                    // первый шаг начинается сам, без щелчка

    init(_ list: [Anim], _ slide: XNode?) {
        var from = 0.0, end = 0.0
        for (i, a) in list.enumerated() {
            if a.start == .click || steps.isEmpty { if a.start != .click { own = true }; steps.append([]); from = 0; end = 0 }
            else if a.start == .after { from = end }
            steps[steps.count - 1].append(Item(anim: a, index: i, group: from, at: from + a.delay))
            end = max(end, from + a.delay + a.whole + Anims.tail(a, slide))
        }
    }
    /// Номер щелчка, как у значков PowerPoint: 0 — само
    func number(_ step: Int) -> Int { own ? step : step + 1 }
}

enum Anims {
    private static func root(_ slide: XNode?) -> XNode? { slide?.at("timing/tnLst/par/cTn/childTnLst") }
    private static func main(_ slide: XNode?) -> XNode? { root(slide)?.all("seq").first(where: { $0.first("cTn")?["nodeType"] == "mainSeq" }) }

    static func list(_ slide: XNode?) -> [Anim] {
        var out: [Anim] = []
        for step in main(slide)?.at("cTn/childTnLst")?.all("par") ?? [] {
            for group in step.at("cTn/childTnLst")?.all("par") ?? [] { for e in group.at("cTn/childTnLst")?.all("par") ?? [] { if let a = Anim(e) { out.append(a) } } }
        }
        return out
    }
    /// Видна ли сама фигура, без текста: есть заливка или линия
    static func solid(_ n: XNode) -> Bool {
        func has(_ x: XNode?, _ ref: String) -> Bool {
            if let f = x?.elements.first(where: { Ctx.fillNames.contains($0.local) }) { return f.local != "noFill" }
            return (n.at("style/" + ref)?.int("idx") ?? 0) > 0
        }
        return has(n.first("spPr"), "fillRef") || has(n.at("spPr/ln"), "lnRef")
    }
    /// Сначала движется фигура, буквы идут после неё
    static func leads(_ a: Anim, _ n: XNode) -> Bool { a.para == nil && a.spelled != nil && solid(n) }
    /// Насколько эффект длиннее из-за того, что текст идёт по буквам
    static func tail(_ a: Anim, _ slide: XNode?) -> Double {
        guard let s = a.spelled, !a.isBack, let n = slide?.at("cSld/spTree")?.kids.first(where: { Editor.animID($0) == a.spid }), let ps = n.first("txBody")?.all("p") else { return 0 }
        var count = 0
        for (i, p) in ps.enumerated() where a.para == nil || a.para == i {
            for w in p.innerText.components(separatedBy: .whitespacesAndNewlines) where !w.isEmpty { count += s.words ? 1 : w.count }
        }
        return count == 0 ? 0 : (leads(a, n) ? a.dur : 0) + s.step * Double(count - 1)
    }
    static func animated(_ slide: XNode?) -> Bool { slide?.first("timing") != nil && list(slide).contains { $0.cls != .media } }

    /// Главная последовательность собирается заново; видео и остальное время слайда не трогаются
    static func write(_ list: [Anim], _ slide: XNode) {
        if list.isEmpty, main(slide) == nil { return }
        if slide.first("timing") == nil { slide.insert(XNode.make(Snip.timing), before: ["extLst"]) }
        guard let tm = slide.first("timing"), let top = tm.at("tnLst/par/cTn") else { return }
        let all = top.ensure("p:childTnLst", before: ["subTnLst"])
        if list.isEmpty { let old = main(slide); all.kids.removeAll { $0 === old } } else {
            if main(slide) == nil {
                all.kids.insert(XNode.make("<p:seq concurrent=\"1\" nextAc=\"seek\"><p:cTn id=\"0\" dur=\"indefinite\" nodeType=\"mainSeq\"><p:childTnLst/></p:cTn>"
                    + "<p:prevCondLst><p:cond evt=\"onPrev\" delay=\"0\"><p:tgtEl><p:sldTgt/></p:tgtEl></p:cond></p:prevCondLst>"
                    + "<p:nextCondLst><p:cond evt=\"onNext\" delay=\"0\"><p:tgtEl><p:sldTgt/></p:tgtEl></p:cond></p:nextCondLst></p:seq>"), at: 0)
            }
            let plan = AnimPlan(list, slide)
            var steps: [XNode] = []
            for (n, s) in plan.steps.enumerated() {
                let own = n == 0 && plan.own ? "<p:cond evt=\"onBegin\" delay=\"0\"><p:tn val=\"main\"/></p:cond>" : ""
                let step = XNode.make("<p:par><p:cTn id=\"0\" fill=\"hold\"><p:stCondLst><p:cond delay=\"indefinite\"/>\(own)</p:stCondLst><p:childTnLst/></p:cTn></p:par>")
                var box: XNode?
                for i in s {
                    if box == nil || i.anim.start == .after {
                        let g = XNode.make("<p:par><p:cTn id=\"0\" fill=\"hold\"><p:stCondLst><p:cond delay=\"\(Int((i.group * 1000).rounded()))\"/></p:stCondLst><p:childTnLst/></p:cTn></p:par>")
                        step.at("cTn/childTnLst")?.kids.append(g)
                        box = g.at("cTn/childTnLst")
                    }
                    box?.kids.append(i.anim.node.copy())
                }
                steps.append(step)
            }
            main(slide)?.at("cTn/childTnLst")?.kids = steps
        }
        // Номера узлов времени — подряд, ссылки на них следом
        var map: [String: String] = [:], n = 0
        tm.walk { x in guard x.local == "cTn" else { return }; n += 1; if let o = x["id"], o != "0" { map[o] = String(n) }; x["id"] = String(n) }
        let mine = main(slide)?.first("cTn")?["id"]
        tm.walk { x in guard x.local == "tn", let v = x["val"] else { return }; x["val"] = v == "main" ? mine : map[v] ?? v }

        // Список фигур с анимированным текстом: без записи в нём PowerPoint просит восстановить файл
        var want: [String: (spid: String, group: String, para: Bool)] = [:]
        for a in list { if let g = a.group { let k = a.spid + "#" + g; want[k] = (a.spid, g, want[k]?.para == true || a.para != nil) } }
        let bld = tm.first("bldLst") ?? XNode("p:bldLst")
        bld.kids.removeAll { b in b.local == "bldP" && want[(b["spid"] ?? "") + "#" + (b["grpId"] ?? "")] == nil }
        for (k, w) in want.sorted(by: { $0.key < $1.key }) {
            let old = bld.kids.first { $0.local == "bldP" && ($0["spid"] ?? "") + "#" + ($0["grpId"] ?? "") == k }
            if let o = old { if w.para, o["build"] == nil || o["build"] == "whole" { o["build"] = "p" } else if !w.para, o["build"] == "p" { o["build"] = nil }; continue }
            let shape = slide.at("cSld/spTree")?.kids.first { $0.elements.first?.first("cNvPr")?["id"] == w.spid }
            let b = XNode("p:bldP", [(k: "spid", v: w.spid), (k: "grpId", v: w.group)])
            if w.para { b["build"] = "p" }
            if let s = shape, Ctx.ph(s) == nil, s.at("nvSpPr/cNvSpPr")?["txBox"] != "1" { b["animBg"] = "1" }
            bld.kids.append(b)
        }
        tm.remove("bldLst")
        if !bld.elements.isEmpty { tm.insert(bld, before: ["extLst"]) }
        if all.elements.isEmpty { slide.remove("timing") }
    }

    /// Удалённые объекты уходят из анимации
    static func purge(_ slide: XNode, _ gone: Set<String>) {
        let l = list(slide), k = l.filter { !gone.contains($0.spid) }
        if k.count != l.count { write(k, slide) }
    }
}

// MARK: - Готовые эффекты

struct AnimOpt {
    let id: String, title: String, icon: String, sub: Int
    var preset: Int?                                      // у некоторых вариантов в PowerPoint свой номер
    let make: (_ to: String, _ ms: Int) -> String         // поведение: кому и сколько длится
}

struct AnimKind: Identifiable {
    let id: String, title: String, cls: AnimClass, preset: Int, ms: Int
    var ease = false                                      // разгон и торможение
    let opts: [AnimOpt]
    func opt(_ id: String) -> AnimOpt { opts.first { $0.id == id } ?? opts[0] }

    /// Узел эффекта. grp — только у фигур: у рисунков и групп его не бывает
    func node(_ o: AnimOpt, spid: String, group: String?, start: AnimStart, ms: Int? = nil) -> Anim? {
        let to = "<p:tgtEl><p:spTgt spid=\"\(spid)\"/></p:tgtEl>", g = group.map { " grpId=\"\($0)\"" } ?? "", e = ease ? " accel=\"50000\" decel=\"50000\"" : ""
        var s = "<p:par><p:cTn id=\"0\" presetID=\"\(o.preset ?? preset)\" presetClass=\"\(cls.rawValue)\" presetSubtype=\"\(o.sub)\"\(e) fill=\"hold\"\(g) nodeType=\"\(start.rawValue)\">"
        s += "<p:stCondLst><p:cond delay=\"0\"/></p:stCondLst><p:childTnLst>" + o.make(to, ms ?? self.ms) + "</p:childTnLst></p:cTn></p:par>"
        return Anim(XNode.make(s))
    }

    // Кирпичики разметки
    private static func time(_ ms: Int, _ delay: Int, _ more: String = "") -> String { "<p:cTn id=\"0\" dur=\"\(ms)\"\(more)><p:stCondLst><p:cond delay=\"\(delay)\"/></p:stCondLst></p:cTn>" }
    private static func names(_ a: String) -> String { "<p:attrNameLst>" + a.split(separator: " ").map { "<p:attrName>\($0)</p:attrName>" }.joined() + "</p:attrNameLst>" }
    private static let hold = " fill=\"hold\""
    private static func see(_ to: String, _ on: Bool = true, _ at: Int = 0) -> String {
        "<p:set><p:cBhvr>" + time(1, at, hold) + to + names("style.visibility") + "</p:cBhvr><p:to><p:strVal val=\"\(on ? "visible" : "hidden")\"/></p:to></p:set>"
    }
    private static func effect(_ to: String, _ ms: Int, _ filter: String, _ on: Bool = true, more: String = "") -> String {
        "<p:animEffect transition=\"\(on ? "in" : "out")\" filter=\"\(filter)\"><p:cBhvr><p:cTn id=\"0\" dur=\"\(ms)\"\(more)/>" + to + "</p:cBhvr></p:animEffect>"
    }
    private static func value(_ s: String) -> String { Double(s) != nil ? "<p:fltVal val=\"\(s)\"/>" : "<p:strVal val=\"\(s)\"/>" }
    private static func anim(_ to: String, _ ms: Int, _ attr: String, _ a: String, _ b: String, at: Int = 0, fmla: String? = nil, more: String = hold, base: Bool = false) -> String {
        let f = fmla.map { " fmla=\"\($0)\"" } ?? ""
        return "<p:anim calcmode=\"lin\" valueType=\"num\"><p:cBhvr\(base ? " additive=\"base\"" : "")>" + time(ms, at, more) + to + names(attr) + "</p:cBhvr><p:tavLst><p:tav tm=\"0\"\(f)><p:val>" + value(a)
            + "</p:val></p:tav><p:tav tm=\"100000\"><p:val>" + value(b) + "</p:val></p:tav></p:tavLst></p:anim>"
    }
    private static func squash(_ to: String, _ ms: Int, _ at: Int, _ y: Int, _ more: String = "") -> String {
        "<p:animScale><p:cBhvr>" + time(ms, at, more) + to + "</p:cBhvr><p:to x=\"100000\" y=\"\(y)\"/></p:animScale>"
    }

    // Эффекты, которые одинаково работают на вход и на выход
    private static func both(_ title: String, _ preset: Int, _ ms: Int, _ opts: [(String, String, String, Int, String)]) -> [AnimKind] {
        [AnimKind(id: "entr.\(preset)", title: title, cls: .entr, preset: preset, ms: ms, opts: opts.map { o in AnimOpt(id: o.0, title: o.1, icon: o.2, sub: o.3) { see($0) + effect($0, $1, o.4) } }),
         AnimKind(id: "exit.\(preset)", title: title, cls: .exit, preset: preset, ms: ms, opts: opts.map { o in AnimOpt(id: o.0, title: o.1, icon: o.2, sub: o.3) { effect($0, $1, o.4, false) + see($0, false, max(0, $1 - 1)) } })]
    }
    private static let sides: [(id: String, title: String, icon: String, sub: Int, x: Int, y: Int, wipe: String)] = [
        ("d", "Снизу", "arrow.up", 4, 0, 1, "down"), ("l", "Слева", "arrow.right", 8, -1, 0, "left"), ("r", "Справа", "arrow.left", 2, 1, 0, "right"), ("u", "Сверху", "arrow.down", 1, 0, -1, "up"),
        ("ld", "Слева снизу", "arrow.up.right", 12, -1, 1, ""), ("rd", "Справа снизу", "arrow.up.left", 6, 1, 1, ""), ("lu", "Слева сверху", "arrow.down.right", 9, -1, -1, ""), ("ru", "Справа сверху", "arrow.down.left", 3, 1, -1, "")]
    private static func beyond(_ side: Int, _ axis: String, _ size: String) -> String { side == 0 ? axis : (side > 0 ? "1+\(size)/2" : "0-\(size)/2") }

    static let all: [AnimKind] = {
        var l: [AnimKind] = []
        func add(_ k: AnimKind) { l.append(k) }
        let one = ("", "", "", 0)
        func single(_ sub: Int = 0, _ f: @escaping (String, Int) -> String) -> [AnimOpt] { [AnimOpt(id: one.0, title: one.1, icon: one.2, sub: sub, make: f)] }
        var pairs: [AnimKind] = []
        let rays: [(String, String, String, Int, String)] = [("1", "Один луч", "1.circle", 1, "wheel(1)"), ("2", "Два луча", "2.circle", 2, "wheel(2)"), ("3", "Три луча", "3.circle", 3, "wheel(3)"),
                                                             ("4", "Четыре луча", "4.circle", 4, "wheel(4)"), ("8", "Восемь лучей", "8.circle", 8, "wheel(8)")]
        pairs += both("Затухание", 10, 500, [("", "", "", 0, "fade")])
        pairs += both("Появление", 22, 500, sides.prefix(4).map { ($0.id, $0.title, $0.icon, $0.sub, "wipe(\($0.wipe))") })
        pairs += both("Створки", 16, 500, [("iv", "Вертикально внутрь", "arrow.right.and.line.vertical.and.arrow.left", 21, "barn(inVertical)"), ("ov", "Вертикально наружу", "arrow.left.and.right", 37, "barn(outVertical)"),
                                          ("ih", "Горизонтально внутрь", "arrow.down.and.line.horizontal.and.arrow.up", 26, "barn(inHorizontal)"), ("oh", "Горизонтально наружу", "arrow.up.and.down", 42, "barn(outHorizontal)")])
        pairs += both("Колесо", 21, 2000, rays)
        pairs += both("Круг", 6, 1500, [("i", "Внутрь", "arrow.down.right.and.arrow.up.left", 16, "circle(in)"), ("o", "Наружу", "arrow.up.left.and.arrow.down.right", 32, "circle(out)")])
        pairs += both("Рамка", 4, 1200, [("i", "Внутрь", "arrow.down.right.and.arrow.up.left", 16, "box(in)"), ("o", "Наружу", "arrow.up.left.and.arrow.down.right", 32, "box(out)")])
        pairs += both("Ромб", 8, 1500, [("i", "Внутрь", "arrow.down.right.and.arrow.up.left", 16, "diamond(in)"), ("o", "Наружу", "arrow.up.left.and.arrow.down.right", 32, "diamond(out)")])
        pairs += both("Случайные полосы", 14, 500, [("h", "Горизонтально", "line.3.horizontal", 10, "randombar(horizontal)"), ("v", "Вертикально", "rectangle.split.3x1", 5, "randombar(vertical)")])
        pairs += both("Жалюзи", 3, 500, [("h", "Горизонтально", "line.3.horizontal", 10, "blinds(horizontal)"), ("v", "Вертикально", "rectangle.split.3x1", 5, "blinds(vertical)")])
        pairs += both("Шахматная доска", 5, 500, [("a", "Горизонтально", "arrow.right", 10, "checkerboard(across)"), ("d", "Вертикально", "arrow.down", 5, "checkerboard(down)")])
        pairs += both("Растворение", 9, 500, [("", "", "", 0, "dissolve")])

        // Вход
        add(AnimKind(id: "entr.1", title: "Возникновение", cls: .entr, preset: 1, ms: 1, opts: single { to, _ in see(to) }))
        l += pairs.filter { $0.cls == .entr && [10, 22].contains($0.preset) }
        add(AnimKind(id: "entr.2", title: "Вылет", cls: .entr, preset: 2, ms: 500, opts: sides.map { s in
            AnimOpt(id: s.id, title: s.title, icon: s.icon, sub: s.sub) { to, ms in
                see(to) + anim(to, ms, "ppt_x", beyond(s.x, "#ppt_x", "#ppt_w"), "#ppt_x", base: true) + anim(to, ms, "ppt_y", beyond(s.y, "#ppt_y", "#ppt_h"), "#ppt_y", base: true)
            } }))
        add(AnimKind(id: "entr.42", title: "Всплывание", cls: .entr, preset: 42, ms: 1000, opts: [("u", "Вверх", "arrow.up", 42, "#ppt_y+.1"), ("d", "Вниз", "arrow.down", 47, "#ppt_y-.1")].map { o in
            AnimOpt(id: o.0, title: o.1, icon: o.2, sub: 0, preset: o.3) { to, ms in see(to) + effect(to, ms, "fade") + anim(to, ms, "ppt_x", "#ppt_x", "#ppt_x") + anim(to, ms, "ppt_y", o.4, "#ppt_y") } }))
        add(AnimKind(id: "entr.53", title: "Масштабирование", cls: .entr, preset: 53, ms: 500, opts: single(16) { to, ms in
            see(to) + anim(to, ms, "ppt_w", "0", "#ppt_w") + anim(to, ms, "ppt_h", "0", "#ppt_h") + effect(to, ms, "fade") }))
        add(AnimKind(id: "entr.31", title: "Увеличение с поворотом", cls: .entr, preset: 31, ms: 1000, opts: single { to, ms in
            see(to) + anim(to, ms, "ppt_w", "0", "#ppt_w") + anim(to, ms, "ppt_h", "0", "#ppt_h") + anim(to, ms, "style.rotation", "90", "0") + effect(to, ms, "fade") }))
        add(AnimKind(id: "entr.26", title: "Выскакивание", cls: .entr, preset: 26, ms: 2000, opts: single { to, ms in
            func q(_ v: Int) -> Int { max(1, v * ms / 2000) }
            let first = " tmFilter=\"0.0,0.0; 0.25,0.07; 0.50,0.2; 0.75,0.467; 1.0,1.0\"", next = " tmFilter=\"0, 0; 0.125,0.2665; 0.25,0.4; 0.375,0.465; 0.5,0.5;  0.625,0.535; 0.75,0.6; 0.875,0.7335; 1,1\""
            var s = see(to) + "<p:animEffect transition=\"in\" filter=\"wipe(down)\"><p:cBhvr>" + time(q(580), 0) + to + "</p:cBhvr></p:animEffect>"
            s += anim(to, q(1822), "ppt_x", "#ppt_x-0.25", "#ppt_x", more: " tmFilter=\"0,0; 0.14,0.36; 0.43,0.73; 0.71,0.91; 1.0,1.0\"")
            s += anim(to, q(664), "ppt_y", "0.5", "1", fmla: "#ppt_y-sin(pi*$)/3", more: first)
            s += anim(to, q(664), "ppt_y", "0", "1", at: q(664), fmla: "#ppt_y-sin(pi*$)/9", more: next)
            s += anim(to, q(332), "ppt_y", "0", "1", at: q(1324), fmla: "#ppt_y-sin(pi*$)/27", more: next)
            s += anim(to, q(164), "ppt_y", "0", "1", at: q(1656), fmla: "#ppt_y-sin(pi*$)/81", more: next)
            for (at, y) in [(650, 60000), (1312, 80000), (1642, 90000), (1808, 95000)] { s += squash(to, q(26), q(at), y) + squash(to, q(166), q(at + 26), 100000, " decel=\"50000\"") }
            return s }))
        add(AnimKind(id: "entr.45", title: "Вращение", cls: .entr, preset: 45, ms: 2000, opts: single { to, ms in
            see(to) + effect(to, ms, "fade") + anim(to, ms, "ppt_w", "0", "1", fmla: "#ppt_w*sin(2.5*pi*$)") + anim(to, ms, "ppt_h", "#ppt_h", "#ppt_h") }))
        l += pairs.filter { $0.cls == .entr && ![10, 22].contains($0.preset) }

        // Выделение
        add(AnimKind(id: "emph.26", title: "Пульсация", cls: .emph, preset: 26, ms: 500, opts: single { to, ms in
            effect(to, ms, "fade", false, more: " tmFilter=\"0, 0; .2, .5; .8, .5; 1, 0\"") + "<p:animScale><p:cBhvr><p:cTn id=\"0\" dur=\"\(max(1, ms / 2))\" autoRev=\"1\" fill=\"hold\"/>" + to + "</p:cBhvr><p:by x=\"105000\" y=\"105000\"/></p:animScale>" }))
        add(AnimKind(id: "emph.6", title: "Изменение размера", cls: .emph, preset: 6, ms: 2000, ease: true, opts: [("150", "Крупнее, 150%", "plus.magnifyingglass", 150), ("200", "Вдвое, 200%", "plus.magnifyingglass", 200), ("400", "Огромный, 400%", "plus.magnifyingglass", 400), ("50", "Мельче, 50%", "minus.magnifyingglass", 50), ("25", "Крошечный, 25%", "minus.magnifyingglass", 25)].map { o in
            AnimOpt(id: o.0, title: o.1, icon: o.2, sub: 0) { to, ms in "<p:animScale><p:cBhvr><p:cTn id=\"0\" dur=\"\(ms)\" fill=\"hold\"/>" + to + "</p:cBhvr><p:by x=\"\(o.3 * 1000)\" y=\"\(o.3 * 1000)\"/></p:animScale>" } }))
        add(AnimKind(id: "emph.8", title: "Поворот", cls: .emph, preset: 8, ms: 2000, ease: true, opts: [("360", "Полный оборот", "arrow.clockwise", 360), ("-360", "Оборот влево", "arrow.counterclockwise", -360), ("90", "На четверть", "arrow.clockwise", 90), ("-90", "На четверть влево", "arrow.counterclockwise", -90), ("180", "На пол-оборота", "arrow.clockwise", 180), ("720", "Два оборота", "arrow.clockwise.circle", 720)].map { o in
            AnimOpt(id: o.0, title: o.1, icon: o.2, sub: 0) { to, ms in "<p:animRot by=\"\(o.3 * 60000)\"><p:cBhvr><p:cTn id=\"0\" dur=\"\(ms)\" fill=\"hold\"/>" + to + names("r") + "</p:cBhvr></p:animRot>" } }))
        add(AnimKind(id: "emph.32", title: "Качание", cls: .emph, preset: 32, ms: 1000, opts: single { to, ms in
            [(120000, 1, 0), (-240000, 2, 2), (240000, 2, 4), (-240000, 2, 6), (120000, 2, 8)].map { v in "<p:animRot by=\"\(v.0)\"><p:cBhvr>" + time(max(1, ms * v.1 / 10), ms * v.2 / 10, hold) + to + names("r") + "</p:cBhvr></p:animRot>" }.joined() }))
        add(AnimKind(id: "emph.35", title: "Мигание", cls: .emph, preset: 35, ms: 1000, opts: single { to, ms in
            "<p:anim calcmode=\"discrete\" valueType=\"str\"><p:cBhvr><p:cTn id=\"0\" dur=\"\(ms)\" fill=\"hold\"/>" + to + names("style.visibility") + "</p:cBhvr><p:tavLst><p:tav tm=\"0\"><p:val><p:strVal val=\"hidden\"/></p:val></p:tav><p:tav tm=\"50000\"><p:val><p:strVal val=\"visible\"/></p:val></p:tav></p:tavLst></p:anim>" }))
        add(AnimKind(id: "emph.9", title: "Прозрачность", cls: .emph, preset: 9, ms: 1, opts: [("50", "50%", "circle.lefthalf.filled", "0.5"), ("25", "25%", "circle.lefthalf.filled", "0.75"), ("75", "75%", "circle.lefthalf.filled", "0.25")].map { o in
            AnimOpt(id: o.0, title: o.1, icon: o.2, sub: 0) { to, _ in "<p:set><p:cBhvr rctx=\"PPT\"><p:cTn id=\"0\" dur=\"indefinite\"/>" + to + names("style.opacity") + "</p:cBhvr><p:to><p:strVal val=\"\(o.3)\"/></p:to></p:set><p:animEffect filter=\"image\" prLst=\"opacity: \(o.3)\"><p:cBhvr rctx=\"IE\"><p:cTn id=\"0\" dur=\"indefinite\"/>" + to + "</p:cBhvr></p:animEffect>" } }))

        // Выход
        add(AnimKind(id: "exit.1", title: "Исчезновение", cls: .exit, preset: 1, ms: 1, opts: single { to, _ in see(to, false) }))
        l += pairs.filter { $0.cls == .exit && [10, 22].contains($0.preset) }
        add(AnimKind(id: "exit.2", title: "Вылет за край", cls: .exit, preset: 2, ms: 500, opts: sides.map { s in
            AnimOpt(id: s.id, title: ["d": "Вниз", "l": "Влево", "r": "Вправо", "u": "Вверх", "ld": "Влево вниз", "rd": "Вправо вниз", "lu": "Влево вверх", "ru": "Вправо вверх"][s.id] ?? s.title,
                    icon: ["d": "arrow.down", "l": "arrow.left", "r": "arrow.right", "u": "arrow.up", "ld": "arrow.down.left", "rd": "arrow.down.right", "lu": "arrow.up.left", "ru": "arrow.up.right"][s.id] ?? s.icon, sub: s.sub) { to, ms in
                anim(to, ms, "ppt_x", "ppt_x", beyond(s.x, "ppt_x", "ppt_w"), more: "", base: true) + anim(to, ms, "ppt_y", "ppt_y", beyond(s.y, "ppt_y", "ppt_h"), more: "", base: true) + see(to, false, max(0, ms - 1))
            } }))
        add(AnimKind(id: "exit.42", title: "Всплывание", cls: .exit, preset: 42, ms: 1000, opts: [("d", "Вниз", "arrow.down", 42, "ppt_y+.1"), ("u", "Вверх", "arrow.up", 47, "ppt_y-.1")].map { o in
            AnimOpt(id: o.0, title: o.1, icon: o.2, sub: 0, preset: o.3) { to, ms in effect(to, ms, "fade", false) + anim(to, ms, "ppt_x", "ppt_x", "ppt_x", more: "") + anim(to, ms, "ppt_y", "ppt_y", o.4, more: "") + see(to, false, max(0, ms - 1)) } }))
        add(AnimKind(id: "exit.53", title: "Масштабирование", cls: .exit, preset: 53, ms: 500, opts: single(32) { to, ms in
            anim(to, ms, "ppt_w", "ppt_w", "0", more: "") + anim(to, ms, "ppt_h", "ppt_h", "0", more: "") + effect(to, ms, "fade", false) + see(to, false, max(0, ms - 1)) }))
        add(AnimKind(id: "exit.31", title: "Уменьшение с поворотом", cls: .exit, preset: 31, ms: 1000, opts: single { to, ms in
            anim(to, ms, "ppt_w", "ppt_w", "0", more: "") + anim(to, ms, "ppt_h", "ppt_h", "0", more: "") + anim(to, ms, "style.rotation", "0", "90", more: "") + effect(to, ms, "fade", false) + see(to, false, max(0, ms - 1)) }))
        l += pairs.filter { $0.cls == .exit && ![10, 22].contains($0.preset) }

        // Пути
        func way(_ to: String, _ ms: Int, _ p: String) -> String { "<p:animMotion origin=\"layout\" path=\"\(p)\" pathEditMode=\"relative\"><p:cBhvr><p:cTn id=\"0\" dur=\"\(ms)\" fill=\"hold\"/>" + to + names("ppt_x ppt_y") + "</p:cBhvr></p:animMotion>" }
        add(AnimKind(id: "path.line", title: "По прямой", cls: .path, preset: 63, ms: 2000, ease: true, opts: [("r", "Вправо", "arrow.right", 63, "0.25 0"), ("l", "Влево", "arrow.left", 35, "-0.25 0"), ("u", "Вверх", "arrow.up", 64, "0 -0.25"), ("d", "Вниз", "arrow.down", 42, "0 0.25"),
            ("ru", "Вправо вверх", "arrow.up.right", 56, "0.25 -0.25"), ("rd", "Вправо вниз", "arrow.down.right", 49, "0.25 0.25")].map { o in AnimOpt(id: o.0, title: o.1, icon: o.2, sub: 0, preset: o.3) { way($0, $1, "M 0 0 L \(o.4) E") } }))
        add(AnimKind(id: "path.1", title: "По кругу", cls: .path, preset: 1, ms: 2000, ease: true, opts: single {
            way($0, $1, "M 0 0 C 0.069 0 0.125 0.056 0.125 0.125 C 0.125 0.194 0.069 0.25 0 0.25 C -0.069 0.25 -0.125 0.194 -0.125 0.125 C -0.125 0.056 -0.069 0 0 0 Z") }))
        add(AnimKind(id: "path.0", title: "Нарисовать путь", cls: .path, preset: 0, ms: 2000, ease: true, opts: single { way($0, $1, "M 0 0 L 0.08 -0.1 L 0.17 0.06 L 0.27 -0.04 E") }))
        return l
    }()

    private static let byID = Dictionary(all.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
    static func of(_ id: String) -> AnimKind? { byID[id] }
    /// Готовый эффект, из которого сделан этот; nil — другой эффект PowerPoint
    static func of(_ a: Anim) -> (kind: AnimKind, opt: AnimOpt)? {
        for k in all where k.cls == a.cls {
            for o in k.opts where (o.preset ?? k.preset) == a.preset {
                if k.cls == .emph { if k.opts.count == 1 || mark(o.make("", 1000)) == mark(a.behaviors) { return (k, o) }; continue }
                if o.sub == a.sub || k.opts.count == 1 { return (k, o) }
            }
        }
        if let k = all.first(where: { $0.cls == a.cls && $0.cls != .emph && $0.preset == a.preset }) { return (k, k.opts[0]) }
        return nil
    }
    /// Чем отличаются варианты выделения: на сколько увеличить, повернуть, просвечивать
    private static func mark(_ s: String) -> String { mark(XNode.make("<x>" + s + "</x>").elements) }
    private static func mark(_ l: [XNode]) -> String { l.map { ($0["by"] ?? "") + ($0.first("by")?["x"] ?? "") + ($0.at("to/strVal")?["val"] ?? "") }.joined(separator: "|") }

    static func title(_ a: Anim) -> String {
        if a.cls == .media { return T("Запуск видео") }
        return of(a).map { T($0.kind.title) } ?? T("Эффект PowerPoint")
    }
}

// MARK: - Действия

extension Editor {
    var anims: [Anim] { Anims.list(part.flatMap { deck.tree($0) }) }

    static func animID(_ n: XNode) -> String { n.descend("cNvPr")?["id"] ?? "" }
    /// Номер объекта верхнего уровня по его id в файле
    func animObject(_ spid: String) -> Int? { spTree?.kids.firstIndex { Editor.animID($0) == spid } }
    private var animTargets: [String] {
        guard let k = spTree?.kids else { return [] }
        return selection.sorted().filter { $0 < k.count }.map { Editor.animID(k[$0]) }.filter { !$0.isEmpty }
    }

    /// Эффект, который сейчас настраивают: выбранный в области анимации или первый у выбранного объекта
    var currentAnim: Int? {
        let l = anims, t = Set(animTargets)
        if let i = animPick, i < l.count, t.isEmpty || t.contains(l[i].spid) { return i }
        return l.firstIndex { t.contains($0.spid) }
    }

    func setAnims(_ name: String, _ l: [Anim], pick: Int?) {
        guard let p = part else { return }
        commit()
        edit(name) { Anims.write(l, deck.edit(p)) }
        animPick = pick
        canvas?.needsDisplay = true
    }

    /// more: true — ещё один эффект к тем, что есть; иначе выбранный эффект заменяется
    func addAnim(_ k: AnimKind, _ o: AnimOpt? = nil, more: Bool = false) {
        commit()
        let ids = animTargets, tree = spTree?.kids ?? []
        guard !ids.isEmpty else { NSSound.beep(); return }
        var l = anims, picked: [Int] = []
        let opt = o ?? k.opts[0]
        func group(_ id: String) -> String? {
            guard let n = tree.first(where: { Editor.animID($0) == id }), n.local == "sp" else { return nil }
            let used = Set(l.filter { $0.spid == id }.compactMap { $0.group })
            return (0...).lazy.map { String($0) }.first { !used.contains($0) }
        }
        if !more, let i = currentAnim, i < l.count, l[i].cls != .media, ids.contains(l[i].spid) {
            // Замена: время, порядок и абзацы остаются
            let same = l.indices.filter { j in l[j].spid == l[i].spid && l[j].group == l[i].group && l[j].cls == l[i].cls && l[j].preset == l[i].preset && (l[i].group != nil || j == i) }
            for j in same {
                let a = l[j]
                guard var n = k.node(opt, spid: a.spid, group: a.group, start: a.start) else { continue }
                if a.isBack { n = n.aimed(-1) } else if let q = a.para, k.cls != .path { n = n.aimed(q) }
                l[j] = n.delayed(a.delay).repeated(a.times).spelling(as: a)
                picked.append(j)
            }
        } else {
            for (n, id) in ids.enumerated() { if let a = k.node(opt, spid: id, group: group(id), start: n == 0 ? .click : .with) { l.append(a); picked.append(l.count - 1) } }
        }
        setAnims("Анимация", l, pick: picked.first)
        DispatchQueue.main.async { [weak self] in self?.previewAnims(Set(picked)) }
    }

    /// Изменить выбранный эффект; у текста по абзацам — все его части сразу
    func changeAnim(show: Bool = false, all: Bool = true, _ f: (Anim) -> Anim) {
        guard let i = currentAnim else { return }
        var l = anims
        let me = l[i], same = all && (me.para != nil || me.isBack) ? l.indices.filter { l[$0].spid == me.spid && l[$0].group == me.group && l[$0].cls == me.cls } : [i]
        for j in same { l[j] = f(l[j]) }
        setAnims("Анимация", l, pick: i)
        if show { DispatchQueue.main.async { [weak self] in self?.previewAnims(Set(same)) } }
    }

    func removeAnims(_ gone: Set<Int>) {
        setAnims("Убрать анимацию", anims.enumerated().filter { !gone.contains($0.offset) }.map { $0.element }, pick: nil)
    }
    /// to — перед каким эффектом встанет
    func moveAnim(_ from: Int, _ to: Int) {
        var l = anims
        guard from < l.count, to <= l.count, to != from, to != from + 1 else { return }
        let a = l.remove(at: from), at = to > from ? to - 1 : to
        l.insert(a, at: at)
        setAnims("Порядок анимации", l, pick: at)
    }

    /// Сколько в объекте выбранного эффекта абзацев с текстом
    var animParas: [Int] {
        guard let i = currentAnim, let o = animObject(anims[i].spid), let n = spTree?.kids[o], n.local == "sp" else { return [] }
        return (n.first("txBody")?.all("p") ?? []).enumerated().filter { p in !p.element.elements.allSatisfy { ["pPr", "endParaRPr"].contains($0.local) } }.map { $0.offset }
    }
    /// Текст по одному абзацу или весь объект сразу
    func splitAnim(_ on: Bool) {
        guard let i = currentAnim else { return }
        var l = anims
        let a = l[i], paras = animParas
        guard a.cls != .path, a.group != nil, let o = animObject(a.spid), let n = spTree?.kids[o] else { NSSound.beep(); return }
        let same = l.indices.filter { l[$0].spid == a.spid && l[$0].group == a.group }
        guard let first = same.first else { return }
        var new: [Anim] = []
        if on {
            guard paras.count > 0 else { NSSound.beep(); return }
            // У фигуры с заливкой сначала появляется она сама
            let body = Ctx.ph(n) == nil && n.at("nvSpPr/cNvSpPr")?["txBox"] != "1"
            if body { new.append(l[first].aimed(-1)) }
            for (k, p) in paras.enumerated() { new.append(l[first].aimed(p).starting(k == 0 ? (body ? .with : l[first].start) : .click)) }
        } else { new = [l[first].aimed(nil)] }
        for j in same.reversed() { l.remove(at: j) }
        l.insert(contentsOf: new, at: first)
        setAnims("Анимация текста", l, pick: first)
        DispatchQueue.main.async { [weak self] in self?.previewAnims(Set(first..<(first + new.count))) }
    }

    /// Нарисованный от руки путь: объект пойдёт по нему от своей середины
    func addAnimPath(_ p: [CGPoint]) {
        let z = deck.size
        guard p.count > 1, let a = p.first, let k = AnimKind.of("path.0") else { return }
        var s = "M 0 0", last = a
        for q in p.dropFirst() where hypot(q.x - last.x, q.y - last.y) > 3 || q == p[p.count - 1] {
            s += String(format: " L %.5f %.5f", Double((q.x - a.x) / z.width), Double((q.y - a.y) / z.height))
            last = q
        }
        s += " E"
        merging = "path-" + UUID().uuidString         // эффект и его путь — одна отмена
        addAnim(k, more: currentAnim.map { anims[$0].cls != .path } ?? true)
        if let i = animPick { var l = anims; if i < l.count { l[i] = l[i].moving(s); setAnims("Анимация", l, pick: i) } }
        merging = nil
    }
}
