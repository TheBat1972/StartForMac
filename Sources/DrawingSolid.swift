import AppKit
import SwiftUI
import CoreImage
import Metal

// Объём и поворот рисунка в «Рисунке»: толщина, скосы, контур, свет, поворот в пространстве. Итог — готовая картинка.
// Код взят из «Презентации» (Office/Presentation/Sources/Solid.swift и SolidMesh.swift); имена начинаются с D.

struct DSolid: Equatable {
    var camera = "orthographicFront"
    var lat = 0.0, lon = 0.0, rev = 0.0        // градусы, −180…180
    var fov = 0.0                               // угол обзора; 0 — без перспективы
    var depth = 0.0                             // толщина, пт
    var side: DRGBA?                             // цвет граней; nil — серый
    var contour = 0.0
    var contourColor: DRGBA?
    var bevel = ""                              // вид скоса; пусто — без скоса
    var bevelW = 6.0, bevelH = 6.0
    var material = "warmMatte"
    var light = "t"

    var isTurned: Bool { lat != 0 || lon != 0 || rev != 0 || skew != nil }
    var isFlat: Bool { !isTurned && depth == 0 && contour == 0 && bevel.isEmpty }

    /// Готовые ракурсы PowerPoint: широта, долгота, вращение в 1/60000 градуса. Файл может назвать только ракурс, без углов
    static let cameras: [String: (Double, Double, Double)] = [
        "isometricBottomDown": (2124000, 18882000, 17988000), "isometricBottomUp": (2124000, 2718000, 3612000),
        "isometricLeftDown": (2100000, 2700000, 0), "isometricLeftUp": (19500000, 2700000, 0),
        "isometricOffAxis1Left": (1080000, 3840000, 0), "isometricOffAxis1Right": (1080000, 20040000, 0), "isometricOffAxis1Top": (18078000, 18390000, 3456000),
        "isometricOffAxis2Left": (1080000, 1560000, 0), "isometricOffAxis2Right": (1080000, 17760000, 0), "isometricOffAxis2Top": (18078000, 3210000, 18144000),
        "isometricOffAxis3Bottom": (3522000, 18390000, 18144000), "isometricOffAxis3Left": (20520000, 3840000, 0), "isometricOffAxis3Right": (20520000, 20040000, 0),
        "isometricOffAxis4Bottom": (3522000, 3210000, 3456000), "isometricOffAxis4Left": (20520000, 1560000, 0), "isometricOffAxis4Right": (20520000, 17760000, 0),
        "isometricRightDown": (19500000, 18900000, 0), "isometricRightUp": (2100000, 18900000, 0),
        "isometricTopDown": (19476000, 2718000, 17988000), "isometricTopUp": (19476000, 18882000, 3612000),
        "perspectiveAbove": (20400000, 0, 0), "perspectiveBelow": (1200000, 0, 0), "perspectiveLeft": (0, 1200000, 0), "perspectiveRight": (0, 20400000, 0),
        "perspectiveAboveLeftFacing": (2358000, 858000, 20466000), "perspectiveAboveRightFacing": (2358000, 20742000, 1134000),
        "perspectiveContrastingLeftFacing": (624000, 2634000, 21384000), "perspectiveContrastingRightFacing": (624000, 18966000, 216000),
        "perspectiveHeroicExtremeLeftFacing": (486000, 2070000, 21426000), "perspectiveHeroicExtremeRightFacing": (486000, 19530000, 174000),
        "perspectiveHeroicLeftFacing": (20940000, 858000, 156000), "perspectiveHeroicRightFacing": (20940000, 20742000, 21444000),
        "perspectiveRelaxed": (18576000, 0, 0), "perspectiveRelaxedModerately": (19488000, 0, 0)]

    static func degrees(_ v: Double) -> Double {
        var d = (v / 60000).truncatingRemainder(dividingBy: 360)
        if d > 180 { d -= 360 } else if d < -180 { d += 360 }
        return d
    }

    /// Косая проекция: перед остаётся прямым, толщина уходит в сторону
    var skew: (Double, Double)? {
        let old = camera.hasPrefix("legacyOblique")
        guard old || camera.hasPrefix("oblique") else { return nil }
        let k = old ? 0.5 : 0.3
        var x = 0.0, y = 0.0
        if camera.contains("Left") { x = -1 } else if camera.contains("Right") { x = 1 }
        if camera.contains("Top") { y = 1 } else if camera.contains("Bottom") { y = -1 }
        guard x != 0 || y != 0 else { return nil }
        let n = (x * x + y * y).squareRoot()
        return (x / n * k, y / n * k)
    }

    /// Матовый блеск боковых граней: доля белого поверх цвета. Измерен по снимку PowerPoint на чёрной толщине:
    /// у грани, развёрнутой вдоль света, около 65 %, у стоящей поперёк — ноль. На лицевой стороне и скосе его нет
    func gloss(_ n: (Double, Double, Double)) -> Double {
        if ["flat", "matte", "legacyMatte", "metal", "legacyMetal"].contains(material) { return 0 }      // у металла свой блик
        let turns: [String: Double] = ["t": 0, "tl": 45, "l": 90, "bl": 135, "b": 180, "br": -135, "r": -90, "tr": -45]
        let a = (turns[light] ?? 0) * Double.pi / 180
        let along: Double = abs(n.0 * sin(a) + n.1 * cos(a))
        return 0.65 * pow(min(1, along), 1.25)
    }

    /// Профиль скоса: t = 0 у края, 1 — где скос кончается
    func profile(_ t: Double) -> Double {
        switch bevel {
        case "angle": return t
        case "softRound": return (1 - cos(Double.pi * t)) / 2
        case "relaxedInset": return t < 0.5 ? 0.35 * sin(Double.pi * t) : 0.35 + 0.65 * (t - 0.5) * 2
        case "slope": return t * t
        case "convex": return sin(Double.pi * t)
        case "coolSlant": return min(1, t * 1.8)
        case "cross": return t < 0.5 ? 0 : min(1, (t - 0.5) * 5)
        case "hardEdge": return min(1, t * 4)
        case "riblet": let s = sin(2 * Double.pi * t); return s * s
        case "artDeco": let k = (t * 3).rounded(.down); return min(1, (k + min(1, (t * 3 - k) * 3)) / 3)
        case "divot": return 1 - (1 - t * t).squareRoot()
        default: return (1 - (1 - t) * (1 - t)).squareRoot()
        }
    }
}

/// Проекция точки объекта на слайд. Центр объекта остаётся на месте
struct DSolidCamera {
    private let m: [Double]
    private let raw: [Double]
    let cx: Double, cy: Double, dist: Double      // dist = 0 — без перспективы
    private let kx: Double, ky: Double

    init(_ s: DSolid, _ f: CGRect) {
        // Порядок как в PowerPoint: вокруг вертикальной оси, вокруг горизонтальной, затем в плоскости экрана
        let a = s.lon * Double.pi / 180, b = s.lat * Double.pi / 180, g = s.rev * Double.pi / 180
        let ca = cos(a), sa = sin(a), cb = cos(b), sb = sin(b), cg = cos(g), sg = sin(g)
        let x: [Double] = [ca, 0, -sa]
        let y: [Double] = [-sb * sa, cb, -sb * ca]
        let z: [Double] = [cb * sa, sb, cb * ca]
        var r: [Double] = []
        for i in 0..<3 { r.append(x[i] * cg - y[i] * sg) }
        for i in 0..<3 { r.append(x[i] * sg + y[i] * cg) }
        r += z
        raw = r
        kx = s.skew?.0 ?? 0; ky = s.skew?.1 ?? 0
        for i in 0..<3 { r[i] -= kx * z[i]; r[3 + i] -= ky * z[i] }
        m = r
        cx = Double(f.midX); cy = Double(f.midY)
        // Удаление камеры сверено с PowerPoint по снимку: диагональ, делённая на тангенс половины угла обзора
        let diagonal = Double(hypot(f.width, f.height))
        dist = s.fov > 0 ? max(diagonal * 0.65, diagonal / tan(min(s.fov, 150) * Double.pi / 360)) : 0
    }

    var facing: Bool { raw[8] > 0 }
    var matrix: [Double] { m }       // проекция
    var turn: [Double] { raw }       // поворот нормалей

    /// Точка слайда (y вниз) на глубине z → место на слайде и близость к зрителю
    func project(_ p: CGPoint, _ z: Double) -> (p: CGPoint, near: Double) {
        let x = Double(p.x) - cx, y = cy - Double(p.y)
        let u: Double = m[0] * x + m[1] * y + m[2] * z
        let v: Double = m[3] * x + m[4] * y + m[5] * z
        let w: Double = m[6] * x + m[7] * y + m[8] * z
        let k: Double = dist > 0 ? dist / max(dist * 0.05, dist - w) : 1
        return (CGPoint(x: cx + u * k, y: cy - v * k), w)
    }

    /// Во сколько раз перспектива увеличивает точку, если её близость — near
    func factor(_ near: Double) -> Double { dist > 0 ? dist / max(dist * 0.05, dist - near) : 1 }

    /// Нормаль после поворота; вход — направление на слайде (y вниз) и к зрителю
    func normal(_ nx: Double, _ ny: Double, _ nz: Double = 0) -> (Double, Double, Double) {
        let x: Double = raw[0] * nx - raw[1] * ny + raw[2] * nz
        let y: Double = raw[3] * nx - raw[4] * ny + raw[5] * nz
        let z: Double = raw[6] * nx - raw[7] * ny + raw[8] * nz
        return (x, y, z)
    }
    func sees(_ n: (Double, Double, Double), at p: CGPoint, _ z: Double = 0) -> Bool {
        guard dist > 0 else { return n.0 * kx + n.1 * ky + n.2 > 1e-6 }
        let x = Double(p.x) - cx, y = cy - Double(p.y)
        let u: Double = m[0] * x + m[1] * y + m[2] * z
        let v: Double = m[3] * x + m[4] * y + m[5] * z
        let w: Double = m[6] * x + m[7] * y + m[8] * z
        return -u * n.0 - v * n.1 + (dist - w) * n.2 > 1e-6
    }

    /// Без перспективы плоскость переходит в плоскость простым преобразованием: текст остаётся векторным
    var affine: CGAffineTransform {
        let a = m[0], b = -m[3], c = -m[1], d = m[4]
        return CGAffineTransform(a: CGFloat(a), b: CGFloat(b), c: CGFloat(c), d: CGFloat(d), tx: CGFloat(cx - a * cx - c * cy), ty: CGFloat(cy - b * cx - d * cy))
    }
}

/// Контур, разбитый на отрезки
struct DSolidLoop {
    let pts: [CGPoint]
    let out: [CGPoint]      // наружная нормаль каждого отрезка (y вниз)

    /// Рисунок — всегда прямоугольник
    static func of(_ r: CGRect) -> DSolidLoop {
        DSolidLoop(pts: [CGPoint(x: r.minX, y: r.minY), CGPoint(x: r.maxX, y: r.minY), CGPoint(x: r.maxX, y: r.maxY), CGPoint(x: r.minX, y: r.maxY)],
                  out: [CGPoint(x: 0, y: -1), CGPoint(x: 1, y: 0), CGPoint(x: 0, y: 1), CGPoint(x: -1, y: 0)])
    }

    /// Точка контура, сдвинутая внутрь на d
    func inner(_ j: Int, _ d: CGFloat) -> CGPoint {
        let n = pts.count, p = pts[j % n], u = out[(j + n - 1) % n], v = out[j % n]
        let k = max(0.35, 1 + u.x * v.x + u.y * v.y)
        return CGPoint(x: p.x - (u.x + v.x) / k * d, y: p.y - (u.y + v.y) / k * d)
    }
}

/// Рисунок с объёмом. Размеры объёма отсчитываются от рисунка, у которого длинная сторона 480 пунктов, как на слайде:
/// поэтому один и тот же скос выглядит одинаково у маленькой и у большой картинки
enum DSolidRender {
    private static let ci = CIContext(options: nil)
    private static let side = 480.0

    private static func frame(_ i: CGImage) -> CGRect {
        let k = side / Double(max(i.width, i.height))
        return CGRect(x: 0, y: 0, width: Double(i.width) * k, height: Double(i.height) * k)
    }

    /// Показ в окне: весь объект по центру
    static func preview(_ i: CGImage, _ s: DSolid, alpha: Double, _ width: Int, _ height: Int) -> CGImage? {
        let f = frame(i), d = max(10, Double(hypot(f.width, f.height)) + (s.depth + (s.bevel.isEmpty ? 0 : s.bevelH)) * 0.7)
        let k = min(Double(width) / (d * 1.08), Double(height) / (d * 0.98)), w = Double(width) / k, h = Double(height) / k
        return bitmap(CGRect(x: Double(f.midX) - w / 2, y: Double(f.midY) - h / 2, width: w, height: h), k) { draw($0, i, f, s, k, alpha) }
    }

    /// Итог в полном размере, без пустых полей вокруг
    static func finish(_ i: CGImage, _ s: DSolid, alpha: Double) -> DAdjustResult? {
        if s.isFlat {
            if alpha >= 1 { return DAdjustResult(image: i, dx: 0, dy: 0) }
            let r = CGRect(x: 0, y: 0, width: i.width, height: i.height)
            return bitmap(r, 1) { flat($0, i, r, alpha) }.map { DAdjustResult(image: $0, dx: 0, dy: 0) }
        }
        let f = frame(i), cam = DSolidCamera(s, f), loop = DSolidLoop.of(f)
        // Куда может дойти объект: углы лицевой стороны, скоса и задней стенки вместе с контуром
        var box = CGRect.null
        let lift: Double = s.bevel.isEmpty ? 0 : s.bevelH
        for z: Double in [0, lift, -lift, -s.depth - lift] {
            for j in 0..<4 { box = box.union(CGRect(origin: cam.project(loop.inner(j, -CGFloat(s.contour)), z).p, size: .zero)) }
        }
        box = box.insetBy(dx: -1, dy: -1)
        let own = Double(max(i.width, i.height)) / side, k = min(own, 8000 / Double(max(box.width, box.height)))
        guard let g = bitmap(box, k, { draw($0, i, f, s, k, alpha) }), let t = trimmed(g) else { return nil }
        // Середина итога относительно середины исходного рисунка
        let kx = CGFloat(g.width) / box.width, ky = CGFloat(g.height) / box.height
        let mx = box.minX + t.midX / kx, my = box.minY + t.midY / ky
        guard let c = g.cropping(to: t) else { return nil }
        return DAdjustResult(image: c, dx: (mx - f.midX) * CGFloat(own), dy: (my - f.midY) * CGFloat(own))
    }

    /// Прямоугольник, вне которого картинка пуста (строки сверху вниз)
    private static func trimmed(_ i: CGImage) -> CGRect? {
        guard let d = i.dataProvider?.data, let p = CFDataGetBytePtr(d) else { return nil }
        let w = i.width, h = i.height, row = i.bytesPerRow
        var x0 = w, x1 = -1, y0 = h, y1 = -1
        for y in 0..<h {
            let line = p + y * row
            var a = 0
            while a < w, line[a * 4 + 3] < 8 { a += 1 }
            if a == w { continue }
            var b = w - 1
            while b > a, line[b * 4 + 3] < 8 { b -= 1 }
            x0 = min(x0, a); x1 = max(x1, b); y0 = min(y0, y); y1 = y
        }
        return x1 < 0 ? nil : CGRect(x: x0, y: y0, width: x1 - x0 + 1, height: y1 - y0 + 1)
    }

    private static func flat(_ c: CGContext, _ i: CGImage, _ r: CGRect, _ alpha: Double) {
        c.saveGState()
        c.interpolationQuality = .high
        c.setAlpha(CGFloat(alpha))
        dDrawImage(c, i, r)
        c.restoreGState()
    }

    private static func draw(_ cg: CGContext, _ i: CGImage, _ f: CGRect, _ s: DSolid, _ k: Double, _ alpha: Double) {
        let cam = DSolidCamera(s, f), loops = [DSolidLoop.of(f)]
        // Лицевая сторона стоит на месте, скос и толщина уходят от неё назад
        let width = min(s.bevelW, Double(min(f.width, f.height)) / 2)
        let rounded = !s.bevel.isEmpty && width > 0.2 && cam.facing
        let base = s.bevel.isEmpty ? 0 : -s.bevelH * s.profile(1)
        if s.depth > 0 { drawSides(cg, s, cam, loops, s.side ?? .edge, from: base) }
        if !cam.facing, s.depth > 0 { return }      // видна задняя стенка, она уже нарисована
        if s.contour > 0 { drawContour(cg, s, cam, loops, base) }

        let pad = max(8, max(f.width, f.height) * 0.06), area = f.insetBy(dx: -pad, dy: -pad)
        let rich = min(k * 1.6, 8000 / Double(max(area.width, area.height)))      // заготовка с запасом: ближний край перспектива увеличивает
        let metal = ["metal", "legacyMetal"].contains(s.material)
        // В перспективе и у металла видеокарта рисует скос вместе с лицевой стороной
        let whole = cam.dist > 0 || metal
        var mesh: (CGImage, CGRect)?, hole: (CGImage, CGRect)?
        if rounded, let t = bitmap(area, rich, { flat($0, i, f, alpha) }) {
            mesh = DSolidMesh.bevel(s, cam, loops, width: width, texture: t, area: area, k, part: whole ? .whole : .bevel)
            if mesh != nil, !whole, let m = DSolidMesh.bevel(s, cam, loops, width: width, texture: t, area: area, k, part: .mask) { hole = gray(m.0).map { ($0, m.1) } }
        }
        if let m = mesh, whole { put(cg, m); return }
        // Свет падает и на лицевую сторону: наклонённая от него темнее. Просто повёрнутый плоский рисунок цвета не меняет
        let plain = s.bevel.isEmpty && s.depth == 0 && s.contour == 0
        let front = DSolidLight(s).at(cam.normal(0, 0, 1))
        let shine = plain ? 0 : min(0.9, front.s), bright = plain ? 1 : min(1, front.d / (1 - shine))
        let face: (CGContext) -> Void = { c in
            c.saveGState()
            if bright < 0.995 || shine > 0.005 {
                c.beginTransparencyLayer(auxiliaryInfo: nil)
                flat(c, i, f, alpha)
                c.setBlendMode(.sourceAtop)
                c.setFillColor(CGColor(gray: 0, alpha: CGFloat(1 - bright)))
                c.fill(area)
                c.setFillColor(CGColor(gray: 1, alpha: CGFloat(shine)))
                c.fill(area)
                c.endTransparencyLayer()
            } else { flat(c, i, f, alpha) }
            c.restoreGState()
        }
        if cam.dist == 0 {
            let t = cam.affine
            if abs(t.a * t.d - t.b * t.c) > 0.0005 {   // иначе повёрнут ребром
                cg.saveGState()
                if let h = hole {       // лицевая сторона чуть заходит под скос, чтобы между ними не было шва
                    cg.translateBy(x: h.1.minX, y: h.1.maxY); cg.scaleBy(x: 1, y: -1)
                    cg.clip(to: CGRect(origin: .zero, size: h.1.size), mask: h.0)
                    cg.scaleBy(x: 1, y: -1); cg.translateBy(x: -h.1.minX, y: -h.1.maxY)
                }
                cg.concatenate(t)
                face(cg)
                cg.restoreGState()
            }
        } else if let t = bitmap(area, rich, face), let w = warp(t, area, cam, k) {
            // Перспектива: лицевая сторона рисуется в картинку и натягивается на четыре угла
            put(cg, w)
        }
        if let m = mesh { put(cg, m) }
    }

    /// Рисование участка в картинку: k точек картинки на пункт, начало слева сверху
    private static func bitmap(_ area: CGRect, _ k: Double, _ body: (CGContext) -> Void) -> CGImage? {
        let w = max(1, Int((Double(area.width) * k).rounded(.up))), h = max(1, Int((Double(area.height) * k).rounded(.up)))
        guard let c = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        c.translateBy(x: 0, y: CGFloat(h)); c.scaleBy(x: CGFloat(w) / area.width, y: -CGFloat(h) / area.height)
        c.translateBy(x: -area.minX, y: -area.minY)
        body(c)
        return c.makeImage()
    }

    /// Белое на чёрном без прозрачности: такой картинкой можно ограничить рисование
    private static func gray(_ i: CGImage) -> CGImage? {
        guard let c = CGContext(data: nil, width: i.width, height: i.height, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return nil }
        let r = CGRect(x: 0, y: 0, width: i.width, height: i.height)
        c.setFillColor(gray: 0, alpha: 1); c.fill(r)
        c.draw(i, in: r)
        return c.makeImage()
    }

    private static func put(_ cg: CGContext, _ i: (CGImage, CGRect)) {
        cg.saveGState()
        cg.interpolationQuality = .high
        cg.translateBy(x: i.1.minX, y: i.1.maxY); cg.scaleBy(x: 1, y: -1)
        cg.draw(i.0, in: CGRect(origin: .zero, size: i.1.size))
        cg.restoreGState()
    }

    /// Контур идёт снаружи по основанию скоса; сквозь прозрачный рисунок он виден целиком
    private static func drawContour(_ cg: CGContext, _ s: DSolid, _ cam: DSolidCamera, _ loops: [DSolidLoop], _ base: Double) {
        let color = s.contourColor ?? .black
        cg.saveGState()
        cg.setFillColor(color.cg)
        for loop in loops {
            cg.beginPath()
            cg.addLines(between: loop.pts.indices.map { cam.project(loop.inner($0, -CGFloat(s.contour)), base).p }); cg.closePath()
            cg.addLines(between: loop.pts.map { cam.project($0, base).p }); cg.closePath()
            cg.fillPath(using: .evenOdd)
        }
        cg.restoreGState()
    }

    private static func warp(_ g: CGImage, _ area: CGRect, _ cam: DSolidCamera, _ k: Double) -> (CGImage, CGRect)? {
        let tl = cam.project(CGPoint(x: area.minX, y: area.minY), 0).p, tr = cam.project(CGPoint(x: area.maxX, y: area.minY), 0).p
        let br = cam.project(CGPoint(x: area.maxX, y: area.maxY), 0).p, bl = cam.project(CGPoint(x: area.minX, y: area.maxY), 0).p
        let xs = [tl.x, tr.x, br.x, bl.x], ys = [tl.y, tr.y, br.y, bl.y]
        // Края — по целым точкам экрана, иначе картинка при выводе размылась бы ещё раз
        let g1 = CGFloat(k)
        let x0 = (xs.min()! * g1).rounded(.down) / g1, x1 = (xs.max()! * g1).rounded(.up) / g1
        let y0 = (ys.min()! * g1).rounded(.down) / g1, y1 = (ys.max()! * g1).rounded(.up) / g1
        guard x1 - x0 > 0.5, y1 - y0 > 0.5 else { return nil }
        let q = CGFloat(min(k, 8000 / Double(max(x1 - x0, y1 - y0))))
        func v(_ p: CGPoint) -> CIVector { CIVector(x: (p.x - x0) * q, y: (y1 - p.y) * q) }
        let out = CIImage(cgImage: g).applyingFilter("CIPerspectiveTransform", parameters: ["inputTopLeft": v(tl), "inputTopRight": v(tr), "inputBottomRight": v(br), "inputBottomLeft": v(bl)])
        let size = CGRect(x: 0, y: 0, width: ((x1 - x0) * q).rounded(.up), height: ((y1 - y0) * q).rounded(.up))
        guard let i = ci.createCGImage(out, from: size, format: .RGBA8, colorSpace: CGColorSpace(name: CGColorSpace.sRGB)!) else { return nil }
        // Размер округлён до целых точек, поэтому место считается от нижнего края
        let w = size.width / q, h = size.height / q
        return (i, CGRect(x: x0, y: y1 - h, width: w, height: h))
    }

    private static func drawSides(_ cg: CGContext, _ s: DSolid, _ cam: DSolidCamera, _ loops: [DSolidLoop], _ color: DRGBA, from top: Double) {
        struct Quad { let near: Double; let p: [CGPoint]; let color: DRGBA }
        let light = DSolidLight(s)
        func tint(_ n: (Double, Double, Double)) -> DRGBA {
            let c = light.paint(color, n), g = s.gloss(n)
            return DRGBA(r: c.r + (1 - c.r) * g, g: c.g + (1 - c.g) * g, b: c.b + (1 - c.b) * g, a: c.a)
        }
        /// Направление в вершине: на плавной дуге — среднее двух отрезков, на углу — своё у каждого
        func soft(_ a: CGPoint, _ b: CGPoint) -> CGPoint {
            guard a.x * b.x + a.y * b.y > 0.8 else { return a }
            let x = a.x + b.x, y = a.y + b.y, l = max(hypot(x, y), 1e-6)
            return CGPoint(x: x / l, y: y / l)
        }
        var quads: [Quad] = []
        let total = loops.reduce(0) { $0 + $1.pts.count }
        for loop in loops {
            let m = loop.pts.count
            for i in loop.pts.indices {
                let a = loop.pts[i], b = loop.pts[(i + 1) % m], o = loop.out[i]
                guard cam.sees(cam.normal(Double(o.x), Double(o.y)), at: a, top) else { continue }
                // Дуга состоит из отрезков: свет вдоль каждого меняется плавно, без ступенек
                let na = soft(o, loop.out[(i + m - 1) % m]), nb = soft(o, loop.out[(i + 1) % m])
                let even = abs(na.x - nb.x) + abs(na.y - nb.y) < 0.01
                let parts = even || total > 1200 ? 1 : 6
                for j in 0..<parts {
                    let t0 = CGFloat(j) / CGFloat(parts), t1 = CGFloat(j + 1) / CGFloat(parts), tm = (t0 + t1) / 2
                    let p0 = CGPoint(x: a.x + (b.x - a.x) * t0, y: a.y + (b.y - a.y) * t0)
                    let p1 = CGPoint(x: a.x + (b.x - a.x) * t1, y: a.y + (b.y - a.y) * t1)
                    let nx = na.x + (nb.x - na.x) * tm, ny = na.y + (nb.y - na.y) * tm, l = max(hypot(nx, ny), 1e-6)
                    let q = [cam.project(p0, top), cam.project(p1, top), cam.project(p1, top - s.depth), cam.project(p0, top - s.depth)]
                    let near: Double = q[0].near + q[1].near + q[2].near + q[3].near
                    quads.append(Quad(near: near, p: q.map { $0.p }, color: tint(cam.normal(Double(nx / l), Double(ny / l)))))
                }
            }
        }
        quads.sort { $0.near < $1.near }
        cg.saveGState()
        cg.setLineWidth(0.4); cg.setLineJoin(.round)
        for q in quads {
            // Тонкая обводка своим же цветом закрывает щели между соседними гранями
            cg.setFillColor(q.color.cg); cg.setStrokeColor(q.color.cg)
            cg.beginPath(); cg.addLines(between: q.p); cg.closePath()
            cg.drawPath(using: .fillStroke)
        }
        if !cam.facing {
            let c = light.paint(color, cam.normal(0, 0, -1))
            cg.setFillColor(c.cg)
            cg.beginPath()
            for loop in loops { cg.addLines(between: loop.pts.map { cam.project($0, top - s.depth).p }); cg.closePath() }
            cg.fillPath(using: .evenOdd)
        }
        cg.restoreGState()
    }
}

// MARK: - Окно

final class DSolidModel: ObservableObject {
    @Published var s: DSolid { didSet { if oldValue != s { refresh() } } }
    @Published var preview: CGImage?
    @Published var thumbs: [String: CGImage] = [:]
    let before: DSolid
    var render: ((DSolid, Int, Int) -> CGImage?)?
    private var waiting = false
    var changed: Bool { s != before }

    init(_ s: DSolid) { self.s = s; before = s }

    /// За один проход цикла событий — одна картинка, сколько бы раз ни сдвинулся ползунок
    func refresh() {
        guard !waiting else { return }
        waiting = true
        DispatchQueue.main.async { [weak self] in
            guard let m = self else { return }
            m.waiting = false
            if let i = m.render?(m.s, 1240, 900) { m.preview = i }
        }
    }

    /// Образцы рисуются на самом объекте, по одному, чтобы окно не замирало
    func samples(_ list: [DSolidPreset]) {
        guard let p = list.first else { return }
        var x = s; p.apply(&x)
        if let i = render?(x, 168, 116) { thumbs[p.id] = i }
        DispatchQueue.main.async { [weak self] in self?.samples(Array(list.dropFirst())) }
    }
}

struct DSolidPreset {
    let id: String, name: String
    let apply: (inout DSolid) -> Void

    private static func view(_ camera: String, _ name: String, fov: Double = 45) -> DSolidPreset {
        DSolidPreset(id: camera, name: name) { s in
            let a = DSolid.cameras[camera] ?? (0, 0, 0)
            s.camera = camera
            s.lat = DSolid.degrees(a.0); s.lon = DSolid.degrees(a.1); s.rev = DSolid.degrees(a.2)
            s.fov = camera.hasPrefix("perspective") ? fov : 0
        }
    }
    static let views: [DSolidPreset] = [
        view("orthographicFront", "Прямо"), view("perspectiveLeft", "Лицом влево"), view("perspectiveRight", "Лицом вправо"),
        view("perspectiveContrastingLeftFacing", "Сильнее влево"), view("perspectiveContrastingRightFacing", "Сильнее вправо"),
        view("perspectiveHeroicExtremeLeftFacing", "Крупно влево", fov: 80), view("perspectiveHeroicExtremeRightFacing", "Крупно вправо", fov: 80),
        view("perspectiveAbove", "Чуть назад"), view("perspectiveBelow", "Чуть вперёд"),
        view("perspectiveRelaxedModerately", "Наклон назад"), view("perspectiveRelaxed", "Лежит"),
        view("isometricLeftDown", "Изометрия слева"), view("isometricRightUp", "Изометрия справа"), view("isometricTopUp", "Изометрия, пол"),
        view("isometricOffAxis1Left", "Боком слева"), view("isometricOffAxis2Right", "Боком справа"),
        view("obliqueTopRight", "Косо вправо"), view("obliqueTopLeft", "Косо влево")]

    private static func form(_ id: String, _ name: String, bevel: String = "", _ size: Double = 6, depth: Double = 0, material: String = "warmMatte", turn: String? = nil) -> DSolidPreset {
        DSolidPreset(id: id, name: name) { s in
            s.bevel = bevel; s.depth = depth; s.material = material
            if !bevel.isEmpty { s.bevelW = size; s.bevelH = size }
            // Толщину спереди не видно: если объект ещё не повёрнут, поворачиваем
            if let t = turn, !s.isTurned, let v = views.first(where: { $0.id == t }) { v.apply(&s) }
        }
    }
    static let forms: [DSolidPreset] = [
        form("none", "Без объёма"), form("soft", "Мягкий край", bevel: "softRound", 6), form("button", "Кнопка", bevel: "circle", 12),
        form("angle", "Фаска", bevel: "angle", 8), form("inset", "Вставка", bevel: "relaxedInset", 9), form("metal", "Металл", bevel: "circle", 9, material: "metal"),
        form("plastic", "Пластик", bevel: "convex", 14, material: "plastic"), form("plate", "Плитка", bevel: "circle", 3, depth: 14, turn: "perspectiveContrastingLeftFacing"),
        form("bar", "Брусок", depth: 40, turn: "isometricLeftDown"), form("ledge", "Выступ", depth: 60, turn: "obliqueTopRight")]
}

/// Карточка настроек с цветным значком
struct DSolidCard<V: View>: View {
    let icon: String, title: String, tint: Color
    @ViewBuilder let content: () -> V
    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 7) {
                DSym(icon).font(.system(size: 11, weight: .semibold)).foregroundColor(.white).frame(width: 22, height: 22).background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(tint))
                Text(T(title)).font(.system(size: 12.5, weight: .semibold))
            }
            content()
        }
        .padding(10).frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(DTheme.card))
        .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).stroke(DTheme.line, lineWidth: 0.75))
    }
}

struct DSolidRow: View {
    let title: String
    @Binding var v: Double
    let range: ClosedRange<Double>
    let tint: Color
    var unit = "пт"
    var zero = 0.0
    var body: some View {
        HStack(spacing: 7) {
            Text(T(title)).font(.system(size: 11.5)).foregroundColor(v == zero ? .primary : tint).frame(width: 92, alignment: .leading)
                .contentShape(Rectangle()).onTapGesture(count: 2) { v = zero }.help(T("Двойной щелчок по названию — сбросить"))
            Slider(value: Binding(get: { min(max(v, range.lowerBound), range.upperBound) }, set: { v = $0.rounded() }), in: range).controlSize(.small)
            DNumberField(value: v, digits: 0) { v = min(max($0, range.lowerBound), range.upperBound) }.frame(width: 42, height: 20)
            Text(T(unit)).font(.system(size: 10.5)).foregroundColor(.secondary).frame(width: 14, alignment: .leading)
        }
    }
}

/// Рисунок скоса в разрезе
struct DBevelSample: View {
    let kind: String
    var body: some View {
        Canvas { c, size in
            var s = DSolid(); s.bevel = kind
            let w = Double(size.width), h = Double(size.height)
            var p = Path()
            p.move(to: CGPoint(x: 3, y: h - 3))
            if kind.isEmpty { p.addLine(to: CGPoint(x: 3, y: 6)) } else {
                for i in 0...24 {
                    let t = Double(i) / 24
                    p.addLine(to: CGPoint(x: 3 + t * w * 0.5, y: h - 6 - s.profile(t) * (h - 12)))
                }
            }
            let top: Double = kind.isEmpty ? 6 : h - 6 - s.profile(1) * (h - 12)
            p.addLine(to: CGPoint(x: w - 3, y: top)); p.addLine(to: CGPoint(x: w - 3, y: h - 3)); p.closeSubpath()
            c.fill(p, with: .color(DTint.violet.opacity(0.28)))
            c.stroke(p, with: .color(DTint.violet), lineWidth: 1.2)
        }.frame(width: 40, height: 24)
    }
}

/// Левая часть окна: настройки объёма или поворота
struct DSolidSide: View {
    @ObservedObject var m: DSolidModel
    let turn: Bool
    private static let bevels: [(id: String, name: String)] = [
        ("", "Без скоса"), ("circle", "Круглый"), ("softRound", "Мягкий"), ("angle", "Фаска"), ("relaxedInset", "Вставка"), ("slope", "Вогнутый"),
        ("convex", "Валик"), ("coolSlant", "Срез"), ("cross", "Уступ"), ("riblet", "Рёбра"), ("hardEdge", "Жёсткий"), ("artDeco", "Ступени")]
    private static let materials: [(id: String, name: String)] = [("matte", "Матовый"), ("warmMatte", "Обычный"), ("plastic", "Пластик"), ("metal", "Металл"), ("flat", "Плоский")]
    private static let lamps = ["tl", "t", "tr", "l", "", "r", "bl", "b", "br"]

    private var form: some View {
        VStack(spacing: 10) {
            DSolidCard(icon: "cube.fill", title: "Толщина рисунка", tint: DTint.violet) {
                DSolidRow(title: "Глубина", v: $m.s.depth, range: 0...300, tint: DTint.violet)
                HStack {
                    Text(T("Цвет граней")).font(.system(size: 11.5))
                    ColorPicker("", selection: Binding(get: { Color(nsColor: (m.s.side ?? .edge).ns) }, set: { m.s.side = DRGBA($0) }), supportsOpacity: false).labelsHidden().help(T("Цвет граней"))
                    Spacer()
                    Button(T("Обычный")) { m.s.side = nil }.controlSize(.small).disabled(m.s.side == nil)
                }
                if m.s.depth > 0 && !m.s.isTurned {
                    Label(T("Спереди толщину не видно: поверните рисунок на вкладке «Поворот»"), systemImage: "info.circle").font(.system(size: 10.5)).foregroundColor(DTint.orange).fixedSize(horizontal: false, vertical: true)
                }
            }
            DSolidCard(icon: "square.on.square.squareshape.controlhandles", title: "Скос", tint: DTint.blue) {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 4), count: 4), spacing: 4) {
                    ForEach(DSolidSide.bevels, id: \.id) { b in
                        Button { m.s.bevel = b.id } label: {
                            VStack(spacing: 3) { DBevelSample(kind: b.id); Text(T(b.name)).font(.system(size: 9.5)).lineLimit(1) }.frame(maxWidth: .infinity).padding(.vertical, 5)
                        }.buttonStyle(DRibbonButton(on: m.s.bevel == b.id, tint: DTint.violet))
                    }
                }
                if !m.s.bevel.isEmpty {
                    DSolidRow(title: "Ширина", v: $m.s.bevelW, range: 1...100, tint: DTint.blue, zero: 6)
                    DSolidRow(title: "Высота", v: $m.s.bevelH, range: 1...100, tint: DTint.blue, zero: 6)
                }
            }
            DSolidCard(icon: "circle.lefthalf.filled", title: "Материал", tint: DTint.teal) {
                HStack(spacing: 3) {
                    ForEach(DSolidSide.materials, id: \.id) { x in
                        Button { m.s.material = x.id } label: { Text(T(x.name)).font(.system(size: 10.5)).lineLimit(1).minimumScaleFactor(0.8).frame(maxWidth: .infinity).frame(height: 24) }
                            .buttonStyle(DRibbonButton(on: m.s.material == x.id, tint: DTint.teal))
                    }
                }
            }
            DSolidCard(icon: "sun.max.fill", title: "Свет", tint: Color(red: 0.92, green: 0.62, blue: 0.10)) {
                HStack(spacing: 14) {
                    LazyVGrid(columns: Array(repeating: GridItem(.fixed(28), spacing: 2), count: 3), spacing: 2) {
                        ForEach(DSolidSide.lamps, id: \.self) { d in
                            if d.isEmpty { DSym("cube.fill").foregroundColor(.secondary).frame(width: 28, height: 24) } else {
                                Button { m.s.light = d } label: { DSym(m.s.light == d ? "sun.max.fill" : "circle.fill").font(.system(size: m.s.light == d ? 13 : 5)).foregroundColor(.orange).frame(width: 28, height: 24) }
                                    .buttonStyle(DRibbonButton(on: m.s.light == d, tint: DTint.orange))
                            }
                        }
                    }.frame(width: 90)
                    Text(T("Откуда падает свет")).font(.system(size: 11)).foregroundColor(.secondary)
                }
            }
            DSolidCard(icon: "square.dashed.inset.filled", title: "Контур", tint: DTint.green) {
                DSolidRow(title: "Ширина линии", v: $m.s.contour, range: 0...30, tint: DTint.green)
                HStack {
                    Text(T("Цвет контура")).font(.system(size: 11.5))
                    ColorPicker("", selection: Binding(get: { Color(nsColor: (m.s.contourColor ?? .black).ns) }, set: { c in
                        m.s.contourColor = DRGBA(c)
                        if m.s.contour == 0 { m.s.contour = 2 }
                    }), supportsOpacity: false).labelsHidden().help(T("Цвет контура"))
                }
            }
        }
    }

    /// Любой ракурс из файла превращается в свободный, как только меняют перспективу
    private var fov: Binding<Double> {
        Binding(get: { m.s.fov }, set: { x in
            var s = m.s
            if x > 0 && s.fov == 0 { s.camera = "perspectiveFront" }
            if x == 0 && s.fov > 0 { s.camera = "orthographicFront" }
            s.fov = x
            m.s = s
        })
    }

    private var rotation: some View {
        VStack(spacing: 10) {
            DSolidCard(icon: "rotate.3d", title: "Поворот", tint: DTint.teal) {
                DSolidRow(title: "Влево и вправо", v: $m.s.lon, range: -180...180, tint: DTint.teal, unit: "°")
                DSolidRow(title: "Вверх и вниз", v: $m.s.lat, range: -180...180, tint: DTint.teal, unit: "°")
                DSolidRow(title: "По кругу", v: $m.s.rev, range: -180...180, tint: DTint.teal, unit: "°")
                DSolidRow(title: "Перспектива", v: fov, range: 0...100, tint: DTint.teal, unit: "°")
                Button { var s = m.s; DSolidPreset.views[0].apply(&s); m.s = s } label: { Text(T("Повернуть прямо")) }.controlSize(.small).disabled(!m.s.isTurned)
            }
            Label(T("Рисунок справа можно крутить мышью"), systemImage: "hand.draw").font(.system(size: 11)).foregroundColor(.secondary)
        }
    }

    var body: some View { if turn { rotation } else { form } }
}

/// Правая часть: сам объект и готовые варианты
struct DSolidStage: View {
    @ObservedObject var m: DSolidModel
    let turn: Bool
    @State private var from: DSolid? = nil

    var body: some View {
        VStack(spacing: 0) {
            ZStack {
                DChecker()
                if let i = m.preview { Image(decorative: i, scale: 1).resizable().interpolation(.high).aspectRatio(contentMode: .fit) }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity).clipped().contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 2).onChanged { g in
                let a = from ?? m.s
                if from == nil { from = a }
                func wrap(_ v: Double) -> Double { let r = v.rounded(); return r > 180 ? r - 360 : (r < -180 ? r + 360 : r) }
                var s = m.s
                s.lon = wrap(a.lon - Double(g.translation.width) * 0.4)
                s.lat = wrap(a.lat + Double(g.translation.height) * 0.4)
                m.s = s
            }.onEnded { _ in from = nil })
            Rectangle().fill(DTheme.line).frame(height: 1)
            ScrollView(.horizontal, showsIndicators: true) {
                HStack(spacing: 8) {
                    ForEach(turn ? DSolidPreset.views : DSolidPreset.forms, id: \.id) { p in
                        Button { var s = m.s; p.apply(&s); m.s = s } label: {
                            VStack(spacing: 4) {
                                ZStack {
                                    Color(white: 0.93)
                                    if let i = m.thumbs[p.id] { Image(decorative: i, scale: 2) }
                                }.frame(width: 84, height: 58).clipShape(RoundedRectangle(cornerRadius: 6)).overlay(RoundedRectangle(cornerRadius: 6).stroke(on(p) ? tint : DTheme.line, lineWidth: on(p) ? 2.5 : 1))
                                Text(T(p.name)).font(.system(size: 10, weight: on(p) ? .semibold : .regular)).foregroundColor(on(p) ? tint : .primary).lineLimit(1)
                            }.frame(width: 92)
                        }.buttonStyle(.plain)
                    }
                }.padding(.horizontal, 14).padding(.vertical, 9)
            }.background(DTheme.bar)
            .onAppear { m.samples(turn ? DSolidPreset.views : DSolidPreset.forms) }
        }.id(turn)
    }
    private var tint: Color { turn ? DTint.teal : DTint.violet }
    private func on(_ p: DSolidPreset) -> Bool { var s = m.s; p.apply(&s); return s == m.s }
}

/// Переключатель вкладок с цветными значками
struct DSolidTabs: View {
    let tabs: [(id: Int, icon: String, name: String, tint: Color)]
    @Binding var tab: Int
    var body: some View {
        HStack(spacing: 4) {
            ForEach(tabs, id: \.id) { t in
                Button { tab = t.id } label: {
                    HStack(spacing: 5) { DSym(t.icon).foregroundColor(t.tint); Text(T(t.name)).font(.system(size: 11.5, weight: tab == t.id ? .semibold : .regular)) }.frame(maxWidth: .infinity).frame(height: 27)
                }.buttonStyle(DRibbonButton(on: tab == t.id, tint: t.tint))
            }
        }.padding(.horizontal, 12).padding(.bottom, 9)
    }
    static var form: (id: Int, icon: String, name: String, tint: Color) { (id: 1, icon: "cube.fill", name: Loc.english ? "3-D" : "Объём", tint: DTint.violet) }      // «Volume» в словаре — громкость
    static let turn = (id: 2, icon: "rotate.3d", name: "Поворот", tint: DTint.teal)
}

// MARK: - Свет и скос (Metal)

/// Свет на поверхности: цвет × d + (1 − цвет × d) × x + s
struct DSolidLight {
    /// Направления света и числа одним списком: им же пользуется видеокарта (порядок описан в DSolidMesh.source)
    let v: [Float]

    init(_ s: DSolid) {
        let turns: [String: Double] = ["t": 0, "tl": 45, "l": 90, "bl": 135, "b": 180, "br": -135, "r": -90, "tr": -45]
        let a = (turns[s.light] ?? 0) * Double.pi / 180, c = cos(a), n = sin(a)
        /// «Откуда свет» поворачивает все источники вместе
        func ray(_ x: Double, _ y: Double, _ z: Double, _ w: Double) -> [Float] { [Float(x * c - y * n), Float(x * n + y * c), Float(z), Float(w)] }
        var o: [Float] = []
        func add(_ x: Double, _ y: Double, _ z: Double, _ w: Double) { for q in [x, y, z, w] { o.append(Float(q)) } }
        if ["metal", "legacyMetal"].contains(s.material) {
            // Металл измерен по снимку PowerPoint: фигура с толщиной и круглым скосом, все направления граней
            o += ray(-0.514, 0.250, 0.821, 0.870)
            o += ray(0.459, -0.748, -0.479, 0.758)
            add(0.024, 9, 0, 1)
            add(0, 0, 0.139, 0)
            o += ray(-0.256, 0.440, 0.861, 0.996)
            o += ray(-0.094, -0.733, -0.673, 1.898)
            o += ray(0.183, 0.719, -0.670, 1.080)
            add(27.9, 1.31, 1.48, 0)
        } else {
            // Остальные материалы: два источника и рассеянный свет (набор «три точки»)
            var contrast = 1.0, spark = 0.0
            switch s.material {
            case "flat": contrast = 0.35
            case "plastic", "legacyPlastic", "dkEdge", "clear": spark = 0.35
            default: break
            }
            o += ray(-0.61, 0.69, 0.38, 1.124 / 1.041)
            o += ray(-0.15, -0.93, 0.32, 0.553 / 1.041)
            add(0.214 / 1.041, 1, 1 - contrast, contrast)
            add(0.1, spark, 0, 0)
            for _ in 0..<3 { add(0, 0, 1, 0) }
            add(1, 1, 1, 0)
        }
        v = o
    }

    /// n — нормаль: x вправо, y вверх, z к зрителю
    func at(_ n: (Double, Double, Double)) -> (d: Double, x: Double, s: Double) {
        func f(_ i: Int) -> Double { Double(v[i]) }
        func dot(_ i: Int) -> Double { max(0, n.0 * f(i) + n.1 * f(i + 1) + n.2 * f(i + 2)) }
        let key = dot(0)
        let raw = min(f(9), f(8) + f(3) * key + f(7) * dot(4))
        let d = max(f(12), f(10) + f(11) * raw)
        var s = f(14)
        for j in 0..<3 { s += f(19 + 4 * j) * pow(dot(16 + 4 * j), f(28 + j)) }
        return (d, f(13) * pow(key, 12), s)
    }
    func paint(_ c: DRGBA, _ n: (Double, Double, Double)) -> DRGBA {
        let l = at(n)
        func one(_ v: Double) -> Double { let a = min(1, v * l.d); return min(1, a + (1 - a) * l.x + l.s) }
        return DRGBA(r: one(c.r), g: one(c.g), b: one(c.b), a: c.a)
    }
}

final class DSolidMesh {
    enum Part: Float { case bevel = 0, mask = 1, whole = 2 }      // только скос; место лицевой стороны; всё вместе
    static let shared = DSolidMesh()

    private let device: MTLDevice, queue: MTLCommandQueue, field: MTLRenderPipelineState, solid: MTLRenderPipelineState
    private static let source = """
    #include <metal_stdlib>
    using namespace metal;
    struct V { float4 pos [[position]]; };
    vertex V full_v(uint i [[vertex_id]]) {
        float2 p = float2(i == 1 ? 3.0 : -1.0, i == 2 ? 3.0 : -1.0);
        V o; o.pos = float4(p, 0.0, 1.0);
        return o;
    }

    // Отрезок контура: концы, сглаженные нормали на концах, своя нормаль
    struct Seg { float ax, ay, bx, by, n0x, n0y, n1x, n1y, nx, ny; };

    // c: 0-3 участок (x, y, ширина, высота), 4-5 размер картинки, 6 число отрезков
    fragment float4 field_f(V in [[stage_in]], constant float *c [[buffer(0)]], const device Seg *g [[buffer(1)]]) {
        float2 p = float2(c[0] + in.pos.x / c[4] * c[2], c[1] + in.pos.y / c[5] * c[3]);
        float best = 1e9, own = 0.0;
        float2 n = float2(0.0, 0.0);
        bool inside = false;
        int count = int(c[6]);
        for (int i = 0; i < count; i++) {
            float2 a = float2(g[i].ax, g[i].ay), b = float2(g[i].bx, g[i].by), e = b - a;
            float t = dot(p - a, e) / max(dot(e, e), 1e-12), u = clamp(t, 0.0, 1.0);
            float d = distance(a + e * u, p);
            float l = d;
            // Во внутреннем углу скосы не скругляются, а продолжаются до встречи
            if (t < 0.0 || t > 1.0) { l = max(dot(a - p, float2(g[i].nx, g[i].ny)), 0.3 * d); }
            if (d < best - 1e-4 || (d < best + 1e-4 && l > own)) {
                best = d; own = l;
                n = mix(float2(g[i].n0x, g[i].n0y), float2(g[i].n1x, g[i].n1y), u);
            }
            if ((a.y > p.y) != (b.y > p.y)) {
                if (p.x < (b.x - a.x) * (p.y - a.y) / (b.y - a.y) + a.x) { inside = !inside; }
            }
        }
        n = n / max(length(n), 1e-6);
        return float4(inside ? own : -best, n.x, n.y, 1.0);
    }

    // c: 0-8 матрица камеры, 9-17 поворот нормалей, 18 1/удаление, 19-20 середина, 21-24 участок, 25-28 место на слайде, 29-30 размер картинки,
    //    31 ширина скоса, 32 верх, 33 низ, 34 что рисовать, 35 запас лицевой стороны
    // k: 0-2 главный свет, 3 его сила; 4-6 второй, 7 сила; 8 рассеянный, 9 предел, 10-11 сдвиг и контраст; 12 наименьшая яркость, 13 искра, 14 ровный блеск;
    //    16-27 три блика (направление, сила); 28-30 их резкость
    // h: 0-256 высота профиля, 257-513 его наклон
    static float lift(const device float *h, float t) {
        float x = clamp(t, 0.0, 1.0) * 256.0;
        int i = min(int(x), 255);
        return mix(h[i], h[i + 1], x - float(i));
    }
    fragment float4 solid_f(V in [[stage_in]], constant float *c [[buffer(0)]], constant float *k [[buffer(1)]], const device float *h [[buffer(2)]],
                            texture2d<float> tex [[texture(0)]], texture2d<float> map [[texture(1)]]) {
        constexpr sampler near(filter::linear, address::clamp_to_edge);
        constexpr sampler fine(filter::linear, mip_filter::linear, address::clamp_to_edge, max_anisotropy(8));
        const float2 grid[4] = { float2(-0.125, -0.375), float2(0.375, -0.125), float2(-0.375, 0.125), float2(0.125, 0.375) };
        float4 sum = float4(0.0);
        float2 cell = float2(c[27] / c[29], c[28] / c[30]);
        for (int q = 0; q < 4; q++) {
            float2 p = float2(c[25], c[26]) + (in.pos.xy + grid[q]) * cell;
            float U = p.x - c[19], W = c[20] - p.y, r = c[18];
            float a = c[0] + U * r * c[6], b = c[1] + U * r * c[7], ez = c[2] + U * r * c[8];
            float d = c[3] + W * r * c[6], e = c[4] + W * r * c[7], fz = c[5] + W * r * c[8];
            float det = a * e - b * d;
            if (fabs(det) < 1e-5) { continue; }
            // Точка фигуры под лучом на глубине z: at = o + s * z
            float2 o = float2((U * e - b * W) / det, (a * W - d * U) / det);
            float2 s = float2((b * fz - ez * e) / det, (d * ez - a * fz) / det);
            float2 uvo = float2((c[19] + o.x - c[21]) / c[23], (c[20] - o.y - c[22]) / c[24]);
            float2 uvs = float2(s.x / c[23], -s.y / c[24]);

            float top = c[32], low = c[33], hit = 0.0, last = top;
            bool found = false;
            for (int i = 0; i <= 32; i++) {
                float z = mix(top, low, float(i) / 32.0);
                float dist = map.sample(near, uvo + uvs * z, level(0.0)).x;
                if (dist > 0.0 && z <= lift(h, dist / c[31]) + 1e-4) { hit = z; found = true; break; }
                last = z;
            }
            if (!found) { continue; }
            if (hit < top) {
                for (int i = 0; i < 6; i++) {
                    float z = 0.5 * (hit + last);
                    float dist = map.sample(near, uvo + uvs * z, level(0.0)).x;
                    if (dist > 0.0 && z <= lift(h, dist / c[31])) { hit = z; } else { last = z; }
                }
            }
            float2 uv = uvo + uvs * hit;
            float4 m = map.sample(near, uv, level(0.0));
            float t = m.x / c[31];
            if (c[34] == 1.0) { if (t >= 1.0 - c[35]) { sum += float4(1.0); } continue; }
            if (c[34] == 0.0 && t >= 1.0) { continue; }

            float slope = t >= 1.0 ? 0.0 : lift(h + 257, t);
            float2 dir = m.yz / max(length(m.yz), 1e-6);
            float len = sqrt(1.0 + slope * slope);
            float3 f = float3(dir.x * slope, dir.y * slope, 1.0) / len;
            float3 n = float3(c[9] * f.x - c[10] * f.y + c[11] * f.z, c[12] * f.x - c[13] * f.y + c[14] * f.z, c[15] * f.x - c[16] * f.y + c[17] * f.z);

            float key = max(dot(n, float3(k[0], k[1], k[2])), 0.0), fill = max(dot(n, float3(k[4], k[5], k[6])), 0.0);
            float lum = max(k[12], k[10] + k[11] * min(k[9], k[8] + k[3] * key + k[7] * fill));
            float shine = k[14];
            for (int j = 0; j < 3; j++) {
                float v = max(dot(n, float3(k[16 + 4 * j], k[17 + 4 * j], k[18 + 4 * j])), 0.0);
                if (v > 0.0) { shine += k[19 + 4 * j] * pow(v, k[28 + j]); }
            }
            float2 dx = float2(e / det * cell.x / c[23], d / det * cell.x / c[24]), dy = float2(b / det * cell.y / c[23], a / det * cell.y / c[24]);
            float4 color = tex.sample(fine, uv, gradient2d(dx, dy));
            float3 rgb = min(color.rgb * lum, float3(color.a));
            rgb += (float3(color.a) - rgb) * (k[13] * pow(key, 12.0));
            rgb = min(rgb + color.a * shine, float3(color.a));
            sum += float4(rgb, color.a);
        }
        return sum * 0.25;
    }
    """

    private init?() {
        guard let d = MTLCreateSystemDefaultDevice(), let q = d.makeCommandQueue() else { return nil }
        let lib: MTLLibrary
        do { lib = try d.makeLibrary(source: DSolidMesh.source, options: nil) } catch { NSLog("Drawing: скос не собрался: %@", "\(error)"); return nil }
        func pipe(_ f: String, _ format: MTLPixelFormat) -> MTLRenderPipelineState? {
            let r = MTLRenderPipelineDescriptor()
            r.vertexFunction = lib.makeFunction(name: "full_v")
            r.fragmentFunction = lib.makeFunction(name: f)
            r.colorAttachments[0]?.pixelFormat = format
            do { return try d.makeRenderPipelineState(descriptor: r) } catch { NSLog("Drawing: скос: %@", "\(error)"); return nil }
        }
        guard let a = pipe("field_f", .rgba16Float), let b = pipe("solid_f", .rgba8Unorm) else { return nil }
        device = d; queue = q; field = a; solid = b
    }

    struct Job {
        var segments: [Float], area: CGRect, map: (w: Int, h: Int)
        var shape: [Float], light: [Float], heights: [Float], width: Int, height: Int
    }

    func draw(_ j: Job, texture image: CGImage) -> CGImage? {
        guard j.width > 0, j.height > 0, !j.segments.isEmpty, let raw = image.dataProvider?.data, let bytes = CFDataGetBytePtr(raw) else { return nil }
        let store: MTLStorageMode = device.hasUnifiedMemory ? .shared : .managed
        let td = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba8Unorm, width: image.width, height: image.height, mipmapped: true)
        td.storageMode = store; td.usage = .shaderRead
        let fd = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba16Float, width: j.map.w, height: j.map.h, mipmapped: false)
        fd.storageMode = .private; fd.usage = [.renderTarget, .shaderRead]
        let od = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba8Unorm, width: j.width, height: j.height, mipmapped: false)
        od.storageMode = store; od.usage = .renderTarget
        func buffer(_ a: [Float]) -> MTLBuffer? { device.makeBuffer(bytes: a, length: a.count * MemoryLayout<Float>.stride, options: []) }
        let place: [Float] = [Float(j.area.minX), Float(j.area.minY), Float(j.area.width), Float(j.area.height), Float(j.map.w), Float(j.map.h), Float(j.segments.count / 10)]
        guard let tex = device.makeTexture(descriptor: td), let map = device.makeTexture(descriptor: fd), let out = device.makeTexture(descriptor: od),
              let b0 = buffer(place), let b1 = buffer(j.segments), let c0 = buffer(j.shape), let c1 = buffer(j.light), let c2 = buffer(j.heights), let cmd = queue.makeCommandBuffer() else { return nil }
        tex.replace(region: MTLRegionMake2D(0, 0, image.width, image.height), mipmapLevel: 0, withBytes: bytes, bytesPerRow: image.bytesPerRow)
        if tex.mipmapLevelCount > 1, let b = cmd.makeBlitCommandEncoder() { b.generateMipmaps(for: tex); b.endEncoding() }

        func pass(_ target: MTLTexture, _ pipe: MTLRenderPipelineState, _ setup: (MTLRenderCommandEncoder) -> Void) -> Bool {
            let p = MTLRenderPassDescriptor()
            p.colorAttachments[0]?.texture = target
            p.colorAttachments[0]?.loadAction = .clear
            p.colorAttachments[0]?.storeAction = .store
            p.colorAttachments[0]?.clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)
            guard let e = cmd.makeRenderCommandEncoder(descriptor: p) else { return false }
            e.setRenderPipelineState(pipe)
            setup(e)
            e.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
            e.endEncoding()
            return true
        }
        guard pass(map, field, { e in e.setFragmentBuffer(b0, offset: 0, index: 0); e.setFragmentBuffer(b1, offset: 0, index: 1) }),
              pass(out, solid, { e in
                  e.setFragmentBuffer(c0, offset: 0, index: 0); e.setFragmentBuffer(c1, offset: 0, index: 1); e.setFragmentBuffer(c2, offset: 0, index: 2)
                  e.setFragmentTexture(tex, index: 0); e.setFragmentTexture(map, index: 1)
              }) else { return nil }
        if store == .managed, let b = cmd.makeBlitCommandEncoder() { b.synchronize(resource: out); b.endEncoding() }
        cmd.commit()
        cmd.waitUntilCompleted()
        guard cmd.status == .completed else { return nil }

        let row = j.width * 4
        var data = Data(count: row * j.height)
        data.withUnsafeMutableBytes { p in
            if let a = p.baseAddress { out.getBytes(a, bytesPerRow: row, from: MTLRegionMake2D(0, 0, j.width, j.height), mipmapLevel: 0) }
        }
        guard let provider = CGDataProvider(data: data as CFData) else { return nil }
        return CGImage(width: j.width, height: j.height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: row, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                       bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue), provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
    }
}

extension DSolidMesh {
    /// Поверхность скоса. texture — объект в плоском виде на участке area
    static func bevel(_ s: DSolid, _ cam: DSolidCamera, _ loops: [DSolidLoop], width: Double, texture: CGImage, area: CGRect, _ k: Double, part: DSolidMesh.Part) -> (CGImage, CGRect)? {
        guard let gpu = DSolidMesh.shared, width > 0 else { return nil }
        // Профиль таблицей: высота над лицевой стороной и наклон
        let end = s.profile(1)
        var lift: [Float] = [], slope: [Float] = []
        for i in 0...256 {
            let t = Double(i) / 256, a = max(0, t - 0.004), b = min(1, t + 0.004)
            lift.append(Float(s.bevelH * (s.profile(t) - end)))
            slope.append(Float((s.profile(b) - s.profile(a)) / (b - a) * s.bevelH / width))
        }
        let top = Double(lift.max() ?? 0), low = Double(lift.min() ?? 0)

        var seg: [Float] = []
        for l in loops {
            let n = l.pts.count
            /// На плавной дуге нормаль меняется непрерывно, на углу — скачком
            func soft(_ a: CGPoint, _ b: CGPoint) -> CGPoint {
                guard a.x * b.x + a.y * b.y > 0.8 else { return a }
                let x = a.x + b.x, y = a.y + b.y, d = max(hypot(x, y), 1e-6)
                return CGPoint(x: x / d, y: y / d)
            }
            for i in 0..<n {
                let a = l.pts[i], b = l.pts[(i + 1) % n], o = l.out[i], p = soft(o, l.out[(i + n - 1) % n]), q = soft(o, l.out[(i + 1) % n])
                for v in [a.x, a.y, b.x, b.y, p.x, p.y, q.x, q.y, o.x, o.y] { seg.append(Float(v)) }
            }
        }
        guard !seg.isEmpty else { return nil }

        var x0 = CGFloat.infinity, y0 = CGFloat.infinity, x1 = -CGFloat.infinity, y1 = -CGFloat.infinity
        for l in loops {
            for p in l.pts { for z in [0, top, low] { let q = cam.project(p, z).p; x0 = min(x0, q.x); x1 = max(x1, q.x); y0 = min(y0, q.y); y1 = max(y1, q.y) } }
        }
        let g = CGFloat(k)
        x0 = (x0 * g).rounded(.down) / g - 1 / g; y0 = (y0 * g).rounded(.down) / g - 1 / g; x1 += 1 / g; y1 += 1 / g
        let zoom = min(k, 8000 / Double(max(x1 - x0, y1 - y0)))
        let w = Int((Double(x1 - x0) * zoom).rounded(.up)), h = Int((Double(y1 - y0) * zoom).rounded(.up))
        guard w > 1, h > 1 else { return nil }
        let bw = Double(w) / zoom, bh = Double(h) / zoom

        // Поле расстояний: на узкий скос хватает не меньше восьми точек, а работы — не больше, чем видеокарта сделает мгновенно
        let aw = Double(area.width), ah = Double(area.height)
        var fine = min(max(k, 8 / width), 2400 / max(aw, ah))
        let work = aw * ah * fine * fine * Double(seg.count / 10)
        if work > 1.2e9 { fine *= (1.2e9 / work).squareRoot() }
        let map = (w: max(8, Int((aw * fine).rounded())), h: max(8, Int((ah * fine).rounded())))

        var c: [Float] = cam.matrix.map { Float($0) } + cam.turn.map { Float($0) }
        c.append(Float(cam.dist > 0 ? 1 / cam.dist : 0))
        for v in [cam.cx, cam.cy, Double(area.minX), Double(area.minY), aw, ah, Double(x0), Double(y0), bw, bh, Double(w), Double(h), width, top, low] { c.append(Float(v)) }
        c.append(part.rawValue)
        c.append(Float(min(0.5, 1.5 / k / width)))
        guard let i = gpu.draw(DSolidMesh.Job(segments: seg, area: area, map: map, shape: c, light: DSolidLight(s).v, heights: lift + slope, width: w, height: h), texture: texture) else { return nil }
        return (i, CGRect(x: Double(x0), y: Double(y0), width: bw, height: bh))
    }
}
