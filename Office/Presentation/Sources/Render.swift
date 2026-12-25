// Рисование слайда. Один и тот же код рисует холст, миниатюры, показ и PDF.
import AppKit

/// Объект слайда с готовым положением. path — путь по kids от spTree; path[0] — номер объекта верхнего уровня
struct Item {
    let node: XNode
    let path: [Int]
    let frame: Frame
    let outer: CGAffineTransform      // повороты групп, в которые вложен объект
    let part: String
    var groupFill: Fill?
}

/// Где правится текст: фигура или ячейка таблицы
struct TextTarget: Equatable { var path: [Int]; var cell: Cell?
    struct Cell: Equatable { var row: Int; var col: Int }
}

struct TableLayout {
    struct Cell { let node: XNode; let row: Int, col: Int; let rect: CGRect; let style: TextStyle; let text: TextLayout?; let fill: Fill?; let insets: (l: Double, t: Double, r: Double, b: Double); let anchor: String; let borders: [String: LineStyle] }
    var cells: [Cell] = []
    var xs: [Double] = [], ys: [Double] = []
}

final class Renderer {
    let ctx: Ctx
    var editing = false                      // показывать подсказки пустых заполнителей
    var hidden: TextTarget?                  // этот текст сейчас набирается поверх холста
    var overrides: [Int: Frame] = [:]        // положение во время перетаскивания
    var slideNumber = 1
    var solid: Solid?                        // предпросмотр: этот объём вместо записанного в файле
    var replacement: CGImage?                // предпросмотр: этот рисунок вместо файла
    var opacity: Double?                     // предпросмотр: непрозрачность рисунка
    var marks: [SpellMark] = []              // подчёркнутые ошибки: рисуются вместе со своим объектом
    var shadeless = false                    // без тени объекта: для накладки поверх видео
    var softless = false                     // без мягких краёв: их у видео даёт маска
    var textless = false                     // без текста: он рисуется отдельно, чётким
    var textOnly = false                     // только текст, без самой фигуры
    var absent = Set<Int>()                  // объекты верхнего уровня, которых сейчас нет: анимация их ещё не показала
    var fine = 1.0                           // наименьшая чёткость перспективы: для PDF больше
    var hollow = Set<String>()               // видео, которые сейчас играют: их заставка не рисуется
    /// Слайд по частям: фон с образцом отдельно от содержимого, для переходов
    enum Layer { case all, back, front }
    var layer = Layer.all
    var skip: Int?                           // рисунок, который сейчас обрезают: его рисует холст

    init(_ ctx: Ctx, number: Int) { self.ctx = ctx; slideNumber = number }

    // Раскладка текста — самая дорогая часть; деревья неизменяемы, поэтому узел — надёжный ключ
    private struct Key: Hashable { let id: ObjectIdentifier; let w: Int; let n: Int }
    private static var cache: [Key: (XNode, XNode, TextLayout)] = [:]
    static func flush() { cache = [:]; tables = [:]; flushSolid(); flushEffects() }
    private static var tables: [ObjectIdentifier: (XNode, XNode, TableLayout)] = [:]

    private func layout(_ body: XNode, _ st: TextStyle, _ w: Double, columns: Int = 1, gap: Double = 0, height: Double = 0) -> TextLayout {
        let k = Key(id: ObjectIdentifier(body), w: Int(w * 100) * 8 + columns, n: slideNumber)
        if let c = Renderer.cache[k], c.0 === body, c.1 === ctx.slide { return c.2 }
        if Renderer.cache.count > 1500 { Renderer.cache = [:] }
        let l = TextLayout(st.string(body, slideNumber: slideNumber), width: w, columns: columns, gap: gap, height: height)
        Renderer.cache[k] = (body, ctx.slide, l)
        return l
    }

    // MARK: Состав слайда

    func items() -> [Item] {
        guard let t = ctx.slide.at("cSld/spTree") else { return [] }
        return items(t, ctx.part, all: true, live: true)
    }

    private func items(_ tree: XNode, _ part: String, all: Bool, live: Bool = false) -> [Item] {
        var out: [Item] = []
        func visit(_ n: XNode, _ path: [Int], _ map: (Frame) -> Frame, _ outer: CGAffineTransform, _ gf: Fill?) {
            switch n.local {
            case "sp", "pic", "cxnSp", "graphicFrame":
                if n.elements.first?.first("cNvPr")?.flag("hidden") == true { return }
                if !all, Ctx.ph(n) != nil { return }
                guard var f = ctx.frame(n, part).map(map) else { return }
                if path.count == 1, live, let o = overrides[path[0]] { f = o }
                out.append(Item(node: n, path: path, frame: f, outer: outer, part: part, groupFill: gf))
            case "grpSp":
                guard let raw = Frame(n.at("grpSpPr/xfrm")) else { return }
                var f = map(raw)
                if path.count == 1, live, let o = overrides[path[0]] { f = o }
                let x = n.at("grpSpPr/xfrm")
                let cx = (x?.first("chOff")?.dbl("x") ?? raw.x * 12700) / 12700, cy = (x?.first("chOff")?.dbl("y") ?? raw.y * 12700) / 12700
                let cw = (x?.first("chExt")?.dbl("cx") ?? raw.w * 12700) / 12700, ch = (x?.first("chExt")?.dbl("cy") ?? raw.h * 12700) / 12700
                let sx = cw > 0 ? f.w / cw : 1, sy = ch > 0 ? f.h / ch : 1
                let m: (Frame) -> Frame = { c in
                    var r = c
                    r.x = f.x + (c.x - cx) * sx; r.y = f.y + (c.y - cy) * sy; r.w = c.w * sx; r.h = c.h * sy
                    return r
                }
                let t = f.transform(flip: true).concatenating(outer)
                let g = ctx.fill(in: n.first("grpSpPr"), part) ?? gf
                for (i, k) in n.kids.enumerated() { visit(k, path + [i], m, t, g) }
            case "contentPart":
                if n.elements.first?.first("cNvPr")?.flag("hidden") == true { return }
                guard Ink.drawing(ctx.deck, part, n) != nil, var f = Frame(n.first("xfrm")).map(map) else { return }
                if live, tree.kids[path[0]].local != "grpSp", let o = overrides[path[0]] { f = o }
                out.append(Item(node: n, path: path, frame: f, outer: outer, part: part, groupFill: gf))
            case "AlternateContent":
                // Рукописный рисунок рисуем сами: он чётче запасной картинки
                if let c = Ink.content(n), Ink.drawing(ctx.deck, part, c.node) != nil { visit(c.node, path + c.path, map, outer, gf); return }
                // Запасной вариант понятен всем программам; «новый» берём, только если запасного нет
                let shows: Set<String> = ["sp", "pic", "grpSp", "graphicFrame", "cxnSp"]
                for (i, b) in n.kids.enumerated().reversed() where ["Choice", "Fallback"].contains(b.local) && b.elements.contains(where: { shows.contains($0.local) }) {
                    for (j, k) in b.kids.enumerated() { visit(k, path + [i, j], map, outer, gf) }
                    return
                }
            default: break
            }
        }
        for (i, k) in tree.kids.enumerated() { visit(k, [i], { $0 }, .identity, nil) }
        return out
    }

    /// Рамка объекта верхнего уровня
    func topFrame(_ i: Int) -> Frame? {
        guard let t = ctx.slide.at("cSld/spTree"), i < t.kids.count else { return nil }
        if let o = overrides[i] { return o }
        let n = t.kids[i]
        if let c = Ink.content(n)?.node, let f = Frame(c.first("xfrm")) { return f }
        if n.local == "AlternateContent" { return items().first(where: { $0.path[0] == i })?.frame }
        return ctx.frame(n, ctx.part)
    }

    // MARK: Рисование

    /// Контекст уже настроен: единица — пункт слайда, ось y вниз
    func draw(_ cg: CGContext, _ size: CGSize) {
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: cg, flipped: true)
        cg.saveGState()
        let full = CGRect(origin: .zero, size: size)
        if layer != .front {
            cg.addRect(full)
            cg.saveGState(); cg.clip()
            cg.setFillColor(NSColor.white.cgColor); cg.fill(full)       // под полупрозрачным фоном — белый лист
            paint(cg, ctx.background(), CGPath(rect: full, transform: nil), full)
            cg.restoreGState()
        }
        cg.beginPath()
        if layer != .front, ctx.slide.flag("showMasterSp") != false {
            // Макет в режиме образца виден вместе с украшениями самого образца
            if ctx.slide.local == "sldLayout", let m = ctx.master?.at("cSld/spTree"), let p = ctx.masterPart { for i in items(m, p, all: false) { draw(cg, i) } }
            if ctx.slide.local == "sld", ctx.layout?.flag("showMasterSp") != false, let m = ctx.master?.at("cSld/spTree"), let p = ctx.masterPart {
                for i in items(m, p, all: false) { draw(cg, i) }
            }
            if ctx.slide.local == "sld", let l = ctx.layout?.at("cSld/spTree"), let p = ctx.layoutPart { for i in items(l, p, all: false) { draw(cg, i) } }
        }
        for i in layer == .back ? [] : items() where i.path[0] != skip && !absent.contains(i.path[0]) {
            draw(cg, i)
            if !marks.isEmpty { Renderer.draw(marks.filter { $0.path == i.path }, cg) }
        }
        cg.restoreGState()
        NSGraphicsContext.restoreGraphicsState()
    }

    func draw(_ cg: CGContext, _ it: Item) {
        cg.saveGState()
        defer { cg.restoreGState() }
        cg.concatenate(it.outer)
        if it.node.local == "graphicFrame" { drawGraphic(cg, it); return }
        if it.node.local == "contentPart" { drawInk(cg, it); return }
        if textOnly { if let b = it.node.first("txBody") { drawText(cg, it, b, outline(it)) }; return }
        // Пока в фигуре набирают текст, она показана прямо, как в PowerPoint
        let typing = hidden != nil && hidden?.path == it.path && it.part == ctx.part
        let own = typing ? nil : (solid ?? Solid(it.node.first("spPr"))).flatMap { $0.isFlat ? nil : $0 }, fx = it.node.at("spPr/effectLst")
        let soft = softless ? 0 : (fx?.first("softEdge")?.dbl("rad") ?? 0) / 12700, mirror = shadeless ? nil : fx?.first("reflection")
        if !typing, soft > 0.05 || mirror != nil, drawSpecial(cg, it, soft: soft, mirror: mirror, own) { return }
        if let s = own { shadow(cg, it) { drawSolid(cg, it, s) } } else { drawFlat(cg, it) }
    }

    /// Контур фигуры в её собственных координатах
    func outline(_ it: Item) -> Geo {
        let own = ctx.chain(it.node, it.part).first(where: { $0.node.at("spPr/prstGeom") != nil || $0.node.at("spPr/custGeom") != nil })
        return Geometry.of(own?.node.first("spPr") ?? it.node.first("spPr"), it.frame.w, it.frame.h)
    }

    /// Объект без объёма. shaded: false — тень рисует тот, кто вызвал
    func drawFlat(_ cg: CGContext, _ it: Item, shaded: Bool = true) {
        let f = it.frame
        func cast(_ body: () -> Void) { if shaded { shadow(cg, it, body) } else { body() } }
        do {
            cg.saveGState()
            cg.concatenate(f.transform(flip: true))
            cg.translateBy(x: f.x, y: f.y)
            let spPr = it.node.first("spPr")
            let geo = outline(it)
            let line = ctx.shapeLine(it.node, it.part)
            let fill: Fill
            if !hollow.isEmpty, it.node.local == "pic", hollow.contains(it.node.at("nvPicPr/cNvPr")?["id"] ?? "") { fill = .empty }
            else if it.node.local == "pic", let b = it.node.first("blipFill") { fill = .picture(b, part: it.part) }
            else { fill = it.node.local == "cxnSp" ? .empty : ctx.shapeFill(it.node, it.part, group: it.groupFill) }
            cast {
                let box = CGRect(x: 0, y: 0, width: f.w, height: f.h)
                // Заливка рисунка лежит под ним и видна в прозрачных местах
                if it.node.local == "pic", let under = ctx.fill(in: spPr, it.part) { for p in geo.parts where p.fill { paint(cg, under, p.path, box) } }
                for p in geo.parts where p.fill { paint(cg, tone(fill, p.shade), p.path, box) }
                if let l = line { for p in geo.parts where p.stroke { stroke(cg, l, p.path) } }
            }
            cg.restoreGState()
            if !textless, let tb = it.node.first("txBody") {
                // У надписи без заливки и контура тень отбрасывают сами буквы
                if case .empty = fill, line == nil { cast { drawText(cg, it, tb, geo) } } else { drawText(cg, it, tb, geo) }
            }
            if editing, it.node.at("nvPicPr/nvPr/videoFile") != nil {   // видео: значок поверх заставки
                let c = P(f.x + f.w / 2, f.y + f.h / 2), r = min(f.w, f.h) * 0.09
                cg.setFillColor(NSColor.black.withAlphaComponent(0.5).cgColor)
                cg.fillEllipse(in: R(Double(c.x) - r, Double(c.y) - r, 2 * r, 2 * r))
                cg.setFillColor(NSColor.white.cgColor)
                cg.beginPath()
                cg.addLines(between: [P(Double(c.x) - r * 0.35, Double(c.y) - r * 0.5), P(Double(c.x) + r * 0.6, Double(c.y)), P(Double(c.x) - r * 0.35, Double(c.y) + r * 0.5)])
                cg.closePath(); cg.fillPath()
            }
        }
    }

    private func tone(_ f: Fill, _ s: Double) -> Fill {
        guard s != 0, case .solid(let c) = f else { return f }
        let t = s > 0 ? 1.0 : 0.0, k = abs(s)
        return .solid(RGBA(r: c.r + (t - c.r) * k, g: c.g + (t - c.g) * k, b: c.b + (t - c.b) * k, a: c.a))
    }

    func shadow(_ cg: CGContext, _ it: Item, _ body: () -> Void) {
        guard !shadeless, let s = it.node.at("spPr/effectLst/outerShdw"), let c = ctx.color(in: s) else { body(); return }
        let m = cg.ctm, k = Double((m.a * m.a + m.b * m.b).squareRoot())
        let d = (s.dbl("dist") ?? 0) / 12700, a = (s.dbl("dir") ?? 0) / 60000 * .pi / 180
        cg.setShadow(offset: CGSize(width: d * cos(a) * k, height: -d * sin(a) * k), blur: CGFloat((s.dbl("blurRad") ?? 0) / 12700 * k), color: c.cg)
        cg.beginTransparencyLayer(auxiliaryInfo: nil)
        body()
        cg.endTransparencyLayer()
    }

    private static func blend(_ st: [(pos: Double, color: RGBA)], _ t: Double) -> RGBA {
        guard let a = st.last(where: { $0.pos <= t }) else { return st[0].color }
        guard let b = st.first(where: { $0.pos > t }) else { return a.color }
        let k = (t - a.pos) / (b.pos - a.pos), x = a.color, y = b.color
        return RGBA(r: x.r + (y.r - x.r) * k, g: x.g + (y.g - x.g) * k, b: x.b + (y.b - x.b) * k, a: x.a + (y.a - x.a) * k)
    }

    private func paint(_ cg: CGContext, _ fill: Fill, _ path: CGPath, _ box: CGRect) {
        guard !path.isEmpty else { return }
        if case .empty = fill { return }
        cg.saveGState()
        defer { cg.restoreGState() }
        cg.beginPath()
        cg.addPath(path)
        switch fill {
        case .empty: break
        case .solid(let c): cg.setFillColor(c.cg); cg.fillPath()
        case .gradient(let st, let angle, let kind):
            cg.clip()
            let sp = CGColorSpace(name: CGColorSpace.sRGB)!
            guard let g = CGGradient(colorsSpace: sp, colors: st.map { $0.color.cg } as CFArray, locations: st.map { CGFloat($0.pos) }) else { return }
            let c = CGPoint(x: box.midX, y: box.midY)
            // У круга и овала последний цвет приходится на край, а не на угол рамки; ход цвета снят с PowerPoint
            let round = kind == .shape && !path.contains(CGPoint(x: box.minX + box.width * 0.08, y: box.minY + box.height * 0.08)) && !path.contains(CGPoint(x: box.maxX - box.width * 0.08, y: box.maxY - box.height * 0.08))
            if round, box.width > 0, box.height > 0 {
                let n = 32
                let colors = (0...n).map { i -> CGColor in Renderer.blend(st, 0.9 * pow(Double(i) / Double(n), 1.63)).cg }
                guard let o = CGGradient(colorsSpace: sp, colors: colors as CFArray, locations: (0...n).map { CGFloat($0) / CGFloat(n) }) else { return }
                cg.translateBy(x: c.x, y: c.y); cg.scaleBy(x: box.width / 2, y: box.height / 2)
                cg.drawRadialGradient(o, startCenter: .zero, startRadius: 0, endCenter: .zero, endRadius: 1, options: [.drawsAfterEndLocation])
            } else if kind != .line {
                let r = (box.width * box.width + box.height * box.height).squareRoot() / 2
                cg.drawRadialGradient(g, startCenter: c, startRadius: 0, endCenter: c, endRadius: r, options: [.drawsAfterEndLocation])
            } else {
                let a = angle * .pi / 180, dx = cos(a), dy = sin(a)
                let l = (abs(Double(box.width) * dx) + abs(Double(box.height) * dy)) / 2
                cg.drawLinearGradient(g, start: P(Double(c.x) - dx * l, Double(c.y) - dy * l), end: P(Double(c.x) + dx * l, Double(c.y) + dy * l),
                                      options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
            }
        case .picture(let n, let part):
            cg.clip()
            picture(cg, n, part, box)
        }
    }

    /// Рисунок целиком, без обрезки (для режима обрезки)
    func wholePicture(_ cg: CGContext, _ blipFill: XNode, _ box: CGRect) {
        let n = blipFill.copy()
        n.remove("srcRect")
        picture(cg, n, ctx.part, box)
    }

    private func picture(_ cg: CGContext, _ n: XNode, _ part: String, _ box: CGRect) {
        let blip = n.first("blip")
        // Обычная картинка, а если её нет — векторная: SVG лежит в расширении blip, иногда без запасной копии PNG
        let ids = [blip?.rAttr("embed"), blip?.first("extLst")?.descend("svgBlip")?.rAttr("embed")].compactMap { $0 }
        // Рисунок без ссылки на файл: PowerPoint его не показывает, и мы тоже
        guard replacement != nil || !ids.filter({ !$0.isEmpty }).isEmpty else { return }
        let files = ids.compactMap { ctx.deck.rel(part, id: $0) }.filter { !$0.external }
        let own = files.compactMap { ctx.deck.blob($0.target) }.first(where: { $0.image != nil })
        var img = replacement ?? own?.image
        if replacement == nil, let i = img, let o = own { img = Look.read(blip, ctx).paint(i, key: "\(o.crc) \(o.size)") }
        let vec = img == nil ? files.compactMap { ctx.deck.blob($0.target)?.vector }.first : nil
        guard img != nil || vec != nil else {
            // Картинка недоступна (WMF или ссылка): серое поле, в файле она остаётся как есть
            cg.setFillColor(NSColor(white: 0.88, alpha: 1).cgColor); cg.fill(box)
            if editing {
                if box.height > 20 { label(files.first.map { ($0.target as NSString).pathExtension.uppercased() } ?? "?", box) }
            }
            return
        }
        let s = n.first("srcRect")
        let l = (s?.dbl("l") ?? 0) / 100000, t = (s?.dbl("t") ?? 0) / 100000, r = (s?.dbl("r") ?? 0) / 100000, b = (s?.dbl("b") ?? 0) / 100000
        let fr = n.at("stretch/fillRect")
        let il = (fr?.dbl("l") ?? 0) / 100000, itp = (fr?.dbl("t") ?? 0) / 100000, ir = (fr?.dbl("r") ?? 0) / 100000, ib = (fr?.dbl("b") ?? 0) / 100000
        let bw = Double(box.width), bh = Double(box.height)
        let area = R(Double(box.minX) + bw * il, Double(box.minY) + bh * itp, bw * (1 - il - ir), bh * (1 - itp - ib))
        if let a = opacity ?? blip?.first("alphaModFix")?.dbl("amt").map({ $0 / 100000 }) { cg.setAlpha(CGFloat(a)) }
        cg.interpolationQuality = .high
        func put(_ q: CGRect) {
            guard let img = img else {
                vec?.draw(in: q, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
                return
            }
            cg.saveGState()
            cg.translateBy(x: q.minX, y: q.maxY); cg.scaleBy(x: 1, y: -1)
            cg.draw(img, in: CGRect(origin: .zero, size: q.size))
            cg.restoreGState()
        }
        if let tile = n.first("tile") {
            let nat = img.map { CGSize(width: Double($0.width) * 0.75, height: Double($0.height) * 0.75) } ?? vec?.size ?? .zero
            let w = Double(nat.width) * (tile.dbl("sx") ?? 100000) / 100000, h = Double(nat.height) * (tile.dbl("sy") ?? 100000) / 100000
            guard w > 2, h > 2 else { put(area); return }
            var y = Double(box.minY)
            while y < Double(box.maxY) { var x = Double(box.minX); while x < Double(box.maxX) { put(R(x, y, w, h)); x += w }; y += h }
            return
        }
        let kw = max(0.0001, 1 - l - r), kh = max(0.0001, 1 - t - b)
        let W = Double(area.width) / kw, H = Double(area.height) / kh
        put(R(Double(area.minX) - W * l, Double(area.minY) - H * t, W, H))
    }

    private func stroke(_ cg: CGContext, _ l: LineStyle, _ path: CGPath) {
        guard !path.isEmpty else { return }
        cg.saveGState()
        defer { cg.restoreGState() }
        let w = max(l.width, 0.25)
        cg.setStrokeColor(l.color.cg); cg.setFillColor(l.color.cg)
        cg.setLineWidth(CGFloat(w))
        cg.setLineCap(l.cap == "rnd" ? .round : (l.cap == "sq" ? .square : .butt))
        cg.setLineJoin(l.miter ? .miter : .round)
        let d: [String: [Double]] = ["dash": [4, 3], "sysDash": [3, 1], "dot": [1, 3], "sysDot": [1, 1], "lgDash": [8, 3], "dashDot": [4, 3, 1, 3], "sysDashDot": [3, 1, 1, 1], "lgDashDot": [8, 3, 1, 3], "lgDashDotDot": [8, 3, 1, 3, 1, 3], "sysDashDotDot": [3, 1, 1, 1, 1, 1]]
        if let p = d[l.dash] { cg.setLineDash(phase: 0, lengths: p.map { CGFloat($0 * w) }) }
        cg.beginPath(); cg.addPath(path)
        if let g = l.gradient {   // контур с градиентом, например линия, тающая к концам
            cg.saveGState()
            cg.replacePathWithStrokedPath()
            if let s = cg.path { paint(cg, g, s, s.boundingBoxOfPath) }
            cg.restoreGState()
            cg.beginPath()
        } else if l.double, w > 1.5 {      // двойная линия: середина вынимается
            cg.beginTransparencyLayer(auxiliaryInfo: nil)
            cg.beginPath(); cg.addPath(path); cg.strokePath()
            cg.setBlendMode(.clear)
            cg.setLineWidth(CGFloat(w / 3))
            cg.beginPath(); cg.addPath(path); cg.strokePath()
            cg.endTransparencyLayer()
        } else { cg.strokePath() }
        guard l.head != nil || l.tail != nil else { return }
        cg.setLineDash(phase: 0, lengths: [])
        // Точки концов и направления
        var pts: [CGPoint] = []
        path.applyWithBlock { e in
            let k = e.pointee
            switch k.type {
            case .moveToPoint, .addLineToPoint: pts.append(k.points[0])
            case .addQuadCurveToPoint: pts += [k.points[0], k.points[1]]
            case .addCurveToPoint: pts += [k.points[0], k.points[1], k.points[2]]
            default: break
            }
        }
        guard pts.count > 1 else { return }
        func tip(_ kind: String, _ p: CGPoint, _ from: CGPoint) {
            let a = atan2(Double(p.y - from.y), Double(p.x - from.x)), s = max(w, 2) * 3
            cg.saveGState()
            cg.translateBy(x: p.x, y: p.y); cg.rotate(by: CGFloat(a))
            cg.beginPath()
            switch kind {
            case "oval": cg.addEllipse(in: R(-s / 2, -s / 2, s, s)); cg.fillPath()
            case "diamond": cg.addLines(between: [P(-s / 2, 0), P(0, -s / 2), P(s / 2, 0), P(0, s / 2)]); cg.closePath(); cg.fillPath()
            case "arrow": cg.addLines(between: [P(-s, -s / 2), P(0, 0), P(-s, s / 2)]); cg.strokePath()
            case "stealth": cg.addLines(between: [P(0, 0), P(-s, -s / 2), P(-s * 0.6, 0), P(-s, s / 2)]); cg.closePath(); cg.fillPath()
            default: cg.addLines(between: [P(w / 2, 0), P(-s, -s / 2), P(-s, s / 2)]); cg.closePath(); cg.fillPath()
            }
            cg.restoreGState()
        }
        if let h = l.head, let q = pts.dropFirst().first(where: { $0 != pts[0] }) { tip(h, pts[0], q) }
        if let t = l.tail, let q = pts.dropLast().last(where: { $0 != pts[pts.count - 1] }) { tip(t, pts[pts.count - 1], q) }
    }

    private func label(_ s: String, _ r: CGRect, _ color: NSColor = NSColor(white: 0.4, alpha: 1)) {
        let ps = NSMutableParagraphStyle(); ps.alignment = .center
        let a = NSAttributedString(string: s, attributes: [.font: NSFont.systemFont(ofSize: 14), .foregroundColor: color, .paragraphStyle: ps])
        let h = a.size().height
        a.draw(in: CGRect(x: r.minX, y: r.midY - h / 2, width: r.width, height: h + 2))
    }

    // MARK: Текст

    /// Область текста без полей и сами параметры: общие для рисования и для набора
    struct TextBox { var area: CGRect; var width: Double; var anchor: String; var wrap: Bool; var vertical: Double; var columns: Int; var gap: Double; let style: TextStyle; let body: XNode }

    func textBox(_ it: Item, _ body: XNode, _ geo: Geo? = nil) -> TextBox {
        let st = TextStyle(ctx, shape: it.node, part: it.part), f = it.frame
        let gsrc = ctx.chain(it.node, it.part).first(where: { $0.node.at("spPr/prstGeom") != nil || $0.node.at("spPr/custGeom") != nil })?.node.first("spPr")
        let g = geo ?? Geometry.of(gsrc, f.w, f.h)
        let l = st.inset("lIns", 91440), t = st.inset("tIns", 45720), r = st.inset("rIns", 91440), b = st.inset("bIns", 45720)
        var a = R(f.x + Double(g.text.minX) + l, f.y + Double(g.text.minY) + t, Double(g.text.width) - l - r, Double(g.text.height) - t - b)
        if a.width < 1 { a = R(Double(a.midX) - 0.5, Double(a.minY), 1, Double(a.height)) }
        let vert = st.body("vert") ?? "horz"
        let turn: Double = vert == "vert270" ? -90 : (vert == "horz" ? 0 : 90)
        if turn != 0 { a = R(Double(a.midX - a.height / 2), Double(a.midY - a.width / 2), Double(a.height), Double(a.width)) }
        return TextBox(area: a, width: Double(a.width), anchor: st.body("anchor") ?? "t", wrap: st.body("wrap") != "none", vertical: turn,
                       columns: max(1, Int(st.body("numCol") ?? "1") ?? 1), gap: (Double(st.body("spcCol") ?? "0") ?? 0) / 12700, style: st, body: body)
    }

    /// Место и ширина раскладки при известной высоте текста
    static func place(_ b: TextBox, natural: Double, height: Double) -> CGRect {
        var x = Double(b.area.minX), w = b.width
        if !b.wrap {
            let al = b.style.paragraphStyle(b.body.first("p")?.first("pPr"), size: 18).0.alignment
            w = natural
            if al == .center { x = Double(b.area.midX) - w / 2 } else if al == .right { x = Double(b.area.maxX) - w }
        }
        var y = Double(b.area.minY)
        if b.anchor == "ctr" { y = Double(b.area.midY) - height / 2 } else if b.anchor == "b" { y = Double(b.area.maxY) - height }
        return R(x, y, w, height)
    }

    func measure(_ b: TextBox) -> (TextLayout, CGRect) {
        var w = b.width
        if !b.wrap { w = Double(b.style.string(b.body, slideNumber: slideNumber).boundingRect(with: NSSize(width: 1e6, height: 1e6), options: [.usesLineFragmentOrigin, .usesFontLeading]).width.rounded(.up)) + 2 }
        let l = layout(b.body, b.style, w, columns: b.columns, gap: b.gap, height: Double(b.area.height))
        return (l, Renderer.place(b, natural: w, height: l.height))
    }

    func drawText(_ cg: CGContext, _ it: Item, _ body: XNode, _ geo: Geo) {
        if let h = hidden, h.cell == nil, h.path == it.path, it.part == ctx.part { return }
        let empty = body.all("p").allSatisfy { p in !p.elements.contains { !["pPr", "endParaRPr"].contains($0.local) } }
        var src = body
        if empty {
            guard editing, it.part == ctx.part, let ph = Ctx.ph(it.node) else { return }
            src = XNode("p:txBody", [], [XNode("a:p", [], [XNode("a:r", [], [XNode("a:t", [], [.textNode(Renderer.prompt(ph, ctx, it))])])])])
        }
        let b = textBox(it, src, geo)
        cg.saveGState()
        cg.concatenate(Frame(x: it.frame.x, y: it.frame.y, w: it.frame.w, h: it.frame.h, rot: it.frame.rot + (it.frame.flipV ? 180 : 0)).transform(flip: false))
        if b.vertical != 0 {
            cg.translateBy(x: b.area.midX, y: b.area.midY); cg.rotate(by: CGFloat(b.vertical * .pi / 180)); cg.translateBy(x: -b.area.midX, y: -b.area.midY)
        }
        if empty { cg.setAlpha(0.45) }
        let l: TextLayout, r: CGRect
        if empty {
            l = TextLayout(b.style.string(src), width: b.width)
            r = Renderer.place(b, natural: b.width, height: l.height)
        } else { let m = measure(b); l = m.0; r = m.1 }
        l.draw(at: r.origin)
        cg.restoreGState()
    }

    static func prompt(_ ph: XNode, _ ctx: Ctx, _ it: Item) -> String {
        let ch = ctx.chain(it.node, it.part)
        if ch.count > 1, Ctx.ph(ch[1].node)?.flag("hasCustomPrompt") == true, let p = ch[1].node.first("txBody")?.first("p") { return p.innerText }
        switch ph["type"] ?? "obj" {
        case "title", "ctrTitle": return T("Заголовок слайда")
        case "subTitle": return T("Подзаголовок слайда")
        case "pic": return T("Вставка рисунка")
        default: return T("Текст слайда")
        }
    }

    // MARK: Таблицы, SmartArt, диаграммы

    private func drawGraphic(_ cg: CGContext, _ it: Item) {
        let f = it.frame, data = it.node.at("graphic/graphicData")
        if let t = data?.first("tbl") { drawTable(cg, it, t); return }
        let box = f.rect
        if let ids = data?.first("relIds"), let d = smartArt(ids, it.part), let tree = d.tree.first("spTree") {
            for i in items(tree, d.part, all: true) {
                let g = Frame(x: i.frame.x + f.x, y: i.frame.y + f.y, w: i.frame.w, h: i.frame.h, rot: i.frame.rot, flipH: i.frame.flipH, flipV: i.frame.flipV)
                draw(cg, Item(node: i.node, path: i.path, frame: g, outer: i.outer, part: d.part, groupFill: i.groupFill))
            }
            return
        }
        if let c = data?.first("chart"), let r = ctx.deck.rel(it.part, id: c.rAttr("id")), let t = ctx.deck.tree(r.target), Chart(ctx, t, r.target).draw(cg, box) { return }
        // Внедрённый объект (OLE): внутри лежит его картинка
        if let pic = data?.descend("pic"), let b = pic.first("blipFill") { picture(cg, b, it.part, box); return }
        guard editing else { return }
        cg.setFillColor(NSColor(white: 0.93, alpha: 1).cgColor); cg.fill(box)
        cg.setStrokeColor(NSColor(white: 0.7, alpha: 1).cgColor); cg.setLineWidth(1); cg.stroke(box)
        let uri = data?["uri"] ?? ""
        label(uri.contains("chart") ? T("Диаграмма (сохранится без изменений)") : (uri.contains("diagram") ? T("SmartArt (сохранится без изменений)") : T("Объект (сохранится без изменений)")), box)
    }

    private func smartArt(_ ids: XNode, _ part: String) -> (tree: XNode, part: String)? {
        guard let dm = ctx.deck.rel(part, id: ids.rAttr("dm")), let t = ctx.deck.tree(dm.target) else { return nil }
        var id: String?
        t.first("extLst")?.walk { if $0.local == "dataModelExt" { id = $0["relId"] } }
        guard let r = ctx.deck.rel(part, id: id), let d = ctx.deck.tree(r.target) else { return nil }
        return (d, r.target)
    }

    func table(_ it: Item) -> TableLayout? {
        guard let tbl = it.node.at("graphic/graphicData/tbl") else { return nil }
        let id = ObjectIdentifier(tbl)
        if let c = Renderer.tables[id], c.0 === tbl, c.1 === ctx.slide, overrides.isEmpty { return c.2 }
        let cols = (tbl.first("tblGrid")?.all("gridCol") ?? []).map { max(1, ($0.dbl("w") ?? 0) / 12700) }
        let rows = tbl.all("tr")
        guard !cols.isEmpty, !rows.isEmpty else { return nil }
        let sum = cols.reduce(0, +), rowSum = rows.reduce(0) { $0 + ($1.dbl("h") ?? 0) / 12700 }
        // Во время растягивания таблица подстраивается под рамку; в покое размеры берутся из сетки
        let live = !overrides.isEmpty && it.path.count == 1 && overrides[it.path[0]] != nil
        let kx = live && sum > 0 ? it.frame.w / sum : 1, ky = live && rowSum > 0 ? max(1, it.frame.h / rowSum) : 1
        var xs = [0.0]
        for c in cols { xs.append(xs.last! + c * kx) }
        let look = TableStyle(ctx, tbl)
        struct Raw { let tc: XNode; let r: Int, c: Int, rs: Int, cs: Int; let st: TextStyle; let tl: TextLayout?; let ins: (l: Double, t: Double, r: Double, b: Double); let look: TableStyle.Look }
        var raws: [Raw] = [], hs = rows.map { max(1, ($0.dbl("h") ?? 0) / 12700 * ky) }
        for (r, tr) in rows.enumerated() {
            for (c, tc) in tr.all("tc").enumerated() where c < cols.count {
                if tc.flag("hMerge") == true || tc.flag("vMerge") == true { continue }
                let cs = min(tc.int("gridSpan") ?? 1, cols.count - c), rs = min(tc.int("rowSpan") ?? 1, rows.count - r)
                let pr = tc.first("tcPr")
                func m(_ k: String, _ d: Double) -> Double { (pr?.dbl(k) ?? d) / 12700 }
                let ins = (l: m("marL", 91440), t: m("marT", 45720), r: m("marR", 91440), b: m("marB", 45720))
                let lk = look.look(r, c, rows.count, cols.count)
                let body = tc.first("txBody") ?? XNode("a:txBody", [], [XNode("a:p")])
                let st = TextStyle(ctx, cell: body, color: lk.color, bold: lk.bold)
                let w = xs[c + max(1, cs)] - xs[c] - ins.l - ins.r
                let tl = layout(body, st, max(1, w))
                if rs == 1 { hs[r] = max(hs[r], tl.height + ins.t + ins.b) }
                raws.append(Raw(tc: tc, r: r, c: c, rs: max(1, rs), cs: max(1, cs), st: st, tl: tl, ins: ins, look: lk))
            }
        }
        var ys = [0.0]
        for h in hs { ys.append(ys.last! + h) }
        var out = TableLayout()
        out.xs = xs; out.ys = ys
        for w in raws {
            let rect = R(it.frame.x + xs[w.c], it.frame.y + ys[w.r], xs[w.c + w.cs] - xs[w.c], ys[w.r + w.rs] - ys[w.r])
            let pr = w.tc.first("tcPr")
            var bs = w.look.borders
            for k in ["lnL", "lnR", "lnT", "lnB"] { if let n = pr?.first(k) { bs[k] = ctx.line([n]) } }
            out.cells.append(.init(node: w.tc, row: w.r, col: w.c, rect: rect, style: w.st, text: w.tl, fill: ctx.fill(in: pr, it.part) ?? w.look.fill, insets: w.ins, anchor: pr?["anchor"] ?? "t", borders: bs))
        }
        if overrides.isEmpty {
            if Renderer.tables.count > 300 { Renderer.tables = [:] }
            Renderer.tables[id] = (tbl, ctx.slide, out)
        }
        return out
    }

    static func cellTextRect(_ c: TableLayout.Cell, height: Double) -> CGRect {
        let i = c.insets
        let top = Double(c.rect.minY) + i.t, h = Double(c.rect.height) - i.t - i.b
        let y = c.anchor == "ctr" ? top + (h - height) / 2 : (c.anchor == "b" ? top + h - height : top)
        return R(Double(c.rect.minX) + i.l, y, max(1, Double(c.rect.width) - i.l - i.r), height)
    }

    private func drawTable(_ cg: CGContext, _ it: Item, _ t: XNode) {
        guard let tl = table(it) else { return }
        for c in tl.cells { if let f = c.fill { paint(cg, f, CGPath(rect: c.rect, transform: nil), c.rect) } }
        for c in tl.cells {
            let r = c.rect
            for (k, a, b) in [("lnL", CGPoint(x: r.minX, y: r.minY), CGPoint(x: r.minX, y: r.maxY)), ("lnR", CGPoint(x: r.maxX, y: r.minY), CGPoint(x: r.maxX, y: r.maxY)),
                              ("lnT", CGPoint(x: r.minX, y: r.minY), CGPoint(x: r.maxX, y: r.minY)), ("lnB", CGPoint(x: r.minX, y: r.maxY), CGPoint(x: r.maxX, y: r.maxY))] {
                guard let l = c.borders[k] else { continue }
                let p = CGMutablePath(); p.move(to: a); p.addLine(to: b)
                stroke(cg, l, p)
            }
            if let h = hidden, h.path == it.path, h.cell == TextTarget.Cell(row: c.row, col: c.col) { continue }
            if let x = c.text { x.draw(at: Renderer.cellTextRect(c, height: x.height).origin) }
        }
    }

    // MARK: Попадание

    func hit(_ p: CGPoint, _ list: [Item], tol: CGFloat = 2) -> Item? {
        for it in list.reversed() {
            let f = it.frame
            let q = p.applying(it.outer.inverted()).applying(f.transform(flip: true).inverted())
            if it.node.local == "contentPart" { if hitInk(q, it, tol) { return it }; continue }
            let line = it.node.local == "cxnSp" || ["line", "straightConnector1"].contains(it.node.at("spPr/prstGeom")?["prst"] ?? "")
            if line {
                let geo = Geometry.of(it.node.first("spPr"), f.w, f.h)
                let l = CGPoint(x: q.x - f.x, y: q.y - f.y)
                if geo.parts.contains(where: { $0.path.copy(strokingWithWidth: 10, lineCap: .round, lineJoin: .round, miterLimit: 1).contains(l) }) { return it }
                continue
            }
            var box = f.rect
            if let t = table(it) { box.size.height = CGFloat(t.ys.last ?? f.h) }
            if box.insetBy(dx: -tol, dy: -tol).contains(q) {
                // Пустая фигура без заливки ловит щелчок только у рамки или по тексту, как в PowerPoint
                if it.node.local == "sp", Ctx.ph(it.node) == nil, case .empty = ctx.shapeFill(it.node, it.part, group: it.groupFill), it.node.at("txBody")?.innerText.isEmpty ?? true,
                   box.insetBy(dx: 5, dy: 5).contains(q) { continue }
                return it
            }
        }
        return nil
    }

    // MARK: В картинку

    static func image(_ deck: Deck, _ part: String, number: Int, width: Double, scale: Double = 2, hollow: Set<String> = [], layer: Layer = .all, absent: Set<Int> = []) -> NSImage? {
        let s = deck.size, h = width * Double(s.height / s.width)
        let pw = Int(width * scale), ph = Int(h * scale)
        guard pw > 0, ph > 0, let cg = CGContext(data: nil, width: pw, height: ph, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        let k = CGFloat(pw) / s.width
        cg.translateBy(x: 0, y: CGFloat(ph)); cg.scaleBy(x: k, y: -k)
        cg.clip(to: CGRect(origin: .zero, size: s))
        let r = Renderer(Ctx(deck, part), number: number)
        r.hollow = hollow
        r.layer = layer
        r.absent = absent
        r.draw(cg, s)
        return cg.makeImage().map { NSImage(cgImage: $0, size: NSSize(width: width, height: h)) }
    }

    static func pdf(_ deck: Deck) -> Data? {
        let out = NSMutableData()
        var box = CGRect(origin: .zero, size: deck.size)
        guard let c = CGDataConsumer(data: out as CFMutableData), let cg = CGContext(consumer: c, mediaBox: &box, nil) else { return nil }
        for (i, s) in deck.slides.enumerated() where !deck.isHidden(s) {
            cg.beginPDFPage(nil)
            cg.translateBy(x: 0, y: box.height); cg.scaleBy(x: 1, y: -1)
            cg.clip(to: box)
            let r = Renderer(Ctx(deck, s), number: i + 1)
            r.fine = 3
            r.draw(cg, box.size)
            cg.endPDFPage()
        }
        cg.closePDF()
        return out as Data
    }
}

/// Стиль таблицы: заголовок, полосы, итоги
struct TableStyle {
    struct Look { var fill: Fill?; var color: RGBA?; var bold: Bool?; var borders: [String: LineStyle] = [:] }
    private let ctx: Ctx, pr: XNode?, style: XNode?, builtin: Bool

    init(_ ctx: Ctx, _ tbl: XNode) {
        self.ctx = ctx
        pr = tbl.first("tblPr")
        let id = pr?.first("tableStyleId")?.innerText.trimmingCharacters(in: .whitespacesAndNewlines)
        let list = ctx.deck.related(ctx.deck.presPart, "tableStyles").flatMap { ctx.deck.tree($0) }
        style = pr?.first("tableStyle") ?? list?.all("tblStyle").first(where: { $0["styleId"] == id })
        builtin = style == nil && id == "{5C22544A-7EE6-4342-B048-85BDC9FD1C3A}"
    }

    func look(_ r: Int, _ c: Int, _ rows: Int, _ cols: Int) -> Look {
        func on(_ k: String) -> Bool { pr?.flag(k) ?? false }
        var out = Look()
        let body = r - (on("firstRow") ? 1 : 0)
        if builtin {   // «Средний стиль 2 — акцент 1», стандартный для новых таблиц: PowerPoint не всегда кладёт его описание в файл
            let a = ctx.themeColor("accent1"), w = LineStyle(width: 1, color: ctx.themeColor("lt1"))
            func tint(_ x: Double) -> RGBA { a.linear { $0 * x + 1 - x } }
            out.fill = .solid(tint(on("bandRow") && body % 2 == 0 ? 0.4 : 0.2))
            out.color = ctx.themeColor("dk1")
            for k in ["lnL", "lnR", "lnT", "lnB"] { out.borders[k] = w }
            if (on("firstRow") && r == 0) || (on("lastRow") && r == rows - 1) || (on("firstCol") && c == 0) || (on("lastCol") && c == cols - 1) {
                out.fill = .solid(a); out.color = ctx.themeColor("lt1"); out.bold = true
                if r == 0 && on("firstRow") { out.borders["lnB"] = LineStyle(width: 3, color: ctx.themeColor("lt1")) }
            }
            return out
        }
        guard let s = style else {
            if pr?.first("tableStyleId") != nil { for k in ["lnL", "lnR", "lnT", "lnB"] { out.borders[k] = LineStyle(width: 0.5, color: ctx.themeColor("tx1")) } }
            return out
        }
        func apply(_ name: String, _ top: Bool, _ bottom: Bool, _ left: Bool, _ right: Bool) {
            guard let n = s.first(name) else { return }
            let tc = n.first("tcStyle"), tx = n.first("tcTxStyle")
            if let f = tc?.first("fill").flatMap({ ctx.fill(in: $0, ctx.part) }) { out.fill = f }
            else if let fr = tc?.first("fillRef"), let k = ctx.color(in: fr) { out.fill = .solid(k) }
            if let k = ctx.color(in: tx) ?? ctx.color(in: tx?.first("fontRef")) { out.color = k }
            if let b = tx?["b"] { out.bold = b == "on" }
            guard let b = tc?.first("tcBdr") else { return }
            func edge(_ k: String, _ outer: String, _ inner: String, _ isOuter: Bool) {
                guard let e = b.first(isOuter ? outer : inner) else { return }
                if let l = e.first("ln") { out.borders[k] = ctx.line([l]) }
                else if let lr = e.first("lnRef"), (lr.int("idx") ?? 0) > 0, let k2 = ctx.color(in: lr) { out.borders[k] = LineStyle(width: 0.75, color: k2) }
            }
            edge("lnT", "top", "insideH", top); edge("lnB", "bottom", "insideH", bottom)
            edge("lnL", "left", "insideV", left); edge("lnR", "right", "insideV", right)
        }
        let t = r == 0, b = r == rows - 1, l = c == 0, rr = c == cols - 1
        apply("wholeTbl", t, b, l, rr)
        if on("bandRow") { apply(body % 2 == 0 ? "band1H" : "band2H", true, true, l, rr) }
        if on("bandCol") { apply((c - (on("firstCol") ? 1 : 0)) % 2 == 0 ? "band1V" : "band2V", t, b, true, true) }
        if on("firstCol"), l { apply("firstCol", t, b, true, true) }
        if on("lastCol"), rr { apply("lastCol", t, b, true, true) }
        if on("firstRow"), t { apply("firstRow", true, true, l, rr) }
        if on("lastRow"), b { apply("lastRow", true, true, l, rr) }
        return out
    }
}
