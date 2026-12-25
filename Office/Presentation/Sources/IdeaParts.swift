// Сложный слайд, разложенный на блоки (IdeaSort.swift): чтение из файла и сборка в новой раскладке.
// Блок — это карточка: шапка или логотип, пункты со своими значками, картинка. Значки и логотипы остаются родными.
import AppKit

extension Stuff {
    struct Part {
        var at: Frame                       // место на листе 1600 × 900
        var head: Item?, logo: Int?         // logo, icon и pics — номера в icons
        var items: [Item], icon: [Int?], dots: Bool, pics: [Int]
        var letters: Int { items.reduce(head.map { $0.title.count + $0.text.count } ?? 0) { $0 + $1.title.count + $1.text.count } }
        /// Сколько места просит блок
        var weight: Double { Double(letters) * 1.0 + Double(items.count) * 26 + (pics.isEmpty ? 0 : 120) + (logo == nil ? 0 : 30) }
    }

    private static func big(_ n: XNode) -> Double {
        var m = 0.0
        func go(_ x: XNode) { for k in x.elements { if ["rPr", "defRPr"].contains(k.local), let z = k.int("sz") { m = max(m, Double(z) / 100) }; go(k) } }
        go(n)
        return m > 0 ? m : 18
    }
    /// Собрать блоки. false — слайд устроен иначе (схема, таблица, группа), и трогать его нельзя
    mutating func sortOut(_ d: Deck, _ part: String, _ r: Renderer, _ kids: [XNode], _ W: Double, _ H: Double, _ sure: String) -> Bool {
        var l: [Sorter.Obj] = [], nodes: [Int: XNode] = [:], known = -1, ids: [Int: String] = [:]
        for (i, n) in kids.enumerated() {
            guard !["nvGrpSpPr", "grpSpPr", "extLst"].contains(n.local) else { continue }
            let id = Editor.animID(n), p = Ctx.ph(n), ph = p?["type"] ?? (p != nil ? "obj" : "")
            if ["dt", "ftr", "sldNum"].contains(ph) { continue }
            guard n.local == "sp" || n.local == "pic", let f = r.topFrame(i) else { return false }
            let words = n.local == "sp" ? Compare.text(n) : ""
            if n.local == "sp", words.isEmpty, !ph.isEmpty { continue }
            if n.local == "pic", ObjectKind.of(n) != .picture { return false }
            if !words.isEmpty, abs(f.rot) > 0.5 { return false }
            let sp = n.first("spPr")
            let filled = sp?.elements.contains { ["solidFill", "gradFill", "blipFill", "pattFill"].contains($0.local) } ?? false
            let lined = sp?.at("ln/solidFill") != nil || (n.first("style") != nil && sp?.first("noFill") == nil)
            l.append(Sorter.Obj(n: i, kind: n.local == "pic" ? "pic" : (words.isEmpty ? "shape" : "text"), x: f.x, y: f.y, w: f.w, h: f.h, text: words, mark: words.isEmpty ? 0 : Stuff.big(n), fill: n.local == "sp" && (filled || lined)))
            nodes[i] = n; ids[i] = id
            if id == sure { known = i }
        }
        guard let s = Sorter.sort(l, W, H, known) else { return false }
        func name(_ i: Int) -> String { ids[i] ?? "" }
        func picture(_ i: Int) -> Pic? {
            guard let n = nodes[i], let b = n.at("blipFill/blip"), let t = d.rel(part, id: b.rAttr("embed")), let img = d.blob(t.target)?.image, let o = l.first(where: { $0.n == i }) else { return nil }
            var p = Stuff.study(Pic(id: name(i), w: Double(img.width), h: Double(img.height), photo: Stuff.isPhoto(img)), img)
            p.at = CGPoint(x: (o.x / W * 1600).rounded(), y: (o.y / H * 900).rounded())
            return p
        }
        var small: [Pic] = [], made: [Part] = [], large: [Pic] = [], stay = Set(s.keep + s.over + s.sub + [s.title])
        func icon(_ i: Int) -> Int? {
            guard i >= 0, let p = picture(i) else { return nil }
            small.append(p); stay.insert(i)
            return small.count - 1
        }
        func thing(_ t: [Int]) -> Item? {
            let ps = t.flatMap { nodes[$0]?.first("txBody")?.all("p") ?? [] }.filter { !Stuff.flat($0).isEmpty }
            guard let h = ps.first else { return nil }
            return Stuff.item(h, Array(ps.dropFirst()))
        }
        for i in s.pics { guard let p = picture(i) else { return false }; large.append(p); stay.insert(i) }
        for q in s.parts {
            var items: [Item] = [], icons: [Int?] = []
            for u in q.units { guard let x = thing(u.texts) else { return false }; items.append(x); icons.append(icon(u.icon)) }
            var p = Part(at: Frame(x: q.x / W * 1600, y: q.y / H * 900, w: q.w / W * 1600, h: q.h / H * 900), head: thing(q.head), logo: icon(q.logo), items: items, icon: icons, dots: q.units.contains { $0.dot }, pics: [])
            // Список, набранный в одной надписи: каждая строка — пункт, значок надписи — знак всего блока
            if q.units.count == 1, q.units[0].texts.count == 1, items.count == 1, items[0].more.count >= 3 {
                let rows = (nodes[q.units[0].texts[0]]?.first("txBody")?.all("p") ?? []).filter { !Stuff.flat($0).isEmpty }
                p.items = rows.map { Stuff.item($0, []) }
                p.icon = rows.map { (_: XNode) -> Int? in nil }
                p.dots = true
                if p.logo == nil { p.logo = icons[0] }
            }
            for i in q.pics { guard let k = icon(i) else { return false }; p.pics.append(k) }
            made.append(p)
        }
        parts = made; icons = small; pics = large; others = 0; bodies = []; items = []; own = []
        if s.title >= 0, let o = l.first(where: { $0.n == s.title }) { title = name(s.title); titleText = o.text; titleFrame = Frame(x: o.x, y: o.y, w: o.w, h: o.h) }
        over = s.over.map(name); under = s.sub.map(name); low = s.bottom
        labels = (s.over + s.sub + s.keep).map(name)
        gone = l.filter { !stay.contains($0.n) }.map { name($0.n) }
        complex = true
        if s.cover { bodies = under; items = thing(s.sub).map { [$0] } ?? []; under = []; return true }
        // Все блоки простые — это обычный список, ему подходят и остальные раскладки
        let flat = parts.count == 1 ? parts[0].head == nil && parts[0].logo == nil : parts.allSatisfy { $0.items.count == 1 && $0.head == nil && $0.logo == nil }
        if flat, pics.isEmpty, parts.allSatisfy({ $0.pics.isEmpty }) { items = parts.flatMap { $0.items }; own = parts.flatMap { $0.icon } }
        return true
    }
}

extension Board {
    /// Убрать то, из чего слайд собирается заново
    func clear() { if !st.gone.isEmpty { drop(st.gone) } }
    /// Значки, которым в новой раскладке места не нашлось
    func sweep() {
        let l = st.icons.map { $0.id }.filter { !used.contains($0) }
        if !l.isEmpty { drop(l) }
    }

    /// Цвета блока: текст, главный цвет, текст на нём
    struct Tones { var text: String, hue: (Int) -> String, on: (Int) -> String, dark: Bool }

    /// Родной значок. Белый рисунок садится на цветной кружок, цветной логотип — на белый, если вокруг темно
    func emblem(_ k: Int, _ f: Frame, _ prst: String, _ hue: String, _ dark: Bool) {
        guard k < st.icons.count, let n = node(st.icons[k].id) else { return }
        let x = st.icons[k]
        used.insert(x.id)
        func set(_ gap: Double) {
            let w0 = f.w * (1 - 2 * gap), h0 = f.h * (1 - 2 * gap), q = min(w0 / x.w, h0 / x.h)
            whole(x, Frame(x: f.x + (f.w - x.w * q) / 2, y: f.y + (f.h - x.h * q) / 2, w: x.w * q, h: x.h * q))
        }
        if x.pale { shape(prst, f, hue, adj: prst == "roundRect" ? "<a:gd name=\"adj\" fmla=\"val 22000\"/>" : ""); set(0.23) } else if dark { shape("roundRect", f, white, adj: "<a:gd name=\"adj\" fmla=\"val 16000\"/>"); set(0.12) } else { set(0) }
        raise(n)
    }

    struct Fit { var cols = 1, top = false, z = 0.0, head = 0.0, headZ = 0.0, pad = 0.0, picW = 0.0, picH = 0.0, gain = -1e9 }
    /// Как блок ложится в место: сколько колонок, где значок, какой кегль. nil — не помещается
    func fitting(_ p: Stuff.Part, _ f: Frame) -> Fit? {
        var r = Fit()
        r.pad = min(18 * u, min(f.w, f.h) * 0.10)
        var w = f.w - 2 * r.pad, h = f.h - 2 * r.pad
        if !p.pics.isEmpty {
            if f.w > f.h * 1.35 { r.picW = min(w * 0.36, h * 1.2); w -= r.picW + r.pad } else { r.picH = h * 0.38; h -= r.picH + r.pad * 0.6 }
        }
        if p.logo != nil { r.head += min(34 * u, h * 0.22) + 8 * u }
        if let t = p.head {
            let l = [(head: t.title, text: t.text)]
            guard let z = size(l, w, h * 0.34, most: 20, least: 11) else { return nil }
            r.headZ = z
            r.head += high(t.title, t.text.isEmpty ? z : z * 1.12, true, w) + (t.text.isEmpty ? 0 : high(t.text, z * 0.92, false, w) + z * 0.4) + 8 * u
        }
        h -= r.head
        guard w > 40 * u, h > 16 * u else { return nil }
        let n = p.items.count, pairs = p.items.map { (head: $0.title, text: $0.text) }, has = p.icon.contains { $0 != nil }
        for c in 1...min(n, 8) {
            let rows = (n + c - 1) / c, cw = (w - 14 * u * Double(c - 1)) / Double(c), ch = (h - 6 * u * Double(rows - 1)) / Double(rows)
            for top in (has ? [false, true] : [false]) {
                let e = Board.sign(cw, ch, top, u), tw = top ? cw : cw - (has ? e + 10 * u : (p.dots ? 15 * u : 0)), th = top ? ch - e - 6 * u : ch
                guard tw > 34 * u, th > 12 * u, let z = size(pairs, tw, th, most: n == 1 ? 24 : 18, least: 10) else { continue }
                // При равном кегле лучше меньше колонок; значок сверху хорош в узких ячейках
                let fine: Double = top == (cw < ch * 1.3) ? 0 : 1.5
                let gain: Double = z - (Double(c - 1) * 0.25 + fine) * u
                if gain > r.gain { r.cols = c; r.top = top; r.z = z; r.gain = gain }
            }
        }
        return r.z > 0 ? r : nil
    }
    private static func sign(_ w: Double, _ h: Double, _ top: Bool, _ u: Double) -> Double { top ? min(44 * u, min(h * 0.42, w * 0.7)) : min(38 * u, min(h * 0.86, w * 0.30)) }

    func section(_ p: Stuff.Part, _ f: Frame, _ r: Fit, _ z: Double, _ t: Tones, _ first: Int) {
        let x = f.x + r.pad
        var y = f.y + r.pad, w = f.w - 2 * r.pad, h = f.h - 2 * r.pad
        if !p.pics.isEmpty {
            let a = r.picW > 0 ? Frame(x: f.x + f.w - r.pad - r.picW, y: y, w: r.picW, h: h) : Frame(x: x, y: f.y + f.h - r.pad - r.picH, w: w, h: r.picH)
            let each = a.w / Double(p.pics.count)
            for (i, k) in p.pics.enumerated() { emblem(k, Frame(x: a.x + each * Double(i) + 2 * u, y: a.y, w: each - 4 * u, h: a.h), "ellipse", t.hue(first), t.dark && !(st.icons[k].clear && !st.icons[k].inky)) }
            if r.picW > 0 { w -= r.picW + r.pad } else { h -= r.picH + r.pad * 0.6 }
        }
        let bottom = y + h
        if let k = p.logo {
            let e = min(34 * u, h * 0.22), wide = min(w, e * max(1, st.icons[k].w / st.icons[k].h) * (t.dark && !st.icons[k].pale ? 1.2 : 1))
            emblem(k, Frame(x: x, y: y, w: wide, h: e), "roundRect", t.hue(first), t.dark)
            y += e + 8 * u
        }
        if let q = p.head {
            let e = r.head - (p.logo == nil ? 0 : min(34 * u, h * 0.22) + 8 * u)
            shape("rect", Frame(x: x, y: y, w: w, h: e), nil, q.more.isEmpty ? [line(q.head, r.headZ, t.text, "l", bold: true)] : lines(q, r.headZ, t.text), anchor: "t")
            y += e
        }
        let n = p.items.count, rows = (n + r.cols - 1) / r.cols, has = p.icon.contains { $0 != nil }, gx = 14 * u, gy = 6 * u
        let cw = (w - gx * Double(r.cols - 1)) / Double(r.cols), ch = (bottom - y - gy * Double(rows - 1)) / Double(rows), e = Board.sign(cw, ch, r.top, u)
        for (i, q) in p.items.enumerated() {
            let cx = x + Double(i % r.cols) * (cw + gx), cy = y + Double(i / r.cols) * (ch + gy)
            if r.top {
                let mid = r.cols > 1 || cw < ch * 1.2
                if let k = p.icon[i] { emblem(k, Frame(x: mid ? cx + (cw - e) / 2 : cx, y: cy, w: e, h: e), look.marker, t.hue(first + i), t.dark) }
                shape("rect", Frame(x: cx, y: cy + e + 6 * u, w: cw, h: ch - e - 6 * u), nil, lines(q, z, t.text, mid ? "ctr" : "l"), anchor: "t")
                continue
            }
            var dx = 0.0
            if has { dx = e + 10 * u; if let k = p.icon[i] { emblem(k, Frame(x: cx, y: cy + (ch - e) / 2, w: e, h: e), look.marker, t.hue(first + i), t.dark) } } else if p.dots {
                dx = 15 * u
                shape("ellipse", Frame(x: cx, y: cy + ch / 2 - 3 * u, w: 6 * u, h: 6 * u), t.hue(first + i))
            }
            shape("rect", Frame(x: cx + dx, y: cy, w: cw - dx, h: ch), nil, lines(q, z, t.text), anchor: n == 1 && ch > z * 9 ? "t" : "ctr")
        }
    }
}

extension Idea {
    /// Как блоки и рисунки делят место
    static func share(_ kind: String, _ a: Frame, _ w: [Double], _ g: Double) -> [Frame]? {
        let n = w.count, all = w.reduce(0, +)
        guard n > 0, all > 0 else { return nil }
        func line(_ a: Frame, _ l: [Int], _ across: Bool) -> [Int: Frame] {
            // Доли по весу, но без крайностей
            let s = l.reduce(0) { $0 + w[$1] }, k = l.map { max(0.55, min(1.9, w[$0] / s * Double(l.count))) }, sum = k.reduce(0, +)
            var r: [Int: Frame] = [:], p = across ? a.x : a.y
            let room = (across ? a.w : a.h) - g * Double(l.count - 1)
            for (j, i) in l.enumerated() { let d = room * k[j] / sum; r[i] = across ? Frame(x: p, y: a.y, w: d, h: a.h) : Frame(x: a.x, y: p, w: a.w, h: d); p += d + g }
            return r
        }
        func block(_ a: Frame, _ l: [Int]) -> [Int: Frame] {
            if l.count <= 1 { return line(a, l, true) }
            let cols = max(1, min(l.count, Int((Double(l.count) * a.w / a.h / 1.5).squareRoot().rounded()))), rows = (l.count + cols - 1) / cols
            var r: [Int: Frame] = [:]
            let h = (a.h - g * Double(rows - 1)) / Double(rows)
            for q in 0..<rows { r.merge(line(Frame(x: a.x, y: a.y + Double(q) * (h + g), w: a.w, h: h), Array(l[(q * cols)..<min(l.count, (q + 1) * cols)]), true)) { x, _ in x } }
            return r
        }
        let l = Array(0..<n), top = l.max { w[$0] < w[$1] } ?? 0, rest = l.filter { $0 != top }, part = min(0.60, max(0.36, w[top] / all))
        var r: [Int: Frame] = [:]
        switch kind {
        case "cols": guard n >= 2, n <= 5 else { return nil }; r = line(a, l, true)
        case "rows": guard n >= 2, n <= 5 else { return nil }; r = line(a, l, false)
        case "left", "right":
            guard n >= 2 else { return nil }
            let d = (a.w - g) * part
            r = block(Frame(x: kind == "left" ? a.x + d + g : a.x, y: a.y, w: a.w - g - d, h: a.h), rest)
            r[top] = Frame(x: kind == "left" ? a.x : a.x + a.w - d, y: a.y, w: d, h: a.h)
        case "top", "bottom":
            guard n >= 3 else { return nil }
            let d = (a.h - g) * min(0.55, part)
            r = block(Frame(x: a.x, y: kind == "top" ? a.y + d + g : a.y, w: a.w, h: a.h - g - d), rest)
            r[top] = Frame(x: a.x, y: kind == "top" ? a.y : a.y + a.h - d, w: a.w, h: d)
        default: r = block(a, l)
        }
        return l.compactMap { r[$0] }
    }

    /// Раскладки слайда из блоков
    static func kits(_ add: Add, _ st: Stuff) {
        guard !st.parts.isEmpty else { return }
        func build(_ b: Board, _ kind: String) -> Bool {
            let n = b.st.parts.count, a = b.st.area, g = 12 * b.u
            var frames: [Frame] = []
            if kind == "same" {
                // Блоки там же, где у автора, только общий прямоугольник растянут на свободное место
                let all = b.st.parts.map { $0.at } + b.st.pics.map { Frame(x: Double($0.at.x), y: Double($0.at.y), w: $0.size.width, h: $0.size.height) }
                let x0 = all.map { $0.x }.min() ?? 0, y0 = all.map { $0.y }.min() ?? 0, x1 = all.map { $0.x + $0.w }.max() ?? 1, y1 = all.map { $0.y + $0.h }.max() ?? 1
                let kx = a.w / max(1, x1 - x0), ky = a.h / max(1, y1 - y0)
                frames = all.map { Frame(x: a.x + ($0.x - x0) * kx, y: a.y + ($0.y - y0) * ky, w: $0.w * kx, h: $0.h * ky) }
            } else {
                let w = b.st.parts.map { $0.weight }, usual = w.reduce(0, +) / Double(n)
                guard let f = share(kind, a, w + b.st.pics.map { _ in usual * 0.9 }, g) else { return false }
                frames = f
            }
            let fits = b.st.parts.indices.compactMap { b.fitting(b.st.parts[$0], frames[$0]) }
            guard fits.count == n, let least = fits.map({ $0.z }).min() else { return false }
            let main = b.st.parts.indices.max { b.st.parts[$0].weight < b.st.parts[$1].weight } ?? 0, strong = ["left", "right", "top", "bottom"].contains(kind) && n > 1
            for (i, x) in b.st.pics.enumerated() {
                let f = frames[n + i]
                if x.clear {
                    if b.night, x.inky {
                        // Тёмные линии на тёмном не видны: нужен белый лист
                        b.shape("roundRect", f, b.white, adj: "<a:gd name=\"adj\" fmla=\"val 4000\"/>", back: true)
                        b.fit(x, Frame(x: f.x + f.w * 0.04, y: f.y + f.h * 0.04, w: f.w * 0.92, h: f.h * 0.92))
                    } else {
                        let d = min(f.w, f.h) * 0.92
                        if x.dense { b.shape("ellipse", Frame(x: f.x + (f.w - d) / 2, y: f.y + (f.h - d) / 2, w: d, h: d), b.pale(i + 1), back: true) }
                        b.fit(x, f)
                    }
                    if let q = b.node(x.id) { b.raise(q) }
                } else { b.show(x, f) }
            }
            var first = 0
            for (i, p) in b.st.parts.enumerated() {
                let solid = b.look.card == .solid || (strong && i == main)
                if strong && i == main { b.shape(b.look.radius > 0 ? "roundRect" : "rect", frames[i], b.hue(i), adj: b.look.radius > 0 ? "<a:gd name=\"adj\" fmla=\"val \(Int(b.look.radius * b.u / min(frames[i].w, frames[i].h) * 100000))\"/>" : "") } else { b.card(i, frames[i]) }
                // На закрашенном блоке знаки бледные, на светлом — цветные
                let t = Board.Tones(text: solid ? b.on(i) : b.ink, hue: { solid ? Board.pure(24) : b.hue($0) }, on: { solid ? b.on(i) : b.on($0) }, dark: solid || b.night)
                b.section(p, frames[i], fits[i], min(fits[i].z, least * (i == main && n > 1 ? 1.30 : 1.08)), t, first)
                first += p.items.count
            }
            return true
        }
        for (k, t) in [("same", "Новый стиль"), ("left", "Главный блок слева"), ("top", "Главный блок сверху"), ("cols", "По столбцам"), ("right", "Главный блок справа"), ("rows", "По рядам"), ("grid", "Ровные блоки"), ("bottom", "Главный блок снизу")] { add("kit." + k, t, IdeaLook.all) { build($0, k) } }
    }
}
