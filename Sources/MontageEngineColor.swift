// MontageEngineColor.swift — цветокоррекция в новом движке просмотра.
// Всё, что меняет цвет точки независимо от соседних (таблица LUT, экспозиция, чёрная и белая точки, яркость, контраст, насыщенность,
// гамма, оттенок, теплота, тон, круги теней, средних и светов, кривые), сводится в одну цветовую таблицу 64×64×64.
// Точная таблица считается тем же ffmpeg и теми же фильтрами, что при выводе: через него один раз пропускается эталонная картинка
// (haldclutsrc) — это занимает доли секунды и повторяется только при смене настроек цвета, не при каждой правке монтажа.
// Пока точная таблица считается (например, пока тянут ползунок), кадр показывается по приближённой, посчитанной здесь же.
// При ключах цвета таблицы считаются для каждого ключа и плавно смешиваются между ними.
import Foundation
import CoreImage
import ImageIO
import Accelerate

extension Notification.Name { static let montageEngineCube = Notification.Name("montageEngineCube") }

enum MEngineColor {
    // MARK: фильтры ffmpeg — те же, что в MontageRender.plan (держать в согласии)

    private static func n(_ v: Double) -> String {
        var s = String(format: "%.6f", v)
        while s.contains(".") && (s.hasSuffix("0") || s.hasSuffix(".")) { s.removeLast() }
        return s == "-0" ? "0" : s
    }

    /// Цепочка ffmpeg для цвета точки (без размытия, резкости и мозаики)
    static func chain(_ k: MColorAdj) -> [String] {
        var f: [String] = []
        if let lp = k.lut, let safe = MontageRender.safeLUT(lp) { f.append("lut3d=file='\(safe)':interp=tetrahedral") }
        if abs(k.exposure) > 0.01 {
            let e = n(pow(2, k.exposure))
            f.append("lutrgb=r='clip(val*\(e),minval,maxval)':g='clip(val*\(e),minval,maxval)':b='clip(val*\(e),minval,maxval)'")
        }
        if k.blackPoint > 0.003 || k.whitePoint < 0.997 {
            let b = n(min(0.5, max(0, k.blackPoint))), w = n(max(k.blackPoint + 0.05, min(1, k.whitePoint)))
            f.append("colorlevels=rimin=\(b):gimin=\(b):bimin=\(b):rimax=\(w):gimax=\(w):bimax=\(w)")
        }
        if abs(k.brightness) > 0.001 || abs(k.contrast - 1) > 0.001 || abs(k.saturation - 1) > 0.001 || abs(k.gamma - 1) > 0.001 {
            f.append("eq=brightness=\(n(k.brightness)):contrast=\(n(k.contrast)):saturation=\(n(k.saturation)):gamma=\(n(k.gamma))")
        }
        if abs(k.hue) > 0.5 { f.append("hue=h=\(n(k.hue))") }
        if abs(k.warmth) > 0.001 {
            let w = n(k.warmth * 0.3), cw = n(-k.warmth * 0.3)
            f.append("colorbalance=rs=\(w):bs=\(cw):rm=\(w):bm=\(cw):rh=\(w):bh=\(cw)")
        }
        if abs(k.tint) > 0.003 {
            let g = n(-k.tint * 0.3), rb = n(k.tint * 0.15)
            f.append("colorbalance=rs=\(rb):gs=\(g):bs=\(rb):rm=\(rb):gm=\(g):bm=\(rb):rh=\(rb):gh=\(g):bh=\(rb)")
        }
        if k.lift?.isActive == true || k.mid?.isActive == true || k.gain?.isActive == true {
            let a = (k.lift ?? MWheel()).rgb, b = (k.mid ?? MWheel()).rgb, g = (k.gain ?? MWheel()).rgb
            f.append("colorbalance=rs=\(n(a.r)):gs=\(n(a.g)):bs=\(n(a.b)):rm=\(n(b.r)):gm=\(n(b.g)):bm=\(n(b.b)):rh=\(n(g.r)):gh=\(n(g.g)):bh=\(n(g.b))")
        }
        if let cv = k.curves, cv.isActive {
            func pts(_ p: [MPt]) -> String { p.sorted { $0.x < $1.x }.map { "\(n($0.x))/\(n($0.y))" }.joined(separator: " ") }
            var parts: [String] = []
            for (name, arr) in [("master", cv.master), ("red", cv.red), ("green", cv.green), ("blue", cv.blue)] where !MCurves.isFlat(arr) {
                parts.append("\(name)='\(pts(arr))'")
            }
            f.append("curves=" + parts.joined(separator: ":"))
        }
        return f
    }

    /// Цвет клипа в момент local: с ключами — значения ключей подставлены и сглажены
    static func adj(_ base: MColorAdj, key k: MKey) -> MColorAdj {
        var a = base
        if let v = k.bri { a.brightness = v }
        if let v = k.con { a.contrast = v }
        if let v = k.sat { a.saturation = v }
        if let v = k.gam { a.gamma = v }
        if let v = k.hue { a.hue = v }
        if let v = k.warm { a.warmth = v }
        if let v = k.exp { a.exposure = v }
        if let v = k.blk { a.blackPoint = v }
        if let v = k.wht { a.whitePoint = v }
        if let v = k.tnt { a.tint = v }
        return a
    }

    // MARK: таблицы

    static let dim = 64            // точная
    static let approxDim = 32      // приближённая

    private static let lock = NSLock()
    private static var exact: [String: Data] = [:]
    private static var exactOrder: [String] = []
    private static var approx: [String: Data] = [:]
    private static var pending: [String: (adj: MColorAdj, at: Date)] = [:]
    private static var working = false
    private static let queue = DispatchQueue(label: "montage.engine.cube", qos: .userInitiated)

    static func key(_ k: MColorAdj) -> String { chain(k).joined(separator: ",") }

    /// Таблица для настроек цвета: точная, если уже готова, иначе приближённая (а точная ставится в очередь). nil — цвет не меняется
    static func cube(_ k: MColorAdj) -> (data: Data, dim: Int)? {
        let ch = chain(k)
        guard !ch.isEmpty else { return nil }
        let id = ch.joined(separator: ",")
        if let e = exactCube(id, k) { return (e, dim) }
        lock.lock()
        if let a = approx[id] { lock.unlock(); return (a, approxDim) }
        lock.unlock()
        let a = makeApprox(k)
        lock.lock()
        if approx.count > 64 { approx.removeAll() }
        approx[id] = a
        lock.unlock()
        return (a, approxDim)
    }

    /// Готовая точная таблица (или nil, и тогда она ставится в очередь)
    static func exactCube(_ id: String, _ k: MColorAdj) -> Data? {
        lock.lock()
        if let e = exact[id] { lock.unlock(); return e }
        pending[id] = (k, Date())
        let start = !working
        if start { working = true }
        lock.unlock()
        if start { queue.async { work() } }
        return nil
    }

    private static func work() {
        while true {
            lock.lock()
            // нужные недавно: старые запросы (ползунок уже ушёл дальше) отбрасываются, считается самое свежее
            let now = Date()
            pending = pending.filter { now.timeIntervalSince($0.value.at) < 1.5 }
            guard let next = pending.max(by: { $0.value.at < $1.value.at }) else { working = false; lock.unlock(); return }
            pending.removeValue(forKey: next.key)
            lock.unlock()
            let d = runFFmpeg(next.value.adj)
            lock.lock()
            if let d = d {
                exact[next.key] = d
                exactOrder.append(next.key)
                while exactOrder.count > 24 { exact.removeValue(forKey: exactOrder.removeFirst()) }
            } else {
                exact[next.key] = makeApproxData(next.value.adj, dim: dim)     // ffmpeg не справился — остаётся приближённая, без новых попыток
            }
            lock.unlock()
            DispatchQueue.main.async { NotificationCenter.default.post(name: .montageEngineCube, object: nil) }
        }
    }

    /// Эталонная картинка всех цветов через те же фильтры ffmpeg → таблица 64×64×64
    private static func runFFmpeg(_ k: MColorAdj) -> Data? {
        guard let t = ToolsManager.shared.tools else { return nil }
        let out = FileManager.default.temporaryDirectory.appendingPathComponent("mtcube-\(UUID().uuidString).png")
        defer { try? FileManager.default.removeItem(at: out) }
        let vf = (chain(k) + ["format=rgb24"]).joined(separator: ",")
        let args = ["-hide_banner", "-nostdin", "-y", "-loglevel", "error", "-f", "lavfi", "-i", "haldclutsrc=level=8",
                    "-vf", vf, "-frames:v", "1", out.path]
        let r = FFmpegRunner.run(t.ffmpeg, args: args, duration: nil, register: { _ in }, lowPriority: false, progress: { _ in })
        guard r.status == 0, let src = CGImageSourceCreateWithURL(out as CFURL, nil),
              let img = CGImageSourceCreateImageAtIndex(src, 0, nil), img.width == 512, img.height == 512 else { return nil }
        var px = [UInt8](repeating: 0, count: 512 * 512 * 4)
        guard let ctx = CGContext(data: &px, width: 512, height: 512, bitsPerComponent: 8, bytesPerRow: 512 * 4,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        ctx.draw(img, in: CGRect(x: 0, y: 0, width: 512, height: 512))
        // порядок точек эталонной картинки совпадает с порядком таблицы Core Image: красный быстрее всех, потом зелёный, потом синий
        var f = [Float](repeating: 1, count: 512 * 512 * 4)
        for i in 0..<(512 * 512) {
            f[i * 4] = Float(px[i * 4]) / 255
            f[i * 4 + 1] = Float(px[i * 4 + 1]) / 255
            f[i * 4 + 2] = Float(px[i * 4 + 2]) / 255
        }
        return f.withUnsafeBufferPointer { Data(buffer: $0) }
    }

    /// Смесь двух таблиц одного размера: a·(1−s) + b·s
    static func blend(_ a: Data, _ b: Data, _ s: Double) -> Data {
        guard a.count == b.count else { return s < 0.5 ? a : b }
        let n = a.count / 4
        var out = [Float](repeating: 0, count: n)
        var t = Float(min(1, max(0, s)))
        a.withUnsafeBytes { pa in
            b.withUnsafeBytes { pb in
                vDSP_vintb(pa.bindMemory(to: Float.self).baseAddress!, 1, pb.bindMemory(to: Float.self).baseAddress!, 1, &t, &out, 1, vDSP_Length(n))
            }
        }
        return out.withUnsafeBufferPointer { Data(buffer: $0) }
    }

    // MARK: приближённая таблица (пока ffmpeg считает точную)

    private static func makeApprox(_ k: MColorAdj) -> Data { makeApproxData(k, dim: approxDim) }

    private static func makeApproxData(_ k: MColorAdj, dim d: Int) -> Data {
        let cm = k.curves.map { curveFns($0) }
        let wl = (k.lift ?? MWheel()).rgb, wm = (k.mid ?? MWheel()).rgb, wg = (k.gain ?? MWheel()).rgb
        let wheels = k.lift?.isActive == true || k.mid?.isActive == true || k.gain?.isActive == true
        let ex = abs(k.exposure) > 0.01 ? pow(2, k.exposure) : 1
        let bp = min(0.5, max(0, k.blackPoint)), wp = max(k.blackPoint + 0.05, min(1, k.whitePoint))
        let levels = k.blackPoint > 0.003 || k.whitePoint < 0.997
        let eq = abs(k.brightness) > 0.001 || abs(k.contrast - 1) > 0.001 || abs(k.saturation - 1) > 0.001 || abs(k.gamma - 1) > 0.001
        let hr = k.hue * Double.pi / 180, hc = cos(hr), hs = sin(hr)
        var f = [Float](repeating: 1, count: d * d * d * 4)
        func clip(_ v: Double) -> Double { min(1, max(0, v)) }
        func balance(_ r: inout Double, _ g: inout Double, _ b: inout Double, _ s: (r: Double, g: Double, b: Double), _ m: (r: Double, g: Double, b: Double), _ h: (r: Double, g: Double, b: Double)) {
            let l = max(r, g, b) + min(r, g, b)
            let a = 4.0, bb = 0.333, sc = 0.7
            let ws = clip((bb - l) * a + 0.5) * sc
            let wm = clip((l - bb) * a + 0.5) * clip((1 - l - bb) * a + 0.5) * sc
            let wh = clip((l + bb - 1) * a + 0.5) * sc
            r = clip(r + s.r * ws + m.r * wm + h.r * wh)
            g = clip(g + s.g * ws + m.g * wm + h.g * wh)
            b = clip(b + s.b * ws + m.b * wm + h.b * wh)
        }
        for bi in 0..<d { for gi in 0..<d { for ri in 0..<d {
            var r = Double(ri) / Double(d - 1), g = Double(gi) / Double(d - 1), b = Double(bi) / Double(d - 1)
            if ex != 1 { r = clip(r * ex); g = clip(g * ex); b = clip(b * ex) }
            if levels { r = clip((r - bp) / (wp - bp)); g = clip((g - bp) / (wp - bp)); b = clip((b - bp) / (wp - bp)) }
            if eq || abs(k.hue) > 0.5 {
                // яркость (BT.601, ограниченный диапазон, как у ffmpeg для eq и hue)
                var y = 0.299 * r + 0.587 * g + 0.114 * b
                var cb = (b - y) * 0.564, cr = (r - y) * 0.713
                if eq {
                    var v = k.contrast * ((16 + 219 * y) / 255 - 0.5) + 0.5 + k.brightness
                    v = v <= 0 ? 0 : min(1, pow(v, 1 / max(0.05, k.gamma)))
                    y = (v * 255 - 16) / 219
                    cb *= k.saturation; cr *= k.saturation
                }
                if abs(k.hue) > 0.5 { let u = cb * hc - cr * hs, w = cb * hs + cr * hc; cb = u; cr = w }
                r = clip(y + cr / 0.713); b = clip(y + cb / 0.564); g = clip((y - 0.299 * r - 0.114 * b) / 0.587)
            }
            if abs(k.warmth) > 0.001 {
                let w = k.warmth * 0.3
                balance(&r, &g, &b, (w, 0, -w), (w, 0, -w), (w, 0, -w))
            }
            if abs(k.tint) > 0.003 {
                let gg = -k.tint * 0.3, rb = k.tint * 0.15
                balance(&r, &g, &b, (rb, gg, rb), (rb, gg, rb), (rb, gg, rb))
            }
            if wheels { balance(&r, &g, &b, wl, wm, wg) }
            if let c = cm { r = c.m(c.r(r)); g = c.m(c.g(g)); b = c.m(c.b(b)) }
            let i = ((bi * d + gi) * d + ri) * 4
            f[i] = Float(r); f[i + 1] = Float(g); f[i + 2] = Float(b)
        } } }
        return f.withUnsafeBufferPointer { Data(buffer: $0) }
    }

    /// Кривые: естественный кубический сплайн через точки (как у ffmpeg curves), за крайними точками — их значения
    private static func curveFns(_ cv: MCurves) -> (m: (Double) -> Double, r: (Double) -> Double, g: (Double) -> Double, b: (Double) -> Double) {
        func spline(_ pts0: [MPt]) -> (Double) -> Double {
            let pts = pts0.sorted { $0.x < $1.x }
            guard pts.count >= 2, !MCurves.isFlat(pts) else { return { $0 } }
            let xs = pts.map { $0.x }, ys = pts.map { $0.y }
            let n = xs.count
            var m = [Double](repeating: 0, count: n)
            if n > 2 {
                var a = [Double](repeating: 0, count: n), b = [Double](repeating: 0, count: n), c = [Double](repeating: 0, count: n), r = [Double](repeating: 0, count: n)
                b[0] = 1; b[n - 1] = 1
                for i in 1..<(n - 1) {
                    let h0 = max(1e-6, xs[i] - xs[i - 1]), h1 = max(1e-6, xs[i + 1] - xs[i])
                    a[i] = h0; b[i] = 2 * (h0 + h1); c[i] = h1
                    r[i] = 6 * ((ys[i + 1] - ys[i]) / h1 - (ys[i] - ys[i - 1]) / h0)
                }
                for i in 1..<n { let w = a[i] / b[i - 1]; b[i] -= w * c[i - 1]; r[i] -= w * r[i - 1] }
                m[n - 1] = r[n - 1] / b[n - 1]
                for i in stride(from: n - 2, through: 0, by: -1) { m[i] = (r[i] - c[i] * m[i + 1]) / b[i] }
            }
            return { x in
                if x <= xs[0] { return min(1, max(0, ys[0])) }
                if x >= xs[n - 1] { return min(1, max(0, ys[n - 1])) }
                var i = 0
                while i < n - 2 && x > xs[i + 1] { i += 1 }
                let h = max(1e-6, xs[i + 1] - xs[i]), t = x - xs[i], u = xs[i + 1] - x
                let v = m[i] * u * u * u / (6 * h) + m[i + 1] * t * t * t / (6 * h)
                    + (ys[i] / h - m[i] * h / 6) * u + (ys[i + 1] / h - m[i + 1] * h / 6) * t
                return min(1, max(0, v))
            }
        }
        return (spline(cv.master), spline(cv.red), spline(cv.green), spline(cv.blue))
    }

    // MARK: применение к кадру клипа

    /// Цвет, резкость, размытие и мозаика клипа в момент local. ratio — во сколько раз кадр в просмотре меньше исходника
    /// (размытие и резкость у ffmpeg считаются в точках исходника)
    static func apply(_ im0: CIImage, _ c: MClip, local: Double, ratio: CGFloat) -> CIImage {
        let colorKeys = c.animBri || c.animCon || c.animSat || c.animGam || c.animHue || c.animWarm || c.animSharp || c.animBlur
            || c.animExp || c.animBlk || c.animWht || c.animTnt
        guard c.color != nil || colorKeys else { return im0 }
        let base = c.color ?? MColorAdj()
        var im = im0
        let ks = (c.keys ?? []).sorted { $0.t < $1.t }
        let colorAnim = c.animBri || c.animCon || c.animSat || c.animGam || c.animHue || c.animWarm || c.animExp || c.animBlk || c.animWht || c.animTnt
        var cubeData: (Data, Int)?
        if colorAnim, ks.count >= 2 {
            // ключи цвета: точные таблицы ключей и плавная смесь между ними; пока их нет — приближённая по сглаженным значениям
            var i = 0
            while i < ks.count - 2 && local >= ks[i + 1].t { i += 1 }
            let a = ks[i], b = ks[i + 1]
            let ca = adj(base, key: a), cb = adj(base, key: b)
            let ida = key(ca), idb = key(cb)
            if local <= a.t, !ida.isEmpty, let e = exactCube(ida, ca) { cubeData = (e, dim) }
            else if local >= b.t, !idb.isEmpty, let e = exactCube(idb, cb) { cubeData = (e, dim) }
            else if !ida.isEmpty, !idb.isEmpty, let ea = exactCube(ida, ca), let eb = exactCube(idb, cb) {
                let s = MEase.shape((local - a.t) / max(0.001, b.t - a.t), a, def: true)
                cubeData = (blend(ea, eb, s), dim)
            } else {
                var cur = base
                cur.brightness = mkInterp(ks, local, ease: true) { $0.bri ?? base.brightness }
                cur.contrast = mkInterp(ks, local, ease: true) { $0.con ?? base.contrast }
                cur.saturation = mkInterp(ks, local, ease: true) { $0.sat ?? base.saturation }
                cur.gamma = mkInterp(ks, local, ease: true) { $0.gam ?? base.gamma }
                cur.hue = mkInterp(ks, local, ease: true) { $0.hue ?? base.hue }
                cur.warmth = mkInterp(ks, local, ease: true) { $0.warm ?? base.warmth }
                cur.exposure = mkInterp(ks, local, ease: true) { $0.exp ?? base.exposure }
                cur.blackPoint = mkInterp(ks, local, ease: true) { $0.blk ?? base.blackPoint }
                cur.whitePoint = mkInterp(ks, local, ease: true) { $0.wht ?? base.whitePoint }
                cur.tint = mkInterp(ks, local, ease: true) { $0.tnt ?? base.tint }
                if let cd = cube(cur) { cubeData = (cd.data, cd.dim) }
            }
        } else if let cd = cube(base) {
            cubeData = (cd.data, cd.dim)
        }
        if let (data, d) = cubeData {
            im = im.applyingFilter("CIColorCubeWithColorSpace", parameters: [
                "inputCubeDimension": d, "inputCubeData": data, "inputColorSpace": CGColorSpace(name: CGColorSpace.sRGB)!])
        }
        let ext = im.extent
        let sharp = c.animSharp && !ks.isEmpty ? mkInterp(ks, local, ease: true) { $0.sharp ?? base.sharpness } * 0.5 : base.sharpness * 1.5
        if sharp > 0.001 {
            im = im.clampedToExtent().applyingFilter("CIUnsharpMask", parameters: [kCIInputRadiusKey: 1.4 * ratio, kCIInputIntensityKey: sharp]).cropped(to: ext)
        }
        let blur = c.animBlur && !ks.isEmpty ? mkInterp(ks, local, ease: true) { $0.blur ?? base.blur } : base.blur
        if blur > 0.01 {
            im = im.clampedToExtent().applyingFilter("CIGaussianBlur", parameters: [kCIInputRadiusKey: blur * Double(ratio)]).cropped(to: ext)
        }
        if base.mosaic > 0.01 {
            let b = (1 + base.mosaic * 59) * Double(ratio)
            im = im.clampedToExtent().applyingFilter("CIPixellate", parameters: [kCIInputScaleKey: max(1, b),
                                                                                  kCIInputCenterKey: CIVector(x: ext.minX, y: ext.maxY)]).cropped(to: ext)
        }
        return im
    }
}
