// Свободная раскладка: каждый рисунок, надпись и фигура стоит на своём месте, со своим размером, формой и наклоном.
// Такие раскладки присылает ИИ, а часть готовых лежит здесь. Программа проверяет их (ничего не закрыто, текст помещается и читается) и собирает.
// Координаты — на листе 1600 × 900.
import AppKit

struct Poster {
    struct Shape { var form = "rect", x = 0.0, y = 0.0, w = 0.0, h = 0.0, rot = 0.0, color = "000000", alpha = 100, line = 0.0, front = false, mirror = false }
    struct Shot { var n = 0, x = 0.0, y = 0.0, w = 0.0, h = 0.0, rot = 0.0, form = "rect", frame = "none", color = "", stand = false }
    /// n: номер пункта; -1 — заголовок, -2 — весь текст слайда как есть
    struct Words { var n = 0, x = 0.0, y = 0.0, w = 0.0, h = 0.0, color = "", align = "l", box = "", form = "rect", accent = "" }
    var name = "", colors: [String] = [], angle = 90, id = ""
    var shapes: [Shape] = [], shots: [Shot] = [], words: [Words] = []

    // MARK: Проверка

    private static func cross(_ ax: Double, _ ay: Double, _ aw: Double, _ ah: Double, _ bx: Double, _ by: Double, _ bw: Double, _ bh: Double) -> Double {
        max(0, min(ax + aw, bx + bw) - max(ax, bx)) * max(0, min(ay + ah, by + bh) - max(ay, by))
    }
    static func light(_ c: RGBA) -> Double {
        func f(_ v: Double) -> Double { v <= 0.03928 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4) }
        return 0.2126 * f(c.r) + 0.7152 * f(c.g) + 0.0722 * f(c.b)
    }
    static func contrast(_ a: RGBA, _ b: RGBA) -> Double { let x = light(a), y = light(b); return (max(x, y) + 0.05) / (min(x, y) + 0.05) }

    /// Какой цвет под точкой листа
    private func under(_ x: Double, _ y: Double, _ dark: Bool) -> RGBA {
        for s in shapes.reversed() where !s.front && s.alpha >= 60 && s.line == 0 && x > s.x && x < s.x + s.w && y > s.y && y < s.y + s.h { if let c = RGBA(hex: s.color) { return c } }
        guard let a = RGBA(hex: colors.first), let z = RGBA(hex: colors.last) else { return dark ? RGBA(r: 0.12, g: 0.14, b: 0.2) : .white }
        let r = Double(angle) * Double.pi / 180, t = min(1, max(0, 0.5 + (x / 1600 - 0.5) * cos(r) + (y / 900 - 0.5) * sin(r)))
        return RGBA(r: a.r + (z.r - a.r) * t, g: a.g + (z.g - a.g) * t, b: a.b + (z.b - a.b) * t)
    }
    /// Поправленная раскладка; nil — не годится
    func checked(_ st: Stuff) -> Poster? {
        var p = self
        guard st.others == 0 else { return nil }
        // Всё содержимое слайда должно быть на месте, и каждое по разу
        guard Set(shots.map { $0.n }) == Set(st.pics.indices), shots.count == st.pics.count else { return nil }
        guard words.filter({ $0.n == -1 }).count == (st.title.isEmpty ? 0 : 1) else { return nil }
        let own = words.filter { $0.n >= 0 }.map { $0.n }, whole = words.contains { $0.n == -2 }
        if !st.parts.isEmpty { if whole || own.sorted() != Array(st.parts.indices) { return nil } } else if st.items.isEmpty { if whole || !own.isEmpty { return nil } } else if whole { if !own.isEmpty || st.bodies.count != 1 { return nil } } else if own.sorted() != Array(st.items.indices) { return nil }

        for (i, s) in p.shots.enumerated() {
            var q = s
            q.w = min(1600, max(0, s.w)); q.h = min(900, max(0, s.h))
            guard q.w * q.h > 28000, q.w > 110, q.h > 90 else { return nil }
            // За край можно уйти только фотографии, и немного
            let over = st.pics[s.n].photo ? 0.12 : 0.0
            q.x = min(1600 - q.w * (1 - over), max(-q.w * over, s.x)); q.y = min(900 - q.h * (1 - over), max(-q.h * over, s.y))
            q.rot = abs(s.rot) > 25 ? 0 : s.rot
            // Срезанный край рисунка прячется за край слайда, если до него рукой подать
            if q.rot == 0 {
                if st.pics[s.n].side > 0, q.x + q.w > 1440 { q.x = 1600 - q.w }
                if st.pics[s.n].side < 0, q.x < 160 { q.x = 0 }
                if st.pics[s.n].foot, q.y + q.h > 868 { q.y = 900 - q.h }
            }
            p.shots[i] = q
        }
        for (i, a) in p.shots.enumerated() {
            var hidden = 0.0
            for b in p.shots.dropFirst(i + 1) { hidden += Poster.cross(a.x, a.y, a.w, a.h, b.x, b.y, b.w, b.h) }
            if hidden > a.w * a.h * (st.pics[a.n].clear ? 0.50 : 0.30) { return nil }
            // Чёрный контур пропадёт на тёмном
            if st.pics[a.n].inky, a.color.isEmpty || a.form == "free", Poster.light(p.under(a.x + a.w / 2, a.y + a.h / 2, st.dark)) < 0.13 { return nil }
        }
        // Мелкие украшения не должны попадать под надписи
        p.shapes = p.shapes.filter { a in a.w * a.h > 160000 || a.form == "rect" || !p.words.contains { Poster.cross(a.x, a.y, a.w, a.h, $0.x, $0.y, $0.w, $0.h) > 0 } }
        for (i, s) in p.words.enumerated() {
            var q = s
            q.w = min(1540, max(0, s.w)); q.h = min(860, max(0, s.h))
            guard q.w > 150, q.h > 40 else { return nil }
            q.x = min(1575 - q.w, max(25, s.x)); q.y = min(880 - q.h, max(20, s.y))
            for (j, o) in p.words.enumerated() where j < i { if Poster.cross(q.x, q.y, q.w, q.h, o.x, o.y, o.w, o.h) > q.w * q.h * 0.05 { return nil } }
            var paper = p.under(q.x + q.w / 2, q.y + q.h / 2, st.dark)
            if let c = RGBA(hex: q.box) { paper = c } else {
                q.box = ""
                // Надпись поверх рисунка получает подложку
                let met = p.shots.reduce(0.0) { $0 + Poster.cross(q.x, q.y, q.w, q.h, $1.x, $1.y, $1.w, $1.h) }
                if met > q.w * q.h * 0.45 { return nil }
                if met > q.w * q.h * 0.04 { q.box = String(format: "%02X%02X%02X", Int(paper.r * 255), Int(paper.g * 255), Int(paper.b * 255)) }
            }
            if let c = RGBA(hex: q.color), Poster.contrast(c, paper) >= (q.n == -1 ? 3 : 4.2) {} else { q.color = Poster.light(paper) > 0.30 ? "1B1B1F" : "FFFFFF" }
            p.words[i] = q
        }
        return p
    }
    /// Похожа ли на другую: те же места и тот же фон
    func twin(_ o: Poster) -> Bool {
        guard shots.count == o.shots.count, words.count == o.words.count else { return false }
        var d = 0.0, n = 1.0
        for a in shots { if let b = o.shots.first(where: { $0.n == a.n }) { d += abs(a.x - b.x) + abs(a.y - b.y) + abs(a.w - b.w) + abs(a.h - b.h) + (a.form == b.form ? 0 : 200); n += 1 } }
        for a in words { if let b = o.words.first(where: { $0.n == a.n }) { d += abs(a.x - b.x) + abs(a.y - b.y) + abs(a.w - b.w) + abs(a.h - b.h); n += 1 } }
        return d / n < 130
    }

    // MARK: Сборка

    func make(_ b: Board) -> Bool {
        guard let p = checked(b.st) else { return false }
        let k = b.H / 900, sx = b.W / 1600
        func at(_ x: Double, _ y: Double, _ w: Double, _ h: Double, _ rot: Double) -> Frame { Frame(x: x * sx, y: y * k, w: w * sx, h: h * k, rot: rot) }
        if !p.colors.isEmpty { b.sheet(p.colors, p.angle) }
        for s in p.shapes where !s.front { var f = at(s.x, s.y, s.w, s.h, s.rot); f.flipH = s.mirror; b.figure(s.form, f, s.color, s.alpha, s.line, back: true) }
        for s in p.shots { b.place(b.st.pics[s.n], at(s.x, s.y, s.w, s.h, s.rot), s.form, s.frame, s.color, s.stand) }
        for s in p.shapes where s.front { b.figure(s.form, at(s.x, s.y, s.w, s.h, s.rot), s.color, s.alpha, s.line, back: false) }
        // У всех пунктов один размер — тот, что помещается везде
        if !b.st.parts.isEmpty { return p.blocks(b, at) }
        let items = p.words.filter { $0.n >= 0 }
        var z = 26 * b.u
        for w in items {
            let pad = w.box.isEmpty ? 4.0 : 14.0
            guard let one = b.size([b.pairs[w.n]], w.w * sx - 2 * pad * b.u, w.h * k - 2 * pad * b.u, most: 26, least: 11.5) else { return false }
            z = min(z, one)
        }
        let texts = items.map { b.lines(b.st.items[$0.n], z, Poster.solid($0.color), $0.align) }
        for w in p.words where !w.box.isEmpty { b.figure(w.form, at(w.x, w.y, w.w, w.h, 0), w.box, 100, 0, back: false) }
        for w in p.words where w.n < 0 {
            let id = w.n == -1 ? b.st.title : b.st.bodies[0]
            guard b.pour(id, at(w.x, w.y, w.w, w.h, 0), color: Poster.solid(w.color), most: w.n == -1 ? 48 : 24, least: w.n == -1 ? 16 : 11.5, anchor: "ctr", align: w.align, bold: w.n == -1) else { return false }
            if let n = b.node(id) { b.raise(n) }
        }
        if !items.isEmpty { b.drop(b.st.bodies) }
        for (i, w) in items.enumerated() { b.shape("rect", at(w.x, w.y, w.w, w.h, 0), nil, texts[i], anchor: "ctr", pad: w.box.isEmpty ? 4 : 14) }
        return true
    }
    /// Слайд из блоков: каждый блок целиком на своём месте
    private func blocks(_ b: Board, _ at: (Double, Double, Double, Double, Double) -> Frame) -> Bool {
        let l = words.filter { $0.n >= 0 }
        var fits: [Board.Fit] = []
        for w in l { guard let f = b.fitting(b.st.parts[w.n], at(w.x, w.y, w.w, w.h, 0)) else { return false }; fits.append(f) }
        let least = fits.map { $0.z }.min() ?? 12
        var first = 0
        for (i, w) in l.enumerated() {
            let f = at(w.x, w.y, w.w, w.h, 0), text = RGBA(hex: w.color) ?? .black, dark = Poster.light(text) > 0.5
            if !w.box.isEmpty { b.figure(w.form, f, w.box, 100, 0, back: false) }
            // Знаки: цвет от ИИ, если он виден на своей подложке
            let paper = RGBA(hex: w.box), wish = RGBA(hex: w.accent), good = wish.map { c in paper.map { Poster.contrast(c, $0) > 1.6 } ?? true } ?? false
            let hue = good ? Poster.solid(w.accent) : (dark ? Board.pure(26) : Poster.solid(w.color)), on = Poster.solid(good && Poster.light(wish ?? .black) > 0.55 ? "1B1B1F" : "FFFFFF")
            b.section(b.st.parts[w.n], f, fits[i], min(fits[i].z, least * 1.35), Board.Tones(text: Poster.solid(w.color), hue: { _ in hue }, on: { _ in on }, dark: dark), first)
            first += b.st.parts[w.n].items.count
        }
        return header(b, at)
    }
    /// Заголовок, а с ним надзаголовок и подзаголовок
    private func header(_ b: Board, _ at: (Double, Double, Double, Double, Double) -> Frame) -> Bool {
        guard let w = words.first(where: { $0.n == -1 }) else { return true }
        let a = b.st.over.isEmpty ? 0 : w.h * 0.20, z = b.st.under.isEmpty ? 0 : w.h * 0.27, c = Poster.solid(w.color)
        if !w.box.isEmpty { b.figure(w.form, at(w.x, w.y, w.w, w.h, 0), w.box, 100, 0, back: false) }
        guard b.pour(b.st.title, at(w.x, w.y + a, w.w, w.h - a - z, 0), color: c, most: 40, least: 15, anchor: "ctr", align: w.align, bold: true) else { return false }
        if let id = b.st.over.first { guard b.pour(id, at(w.x, w.y, w.w, a, 0), color: c, most: 13, least: 8, anchor: "ctr", align: w.align) else { return false } }
        if let id = b.st.under.first { guard b.pour(id, at(w.x, w.y + w.h - z, w.w, z, 0), color: c, most: 17, least: 10, anchor: "ctr", align: w.align) else { return false } }
        for id in [b.st.title] + b.st.over + b.st.under { if let n = b.node(id) { b.raise(n) } }
        return true
    }
    static func solid(_ c: String) -> String { "<a:srgbClr val=\"\(c)\"/>" }

    // MARK: Готовые раскладки для рисунков

    /// Место для рисунков; заголовок сверху, текст слева
    private static func start(_ name: String, _ colors: [String], _ angle: Int, _ st: Stuff) -> (p: Poster, x: Double, y: Double, w: Double, h: Double) {
        var p = Poster(name: name, colors: colors, angle: angle), x = 70.0, w = 1460.0
        let y = st.title.isEmpty ? 60.0 : 190.0, h = 840 - y
        if !st.title.isEmpty { p.words.append(Words(n: -1, x: 70, y: 40, w: 1460, h: 120)) }
        if !st.items.isEmpty { p.words.append(Words(n: -2, x: 70, y: y, w: 430, h: h)); x = 540; w = 990 }
        return (p, x, y, w, h)
    }
    static func ready(_ st: Stuff) -> [Poster] {
        let n = st.pics.count
        guard (1...6).contains(n), st.others == 0, st.parts.isEmpty, st.bodies.count <= 1 else { return [] }
        let bare = st.pics.filter { $0.clear }.count * 2 >= n
        if n == 1 && !bare { return [] }
        let l = bare ? [scene(st), hero(st), arches(st), stripes(st), stickers(st), burst(st), slope(st), magazine(st), quilt(st), sky(st), shelves(st), circles(st)] : [collage(st), tiles(st), spot(st), film(st), wheel(st), bubbles(st), comic(st), cascade(st), notes(st), bands(st), wall(st)]
        return l.compactMap { $0?.checked(st) == nil ? nil : $0 }
    }
    // MARK: Вырезанные рисунки — крупно, без подложек, стоят на крае и выходят за фигуры

    /// Кто где стоит: срезанный слева — у левого края, срезанный справа — у правого
    private static func order(_ st: Stuff) -> [Int] {
        let l = Array(st.pics.indices)
        return l.filter { st.pics[$0].side < 0 } + l.filter { st.pics[$0].side == 0 } + l.filter { st.pics[$0].side > 0 }
    }
    private static func flies(_ p: Stuff.Pic) -> Bool { !p.foot && p.w > p.h * 1.5 }
    /// Рисунок целиком в прямоугольнике w × h; base — где у него низ
    private static func free(_ st: Stuff, _ i: Int, _ cx: Double, _ base: Double, _ w: Double, _ h: Double, _ rot: Double = 0) -> Shot {
        let p = st.pics[i], k = min(w / p.w, h / p.h)
        return Shot(n: i, x: cx - p.w * k / 2, y: base - p.h * k, w: p.w * k, h: p.h * k, rot: rot, form: "free", frame: "none")
    }
    /// Все вместе на одной сцене: одни стоят, другие летят
    private static func scene(_ st: Stuff) -> Poster? {
        let s = start("Одна сцена", ["FFE9B0", "FFB88A"], 90, st), l = order(st)
        var p = s.p
        let air = l.count > 2 ? l.first(where: { flies(st.pics[$0]) }) : nil, land = l.filter { $0 != air }, cx = s.x + s.w / 2
        p.shapes = [Shape(form: "circle", x: cx - 520, y: 150, w: 1040, h: 1040, color: "FF8C61"), Shape(form: "circle", x: cx - 380, y: 290, w: 760, h: 760, color: "FFB26B"), Shape(form: "ellipse", x: -300, y: 800, w: 2200, h: 420, color: "7FB069")]
        // Высота общая, а если по ширине тесно — все становятся чуть меньше
        let h = (900 - s.y) * (air == nil ? 0.96 : 0.70), sum = land.reduce(0.0) { $0 + min(h * st.pics[$1].w / st.pics[$1].h, h * 1.25) }, k = min(1, s.w * 1.10 / sum), step = min(1.25, s.w / (sum * k))
        if let a = air { p.shots.append(free(st, a, cx + s.w * 0.02, s.y + s.h * 0.44, s.w * 0.58, s.h * 0.46)) }
        var x = cx - sum * k * step / 2
        for i in land {
            let w = min(h * st.pics[i].w / st.pics[i].h, h * 1.25) * k
            p.shots.append(free(st, i, x + w * step / 2, st.pics[i].foot ? 900 : 862, w, h * k))
            x += w * step
        }
        return p
    }
    /// Один во весь рост, остальные поменьше рядом
    private static func hero(_ st: Stuff) -> Poster? {
        let s = start("Главный герой", ["F7F7FF"], 0, st), l = order(st), main = l.last(where: { st.pics[$0].foot }) ?? l[l.count - 1], rest = l.filter { $0 != main }
        var p = s.p
        let part = rest.isEmpty ? 1.0 : 0.46, hx = s.x + s.w * (1 - part / 2), c = ["FFD166", "9BDEAC", "A0C4FF", "FFADAD", "CDB4DB"]
        p.shapes = [Shape(form: "circle", x: hx - 470, y: 110, w: 940, h: 940, color: "5B8DEF"), Shape(form: "ring", x: hx - 560, y: 20, w: 300, h: 300, color: "FFD166"), Shape(form: "circle", x: hx + 260, y: 120, w: 120, h: 120, color: "FF6B6B")]
        let m = rest.count, cols = m <= 2 ? 1 : 2, rows = max(1, (m + cols - 1) / cols), cw = s.w * (1 - part) / Double(cols), ch = s.h / Double(rows)
        for (j, i) in rest.enumerated() {
            let r = j / cols, k = r == rows - 1 ? m - r * cols : cols, x = s.x + (Double(j % cols) + 0.5) * cw * Double(cols) / Double(k), y = s.y + ch * Double(r + 1), d = min(cw, ch) * 0.70
            p.shapes.append(Shape(form: "circle", x: x - d / 2, y: y - d - ch * 0.05, w: d, h: d, color: c[j % 5]))
            p.shots.append(free(st, i, x, y - ch * 0.05, cw * Double(cols) / Double(k) * 0.94, ch * 0.90))
        }
        p.shots.append(free(st, main, hx, st.pics[main].foot ? 900 : 870, s.w * part * 1.02, 890 - s.y))
        return p
    }
    /// Арки, из которых рисунки выходят наружу
    private static func arches(_ st: Stuff) -> Poster? {
        let s = start("Из арок", ["FFF8F0"], 0, st), l = order(st), n = l.count, c = ["F4A6A0", "8CC7C4", "F6C667", "A9B8F0", "B7D79A", "E6B3D9"]
        guard n <= 4 else { return nil }
        var p = s.p
        let cw = s.w / Double(n), w = min(cw * 0.80, s.h * 0.80)
        p.shapes = [Shape(form: "rect", x: 0, y: 846, w: 1600, h: 54, color: "2F4858")]
        for (j, i) in l.enumerated() {
            let x = s.x + cw * (Double(j) + 0.5), q = free(st, i, x, 846, cw * 1.04, s.h * 0.92), h = min(s.h * 0.95, max(w * 1.10, q.h * 0.88))
            p.shapes.append(Shape(form: "arch", x: x - w / 2, y: 846 - h, w: w, h: h, color: c[j]))
            p.shots.append(q)
        }
        return p
    }
    /// Яркие полосы во всю высоту
    private static func stripes(_ st: Stuff) -> Poster? {
        let s = start("Яркие полосы", ["FFFFFF"], 0, st), l = order(st), n = l.count, c = ["FFD23F", "3BCEAC", "FF8FA3", "7DA9FF", "FFA552", "B79CED"]
        guard n > 1 else { return nil }
        let left = st.items.isEmpty ? 0.0 : 520.0, top = st.title.isEmpty ? 0.0 : 180.0, w = (1600 - left) / Double(n)
        var p = s.p
        for (j, i) in l.enumerated() {
            let x = left + w * (Double(j) + 0.5), up = !st.pics[i].foot && j % 2 == 0
            p.shapes.append(Shape(form: "rect", x: x - w / 2, y: top, w: w + 1, h: 900 - top, color: c[j]))
            p.shapes.append(Shape(form: "circle", x: x - w * 0.42, y: up ? top + 60 : 900 - w * 0.95, w: w * 0.84, h: w * 0.84, color: "FFFFFF", alpha: 38))
            let y = st.pics[i].foot ? 900 : (up ? top + (900 - top) * 0.58 : 850)
            p.shots.append(free(st, i, min(1600 - w * 0.55, max(left + w * 0.55, x)), y, w * 1.10, (900 - top) * 0.80))
        }
        return p
    }
    /// Вразброс и под наклоном, вокруг мелкие фигуры
    private static func stickers(_ st: Stuff) -> Poster? {
        let s = start("Наклейки", ["BDE8E1"], 0, st), l = order(st), n = l.count, cols = n <= 3 ? n : (n + 1) / 2, rows = n <= 3 ? 1 : 2, cw = s.w / Double(cols), ch = s.h / Double(rows), turn: [Double] = [-7, 6, 5, -6, 4, -4]
        var p = s.p
        for (f, x, y, d, c, r) in [("star", 90.0, 70.0, 110.0, "FFD23F", 15.0), ("ring", 1430.0, 90.0, 120.0, "FF6B6B", 0.0), ("plus", 760.0, 60.0, 90.0, "FFFFFF", 20.0), ("circle", 1500.0, 780.0, 70.0, "5E60CE", 0.0), ("star", 800.0, 760.0, 90.0, "FFFFFF", -12.0), ("circle", 60.0, 800.0, 90.0, "FF9F1C", 0.0), ("plus", 1120.0, 440.0, 80.0, "FFD23F", 10.0), ("ring", 420.0, 440.0, 80.0, "5E60CE", 0.0)] { p.shapes.append(Shape(form: f, x: x, y: y, w: d, h: d, rot: r, color: c)) }
        for (j, i) in l.enumerated() {
            let x = s.x + cw * (Double(j % cols) + 0.5), y = s.y + ch * Double(j / cols + 1) - ch * 0.02 + (j % 2 == 0 ? -10 : 10)
            var q = free(st, i, x, y, cw * 1.06, ch * 1.02, turn[j])
            q.frame = "shadow"
            p.shots.append(q)
        }
        return p
    }
    /// Комикс: взрывы позади
    private static func burst(_ st: Stuff) -> Poster? {
        let s = start("Взрыв", ["FFE45E", "FFC53A"], 45, st), l = order(st), n = l.count, cols = n <= 3 ? n : (n + 1) / 2, rows = n <= 3 ? 1 : 2, cw = s.w / Double(cols), ch = s.h / Double(rows), c = ["FF5964", "35A7FF", "FFFFFF", "6BF178", "FF9A3C", "C77DFF"]
        var p = s.p
        for r in 0..<8 { for k in 0..<30 { let d = 30 - Double(r) * 3.6; p.shapes.append(Shape(form: "circle", x: Double(k) * 56 + (r % 2 == 0 ? 0 : 28) - d / 2, y: 900 - Double(r) * 44 - d / 2, w: d, h: d, color: "FF9F1C", alpha: 55)) } }
        for (j, i) in l.enumerated() {
            let x = s.x + cw * (Double(j % cols) + 0.5), y = s.y + ch * (Double(j / cols) + 0.5), w = min(cw * 1.06, ch * 1.75), h = ch * 1.08
            p.shapes.append(Shape(form: "burst", x: x - w / 2 + 10, y: y - h / 2 + 12, w: w, h: h, color: "1B1B1F"))
            p.shapes.append(Shape(form: "burst", x: x - w / 2, y: y - h / 2, w: w, h: h, color: c[j]))
            var q = free(st, i, x, y + ch * 0.42, cw * 0.90, ch * 0.86)
            if !st.pics[i].foot { q.y = y - q.h / 2 }
            p.shots.append(q)
        }
        return p
    }
    /// По диагонали: каждый следующий крупнее
    private static func slope(_ st: Stuff) -> Poster? {
        let s = start("По нарастающей", ["FDFCFB", "E2ECF9"], 90, st), l = order(st), n = l.count
        guard (2...4).contains(n) else { return nil }
        var p = s.p
        p.shapes = [Shape(form: "corner", x: 0, y: s.y + 20, w: 1600, h: 880 - s.y, color: "FFB4A2"), Shape(form: "corner", x: 0, y: s.y + 240, w: 1600, h: 660 - s.y, color: "E5989B")]
        p.shapes[0].mirror = true; p.shapes[1].mirror = true
        let g: [Double] = (0..<n).map { 0.60 + 0.40 * Double($0) / Double(n - 1) }, sum = g.reduce(0, +)
        var x = s.x
        for (j, i) in l.enumerated() {
            let w = s.w * g[j] / sum, h = (900 - s.y) * (0.52 + 0.46 * Double(j) / Double(n - 1))
            p.shots.append(free(st, i, x + w / 2, st.pics[i].foot ? 900 : 860 - (j % 2 == 0 ? 0 : 60), w * 1.12, h))
            x += w
        }
        return p
    }
    /// Разворот журнала: крупный рисунок заходит через край цветного поля
    private static func magazine(_ st: Stuff) -> Poster? {
        let s = start("Разворот журнала", ["FFFFFF"], 0, st), l = order(st), n = l.count
        guard n >= 2, st.items.isEmpty else { return nil }
        var p = s.p
        let main = l[0], rest = Array(l.dropFirst()), m = rest.count, top = st.title.isEmpty ? 0.0 : 180.0
        p.shapes = [Shape(form: "rect", x: 0, y: top, w: 610, h: 900 - top, color: "F9C74F"), Shape(form: "rect", x: 610, y: top, w: 16, h: 900 - top, color: "277DA1")]
        p.shots.append(free(st, main, 420, st.pics[main].foot ? 900 : 830, 800, (900 - s.y) * 0.96))
        let cols = m <= 2 ? 1 : 2, rows = (m + cols - 1) / cols, x0 = 850.0, cw = (1560 - x0) / Double(cols), ch = (870 - s.y) / Double(rows)
        for (j, i) in rest.enumerated() {
            let r = j / cols, k = r == rows - 1 ? m - r * cols : cols, w = cw * Double(cols) / Double(k), x = x0 + (Double(j % cols) + 0.5) * w, y = s.y + ch * Double(r + 1)
            p.shapes.append(Shape(form: "rect", x: x - w * 0.44, y: y - 14, w: w * 0.88, h: 5, color: "277DA1"))
            p.shots.append(free(st, i, x, y - 14, w * 0.94, ch * 0.88))
        }
        return p
    }
    /// Цветные плитки разного размера
    private static func quilt(_ st: Stuff) -> Poster? {
        let s = start("Лоскутное поле", ["FFFFFF"], 0, st), l = order(st), n = l.count, c = ["FFCB77", "17C3B2", "FEB3B1", "A3CEF1", "C6DEA6", "D0B8F0"]
        let maps: [Int: [[Double]]] = [
            1: [[0, 0, 1, 1]], 2: [[0, 0, 0.56, 1], [0.56, 0, 0.44, 1]], 3: [[0, 0, 0.36, 1], [0.36, 0, 0.64, 0.46], [0.36, 0.46, 0.64, 0.54]],
            4: [[0, 0, 0.44, 0.52], [0, 0.52, 0.44, 0.48], [0.44, 0, 0.56, 0.44], [0.44, 0.44, 0.56, 0.56]], 5: [[0, 0, 0.34, 0.5], [0, 0.5, 0.34, 0.5], [0.34, 0, 0.34, 1], [0.68, 0, 0.32, 0.45], [0.68, 0.45, 0.32, 0.55]],
            6: [[0, 0, 0.30, 0.55], [0, 0.55, 0.30, 0.45], [0.30, 0, 0.40, 0.45], [0.30, 0.45, 0.40, 0.55], [0.70, 0, 0.30, 0.55], [0.70, 0.55, 0.30, 0.45]]
        ]
        guard let m = maps[n] else { return nil }
        var p = s.p
        let x0 = st.items.isEmpty ? 0.0 : 520.0, y0 = st.title.isEmpty ? 0.0 : 180.0, w0 = 1600 - x0, h0 = 900 - y0
        for (j, q) in m.enumerated() {
            let x = x0 + q[0] * w0, y = y0 + q[1] * h0, w = q[2] * w0, h = q[3] * h0, d = min(w, h) * 0.9
            p.shapes.append(Shape(form: "rect", x: x, y: y, w: w + 1, h: h + 1, color: c[j]))
            p.shapes.append(Shape(form: j % 3 == 0 ? "circle" : (j % 3 == 1 ? "diamond" : "circle"), x: x + (w - d) / 2, y: y + h - d * 0.95, w: d, h: d * 0.95, color: "FFFFFF", alpha: 32))
            p.shots.append(free(st, l[j], x + w / 2, y + h, w * 0.94, h * 0.95))
        }
        return p
    }
    /// Небо и облака
    private static func sky(_ st: Stuff) -> Poster? {
        let s = start("В облаках", ["8FD3FE", "E8F7FF"], 90, st), l = order(st), n = l.count
        guard n <= 5 else { return nil }
        var p = s.p
        let cw = s.w / Double(n)
        p.shapes = [Shape(form: "circle", x: 1290, y: -90, w: 330, h: 330, color: "FFE066")]
        for (j, i) in l.enumerated() {
            let up = flies(st.pics[i]) || (j % 2 == 1 && !st.pics[i].foot), x = s.x + cw * (Double(j) + 0.5), base = up ? s.y + s.h * 0.56 : 862, w = cw * (up ? 1.42 : 1.12)
            let q = free(st, i, min(s.x + s.w - w * 0.46, max(s.x + w * 0.46, x)), base, w, s.h * (up ? 0.56 : 0.74))
            p.shots.append(q)
        }
        for q in p.shots { p.shapes.append(Shape(form: "cloud", x: q.x - q.w * 0.10, y: q.y + q.h * 0.62, w: q.w * 1.2, h: q.h * 0.56, color: "FFFFFF")) }
        return p
    }
    /// Две полки
    private static func shelves(_ st: Stuff) -> Poster? {
        let s = start("На полках", ["FBEFE3"], 0, st), l = order(st), n = l.count
        guard n >= 3 else { return nil }
        // Широкие и летящие — наверх, остальные вниз
        var top = l.filter { !st.pics[$0].foot }, low = l.filter { st.pics[$0].foot }
        while top.count > low.count + 1 { low.insert(top.removeLast(), at: 0) }
        while low.count > top.count + 1 { top.append(low.removeFirst()) }
        var p = s.p
        let h = s.h / 2, left = st.items.isEmpty ? 0.0 : 520.0
        for (r, row) in [top, low].enumerated() {
            let y = s.y + h * Double(r + 1) - 16, sum = row.reduce(0.0) { $0 + st.pics[$1].w / st.pics[$1].h }, k = min(h * 0.86, s.w * 0.94 / max(0.1, sum)), g = (s.w - sum * k) / Double(row.count + 1)
            p.shapes.append(Shape(form: "rect", x: left, y: y - h * 0.62, w: 1600 - left, h: h * 0.62, color: r == 0 ? "F6BD60" : "84A59D", alpha: 45))
            p.shapes.append(Shape(form: "rect", x: left, y: y, w: 1600 - left, h: 16, color: "8D5B4C"))
            var x = s.x + g
            for i in row { let w = k * st.pics[i].w / st.pics[i].h; p.shots.append(free(st, i, x + w / 2, y, w, k)); x += w + g }
        }
        return p
    }
    /// Рисунки крупнее кругов позади них
    private static func circles(_ st: Stuff) -> Poster? {
        let s = start("Из кругов", ["FFFFFF", "F1F5F9"], 90, st), l = order(st), n = l.count, cols = n <= 3 ? n : (n + 1) / 2, rows = n <= 3 ? 1 : 2, cw = s.w / Double(cols), ch = s.h / Double(rows), c = ["06B6D4", "F97316", "FACC15", "F472B6", "4ADE80", "A78BFA"]
        var p = s.p
        for (j, i) in l.enumerated() {
            let x = s.x + cw * (Double(j % cols) + 0.5), y = s.y + ch * Double(j / cols + 1), d = min(cw, ch) * 0.97
            p.shapes.append(Shape(form: "circle", x: x - d / 2, y: y - d, w: d, h: d, color: c[j]))
            p.shapes.append(Shape(form: "circle", x: x + d * 0.42, y: y - d * 0.95, w: d * 0.16, h: d * 0.16, color: c[(j + 1) % 6]))
            var q = free(st, i, x, y, cw * 0.96, ch * 0.96)
            if !st.pics[i].foot { q.y = min(q.y, y - d / 2 - q.h / 2) }
            p.shots.append(q)
        }
        return p
    }

    private static func collage(_ st: Stuff) -> Poster? {
        let n = st.pics.count, s = start("Коллаж", ["F4EDE4", "EADBC8"], 60, st), cols = n <= 3 ? n : (n + 1) / 2, rows = n <= 3 ? 1 : 2
        let cw = s.w / Double(cols), ch = s.h / Double(rows), turn: [Double] = [-6, 4, -3, 6, -5, 3]
        var p = s.p
        p.shapes = [Shape(form: "circle", x: 1150, y: -160, w: 620, h: 620, color: "E07A5F", alpha: 85), Shape(form: "circle", x: -140, y: 560, w: 480, h: 480, color: "3D5A80", alpha: 85), Shape(form: "ring", x: 620, y: 330, w: 330, h: 330, color: "F2CC8F", alpha: 100)]
        for i in 0..<n {
            let r = i / cols, c = i % cols, h = min(ch * 0.98, cw * 0.95), w = min(cw * 1.04, h * 1.28)
            let dx = r % 2 == 0 ? -0.02 : 0.02, dy = c % 2 == 0 ? -0.03 : 0.03
            p.shots.append(Shot(n: i, x: s.x + cw * (Double(c) + 0.5 + dx) - w / 2, y: s.y + ch * (Double(r) + 0.5 + dy) - h / 2, w: w, h: h, rot: turn[i], form: "rect", frame: "polaroid"))
        }
        return p
    }
    /// Цветные полосы во всю высоту, у каждой своя форма
    private static func tiles(_ st: Stuff) -> Poster? {
        let n = st.pics.count, s = start("Цветные полосы", ["1D3557"], 0, st), c = ["E63946", "F1A208", "2A9D8F", "457B9D", "8E5EA2", "EF7B45"], forms = ["circle", "arch", "leaf", "hexagon", "round", "circle"]
        let left = st.items.isEmpty ? 0.0 : 520.0, top = st.title.isEmpty ? 0.0 : 180.0, w = (1600 - left) / Double(n), h = 900 - top
        var p = s.p
        for i in 0..<n {
            let x = left + w * Double(i), d = min(w * 0.86, h * 0.60), up = i % 2 == 0
            p.shapes.append(Shape(form: "rect", x: x, y: top, w: w + 1, h: h, color: c[i]))
            p.shapes.append(Shape(form: up ? "circle" : "half", x: x + w * 0.1, y: up ? top + h * 0.62 : top + h * 0.06, w: w * 0.8, h: w * 0.8, color: "FFFFFF", alpha: 16))
            p.shots.append(Shot(n: i, x: x + (w - d) / 2, y: up ? top + h * 0.09 : top + h * 0.91 - d, w: d, h: d, form: forms[i], frame: "none"))
        }
        return p
    }
    /// Главный в большом круге, остальные вокруг
    private static func spot(_ st: Stuff) -> Poster? {
        let n = st.pics.count, s = start("Главный в центре", ["2B1055", "7597DE"], 45, st)
        guard n >= 3 else { return nil }
        var p = s.p
        let d = s.h * 0.92, cx = s.x + s.w / 2, cy = s.y + s.h / 2, r = min(s.h * 0.44, (s.w - d) / 2 * 1.06)
        for (k, a) in [(1.28, 10), (1.62, 7), (1.98, 5)] { p.shapes.append(Shape(form: "circle", x: cx - d * k / 2, y: cy - d * k / 2, w: d * k, h: d * k, color: "FFFFFF", alpha: a)) }
        p.shots.append(Shot(n: 0, x: cx - d / 2, y: cy - d / 2, w: d, h: d, form: "circle", frame: "color", color: "FFD166"))
        let west = (n - 1 + 1) / 2, east = n - 1 - west
        for i in 1..<n {
            let left = i <= west, m = left ? west : east, j = left ? i - 1 : i - 1 - west, q = min(r, s.h / Double(m) * 0.96)
            let y = s.y + s.h * (Double(j) + 0.5) / Double(m), x = left ? s.x + q / 2 : s.x + s.w - q / 2
            p.shots.append(Shot(n: i, x: x - q / 2, y: y - q / 2, w: q, h: q, form: "circle", frame: "white"))
        }
        return p
    }
    private static func film(_ st: Stuff) -> Poster? {
        let n = st.pics.count, s = start("Киноплёнка", ["0F0F14", "2A2233"], 90, st), rows = n <= 4 ? 1 : 2, cols = (n + rows - 1) / rows, g = 16.0
        var p = s.p
        let w = (s.w - g * Double(cols - 1)) / Double(cols), h = min(w * 0.86, s.h / Double(rows) - 110), all = (h + 110) * Double(rows), y0 = s.y + (s.h - all) / 2
        p.shapes = [Shape(form: "circle", x: 1080, y: -260, w: 800, h: 800, color: "F2A541", alpha: 14)]
        for r in 0..<rows {
            let y = y0 + (h + 110) * Double(r)
            p.shapes.append(Shape(form: "rect", x: st.items.isEmpty ? 0 : s.x - 20, y: y + 4, w: 1640 - (st.items.isEmpty ? 0 : s.x), h: h + 102, color: "000000"))
            var x = st.items.isEmpty ? 14.0 : s.x
            while x < 1590 {
                p.shapes.append(Shape(form: "round", x: x, y: y + 16, w: 26, h: 20, color: "F2E9DC", alpha: 90))
                p.shapes.append(Shape(form: "round", x: x, y: y + h + 74, w: 26, h: 20, color: "F2E9DC", alpha: 90))
                x += 54
            }
        }
        for i in 0..<n {
            let r = i / cols, k = r == rows - 1 ? n - r * cols : cols, shift = Double(cols - k) * (w + g) / 2
            p.shots.append(Shot(n: i, x: s.x + shift + Double(i % cols) * (w + g), y: y0 + (h + 110) * Double(r) + 55, w: w, h: h, form: "rect", frame: "none"))
        }
        return p
    }
    /// Плитки разного размера вертушкой, в середине акцент
    private static func wheel(_ st: Stuff) -> Poster? {
        let n = st.pics.count, s = start("Вертушка", ["0B3C49", "13747D"], 30, st)
        let maps: [Int: [[Double]]] = [
            2: [[0, 0, 0.62, 0.80], [0.64, 0.22, 0.36, 0.78]],
            3: [[0, 0, 0.56, 1], [0.58, 0, 0.42, 0.42], [0.58, 0.45, 0.42, 0.55]],
            4: [[0, 0, 0.60, 0.46], [0.615, 0, 0.385, 0.62], [0.40, 0.65, 0.60, 0.35], [0, 0.49, 0.385, 0.51]],
            5: [[0, 0, 0.36, 0.60], [0.375, 0, 0.625, 0.38], [0.375, 0.41, 0.30, 0.59], [0.69, 0.41, 0.31, 0.59], [0, 0.63, 0.36, 0.37]],
            6: [[0, 0, 0.40, 0.58], [0.415, 0, 0.27, 0.36], [0.70, 0, 0.30, 0.50], [0, 0.61, 0.40, 0.39], [0.415, 0.39, 0.27, 0.61], [0.70, 0.53, 0.30, 0.47]]
        ]
        guard let m = maps[n] else { return nil }
        var p = s.p
        p.shapes = [Shape(form: "triangle", x: 1000, y: 300, w: 900, h: 700, color: "FFB703", alpha: 90), Shape(form: "circle", x: -200, y: -240, w: 620, h: 620, color: "FFFFFF", alpha: 9)]
        for (i, q) in m.enumerated() { p.shots.append(Shot(n: i, x: s.x + q[0] * s.w, y: s.y + q[1] * s.h, w: q[2] * s.w, h: q[3] * s.h, form: "round", frame: "shadow")) }
        return p
    }
    /// Круги разного размера
    private static func bubbles(_ st: Stuff) -> Poster? {
        let n = st.pics.count, s = start("Пузыри", ["FFF1E6", "FDE2E4"], 45, st)
        // середина и поперечник в долях высоты; ширина — отдельно
        let maps: [Int: [[Double]]] = [
            2: [[0.30, 0.50, 0.98], [0.74, 0.55, 0.72]], 3: [[0.22, 0.44, 0.86], [0.56, 0.66, 0.66], [0.84, 0.36, 0.70]],
            4: [[0.17, 0.44, 0.84], [0.46, 0.70, 0.58], [0.66, 0.28, 0.54], [0.87, 0.62, 0.74]], 5: [[0.15, 0.40, 0.76], [0.40, 0.72, 0.54], [0.53, 0.26, 0.50], [0.70, 0.70, 0.56], [0.88, 0.33, 0.62]],
            6: [[0.13, 0.36, 0.66], [0.32, 0.76, 0.46], [0.46, 0.28, 0.54], [0.62, 0.75, 0.48], [0.76, 0.28, 0.48], [0.90, 0.70, 0.56]]
        ]
        guard let m = maps[n] else { return nil }
        var p = s.p
        let c = ["FF6B6B", "4ECDC4", "FFD93D", "6C5CE7", "FF9F1C", "2EC4B6"], k = st.items.isEmpty ? 1.0 : 0.70
        for (i, q) in m.enumerated() {
            let d = q[2] * s.h * k, x = min(s.x + s.w - d, max(s.x, s.x + q[0] * s.w - d / 2)), y = min(s.y + s.h - d, max(s.y, s.y + q[1] * s.h - d / 2))
            p.shapes.append(Shape(form: "circle", x: x + d * 0.07, y: y + d * 0.07, w: d, h: d, color: c[i]))
            p.shots.append(Shot(n: i, x: x, y: y, w: d, h: d, form: "circle", frame: "none"))
        }
        for (x, y, d, i) in [(60.0, 800.0, 60.0, 1), (1480.0, 60.0, 80.0, 0), (820.0, 70.0, 44.0, 3), (1240.0, 820.0, 50.0, 2)] { p.shapes.append(Shape(form: "circle", x: x, y: y, w: d, h: d, color: c[i])) }
        return p
    }
    /// Страница комикса: толстые чёрные рамки
    private static func comic(_ st: Stuff) -> Poster? {
        let n = st.pics.count, s = start("Комикс", ["FFD23F"], 0, st), g = 20.0, rows = n <= 2 ? 1 : 2, first = n <= 2 ? n : n / 2
        var p = s.p, i = 0
        for r in 0..<9 { for c in 0..<9 { let d = Double(c + r) * 2.6; if d > 6 { p.shapes.append(Shape(form: "circle", x: 1130 + Double(c) * 54 - d / 2, y: 430 + Double(r) * 54 - d / 2, w: d, h: d, color: "EE4266", alpha: 90)) } } }
        for r in 0..<rows {
            let m = r == 0 ? first : n - first, h = (s.h - g * Double(rows - 1)) / Double(rows)
            var x = s.x
            for j in 0..<m {
                // Ширина у соседей разная, и в рядах наоборот
                let big = (j + r) % 2 == 0, wide = m == 1 ? 1.0 : (m == 2 ? (big ? 0.60 : 0.40) : (big ? 0.38 : (m % 2 == 1 && r == 1 ? 0.31 : 0.24))), w = (s.w - g * Double(m - 1)) * wide
                p.shots.append(Shot(n: i, x: x, y: s.y + Double(r) * (h + g), w: w, h: h, rot: big ? -1 : 1, form: "rect", frame: "ink"))
                x += w + g
                i += 1
            }
        }
        return p
    }
    /// Карточки лесенкой, одна заходит на другую
    private static func cascade(_ st: Stuff) -> Poster? {
        let n = st.pics.count, s = start("Каскад", ["FFFFFF", "E8EEF7"], 90, st), w = s.w / (1 + Double(n - 1) * 0.80), h = min(s.h * 0.74, w * 0.95)
        guard n <= 5 else { return nil }
        var p = s.p
        p.shapes = [Shape(form: "slant", x: 200, y: -50, w: 900, h: 1000, color: "3A86FF", alpha: 100), Shape(form: "slant", x: 900, y: -50, w: 420, h: 1000, color: "FF006E", alpha: 100), Shape(form: "slant", x: 1250, y: -50, w: 160, h: 1000, color: "FFBE0B", alpha: 100)]
        if !st.title.isEmpty { p.shapes.append(Shape(form: "rect", x: 0, y: 0, w: 1600, h: 170, color: "FFFFFF")) }
        for i in 0..<n { p.shots.append(Shot(n: i, x: s.x + Double(i) * w * 0.80, y: s.y + (s.h - h) * Double(i) / Double(max(1, n - 1)), w: w, h: h, form: "round", frame: "shadow")) }
        return p
    }
    /// Листки на пробковой доске
    private static func notes(_ st: Stuff) -> Poster? {
        let n = st.pics.count, s = start("Доска с листками", ["C8986B", "B07D4F"], 90, st), cols = n <= 3 ? n : (n + 1) / 2, rows = n <= 3 ? 1 : 2, cw = s.w / Double(cols), ch = s.h / Double(rows)
        let turn: [Double] = [3, -4, 2, -2, 5, -3], c = ["FFF3B0", "CDEAC0", "FFD6E0", "BDE0FE", "FFE5B4", "E2D4F7"], pin = ["D62828", "1D4E89", "2B9348", "F77F00", "7B2CBF", "D62828"]
        var p = s.p
        p.shapes = [Shape(form: "rect", x: 0, y: 0, w: 1600, h: 22, color: "7A4E2A"), Shape(form: "rect", x: 0, y: 878, w: 1600, h: 22, color: "7A4E2A"), Shape(form: "rect", x: 0, y: 0, w: 22, h: 900, color: "7A4E2A"), Shape(form: "rect", x: 1578, y: 0, w: 22, h: 900, color: "7A4E2A")]
        for i in 0..<n {
            let h = min(ch * 0.90, cw * 0.92), w = min(cw * 0.90, h * 1.15), x = s.x + cw * (Double(i % cols) + 0.5) - w / 2, y = s.y + ch * (Double(i / cols) + 0.5) - h / 2 + (i % 2 == 0 ? -8 : 8)
            p.shots.append(Shot(n: i, x: x, y: y, w: w, h: h, rot: turn[i], form: "rect", frame: "note", color: c[i]))
            p.shapes.append(Shape(form: "circle", x: x + w / 2 - 13, y: y + 6, w: 26, h: 26, color: pin[i], front: true))
        }
        return p
    }
    /// Наклонные полосы
    private static func bands(_ st: Stuff) -> Poster? {
        let n = st.pics.count, s = start("Наклонные полосы", ["111827", "1F2A44"], 0, st), lean = 0.22, h = s.h
        guard n <= 5 else { return nil }
        // Полосы стоят вплотную: каждая начинается там, где кончается скос прошлой
        let w = s.w / (Double(n) - Double(n - 1) * lean), c = ["06D6A0", "FFD166", "EF476F", "118AB2", "F78C6B"]
        var p = s.p
        for i in 0..<n {
            let x = s.x + Double(i) * w * (1 - lean)
            p.shapes.append(Shape(form: "slant", x: x + 10, y: s.y + 14, w: w - 10, h: h, color: c[i]))
            p.shots.append(Shot(n: i, x: x, y: s.y, w: w - 14, h: h, form: "slant", frame: "none"))
        }
        return p
    }
    /// Галерея: рамы разной величины на стене
    private static func wall(_ st: Stuff) -> Poster? {
        let n = st.pics.count, s = start("Галерея", ["2F3E46", "354F52"], 90, st), tall: [Double] = [0.80, 0.58, 0.70, 0.52, 0.76, 0.60]
        guard n <= 5 else { return nil }
        var p = s.p
        let sum = tall.prefix(n).reduce(0, +), g = 36.0, unit = (s.w - g * Double(n - 1)) / sum
        p.shapes = [Shape(form: "rect", x: 0, y: 812, w: 1600, h: 88, color: "84A98C"), Shape(form: "rect", x: 0, y: 804, w: 1600, h: 10, color: "CAD2C5")]
        var x = s.x
        for i in 0..<n {
            let w = unit * tall[i], h = min(s.h * 0.86, w * (i % 2 == 0 ? 1.0 : 0.84)), y = s.y + (s.h * 0.90 - h) * (i % 2 == 0 ? 0.35 : 0.62)
            p.shapes.append(Shape(form: "rect", x: x + w / 2 - 1.5, y: 0, w: 3, h: y, color: "CAD2C5", alpha: 60))
            p.shots.append(Shot(n: i, x: x, y: y, w: w, h: h, form: "rect", frame: "gold", color: "C9A227"))
            x += w + g
        }
        return p
    }
}

extension Board {
    private static let kinds: [String: (prst: String, adj: String, inset: Double)] = [
        "rect": ("rect", "", 0.05), "round": ("roundRect", "<a:gd name=\"adj\" fmla=\"val 9000\"/>", 0.06), "circle": ("ellipse", "", 0.16), "ellipse": ("ellipse", "", 0.16),
        "arch": ("round2SameRect", "<a:gd name=\"adj1\" fmla=\"val 50000\"/><a:gd name=\"adj2\" fmla=\"val 0\"/>", 0.12), "hexagon": ("hexagon", "", 0.15), "octagon": ("octagon", "", 0.12), "diamond": ("diamond", "", 0.26),
        "slant": ("parallelogram", "<a:gd name=\"adj\" fmla=\"val 22000\"/>", 0.20), "leaf": ("round2DiagRect", "<a:gd name=\"adj1\" fmla=\"val 40000\"/><a:gd name=\"adj2\" fmla=\"val 0\"/>", 0.12), "drop": ("teardrop", "", 0.16),
        "triangle": ("triangle", "", 0.30), "corner": ("rtTriangle", "", 0.30), "ring": ("donut", "<a:gd name=\"adj\" fmla=\"val 12000\"/>", 0.2), "half": ("flowChartDelay", "", 0.15), "star": ("star5", "", 0.3), "burst": ("irregularSeal1", "", 0.25), "chevron": ("chevron", "", 0.25),
        "arrow": ("rightArrow", "", 0.25), "plus": ("mathPlus", "", 0.3), "wave": ("wave", "", 0.15), "cloud": ("cloud", "", 0.2), "arc": ("blockArc", "", 0.3), "line": ("rect", "", 0), "frame": ("frame", "<a:gd name=\"adj1\" fmla=\"val 5000\"/>", 0.1)
    ]
    static let forms: [String] = Array(kinds.keys)
    private func kind(_ form: String, _ f: Frame) -> (prst: String, adj: String, inset: Double) {
        var k = Board.kinds[form] ?? ("rect", "", 0.05)
        // Скос считается от ширины, а в файле — от меньшей стороны
        if form == "slant" { k.adj = "<a:gd name=\"adj\" fmla=\"val \(Int(f.w * 0.22 / max(1, min(f.w, f.h)) * 100000))\"/>" }
        return k
    }
    private static func rgb(_ c: String, _ a: Int) -> String { a >= 100 ? "<a:srgbClr val=\"\(c)\"/>" : "<a:srgbClr val=\"\(c)\"><a:alpha val=\"\(max(0, a) * 1000)\"/></a:srgbClr>" }
    /// Круг остаётся кругом на слайде любых пропорций
    private func squared(_ form: String, _ f: Frame) -> Frame {
        guard ["circle", "ring", "drop", "star", "half", "plus"].contains(form) else { return f }
        let d = min(f.w, f.h)
        return Frame(x: f.x + (f.w - d) / 2, y: f.y + (f.h - d) / 2, w: d, h: d, rot: f.rot)
    }

    /// Свой фон слайда вместо фона образца
    func sheet(_ colors: [String], _ angle: Int) {
        guard let cs = s.first("cSld"), let a = colors.first, let z = colors.last else { return }
        let stops = colors.enumerated().map { "<a:gs pos=\"\($0.offset * 100000 / max(1, colors.count - 1))\"><a:srgbClr val=\"\($0.element)\"/></a:gs>" }.joined()
        let f = colors.count == 1 ? Board.fill("<a:srgbClr val=\"\(a)\"/>") : "<a:gradFill rotWithShape=\"1\"><a:gsLst>\(stops)</a:gsLst><a:lin ang=\"\(angle * 60000)\" scaled=\"0\"/></a:gradFill>"
        cs.remove("bg")
        cs.insert(XNode("p:bg", [], [XNode("p:bgPr", [], [XNode.make(f), XNode("a:effectLst")])]), before: ["spTree"])
        s["showMasterSp"] = "0"
        // Номер, дата и подпись должны читаться на новом фоне
        let ink = Poster.light(RGBA(hex: z) ?? .white) > 0.30 ? "1B1B1F" : "FFFFFF"
        for n in t.kids where n.local == "sp" && (["dt", "ftr", "sldNum"].contains(Ctx.ph(n)?["type"] ?? "") || st.labels.contains(Editor.animID(n))) { repaint(n, Board.rgb(ink, 100)) }
    }
    func figure(_ form: String, _ f0: Frame, _ color: String, _ alpha: Int, _ line: Double, back: Bool) {
        let f = squared(form, f0), k = kind(form, f), c = Board.rgb(color, alpha)
        shape(k.prst, f, line > 0 ? nil : c, line: line > 0 ? c : nil, wide: max(0.5, line * 0.6), adj: k.adj, back: back)
    }
    /// Рисунок в своей форме и рамке. Фотография заполняет форму, рисунок целиком стоит на листке
    func place(_ x: Stuff.Pic, _ f0: Frame, _ form: String, _ frame: String, _ color: String, _ stand: Bool = false) {
        guard let n = node(x.id) else { return }
        let f = squared(form, f0), k = kind(form, f), tint = RGBA(hex: color) == nil ? "" : color
        if x.clear {
            // Вырезанному рисунку белый лист не нужен: позади цветная фигура поменьше, а сам он выходит за её края
            if !tint.isEmpty, form != "free" {
                let w = f.w * 0.88, h = f.h * 0.84
                figure(form, Frame(x: f.x + (f.w - w) / 2, y: f.y + f.h - h, w: w, h: h, rot: f.rot), tint, 100, 0, back: true)
            }
            let k = min(f.w / x.w, f.h / x.h), w = x.w * k, h = x.h * k
            whole(x, Frame(x: f.x + (f.w - w) / 2, y: stand || x.foot ? f.y + f.h - h : f.y + (f.h - h) / 2, w: w, h: h, rot: f.rot))
            if frame == "shadow", let sp = n.first("spPr") {
                sp.remove("effectLst")
                sp.insert(XNode.make("<a:effectLst><a:outerShdw blurRad=\"\(emu(9 * u))\" dist=\"\(emu(5 * u))\" dir=\"3600000\" algn=\"ctr\" rotWithShape=\"0\"><a:srgbClr val=\"000000\"><a:alpha val=\"32000\"/></a:srgbClr></a:outerShdw></a:effectLst>"), before: ["scene3d", "sp3d", "extLst"])
            }
            raise(n)
            return
        }
        if frame == "polaroid" || frame == "note" {
            // Листок с полями: снизу пошире
            let m = min(f.w, f.h) * 0.05, low = frame == "note" ? m : m * 3, a = f.rot * Double.pi / 180, w = f.w - 2 * m, h = f.h - m - low, dy = (m - low) / 2
            shape("rect", f, Board.rgb(frame == "note" && !tint.isEmpty ? tint : "FFFFFF", 100), shadow: true)
            let q = Frame(x: f.x + f.w / 2 - dy * sin(a) - w / 2, y: f.y + f.h / 2 + dy * cos(a) - h / 2, w: w, h: h, rot: f.rot)
            if x.photo { fit(x, q) } else { inner(x, q, 0.02) }
            raise(n)
            return
        }
        var edge: (color: String, wide: Double)? = nil
        switch frame {
        case "white": edge = (color: "FFFFFF", wide: 5)
        case "ink": edge = (color: "111111", wide: 5)
        case "color": edge = (color: tint.isEmpty ? "FFFFFF" : tint, wide: 5)
        case "gold": edge = (color: tint.isEmpty ? "FFFFFF" : tint, wide: 7)
        default: break
        }
        let soft = frame == "shadow" || frame == "white" || frame == "gold"
        if x.photo {
            // Тень и кайма — у подложки той же формы: снимок ложится на неё
            if edge != nil || soft { shape(k.prst, f, Board.rgb(edge?.color ?? "FFFFFF", 100), line: edge.map { Board.rgb($0.color, 100) }, wide: 2 * (edge?.wide ?? 0), adj: k.adj, shadow: soft) }
            fit(x, f, "<a:prstGeom prst=\"\(k.prst)\"><a:avLst>\(k.adj)</a:avLst></a:prstGeom>")
        } else {
            // У рисунка без фона подложка может быть цветной, у рисунка на белом — только белая
            shape(k.prst, f, Board.rgb("FFFFFF", 100), line: edge.map { Board.rgb($0.color, 100) }, wide: edge?.wide ?? 1, adj: k.adj, shadow: soft)
            inner(x, f, k.inset)
        }
        raise(n)
    }
    /// Рисунок целиком внутри места
    private func inner(_ x: Stuff.Pic, _ f: Frame, _ gap: Double) {
        let w0 = f.w * (1 - 2 * gap), h0 = f.h * (1 - 2 * gap), k = min(w0 / x.w, h0 / x.h), w = x.w * k, h = x.h * k
        whole(x, Frame(x: f.x + (f.w - w) / 2, y: f.y + (f.h - h) / 2, w: w, h: h, rot: f.rot))
    }
}
