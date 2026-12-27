// Стили идей дизайна: одна и та же раскладка выглядит по-разному. Стиль задаёт фон, вид карточек, цвета и скругления.
import AppKit

struct IdeaLook: Identifiable, Equatable {
    enum Card { case soft, solid, line, white, glass, flat }
    enum Ground { case none, tint, dark, grad }
    enum Tone { case one, many, shade }
    var id: String, title: String
    var card: Card, ground: Ground, tone: Tone
    var radius: Double
    // Этим распоряжается ИИ, когда придумывает своё оформление
    var palette: [String] = []          // свои цвета, RRGGBB; пусто — цвета темы
    var decor = "", heading = ""        // узор на фоне и вид заголовка
    var marker = "ellipse", angle = 45  // форма знаков и наклон градиента

    static let soft = IdeaLook(id: "soft", title: "Мягкий", card: .soft, ground: .none, tone: .one, radius: 9)
    static let all: [IdeaLook] = [
        soft,
        IdeaLook(id: "vivid", title: "Яркий", card: .solid, ground: .none, tone: .many, radius: 9),
        IdeaLook(id: "air", title: "Воздушный", card: .white, ground: .tint, tone: .one, radius: 14),
        IdeaLook(id: "dark", title: "Тёмный", card: .glass, ground: .dark, tone: .one, radius: 12),
        IdeaLook(id: "shade", title: "Оттенки", card: .solid, ground: .none, tone: .shade, radius: 5),
        IdeaLook(id: "line", title: "Контурный", card: .line, ground: .none, tone: .one, radius: 7),
        IdeaLook(id: "grad", title: "Градиент", card: .glass, ground: .grad, tone: .one, radius: 14),
        IdeaLook(id: "strict", title: "Строгий", card: .flat, ground: .none, tone: .one, radius: 0),
        IdeaLook(id: "many", title: "Разноцветный", card: .soft, ground: .none, tone: .many, radius: 12)
    ]
    // Каким раскладкам какие стили подходят
    private static func pick(_ l: String...) -> [IdeaLook] { l.compactMap { named($0) } }
    static let flat = [soft], quiet = pick("soft", "air", "dark", "strict"), nights = pick("dark", "grad"), grounds = pick("soft", "grad", "dark", "air"), pure = pick("air", "dark", "grad"), sides = pick("soft", "shade", "many", "strict")
    static func named(_ s: String) -> IdeaLook? { all.first { $0.id == s } }

    /// Тот же стиль, если он годится этой раскладке; лишнее убирается
    func fitted(_ x: Idea) -> IdeaLook {
        var l = self
        if !suits(x.st) || !x.looks.contains(where: { $0.ground == ground }) { l.ground = .none }
        if l.ground == .none, l.card == .glass { l.card = .soft }
        if l.card == .white, l.ground == .none { l.card = .soft }
        if x.looks.count < 2 { l.card = .soft; l.tone = .one }
        if !["cards", "medals", "bento", "matrix", "ring", "arrows", "ledger", "hive", "stairs", "pyramid", "funnel", "path", "checks", "versus", "icons", "steps", "time", "rows", "big", "sums", "sumcards", "speech", "plain"].contains(x.name) && !x.name.hasPrefix("kit.") || x.st.banner || (!x.st.plain && !x.st.complex) { l.decor = ""; l.heading = "" }
        return l
    }

    /// Фон меняется, только если на слайде нет чужого оформления, с которым он поспорит
    func suits(_ st: Stuff) -> Bool {
        if ground == .none { return card != .white || !st.dark }
        return !st.banner && (st.plain || st.complex) && st.others == 0 && !(ground == .tint && st.dark)
    }
}

extension Board {
    /// Тёмный ли фон под содержимым с учётом стиля
    var night: Bool { switch look.ground { case .none: return st.dark; case .tint: return false; case .dark, .grad: return true } }
    /// Белые знаки на градиенте; если ИИ дал второй цвет — цветные
    private var glow: Bool { look.ground == .grad && look.palette.count < 2 }
    private var bold: Bool { look.ground == .dark || look.ground == .grad }

    /// Каким цветом палитры или темы рисуется пункт. На тёмном фоне первый цвет палитры занят самим фоном
    private func number(_ i: Int) -> Int {
        let n = look.palette.count
        if n == 0 { return look.tone == .many ? (accent - 1 + i) % 6 + 1 : accent }
        let free = look.ground == .grad && n > 2 ? n - 2 : n - 1          // последний цвет палитры — конец перехода
        if bold && n > 1 { return look.tone == .many ? 1 + i % free : 1 }
        return look.tone == .many ? i % n : 0
    }
    private func paint(_ k: Int) -> RGBA { look.palette.isEmpty ? c.themeColor("accent\(k)") : RGBA(hex: look.palette[k]) ?? .black }
    private func ink(_ k: Int, _ mods: String) -> String {
        look.palette.isEmpty ? "<a:schemeClr val=\"accent\(k)\">\(mods)</a:schemeClr>" : "<a:srgbClr val=\"\(look.palette[k])\">\(mods)</a:srgbClr>"
    }
    private func luma(_ x: RGBA) -> Double { 0.3 * x.r + 0.59 * x.g + 0.11 * x.b }
    private func luma(_ i: Int) -> Double { luma(paint(number(i))) }
    /// Основной цвет с поправками
    func main(_ mods: String) -> String { ink(look.palette.isEmpty ? accent : 0, mods) }
    private static let steps: [Double] = [1, 0.84, 0.70, 0.58, 0.48, 0.40]
    private func step(_ i: Int) -> Double { look.tone == .shade ? Board.steps[i % 6] : 1 }
    /// На тёмном фоне тёмный цвет темы делается светлее
    private func lifted(_ i: Int) -> Bool { bold && !glow && luma(i) < 0.5 }
    /// Яркость цвета пункта после всех поправок
    private func light(_ i: Int) -> Double { lifted(i) ? luma(i) * 0.6 + 0.4 : luma(i) * step(i) }

    private func scheme(_ i: Int, _ mods: String) -> String { ink(number(i), mods) }
    static func pure(_ a: Int) -> String { "<a:srgbClr val=\"FFFFFF\"><a:alpha val=\"\(a * 1000)\"/></a:srgbClr>" }

    /// Главный цвет пункта
    func hue(_ i: Int) -> String {
        if glow { return white }
        if lifted(i) { return scheme(i, "<a:lumMod val=\"60000\"/><a:lumOff val=\"40000\"/>") }
        let k = step(i)
        return scheme(i, k < 0.999 ? "<a:lumMod val=\"\(Int(k * 100000))\"/>" : "")
    }
    /// Текст поверх главного цвета
    func on(_ i: Int) -> String {
        if glow { return scheme(i, "<a:lumMod val=\"50000\"/>") }
        return light(i) > (look.palette.isEmpty ? 0.66 : 0.56) ? "<a:srgbClr val=\"1F1F1F\"/>" : white
    }
    /// Тот же цвет для значка-картинки
    func onPaint(_ i: Int) -> RGBA {
        if glow { let x = paint(number(i)); return RGBA(r: x.r * 0.5, g: x.g * 0.5, b: x.b * 0.5) }
        return light(i) > (look.palette.isEmpty ? 0.66 : 0.56) ? RGBA(r: 0.12, g: 0.12, b: 0.12) : .white
    }
    /// Бледная подложка
    func pale(_ i: Int) -> String {
        if glow { return Board.pure(18) }
        if look.card == .flat { return night ? Board.pure(12) : "<a:schemeClr val=\"bg1\"><a:lumMod val=\"95000\"/></a:schemeClr>" }
        if night { return scheme(i, "<a:alpha val=\"28000\"/>") }
        return scheme(i, "<a:lumMod val=\"20000\"/><a:lumOff val=\"80000\"/>")
    }
    /// Цветной текст прямо на фоне: крупные номера, даты
    func mark(_ i: Int) -> String {
        if glow { return white }
        if night { return bold ? hue(i) : white }
        return light(i) > 0.62 ? scheme(i, "<a:lumMod val=\"60000\"/>") : hue(i)
    }

    /// Карточка в нынешнем стиле
    @discardableResult
    func card(_ i: Int, _ f: Frame, _ text: [XNode] = [], anchor: String = "ctr", pad: Double = 0, back: Bool = false) -> XNode {
        let r = look.radius * u, adj = "<a:gd name=\"adj\" fmla=\"val \(Int(min(0.5, r / max(1, min(f.w, f.h))) * 100000))\"/>", prst = look.radius > 0 ? "roundRect" : "rect", a = look.radius > 0 ? adj : ""
        switch look.card {
        case .soft, .flat: return shape(prst, f, pale(i), adj: a, text, anchor: anchor, pad: pad, back: back)
        case .solid: return shape(prst, f, hue(i), adj: a, text, anchor: anchor, pad: pad, back: back)
        case .line: return shape(prst, f, nil, line: hue(i), wide: 1.5, adj: a, text, anchor: anchor, pad: pad, back: back)
        case .white: return shape(prst, f, white, adj: a, text, anchor: anchor, pad: pad, back: back, shadow: true)
        case .glass: return shape(prst, f, Board.pure(look.ground == .grad ? 16 : 9), line: Board.pure(look.ground == .grad ? 45 : 20), wide: 0.75, adj: a, text, anchor: anchor, pad: pad, back: back)
        }
    }
    /// Текст на карточке и цветная пометка на ней
    func inkOn(_ i: Int) -> String { look.card == .solid ? on(i) : ink }
    func spot(_ i: Int) -> String { look.card == .solid ? on(i) : mark(i) }

    /// Кружок со значком, а если значка по смыслу нет — с номером. plain — на закрашенной карточке: цвета меняются местами
    func badge(_ i: Int, _ f: Frame, _ form: String? = nil, adj: String = "", plain: Bool = false) {
        let prst = form ?? look.marker
        if i < st.own.count, let k = st.own[i] { emblem(k, f, prst, plain ? Board.pure(22) : hue(i), look.card == .solid || night); return }
        let icon = st.iconic && i < st.marks.count ? st.marks[i] : nil, r = min(f.w, f.h)
        let fill = plain ? Board.pure(22) : hue(i)
        shape(prst, f, fill, adj: form == nil && prst == "roundRect" ? "<a:gd name=\"adj\" fmla=\"val 22000\"/>" : adj, icon == nil ? [line(Board.words(String(i + 1)), r * 0.42, on(i), "ctr", bold: true)] : [])
        if let s = icon { let k = r * 0.54; self.icon(s, Frame(x: f.x + (f.w - k) / 2, y: f.y + (f.h - k) / 2, w: k, h: k), onPaint(i)) }
    }

    /// Фон стиля. Если он тёмный, текст слайда становится белым
    func ground() {
        guard look.ground != .none, let cs = s.first("cSld") else { return }
        // Белый текст должен читаться на любом цвете: слишком светлый затемняется
        let n = look.palette.count, one = n == 0 ? accent : 0, two = n > 2 ? n - 1 : one, l1 = luma(paint(one)), l2 = luma(paint(two))
        func dim(_ k: Int, _ l: Double, _ to: Double) -> String { ink(k, l > to ? "<a:lumMod val=\"\(Int(max(0.1, to / l) * 100000))\"/>" : "") }
        var f = ""
        switch look.ground {
        case .none: return
        case .tint: f = Board.fill(ink(one, "<a:lumMod val=\"10000\"/><a:lumOff val=\"90000\"/>"))
        case .dark: f = Board.fill(dim(one, l1, 0.10))
        case .grad: f = "<a:gradFill rotWithShape=\"1\"><a:gsLst><a:gs pos=\"0\">\(dim(one, l1, 0.36))</a:gs><a:gs pos=\"100000\">\(dim(two, l2, two == one ? 0.16 : 0.26))</a:gs></a:gsLst><a:lin ang=\"\(look.angle * 60000)\" scaled=\"0\"/></a:gradFill>"
        }
        cs.remove("bg")
        cs.insert(XNode("p:bg", [], [XNode("p:bgPr", [], [XNode.make(f), XNode("a:effectLst")])]), before: ["spTree"])
        if st.complex, !st.plain { s["showMasterSp"] = "0" }
        guard night != st.dark else { return }
        for n in t.kids where n.local == "sp" {
            let ph = Ctx.ph(n)?["type"] ?? ""
            guard ["dt", "ftr", "sldNum"].contains(ph) || Editor.animID(n) == st.title || st.bodies.contains(Editor.animID(n)) || st.labels.contains(Editor.animID(n)) || st.simple.first?.bodies.contains(Editor.animID(n)) == true else { continue }
            repaint(n, ink)
        }
    }

    /// Заголовок стоит ниже места под содержимое (обложка): крупный текст лёг бы прямо на него
    var crossed: Bool { !st.title.isEmpty && (st.titleFrame.map { $0.y + $0.h * 0.5 > st.area.y } ?? false) }

    func repaint(_ n: XNode, _ color: String) {
        for p in n.first("txBody")?.all("p") ?? [] { for r in p.elements where ["r", "fld", "br"].contains(r.local) { Board.dress(r.first("rPr") ?? Board.look(r), nil, color, nil) } }
    }
    func raise(_ n: XNode) { t.kids.removeAll { $0 === n }; put(n, false) }
    /// Рисунок целиком, без обрезки
    func whole(_ x: Stuff.Pic, _ f: Frame) {
        guard let n = node(x.id) else { return }
        n.first("blipFill")?.remove("srcRect")
        if x.clear, x.l + x.t + x.r + x.b > 0.01 {
            // Пустые прозрачные поля обрезаются: размер считается по самому рисунку
            func v(_ d: Double) -> String { String(Int(d * 100000)) }
            n.first("blipFill")?.insert(XNode("a:srcRect", [(k: "l", v: v(x.l)), (k: "t", v: v(x.t)), (k: "r", v: v(x.r)), (k: "b", v: v(x.b))]), before: ["tile", "stretch"])
        }
        Editor.setFrame(n, f)
    }

    /// Волнистый край: доли ширины и высоты прямоугольника
    static func wave(_ up: Double, _ down: Double) -> String {
        func p(_ x: Double, _ y: Double) -> String { "<a:pt x=\"\(Int(x * 1000))\" y=\"\(Int(y * 1000))\"/>" }
        let curve = p(0.25, up) + p(0.35, up) + p(0.5, (up + down) / 2), more = p(0.65, down) + p(0.80, down) + p(1, up)
        return "<a:custGeom><a:avLst/><a:gdLst/><a:ahLst/><a:cxnLst/><a:rect l=\"0\" t=\"0\" r=\"r\" b=\"b\"/><a:pathLst><a:path w=\"1000\" h=\"1000\"><a:moveTo>\(p(0, down))</a:moveTo><a:cubicBezTo>\(curve)</a:cubicBezTo><a:cubicBezTo>\(more)</a:cubicBezTo><a:lnTo>\(p(1, 1))</a:lnTo><a:lnTo>\(p(0, 1))</a:lnTo><a:close/></a:path></a:pathLst></a:custGeom>"
    }
    /// Фигура со своим контуром
    func cut(_ geo: String, _ f: Frame, _ fill: String, back: Bool = true) {
        let n = shape("rect", f, fill, back: back), sp = n.first("spPr")
        sp?.remove("prstGeom")
        sp?.insert(XNode.make(geo), before: ["noFill", "solidFill", "gradFill", "blipFill", "pattFill", "ln", "effectLst", "extLst"])
    }
}
