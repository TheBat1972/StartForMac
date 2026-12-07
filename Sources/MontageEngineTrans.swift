// MontageEngineTrans.swift — переходы в новом движке просмотра, по тем же правилам, что в сборке ffmpeg (MontageRender.plan):
// переход — это эффект входящего клипа поверх предыдущего (проявление, маска формы, выезд, увеличение, размытие, разбег цветов),
// плюс у некоторых — цветной слой поверх всего (затемнение, вспышка, засветка, тень страницы) и эффект уходящего клипа.
// Поля масок (шторки, диафрагма, жалюзи, мозаика…) считаются один раз на размер и тип и хранятся готовой картинкой.
import Foundation
import CoreImage
import ImageIO

/// Слой поверх всего, что нарисовано до него: цвет с прозрачностью или тень перелистывания
struct MEngineExtra {
    enum Kind { case dip, flash, tint(CIColor, inFrac: Double, outFrac: Double, mul: Double), pageShadow }
    let kind: Kind
    let s: Double          // начало слоя (время монтажа)
    let d: Double          // длительность перехода
}

enum MEngineTrans {
    static func smooth(_ u: Double) -> Double { let u = min(1, max(0, u)); return u * u * (3 - 2 * u) }

    static func alpha(_ im: CIImage, _ a: Double) -> CIImage {
        a >= 0.999 ? im : im.applyingFilter("CIColorMatrix", parameters: ["inputAVector": CIVector(x: 0, y: 0, z: 0, w: CGFloat(max(0, a)))])
    }

    /// Прозрачность картинки умножается на серую маску
    static func masked(_ im: CIImage, _ mask: CIImage) -> CIImage {
        im.applyingFilter("CIBlendWithMask", parameters: [kCIInputBackgroundImageKey: CIImage.empty(), kCIInputMaskImageKey: mask])
    }

    /// Маска clip((pe·(1+soft) − D)/soft, 0, 1) из серого поля D
    static func fieldMask(_ D: CIImage, pe: Double, soft: Double) -> CIImage {
        let k = CGFloat(-1 / soft), b = CGFloat(pe * (1 + soft) / soft)
        return D.applyingFilter("CIColorMatrix", parameters: [
            "inputRVector": CIVector(x: k, y: 0, z: 0, w: 0), "inputGVector": CIVector(x: 0, y: k, z: 0, w: 0),
            "inputBVector": CIVector(x: 0, y: 0, z: k, w: 0), "inputAVector": CIVector(x: 0, y: 0, z: 0, w: 0),
            "inputBiasVector": CIVector(x: b, y: b, z: b, w: 1)])
            .applyingFilter("CIColorClamp", parameters: ["inputMinComponents": CIVector(x: 0, y: 0, z: 0, w: 0), "inputMaxComponents": CIVector(x: 1, y: 1, z: 1, w: 1)])
    }

    /// Яркость картинки серым (0…1)
    static func luma(_ im: CIImage) -> CIImage {
        let v = CIVector(x: 0.299, y: 0.587, z: 0.114, w: 0)
        return im.applyingFilter("CIColorMatrix", parameters: ["inputRVector": v, "inputGVector": v, "inputBVector": v,
                                                               "inputAVector": CIVector(x: 0, y: 0, z: 0, w: 0), "inputBiasVector": CIVector(x: 0, y: 0, z: 0, w: 1)])
    }

    static func softFor(_ t: MTransition) -> Double {
        switch t {
        case .radial: return 0.04
        case .mosaic, .glitch, .shatter, .pageTurn: return 0.02
        case .spiral: return 0.06
        case .lumaDark, .lumaLight: return 0.1
        default: return 0.08
        }
    }

    // MARK: поля масок (как выражения geq у ffmpeg: X, Y от левого верхнего угла холста клипа, W, H — его размер)

    private static var fields: [String: CIImage] = [:]
    private static let lock = NSLock()

    static func field(_ t: MTransition, w: Int, h: Int) -> CIImage? {
        let key = "\(t.rawValue)|\(w)|\(h)"
        lock.lock(); defer { lock.unlock() }
        if let f = fields[key] { return f }
        guard w > 1, h > 1 else { return nil }
        let W = Double(w), H = Double(h)
        func fract(_ v: Double) -> Double { abs(v.truncatingRemainder(dividingBy: 1)) }
        func hyp(_ a: Double, _ b: Double) -> Double { (a * a + b * b).squareRoot() }
        func ang(_ X: Double, _ Y: Double) -> Double { (atan2(X - W / 2, H / 2 - Y) + Double.pi) / (2 * Double.pi) }
        let f: (Double, Double) -> Double
        switch t {
        case .wipeRight: f = { X, _ in X / W }
        case .wipeLeft: f = { X, _ in 1 - X / W }
        case .wipeDown: f = { _, Y in Y / H }
        case .wipeUp: f = { _, Y in 1 - Y / H }
        case .diagonal: f = { X, Y in (X / W + Y / H) / 2 }
        case .iris: f = { X, Y in hyp(X - W / 2, Y - H / 2) / hyp(W / 2, H / 2) }
        case .barnH: f = { X, _ in abs(X - W / 2) / (W / 2) }
        case .barnV: f = { _, Y in abs(Y - H / 2) / (H / 2) }
        case .blinds: f = { X, _ in X.truncatingRemainder(dividingBy: W / 8) / (W / 8) }
        case .radial: f = { X, Y in ang(X, Y) }
        case .mosaic: f = { X, Y in fract(sin(floor(X / (W / 16)) * 12.9898 + floor(Y / (H / 9)) * 78.233) * 43758.5453) }
        case .spiral: f = { X, Y in (ang(X, Y) + hyp(X - W / 2, Y - H / 2) / hyp(W / 2, H / 2)) / 2 }
        case .glitch: f = { _, Y in fract(sin(floor(Y / (H / 36)) * 12.9898) * 43758.5453) }
        case .shatter: f = { X, Y in
            let cx = X / (W / 10), cy = Y / (H / 6)
            let tri: Double = (cx - floor(cx)) > (cy - floor(cy)) ? 1 : 0
            return 0.65 * fract(sin((floor(cx) * 7 + floor(cy) * 13 + tri * 5) * 12.9898) * 43758.5453) + 0.35 * hyp(X - W / 2, Y - H / 2) / hyp(W / 2, H / 2)
        }
        case .pageTurn: f = { X, Y in ((W - X) / W + (H - Y) / H) / 2 }
        default: return nil
        }
        var px = [UInt16](repeating: 0, count: w * h)
        for y in 0..<h {
            for x in 0..<w {
                px[y * w + x] = UInt16(min(1, max(0, f(Double(x), Double(y)))) * 65535)
            }
        }
        let data = px.withUnsafeBufferPointer { Data(buffer: $0) }
        guard let prov = CGDataProvider(data: data as CFData), let cs = CGColorSpace(name: CGColorSpace.linearGray),
              let cg = CGImage(width: w, height: h, bitsPerComponent: 16, bitsPerPixel: 16, bytesPerRow: w * 2, space: cs,
                               bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.none.rawValue | CGBitmapInfo.byteOrder16Little.rawValue),
                               provider: prov, decode: nil, shouldInterpolate: false, intent: .defaultIntent) else { return nil }
        if fields.count > 24 { fields.removeAll() }
        let im = CIImage(cgImage: cg)
        fields[key] = im
        return im
    }

    /// Картинка-маска перехода «По маске»
    private static var maskImages: [String: CIImage] = [:]
    static func maskImage(_ path: String) -> CIImage? {
        lock.lock(); defer { lock.unlock() }
        if let m = maskImages[path] { return m }
        guard let src = CGImageSourceCreateWithURL(URL(fileURLWithPath: path) as CFURL, nil),
              let cg = CGImageSourceCreateThumbnailAtIndex(src, 0, [kCGImageSourceCreateThumbnailFromImageAlways: true,
                                                                    kCGImageSourceThumbnailMaxPixelSize: 1920] as CFDictionary) else { return nil }
        let im = CIImage(cgImage: cg)
        if maskImages.count > 16 { maskImages.removeAll() }
        maskImages[path] = im
        return im
    }

    // MARK: входящий клип

    /// Эффект перехода у входящего клипа. canvas — холст клипа (кадр или рамка «картинки в картинке»), в точках кадра просмотра (снизу вверх)
    static func incoming(_ im0: CIImage, _ c: MClip, type: MTransition, d: Double, local: Double, canvas: CGRect, sc: MEngineScene) -> CIImage {
        var im = im0
        let p = min(1, max(0, local / d)), pe = smooth(p)
        let RW = sc.RW, RH = sc.RH
        switch type {
        case .dissolve, .filmDissolve, .lightLeak, .liquid:      // «Жидкий» убран: в старых проектах — растворение
            im = alpha(im, p)
        case .rgbSplit:
            im = alpha(im, p)
            if local < d * 0.6 {
                let sx = max(2, RW / 90), sy = max(1, RH / 180)
                func ch(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat) -> CIImage {
                    im.applyingFilter("CIColorMatrix", parameters: ["inputRVector": CIVector(x: r, y: 0, z: 0, w: 0), "inputGVector": CIVector(x: 0, y: g, z: 0, w: 0),
                                                                     "inputBVector": CIVector(x: 0, y: 0, z: b, w: 0), "inputAVector": CIVector(x: 0, y: 0, z: 0, w: 1.0 / 3)])
                }
                let r = ch(3, 0, 0).transformed(by: CGAffineTransform(translationX: -sx, y: 0))
                let g = ch(0, 3, 0).transformed(by: CGAffineTransform(translationX: 0, y: -sy))
                let b = ch(0, 0, 3).transformed(by: CGAffineTransform(translationX: sx, y: 0))
                im = r.applyingFilter("CIAdditionCompositing", parameters: [kCIInputBackgroundImageKey: g])
                    .applyingFilter("CIAdditionCompositing", parameters: [kCIInputBackgroundImageKey: b])
            }
        case .blur:
            im = alpha(im, p)
            if local < d / 3 { im = blur(im, max(8 * sc.k * 1.5, RW / 100)) }
            else if local < d * 2 / 3 { im = blur(im, max(3 * sc.k * 1.5, RW / 250)) }
        case .zoom:
            im = alpha(im, p)
            let z = 1 + 0.6 * (1 - p)
            let cx = canvas.midX, cy = canvas.midY
            im = im.transformed(by: CGAffineTransform(translationX: cx, y: cy).scaledBy(x: CGFloat(z), y: CGFloat(z)).translatedBy(x: -cx, y: -cy)).cropped(to: canvas)
        case .mask:
            im = alpha(im, min(1, local / max(0.001, min(d, 0.3))))
            if let mp = c.transitionMask, let mi = maskImage(mp) {
                let s = mi.transformed(by: CGAffineTransform(scaleX: canvas.width / max(1, mi.extent.width), y: canvas.height / max(1, mi.extent.height)))
                    .transformed(by: CGAffineTransform(translationX: canvas.minX, y: canvas.minY))
                var D = luma(s)
                if c.transitionMaskLight == true {
                    D = D.applyingFilter("CIColorInvert")
                }
                // у ffmpeg: clip((pe·1.1 − lum)/0.1) — то же поле с мягкостью 0,1
                im = masked(im, fieldMask(D.cropped(to: canvas), pe: pe, soft: 0.1).cropped(to: canvas))
            }
        case .lumaDark, .lumaLight:
            var D = luma(im)
            if type == .lumaLight { D = D.applyingFilter("CIColorInvert") }
            im = masked(im, fieldMask(D, pe: pe, soft: 0.1))
        case .wipeRight, .wipeLeft, .wipeDown, .wipeUp, .diagonal, .iris, .barnH, .barnV, .blinds, .radial, .mosaic, .spiral, .glitch, .shatter, .pageTurn:
            if let f = field(type, w: max(2, Int(canvas.width.rounded())), h: max(2, Int(canvas.height.rounded()))) {
                let D = f.transformed(by: CGAffineTransform(translationX: canvas.minX, y: canvas.minY))
                im = masked(im, fieldMask(D, pe: pe, soft: softFor(type)))
            }
        default:
            if let sd = type.side {
                // выезд: от края кадра на своё место (у резкой панорамы — с двойным сглаживанием и размытием по ходу)
                let whip = type == .whipPan
                let prog = whip ? smooth(smooth(p)) : p
                let ext = im.extent
                let curX = ext.minX, curTop = RH - ext.maxY
                var dx: CGFloat = 0, dTop: CGFloat = 0
                if sd.dx != 0 { dx = ((sd.dx > 0 ? RW : -RW) - curX) * CGFloat(1 - prog) }
                if sd.dy != 0 { dTop = ((sd.dy > 0 ? RH : -RH) - curTop) * CGFloat(1 - prog) }
                im = im.transformed(by: CGAffineTransform(translationX: dx, y: -dTop))
                if whip, local < d { im = im.applyingFilter("CIMotionBlur", parameters: [kCIInputRadiusKey: max(10 * sc.k, RW / 60) * 2, kCIInputAngleKey: 0]) }
            }
        }
        return im
    }

    /// «Сдвиг»: всё, что нарисовано под входящим клипом, уезжает в противоположную сторону (по чёрному)
    static func pushUnder(_ under: CIImage, type: MTransition, d: Double, local: Double, sc: MEngineScene) -> CIImage {
        guard let sd = type.side, type.pushes, local >= 0, local < d else { return under }
        let p = min(1, max(0, local / d))
        let prog = type == .whipPan ? smooth(smooth(p)) : p
        let full = CGRect(x: 0, y: 0, width: sc.RW, height: sc.RH)
        var moved = under.transformed(by: CGAffineTransform(translationX: -CGFloat(sd.dx) * sc.RW * CGFloat(prog), y: CGFloat(sd.dy) * sc.RH * CGFloat(prog)))
        if type == .whipPan { moved = moved.applyingFilter("CIMotionBlur", parameters: [kCIInputRadiusKey: max(10 * sc.k, sc.RW / 60) * 2, kCIInputAngleKey: 0]) }
        return moved.cropped(to: full).composited(over: CIImage(color: .black).cropped(to: full))
    }

    // MARK: уходящий клип

    static func outgoing(_ im0: CIImage, type: MTransition, nextStart: Double, d: Double, t: Double, sc: MEngineScene) -> CIImage {
        var im = im0
        switch type {
        case .dip:
            if t >= nextStart { im = alpha(im, 1 - min(1, (t - nextStart) / max(0.001, d / 2))) }
        case .blur:
            if t >= nextStart + d * 2 / 3 { im = blur(im, max(8 * sc.k * 1.5, sc.RW / 100)) }
            else if t >= nextStart + d / 3 { im = blur(im, max(3 * sc.k * 1.5, sc.RW / 250)) }
        default: break
        }
        return im
    }

    static func blur(_ im: CIImage, _ r: CGFloat) -> CIImage {
        let e = im.extent
        return im.clampedToExtent().applyingFilter("CIGaussianBlur", parameters: [kCIInputRadiusKey: r]).cropped(to: e)
    }

    // MARK: слои поверх всего

    static func drawExtra(_ x: MEngineExtra, over img: CIImage, t: Double, sc: MEngineScene) -> CIImage {
        let full = CGRect(x: 0, y: 0, width: sc.RW, height: sc.RH)
        func color(_ c: CIColor, _ a: Double) -> CIImage {
            guard a > 0.001 else { return img }
            return CIImage(color: CIColor(red: c.red, green: c.green, blue: c.blue, alpha: CGFloat(min(1, a)))).cropped(to: full).composited(over: img)
        }
        switch x.kind {
        case .dip:
            // чёрный нарастает до начала клипа (за половину перехода) и сходит за вторую половину
            let bs = max(0, x.s - x.d / 2), up = x.s - bs
            var a = 1.0
            if t < x.s { a = up > 0.02 ? (t - bs) / up : 1 } else { a = 1 - (t - x.s) / max(0.001, x.d / 2) }
            return color(CIColor(red: 0, green: 0, blue: 0), max(0, min(1, a)))
        case .flash:
            let u = t - x.s
            let a = u < x.d / 2 ? u / max(0.001, x.d / 2) : 1 - (u - x.d / 2) / max(0.001, x.d / 2)
            return color(CIColor(red: 1, green: 1, blue: 1), max(0, min(1, a)))
        case .tint(let c, let inFrac, let outFrac, let mul):
            let u = t - x.s, di = x.d * inFrac, dout = x.d * outFrac
            let a = u < di ? u / max(0.001, di) : 1 - (u - di) / max(0.001, dout)
            return color(c, max(0, min(1, a)) * mul)
        case .pageShadow:
            guard let f = field(.pageTurn, w: Int(sc.RW), h: Int(sc.RH)) else { return img }
            let fold = smooth((t - x.s) / max(0.001, x.d)) * 1.02
            // тень перед линией сгиба: 0,5 · [D > fold] · clip(1 − (D − fold)/0.12)
            let step = f.applyingFilter("CIColorMatrix", parameters: [
                "inputRVector": CIVector(x: 1000, y: 0, z: 0, w: 0), "inputGVector": CIVector(x: 0, y: 1000, z: 0, w: 0),
                "inputBVector": CIVector(x: 0, y: 0, z: 1000, w: 0), "inputAVector": CIVector(x: 0, y: 0, z: 0, w: 0),
                "inputBiasVector": CIVector(x: -1000 * fold, y: -1000 * fold, z: -1000 * fold, w: 1)])
                .applyingFilter("CIColorClamp", parameters: ["inputMinComponents": CIVector(x: 0, y: 0, z: 0, w: 0), "inputMaxComponents": CIVector(x: 1, y: 1, z: 1, w: 1)])
            let fall = fieldMask(f, pe: (fold + 0.12) / 1.12, soft: 0.12)          // clip((fold + 0.12 − D)/0.12)
            let m = step.applyingFilter("CIMultiplyCompositing", parameters: [kCIInputBackgroundImageKey: fall])
                .applyingFilter("CIColorMatrix", parameters: ["inputRVector": CIVector(x: 0.5, y: 0, z: 0, w: 0), "inputGVector": CIVector(x: 0, y: 0.5, z: 0, w: 0),
                                                              "inputBVector": CIVector(x: 0, y: 0, z: 0.5, w: 0)])
            let black = CIImage(color: .black).cropped(to: full)
            return black.applyingFilter("CIBlendWithMask", parameters: [kCIInputBackgroundImageKey: img, kCIInputMaskImageKey: m.cropped(to: full)])
        }
    }
}
