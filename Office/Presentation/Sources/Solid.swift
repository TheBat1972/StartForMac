// Объёмная фигура: толщина, скосы, контур, свет и поворот в пространстве.
// Хранится так же, как в PowerPoint (scene3d и sp3d): текст и рисунок остаются живыми, объём можно менять и там, и здесь.
import AppKit
import SwiftUI
import CoreImage

struct Solid: Equatable {
    /// Цвет из файла или палитры: сравнивается как объект
    struct Paint: Equatable {
        let node: XNode
        static func == (a: Paint, b: Paint) -> Bool { a.node === b.node }
    }
    var camera = "orthographicFront"
    var lat = 0.0, lon = 0.0, rev = 0.0        // градусы, −180…180
    var fov = 0.0                               // угол обзора; 0 — без перспективы
    var depth = 0.0                             // толщина, пт
    var side: Paint?                            // цвет граней; nil — от заливки
    var contour = 0.0
    var contourColor: Paint?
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

    init() {}
    init?(_ spPr: XNode?) {
        guard let pr = spPr else { return nil }
        let scene = pr.first("scene3d"), sp = pr.first("sp3d")
        guard scene != nil || sp != nil else { return nil }
        if let c = scene?.first("camera") {
            let name: String = c["prst"] ?? "orthographicFront"
            camera = name
            if let r = c.first("rot") {
                lat = Solid.degrees(r.dbl("lat") ?? 0); lon = Solid.degrees(r.dbl("lon") ?? 0); rev = Solid.degrees(r.dbl("rev") ?? 0)
            } else if let p = Solid.cameras[name] {
                lat = Solid.degrees(p.0); lon = Solid.degrees(p.1); rev = Solid.degrees(p.2)
            }
            if name.lowercased().contains("perspective") { fov = (c.dbl("fov") ?? 2700000) / 60000 }
        }
        if let d = scene?.first("lightRig")?["dir"] { light = d }
        guard let s = sp else { return }
        depth = (s.dbl("extrusionH") ?? 0) / 12700
        contour = (s.dbl("contourW") ?? 0) / 12700
        material = s["prstMaterial"] ?? "warmMatte"
        if let b = s.first("bevelT") {
            bevel = b["prst"] ?? "circle"
            bevelW = (b.dbl("w") ?? 76200) / 12700; bevelH = (b.dbl("h") ?? 76200) / 12700
            if bevelW <= 0 || bevelH <= 0 { bevel = "" }
        }
        side = s.first("extrusionClr")?.elements.first.map { Paint(node: $0) }
        contourColor = s.first("contourClr")?.elements.first.map { Paint(node: $0) }
    }

    /// Запись в spPr. Незнакомые части (нижний скос, задник) остаются как были
    func write(_ pr: XNode, picture: Bool) {
        if isFlat { pr.remove("scene3d"); pr.remove("sp3d"); return }
        func angle(_ d: Double) -> String { String(Int(((d < 0 ? d + 360 : d) * 60000).rounded()) % 21600000) }
        let scene = pr.ensure("a:scene3d", before: ["sp3d", "extLst"])
        let c = scene.ensure("a:camera", before: ["lightRig", "backdrop", "extLst"])
        c["prst"] = camera
        c["fov"] = fov > 0 ? String(Int((fov * 60000).rounded())) : nil
        c.remove("rot")
        c.kids.insert(XNode("a:rot", [(k: "lat", v: angle(lat)), (k: "lon", v: angle(lon)), (k: "rev", v: angle(rev))]), at: 0)
        let l = scene.ensure("a:lightRig", before: ["backdrop", "extLst"])
        if l["rig"] == nil { l["rig"] = "threePt" }
        l["dir"] = light

        let s = pr.ensure("a:sp3d", before: ["extLst"])
        s["extrusionH"] = depth > 0 ? String(emu(depth)) : nil
        s["contourW"] = contour > 0 ? String(emu(contour)) : nil
        s["prstMaterial"] = material == "warmMatte" ? nil : material
        if bevel.isEmpty { s.remove("bevelT") } else {
            let b = s.ensure("a:bevelT", before: ["bevelB", "extrusionClr", "contourClr", "extLst"])
            b["w"] = String(emu(bevelW)); b["h"] = String(emu(bevelH)); b["prst"] = bevel
        }
        // У рисунка нет своего цвета для граней: записываем его явно, чтобы везде было одинаково
        let edge: XNode? = side?.node ?? (picture && depth > 0 ? XNode("a:srgbClr", [(k: "val", v: "9A9A9A")]) : nil)
        if let e = edge { s.ensure("a:extrusionClr", before: ["contourClr", "extLst"]).kids = [e.copy()] } else { s.remove("extrusionClr") }
        if let e = contourColor?.node { s.ensure("a:contourClr", before: ["extLst"]).kids = [e.copy()] }
        else if contour == 0 { s.remove("contourClr") }
        if s.attrs.isEmpty && s.elements.isEmpty { pr.remove("sp3d") }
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
struct SolidCamera {
    private let m: [Double]
    private let raw: [Double]
    let cx: Double, cy: Double, dist: Double      // dist = 0 — без перспективы
    private let kx: Double, ky: Double

    init(_ s: Solid, _ f: Frame) {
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
        cx = Double(f.center.x); cy = Double(f.center.y)
        // Удаление камеры сверено с PowerPoint по снимку: диагональ, делённая на тангенс половины угла обзора
        let diagonal = (f.w * f.w + f.h * f.h).squareRoot()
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
        return (P(cx + u * k, cy - v * k), w)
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
struct SolidLoop {
    let pts: [CGPoint]
    let out: [CGPoint]      // наружная нормаль каждого отрезка (y вниз)

    static func of(_ path: CGPath) -> [SolidLoop] {
        var loops: [[CGPoint]] = [], now: [CGPoint] = []
        func close() { if now.count > 2 { loops.append(now) }; now = [] }
        path.applyWithBlock { el in
            let e = el.pointee, q = e.points
            switch e.type {
            case .moveToPoint: close(); now = [q[0]]
            case .addLineToPoint: now.append(q[0])
            case .addQuadCurveToPoint:
                guard let a = now.last else { return }
                let b = q[0], c = q[1]
                for i in 1...12 {
                    let t = CGFloat(i) / 12, s = 1 - t
                    let k0 = s * s, k1 = 2 * s * t, k2 = t * t
                    now.append(CGPoint(x: k0 * a.x + k1 * b.x + k2 * c.x, y: k0 * a.y + k1 * b.y + k2 * c.y))
                }
            case .addCurveToPoint:
                guard let a = now.last else { return }
                let b = q[0], c = q[1], d = q[2]
                for i in 1...14 {
                    let t = CGFloat(i) / 14, s = 1 - t
                    let k0 = s * s * s, k1 = 3 * s * s * t, k2 = 3 * s * t * t, k3 = t * t * t
                    let x: CGFloat = k0 * a.x + k1 * b.x + k2 * c.x + k3 * d.x
                    let y: CGFloat = k0 * a.y + k1 * b.y + k2 * c.y + k3 * d.y
                    now.append(CGPoint(x: x, y: y))
                }
            case .closeSubpath: close()
            @unknown default: break
            }
        }
        close()
        // Совпадающие точки не дают направления
        let clean: [[CGPoint]] = loops.map { (l: [CGPoint]) -> [CGPoint] in
            var r: [CGPoint] = []
            for p in l where r.isEmpty || hypot(p.x - r[r.count - 1].x, p.y - r[r.count - 1].y) > 0.02 { r.append(p) }
            while r.count > 2, hypot(r[0].x - r[r.count - 1].x, r[0].y - r[r.count - 1].y) <= 0.02 { r.removeLast() }
            return r
        }.filter { $0.count > 2 }
        return clean.enumerated().map { (i: Int, l: [CGPoint]) -> SolidLoop in
            var area = 0.0
            for j in l.indices { let a = l[j], b = l[(j + 1) % l.count]; area += Double(a.x * b.y - b.x * a.y) }
            // Контур внутри другого контура — отверстие: наружу от материала значит внутрь отверстия
            var depth = 0
            for (k, o) in clean.enumerated() where k != i && inside(l[0], o) { depth += 1 }
            let sign: CGFloat = (area > 0) == (depth % 2 == 0) ? 1 : -1
            let n: [CGPoint] = l.indices.map { (j: Int) -> CGPoint in
                let a = l[j], b = l[(j + 1) % l.count], dx = b.x - a.x, dy = b.y - a.y, s = max(hypot(dx, dy), 1e-6)
                return CGPoint(x: dy / s * sign, y: -dx / s * sign)
            }
            return SolidLoop(pts: l, out: n)
        }
    }

    private static func inside(_ p: CGPoint, _ l: [CGPoint]) -> Bool {
        var r = false, j = l.count - 1
        for i in l.indices {
            let a = l[i], b = l[j]
            if (a.y > p.y) != (b.y > p.y) {
                let x: CGFloat = (b.x - a.x) * (p.y - a.y) / (b.y - a.y) + a.x
                if p.x < x { r.toggle() }
            }
            j = i
        }
        return r
    }

    /// Точка контура, сдвинутая внутрь на d
    func inner(_ j: Int, _ d: CGFloat) -> CGPoint {
        let n = pts.count, p = pts[j % n], u = out[(j + n - 1) % n], v = out[j % n]
        let k = max(0.35, 1 + u.x * v.x + u.y * v.y)
        return CGPoint(x: p.x - (u.x + v.x) / k * d, y: p.y - (u.y + v.y) / k * d)
    }
}

extension Renderer {
    private struct FaceKey: Hashable { let id: ObjectIdentifier; let w: Int, h: Int, k: Int, n: Int; let editing: Bool, bevel: Bool }
    private static var faces: [FaceKey: (node: XNode, slide: XNode, image: CGImage, box: CGRect)] = [:]
    private static let ci = CIContext(options: nil)
    static func flushSolid() { faces = [:] }

    /// Объект с объёмом. Контекст — слайд, поворот самого объекта применяется после проекции, как в PowerPoint
    func drawSolid(_ cg: CGContext, _ it: Item, _ s: Solid) {
        let f = it.frame
        guard f.w > 0.1 || f.h > 0.1 else { return }
        cg.saveGState()
        defer { cg.restoreGState() }
        cg.concatenate(Frame(x: f.x, y: f.y, w: f.w, h: f.h, rot: f.rot).transform(flip: false))
        let still = Frame(x: f.x, y: f.y, w: f.w, h: f.h, rot: 0, flipH: f.flipH, flipV: f.flipV)
        let flat = Item(node: it.node, path: it.path, frame: still, outer: .identity, part: it.part, groupFill: it.groupFill)
        let cam = SolidCamera(s, still)

        // Контур того, что имеет площадь: у надписи без заливки граней нет
        var look: Fill = it.node.local == "cxnSp" ? .empty : ctx.shapeFill(it.node, it.part, group: it.groupFill)
        if it.node.local == "pic" { look = .solid(RGBA(r: 0.604, g: 0.604, b: 0.604)) }
        var loops: [SolidLoop] = []
        if case .empty = look {} else {
            var t = still.transform(flip: true)
            t = CGAffineTransform(translationX: CGFloat(f.x), y: CGFloat(f.y)).concatenating(t)
            for p in outline(flat).parts where p.fill && p.shade == 0 {
                guard let q = p.path.copy(using: &t) else { continue }
                loops += SolidLoop.of(q)
            }
        }

        // Лицевая сторона стоит на месте, скос и толщина уходят от неё назад
        let width = min(s.bevelW, min(f.w, f.h) / 2)
        let rounded = !s.bevel.isEmpty && !loops.isEmpty && width > 0.2 && cam.facing
        let base = s.bevel.isEmpty || loops.isEmpty ? 0 : -s.bevelH * s.profile(1)
        if s.depth > 0, !loops.isEmpty { drawSides(cg, s, cam, loops, sideColor(s, look, it), from: base) }
        if !cam.facing, s.depth > 0, !loops.isEmpty { return }      // видна задняя стенка, она уже нарисована
        if s.contour > 0 { drawContour(cg, s, cam, loops, base) }

        let pad = max(8, max(f.w, f.h) * 0.06)
        let area = R(f.x - pad, f.y - pad, f.w + 2 * pad, f.h + 2 * pad)
        // Увеличение холста в матрице контекста не видно, поэтому нужную чёткость холст передаёт сам (fine)
        let ctm = cg.ctm
        let k = min(max(fine, Double(abs(ctm.a * ctm.d - ctm.b * ctm.c)).squareRoot()), 8)
        let rich = min(k * 1.6, 3600 / Double(max(area.width, area.height)))      // заготовка с запасом: ближний край перспектива увеличивает

        let metal = ["metal", "legacyMetal"].contains(s.material)
        // В перспективе и у металла видеокарта рисует скос вместе с лицевой стороной, иначе лицевая сторона остаётся векторной
        let whole = cam.dist > 0 || metal
        var mesh: (CGImage, CGRect)?, hole: (CGImage, CGRect)?
        if rounded {
            func surface(_ part: SolidMesh.Part) -> (CGImage, CGRect)? {
                guard let t = Renderer.bitmap(area, rich, { self.drawFlat($0, flat, shaded: false) }) else { return nil }
                return Renderer.bevelMesh(s, cam, loops, width: width, texture: t, area: area, k, part: part)
            }
            mesh = stored(it, k, bevel: true) { surface(whole ? .whole : .bevel) }
            if mesh != nil, !whole { hole = stored(it, k, bevel: false) { surface(.mask).flatMap { m in Renderer.gray(m.0).map { ($0, m.1) } } } }
        }
        if let m = mesh, whole { Renderer.put(cg, m); return }
        // Свет падает и на лицевую сторону: наклонённая от него темнее. Просто повёрнутый плоский объект цвета не меняет
        let plain = s.bevel.isEmpty && s.depth == 0 && s.contour == 0
        let front = SolidLight(s).at(cam.normal(0, 0, 1))
        let shine = plain ? 0 : min(0.9, front.s), bright = plain ? 1 : min(1, front.d / (1 - shine))
        let face: (CGContext) -> Void = { c in
            c.saveGState()
            if bright < 0.995 || shine > 0.005 {
                c.beginTransparencyLayer(auxiliaryInfo: nil)
                self.drawFlat(c, flat, shaded: false)
                c.setBlendMode(.sourceAtop)
                c.setFillColor(CGColor(gray: 0, alpha: CGFloat(1 - bright)))
                c.fill(area)
                c.setFillColor(CGColor(gray: 1, alpha: CGFloat(shine)))
                c.fill(area)
                c.endTransparencyLayer()
            } else { self.drawFlat(c, flat, shaded: false) }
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
        } else {
            // Перспектива: лицевая сторона рисуется в картинку и натягивается на четыре угла
            let front = stored(it, k, bevel: false) {
                guard let t = Renderer.bitmap(area, rich, face) else { return nil }
                return Renderer.warp(t, area, cam, k)
            }
            if let i = front { Renderer.put(cg, i) }
        }
        if let m = mesh { Renderer.put(cg, m) }
    }

    /// Готовая картинка, если объект не менялся с прошлого раза
    private func stored(_ it: Item, _ k: Double, bevel: Bool, _ make: () -> (CGImage, CGRect)?) -> (CGImage, CGRect)? {
        guard solid == nil, replacement == nil, opacity == nil else { return make() }
        let f = it.frame
        let key = FaceKey(id: ObjectIdentifier(it.node), w: Int(f.w * 20), h: Int(f.h * 20), k: Int(k * 50), n: slideNumber, editing: editing, bevel: bevel)
        if let c = Renderer.faces[key], c.node === it.node, c.slide === ctx.slide { return (c.image, c.box.offsetBy(dx: CGFloat(f.x), dy: CGFloat(f.y))) }
        guard let r = make() else { return nil }
        if Renderer.faces.count > 30 { Renderer.faces = [:] }     // картинки большие
        Renderer.faces[key] = (node: it.node, slide: ctx.slide, image: r.0, box: r.1.offsetBy(dx: CGFloat(-f.x), dy: CGFloat(-f.y)))
        return r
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
    private func drawContour(_ cg: CGContext, _ s: Solid, _ cam: SolidCamera, _ loops: [SolidLoop], _ base: Double) {
        let color: RGBA = s.contourColor.flatMap { ctx.color(in: XNode("x", [], [$0.node])) } ?? .black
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

    /// Рисование участка слайда в картинку: k точек картинки на пункт
    static func bitmap(_ area: CGRect, _ k: Double, _ body: (CGContext) -> Void) -> CGImage? {
        let w = Int((Double(area.width) * k).rounded(.up)), h = Int((Double(area.height) * k).rounded(.up))
        guard w > 1, h > 1, let c = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        c.translateBy(x: 0, y: CGFloat(h)); c.scaleBy(x: CGFloat(w) / area.width, y: -CGFloat(h) / area.height)
        c.translateBy(x: -area.minX, y: -area.minY)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: c, flipped: true)
        body(c)
        NSGraphicsContext.restoreGraphicsState()
        return c.makeImage()
    }

    private static func warp(_ g: CGImage, _ area: CGRect, _ cam: SolidCamera, _ k: Double) -> (CGImage, CGRect)? {
        let tl = cam.project(CGPoint(x: area.minX, y: area.minY), 0).p, tr = cam.project(CGPoint(x: area.maxX, y: area.minY), 0).p
        let br = cam.project(CGPoint(x: area.maxX, y: area.maxY), 0).p, bl = cam.project(CGPoint(x: area.minX, y: area.maxY), 0).p
        let xs = [tl.x, tr.x, br.x, bl.x], ys = [tl.y, tr.y, br.y, bl.y]
        // Края — по целым точкам экрана, иначе картинка при выводе размылась бы ещё раз
        let g1 = CGFloat(k)
        let x0 = (xs.min()! * g1).rounded(.down) / g1, x1 = (xs.max()! * g1).rounded(.up) / g1
        let y0 = (ys.min()! * g1).rounded(.down) / g1, y1 = (ys.max()! * g1).rounded(.up) / g1
        guard x1 - x0 > 0.5, y1 - y0 > 0.5 else { return nil }
        let q = CGFloat(min(k, 4000 / Double(max(x1 - x0, y1 - y0))))
        func v(_ p: CGPoint) -> CIVector { CIVector(x: (p.x - x0) * q, y: (y1 - p.y) * q) }
        let out = CIImage(cgImage: g).applyingFilter("CIPerspectiveTransform", parameters: ["inputTopLeft": v(tl), "inputTopRight": v(tr), "inputBottomRight": v(br), "inputBottomLeft": v(bl)])
        let size = CGRect(x: 0, y: 0, width: ((x1 - x0) * q).rounded(.up), height: ((y1 - y0) * q).rounded(.up))
        guard let i = ci.createCGImage(out, from: size, format: .RGBA8, colorSpace: CGColorSpace(name: CGColorSpace.sRGB)!) else { return nil }
        // Размер округлён до целых точек, поэтому место считается от нижнего края
        let w = size.width / q, h = size.height / q
        return (i, CGRect(x: x0, y: y1 - h, width: w, height: h))
    }

    private func sideColor(_ s: Solid, _ look: Fill, _ it: Item) -> RGBA {
        if let p = s.side, let c = ctx.color(in: XNode("x", [], [p.node])) { return c }
        switch look {
        case .solid(let c): return c
        case .gradient(let st, _, _): if let c = st.last?.color { return c }
        default: break
        }
        return ctx.shapeLine(it.node, it.part)?.color ?? RGBA(r: 0.604, g: 0.604, b: 0.604)
    }

    private func drawSides(_ cg: CGContext, _ s: Solid, _ cam: SolidCamera, _ loops: [SolidLoop], _ color: RGBA, from top: Double) {
        struct Quad { let near: Double; let p: [CGPoint]; let color: RGBA }
        let light = SolidLight(s)
        func tint(_ n: (Double, Double, Double)) -> RGBA {
            let c = light.paint(color, n), g = s.gloss(n)
            return RGBA(r: c.r + (1 - c.r) * g, g: c.g + (1 - c.g) * g, b: c.b + (1 - c.b) * g, a: c.a)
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

// MARK: - Правка

extension Editor {
    /// Объёмом управляют у фигур, надписей и рисунков
    private func solids(_ n: XNode) -> [XNode] { leaves(n).filter { ["sp", "pic", "cxnSp"].contains($0.local) } }

    var solid: Solid {
        guard let k = spTree?.kids else { return Solid() }
        let all = selection.sorted().filter { $0 < k.count }.flatMap { solids(k[$0]) }
        return all.compactMap { Solid($0.first("spPr")) }.first ?? Solid()
    }

    func setSolid(_ s: Solid) {
        withSelected("Объём") { ns in
            for n in ns.flatMap({ solids($0) }) {
                s.write(n.ensure("p:spPr", before: ["style", "txBody", "extLst"]), picture: n.local == "pic")
            }
        }
    }

    /// Объект с новыми настройками отдельно от слайда. image — рисунок с ещё не применённой коррекцией
    func solidPreview(_ s: Solid, _ index: Int, image: CGImage? = nil, clear: Double? = nil, width: Int, height: Int) -> CGImage? {
        guard let r = renderer, let it = r.items().first(where: { $0.path[0] == index }) else { return nil }
        r.editing = false; r.solid = s; r.replacement = image; r.opacity = clear.map { 1 - $0 / 100 }
        let f = it.frame, d = max(10, (f.w * f.w + f.h * f.h).squareRoot() + (s.depth + (s.bevel.isEmpty ? 0 : s.bevelH)) * 0.7)
        let k = min(Double(width) / (d * 1.08), Double(height) / (d * 0.98))
        let w = Double(width) / k, h = Double(height) / k
        return Renderer.bitmap(R(Double(f.center.x) - w / 2, Double(f.center.y) - h / 2, w, h), k) { r.draw($0, it) }
    }

    /// Окно объёма для фигур и надписей; у рисунков то же самое — вкладками в «Коррекции»
    func editSolid() {
        commit()
        guard let i = selection.sorted().first, let win = canvas?.window else { return }
        let m = SolidModel(solid)
        m.render = { [weak self] s, w, h in self?.solidPreview(s, i, width: w, height: h) }
        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1040, height: 700), styleMask: [.titled], backing: .buffered, defer: false)
        w.isReleasedWhenClosed = false
        func close() { win.endSheet(w); DispatchQueue.main.async { w.contentView = nil } }
        w.contentView = NSHostingView(rootView: SolidWindowView(m: m, e: self, cancel: { close() }, done: { [weak self] in
            close()
            if m.changed { self?.setSolid(m.s) }
        }))
        win.beginSheet(w)
        m.refresh()
    }
}

// MARK: - Окно

final class SolidModel: ObservableObject {
    @Published var s: Solid { didSet { if oldValue != s { refresh() } } }
    @Published var preview: CGImage?
    @Published var thumbs: [String: CGImage] = [:]
    let before: Solid
    var render: ((Solid, Int, Int) -> CGImage?)?
    private var waiting = false
    var changed: Bool { s != before }

    init(_ s: Solid) { self.s = s; before = s }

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
    func samples(_ list: [SolidPreset]) {
        guard let p = list.first else { return }
        var x = s; p.apply(&x)
        if let i = render?(x, 168, 116) { thumbs[p.id] = i }
        DispatchQueue.main.async { [weak self] in self?.samples(Array(list.dropFirst())) }
    }
}

struct SolidPreset {
    let id: String, name: String
    let apply: (inout Solid) -> Void

    private static func view(_ camera: String, _ name: String, fov: Double = 45) -> SolidPreset {
        SolidPreset(id: camera, name: name) { s in
            let a = Solid.cameras[camera] ?? (0, 0, 0)
            s.camera = camera
            s.lat = Solid.degrees(a.0); s.lon = Solid.degrees(a.1); s.rev = Solid.degrees(a.2)
            s.fov = camera.hasPrefix("perspective") ? fov : 0
        }
    }
    static let views: [SolidPreset] = [
        view("orthographicFront", "Прямо"), view("perspectiveLeft", "Лицом влево"), view("perspectiveRight", "Лицом вправо"),
        view("perspectiveContrastingLeftFacing", "Сильнее влево"), view("perspectiveContrastingRightFacing", "Сильнее вправо"),
        view("perspectiveHeroicExtremeLeftFacing", "Крупно влево", fov: 80), view("perspectiveHeroicExtremeRightFacing", "Крупно вправо", fov: 80),
        view("perspectiveAbove", "Чуть назад"), view("perspectiveBelow", "Чуть вперёд"),
        view("perspectiveRelaxedModerately", "Наклон назад"), view("perspectiveRelaxed", "Лежит"),
        view("isometricLeftDown", "Изометрия слева"), view("isometricRightUp", "Изометрия справа"), view("isometricTopUp", "Изометрия, пол"),
        view("isometricOffAxis1Left", "Боком слева"), view("isometricOffAxis2Right", "Боком справа"),
        view("obliqueTopRight", "Косо вправо"), view("obliqueTopLeft", "Косо влево")]

    private static func form(_ id: String, _ name: String, bevel: String = "", _ size: Double = 6, depth: Double = 0, material: String = "warmMatte", turn: String? = nil) -> SolidPreset {
        SolidPreset(id: id, name: name) { s in
            s.bevel = bevel; s.depth = depth; s.material = material
            if !bevel.isEmpty { s.bevelW = size; s.bevelH = size }
            // Толщину спереди не видно: если объект ещё не повёрнут, поворачиваем
            if let t = turn, !s.isTurned, let v = views.first(where: { $0.id == t }) { v.apply(&s) }
        }
    }
    static let forms: [SolidPreset] = [
        form("none", "Без объёма"), form("soft", "Мягкий край", bevel: "softRound", 6), form("button", "Кнопка", bevel: "circle", 12),
        form("angle", "Фаска", bevel: "angle", 8), form("inset", "Вставка", bevel: "relaxedInset", 9), form("metal", "Металл", bevel: "circle", 9, material: "metal"),
        form("plastic", "Пластик", bevel: "convex", 14, material: "plastic"), form("plate", "Плитка", bevel: "circle", 3, depth: 14, turn: "perspectiveContrastingLeftFacing"),
        form("bar", "Брусок", depth: 40, turn: "isometricLeftDown"), form("ledge", "Выступ", depth: 60, turn: "obliqueTopRight")]
}

/// Карточка настроек с цветным значком
struct SolidCard<V: View>: View {
    let icon: String, title: String, tint: Color
    @ViewBuilder let content: () -> V
    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 7) {
                Sym(icon).font(.system(size: 11, weight: .semibold)).foregroundColor(.white).frame(width: 22, height: 22).background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(tint))
                Text(T(title)).font(.system(size: 12.5, weight: .semibold))
            }
            content()
        }
        .padding(10).frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Theme.card))
        .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).stroke(Theme.line, lineWidth: 0.75))
    }
}

struct SolidRow: View {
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
            NumberField(value: v, digits: 0) { v = min(max($0, range.lowerBound), range.upperBound) }.frame(width: 42, height: 20)
            Text(T(unit)).font(.system(size: 10.5)).foregroundColor(.secondary).frame(width: 14, alignment: .leading)
        }
    }
}

/// Рисунок скоса в разрезе
struct BevelSample: View {
    let kind: String
    var body: some View {
        Canvas { c, size in
            var s = Solid(); s.bevel = kind
            let w = Double(size.width), h = Double(size.height)
            var p = Path()
            p.move(to: P(3, h - 3))
            if kind.isEmpty { p.addLine(to: P(3, 6)) } else {
                for i in 0...24 {
                    let t = Double(i) / 24
                    p.addLine(to: P(3 + t * w * 0.5, h - 6 - s.profile(t) * (h - 12)))
                }
            }
            let top: Double = kind.isEmpty ? 6 : h - 6 - s.profile(1) * (h - 12)
            p.addLine(to: P(w - 3, top)); p.addLine(to: P(w - 3, h - 3)); p.closeSubpath()
            c.fill(p, with: .color(Tint.violet.opacity(0.28)))
            c.stroke(p, with: .color(Tint.violet), lineWidth: 1.2)
        }.frame(width: 40, height: 24)
    }
}

/// Левая часть окна: настройки объёма или поворота
struct SolidSide: View {
    @ObservedObject var m: SolidModel
    @ObservedObject var e: Editor
    let turn: Bool
    private static let bevels: [(id: String, name: String)] = [
        ("", "Нет"), ("circle", "Круглый"), ("softRound", "Мягкий"), ("angle", "Фаска"), ("relaxedInset", "Вставка"), ("slope", "Вогнутый"),
        ("convex", "Валик"), ("coolSlant", "Срез"), ("cross", "Уступ"), ("riblet", "Рёбра"), ("hardEdge", "Жёсткий"), ("artDeco", "Ступени")]
    private static let materials: [(id: String, name: String)] = [("matte", "Матовый"), ("warmMatte", "Обычный"), ("plastic", "Пластик"), ("metal", "Металл"), ("flat", "Плоский")]
    private static let lamps = ["tl", "t", "tr", "l", "", "r", "bl", "b", "br"]

    private var form: some View {
        VStack(spacing: 10) {
            SolidCard(icon: "cube.fill", title: "Толщина фигуры", tint: Tint.violet) {
                SolidRow(title: "Глубина", v: $m.s.depth, range: 0...300, tint: Tint.violet)
                HStack {
                    Text(T("Цвет граней")).font(.system(size: 11.5))
                    ColorButton(e: e, icon: "paintbrush.fill", help: T("Цвет граней"), last: .rgb("9A9A9A")) { c in if let c = c { m.s.side = Solid.Paint(node: c.node) } }
                    Spacer()
                    Button(T("Как заливка")) { m.s.side = nil }.controlSize(.small).disabled(m.s.side == nil)
                }
                if m.s.depth > 0 && !m.s.isTurned {
                    Label(T("Спереди толщину не видно: поверните объект на вкладке «Поворот»"), systemImage: "info.circle").font(.system(size: 10.5)).foregroundColor(Tint.orange).fixedSize(horizontal: false, vertical: true)
                }
            }
            SolidCard(icon: "square.on.square.squareshape.controlhandles", title: "Скос", tint: Tint.blue) {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 4), count: 4), spacing: 4) {
                    ForEach(SolidSide.bevels, id: \.id) { b in
                        Button { m.s.bevel = b.id } label: {
                            VStack(spacing: 3) { BevelSample(kind: b.id); Text(T(b.name)).font(.system(size: 9.5)).lineLimit(1) }.frame(maxWidth: .infinity).padding(.vertical, 5)
                        }.buttonStyle(RibbonButton(on: m.s.bevel == b.id, tint: Tint.violet))
                    }
                }
                if !m.s.bevel.isEmpty {
                    SolidRow(title: "Ширина", v: $m.s.bevelW, range: 1...100, tint: Tint.blue, zero: 6)
                    SolidRow(title: "Высота", v: $m.s.bevelH, range: 1...100, tint: Tint.blue, zero: 6)
                }
            }
            SolidCard(icon: "circle.lefthalf.filled", title: "Материал", tint: Tint.teal) {
                HStack(spacing: 3) {
                    ForEach(SolidSide.materials, id: \.id) { x in
                        Button { m.s.material = x.id } label: { Text(T(x.name)).font(.system(size: 10.5)).lineLimit(1).minimumScaleFactor(0.8).frame(maxWidth: .infinity).frame(height: 24) }
                            .buttonStyle(RibbonButton(on: m.s.material == x.id, tint: Tint.teal))
                    }
                }
            }
            SolidCard(icon: "sun.max.fill", title: "Свет", tint: Color(red: 0.92, green: 0.62, blue: 0.10)) {
                HStack(spacing: 14) {
                    LazyVGrid(columns: Array(repeating: GridItem(.fixed(28), spacing: 2), count: 3), spacing: 2) {
                        ForEach(SolidSide.lamps, id: \.self) { d in
                            if d.isEmpty { Sym("cube.fill").foregroundColor(.secondary).frame(width: 28, height: 24) } else {
                                Button { m.s.light = d } label: { Sym(m.s.light == d ? "sun.max.fill" : "circle.fill").font(.system(size: m.s.light == d ? 13 : 5)).foregroundColor(.orange).frame(width: 28, height: 24) }
                                    .buttonStyle(RibbonButton(on: m.s.light == d, tint: Tint.orange))
                            }
                        }
                    }.frame(width: 90)
                    Text(T("Откуда падает свет")).font(.system(size: 11)).foregroundColor(.secondary)
                }
            }
            SolidCard(icon: "square.dashed.inset.filled", title: "Контур", tint: Tint.green) {
                SolidRow(title: "Толщина", v: $m.s.contour, range: 0...30, tint: Tint.green)
                HStack {
                    Text(T("Цвет контура")).font(.system(size: 11.5))
                    ColorButton(e: e, icon: "pencil.tip", help: T("Цвет контура"), last: .rgb("000000")) { c in
                        guard let c = c else { return }
                        m.s.contourColor = Solid.Paint(node: c.node)
                        if m.s.contour == 0 { m.s.contour = 2 }
                    }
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
            SolidCard(icon: "rotate.3d", title: "Поворот", tint: Tint.teal) {
                SolidRow(title: "Влево и вправо", v: $m.s.lon, range: -180...180, tint: Tint.teal, unit: "°")
                SolidRow(title: "Вверх и вниз", v: $m.s.lat, range: -180...180, tint: Tint.teal, unit: "°")
                SolidRow(title: "По кругу", v: $m.s.rev, range: -180...180, tint: Tint.teal, unit: "°")
                SolidRow(title: "Перспектива", v: fov, range: 0...100, tint: Tint.teal, unit: "°")
                Button { var s = m.s; SolidPreset.views[0].apply(&s); m.s = s } label: { Text(T("Повернуть прямо")) }.controlSize(.small).disabled(!m.s.isTurned)
            }
            Label(T("Объект справа можно крутить мышью"), systemImage: "hand.draw").font(.system(size: 11)).foregroundColor(.secondary)
            if turnedText {
                Label(T("Пока вы набираете текст, фигура на слайде показывается прямо"), systemImage: "info.circle").font(.system(size: 11)).foregroundColor(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
    }
    private var turnedText: Bool { m.s.isTurned && (e.kind == .shape || e.kind == .text) }

    var body: some View { if turn { rotation } else { form } }
}

/// Правая часть: сам объект и готовые варианты
struct SolidStage: View {
    @ObservedObject var m: SolidModel
    let turn: Bool
    @State private var from: Solid? = nil

    var body: some View {
        VStack(spacing: 0) {
            ZStack {
                Checker()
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
            Rectangle().fill(Theme.line).frame(height: 1)
            ScrollView(.horizontal, showsIndicators: true) {
                HStack(spacing: 8) {
                    ForEach(turn ? SolidPreset.views : SolidPreset.forms, id: \.id) { p in
                        Button { var s = m.s; p.apply(&s); m.s = s } label: {
                            VStack(spacing: 4) {
                                ZStack {
                                    Color(white: 0.93)
                                    if let i = m.thumbs[p.id] { Image(decorative: i, scale: 2) }
                                }.frame(width: 84, height: 58).clipShape(RoundedRectangle(cornerRadius: 6)).overlay(RoundedRectangle(cornerRadius: 6).stroke(on(p) ? tint : Theme.line, lineWidth: on(p) ? 2.5 : 1))
                                Text(T(p.name)).font(.system(size: 10, weight: on(p) ? .semibold : .regular)).foregroundColor(on(p) ? tint : .primary).lineLimit(1)
                            }.frame(width: 92)
                        }.buttonStyle(.plain)
                    }
                }.padding(.horizontal, 14).padding(.vertical, 9)
            }.background(Theme.bar)
            .onAppear { m.samples(turn ? SolidPreset.views : SolidPreset.forms) }
        }.id(turn)
    }
    private var tint: Color { turn ? Tint.teal : Tint.violet }
    private func on(_ p: SolidPreset) -> Bool { var s = m.s; p.apply(&s); return s == m.s }
}

/// Переключатель вкладок с цветными значками
struct SolidTabs: View {
    let tabs: [(id: Int, icon: String, name: String, tint: Color)]
    @Binding var tab: Int
    var body: some View {
        HStack(spacing: 4) {
            ForEach(tabs, id: \.id) { t in
                Button { tab = t.id } label: {
                    HStack(spacing: 5) { Sym(t.icon).foregroundColor(t.tint); Text(T(t.name)).font(.system(size: 11.5, weight: tab == t.id ? .semibold : .regular)) }.frame(maxWidth: .infinity).frame(height: 27)
                }.buttonStyle(RibbonButton(on: tab == t.id, tint: t.tint))
            }
        }.padding(.horizontal, 12).padding(.bottom, 9)
    }
    static let form = (id: 1, icon: "cube.fill", name: "Объём", tint: Tint.violet)
    static let turn = (id: 2, icon: "rotate.3d", name: "Поворот", tint: Tint.teal)
}

struct SolidWindowView: View {
    @ObservedObject var m: SolidModel
    let e: Editor
    let cancel: () -> Void, done: () -> Void
    @State private var tab = 1

    var body: some View {
        HStack(spacing: 0) {
            VStack(spacing: 0) {
                HStack {
                    Text(T("Объёмная фигура")).font(.system(size: 15, weight: .bold))
                    Spacer()
                    Button { m.s = Solid() } label: { Sym("arrow.counterclockwise").foregroundColor(Tint.red).frame(width: 26, height: 24) }
                        .buttonStyle(RibbonButton(tint: Tint.red)).help(T("Убрать объём и поворот"))
                }.padding(.horizontal, 14).padding(.vertical, 11)
                SolidTabs(tabs: [SolidTabs.form, SolidTabs.turn], tab: $tab)
                ScrollView { SolidSide(m: m, e: e, turn: tab == 2).padding(.horizontal, 12).padding(.bottom, 12) }
            }.frame(width: 338).background(Theme.side)
            VStack(spacing: 0) {
                SolidStage(m: m, turn: tab == 2)
                Rectangle().fill(Theme.line).frame(height: 1)
                HStack(spacing: 8) {
                    Spacer()
                    Button(T("Отмена"), action: cancel).keyboardShortcut(.cancelAction)
                    Button(T("Готово"), action: done).keyboardShortcut(.defaultAction)
                }.padding(12).background(Theme.bar)
            }
        }.frame(width: 1040, height: 700).accentColor(Tint.violet)
    }
}
