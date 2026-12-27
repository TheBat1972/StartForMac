// Идеи дизайна. Слайд разбирается на заголовок, список и рисунки, и из них по правилам собираются готовые варианты.
// Всё считается на этом Mac. Получаются обычные фигуры и текст в цветах темы, поэтому в PowerPoint их тоже можно править.
import AppKit

/// Что есть на слайде
struct Stuff {
    struct Item { let head: XNode, more: [XNode], title: String, text: String }
    struct Pic {
        let id: String
        var w: Double, h: Double, photo: Bool
        // Вырезанный рисунок без фона: где он на самом деле внутри картинки (поля слева, сверху, справа, снизу),
        // срезан ли снизу (тогда он стоит на крае) и с какого бока; есть ли чёрный контур, который пропадёт на тёмном
        var clear = false, l = 0.0, t = 0.0, r = 0.0, b = 0.0
        var foot = false, side = 0, inky = false
        var dense = false                      // цельный предмет, а не тонкая схема
        var pale = false                       // светлый рисунок: ему нужен цветной кружок
        var at = CGPoint.zero, size = CGSize(width: 300, height: 300)      // где стоит сейчас, на листе 1600 × 900
    }
    var title = "", titleText = ""
    var titleFrame: Frame?
    var bodies: [String] = [], items: [Item] = []
    var pics: [Pic] = [], others = 0
    var area = Frame(x: 0, y: 0, w: 1, h: 1)       // где по макету живёт содержимое
    var banner = false                             // под заголовком у макета своя плашка: его место не меняем
    var marks: [MIcon?] = [], main = 0             // значок к каждому пункту; какой пункт главный
    // Сложный слайд из блоков (IdeaParts.swift)
    var parts: [Part] = [], icons: [Pic] = [], own: [Int?] = []         // own — родной значок к каждому пункту
    var over: [String] = [], under: [String] = [], labels: [String] = [], gone: [String] = [], low = 0.0, complex = false
    var simple: [Stuff] = []                       // тот же слайд без фигур-украшений: ему подходят все обычные раскладки
    var empty: Bool { others == 0 && title.isEmpty && items.isEmpty && pics.isEmpty && parts.isEmpty }
    var iconic: Bool { own.compactMap { $0 }.count * 2 >= max(1, items.count) || marks.compactMap { $0 }.count * 2 >= max(1, items.count) }
    var dark = false, plain = true                 // тёмный ли фон; ровный ли он

    var words: Int { items.reduce(0) { $0 + $1.title.count + $1.text.count } }
    var hasText: Bool { !items.isEmpty }
    /// Список, который можно разложить по местам
    var isList: Bool { others == 0 && (2...9).contains(items.count) && words < 1100 }

    static func flat(_ p: XNode) -> String { p.elements.map { $0.local == "br" ? " " : ($0.first("t")?.innerText ?? "") }.joined().trimmingCharacters(in: .whitespacesAndNewlines) }

    static func read(_ d: Deck, _ part: String) -> Stuff {
        var s = Stuff()
        let r = Renderer(Ctx(d, part), number: 1), kids = r.ctx.slide.at("cSld/spTree")?.kids ?? [], z = d.size, W = Double(z.width), H = Double(z.height)
        var texts: [(id: String, node: XNode, f: Frame, ph: Bool)] = []
        for (i, n) in kids.enumerated() where ["sp", "pic", "grpSp", "graphicFrame", "cxnSp", "AlternateContent", "contentPart"].contains(n.local) {
            let id = Editor.animID(n), f = r.topFrame(i) ?? Frame(x: 0, y: 0, w: 0, h: 0), ph = Ctx.ph(n)?["type"] ?? (Ctx.ph(n) != nil ? "obj" : "")
            if ["dt", "ftr", "sldNum"].contains(ph) { continue }
            if n.local == "pic" {
                let kind = ObjectKind.of(n)
                guard kind == .picture, f.w * f.h > W * H * 0.03, let b = n.at("blipFill/blip"), let l = d.rel(part, id: b.rAttr("embed")), let img = d.blob(l.target)?.image else { s.others += 1; continue }
                s.pics.append(study(Pic(id: id, w: Double(img.width), h: Double(img.height), photo: isPhoto(img)), img))
                s.pics[s.pics.count - 1].at = CGPoint(x: (f.x / W * 1600).rounded(), y: (f.y / H * 900).rounded())
                s.pics[s.pics.count - 1].size = CGSize(width: f.w / W * 1600, height: f.h / H * 900)
                continue
            }
            let words = n.local == "sp" ? Compare.text(n) : ""
            if n.local == "sp", ["title", "ctrTitle"].contains(ph) { if !words.isEmpty { s.title = id; s.titleText = words; s.titleFrame = f }; continue }
            if n.local == "sp", words.isEmpty, !ph.isEmpty { continue }
            let own = n.at("spPr")?.elements.contains { ["solidFill", "gradFill", "blipFill", "pattFill"].contains($0.local) } ?? false
            guard n.local == "sp", !words.isEmpty, abs(f.rot) < 0.5, !own, !ph.isEmpty || n.at("nvSpPr/cNvSpPr")?["txBox"] == "1" else { s.others += 1; continue }
            texts.append((id: id, node: n, f: f, ph: !ph.isEmpty))
        }
        let sure = s.title          // настоящий заголовок, а не догадка
        // Без заполнителя заголовком считается короткая верхняя надпись
        if s.title.isEmpty, texts.count > 1, let t = texts.min(by: { $0.f.y < $1.f.y }), t.f.y < H * 0.25, Compare.text(t.node).count < 90 {
            s.title = t.id; s.titleText = Compare.text(t.node); s.titleFrame = t.f
            texts.removeAll { $0.id == t.id }
        }
        texts.sort { abs($0.f.y - $1.f.y) > 20 ? $0.f.y < $1.f.y : $0.f.x < $1.f.x }
        s.bodies = texts.map { $0.id }
        for t in texts {
            let ps = (t.node.first("txBody")?.all("p") ?? []).filter { !flat($0).isEmpty }, base = ps.map { $0.first("pPr")?.int("lvl") ?? 0 }.min() ?? 0
            if texts.count > 1 {     // каждая надпись — один пункт
                if let h = ps.first { s.items.append(item(h, Array(ps.dropFirst()))) }
                continue
            }
            var head: XNode?, more: [XNode] = []
            for p in ps {
                if (p.first("pPr")?.int("lvl") ?? 0) <= base { if let h = head { s.items.append(item(h, more)) }; head = p; more = [] } else { more.append(p) }
            }
            if let h = head { s.items.append(item(h, more)) }
        }

        if s.others > 0 { _ = s.sortOut(d, part, r, kids, W, H, sure) }

        // Место под содержимое — как задумано в макете
        let tf = s.titleFrame, low = tf.map { $0.y < H * 0.4 ? $0.y + $0.h : H * 0.08 } ?? H * 0.08
        var a = Frame(x: W * 0.06, y: low + H * 0.03, w: W * 0.88, h: H * 0.90 - low - H * 0.03)
        let slots = r.ctx.layout?.at("cSld/spTree")?.elements.filter { n in Ctx.ph(n).map { ["obj", "body"].contains($0["type"] ?? "obj") } ?? false }.compactMap { r.ctx.frame($0, r.ctx.layoutPart ?? "") } ?? []
        if let b = slots.max(by: { $0.w * $0.h < $1.w * $1.h }), b.w > W * 0.55, b.h > H * 0.4 { a = Frame(x: b.x, y: max(b.y, low + H * 0.01), w: b.w, h: b.y + b.h - max(b.y, low + H * 0.01)) }
        if a.h < H * 0.4 { a = Frame(x: W * 0.06, y: H * 0.24, w: W * 0.88, h: H * 0.66) }
        if s.complex, !s.title.isEmpty { let y = s.low + H * 0.03; a = Frame(x: W * 0.045, y: y, w: W * 0.91, h: H * 0.925 - y) }
        s.area = a

        // Фон макета: тёмный или светлый, есть ли плашка под заголовком
        if let img = Renderer.image(d, part, number: 1, width: 96, scale: 1, layer: .back)?.cgImage(forProposedRect: nil, context: nil, hints: nil), let q = Raster(img, maxSide: nil) {
            func light(_ f: Frame) -> (mean: Double, spread: Double) {
                let k = Double(q.w) / W, x0 = max(0, Int(f.x * k)), x1 = min(q.w, max(x0 + 1, Int((f.x + f.w) * k))), y0 = max(0, Int(f.y * k)), y1 = min(q.h, max(y0 + 1, Int((f.y + f.h) * k)))
                var m = 0.0, v = 0.0, n = 0.0
                for y in y0..<max(y0, y1) { for x in x0..<max(x0, x1) { let i = (y * q.w + x) * 4, sum = 30 * Int(q.px[i]) + 59 * Int(q.px[i + 1]) + 11 * Int(q.px[i + 2]); let l = Double(sum) / 25500; m += l; v += l * l; n += 1 } }
                guard n > 0 else { return (1, 0) }
                let mean = m / n
                return (mean, max(0, v / n - mean * mean).squareRoot())
            }
            let l = light(a)
            s.dark = l.mean < 0.45
            s.plain = light(Frame(x: 0, y: 0, w: W, h: H)).spread < 0.05
            if let t = tf { s.banner = abs(light(t).mean - l.mean) > 0.22 }
        }
        if s.complex { s.simple = bare(d, part, r, kids) }
        return s
    }
    /// Фигуры без слов, на которых ничего не лежит, — украшение. Если без них слайд обычный (заголовок, список, фотография),
    /// ему предлагаются все раскладки, а не только раскладки блоков
    private static func bare(_ d: Deck, _ part: String, _ r: Renderer, _ kids: [XNode]) -> [Stuff] {
        var full: [Frame] = [], loose: [(id: String, f: Frame)] = []
        for (i, n) in kids.enumerated() where ["sp", "pic"].contains(n.local) {
            guard let f = r.topFrame(i) else { continue }
            if n.local == "pic" || !Compare.text(n).isEmpty { full.append(f) } else if Ctx.ph(n) == nil { loose.append((id: Editor.animID(n), f: f)) }
        }
        let gone = loose.filter { o in !full.contains { $0.x + $0.w / 2 > o.f.x && $0.x + $0.w / 2 < o.f.x + o.f.w && $0.y + $0.h / 2 > o.f.y && $0.y + $0.h / 2 < o.f.y + o.f.h } }.map { $0.id }
        guard !gone.isEmpty, let t = d.tree(part)?.copy() else { return [] }
        t.at("cSld/spTree")?.kids.removeAll { gone.contains(Editor.animID($0)) }
        let c = Deck(copy: d)
        c.putXML(part, t)
        var s = read(c, part)
        guard s.others == 0, !s.complex, !s.empty else { return [] }
        s.gone = gone
        return [s]
    }
    /// «Название: пояснение» делится на две части
    static func item(_ h: XNode, _ more: [XNode]) -> Item {
        let t = flat(h)
        if more.isEmpty, h.descend("hlinkClick") == nil {
            for m in [": ", " — ", " – ", " - "] {
                guard let r = t.range(of: m) else { continue }
                let a = String(t[..<r.lowerBound]), b = String(t[r.upperBound...]).trimmingCharacters(in: .whitespaces)
                if a.count >= 2, a.count <= 42, b.count >= 8 { return Item(head: Board.words(a), more: [Board.words(b)], title: a, text: b) }
            }
        }
        return Item(head: h, more: more, title: t, text: more.map { flat($0) }.joined(separator: "\n"))
    }
    static func study(_ p: Pic, _ i: CGImage) -> Pic {
        var q = p
        guard !p.photo, let m = Raster(i, maxSide: 200) else { return q }
        var x0 = m.w, x1 = -1, y0 = m.h, y1 = -1, solid = 0, black = 0, light = 0, dusk = 0
        for y in 0..<m.h { for x in 0..<m.w {
            let k = (y * m.w + x) * 4
            guard m.px[k + 3] > 60 else { continue }
            solid += 1
            if Int(m.px[k]) + Int(m.px[k + 1]) + Int(m.px[k + 2]) < 270 { dusk += 1 }
            if Int(m.px[k]) + Int(m.px[k + 1]) + Int(m.px[k + 2]) > 690 * Int(m.px[k + 3]) / 255 { light += 1 }
            if m.px[k + 3] > 200, m.px[k] < 50, m.px[k + 1] < 50, m.px[k + 2] < 50 { black += 1 }
            x0 = min(x0, x); x1 = max(x1, x); y0 = min(y0, y); y1 = max(y1, y)
        } }
        guard solid > 0, x1 > x0, y1 > y0, solid < m.w * m.h * 92 / 100 else { return q }
        q.clear = true
        q.pale = light > solid * 85 / 100
        q.inky = black > solid * 5 / 100 || dusk > solid * 40 / 100
        q.dense = solid * 100 > (x1 - x0 + 1) * (y1 - y0 + 1) * 42
        q.l = Double(x0) / Double(m.w); q.r = 1 - Double(x1 + 1) / Double(m.w); q.t = Double(y0) / Double(m.h); q.b = 1 - Double(y1 + 1) / Double(m.h)
        q.w = p.w * (1 - q.l - q.r); q.h = p.h * (1 - q.t - q.b)
        // Сколько непрозрачного на самом краю рисунка
        func full(_ n: Int, _ at: (Int) -> Int) -> Double { Double((0..<n).filter { m.px[at($0) * 4 + 3] > 60 }.count) / Double(n) }
        let w = m.w, low = max(y0, y1 - 1), east = max(x0, x1 - 1), west = min(x1, x0 + 1)
        q.foot = full(w) { low * w + $0 } * Double(w) / Double(x1 - x0 + 1) > 0.22
        let tall = Double(m.h) / Double(y1 - y0 + 1), e = full(m.h) { $0 * w + east } * tall, v = full(m.h) { $0 * w + west } * tall
        q.side = max(e, v) < 0.30 ? 0 : (e >= v ? 1 : -1)
        return q
    }
    /// Фотографию можно обрезать, а схему, логотип и снимок экрана — нет
    static func isPhoto(_ i: CGImage) -> Bool {
        guard let r = Raster(i, maxSide: 48) else { return false }
        var count: [Int: Int] = [:], clear = 0
        for k in stride(from: 0, to: r.px.count, by: 4) {
            if r.px[k + 3] < 250 { clear += 1 }
            let a = Int(r.px[k] >> 4), b = Int(r.px[k + 1] >> 4), c = Int(r.px[k + 2] >> 4), key = a * 256 + b * 16 + c
            count[key, default: 0] += 1
        }
        let n = r.px.count / 4
        return clear < n / 50 && (count.values.max() ?? 0) < n * 30 / 100 && i.width >= 400
    }
}

// MARK: - Сборка

/// Слайд, на котором собирается один вариант
final class Board {
    let d: Deck, p: String, s: XNode, t: XNode, st: Stuff, c: Ctx, accent: Int, look: IdeaLook
    let W: Double, H: Double, u: Double         // u — во сколько раз слайд выше обычных 540 пунктов
    var used = Set<String>()                    // какие родные значки уже стоят на местах
    private var last: Int, under: Int           // сколько фигур уже положено под содержимое
    private let face: String

    init?(_ d: Deck, _ p: String, _ st: Stuff, accent: Int, look: IdeaLook = .soft) {
        let s = d.edit(p)
        guard let t = s.at("cSld/spTree") else { return nil }
        self.d = d; self.p = p; self.s = s; self.t = t; self.st = st; self.accent = accent; self.look = look
        c = Ctx(d, p)
        W = Double(d.size.width); H = Double(d.size.height); u = H / 540
        last = Editor.freeID(s)
        under = t.kids.firstIndex { !["nvGrpSpPr", "grpSpPr"].contains($0.local) } ?? t.kids.count
        face = c.minor
    }

    // Цвета
    var acc: String { hue(0) }
    var soft: String { pale(0) }
    var deep: String { main("<a:lumMod val=\"50000\"/>") }
    let white = "<a:srgbClr val=\"FFFFFF\"/>"
    var ink: String { night ? white : "<a:schemeClr val=\"tx1\"/>" }
    /// Белый или тёмный текст читается на цвете темы
    var over: String { on(0) }
    static func fill(_ c: String) -> String { c.hasPrefix("<a:gradFill") ? c : "<a:solidFill>\(c)</a:solidFill>" }

    func node(_ id: String) -> XNode? { t.kids.first { Editor.animID($0) == id } }
    func drop(_ ids: [String]) { t.kids.removeAll { ids.contains(Editor.animID($0)) }; Editor.cleanTiming(s, Set(ids)) }

    static func words(_ x: String) -> XNode { XNode("a:p", [], [XNode("a:r", [], [XNode("a:rPr", [(k: "lang", v: "ru-RU")]), XNode("a:t", [], [.textNode(x)])])]) }
    /// Абзац в новом виде: слова, ссылки, курсив и подчёркивание остаются, размер и цвет задаёт вариант
    func line(_ src: XNode, _ size: Double, _ color: String, _ align: String = "l", bold: Bool? = nil, gap: Double = 0) -> XNode {
        let p = XNode("a:p")
        p.kids.append(XNode.make("<a:pPr marL=\"0\" indent=\"0\" algn=\"\(align)\"><a:lnSpc><a:spcPct val=\"100000\"/></a:lnSpc><a:spcBef><a:spcPts val=\"\(Int(gap * 100))\"/></a:spcBef><a:spcAft><a:spcPts val=\"0\"/></a:spcAft><a:buNone/></a:pPr>"))
        for k in src.elements where ["r", "fld", "br", "m"].contains(k.local) {
            if Equation.isMath(k) { let l = Equation.plain(k); Board.dress(l, size, color, nil); p.kids.append(Equation.node(Equation.root(k), l, alone: Equation.alone(k), like: k)); continue }
            let x = k.copy(), r = x.first("rPr") ?? Board.look(x)
            Board.dress(r, size, color, bold)
            p.kids.append(x)
        }
        return p
    }
    static func look(_ x: XNode) -> XNode { let n = XNode("a:rPr", [(k: "lang", v: "ru-RU")]); x.kids.insert(n, at: 0); return n }
    static func dress(_ r: XNode, _ size: Double?, _ color: String?, _ bold: Bool?) {
        if let z = size { r["sz"] = String(Int((z * 2).rounded()) * 50) }
        if let b = bold { r["b"] = b ? "1" : "0" }
        if let c = color {
            r.kids.removeAll { ["ln", "solidFill", "gradFill", "noFill", "blipFill", "pattFill", "effectLst", "latin", "ea", "cs", "sym"].contains($0.local) }
            r.kids.insert(XNode.make(fill(c)), at: 0)
        }
    }

    @discardableResult
    func shape(_ prst: String, _ f: Frame, _ fill: String?, line: String? = nil, wide: Double = 1, adj: String = "", _ text: [XNode] = [], anchor: String = "ctr", pad: Double = 0, back: Bool = false, shadow: Bool = false, name: String = "Idea") -> XNode {
        let ln = line.map { "<a:ln w=\"\(emu(wide * u))\">" + Board.fill($0) + "</a:ln>" } ?? "<a:ln><a:noFill/></a:ln>"
        let sh = shadow ? "<a:effectLst><a:outerShdw blurRad=\"\(emu(10 * u))\" dist=\"\(emu(3 * u))\" dir=\"5400000\" algn=\"t\" rotWithShape=\"0\"><a:srgbClr val=\"000000\"><a:alpha val=\"22000\"/></a:srgbClr></a:outerShdw></a:effectLst>" : ""
        let i = emu(pad * u), id = last
        last += 1
        let n = XNode.make("<p:sp><p:nvSpPr><p:cNvPr id=\"\(id)\" name=\"\(name) \(id - 1)\"/><p:cNvSpPr/><p:nvPr/></p:nvSpPr><p:spPr>\(Snip.xfrm(f))<a:prstGeom prst=\"\(prst)\"><a:avLst>\(adj)</a:avLst></a:prstGeom>\(fill.map { Board.fill($0) } ?? "<a:noFill/>")\(ln)\(sh)</p:spPr><p:txBody><a:bodyPr wrap=\"square\" lIns=\"\(i)\" tIns=\"\(i)\" rIns=\"\(i)\" bIns=\"\(i)\" rtlCol=\"0\" anchor=\"\(anchor)\"><a:noAutofit/></a:bodyPr><a:lstStyle/></p:txBody></p:sp>")
        n.first("txBody")?.kids += text.isEmpty ? [XNode.make("<a:p><a:endParaRPr lang=\"ru-RU\"/></a:p>")] : text
        put(n, back)
        return n
    }
    func put(_ n: XNode, _ back: Bool) {
        if back { t.kids.insert(n, at: under); under += 1; return }
        t.kids.insert(n, at: t.kids.firstIndex(where: { $0.local == "extLst" }) ?? t.kids.count)
    }
    /// Рисунок уходит под остальное содержимое
    func sink(_ n: XNode) { t.kids.removeAll { $0 === n }; put(n, true) }

    // Текст: какой размер помещается
    func high(_ s: String, _ size: Double, _ bold: Bool, _ w: Double) -> Double {
        if s.isEmpty { return 0 }
        let r = NSAttributedString(string: s, attributes: [.font: Fonts.font(face, size, bold: bold, italic: false)]).boundingRect(with: NSSize(width: max(8, w * 0.97), height: 1e6), options: [.usesLineFragmentOrigin, .usesFontLeading])
        return Double(r.height)
    }
    private func widest(_ s: String, _ size: Double, _ bold: Bool) -> Double {
        let f = Fonts.font(face, size, bold: bold, italic: false)
        return s.components(separatedBy: .whitespacesAndNewlines).map { Double(NSAttributedString(string: $0, attributes: [.font: f]).size().width) }.max() ?? 0
    }
    /// Один размер на все пункты; nil — мельче, чем читается из зала
    func size(_ l: [(head: String, text: String)], _ w: Double, _ h: Double, most: Double = 22, least: Double = 12) -> Double? {
        // Пункты без пояснений короткие: им можно быть крупнее
        let bare = l.count == st.items.count && st.items.allSatisfy { $0.more.isEmpty }
        var z = most * u * (bare ? 1.35 : 1)
        while z >= least * u - 0.01 {
            let ok = l.allSatisfy { (x: (head: String, text: String)) -> Bool in
                let two = !x.text.isEmpty, big = two ? z * 1.12 : z
                var tall = high(x.head, big, two, w)
                if two {
                    // Между строками пояснения есть промежутки
                    let breaks = Double(x.text.components(separatedBy: "\n").count - 1)
                    tall += high(x.text, z * 0.92, false, w) + z * 0.3 + z * 0.12 * breaks
                }
                return tall <= h && widest(x.head, big, two) <= w
            }
            if ok { return z }
            z -= max(0.5, u * 0.5)
        }
        return nil
    }
    var pairs: [(head: String, text: String)] { st.items.map { ($0.title, $0.text) } }
    func lines(_ i: Stuff.Item, _ z: Double, _ color: String, _ align: String = "l") -> [XNode] {
        if i.more.isEmpty { return [line(i.head, z, color, align, bold: nil)] }
        return [line(i.head, z * 1.12, color, align, bold: true)] + i.more.enumerated().map { line($0.element, z * 0.92, color, align, bold: false, gap: $0.offset == 0 ? z * 0.3 : z * 0.12) }
    }

    /// Готовый блок текста на новом месте. false — не помещается
    func pour(_ id: String, _ f: Frame, color: String? = nil, most: Double, least: Double = 12, anchor: String? = nil, align: String? = nil, bold: Bool = false) -> Bool {
        guard let n = node(id), let b = n.first("txBody") else { return false }
        let ps = b.all("p"), bp = b.ensure("a:bodyPr", before: ["lstStyle", "p"])
        var z = most * u, fits = false
        while z >= least * u - 0.01 {
            var h = 0.0, wide = true
            for p in ps { let s = Compare.text(XNode("x", [], [p])), k = (p.first("pPr")?.int("lvl") ?? 0) > 0 ? 0.88 : 1.0; h += high(s.isEmpty ? " " : s, z * k, bold, f.w - 34 * u) * 1.06 + z * 0.35; if widest(s, z * k, bold) > f.w - 20 * u { wide = false } }
            if h <= f.h - 8 * u, wide { fits = true; break }
            z -= max(0.5, u)
        }
        guard fits else { return false }
        Editor.setFrame(n, f)
        bp.kids.removeAll { ["normAutofit", "spAutoFit", "noAutofit"].contains($0.local) }
        bp.insert(XNode("a:normAutofit"), before: ["scene3d", "sp3d", "flatTx", "extLst"])
        if let a = anchor { bp["anchor"] = a }
        for p in ps {
            let k = (p.first("pPr")?.int("lvl") ?? 0) > 0 ? 0.88 : 1.0
            if let a = align { p.ensure("a:pPr", before: ["r", "br", "fld", "endParaRPr"])["algn"] = a }
            for r in p.elements where ["r", "fld", "br"].contains(r.local) {
                let q = r.first("rPr") ?? Board.look(r)
                Board.dress(q, z * k, color, bold ? true : nil)
            }
        }
        return true
    }

    // Рисунки
    /// Кадр заполняет место целиком. У высоких мест чуть важнее верх: там лица
    func fit(_ x: Stuff.Pic, _ f: Frame, _ geo: String = "<a:prstGeom prst=\"rect\"><a:avLst/></a:prstGeom>") {
        if x.clear { let k = min(f.w / x.w, f.h / x.h), w = x.w * k, h = x.h * k; whole(x, Frame(x: f.x + (f.w - w) / 2, y: f.y + (f.h - h) / 2, w: w, h: h, rot: f.rot)); return }
        guard let n = node(x.id), let b = n.first("blipFill"), let sp = n.first("spPr") else { return }
        Editor.setFrame(n, f)
        sp.kids.removeAll { ["prstGeom", "custGeom", "ln", "effectLst", "scene3d", "sp3d"].contains($0.local) }
        sp.insert(XNode.make(geo), before: ["noFill", "solidFill", "gradFill", "blipFill", "pattFill", "extLst"])
        b.remove("srcRect")
        let a = (f.w / f.h) / (x.w / x.h)
        var cut: [(k: String, v: String)] = []
        if a < 0.995 { let e = (1 - a) / 2 * 100000; cut = [(k: "l", v: String(Int(e))), (k: "r", v: String(Int(e)))] }
        if a > 1.005 { let e = (1 - 1 / a) * 100000; cut = [(k: "t", v: String(Int(e * 0.38))), (k: "b", v: String(Int(e * 0.62)))] }
        if !cut.isEmpty { b.insert(XNode("a:srcRect", cut), before: ["tile", "stretch"]) }
    }
    /// Схема или логотип: целиком, на подложке
    func hang(_ x: Stuff.Pic, _ f: Frame) {
        guard node(x.id) != nil else { return }
        // Рисунку без фона белая подложка только мешает
        if !x.clear { shape("roundRect", f, white, line: soft, adj: "<a:gd name=\"adj\" fmla=\"val 3500\"/>", back: true, shadow: true) }
        let m = x.clear ? 0 : min(f.w, f.h) * 0.06, k = min((f.w - 2 * m) / x.w, (f.h - 2 * m) / x.h), w = x.w * k, h = x.h * k
        whole(x, Frame(x: f.x + (f.w - w) / 2, y: f.y + (f.h - h) / 2, w: w, h: h))
    }
    func show(_ x: Stuff.Pic, _ f: Frame) { if x.photo { fit(x, f) } else { hang(x, f) } }

    func icon(_ i: MIcon, _ f: Frame, _ color: RGBA) {
        guard let img = MIconRender.image(i, size: 256, color: color.ns), let t = img.tiffRepresentation, let png = NSBitmapImageRep(data: t)?.representation(using: .png, properties: [:]) else { return }
        let r = d.addRel(p, kind: "image", target: d.addImage(png, ext: "png"))
        let n = Snip.picture(id: last, name: "Idea \(last - 1)", rid: r, f)
        n.at("nvPicPr/cNvPr")?["descr"] = i.title
        last += 1
        put(n, false)
    }
}

// MARK: - Варианты

struct Idea: Identifiable {
    let name: String, title: String, looks: [IdeaLook]
    var st: Stuff
    let make: (Board) -> Bool
    var keep = false                    // только украшает: ничего со слайда не убирается
    var id: String { name }

    // Значок по словам пункта
    private static let signs: [(MIcon, [String])] = MIcons.all.compactMap { (i: MIcon) -> (MIcon, [String])? in
        guard case .none = i.shape else { return nil }
        let all = (i.name + " " + i.en + " " + i.words).lowercased()
        return (i, all.components(separatedBy: CharacterSet.alphanumerics.inverted).filter { $0.count > 3 })
    }
    private static func sign(_ s: String, _ used: Set<String>) -> MIcon? {
        let w = s.lowercased().components(separatedBy: CharacterSet.alphanumerics.inverted).filter { $0.count > 3 }
        var best: (Int, MIcon)?
        for (n, x) in w.enumerated() {
            let stem = String(x.prefix(max(4, x.count - 2)))
            for (i, l) in signs where !used.contains(i.id) && l.contains(where: { $0.hasPrefix(stem) || (stem.hasPrefix($0) && $0.count > 4) }) { let v = 100 - n * 5 + stem.count; if best == nil || v > best!.0 { best = (v, i) } }
        }
        return best?.1
    }
    private static let year = try! NSRegularExpression(pattern: "^(\\d{1,2}[./]\\d{1,2}[./]\\d{2,4}|(?:январ|феврал|март|апрел|май|мая|июн|июл|август|сентябр|октябр|ноябр|декабр)[а-я]*(?:\\s+\\d{4})?|(?:I{1,3}|IV|[1-4])\\s*(?:кв\\.?|квартал)(?:\\s+\\d{4})?|(?:19|20)\\d{2}(?:\\s*[–-]\\s*(?:19|20)?\\d{2})?(?:\\s*г(?:од|\\.)?)?)[\\s:,.–—-]*", options: [.caseInsensitive])
    private static let sum = try! NSRegularExpression(pattern: "\\d[\\d\\s\\u00A0]*(?:[.,]\\d+)?\\s*(?:%|\\+|×|тыс\\.?|млн\\.?|млрд\\.?|трлн\\.?|₽|\\$|€)?", options: [.caseInsensitive])

    /// Дата в начале пункта и то, что после неё
    private static func date(_ s: String) -> (String, String)? {
        let ns = s as NSString
        guard let m = year.firstMatch(in: s, range: NSRange(location: 0, length: ns.length)), m.range.length > 0 else { return nil }
        let rest = ns.substring(from: NSMaxRange(m.range)).trimmingCharacters(in: .whitespaces), tag = ns.substring(with: m.range(at: 1))
        // «2000 камер» — количество, а не год
        if tag.count == 4, let c = rest.first, c.isLowercase { return nil }
        return (ns.substring(with: m.range(at: 1)).trimmingCharacters(in: .whitespaces), rest)
    }
    /// «Более» | «2500» | «сертифицированных партнёров»
    private static func number(_ s: String) -> (String, String, String)? {
        let ns = s as NSString
        guard date(s) == nil, let m = sum.firstMatch(in: s, range: NSRange(location: 0, length: ns.length)) else { return nil }
        let v = ns.substring(with: m.range).trimmingCharacters(in: .whitespaces), a = ns.substring(to: m.range.location).trimmingCharacters(in: .whitespaces), b = ns.substring(from: NSMaxRange(m.range)).trimmingCharacters(in: .whitespaces)
        // «3D-модель», «24/7», «IP65» — не количество
        let end = NSMaxRange(m.range), start = m.range.location
        if end < ns.length, ns.substring(with: m.range).last?.isWhitespace == false, let c = ns.substring(from: end).first, c.isLetter || c.isNumber || "-/:.".contains(c) { return nil }
        if start > 0, let c = ns.substring(to: start).last, !c.isWhitespace, !"~≈>+$€(«".contains(c) { return nil }
        guard v.count <= 11, a.count <= 24, !(a + b).isEmpty else { return nil }
        return (a, v, b)
    }
    static func grid(_ a: Frame, _ n: Int, _ cols: Int, _ gap: Double) -> [Frame] {
        let rows = (n + cols - 1) / cols, w = (a.w - gap * Double(cols - 1)) / Double(cols), h = (a.h - gap * Double(rows - 1)) / Double(rows)
        return (0..<n).map { i in
            let r = i / cols, inRow = r == rows - 1 ? n - r * cols : cols
            let shift = Double(cols - inRow) * (w + gap) / 2            // неполный ряд стоит по середине
            return Frame(x: a.x + Double(i % cols) * (w + gap) + shift, y: a.y + Double(r) * (h + gap), w: w, h: h)
        }
    }
    private static let slant = "<a:custGeom><a:avLst/><a:gdLst/><a:ahLst/><a:cxnLst/><a:rect l=\"0\" t=\"0\" r=\"r\" b=\"b\"/><a:pathLst><a:path w=\"100\" h=\"100\"><a:moveTo><a:pt x=\"24\" y=\"0\"/></a:moveTo><a:lnTo><a:pt x=\"100\" y=\"0\"/></a:lnTo><a:lnTo><a:pt x=\"100\" y=\"100\"/></a:lnTo><a:lnTo><a:pt x=\"0\" y=\"100\"/></a:lnTo><a:close/></a:path></a:pathLst></a:custGeom>"

    /// Подходящие слайду варианты, самые уместные впереди
    static func list(_ st0: Stuff) -> [Idea] {
        var st = st0, l: [Idea] = []
        if st.marks.isEmpty { st.marks = marks(st) }
        func add(_ id: String, _ t: String, _ k: [IdeaLook], _ f: @escaping (Board) -> Bool) { l.append(Idea(name: id, title: t, looks: k.filter { $0.suits(st) }, st: st, make: f)) }
        let n = st.items.count

        // Список
        if st.isList, st.pics.isEmpty {
            let dates = st.items.filter { date($0.title) != nil }.count, sums = st.items.filter { number($0.title) != nil }.count
            if n <= 4, sums * 10 >= n * 6 { numbers(add) }
            if dates * 10 >= n * 6, n >= 3 { time(add) }
            cards(add, n)
            icons(add, st)
            whole(add, st)
            if n >= 3 { steps(add, n) }
            rows(add)
            big(add, n)
            if dates * 10 < n * 6, n >= 3 { time(add) }
            if !st.banner, !st.title.isEmpty, !st.complex { split(add) }
        }
        // Готовые свободные раскладки
        for (i, p) in Poster.ready(st).enumerated() { add("poster\(i)", p.name, IdeaLook.flat) { p.make($0) } }
        kits(add, st)
        // Один рисунок
        if st.parts.isEmpty, st.pics.count == 1, st.others == 0, st.bodies.count <= 1 { photo(add, st); photos(add, st) }
        // Несколько рисунков
        if st.parts.isEmpty, (2...6).contains(st.pics.count), st.others == 0, st.bodies.count <= 1 { album(add, st) }
        // Только заголовок или короткая мысль
        if st.parts.isEmpty, st.pics.isEmpty, st.others == 0, n <= 1, st.words < 260, !st.title.isEmpty || n == 1 { cover(add, st) }
        if st.parts.isEmpty, !st.complex, st.pics.isEmpty, st.others == 0, n == 1, st.words < 420 { quote(add); thoughts(add, st) }
        grounds(add, st)
        decor(add, st)
        if st.complex { for i in l.indices where ["edge", "bubbles", "foam", "sand", "plain"].contains(l[i].name) { l[i].keep = true } }
        l = l.filter { !$0.looks.isEmpty }
        // Без украшений слайд обычный: сначала его раскладки, потом раскладки блоков
        if let s = st.simple.first { let own = Set(l.map { $0.name }); l = list(s).filter { !own.contains($0.name) } + l }
        return l
    }
    typealias Add = (String, String, [IdeaLook], @escaping (Board) -> Bool) -> Void

    private static func cards(_ add: Add, _ n: Int) {
        add("cards", "Карточки", IdeaLook.all) { b in
            let cols = n <= 3 ? n : (n == 4 ? (b.st.words > 260 ? 2 : 4) : 3), g = grid(b.st.area, n, cols, 14 * b.u), pad = 13.0, solid = b.look.card == .solid
            guard let z = b.size(b.pairs, g[0].w - 2 * pad * b.u, g[0].h - (2 * pad + 6) * b.u, most: 20) else { return false }
            b.drop(b.st.bodies)
            for (i, f) in b.st.items.enumerated() {
                let q = g[i], high = cols == n ? max(min(q.h, q.w * 1.25), q.h * 0.72) : q.h, c = Frame(x: q.x, y: q.y + (q.h - high) / 2, w: q.w, h: high)
                b.card(i, c, b.lines(f, z, b.inkOn(i)), anchor: solid ? "ctr" : "t", pad: pad + (solid ? 0 : 4))
                if !solid { b.shape("rect", Frame(x: c.x + (pad + 4) * b.u, y: c.y, w: 34 * b.u, h: 4.5 * b.u), b.hue(i)) }
            }
            return true
        }
        add("medals", "Карточки со знаками", IdeaLook.all) { b in
            // Кружок сидит на верхнем крае карточки
            let cols = n <= 4 ? n : 3, r = 54 * b.u, a = b.st.area, rows = Double((n + cols - 1) / cols)
            let g = grid(Frame(x: a.x, y: a.y, w: a.w, h: a.h), n, cols, 16 * b.u), pad = 12.0
            guard r < g[0].h * 0.45, let z = b.size(b.pairs, g[0].w - 2 * pad * b.u, g[0].h - r - 2 * pad * b.u, most: 19) else { return false }
            b.drop(b.st.bodies)
            for (i, f) in b.st.items.enumerated() {
                let q = g[i], high = rows == 1 ? min(q.h, max(q.w * 1.3, q.h * 0.75)) : q.h, y = q.y + (q.h - high) / 2
                b.card(i, Frame(x: q.x, y: y + r / 2, w: q.w, h: high - r / 2))
                b.badge(i, Frame(x: q.x + (q.w - r) / 2, y: y, w: r, h: r))
                if b.look.card == .solid { b.shape(b.look.marker, Frame(x: q.x + (q.w - r) / 2, y: y, w: r, h: r), nil, line: b.night ? b.deep : b.white, wide: 3) }
                b.shape("rect", Frame(x: q.x + pad * b.u, y: y + r + 4 * b.u, w: q.w - 2 * pad * b.u, h: high - r - (pad + 4) * b.u), nil, b.lines(f, z, b.inkOn(i), "ctr"), anchor: "t", pad: 2)
            }
            return true
        }
    }
    /// Значок по смыслу к каждому пункту
    private static func marks(_ st: Stuff) -> [MIcon?] {
        var used = Set<String>()
        return st.items.map { (i: Stuff.Item) -> MIcon? in
            let s = sign(i.title + " " + i.text, used)
            if let x = s { used.insert(x.id) }
            return s
        }
    }
    private static func icons(_ add: Add, _ st: Stuff) {
        guard st.iconic else { return }
        add("icons", "Со значками", IdeaLook.all) { b in
            let n = b.st.items.count, cols = n > 3 ? 2 : 1, g = grid(b.st.area, n, cols, 16 * b.u), r = min(g[0].h * 0.72, 58 * b.u), x0 = r + 14 * b.u
            guard let z = b.size(b.pairs, g[0].w - x0, g[0].h, most: 20) else { return false }
            b.drop(b.st.bodies)
            for (i, f) in b.st.items.enumerated() {
                let q = g[i]
                b.badge(i, Frame(x: q.x, y: q.y + (q.h - r) / 2, w: r, h: r))
                b.shape("rect", Frame(x: q.x + x0, y: q.y, w: q.w - x0, h: q.h), nil, b.lines(f, z, b.ink))
            }
            return true
        }
    }
    private static func steps(_ add: Add, _ n: Int) {
        guard n <= 5 else { return }
        add("steps", "Шаги", IdeaLook.all) { b in
            let a = b.st.area, g = grid(a, n, n, 8 * b.u), top = min(62 * b.u, a.h * 0.24), y = a.y + a.h * 0.10
            guard let z = b.size(b.pairs, g[0].w - 14 * b.u, a.h * 0.9 - top - 16 * b.u, most: 18) else { return false }
            b.drop(b.st.bodies)
            for (i, f) in b.st.items.enumerated() {
                let q = g[i]
                b.shape(i == 0 ? "homePlate" : "chevron", Frame(x: q.x - (i == 0 ? 0 : top * 0.16), y: y, w: q.w + top * 0.16, h: top), b.hue(i), adj: "<a:gd name=\"adj\" fmla=\"val 32000\"/>", [b.line(Board.words(String(i + 1)), top * 0.42, b.on(i), "ctr", bold: true)])
                b.shape("rect", Frame(x: q.x, y: y + top + 14 * b.u, w: q.w - 6 * b.u, h: a.h * 0.9 - top - 14 * b.u), nil, b.lines(f, z, b.ink), anchor: "t", pad: 4)
            }
            return true
        }
    }
    private static func time(_ add: Add) {
        add("time", "Лента времени", IdeaLook.all) { b in
            let n = b.st.items.count, a = b.st.area, g = grid(a, n, n, 10 * b.u), y = a.y + a.h * 0.30, r = 15 * b.u
            let l = b.st.items.enumerated().map { x -> (tag: String, rest: String?) in
                if let k = date(x.element.title) { return (tag: k.0, rest: k.1) }
                return (tag: String(x.offset + 1), rest: nil)
            }
            let texts = b.st.items.enumerated().map { x -> (head: String, text: String) in (l[x.offset].rest ?? x.element.title, x.element.text) }
            guard let z = b.size(texts, g[0].w - 10 * b.u, a.h * 0.62 - r, most: 17), let zt = b.size(l.map { (head: $0.tag, text: "") }, g[0].w, a.h * 0.2, most: 26, least: 13) else { return false }
            b.drop(b.st.bodies)
            b.shape("rect", Frame(x: a.x, y: y - 1.5 * b.u, w: a.w, h: 3 * b.u), b.soft)
            for (i, f) in b.st.items.enumerated() {
                let q = g[i]
                b.shape("rect", Frame(x: q.x, y: y - r - a.h * 0.20, w: q.w, h: a.h * 0.20), nil, [b.line(Board.words(l[i].tag), zt, b.mark(i), "ctr", bold: true)], anchor: "b")
                b.shape("ellipse", Frame(x: q.x + q.w / 2 - r / 2, y: y - r / 2, w: r, h: r), b.hue(i), line: b.night ? b.deep : b.white, wide: 2.5)
                var t = b.lines(f, z, b.ink, "ctr")
                if let s = l[i].rest {
                    t.removeFirst()
                    let one = f.more.isEmpty
                    if !s.isEmpty { t.insert(b.line(Board.words(s), one ? z : z * 1.12, b.ink, "ctr", bold: one ? nil : true), at: 0) }
                }
                b.shape("rect", Frame(x: q.x, y: y + r, w: q.w, h: a.h * 0.66 - r), nil, t, anchor: "t", pad: 3)
            }
            return true
        }
    }
    private static func rows(_ add: Add) {
        add("rows", "Строки с номерами", IdeaLook.all) { b in
            let n = b.st.items.count, g = grid(b.st.area, n, 1, 9 * b.u), side = min(g[0].h, 64 * b.u)
            guard let z = b.size(b.pairs, g[0].w - side - 28 * b.u, g[0].h - 12 * b.u, most: 20) else { return false }
            b.drop(b.st.bodies)
            for (i, f) in b.st.items.enumerated() {
                let h = min(g[i].h, max(side, 96 * b.u)), q = Frame(x: g[i].x, y: g[i].y + (g[i].h - h) / 2, w: g[i].w, h: h)
                b.shape("rect", Frame(x: q.x + side, y: q.y, w: q.w - side, h: q.h), b.pale(i), b.lines(f, z, b.ink), pad: 12)
                b.shape("rect", Frame(x: q.x, y: q.y, w: side, h: q.h), b.hue(i), [b.line(Board.words(String(i + 1)), side * 0.42, b.on(i), "ctr", bold: true)])
            }
            return true
        }
    }
    private static func big(_ add: Add, _ n: Int) {
        add("big", "Крупные номера", IdeaLook.all) { b in
            let cols = n <= 4 ? n : 3, g = grid(b.st.area, n, cols, 22 * b.u), top = min(64 * b.u, g[0].h * 0.34)
            guard let z = b.size(b.pairs, g[0].w, g[0].h - top - 14 * b.u, most: 18) else { return false }
            b.drop(b.st.bodies)
            for (i, f) in b.st.items.enumerated() {
                let q = g[i]
                b.shape("rect", Frame(x: q.x, y: q.y, w: q.w, h: top), nil, [b.line(Board.words(String(format: "%02d", i + 1)), top * 0.68, b.mark(i), "l", bold: true)], anchor: "b")
                b.shape("rect", Frame(x: q.x, y: q.y + top + 3 * b.u, w: q.w, h: 2.2 * b.u), b.hue(i))
                b.shape("rect", Frame(x: q.x, y: q.y + top + 13 * b.u, w: q.w, h: q.h - top - 13 * b.u), nil, b.lines(f, z, b.ink), anchor: "t")
            }
            return true
        }
    }
    private static func numbers(_ add: Add) {
        func build(_ b: Board, card: Bool) -> Bool {
            let n = b.st.items.count, g = grid(b.st.area, n, n, 18 * b.u), v = b.st.items.map { number($0.title) }, pad = card ? 12 * b.u : 0
            let h = min(b.st.area.h, 250 * b.u), y = b.st.area.y + (b.st.area.h - h) / 2
            let bigs: [(head: String, text: String)] = v.compactMap { $0 }.map { k in (head: k.1.replacingOccurrences(of: " ", with: "\u{00A0}"), text: "") }
            guard let zb = b.size(bigs, g[0].w - 2 * pad, h * 0.40, most: 66, least: 24) else { return false }
            let notes = b.st.items.enumerated().map { x -> (head: String, text: String) in (v[x.offset].map { $0.2 } ?? x.element.title, x.element.text) }
            guard let z = b.size(notes, g[0].w - 2 * pad, h * 0.38, most: 18) else { return false }
            b.drop(b.st.bodies)
            for (i, f) in b.st.items.enumerated() {
                let q = g[i], text = card ? b.inkOn(i) : b.ink
                if card { b.card(i, Frame(x: q.x, y: y, w: q.w, h: h)) }
                var t: [XNode] = []
                if let k = v[i] {
                    if !k.0.isEmpty { t.append(b.line(Board.words(k.0), z, text, "ctr")) }
                    t.append(b.line(Board.words(k.1.replacingOccurrences(of: " ", with: "\u{00A0}")), zb, card ? b.spot(i) : b.mark(i), "ctr", bold: true))
                    if !k.2.isEmpty { t.append(b.line(Board.words(k.2), z, text, "ctr", gap: z * 0.2)) }
                    t += f.more.map { b.line($0, z * 0.9, text, "ctr", gap: z * 0.2) }
                } else { t = b.lines(f, z, text, "ctr") }
                b.shape("rect", Frame(x: q.x, y: y, w: q.w, h: h), nil, t, pad: card ? 12 : 0)
                if !card, i > 0 { b.shape("rect", Frame(x: q.x - 9.7 * b.u, y: y + h * 0.18, w: 1.4 * b.u, h: h * 0.64), b.soft) }
            }
            return true
        }
        add("sums", "Крупные цифры", IdeaLook.all) { build($0, card: false) }
        add("sumcards", "Цифры на плитках", IdeaLook.all) { build($0, card: true) }
    }
    private static func split(_ add: Add) {
        add("split", "Заголовок сбоку", IdeaLook.sides) { b in
            b.shape("rect", Frame(x: 0, y: 0, w: b.W * 0.34, h: b.H), b.acc, back: true)
            guard b.pour(b.st.title, Frame(x: b.W * 0.035, y: b.H * 0.22, w: b.W * 0.27, h: b.H * 0.56), color: b.over, most: 34, least: 18, anchor: "ctr", align: "l", bold: true) else { return false }
            let g = grid(Frame(x: b.W * 0.39, y: b.H * 0.10, w: b.W * 0.55, h: b.H * 0.80), b.st.items.count, 1, 8 * b.u), x0 = 20 * b.u
            guard let z = b.size(b.pairs, g[0].w - x0, g[0].h - 6 * b.u, most: 21) else { return false }
            b.drop(b.st.bodies)
            for (i, f) in b.st.items.enumerated() {
                let q = g[i], h = min(q.h * 0.7, 46 * b.u)
                b.shape("rect", Frame(x: q.x, y: q.y + (q.h - h) / 2, w: 4 * b.u, h: h), b.hue(i))
                b.shape("rect", Frame(x: q.x + x0, y: q.y, w: q.w - x0, h: q.h), nil, b.lines(f, z, b.ink))
            }
            return true
        }
    }

    private static func photo(_ add: Add, _ st: Stuff) {
        let x = st.pics[0], body = st.bodies.first
        /// Половина слайда: у фирменного макета — только область содержимого
        func half(_ b: Board, right: Bool, _ geo: String? = nil, share: Double = 0.46) -> Bool {
            let a = b.st.area, full = !b.st.banner, y = full ? 0 : a.y, h = full ? b.H : a.h, edge = full ? 0 : a.x, w = (full ? b.W : a.w) * share
            let f = Frame(x: right ? b.W - edge - w : edge, y: y, w: w, h: h), m = b.W * 0.05
            let tx = right ? (full ? m : a.x) : f.x + w + m * 0.8, tw = right ? f.x - tx - m * 0.8 : b.W - tx - (full ? m : a.x)
            if x.photo { b.fit(x, f, geo ?? "<a:prstGeom prst=\"rect\"><a:avLst/></a:prstGeom>"); if full, let n = b.node(x.id) { b.sink(n) } } else { b.hang(x, full ? Frame(x: f.x + m * 0.5, y: b.H * 0.10, w: w - m, h: b.H * 0.80) : f) }
            var top = full ? b.H * 0.10 : a.y
            if full, !b.st.title.isEmpty {
                let h = body == nil ? b.H * 0.8 : b.H * 0.26
                guard b.pour(b.st.title, Frame(x: tx, y: top, w: tw, h: h), most: 34, least: 18, anchor: body == nil ? "ctr" : "b", align: "l") else { return false }
                if body != nil { b.shape("rect", Frame(x: tx + 7 * b.u, y: top + h + 5 * b.u, w: 46 * b.u, h: 4 * b.u), b.acc) }
                top += h + 16 * b.u
            }
            guard let id = body else { return full }
            return b.pour(id, Frame(x: tx, y: top, w: tw, h: (full ? b.H * 0.92 : a.y + a.h) - top), most: 22, anchor: "t", align: "l")
        }
        add("right", "Фото справа", IdeaLook.quiet) { half($0, right: true) }
        add("left", "Фото слева", IdeaLook.quiet) { half($0, right: false) }
        guard x.photo else { return }
        add("slant", "Наклонный край", IdeaLook.quiet) { half($0, right: true, slant, share: 0.52) }
        if x.w >= 1000 {
            func full(_ b: Board, side: Bool) -> Bool {
                b.fit(x, Frame(x: 0, y: 0, w: b.W, h: b.H))
                if let n = b.node(x.id) { b.sink(n) }
                let shade = b.shape("rect", Frame(x: 0, y: 0, w: b.W, h: b.H), "<a:srgbClr val=\"000000\"/>", back: true)
                let g: [(at: Int, a: Int)] = side ? [(at: 0, a: 80), (at: 52, a: 58), (at: 100, a: 8)] : [(at: 0, a: 0), (at: 45, a: 30), (at: 100, a: 86)]
                let stops = g.map { "<a:gs pos=\"\($0.at * 1000)\"><a:srgbClr val=\"000000\"><a:alpha val=\"\($0.a * 1000)\"/></a:srgbClr></a:gs>" }.joined(), turn = side ? 0 : 5400000
                let sp = shade.first("spPr")
                sp?.remove("solidFill")
                sp?.insert(XNode.make("<a:gradFill rotWithShape=\"1\"><a:gsLst>\(stops)</a:gsLst><a:lin ang=\"\(turn)\" scaled=\"0\"/></a:gradFill>"), before: ["ln"])
                let m = b.W * 0.06
                if side {
                    if !b.st.title.isEmpty { guard b.pour(b.st.title, Frame(x: m, y: b.H * 0.12, w: b.W * 0.5, h: b.H * (body == nil ? 0.76 : 0.24)), color: b.white, most: 38, least: 18, anchor: body == nil ? "ctr" : "b", align: "l", bold: true) else { return false } }
                    guard let id = body else { return true }
                    return b.pour(id, Frame(x: m, y: b.H * 0.40, w: b.W * 0.46, h: b.H * 0.50), color: b.white, most: 22, anchor: "t", align: "l")
                }
                if !b.st.title.isEmpty { guard b.pour(b.st.title, Frame(x: m, y: b.H * (body == nil ? 0.64 : 0.50), w: b.W - 2 * m, h: b.H * (body == nil ? 0.28 : 0.18)), color: b.white, most: 40, least: 18, anchor: "b", align: "l", bold: true) else { return false } }
                guard let id = body else { return true }
                return b.pour(id, Frame(x: m, y: b.H * 0.69, w: b.W - 2 * m, h: b.H * 0.25), color: b.white, most: 20, anchor: "t", align: "l")
            }
            add("full", "Во весь слайд", IdeaLook.flat) { full($0, side: true) }
            add("fulllow", "Во весь слайд, текст внизу", IdeaLook.flat) { full($0, side: false) }
        }
        add("round", "Фото в круге", IdeaLook.quiet) { b in
            let a = b.st.area, r = min(a.h * 0.94, a.w * 0.40), fx = a.x + a.w - r, fy = a.y + (a.h - r) / 2
            b.shape("ellipse", Frame(x: fx - r * 0.07, y: fy + r * 0.05, w: r, h: r), b.soft, back: true)
            b.fit(x, Frame(x: fx, y: fy, w: r, h: r), "<a:prstGeom prst=\"ellipse\"><a:avLst/></a:prstGeom>")
            b.shape("ellipse", Frame(x: fx + r * 0.80, y: fy + r * 0.02, w: r * 0.16, h: r * 0.16), b.acc)
            guard let id = body else { return true }
            return b.pour(id, Frame(x: a.x, y: a.y, w: a.w - r * 1.14, h: a.h), most: 22, anchor: "ctr", align: "l")
        }
        if let id = body {
            add("plate", "Текст на плашке", IdeaLook.flat) { b in
                let a = b.st.area, full = !b.st.banner, f = full ? Frame(x: 0, y: a.y, w: b.W, h: b.H - a.y) : a
                b.fit(x, f)
                if let n = b.node(x.id) { b.sink(n) }
                let w = a.w * 0.46, q = Frame(x: a.x + (full ? 0 : 14 * b.u), y: f.y + f.h * 0.09, w: w, h: f.h * 0.82)
                b.shape("rect", q, b.acc, back: true, shadow: true)
                return b.pour(id, Frame(x: q.x + 10 * b.u, y: q.y + 8 * b.u, w: q.w - 20 * b.u, h: q.h - 16 * b.u), color: b.over, most: 21, anchor: "ctr", align: "l")
            }
        }
    }

    private static func album(_ add: Add, _ st: Stuff) {
        let n = st.pics.count, body = st.bodies.first
        /// Где стоят рисунки и куда отходит текст
        func room(_ b: Board) -> Frame? {
            let a = b.st.area
            guard let id = body else { return a }
            let w = a.w * 0.34
            guard b.pour(id, Frame(x: a.x, y: a.y, w: w, h: a.h), most: 20, anchor: "ctr", align: "l") else { return nil }
            return Frame(x: a.x + w + 18 * b.u, y: a.y, w: a.w - w - 18 * b.u, h: a.h)
        }
        add("grid", "Ровная сетка", IdeaLook.quiet) { b in
            guard let a = room(b) else { return false }
            let cols = n <= 3 ? (a.w > a.h * 1.5 ? n : 1) : (n == 4 ? 2 : 3)
            for (i, f) in grid(a, n, max(1, cols), 10 * b.u).enumerated() { b.show(st.pics[i], f) }
            return true
        }
        shots(add, st, room)
        if n >= 3 {
            func hero(_ b: Board, right: Bool) -> Bool {
                guard let a = room(b) else { return false }
                let g = 10 * b.u, w = (a.w - g) * 0.60, rest = n - 1, side = Frame(x: right ? a.x : a.x + w + g, y: a.y, w: a.w - w - g, h: a.h)
                let order = st.pics.sorted { $0.w * $0.h > $1.w * $1.h }        // самый крупный снимок — главный
                b.show(order[0], Frame(x: right ? a.x + a.w - w : a.x, y: a.y, w: w, h: a.h))
                for (i, f) in grid(side, rest, rest <= 3 ? 1 : 2, g).enumerated() { b.show(order[i + 1], f) }
                return true
            }
            add("hero", "Один крупный слева", IdeaLook.flat) { hero($0, right: false) }
            add("heroright", "Один крупный справа", IdeaLook.flat) { hero($0, right: true) }
        }
        add("strip", "Полоса", IdeaLook.flat) { b in
            guard let a = room(b) else { return false }
            // Одна высота, ширина — по пропорциям: ничего не обрезается
            let g = 10 * b.u, total = st.pics.reduce(0) { $0 + $1.w / $1.h }, h = min(a.h, (a.w - g * Double(n - 1)) / total), w = total * h + g * Double(n - 1)
            guard h > a.h * 0.3 else { return false }
            var px = a.x + (a.w - w) / 2
            for q in st.pics { let k = q.w / q.h * h; b.fit(q, Frame(x: px, y: a.y + (a.h - h) / 2, w: k, h: h)); px += k + g }
            return true
        }
        if n <= 4, st.pics.allSatisfy({ $0.photo }) {
            add("circles", "В кругах", IdeaLook.flat) { b in
                guard let a = room(b) else { return false }
                for (i, f) in grid(a, n, n, 16 * b.u).enumerated() {
                    let r = min(f.w, f.h), q = Frame(x: f.x + (f.w - r) / 2, y: f.y + (f.h - r) / 2, w: r, h: r)
                    b.shape("ellipse", Frame(x: q.x - 5 * b.u, y: q.y - 5 * b.u, w: r + 10 * b.u, h: r + 10 * b.u), nil, line: b.acc, wide: 2.5, back: true)
                    b.fit(st.pics[i], q, "<a:prstGeom prst=\"ellipse\"><a:avLst/></a:prstGeom>")
                }
                return true
            }
        }
    }

    private static func cover(_ add: Add, _ st: Stuff) {
        let main = st.title.isEmpty ? st.bodies[0] : st.title, extra = st.title.isEmpty ? nil : st.bodies.first
        /// Заголовок и подпись под ним
        func text(_ b: Board, _ x: Double, _ w: Double, _ color: String?, _ align: String, mid: Double = 0.5) -> Bool {
            let h = b.H * 0.34, y = b.H * mid - h * (extra == nil ? 0.5 : 0.8)
            guard b.pour(main, Frame(x: x, y: y, w: w, h: h), color: color, most: 50, least: 20, anchor: extra == nil ? "ctr" : "b", align: align, bold: true) else { return false }
            guard let e = extra else { return true }
            return b.pour(e, Frame(x: x, y: y + h + 14 * b.u, w: w, h: b.H * 0.24), color: color, most: 22, anchor: "t", align: align)
        }
        add("deep", "На цветном фоне", IdeaLook.flat) { b in
            b.shape("rect", Frame(x: 0, y: 0, w: b.W, h: b.H), b.deep, back: true)
            b.shape("ellipse", Frame(x: b.W * 0.70, y: -b.H * 0.35, w: b.H * 0.95, h: b.H * 0.95), b.main("<a:alpha val=\"55000\"/>"), back: true)
            b.shape("ellipse", Frame(x: b.W * 0.84, y: b.H * 0.46, w: b.H * 0.42, h: b.H * 0.42), "<a:srgbClr val=\"FFFFFF\"><a:alpha val=\"12000\"/></a:srgbClr>", back: true)
            return text(b, b.W * 0.08, b.W * 0.70, b.white, "l")
        }
        add("center", "По центру", IdeaLook.flat) { b in
            b.shape("rect", Frame(x: 0, y: 0, w: b.W, h: b.H), b.acc, back: true)
            b.shape("rect", Frame(x: b.W * 0.05, y: b.H * 0.09, w: b.W * 0.90, h: b.H * 0.82), nil, line: b.over, wide: 1.6, back: true)
            return text(b, b.W * 0.12, b.W * 0.76, b.over, "ctr")
        }
        covers(add, st) { text($0, $1, $2, $3, $4, mid: $5) }
        guard !st.banner, st.plain else { return }        // фирменный фон не разрисовываем
        add("side", "Цветная полоса", IdeaLook.flat) { b in
            b.shape("rect", Frame(x: 0, y: 0, w: b.W * 0.055, h: b.H), b.acc, back: true)
            b.shape("rect", Frame(x: b.W * 0.055, y: 0, w: b.W * 0.012, h: b.H), b.soft, back: true)
            return text(b, b.W * 0.12, b.W * 0.78, nil, "l")
        }
        add("rings", "Кольца", IdeaLook.flat) { b in
            for (k, x, y) in [(0.95, 0.66, 0.42), (0.62, 0.80, -0.18), (0.30, 0.62, 0.20)] { b.shape("donut", Frame(x: b.W * x, y: b.H * y, w: b.H * k, h: b.H * k), k == 0.62 ? b.acc : b.soft, adj: "<a:gd name=\"adj\" fmla=\"val 13000\"/>", back: true) }
            return text(b, b.W * 0.07, b.W * 0.56, nil, "l")
        }
        add("corner", "Диагональ", IdeaLook.flat) { b in
            b.shape("rtTriangle", Frame(x: 0, y: b.H * 0.30, w: b.W * 0.62, h: b.H * 0.70), b.soft, back: true)
            b.shape("rtTriangle", Frame(x: 0, y: b.H * 0.55, w: b.W * 0.40, h: b.H * 0.45), b.acc, back: true)
            return text(b, b.W * 0.30, b.W * 0.63, nil, "r", mid: 0.42)
        }
    }
    private static func quote(_ add: Add) {
        add("quote", "Главная мысль", IdeaLook.flat) { b in
            let a = b.st.area
            guard !b.crossed, let z = b.size(b.pairs, a.w * 0.80, a.h * 0.72, most: 34, least: 16) else { return false }
            b.drop(b.st.bodies)
            b.shape("rect", Frame(x: a.x + a.w * 0.06, y: a.y + a.h * 0.14, w: 6 * b.u, h: a.h * 0.72), b.acc)
            b.shape("rect", Frame(x: a.x + a.w * 0.11, y: a.y + a.h * 0.14, w: a.w * 0.82, h: a.h * 0.72), nil, b.lines(b.st.items[0], z, b.ink))
            return true
        }
    }

    /// Украшения, которые ничего не двигают
    private static func decor(_ add: Add, _ st: Stuff) {
        guard !st.banner, st.plain else { return }
        add("edge", "Полоса у края", IdeaLook.flat) { b in
            b.shape("rect", Frame(x: 0, y: 0, w: b.W * 0.014, h: b.H), b.acc, back: true)
            return true
        }
        if !st.complex, let f = st.titleFrame, f.y < 200 {
            add("under", "Черта под заголовком", IdeaLook.flat) { b in
                b.shape("rect", Frame(x: f.x + 7 * b.u, y: f.y + f.h + 1 * b.u, w: 64 * b.u, h: 4 * b.u), b.acc, back: true)
                return true
            }
            add("head", "Шапка", IdeaLook.flat) { b in
                b.shape("rect", Frame(x: 0, y: 0, w: b.W, h: f.y + f.h + 6 * b.u), b.acc, back: true)
                return b.pour(b.st.title, f, color: b.over, most: 36, least: 14)
            }
        }
        add("bubbles", "Круги в углу", IdeaLook.flat) { b in
            b.shape("ellipse", Frame(x: b.W - b.H * 0.26, y: -b.H * 0.18, w: b.H * 0.42, h: b.H * 0.42), b.soft, back: true)
            b.shape("ellipse", Frame(x: b.W - b.H * 0.12, y: b.H * 0.10, w: b.H * 0.18, h: b.H * 0.18), b.main("<a:alpha val=\"70000\"/>"), back: true)
            return true
        }
    }
}
