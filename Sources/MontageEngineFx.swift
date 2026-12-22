// MontageEngineFx.swift — новый движок просмотра, этап 4: корректирующий слой, скрытие области, кеинг (вырезание фона по цвету),
// маска по человеку и предмету, режимы наложения. Правила — те же, что в сборке ffmpeg (MontageRender.plan, MontageHide, MontageMask).
import Foundation
import CoreImage
import ImageIO

enum MEngineFx {
    // MARK: корректирующий слой — цвет, резкость, размытие, мозаика и виньетка на всё, что собрано под ним

    static func adjust(_ under: CIImage, _ c: MClip, sc: MEngineScene) -> CIImage {
        let full = CGRect(x: 0, y: 0, width: sc.RW, height: sc.RH)
        var im = under.cropped(to: full)
        if let k = c.color {
            if let cd = MEngineColor.cube(k) {
                im = im.applyingFilter("CIColorCubeWithColorSpace", parameters: [
                    "inputCubeDimension": cd.dim, "inputCubeData": cd.data, "inputColorSpace": CGColorSpace(name: CGColorSpace.sRGB)!])
            }
            // у ffmpeg размытие и резкость корректирующего слоя — в точках кадра сборки (при выводе — кадра проекта)
            if k.sharpness > 0.001 {
                im = im.clampedToExtent().applyingFilter("CIUnsharpMask", parameters: [kCIInputRadiusKey: 1.4 * sc.k, kCIInputIntensityKey: k.sharpness * 1.5]).cropped(to: full)
            }
            if k.blur > 0.01 { im = MEngineTrans.blur(im, CGFloat(k.blur) * sc.k) }
            if k.mosaic > 0.01 {
                let b = (1 + k.mosaic * 59) * Double(sc.k)
                im = im.clampedToExtent().applyingFilter("CIPixellate", parameters: [kCIInputScaleKey: max(1, b), kCIInputCenterKey: CIVector(x: 0, y: sc.RH)]).cropped(to: full)
            }
        }
        if let v = c.vignette, v > 0.01 {
            // vignette ffmpeg: угол 0,2…1,1 рад — чем больше, тем сильнее и шире затемнение к краям
            let ang = 0.2 + v * 0.9
            im = im.applyingFilter("CIVignette", parameters: [kCIInputIntensityKey: ang * 1.6, kCIInputRadiusKey: 2.2 - ang])
                .cropped(to: full)
        }
        return im
    }

    // MARK: скрытие области — размытие или мозаика внутри движущейся рамки (ключи — линейно, как в выражении ffmpeg)

    static func hide(_ under: CIImage, _ c: MClip, _ h: MHide, t: Double, sc: MEngineScene) -> CIImage {
        let full = CGRect(x: 0, y: 0, width: sc.RW, height: sc.RH)
        let ks = ((c.keys ?? []).isEmpty ? [MKey(t: 0, x: 0.5, y: 0.5, w: 0.25, h: 0.25)] : (c.keys ?? [])).sorted { $0.t < $1.t }
        let local = t - c.start
        func lerp(_ f: (MKey) -> Double) -> Double {
            guard ks.count > 1 else { return f(ks[0]) }
            if local <= ks[0].t { return f(ks[0]) }
            for i in 0..<(ks.count - 1) where local < ks[i + 1].t {
                let a = ks[i], b = ks[i + 1]
                return f(a) + (f(b) - f(a)) * min(1, max(0, (local - a.t) / max(0.001, b.t - a.t)))
            }
            return f(ks[ks.count - 1])
        }
        let cx = lerp { $0.x }, cy = lerp { $0.y }
        let hw = lerp { max(0.02, $0.w) / 2 }, hh = lerp { max(0.02, $0.h) / 2 }
        let k1 = max(0, min(1, h.power))
        let src = under.cropped(to: full)
        let proc: CIImage
        if h.mode == 1 {
            let b = max(4, MHide.mosaicBlock(h.power) * Double(sc.RW) / 1920)
            proc = src.clampedToExtent().applyingFilter("CIPixellate", parameters: [kCIInputScaleKey: b, kCIInputCenterKey: CIVector(x: 0, y: sc.RH)]).cropped(to: full)
        } else {
            proc = MEngineTrans.blur(src, CGFloat((8 + k1 * 80) * Double(sc.RW) / 1920))
        }
        // маска считается на четверти кадра и растягивается, как у ffmpeg
        let mw = max(32, Int(sc.RW) / 4), mh = max(32, Int(sc.RH) / 4)
        let soft = 0.01 + max(0, min(1, h.feather)) * 0.5
        var px = [UInt8](repeating: 0, count: mw * mh)
        for y in 0..<mh {
            let dy = ((Double(y) + 0.5) / Double(mh) - cy) / hh
            for x in 0..<mw {
                let dx = ((Double(x) + 0.5) / Double(mw) - cx) / hw
                let d = h.ellipse ? (dx * dx + dy * dy).squareRoot() : max(abs(dx), abs(dy))
                px[y * mw + x] = UInt8(min(1, max(0, (1 - d) / soft)) * 255)
            }
        }
        guard let mask = grayImage(px, w: mw, h: mh) else { return under }
        let m = mask.transformed(by: CGAffineTransform(scaleX: sc.RW / CGFloat(mw), y: sc.RH / CGFloat(mh)))
        return proc.applyingFilter("CIBlendWithMask", parameters: [kCIInputBackgroundImageKey: src, kCIInputMaskImageKey: m]).cropped(to: full)
    }

    static func grayImage(_ px: [UInt8], w: Int, h: Int) -> CIImage? {
        let data = px.withUnsafeBufferPointer { Data(buffer: $0) }
        guard let prov = CGDataProvider(data: data as CFData), let cs = CGColorSpace(name: CGColorSpace.linearGray),
              let cg = CGImage(width: w, height: h, bitsPerComponent: 8, bitsPerPixel: 8, bytesPerRow: w, space: cs,
                               bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.none.rawValue), provider: prov, decode: nil,
                               shouldInterpolate: true, intent: .defaultIntent) else { return nil }
        return CIImage(cgImage: cg)
    }

    // MARK: кеинг — таблица цвета: точка → (цвет после подавления отсвета) и отдельно → прозрачность

    private static var keyCubes: [String: (color: Data, alpha: Data)] = [:]
    private static let lock = NSLock()
    static let keyDim = 48

    private static func keyCube(_ kg: MKeying) -> (color: Data, alpha: Data) {
        let id = "\(kg.color)|\(kg.rgbMode)|\(kg.similarity)|\(kg.blend)|\(kg.despill)"
        lock.lock()
        if let c = keyCubes[id] { lock.unlock(); return c }
        lock.unlock()
        let d = keyDim
        let kr = Double(kg.rgb.r) / 255, kgc = Double(kg.rgb.g) / 255, kb = Double(kg.rgb.b) / 255
        func uv(_ r: Double, _ g: Double, _ b: Double) -> (Double, Double) {
            (128 + (-0.168736 * r - 0.331264 * g + 0.5 * b) * 255, 128 + (0.5 * r - 0.418688 * g - 0.081312 * b) * 255)
        }
        let kuv = uv(kr, kgc, kb)
        let sim = min(0.5, max(0.01, kg.similarity)), bl = min(0.5, max(0, kg.blend))
        let blueSpill = kg.rgb.b > kg.rgb.g + 20
        let mix = min(1, kg.despill)
        var col = [Float](repeating: 1, count: d * d * d * 4)
        var alp = [Float](repeating: 1, count: d * d * d * 4)
        for bi in 0..<d { for gi in 0..<d { for ri in 0..<d {
            var r = Double(ri) / Double(d - 1), g = Double(gi) / Double(d - 1), b = Double(bi) / Double(d - 1)
            let diff: Double
            if kg.rgbMode {
                let dr = r - kr, dg = g - kgc, db = b - kb
                diff = ((dr * dr + dg * dg + db * db) / 3).squareRoot()
            } else {
                let p = uv(r, g, b)
                let du = p.0 - kuv.0, dv = p.1 - kuv.1
                diff = ((du * du + dv * dv) / (255 * 255 * 2)).squareRoot()
            }
            let a = bl > 0.0001 ? min(1, max(0, (diff - sim) / bl)) : (diff > sim ? 1 : 0)
            if mix > 0.001 {
                // подавление отсвета фона на краях: лишний зелёный (или синий) сверх соседних каналов убирается
                if blueSpill { let s = max(0, b - max(r, g)); b -= s * mix } else { let s = max(0, g - max(r, b)); g -= s * mix }
            }
            let i = ((bi * d + gi) * d + ri) * 4
            col[i] = Float(r); col[i + 1] = Float(g); col[i + 2] = Float(b)
            alp[i] = Float(a); alp[i + 1] = Float(a); alp[i + 2] = Float(a)
        } } }
        let out = (col.withUnsafeBufferPointer { Data(buffer: $0) }, alp.withUnsafeBufferPointer { Data(buffer: $0) })
        lock.lock()
        if keyCubes.count > 16 { keyCubes.removeAll() }
        keyCubes[id] = out
        lock.unlock()
        return out
    }

    /// Вырезание фона по цвету: прозрачность по таблице, край сжимается и смягчается (в точках исходника, ratio — масштаб к ним)
    static func key(_ im: CIImage, _ kg: MKeying, ratio: CGFloat) -> CIImage {
        let cube = keyCube(kg)
        let cs = CGColorSpace(name: CGColorSpace.sRGB)!
        let ext = im.extent
        let color = im.applyingFilter("CIColorCubeWithColorSpace", parameters: ["inputCubeDimension": keyDim, "inputCubeData": cube.color, "inputColorSpace": cs])
        var mask = im.applyingFilter("CIColorCubeWithColorSpace", parameters: ["inputCubeDimension": keyDim, "inputCubeData": cube.alpha, "inputColorSpace": cs])
        if kg.shrink > 0 {
            mask = mask.clampedToExtent().applyingFilter("CIMorphologyMinimum", parameters: [kCIInputRadiusKey: CGFloat(min(6, kg.shrink)) * max(0.5, ratio)]).cropped(to: ext)
        }
        if kg.feather > 0.01 { mask = MEngineTrans.blur(mask, CGFloat(min(8, kg.feather)) * max(0.5, ratio)) }
        if kg.showMask { return mask }
        return MEngineTrans.masked(color, mask)
    }

    // MARK: маска по человеку и предмету — готовые кадры маски с того же места исходника

    private static var maskFrames: [String: CIImage] = [:]
    private static var maskOrder: [String] = []

    private static func maskFrame(_ dir: String, _ k: Int, tries: Int = 0) -> CIImage? {
        let p = dir + String(format: "/m%05d.png", max(0, k))
        lock.lock()
        if let m = maskFrames[p] { lock.unlock(); return m }
        lock.unlock()
        guard let src = CGImageSourceCreateWithURL(URL(fileURLWithPath: p) as CFURL, nil), let cg0 = CGImageSourceCreateImageAtIndex(src, 0, nil) else {
            // кадры маски кончились чуть раньше (у ffmpeg — продление последнего кадра): берём соседний, но не дальше нескольких
            return k > 0 && tries < 6 ? maskFrame(dir, k - 1, tries: tries + 1) : nil
        }
        // маска переписывается в 8-битный серый без цветового пространства (linearGray): значения 0…255 — ровно прозрачность,
        // как у format=gray у ffmpeg, без пересчёта гаммы и профиля из файла
        let w = cg0.width, h = cg0.height
        var px = [UInt8](repeating: 0, count: w * h)
        guard let gctx = CGContext(data: &px, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w,
                                   space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return nil }     // как записано — без пересчёта
        gctx.draw(cg0, in: CGRect(x: 0, y: 0, width: w, height: h))
        guard let im = grayImage(px, w: w, h: h) else { return nil }
        lock.lock()
        maskFrames[p] = im; maskOrder.append(p)
        while maskOrder.count > 24 { maskFrames.removeValue(forKey: maskOrder.removeFirst()) }
        lock.unlock()
        return im
    }

    /// Кадр маски в момент srcT исходника: готовый файл, а у ручной маски — фигуры рисуются на лету
    private static func maskAt(_ am: MAutoMask, _ srcT: Double) -> CIImage? {
        if let shapes = am.hand, !shapes.isEmpty { return grayImage(MHand.raster(shapes, srcT, am.w, am.h, base: MHand.autoFrame(am, srcT)), w: am.w, h: am.h) }
        return maskFrame(am.dir, Int(((srcT - am.from) * Double(am.fps)).rounded(.down)))
    }

    /// Маска «Человек и предмет» для «Панели эффектов»: на «родном» кадре клипа, край и мягкость — как у маски, без инверсии
    static func autoMaskRaw(_ im0: CIImage, _ c: MClip, local: Double, mask am: MAutoMask) -> CIImage? {
        let ext = im0.extent
        let srcT = c.inPoint + local * c.speed
        guard var m = maskAt(am, srcT) else { return nil }
        m = m.transformed(by: CGAffineTransform(scaleX: ext.width / max(1, m.extent.width), y: ext.height / max(1, m.extent.height)))
            .transformed(by: CGAffineTransform(translationX: ext.minX, y: ext.minY))
        let toSrc = ext.width / CGFloat(max(1, am.w))
        let r = Double(am.w) / 1280
        if am.grow != 0 {
            let passes = CGFloat(min(12, max(1, Int((Double(abs(am.grow)) * r).rounded()))))
            m = m.clampedToExtent().applyingFilter(am.grow > 0 ? "CIMorphologyMaximum" : "CIMorphologyMinimum",
                                                   parameters: [kCIInputRadiusKey: passes * toSrc]).cropped(to: ext)
        }
        if am.feather > 0.01 { m = MEngineTrans.blur(m, CGFloat(am.feather * 6 * r) * toSrc) }
        return m.cropped(to: ext)
    }

    static func autoMask(_ im0: CIImage, _ c: MClip, local: Double) -> CIImage {
        guard let am = c.activeMask, am.mode != 5 else { return im0 }       // 5 — маска только для «Панели эффектов»
        let ext = im0.extent
        let srcT = c.inPoint + local * c.speed
        guard var m = maskAt(am, srcT) else { return im0 }
        m = m.transformed(by: CGAffineTransform(scaleX: ext.width / max(1, m.extent.width), y: ext.height / max(1, m.extent.height)))
            .transformed(by: CGAffineTransform(translationX: ext.minX, y: ext.minY))
        let toSrc = ext.width / CGFloat(max(1, am.w))       // точки маски → точки кадра клипа
        let r = Double(am.w) / 1280
        if am.grow != 0 {
            let passes = CGFloat(min(12, max(1, Int((Double(abs(am.grow)) * r).rounded()))))
            m = m.clampedToExtent().applyingFilter(am.grow > 0 ? "CIMorphologyMaximum" : "CIMorphologyMinimum",
                                                   parameters: [kCIInputRadiusKey: passes * toSrc]).cropped(to: ext)
        }
        if am.feather > 0.01 { m = MEngineTrans.blur(m, CGFloat(am.feather * 6 * r) * toSrc) }
        if am.invert { m = m.applyingFilter("CIColorInvert") }
        if am.mode == 0 { return MEngineTrans.masked(im0, m) }
        let amount = min(1, max(0, am.amount)), kw = Double(am.w) / 1920
        var bg: CIImage
        switch am.mode {
        case 1: bg = MEngineTrans.blur(im0, CGFloat((4 + amount * 56) * kw) * toSrc)
        case 2: bg = im0.applyingFilter("CIColorControls", parameters: [kCIInputSaturationKey: max(0, 1 - amount * 1.4)])
        case 4:
            var a = MColorAdj()
            a.exposure = am.cExp; a.saturation = am.cSat; a.warmth = am.cWarm
            bg = im0
            if let cd = MEngineColor.cube(a) {
                bg = im0.applyingFilter("CIColorCubeWithColorSpace", parameters: ["inputCubeDimension": cd.dim, "inputCubeData": cd.data,
                                                                                    "inputColorSpace": CGColorSpace(name: CGColorSpace.sRGB)!])
            }
        default:
            var a = MColorAdj()
            a.brightness = -0.1 - amount * 0.7; a.saturation = 1 - amount * 0.5
            bg = im0
            if let cd = MEngineColor.cube(a) {
                bg = im0.applyingFilter("CIColorCubeWithColorSpace", parameters: ["inputCubeDimension": cd.dim, "inputCubeData": cd.data,
                                                                                    "inputColorSpace": CGColorSpace(name: CGColorSpace.sRGB)!])
            }
        }
        return im0.applyingFilter("CIBlendWithMask", parameters: [kCIInputBackgroundImageKey: bg, kCIInputMaskImageKey: m]).cropped(to: ext)
    }

    // MARK: режим наложения — слой смешивается с тем, что под ним, а ложится по своей прозрачности

    static func blend(_ layer: CIImage, under: CIImage, mode: MBlend, sc: MEngineScene) -> CIImage {
        let full = CGRect(x: 0, y: 0, width: sc.RW, height: sc.RH)
        let name: String
        switch mode {
        case .multiply: name = "CIMultiplyBlendMode"
        case .screen: name = "CIScreenBlendMode"
        case .overlay: name = "CIOverlayBlendMode"
        case .softlight: name = "CISoftLightBlendMode"
        case .hardlight: name = "CIHardLightBlendMode"
        case .lighten: name = "CILightenBlendMode"
        case .darken: name = "CIDarkenBlendMode"
        case .difference: name = "CIDifferenceBlendMode"
        case .exclusion: name = "CIExclusionBlendMode"
        case .addition: name = "CIAdditionCompositing"
        case .dodge: name = "CIColorDodgeBlendMode"
        case .burn: name = "CIColorBurnBlendMode"
        }
        let black = CIImage(color: .black).cropped(to: full)
        let opaque = layer.composited(over: black)               // как у ffmpeg: слой на прозрачном (чёрном) холсте
        let mixed = opaque.applyingFilter(name, parameters: [kCIInputBackgroundImageKey: under.cropped(to: full)]).cropped(to: full)
        return mixed.applyingFilter("CIBlendWithAlphaMask", parameters: [kCIInputBackgroundImageKey: under, kCIInputMaskImageKey: layer]).cropped(to: full)
    }
}
