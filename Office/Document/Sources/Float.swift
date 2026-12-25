// Рисунок как объект на листе: место, обтекание, поворот, слои. В тексте его нет — он записан у абзаца, к которому привязан,
// поэтому ни курсор, ни Delete на него не натыкаются. В файле это обычный wp:anchor, его понимает Word.
import AppKit

/// Рисунок, привязанный к абзацу. Запись не меняется: правка создаёт новую с тем же номером
final class FBox: NSObject {
    let uid: Int, node: XNode                          // w:r с wp:anchor внутри
    let table: TBox?                                   // таблица вместо рисунка: сама она одна, а место каждый раз новое
    let note: TBox?                                    // текст внутри фигуры: тоже один, что бы ни меняли у самой фигуры
    var isle: TBox? { table ?? note }
    lazy var look: NoteLook = NoteLook(node)
    var page: Int?                                     // «Оставаться на странице»: на какой
    lazy var place: Place = Place.read(node)
    private static var count = 0
    init(_ n: XNode, uid u: Int? = nil, page p: Int? = nil, note t: TBox? = nil) {
        if let x = u { uid = x } else { FBox.count += 1; uid = FBox.count }
        node = n; page = p; table = nil; note = t
    }
    init(_ t: TBox, _ at: Place, uid u: Int? = nil, page p: Int? = nil) {
        if let x = u { uid = x } else { FBox.count += 1; uid = FBox.count }
        node = XNode("w:tbl"); page = p; table = t; note = nil
        super.init()
        place = at
    }
    lazy var ink: Bool = table == nil && Ink.isInk(node)          // рисунок от руки
    lazy var chart: Bool = table == nil && Chart.link(node) != nil
    lazy var shape: Bool = table == nil && Figure.fits(node)      // фигура, которую программа рисует сама
    /// Картинка, которую можно править. Запасная картинка рисунка от руки сюда не относится
    var picture: XNode? { ink ? nil : node.descend("blip") }
    /// Стоит ли объект на листе, а не в строке
    static func fits(_ k: XNode) -> Bool { ["drawing", "AlternateContent"].contains(k.local) && k.descend("anchor") != nil }
}
/// Рисунки одного абзаца: лежат на знаке его конца
final class FList: NSObject { let list: [FBox]; init(_ l: [FBox]) { list = l } }

/// Обтекание, как его выбирает пользователь
enum Wrap: String, CaseIterable {
    case auto, around, shape, above, none, inline
    var title: String {
        switch self { case .auto: return "Автоматически"; case .around: return "Вокруг"; case .shape: return "По контуру"; case .above: return "Сверху и снизу"; case .none: return "Без обтекания"; case .inline: return "В тексте" }
    }
    var icon: String {
        switch self { case .auto: return "wand.and.stars"; case .around: return "rectangle.center.inset.filled"; case .shape: return "seal"; case .above: return "rectangle.arrowtriangle.2.outward"; case .none: return "square.on.square"; case .inline: return "textformat" }
    }
}

/// Всё, что записано в wp:anchor, в пунктах и градусах
struct Place: Equatable {
    var hRel = "column", hAlign: String?, x = 0.0, vRel = "paragraph", vAlign: String?, y = 0.0
    var w = 100.0, h = 100.0
    var kind = "square", side = "bothSides"            // wrapSquare, wrapTight, wrapThrough, wrapTopAndBottom, wrapNone
    var top = 0.0, bottom = 0.0, left = 9.0, right = 9.0
    var z = 0.0, behind = false, locked = false
    var angle = 0.0, flipH = false, flipV = false
    var poly: [CGPoint] = []                           // контур в долях рисунка

    /// Перемещается с текстом; иначе остаётся на странице
    var moves: Bool { ["paragraph", "line", "character"].contains(vRel) }
    var wrap: Wrap {
        switch kind { case "square": return side == "largest" ? .auto : .around; case "tight", "through": return .shape; case "topAndBottom": return .above; default: return .none }
    }
    mutating func set(_ k: Wrap) {
        switch k {
        case .auto: kind = "square"; side = "largest"
        case .around: kind = "square"; side = "bothSides"
        case .shape: kind = "tight"; side = "bothSides"
        case .above: kind = "topAndBottom"
        case .none: kind = "none"
        case .inline: break
        }
        if k != .none, max(top, bottom, left, right) < 0.1 { left = 9; right = 9 }
        if k == .above, max(top, bottom) < 0.1 { top = 6; bottom = 6 }
    }

    static func read(_ n: XNode) -> Place {
        var p = Place()
        guard let a = n.descend("anchor") else { return p }
        func emu(_ v: Double?) -> Double { (v ?? 0) / 12700 }
        func on(_ k: String) -> Bool { ["1", "true"].contains(a[k] ?? "") }
        p.top = emu(a.dbl("distT")); p.bottom = emu(a.dbl("distB")); p.left = emu(a.dbl("distL")); p.right = emu(a.dbl("distR"))
        p.z = a.dbl("relativeHeight") ?? 0; p.behind = on("behindDoc")
        if on("simplePos"), let s = a.first("simplePos") {
            p.hRel = "page"; p.vRel = "page"; p.x = emu(s.dbl("x")); p.y = emu(s.dbl("y"))
        } else {
            if let h = a.first("positionH") { p.hRel = h["relativeFrom"] ?? "column"; p.hAlign = h.first("align")?.innerText; p.x = emu(h.first("posOffset").flatMap { Double($0.innerText) }) }
            if let v = a.first("positionV") { p.vRel = v["relativeFrom"] ?? "paragraph"; p.vAlign = v.first("align")?.innerText; p.y = emu(v.first("posOffset").flatMap { Double($0.innerText) }) }
        }
        if let e = a.first("extent") { p.w = max(0.02, emu(e.dbl("cx"))); p.h = max(0.02, emu(e.dbl("cy"))) }
        p.kind = "none"
        for k in ["Square", "Tight", "Through", "TopAndBottom"] {
            guard let w = a.first("wrap" + k) else { continue }
            p.kind = k.prefix(1).lowercased() + String(k.dropFirst()); p.side = w["wrapText"] ?? "bothSides"
            p.poly = (w.first("wrapPolygon")?.elements ?? []).compactMap { q in q.dbl("x").flatMap { x in q.dbl("y").map { CGPoint(x: x / 21600, y: $0 / 21600) } } }
        }
        if let f = n.descend("xfrm") { p.angle = (f.dbl("rot") ?? 0) / 60000; p.flipH = f.flag("flipH") == true; p.flipV = f.flag("flipV") == true }
        p.locked = Place.isLocked(n)
        return p
    }
    static func isLocked(_ n: XNode) -> Bool { (n.descend("picLocks") ?? n.descend("spLocks") ?? n.descend("cxnSpLocks"))?.flag("noMove") == true }
    static func lock(_ n: XNode, _ on: Bool) {
        // У фигуры защита записана своим элементом
        let w = Figure.wsp(n), line = w?.first("cNvCnPr") != nil
        guard let c = w?.first("cNvSpPr") ?? w?.first("cNvCnPr") ?? n.descend("cNvPicPr") else { return }
        let tag = w == nil ? "picLocks" : (line ? "cxnSpLocks" : "spLocks"), l = c.first(tag) ?? XNode("a:" + tag, [(k: "xmlns:a", v: Place.main)])
        for k in ["noMove", "noResize", "noRot"] + (w == nil ? ["noCrop"] : []) { l[k] = on ? "1" : nil }
        if c.first(tag) == nil, on { c.kids.insert(l, at: 0) }
    }
    static let main = "http://schemas.openxmlformats.org/drawingml/2006/main"
    /// Поворот и отражение: общие для рисунка на листе и в строке
    static func turn(_ n: XNode, _ angle: Double, _ fh: Bool, _ fv: Bool) {
        guard let f = n.descend("xfrm") else { return }
        let a = (angle.truncatingRemainder(dividingBy: 360) + 360).truncatingRemainder(dividingBy: 360), r = Int((a * 60000).rounded())
        f["rot"] = r == 0 || r == 21600000 ? nil : String(r)
        f["flipH"] = fh ? "1" : nil; f["flipV"] = fv ? "1" : nil
        guard let o = n.descend("anchor") ?? n.descend("inline"), let e = o.first("extent"), let w = e.dbl("cx"), let h = e.dbl("cy") else { return }
        // На сколько повёрнутый рисунок выступает за свой прямоугольник
        let z = Place.bound(w, h, a), dx = String(Int(max(0, (z.0 - w) / 2))), dy = String(Int(max(0, (z.1 - h) / 2)))
        o.remove("effectExtent")
        let pre = Place.prefix(o)
        o.insert(XNode(pre + "effectExtent", [(k: "l", v: dx), (k: "t", v: dy), (k: "r", v: dx), (k: "b", v: dy)]), before: ["wrapNone", "wrapSquare", "wrapTight", "wrapThrough", "wrapTopAndBottom", "docPr"])
    }
    static func prefix(_ n: XNode) -> String { n.name.firstIndex(of: ":").map { String(n.name[...$0]) } ?? "" }
    static func bound(_ w: Double, _ h: Double, _ a: Double) -> (Double, Double) {
        let c = abs(cos(a * .pi / 180)), s = abs(sin(a * .pi / 180))
        return (w * c + h * s, w * s + h * c)
    }
    /// Размер рисунка: и на листе, и в самом рисунке
    static func size(_ n: XNode, _ w: Double, _ h: Double) {
        let cx = String(Int((w * 12700).rounded())), cy = String(Int((h * 12700).rounded()))
        n.walk { x in if x.local == "extent" || (x.local == "ext" && x["cx"] != nil) { x["cx"] = cx; x["cy"] = cy } }
    }

    func write(_ n: XNode) {
        guard let a = n.descend("anchor") else { return }
        let pre = Place.prefix(a)
        func emu(_ v: Double) -> String { String(Int((v * 12700).rounded())) }
        a["distT"] = emu(max(0, top)); a["distB"] = emu(max(0, bottom)); a["distL"] = emu(max(0, left)); a["distR"] = emu(max(0, right))
        a["simplePos"] = "0"; a["relativeHeight"] = String(Int(max(0, z))); a["behindDoc"] = behind ? "1" : "0"
        if a["locked"] == nil { a["locked"] = "0" }
        if a["layoutInCell"] == nil { a["layoutInCell"] = "0" }
        if a["allowOverlap"] == nil || Place.read(n).kind != kind { a["allowOverlap"] = kind == "none" ? "1" : "0" }
        if a.first("simplePos") == nil { a.kids.insert(XNode(pre + "simplePos", [(k: "x", v: "0"), (k: "y", v: "0")]), at: 0) }
        func spot(_ name: String, _ rel: String, _ al: String?, _ v: Double) -> XNode {
            XNode(pre + name, [(k: "relativeFrom", v: rel)], [al.map { XNode(pre + "align", [], [.textNode($0)]) } ?? XNode(pre + "posOffset", [], [.textNode(emu(v))])])
        }
        let was = Place.read(n)
        if was.hRel != hRel || was.hAlign != hAlign || abs(was.x - x) > 0.01 || a.first("positionH") == nil { a.remove("positionH"); a.insert(spot("positionH", hRel, hAlign, x), before: ["positionV", "extent"]) }
        if was.vRel != vRel || was.vAlign != vAlign || abs(was.y - y) > 0.01 || a.first("positionV") == nil { a.remove("positionV"); a.insert(spot("positionV", vRel, vAlign, y), before: ["extent"]) }
        if abs(was.w - w) > 0.01 || abs(was.h - h) > 0.01 { Place.size(n, w, h) }
        for k in ["None", "Square", "Tight", "Through", "TopAndBottom"] { a.remove("wrap" + k) }
        let wn = XNode(pre + "wrap" + kind.prefix(1).uppercased() + String(kind.dropFirst()))
        if ["square", "tight", "through"].contains(kind) { wn["wrapText"] = side }
        if kind == "tight" || kind == "through" {
            let pts = poly.count > 2 ? poly : [CGPoint(x: 0, y: 0), CGPoint(x: 0, y: 1), CGPoint(x: 1, y: 1), CGPoint(x: 1, y: 0)]
            func pt(_ name: String, _ q: CGPoint) -> XNode { XNode(pre + name, [(k: "x", v: String(Int((q.x * 21600).rounded()))), (k: "y", v: String(Int((q.y * 21600).rounded())))]) }
            wn.kids = [XNode(pre + "wrapPolygon", [(k: "edited", v: "1")], [pt("start", pts[0])] + pts.dropFirst().map { pt("lineTo", $0) } + [pt("lineTo", pts[0])])]
        }
        a.insert(wn, before: ["docPr"])
        Place.turn(n, angle, flipH, flipV)
        Place.lock(n, locked)
        Ink.sync(n)
    }

    // MARK: Где стоит

    /// Прямоугольник до поворота, в пунктах листа. col — столбец с абзацем, y0 — верх абзаца
    func rect(_ g: Geo, col: (x: Double, w: Double), y0: Double) -> NSRect {
        var a = 0.0, b = g.w
        switch hRel {
        case "page": break
        case "margin": a = g.left; b = g.w - g.right
        case "leftMargin", "insideMargin": b = g.left
        case "rightMargin", "outsideMargin": a = g.w - g.right
        default: a = col.x; b = col.x + col.w
        }
        var px = a + x
        switch hAlign { case "left", "inside": px = a; case "center": px = (a + b - w) / 2; case "right", "outside": px = b - w; default: break }
        a = 0; b = g.h
        switch vRel {
        case "page": break
        case "margin": a = g.top; b = g.h - g.bottom
        case "topMargin", "insideMargin": b = g.top
        case "bottomMargin", "outsideMargin": a = g.h - g.bottom
        default: a = y0; b = y0 + h
        }
        var py = a + y
        switch vAlign { case "top", "inside": py = a; case "center": py = (a + b - h) / 2; case "bottom", "outside": py = b - h; default: break }
        // Рисунок, который едет с текстом, за нижний край листа не уезжает
        if moves { py = min(py, max(0, g.h - (Place.bound(w, h, angle).1 + h) / 2)) }
        return NSRect(x: px, y: py, width: w, height: h)
    }
    /// Прямоугольник, в который помещается повёрнутый рисунок
    static func hull(_ r: NSRect, _ angle: Double) -> NSRect {
        let z = bound(Double(r.width), Double(r.height), angle)
        return NSRect(x: Double(r.midX) - z.0 / 2, y: Double(r.midY) - z.1 / 2, width: z.0, height: z.1)
    }
    /// Углы (или контур) после поворота и отражения
    func outline(_ r: NSRect) -> [CGPoint] {
        let src = kind == "tight" || kind == "through" ? (poly.count > 2 ? poly : []) : []
        let pts = src.isEmpty ? [CGPoint(x: 0, y: 0), CGPoint(x: 1, y: 0), CGPoint(x: 1, y: 1), CGPoint(x: 0, y: 1)] : src
        let c = CGFloat(cos(angle * .pi / 180)), s = CGFloat(sin(angle * .pi / 180))
        return pts.map { q in
            let x = ((flipH ? 1 - q.x : q.x) - 0.5) * r.width, y = ((flipV ? 1 - q.y : q.y) - 0.5) * r.height
            return CGPoint(x: r.midX + x * c - y * s, y: r.midY + x * s + y * c)
        }
    }

    // MARK: Обтекание

    /// Меньше этого текст сбоку не ставится: в узкой щели слова рассыпаются
    static let slot: CGFloat = 64
    /// Место в столбце, куда тексту нельзя. frame — столбец на листе
    func wall(_ r: NSRect, _ frame: NSRect) -> [NSRect] {
        guard kind != "none" else { return [] }
        let hull = Place.hull(r, angle)
        let far = NSRect(x: hull.minX - CGFloat(left), y: hull.minY - CGFloat(top), width: hull.width + CGFloat(left + right), height: hull.height + CGFloat(top + bottom))
        guard far.intersects(frame) else { return [] }
        /// Узкие щели закрываются, сторона без текста — тоже
        func wide(_ a0: CGFloat, _ b0: CGFloat, _ y: CGFloat, _ h: CGFloat) -> NSRect? {
            var a = a0, b = b0
            if b <= frame.minX || a >= frame.maxX { return nil }
            let l = a - frame.minX, q = frame.maxX - b
            if l < Place.slot || side == "right" || (side == "largest" && l < q) { a = frame.minX - 2 }
            if q < Place.slot || side == "left" || (side == "largest" && l >= q) { b = frame.maxX + 2 }
            return NSRect(x: a - frame.minX, y: y - frame.minY, width: b - a, height: h)
        }
        if kind == "topAndBottom" { return [NSRect(x: -2, y: far.minY - frame.minY, width: frame.width + 4, height: far.height)] }
        if kind == "square" { return wide(far.minX, far.maxX, far.minY, far.height).map { [$0] } ?? [] }
        // Контур режется на полоски, у каждой свои края
        let pts = outline(r), step: CGFloat = 4, y0 = far.minY, n = Int((far.height / step).rounded(.up))
        guard n > 0, n < 4000 else { return [] }
        var rows: [(a: CGFloat, b: CGFloat)?] = Array(repeating: nil, count: n)
        func mark(_ x: CGFloat, _ y: CGFloat) {
            let from = Int(((y - CGFloat(top) - y0) / step).rounded(.down)), to = Int(((y + CGFloat(bottom) - y0) / step).rounded(.down))
            for i in max(0, min(from, to))...max(0, max(from, to)) where i < n { rows[i] = rows[i].map { (a: min($0.a, x), b: max($0.b, x)) } ?? (a: x, b: x) }
        }
        for i in pts.indices {
            let p = pts[i], q = pts[(i + 1) % pts.count], k = max(1, Int(max(abs(p.x - q.x), abs(p.y - q.y)) / 3))
            for j in 0...k { let t = CGFloat(j) / CGFloat(k); mark(p.x + (q.x - p.x) * t, p.y + (q.y - p.y) * t) }
        }
        var out: [NSRect] = []
        for i in 0..<n { if let v = rows[i], let w = wide(v.a - CGFloat(left), v.b + CGFloat(right), y0 + CGFloat(i) * step, step) {
            // Одинаковые соседние полоски сливаются
            if let l = out.last, abs(l.minX - w.minX) < 0.5, abs(l.maxX - w.maxX) < 0.5, abs(l.maxY - w.minY) < 0.5 { out[out.count - 1].size.height += step } else { out.append(w) }
        } }
        return out
    }
    /// Контур непрозрачной части. level — от какой прозрачности место считается пустым, 0…1
    static func contour(_ i: CGImage, _ level: Double) -> [CGPoint] {
        guard i.hasAlpha, let r = Raster(i, maxSide: 220) else { return [] }
        let edge = UInt8(min(254, max(1, (1 - level) * 255))), n = min(48, r.h)
        var l: [CGPoint] = [], q: [CGPoint] = []
        for k in 0..<n {
            let from = k * r.h / n, to = max(from + 1, (k + 1) * r.h / n)
            var a = Int.max, b = -1
            for y in from..<to { for x in 0..<r.w where r.px[(y * r.w + x) * 4 + 3] >= edge { a = min(a, x); b = max(b, x) } }
            guard b >= a else { continue }
            let y0 = Double(from) / Double(r.h), y1 = Double(to) / Double(r.h), x0 = Double(a) / Double(r.w), x1 = Double(b + 1) / Double(r.w)
            l += [CGPoint(x: x0, y: y0), CGPoint(x: x0, y: y1)]; q += [CGPoint(x: x1, y: y0), CGPoint(x: x1, y: y1)]
        }
        return l.count > 1 ? l + q.reversed() : []
    }

    /// Рисует в перевёрнутых координатах листа: экран, PDF и колонтитулы — одинаково
    func draw(_ i: NSImage, _ r: NSRect, _ alpha: CGFloat = 1) {
        guard let g = NSGraphicsContext.current?.cgContext else { return }
        g.saveGState()
        g.translateBy(x: r.midX, y: r.midY); g.rotate(by: CGFloat(angle * .pi / 180)); g.scaleBy(x: flipH ? -1 : 1, y: flipV ? -1 : 1)
        i.draw(in: NSRect(x: -r.width / 2, y: -r.height / 2, width: r.width, height: r.height), from: .zero, operation: .sourceOver, fraction: alpha, respectFlipped: true, hints: [.interpolation: NSNumber(value: NSImageInterpolation.high.rawValue)])
        g.restoreGState()
    }
}

/// Уменьшенные копии для экрана: большие снимки готовятся в фоне. Печать и PDF берут оригинал
enum Thumbs {
    private static let box = NSCache<NSString, NSImage>()
    private static var jobs: [String: [(NSImage) -> Void]] = [:]
    static func get(_ k: XNode, _ b: Book, _ part: String, _ done: @escaping (NSImage) -> Void) -> NSImage? {
        guard let bl = k.descend("blip"), let r = b.pack.rel(part, bl.rAttr("embed")), !r.external, let f = b.pack.blob(r.target), f.size > 400_000 else { return Art.drawn(k, b, part) }
        let cut = PicCut.read(k), alpha = (bl.first("alphaModFix")?.dbl("amt") ?? 100000) / 100000
        let key = "\(f.crc)-\(f.size)-\(cut)-\(alpha)"
        if let i = box.object(forKey: key as NSString) { return i }
        if jobs[key] != nil { jobs[key]?.append(done); return nil }
        jobs[key] = [done]
        DispatchQueue.global(qos: .userInitiated).async {
            var small: CGImage?
            if let d = try? f.bytes(), let s = CGImageSourceCreateWithData(d as CFData, nil) {
                small = CGImageSourceCreateThumbnailAtIndex(s, 0, [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceShouldCacheImmediately: true, kCGImageSourceThumbnailMaxPixelSize: 2600] as CFDictionary)
            }
            DispatchQueue.main.async {
                let i = small.map { Art.view($0, cut, CGFloat(alpha)) } ?? Art.drawn(k, b, part)
                box.setObject(i, forKey: key as NSString)
                for f in jobs.removeValue(forKey: key) ?? [] { f(i) }
            }
        }
        return nil
    }
}

// MARK: - На листах

struct FSpot {
    let box: FBox, par: Int, sheet: Int
    var rect: NSRect
    let place: Place
    /// Верх своего абзаца на этом же листе: текст выше него сам объект не сдвигает
    var top: CGFloat? = nil
    /// Занимает своё место: другие объекты и таблицы на него не ложатся. Свободны только рисунки перед текстом и за ним
    var solid: Bool { box.table != nil || place.kind != "none" }
    /// Так сказано и в файле. Старые рисунки Word, которым разрешено перекрываться, остаются как были
    var strict: Bool { box.table != nil || (solid && ["0", "false"].contains(box.node.descend("anchor")?["allowOverlap"] ?? "1")) }
    var hull: NSRect { Place.hull(rect, place.angle) }
}
/// Кусок таблицы из текста на одном листе
struct Slab {
    let table: DTable, from: Int                       // первый знак таблицы
    let sheet: Int, rect: NSRect                       // где она сейчас
    let can: Bool, home: Int, base: CGFloat            // можно ли опустить её ниже, и где она стояла бы сама
}
/// Пока рисунок тянут, он стоит там, где мышь, а запись ещё прежняя
struct FHold { let uid: Int, sheet: Int, rect: NSRect, angle: Double }

final class FloatView: NSView {
    private weak var e: Editor?
    private(set) var spot: FSpot?
    private var image: NSImage?, shown: XNode?, sketch: Sketch?
    private var under = false                          // маркер лежит под буквами
    /// Что осталось от рисунка, пока по нему ведут ластиком или меняют перо, в координатах листа
    var live: [InkTrace]? { didSet {
        if let l = live, !l.isEmpty { let out = CGFloat(-InkTrace.reach(l) - 2), f = frame.union(InkTrace.bounds(l).insetBy(dx: out, dy: out)); if f != frame { frame = f } }
        needsDisplay = true
    } }
    init(_ e: Editor) { self.e = e; super.init(frame: .zero) }
    required init?(coder: NSCoder) { fatalError() }
    override var isFlipped: Bool { true }
    /// Порядок на листе: за текстом, текст, перед текстом
    var depth: Double { guard let p = spot?.place else { return 0 }; return (p.behind || under ? -1 : 1) * 1e12 + p.z }
    /// Выбирается щелчком сквозь текст
    var low: Bool { under || spot?.place.behind == true }

    func show(_ s: FSpot) {
        let was = spot
        spot = s
        let fresh = shown !== s.box.node
        if fresh, let e = e { sketch = Sketch.of(s.box, e.book, e.scene.part); live = nil }
        let out: CGFloat = max(1, sketch?.reach ?? 1), f = Place.hull(s.rect, s.place.angle).insetBy(dx: -out, dy: -out)
        if frame != f { frame = f }
        under = sketch?.marks == true && !s.place.behind && e?.pages.covered(s) == false
        if fresh, let e = e {
            shown = s.box.node
            image = sketch != nil ? nil : Thumbs.get(s.box.node, e.book, e.scene.part) { [weak self] i in guard let v = self, v.shown === s.box.node else { return }; v.image = i; v.needsDisplay = true }
            needsDisplay = true
        }
        if was?.place != s.place || was?.rect.size != s.rect.size { needsDisplay = true }
    }
    override func draw(_ d: NSRect) {
        guard let s = spot else { return }
        if let k = sketch, let cg = NSGraphicsContext.current?.cgContext {
            cg.saveGState()
            cg.translateBy(x: -frame.minX, y: -frame.minY)
            if let l = live { for t in l { Ink.paint(cg, Ink.outline(t), t.brush, alone: !under) } } else { k.draw(cg, s.rect, s.place, alone: !under) }
            cg.restoreGState()
            return
        }
        let r = NSRect(x: bounds.midX - s.rect.width / 2, y: bounds.midY - s.rect.height / 2, width: s.rect.width, height: s.rect.height)
        if let i = image { s.place.draw(i, r) } else { NSColor(white: 0.93, alpha: 1).setFill(); r.fill() }
    }
    override func hitTest(_ p: NSPoint) -> NSView? { touches(p) ? self : nil }
    /// У линий — рядом с самой линией, у картинки — в её прямоугольнике. p — на листе
    func touches(_ p: NSPoint) -> Bool {
        guard let s = spot else { return false }
        if s.box.note != nil, FloatView.inside(p, s.rect.insetBy(dx: -3, dy: -3), s.place.angle) { return true }
        if let k = sketch { return frame.insetBy(dx: -6, dy: -6).contains(p) && k.near(p, s.rect, s.place, 5 / Double(max(0.2, enclosingScrollView?.magnification ?? 1))) }
        return FloatView.inside(p, s.rect, s.place.angle)
    }
    static func inside(_ p: NSPoint, _ r: NSRect, _ a: Double) -> Bool {
        let dx = p.x - r.midX, dy = p.y - r.midY, c = CGFloat(cos(a * .pi / 180)), s = CGFloat(sin(a * .pi / 180))
        return abs(dx * c + dy * s) <= r.width / 2 && abs(-dx * s + dy * c) <= r.height / 2
    }
    override func mouseDown(with ev: NSEvent) {
        guard let s = spot, let e = e else { return }
        // Щелчок внутри надписи мимо букв ставит курсор, а за её край берутся, чтобы тащить
        if let t = s.box.note, let v = superview {
            let far = 5 / max(0.2, enclosingScrollView?.magnification ?? 1), r = s.rect.insetBy(dx: far, dy: far)
            if !r.isNull, FloatView.inside(v.convert(ev.locationInWindow, from: nil), r, s.place.angle) { t.pane(e).mouseDown(with: ev); return }
        }
        e.pressed(s.box.uid, ev)
    }
    override func menu(for ev: NSEvent) -> NSMenu? { guard let s = spot, let e = e else { return nil }; e.pick(s.box.uid); return e.pictureMenu() }
    override func resetCursorRects() { if e?.tool == nil { addCursorRect(bounds, cursor: .openHand) } }
}

extension PagesView {
    /// Все рисунки, привязанные к абзацам
    func boxes() -> [(box: FBox, par: NSRange)] {
        let s = scene.store
        var out: [(box: FBox, par: NSRange)] = []
        s.enumerateAttribute(.dxFloat, in: NSRange(location: 0, length: s.length)) { v, r, _ in
            guard let l = v as? FList else { return }
            for i in r.location..<NSMaxRange(r) where (s.string as NSString).character(at: i) == 10 { let p = s.par(i); for b in l.list { out.append((box: b, par: p)) } }
        }
        return out
    }
    /// Верх абзаца, каким он был бы без собственных рисунков: по низу предыдущего. Иначе рисунок сдвигал бы абзац, а абзац — рисунок
    func natural(_ par: Int) -> (view: TextPane, x: CGFloat, y: CGFloat, width: CGFloat)? {
        let s = scene.store, g = layout.glyphIndexForCharacter(at: par)
        guard g < layout.numberOfGlyphs, let c = layout.textContainer(forGlyphAt: g, effectiveRange: nil), let v = c.textView as? TextPane else { return nil }
        let line = layout.lineFragmentRect(forGlyphAt: g, effectiveRange: nil), w = c.size.width
        if s.path(par).cell != nil { return (view: v, x: line.minX, y: line.minY, width: line.width) }
        guard par > 0 else { return (view: v, x: 0, y: 0, width: w) }
        let cut = (s.at(.dxBreak, par - 1) as Bool?) == true || (par > 1 && (s.string as NSString).character(at: par - 2) == 0x0C)
        let h = layout.glyphIndexForCharacter(at: par - 1)
        guard !cut, let pc = layout.textContainer(forGlyphAt: h, effectiveRange: nil), let pv = pc.textView as? TextPane else { return (view: v, x: 0, y: 0, width: w) }
        let low = layout.lineFragmentRect(forGlyphAt: h, effectiveRange: nil).maxY
        if pc === c || low + min(40, line.height) <= pc.size.height { return (view: pv, x: 0, y: low, width: pc.size.width) }
        return (view: v, x: 0, y: 0, width: w)
    }
    private func find() -> [FSpot] {
        var out: [FSpot] = []
        for (b, p) in boxes() {
            guard let n = natural(p.location), let s = n.view.superview as? Sheet, let home = sheets.firstIndex(where: { $0 === s }) else { continue }
            var q = b.place
            if let t = b.table { q.w = Double(t.size.width); q.h = Double(t.size.height) }
            if let h = hold, h.uid == b.uid, sheets.indices.contains(h.sheet) {
                q.w = Double(h.rect.width); q.h = Double(h.rect.height); q.angle = h.angle
                fitNote(b, &q)
                out.append(FSpot(box: b, par: p.location, sheet: h.sheet, rect: NSRect(x: h.rect.minX, y: h.rect.minY, width: CGFloat(q.w), height: CGFloat(q.h)), place: q)); continue
            }
            fitNote(b, &q)
            var at = home
            if !q.moves { if b.page == nil { b.page = home }; at = min(b.page ?? home, sheets.count - 1) }
            let f = n.view.frame, r = q.rect(sheets[at].geo, col: (x: Double(f.minX + n.x), w: Double(n.width)), y0: Double(f.minY + n.y))
            // Место уже прыгало туда и обратно — стоит на верхнем из двух
            let y0 = f.minY + n.y, fixed = calm[b.uid].map { NSRect(x: r.minX, y: $0, width: r.width, height: r.height) } ?? r
            out.append(FSpot(box: b, par: p.location, sheet: at, rect: fixed, place: q, top: q.moves && at == home && fixed.minY >= y0 - 0.5 ? y0 : nil))
        }
        return out
    }
    /// Места рисунков и обтекание. Рисунок двигает текст, текст — рисунок, поэтому несколько подходов, пока всё не успокоится
    func settleFloats() {
        let all = boxes()
        if all.isEmpty, spots.isEmpty, pushes.isEmpty { return }
        let runs = tableRuns()
        let last = all.map { $0.par.location }.max() ?? 0
        calm = [:]
        var seen: [Int: [CGFloat]] = [:]
        for turn in 0..<8 {
            layout.ensureLayout(forCharacterRange: NSRange(location: 0, length: min(scene.store.length, last + 1)))
            spots = find()
            for s in spots where hold?.uid != s.box.uid {
                let y = s.rect.minY, l = seen[s.box.uid] ?? []
                if turn > 1, let b = l.last, abs(b - y) > 1, l.dropLast().contains(where: { abs($0 - y) < 1 }) { calm[s.box.uid] = min(b, y) }
                seen[s.box.uid] = l + [y]
            }
            var changed = apart(runs)
            for (i, s) in sheets.enumerated() {
                let here = spots.filter { $0.sheet == i }
                for v in s.views {
                    guard let c = v.textContainer else { continue }
                    let walls = here.flatMap { s -> [NSRect] in
                        let l = s.place.wall(s.rect, v.body)
                        guard let t = s.top else { return l }
                        // Иначе запас до текста отодвигает абзац выше, за ним уезжает сам объект, и так по кругу
                        let y = t - v.frame.minY
                        return l.compactMap { w in w.maxY <= y + 0.5 ? nil : (w.minY < y ? NSRect(x: w.minX, y: y, width: w.width, height: w.maxY - y) : w) }
                    }
                    // Буквице нужны сами объекты, а не места, закрытые для слов
                    if let col = c as? Column {
                        let l: [NSRect] = !CapBox.any ? [] : here.filter { $0.place.kind != "none" }.map { o -> NSRect in
                            let h = o.hull.offsetBy(dx: -v.body.minX, dy: -v.body.minY)
                            return o.place.kind == "topAndBottom" ? NSRect(x: -2, y: h.minY, width: v.body.width + 4, height: h.height) : h
                        }
                        let same = l.count == col.solids.count && l.indices.allSatisfy { k in l[k].insetBy(dx: -0.5, dy: -0.5).contains(col.solids[k]) && col.solids[k].insetBy(dx: -0.5, dy: -0.5).contains(l[k]) }
                        if !same { col.solids = l; changed = true; layout.textContainerChangedGeometry(c) }
                    }
                    let key = walls.map { "\(Int($0.minX * 2)),\(Int($0.minY * 2)),\(Int($0.width * 2)),\(Int($0.height * 2))" }.joined(separator: ";")
                    if v.walls == key { continue }
                    v.walls = key; changed = true
                    c.exclusionPaths = walls.map { NSBezierPath(rect: $0) }
                }
            }
            if !changed { break }
        }
        showFloats()
    }
    // MARK: Ничто ни на что не ложится

    /// Таблицы, идущие в тексте
    func tableRuns() -> [(table: DTable, r: NSRange)] {
        var out: [(table: DTable, r: NSRange)] = []
        let s = scene.store
        s.enumerateAttribute(.dxPath, in: NSRange(location: 0, length: s.length)) { v, q, _ in
            guard let t = (v as? BPath)?.cells.first?.table else { return }
            if let l = out.last, l.table === t { out[out.count - 1].r = NSUnionRange(l.r, q) } else { out.append((table: t, r: q)) }
        }
        return out
    }
    /// Где эти таблицы стоят на нужных листах
    private func slabs(_ runs: [(table: DTable, r: NSRange)], _ on: Set<Int>) -> [Slab] {
        guard let far = on.max() else { return [] }
        let s = scene.store
        var out: [Slab] = []
        for (t, r) in runs where NSMaxRange(r) <= s.length {
            layout.ensureLayout(forCharacterRange: r)
            var g = layout.glyphRange(forCharacterRange: r, actualCharacterRange: nil), first = true
            while g.length > 0 {
                guard let c = layout.textContainer(forGlyphAt: g.location, effectiveRange: nil), let v = c.textView, let sh = v.superview as? Sheet, let i = sheets.firstIndex(where: { $0 === sh }) else { break }
                let part = NSIntersectionRange(g, layout.glyphRange(for: c))
                guard part.length > 0 else { break }
                let head = first
                first = false
                g = NSRange(location: NSMaxRange(part), length: NSMaxRange(g) - NSMaxRange(part))
                let given = head ? pushed[ObjectIdentifier(t)] ?? 0 : 0
                // Опущенная таблица могла уйти на следующий лист, хотя мешал ей объект на этом
                if i > far, given < 0.5 { return out }
                if !on.contains(i), given < 0.5 { continue }
                var top = layout.lineFragmentRect(forGlyphAt: part.location, effectiveRange: nil).minY, low = top + 8, left = CGFloat(t.inset(Double(c.size.width)))
                layout.enumerateLineFragments(forGlyphRange: part) { line, _, _, _, _ in low = max(low, line.maxY) }
                func edge(_ k: Int) -> NSRect? {
                    let ch = layout.characterIndexForGlyph(at: k)
                    guard let b = (s.at(.paragraphStyle, ch) as NSParagraphStyle?)?.textBlocks.first else { return nil }
                    var cell = NSRange()
                    _ = s.attribute(.dxPath, at: ch, longestEffectiveRange: &cell, in: r)
                    let q = layout.boundsRect(for: b, glyphRange: layout.glyphRange(forCharacterRange: cell, actualCharacterRange: nil))
                    return q.height > 1 ? q : nil
                }
                if head, let q = edge(part.location) { top = q.minY; left = q.minX }
                if g.length == 0, let q = edge(NSMaxRange(part) - 1) { low = max(low, q.maxY) }
                let f = v.frame, rect = NSRect(x: f.minX + left, y: f.minY + top, width: CGFloat(t.widths.reduce(0, +)), height: max(8, low - top))
                var can = false, home = i, base = rect.minY
                if head, r.location > 0, s.path(r.location - 1).cell == nil {
                    let h = layout.glyphIndexForCharacter(at: r.location - 1)
                    if let pc = layout.textContainer(forGlyphAt: h, effectiveRange: nil), let pv = pc.textView, let ps = pv.superview as? Sheet, let k = sheets.firstIndex(where: { $0 === ps }) {
                        if pc === c { can = true; base = rect.minY - given } else if given > 0.5 { can = true; home = k; base = pv.frame.minY + layout.lineFragmentRect(forGlyphAt: h, effectiveRange: nil).maxY - given }
                    }
                }
                out.append(Slab(table: t, from: r.location, sheet: i, rect: rect, can: can, home: home, base: base))
            }
        }
        return out
    }
    /// Объект опускает таблицу, если его место от неё не зависит: иначе они гоняли бы друг друга по кругу
    private func drives(_ s: FSpot, _ b: Slab) -> Bool { b.can && b.home == s.sheet && (hold?.uid == s.box.uid || !s.place.moves || s.par < b.from) }
    /// Таблица из текста встаёт под объект, оказавшийся на её месте, как в Word. Если ей некуда — вниз уходит сам объект
    private func apart(_ runs: [(table: DTable, r: NSRange)]) -> Bool {
        let on = Set(spots.filter { $0.solid }.map { $0.sheet }), all = runs.isEmpty ? [] : slabs(runs, on)
        func across(_ a: NSRect, _ b: NSRect) -> Bool { a.minX < b.maxX - 0.5 && a.maxX > b.minX + 0.5 }
        var want: [ObjectIdentifier: CGFloat] = [:]
        for b in all where b.can {
            var y = b.base
            for _ in 0..<12 {
                let hit = spots.first { (s: FSpot) -> Bool in
                    guard s.solid, drives(s, b) else { return false }
                    let h = s.hull
                    // Пока объект в руке: за серединой таблицы она остаётся на месте, а объект потом встанет под неё
                    if hold?.uid == s.box.uid, h.minY > b.base + b.rect.height / 2 { return false }
                    let gap: CGFloat = max(2, CGFloat(s.place.bottom)), under: CGFloat = h.maxY + gap, low: CGFloat = y + b.rect.height
                    return across(h, b.rect) && h.minY < low - 0.5 && under > y + 0.5
                }
                guard let s = hit else { break }
                y = s.hull.maxY + max(2, CGFloat(s.place.bottom))
            }
            if y - b.base > 0.5 { want[ObjectIdentifier(b.table)] = y - b.base }
        }
        for i in spots.indices where spots[i].solid && hold?.uid != spots[i].box.uid {
            let s = spots[i], tall = sheets.indices.contains(s.sheet) ? CGFloat(sheets[s.sheet].geo.h) : 0
            var r = s.hull
            for _ in 0..<12 {
                var to: CGFloat?
                if let b = all.first(where: { $0.sheet == s.sheet && !drives(s, $0) && $0.rect.insetBy(dx: 0.5, dy: 0.5).intersects(r) }) { to = b.rect.maxY + 4 } else {
                    for o in spots[..<i] where o.solid && o.sheet == s.sheet && hold?.uid != o.box.uid {
                        if o.strict || s.strict, o.hull.insetBy(dx: 0.5, dy: 0.5).intersects(r) { to = o.hull.maxY + 4; break }
                    }
                }
                guard let y = to, y > r.minY, y + r.height <= tall else { break }
                r.origin.y = y
            }
            spots[i].rect.origin.y += r.minY - s.hull.minY
        }
        var from = Int.max
        for (t, r) in runs where abs((want[ObjectIdentifier(t)] ?? 0) - (pushes[ObjectIdentifier(t)] ?? 0)) > 0.5 { from = min(from, max(0, r.location - 1)) }
        guard from < scene.store.length else { if runs.isEmpty { pushes = [:]; pushed = [:] }; return false }
        pushes = want
        pushed = pushed.filter { want[$0.key] != nil }
        layout.invalidateLayout(forCharacterRange: NSRange(location: from, length: scene.store.length - from), actualCharacterRange: nil)
        for s in sheets { for v in s.views { v.needsDisplay = true } }
        return true
    }
    /// Ближайшее свободное место для объекта, который отпустили
    func free(_ uid: Int, _ r: NSRect, _ angle: Double, _ sheet: Int) -> NSRect {
        guard sheets.indices.contains(sheet) else { return r }
        let h = Place.hull(r, angle), g = sheets[sheet].geo, page = NSRect(x: 0, y: 0, width: g.w, height: g.h)
        var l = spots.filter { $0.solid && $0.sheet == sheet && $0.box.uid != uid }.map { $0.hull }
        l += slabs(tableRuns(), [sheet]).filter { $0.sheet == sheet }.map { $0.rect }
        func busy(_ q: NSRect) -> Bool { l.contains { $0.insetBy(dx: 0.5, dy: 0.5).intersects(q) } }
        guard busy(h) else { return r }
        let near = l.sorted { abs($0.midY - h.midY) < abs($1.midY - h.midY) }.prefix(16)
        var xs = [h.minX], ys = [h.minY]
        for o in near { xs += [o.minX - h.width - 4, o.maxX + 4]; ys += [o.minY - h.height - 4, o.maxY + 4] }
        var best: (d: CGFloat, x: CGFloat, y: CGFloat)?
        for x in xs { for y in ys {
            let q = NSRect(x: x, y: y, width: h.width, height: h.height), d = hypot(x - h.minX, y - h.minY)
            // За край листа объект сам не уходит, но если его туда уже вынесли рукой, это не запрещено
            guard x == h.minX || (q.minX >= 0 && q.maxX <= page.maxX), y == h.minY || (q.minY >= 0 && q.maxY <= page.maxY) else { continue }
            if let b = best, b.d <= d { continue }
            if !busy(q) { best = (d: d, x: x, y: y) }
        } }
        return best.map { r.offsetBy(dx: $0.x - h.minX, dy: $0.y - h.minY) } ?? r
    }
    /// Каждому рисунку — своя картинка на листе, в порядке слоёв
    func showFloats() {
        var used = Set<Int>()
        for s in spots where sheets.indices.contains(s.sheet) {
            used.insert(s.box.uid)
            if let t = s.box.table {
                let p = t.pane(editor)
                isles[s.box.uid] = t
                if p.superview !== sheets[s.sheet] { sheets[s.sheet].addSubview(p); sheets[s.sheet].arrange() }
                if p.frame != s.rect { p.frame = s.rect; p.needsDisplay = true }
                p.alphaValue = editor.head == nil ? 1 : 0.45
                continue
            }
            let v = floats[s.box.uid] ?? FloatView(editor), sheet = sheets[s.sheet], was = v.depth
            v.show(s)
            floats[s.box.uid] = v
            if v.superview !== sheet { sheet.addSubview(v); sheet.arrange() } else if v.depth != was { sheet.arrange() }
            v.alphaValue = editor.head == nil ? 1 : 0.45
            if let t = s.box.note { if let old = isles[s.box.uid], old !== t { old.pane(editor).removeFromSuperview() }; isles[s.box.uid] = t; seat(s, t, v.depth + 0.5) }
        }
        for (k, v) in floats where !used.contains(k) { v.removeFromSuperview(); floats[k] = nil }
        for (k, t) in isles where !spots.contains(where: { $0.box.uid == k && $0.box.isle === t && sheets.indices.contains($0.sheet) }) { if !spots.contains(where: { $0.box.isle === t }) { t.pane(editor).removeFromSuperview() }; isles[k] = nil }
        editor.frame.placeSoon()
    }
    /// Рисунок за текстом под указателем
    func behind(_ p: NSPoint) -> FSpot? {
        spots.filter { s in
            guard sheets.indices.contains(s.sheet) else { return false }
            let q = sheets[s.sheet].convert(p, from: nil)
            if let v = floats[s.box.uid] { return v.low && v.touches(q) }
            return s.place.behind && FloatView.inside(q, s.rect, s.place.angle)
        }.max { $0.place.z < $1.place.z }
    }
    /// Под маркером картинка, таблица или закрашенный абзац: из-под них его не было бы видно, поэтому он ложится сверху
    func covered(_ m: FSpot) -> Bool {
        guard sheets.indices.contains(m.sheet) else { return true }
        let r = m.hull.insetBy(dx: -4, dy: -4), s = scene.store
        if spots.contains(where: { $0.sheet == m.sheet && !$0.box.ink && !$0.place.behind && $0.box.uid != m.box.uid && $0.hull.intersects(r) }) { return true }
        for v in sheets[m.sheet].views {
            guard let c = v.textContainer, v.frame.intersects(r) else { continue }
            let g = layout.glyphRange(forBoundingRect: r.offsetBy(dx: -v.frame.minX, dy: -v.frame.minY), in: c)
            guard g.length > 0 else { continue }
            let q = layout.characterRange(forGlyphRange: g, actualGlyphRange: nil)
            var hit = false
            s.enumerateAttributes(in: q) { a, _, stop in if (a[.dxPath] as? BPath)?.cell != nil || a[.dxFrame] != nil || a[.backgroundColor] != nil { hit = true; stop.pointee = true } }
            if hit { return true }
        }
        return false
    }
    func drawFloats(_ i: Int, behind: Bool) {
        for s in spots.filter({ $0.sheet == i && $0.place.behind == behind }).sorted(by: { $0.place.z < $1.place.z }) { if let t = s.box.table { t.draw(at: s.rect.origin) } else if let k = Sketch.of(s.box, scene.book, scene.part), let cg = NSGraphicsContext.current?.cgContext { k.draw(cg, s.rect, s.place); drawNote(cg, s) } else { s.place.draw(Art.drawn(s.box.node, scene.book, scene.part), s.rect) } }
    }
}
private func depth(_ v: NSView) -> Double { (v as? FloatView)?.depth ?? (v is BlankButton ? 1e15 : ((v as? TextPane).map { $0.box == nil ? 1 : ($0.box?.isNote == true ? $0.level : 2) } ?? 0)) }
extension Sheet {
    func arrange() { sortSubviews({ a, b, _ in let x = depth(a), y = depth(b); return x < y ? .orderedAscending : (x > y ? .orderedDescending : .orderedSame) }, context: nil) }
}

// MARK: - Правка

extension Editor {
    private var end: Int { store.length - 1 }
    func floats(_ par: Int) -> [FBox] { (scene.store.at(.dxFloat, NSMaxRange(scene.store.par(par)) - 1) as FList?)?.list ?? [] }
    func put(_ l: [FBox], _ par: Int, _ name: String) {
        inMain {
            change(NSRange(location: NSMaxRange(store.par(par)) - 1, length: 1), name) { s in
                let r = NSRange(location: NSMaxRange(s.par(par)) - 1, length: 1)
                if l.isEmpty { s.removeAttribute(.dxFloat, range: r) } else { s.addAttribute(.dxFloat, value: FList(l), range: r) }
            }
        }
    }
    func attachBox(_ b: FBox, _ par: Int) { put(floats(par) + [b], par, "Перемещение таблицы") }
    func detachBox(_ s: FSpot) { put(floats(s.par).filter { $0.uid != s.box.uid }, s.par, "Таблица в тексте") }
    /// Рисунок, выбранный на листе
    var spot: FSpot? { picked.flatMap { k in pages.spots.first { $0.box.uid == k } } }
    func pick(_ uid: Int?) {
        if uid != nil, head != nil { closeHead() }
        let fresh = picked != uid
        if fresh { if !many.isEmpty { many = [] }; picked = uid }
        // У таблицы и её внутренность под рукой: вкладка «Таблица» работает сразу
        if let t = spot?.box.isle { last = t.pane(self) }
        if fresh, let s = spot { openTab(s.box.table != nil ? "table" : (s.box.ink || (tab == "draw" && s.box.shape) ? "draw" : "picture")) }
        if uid != nil { frame.window?.makeFirstResponder(frame) }
        update()
        frame.placeNow()
        if uid != nil { frame.window?.makeFirstResponder(frame) }
    }
    func unpick() { styleNow(); if picked != nil || !many.isEmpty { picked = nil; many = []; update() } }
    /// Нажатие на рисунок: выбор, двойной — правка, потянули — переезд
    func pressed(_ uid: Int, _ ev: NSEvent) {
        pick(uid)
        if ev.clickCount == 2, spot?.box.chart == true { DispatchQueue.main.async { [weak self] in self?.editChart() }; return }
        if ev.clickCount == 2, spot?.box.picture != nil { adjustPicture(); return }
        if ev.clickCount == 2, mathSpot != nil { DispatchQueue.main.async { [weak self] in self?.editFormula() }; return }
        if ev.clickCount == 2, writable { writeInto(); return }
        frame.move(ev)
    }

    /// Меняет запись рисунка. to — новый абзац привязки
    func setFloat(_ name: String, _ s: FSpot, to par: Int? = nil, page: Int? = nil, _ f: (XNode, inout Place) -> Void) {
        let n = s.box.node.copy()
        var p = s.box.place
        f(n, &p)
        // Надпись растянули сильнее, чем нужно тексту, — она такой и остаётся; сжали — снова следует за ним
        if let t = s.box.note, let b = Figure.wsp(n)?.first("bodyPr"), NoteLook(n).turn == s.box.look.turn {
            let up = s.box.look.turn == 0, v = up ? p.h : p.w, was = up ? s.box.place.h : s.box.place.w, seen = Double(up ? s.rect.height : s.rect.width)
            if abs(v - was) > 0.5, abs(v - seen) > 0.5 { t.stamp += 1; NoteLook.fit(b, v < seen); t.grown = false }
        }
        let on = p.moves ? nil : (page ?? s.sheet), goal = par ?? s.par
        if s.box.table == nil { p.write(n) }
        let new = s.box.table.map { FBox($0, p, uid: s.box.uid, page: on) } ?? FBox(n, uid: s.box.uid, page: on, note: s.box.note)
        let u = undo
        u?.beginUndoGrouping()
        if scene.store.par(goal).location == scene.store.par(s.par).location { put(floats(goal).map { $0.uid == new.uid ? new : $0 }, goal, name) } else {
            put(floats(s.par).filter { $0.uid != new.uid }, s.par, name)
            put(floats(goal) + [new], goal, name)
        }
        u?.endUndoGrouping()
        update()
    }
    /// Рисунок отпустили в новом месте: привязка переезжает к ближайшему абзацу
    func land(_ name: String, _ s: FSpot, sheet: Int, rect r0: NSRect, angle: Double) {
        var rect = r0
        if s.solid {
            // Сначала текст укладывается вокруг нового места, потом видно, свободно ли оно
            func lay() { pages.hold = FHold(uid: s.box.uid, sheet: sheet, rect: rect, angle: angle); pages.settleFloats() }
            lay()
            let to = pages.free(s.box.uid, rect, angle, sheet)
            if to != rect { rect = to; lay() }
            pages.hold = nil
        }
        let (par, x, y) = anchor(s, sheet, rect, s.box.place.moves)
        setFloat(name, s, to: par, page: sheet) { n, p in
            if s.box.table == nil { n.descend("anchor")?["allowOverlap"] = s.solid ? "0" : "1" }
            p.w = Double(rect.width); p.h = Double(rect.height); p.angle = angle
            p.hAlign = nil; p.vAlign = nil
            if let a = x, let b = y { p.hRel = "column"; p.x = a; p.vRel = "paragraph"; p.y = b } else { p.hRel = "page"; p.vRel = "page"; p.x = Double(rect.minX); p.y = Double(rect.minY) }
        }
    }
    /// Абзац для привязки и место относительно него. Без x и y — место считается от листа
    func anchor(_ s: FSpot, _ i: Int, _ r: NSRect, _ moves: Bool) -> (Int, Double?, Double?) {
        guard pages.sheets.indices.contains(i) else { return (s.par, nil, nil) }
        let sheet = pages.sheets[i]
        let v = sheet.views.min { abs($0.frame.midX - r.midX) < abs($1.frame.midX - r.midX) }
        var best: (Int, Double, Double)?
        if let v = v, let c = v.textContainer {
            let g = pages.layout.glyphRange(for: c), chars = pages.layout.characterRange(forGlyphRange: g, actualGlyphRange: nil)
            for p in chars.length > 0 ? scene.store.pars(chars) : [] where scene.store.path(p.location).list.isEmpty {
                guard let n = pages.natural(p.location), n.view === v else { continue }
                let y = Double(r.minY - v.frame.minY - n.y)
                if best == nil || y >= 0 { best = (p.location, Double(r.minX - v.frame.minX), y) }
                if y < 0 { break }
            }
        }
        guard let b = best else { return (s.par, nil, nil) }
        return moves ? (b.0, b.1, b.2) : (b.0, nil, nil)
    }

    // MARK: Команды

    func setMoves(_ on: Bool) {
        if let s = aim { moveMode(s, on, "Привязка рисунка") }
    }
    func moveMode(_ s: FSpot, _ on: Bool, _ name: String) {
        guard s.place.moves != on else { return }
        let (par, x, y) = anchor(s, s.sheet, s.rect, on)
        setFloat(name, s, to: par, page: s.sheet) { _, p in
            p.hAlign = nil; p.vAlign = nil
            if on { p.hRel = "column"; p.vRel = "paragraph"; p.x = x ?? 0; p.y = y ?? 0 } else { p.hRel = "page"; p.vRel = "page"; p.x = Double(s.rect.minX); p.y = Double(s.rect.minY) }
        }
    }
    func setWrap(_ k: Wrap) {
        if aim?.box.note == nil { Habit.set("pic.wrap", k.rawValue) }
        if let s = aim {
            if k == .inline { if s.box.math != nil { mathToLine(s) } else if s.box.note == nil { toLine(s) } else { NSSound.beep() }; return }
            setFloat("Обтекание", s) { n, p in p.set(k); if k == .shape { p.poly = self.contour(n) } }
        } else if k != .inline, let n = fromLine() { setWrap2(n, k) }
    }
    private func setWrap2(_ uid: Int, _ k: Wrap) {
        guard let s = pages.spots.first(where: { $0.box.uid == uid }) else { return }
        setFloat("Обтекание", s) { n, p in p.set(k); if k == .shape { p.poly = self.contour(n) } }
    }
    func contour(_ n: XNode) -> [CGPoint] {
        if Figure.fits(n) { return Figure.outline(n) }
        guard let r = book.pack.rel(now.part, n.descend("blip")?.rAttr("embed")), let i = book.pack.blob(r.target)?.image else { return [] }
        let c = PicCut.read(n)
        return Place.contour(c.isEmpty ? i : i.cropping(to: c.rect(CGSize(width: i.width, height: i.height))) ?? i, Habit.number("pic.level", 50) / 100)
    }
    func setGap(_ v: Double) { guard let s = aim else { return }; setFloat("Расстояние до текста", s) { _, p in p.left = v; p.right = v; p.top = v; p.bottom = v } }
    func setLevel(_ v: Double) { Habit.set("pic.level", v); guard let s = aim, s.place.wrap == .shape else { return }; setFloat("Порог прозрачности", s) { n, p in p.poly = self.contour(n) } }
    func setAngle(_ v: Double) {
        if let s = aim { setFloat("Поворот рисунка", s) { _, p in p.angle = v } } else { turnInline { a, h, w in (v, h, w) } }
    }
    func alignPicture(_ k: String) {
        guard let s = aim else { let r = sel; align(k); pane?.setSelectedRange(r); return }
        setFloat("Место рисунка", s) { _, p in p.hRel = "margin"; p.hAlign = k }
    }
    func lockPicture() {
        let on = !state.pic.locked
        if let s = aim { setFloat(on ? "Блокировка" : "Снять блокировку", s) { _, p in p.locked = on } } else { rewrite(on ? "Блокировка" : "Снять блокировку") { n in Place.lock(n, on) } }
    }
    func deletePicture() {
        guard let s = spot, !s.place.locked else { NSSound.beep(); return }
        if let r = book.pack.rel(scene.part, s.box.picture?.rAttr("embed")) { book.pack.loosen(r.target) }
        put(floats(s.par).filter { $0.uid != s.box.uid }, s.par, s.box.table != nil ? "Удаление таблицы" : "Удаление рисунка")
        picked = nil
        goHome()
        focusText()
    }
    func focusText() { let p = pane; p?.window?.makeFirstResponder(p); update() }

    enum Layer { case front, forward, backward, back }
    func order(_ k: Layer) {
        guard let me = aim, me.box.table == nil else { return }
        // Сначала те, что за текстом, потом те, что перед ним
        var l = pages.spots.filter { $0.box.table == nil }.sorted { ($0.place.behind ? 0 : 1, $0.place.z) < ($1.place.behind ? 0 : 1, $1.place.z) }
        guard let i = l.firstIndex(where: { $0.box.uid == me.box.uid }) else { return }
        l.remove(at: i)
        var under = me.place.behind, at = i
        let split = l.filter { $0.place.behind }.count
        switch k {
        case .front: at = l.count; under = false
        case .back: at = 0; under = true
        case .forward: if under, i >= split { under = false } else { at = min(l.count, i + 1); if under, at > split { at = split; under = false } }
        case .backward: if !under, i <= split { under = true } else { at = max(0, i - 1) }
        }
        l.insert(me, at: min(at, l.count))
        let base = 251658240.0
        var jobs: [Int: [FBox]] = [:]
        for (n, s) in l.enumerated() {
            let z = base + Double(n) * 1024, b = s.box.uid == me.box.uid ? under : s.place.behind
            var f = s.box
            if s.place.z != z || s.place.behind != b {
                let c = s.box.node.copy()
                var p = s.box.place; p.z = z; p.behind = b; p.write(c)
                f = FBox(c, uid: s.box.uid, page: s.box.page, note: s.box.note)
            }
            jobs[scene.store.par(s.par).location, default: []].append(f)
        }
        let u = undo
        u?.beginUndoGrouping()
        for (par, l0) in jobs { let was = floats(par), l = l0 + was.filter { $0.table != nil }; if zip(was, l).contains(where: { $0 !== $1 }) || was.count != l.count { put(l, par, "Порядок рисунков") } }
        u?.endUndoGrouping()
        update()
    }
    func nudge(_ dx: CGFloat, _ dy: CGFloat) {
        guard let s = spot, !s.place.locked else { NSSound.beep(); return }
        land(s.box.table != nil ? "Перемещение таблицы" : "Перемещение рисунка", s, sheet: s.sheet, rect: s.rect.offsetBy(dx: dx, dy: dy), angle: s.place.angle)
    }

    // MARK: В строку и обратно

    /// Рисунок из строки становится объектом на листе в том же месте. Возвращает его номер
    @discardableResult func fromLine() -> Int? {
        guard home, picked == nil, let o = pictureBox, o.node.descend("inline") != nil, let v = pictureSpot(), let sheet = v.view.superview as? Sheet else { NSSound.beep(); return nil }
        let i = sel.location, r = v.rect.offsetBy(dx: v.view.frame.minX, dy: v.view.frame.minY), k = Place.read(o.node)
        guard let b = makeFloat(o.node) else { return nil }
        let z = Art.size(o.node) ?? r.size, body = NSRect(x: r.midX - z.width / 2, y: r.midY - z.height / 2, width: z.width, height: z.height)
        let u = undo
        u?.beginUndoGrouping()
        let par = store.par(i).location
        replace(NSRange(location: i, length: 1), NSAttributedString(), "Обтекание")
        put(floats(par) + [b], par, "Обтекание")
        if let s = pages.spots.first(where: { $0.box.uid == b.uid }) { land("Обтекание", s, sheet: sheet.index, rect: body, angle: k.angle) }
        u?.endUndoGrouping()
        pick(b.uid)
        return b.uid
    }
    private func makeFloat(_ node: XNode) -> FBox? {
        let n = node.copy()
        guard let d = n.descend("drawing"), let i = d.kids.firstIndex(where: { $0.local == "inline" }) else { return nil }
        let l = d.kids[i], pre = Place.prefix(l)
        let a = XNode(pre + "anchor", l.attrs.filter { $0.k.hasPrefix("xmlns") }, l.kids.filter { ["extent", "effectExtent", "docPr", "cNvGraphicFramePr", "graphic"].contains($0.local) })
        d.kids[i] = a
        var p = Place()
        if let f = n.descend("xfrm") { p.angle = (f.dbl("rot") ?? 0) / 60000; p.flipH = f.flag("flipH") == true; p.flipV = f.flag("flipV") == true }
        if let z = Art.size(node) { p.w = Double(z.width); p.h = Double(z.height) }
        p.z = (pages.spots.map { $0.place.z }.max() ?? 251657216) + 1024
        p.locked = Place.isLocked(n)
        let k = Wrap(rawValue: Habit.text("pic.wrap") ?? "around") ?? .around
        p.set(k == .inline ? .around : k)
        if p.wrap == .shape { p.poly = contour(n) }
        p.write(n)
        return FBox(n)
    }
    /// Место в тексте, где сейчас верх объекта
    func lineSpot(_ s: FSpot) -> Int {
        guard pages.sheets.indices.contains(s.sheet), let t = pages.sheets[s.sheet].views.min(by: { abs($0.frame.midX - s.rect.midX) < abs($1.frame.midX - s.rect.midX) }) else { return s.par }
        let x = min(max(s.rect.minX - t.frame.minX, 1), t.bounds.maxX - 1), y = min(max(s.rect.minY - t.frame.minY, 1), t.bounds.maxY - 1)
        return t.characterIndexForInsertion(at: NSPoint(x: x, y: y))
    }
    private func toLine(_ s: FSpot) {
        let n = s.box.node.copy()
        guard let d = n.descend("drawing"), let i = d.kids.firstIndex(where: { $0.local == "anchor" }) else { NSSound.beep(); return }
        let a = d.kids[i], pre = Place.prefix(a)
        d.kids[i] = XNode(pre + "inline", a.attrs.filter { $0.k.hasPrefix("xmlns") } + [(k: "distT", v: "0"), (k: "distB", v: "0"), (k: "distL", v: "0"), (k: "distR", v: "0")],
                          a.kids.filter { ["extent", "effectExtent", "docPr", "cNvGraphicFramePr", "graphic"].contains($0.local) })
        let at = lineSpot(s)
        let u = undo
        u?.beginUndoGrouping()
        put(floats(s.par).filter { $0.uid != s.box.uid }, s.par, "Обтекание")
        picked = nil
        goHome()
        focusText()
        pane?.setSelectedRange(NSRange(location: at, length: 0))
        let r = sel
        put(piece("\u{FFFC}", [.dxObj: OBox(n), .attachment: Art.object(n, book, scene.part, scene.room)]), "Обтекание")
        u?.endUndoGrouping()
        pane?.setSelectedRange(NSRange(location: r.location, length: 1))
    }
    /// Новый рисунок сразу стоит как объект: у строки с курсором, текст его обтекает
    func dropFloat(_ drawing: XNode) {
        let par = store.par(sel.location).location, l = pages.layout
        guard let b = makeFloat(W("r", nil, [], [drawing])), let n = pages.natural(par) else { return }
        let g = l.glyphIndexForCharacter(at: min(sel.location, end)), line = l.lineFragmentRect(forGlyphAt: g, effectiveRange: nil)
        let same = l.view(min(sel.location, end)) === n.view
        var p = b.place
        p.hRel = "column"; p.vRel = "paragraph"; p.x = 0; p.y = same ? Double(max(0, line.minY - n.y)) : 0
        let c = b.node.copy()
        p.write(c)
        let f = FBox(c)
        put(floats(par) + [f], par, "Рисунок")
        pick(f.uid)
    }

    // MARK: Буфер

    private static var held: (node: XNode, book: Book, part: String, stamp: Int)?
    func copyPicture() {
        if let t = spot?.box.table {
            let s = t.story.store, b = NSPasteboard.general
            b.clearContents(); b.setString((s.string as NSString).substring(to: s.length - 1), forType: .string)
            keepTable(s.attributedSubstring(from: NSRange(location: 0, length: s.length - 1)), b.changeCount)
            return
        }
        if let s = spot, let k = Sketch.of(s.box, book, scene.part) {
            let out = k.reach, f = s.hull.insetBy(dx: -out, dy: -out)
            guard let cg = CGContext(data: nil, width: Int(f.width * 3) + 1, height: Int(f.height * 3) + 1, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return }
            cg.translateBy(x: 0, y: CGFloat(cg.height)); cg.scaleBy(x: 3, y: -3); cg.translateBy(x: -f.minX, y: -f.minY)
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = NSGraphicsContext(cgContext: cg, flipped: true)
            k.draw(cg, s.rect, s.place, alone: true)
            pages.drawNote(cg, s)
            NSGraphicsContext.restoreGraphicsState()
            guard let d = cg.makeImage()?.png() else { NSSound.beep(); return }
            let b = NSPasteboard.general
            b.clearContents(); b.setData(d, forType: .png)
            Editor.held = (node: s.box.output.copy(), book: book, part: scene.part, stamp: b.changeCount)
            return
        }
        guard let s = spot, let r = book.pack.rel(scene.part, s.box.picture?.rAttr("embed")), let i = book.pack.blob(r.target)?.image, let d = i.png() else { NSSound.beep(); return }
        let b = NSPasteboard.general
        b.clearContents(); b.setData(d, forType: .png)
        Editor.held = (node: s.box.node, book: book, part: scene.part, stamp: b.changeCount)
    }
    /// Рисунок, скопированный с листа, вставляется со всеми настройками и чуть сдвинутым
    func pastePicture() -> Bool {
        guard let h = Editor.held, h.stamp == NSPasteboard.general.changeCount else { return false }
        if wholeNote { goHome() }
        guard home else { return false }
        let n = h.node.copy()
        var p = Place.read(n)
        if h.book !== book { guard moveImage(n, h.book, h.part) else { return false } }
        let par = spot?.par ?? store.par(sel.location).location
        p.hAlign = nil; p.vAlign = nil; p.x += 14; p.y += 14; p.locked = false
        p.z = (pages.spots.map { $0.place.z }.max() ?? 251657216) + 1024
        p.write(n)
        let f = FBox.made(n, book, scene.part, page: p.moves ? nil : spot?.sheet)
        put(floats(par) + [f], par, "Вставка")
        pick(f.uid)
        return true
    }
    /// Рисунок из другого документа переезжает вместе с файлом
    func moveImage(_ n: XNode, _ from: Book, _ part: String) -> Bool {
        var all: [XNode] = [], ok = true
        n.walk { if $0.local == "blip" { all.append($0) } }
        for b in all {
            guard let r = from.pack.rel(part, b.rAttr("embed")), let d = try? from.pack.blob(r.target)?.bytes() else { ok = false; continue }
            let id = book.pack.addRel(now.part, kind: "image", target: book.pack.addImage(d, (r.target as NSString).pathExtension.lowercased()))
            b.attrs = b.attrs.map { $0.k.hasSuffix(":embed") ? (k: $0.k, v: id) : $0 }
            b.remove("extLst")
        }
        // Диаграмма переезжает вместе с книгой Excel
        if let c = Chart.link(n) {
            guard let p = Chart.part(n, from.pack, part).flatMap({ book.pack.takeChart(from.pack, $0) }) else { return false }
            let id = book.pack.addRel(now.part, kind: "chart", target: p)
            c.attrs = c.attrs.map { $0.k.hasSuffix(":id") ? (k: $0.k, v: id) : $0 }
        }
        // Линии рисунка от руки лежат в своей части
        if let c = Ink.content(n) {
            guard let r = from.pack.rel(part, c.rAttr("id")), let d = try? from.pack.blob(r.target)?.bytes() else { return false }
            let id = book.pack.addRel(now.part, kind: "customXml", target: book.pack.addPart(d, "word/ink/ink", "xml", Ink.type))
            c.attrs = c.attrs.map { $0.k.hasSuffix(":id") ? (k: $0.k, v: id) : $0 }
        }
        return ok
    }
    func pictureMenu() -> NSMenu {
        let m = NSMenu(), l = state.pic.locked
        func add(_ t: String, _ f: @escaping () -> Void) { m.addItem(ActionItem(T(t)) { f() }) }
        if let s = spot, s.box.table != nil {
            add("Таблица в тексте") { [weak self] in self?.tableToLine(s) }
            add("Удалить таблицу") { [weak self] in self?.deletePicture() }
            return m
        }
        if let s = mathSpot {
            if !l { add("Изменить формулу…") { [weak self] in self?.editFormula() }; add("Вернуть в текст") { [weak self] in self?.mathToLine(s) } }
            m.addItem(.separator())
        }
        add("На передний план") { [weak self] in self?.order(.front) }
        add("На уровень вперёд") { [weak self] in self?.order(.forward) }
        add("На уровень назад") { [weak self] in self?.order(.backward) }
        add("На задний план") { [weak self] in self?.order(.back) }
        m.addItem(.separator())
        add(l ? "Разблокировать" : "Заблокировать") { [weak self] in self?.lockPicture() }
        if !l { if pictureBox != nil { add(hasChart ? "Изменить данные…" : "Коррекция…") { [weak self] in if self?.hasChart == true { self?.editChart() } else { self?.adjustPicture() } } }; add(mathSpot != nil ? "Удалить формулу" : "Удалить рисунок") { [weak self] in self?.deletePicture() } }
        return m
    }

    // MARK: Спасение при правке текста

    /// Рисунки абзацев, концы которых сейчас удалят. Вместе с текстом уходит только абзац, выбранный целиком
    func atRisk(_ r: NSRange) -> [FBox] {
        guard home, r.length > 0 else { return [] }
        var out: [FBox] = []
        for p in store.pars(r) where NSMaxRange(p) <= NSMaxRange(r) {
            for b in floats(p.location) where p.location < r.location || r.length == 1 || !b.place.moves { out.append(b) }
        }
        return out
    }
    func rescue(_ l: [FBox], _ at: Int) {
        let i = min(at, end), have = Set(pages.boxes().map { $0.box.uid }), lost = l.filter { !have.contains($0.uid) }
        if !lost.isEmpty { put(floats(i) + lost, i, "Набор") }
    }
    func rebind(_ l: [FBox], from a: Int, to b: Int) { put([], a, "Набор"); put(l, b, "Набор") }
    /// Перед записью: рисунок, который остаётся на странице, привязывается к абзацу с этой страницы — иначе Word поставит его на другую
    func ready() -> NSAttributedString {
        let far = pages.spots.filter { s in !s.place.moves && pages.natural(s.par).flatMap { ($0.view.superview as? Sheet)?.index } != s.sheet }
        guard !far.isEmpty else { return scene.store }
        let m = NSMutableAttributedString(attributedString: scene.store)
        func set(_ par: Int, _ l: [FBox]) {
            let r = NSRange(location: NSMaxRange(m.par(par)) - 1, length: 1)
            if l.isEmpty { m.removeAttribute(.dxFloat, range: r) } else { m.addAttribute(.dxFloat, value: FList(l), range: r) }
        }
        func get(_ par: Int) -> [FBox] { (m.at(.dxFloat, NSMaxRange(m.par(par)) - 1) as FList?)?.list ?? [] }
        for s in far {
            let to = anchor(s, s.sheet, s.rect, false).0
            guard to != s.par else { continue }
            set(s.par, get(s.par).filter { $0.uid != s.box.uid }); set(to, get(to) + [s.box])
        }
        return m
    }
}
