// MontageEngineTitles.swift — новый движок просмотра: титры, которые не рисует простой слой поверх кадра.
// Текст с плашкой, контуром и тенью, появление и уход (заезд, масштаб), движение и размер по ключам, поворот,
// титры-подложки (готовая картинка), бегущая строка в перспективе. Рисуются в общем порядке слоёв, поэтому могут лежать
// под другими клипами и иметь переходы. Места и размеры — по тем же формулам, что у drawtext в сборке ffmpeg.
import Foundation
import CoreImage
import CoreText
import ImageIO
import AppKit

enum MEngineTitles {
    // MARK: цвет ffmpeg: имя или 0xRRGGBB, можно с прозрачностью «@0.9»

    static func color(_ s: String) -> CGColor {
        let parts = s.split(separator: "@", maxSplits: 1).map(String.init)
        let base = MTitleLayerColor.parse(parts.first ?? "white") ?? .white
        let a = parts.count > 1 ? (Double(parts[1]) ?? 1) : 1
        return base.withAlphaComponent(CGFloat(min(1, max(0, a)))).cgColor
    }

    // MARK: картинка текста

    struct TextImage {
        let image: CIImage
        let box: CGSize          // рамка текста, как text_w × text_h у ffmpeg
        let pad: CGFloat         // поле вокруг рамки (контур, тень, плашка)
    }

    private static var cache: [String: TextImage] = [:]
    private static var order: [String] = []
    private static let lock = NSLock()

    /// Текст титра размером px (точки кадра просмотра); k — масштаб кадра просмотра к кадру проекта; extraLine — добавка к шагу строк
    static func text(_ c: MClip, fontPath: String, px: CGFloat, k: CGFloat, extraLine: CGFloat = 0, center: Bool = false) -> TextImage? {
        let key = "\(c.text)|\(fontPath)|\(Int(px * 4))|\(c.textColor)|\(c.outline ?? 0)|\(c.outlineColor ?? "")|\(c.boxColor ?? "")|\(c.shadow != false)|\(c.textAlign ?? 0)|\(extraLine)|\(center)|\(k)"
        lock.lock()
        if let t = cache[key] { lock.unlock(); return t }
        lock.unlock()
        guard let ds = CTFontManagerCreateFontDescriptorsFromURL(URL(fileURLWithPath: fontPath) as CFURL) as? [CTFontDescriptor], let d = ds.first else { return nil }
        let font = CTFontCreateWithFontDescriptor(d, px, nil)
        let lines = (c.text.isEmpty ? " " : c.text).components(separatedBy: "\n").map { $0.isEmpty ? " " : $0 }
        let fk = NSAttributedString.Key(kCTFontAttributeName as String)
        let cts = lines.map { CTLineCreateWithAttributedString(NSAttributedString(string: $0, attributes: [fk: font])) }
        var widths: [CGFloat] = []
        var top: CGFloat = 0, bottom: CGFloat = 0
        for l in cts {
            widths.append(CGFloat(CTLineGetTypographicBounds(l, nil, nil, nil)))
            let r = CTLineGetBoundsWithOptions(l, .useGlyphPathBounds)
            top = max(top, r.maxY); bottom = max(bottom, -r.minY)
        }
        let asc = CTFontGetAscent(font), desc = CTFontGetDescent(font), lead = CTFontGetLeading(font)
        if top < 1 { top = asc * 0.7 }
        let lh = asc + desc + lead + extraLine
        let bw = max(widths.max() ?? px, px * 0.5)
        let bh = top + lh * CGFloat(lines.count - 1) + bottom
        let ow = (c.outline ?? 0) > 0 ? max(1, px * CGFloat(c.outline ?? 0)) : 0
        let boxB = c.boxColor != nil ? max(1, px * 0.25) : 0
        let sh: CGFloat = c.shadow == false ? 0 : 2 * k
        let pad = ceil(max(ow, boxB) + sh + 2)
        let W = Int(ceil(bw + 2 * pad)), H = Int(ceil(bh + 2 * pad))
        guard W > 0, H > 0, W < 16000, H < 16000,
              let ctx = CGContext(data: nil, width: W, height: H, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        let align = center ? 1 : (c.textAlign ?? 0)
        func xOf(_ i: Int) -> CGFloat { pad + (align == 1 ? (bw - widths[i]) / 2 : (align == 2 ? bw - widths[i] : 0)) }
        func baseline(_ i: Int) -> CGFloat { CGFloat(H) - pad - top - lh * CGFloat(i) }
        if let bc = c.boxColor {
            ctx.setFillColor(color(bc))
            ctx.fill(CGRect(x: pad - boxB, y: pad - boxB, width: bw + 2 * boxB, height: bh + 2 * boxB))
        }
        func draw(_ col: CGColor, dx: CGFloat, dy: CGFloat, stroke: CGFloat) {
            for (i, s) in lines.enumerated() {
                var at: [NSAttributedString.Key: Any] = [fk: font, NSAttributedString.Key(kCTForegroundColorAttributeName as String): col]
                if stroke > 0 {
                    at[NSAttributedString.Key(kCTStrokeWidthAttributeName as String)] = stroke / px * 100
                    at[NSAttributedString.Key(kCTStrokeColorAttributeName as String)] = col
                }
                let l = CTLineCreateWithAttributedString(NSAttributedString(string: s, attributes: at))
                ctx.textPosition = CGPoint(x: xOf(i) + dx, y: baseline(i) + dy)
                CTLineDraw(l, ctx)
            }
        }
        if sh > 0 { draw(CGColor(gray: 0, alpha: 0.7), dx: sh, dy: -sh, stroke: ow > 0 ? 2 * ow : 0) }
        if ow > 0 {
            ctx.setLineJoin(.round)
            draw(color(c.outlineColor ?? "black"), dx: 0, dy: 0, stroke: 2 * ow)     // контур — снаружи букв, как borderw у ffmpeg
        }
        draw(color(c.textColor), dx: 0, dy: 0, stroke: 0)
        guard let cg = ctx.makeImage() else { return nil }
        let t = TextImage(image: CIImage(cgImage: cg), box: CGSize(width: bw, height: bh), pad: pad)
        lock.lock()
        cache[key] = t; order.append(key)
        while order.count > 48 { cache.removeValue(forKey: order.removeFirst()) }
        lock.unlock()
        return t
    }

    // MARK: появление и уход (как animTerms у ffmpeg)

    static func anim(_ c: MClip, t: Double, RW: CGFloat, RH: CGFloat) -> (dx: CGFloat, dy: CGFloat, sc: Double?, wipe: Double?)? {
        guard c.animIn != nil || c.animOut != nil else { return nil }
        let d = max(0.1, min(c.animDur ?? 0.6, c.duration / 2))
        let ein = MEngineTrans.smooth((t - c.start) / d), eout = MEngineTrans.smooth((c.end - t) / d)
        func dir(_ k: String?) -> (Int, Int) {
            switch k { case "left": return (-1, 0); case "right": return (1, 0); case "top": return (0, -1); case "bottom": return (0, 1); default: return (0, 0) }
        }
        let di = dir(c.animIn), dout = dir(c.animOut)
        let dx = CGFloat(di.0) * RW * CGFloat(1 - ein) + CGFloat(dout.0) * RW * CGFloat(1 - eout)
        let dy = CGFloat(di.1) * RH * CGFloat(1 - ein) + CGFloat(dout.1) * RH * CGFloat(1 - eout)
        func both(_ key: String) -> Double? {
            let p = [c.animIn == key ? ein : nil, c.animOut == key ? eout : nil].compactMap { $0 }
            return p.isEmpty ? nil : p.reduce(1, *)
        }
        return (dx, dy, both("zoom").map { max(0.02, $0) }, both("wipe"))
    }

    static func fade(_ c: MClip, t: Double) -> Double {
        let fi = min(c.fadeIn, c.duration / 2), fo = min(c.fadeOut, c.duration / 2)
        var a = 1.0
        if fo > 0.01, t > c.end - fo { a = max(0, (c.end - t) / fo) }
        if fi > 0.01, t - c.start < fi { a = max(0, (t - c.start) / fi) }
        // непрозрачность титра: по ключам или постоянная
        if c.animOpa, let ks = c.keys {
            a *= max(0, min(1, mkInterp(ks.sorted { $0.t < $1.t }, t - c.start, ease: true) { $0.opa ?? (c.opacity ?? 1) }))
        } else { a *= max(0, min(1, c.opacity ?? 1)) }
        return a
    }

    // MARK: титр-текст

    static func image(_ c: MClip, fontPath: String, t: Double, sc: MEngineScene, projH: CGFloat) -> CIImage? {
        let RW = sc.RW, RH = sc.RH, k = sc.k
        let local = t - c.start
        let ks = (c.keys ?? []).sorted { $0.t < $1.t }
        let ease = c.linearKeys != true
        if c.crawl == true { return crawl(c, fontPath: fontPath, t: t, sc: sc, projH: projH) }
        let rotated = c.animAng || abs(c.angle ?? 0) > 0.05
        var size = c.textSize
        if c.animSize, !ks.isEmpty { size = mkInterp(ks, local, ease: ease) { $0.tsize ?? c.textSize } }
        var px = max(8, projH * CGFloat(size)) * k
        let an = (ks.isEmpty && !rotated) ? anim(c, t: t, RW: RW, RH: RH) : nil
        if let s = an?.sc { px = max(8 * k, px * CGFloat(s)) }
        guard let ti = text(c, fontPath: fontPath, px: px, k: k) else { return nil }
        let fx: CGFloat, fy: CGFloat
        if !ks.isEmpty {
            fx = CGFloat(mkInterp(ks, local, ease: ease, spline: c.pathSpline == true) { $0.x })
            fy = CGFloat(mkInterp(ks, local, ease: ease, spline: c.pathSpline == true) { $0.y })
        } else {
            fx = CGFloat(c.tx ?? Double(c.textPos % 3) / 2); fy = CGFloat(c.ty ?? Double(c.textPos / 3) / 2)
        }
        let m = 24 * k
        var x = m + (RW - ti.box.width - 2 * m) * fx
        var yTop = m + (RH - ti.box.height - 2 * m) * fy
        if let a = an { x += a.dx; yTop += a.dy }
        var im = ti.image.transformed(by: CGAffineTransform(translationX: x - ti.pad, y: RH - yTop - ti.box.height - ti.pad))
        if rotated {
            let ang = c.animAng && !ks.isEmpty ? mkInterp(ks, local, ease: ease) { $0.ang ?? 0 } : (c.angle ?? 0)
            let cx = x + ti.box.width / 2, cy = RH - yTop - ti.box.height / 2
            im = im.transformed(by: CGAffineTransform(translationX: cx, y: cy).rotated(by: CGFloat(-ang * Double.pi / 180)).translatedBy(x: -cx, y: -cy))
        }
        return MEngineTrans.alpha(im, fade(c, t: t))
    }

    // MARK: бегущая строка: текст ползёт снизу вверх по плоскому холсту, холст сужается кверху, вдали гаснет

    static func crawl(_ c: MClip, fontPath: String, t: Double, sc: MEngineScene, projH: CGFloat) -> CIImage? {
        let RW = sc.RW, RH = sc.RH
        let fs = max(8, projH * CGFloat(c.textSize)) * sc.k
        guard let ti = text(c, fontPath: fontPath, px: fs, k: sc.k, extraLine: fs / 3, center: true) else { return nil }
        let local = t - c.start
        let yTop = RH - (RH + ti.box.height) * CGFloat(local / max(0.1, c.duration))
        let x = (RW - ti.box.width) / 2
        let full = CGRect(x: 0, y: 0, width: RW, height: RH)
        let flat = ti.image.transformed(by: CGAffineTransform(translationX: x - ti.pad, y: RH - yTop - ti.box.height - ti.pad)).cropped(to: full)
            .composited(over: CIImage(color: .clear).cropped(to: full))
        var im = flat.applyingFilter("CIPerspectiveTransform", parameters: [
            "inputTopLeft": CIVector(x: RW * 0.38, y: RH * 0.88), "inputTopRight": CIVector(x: RW * 0.62, y: RH * 0.88),
            "inputBottomLeft": CIVector(x: 0, y: 0), "inputBottomRight": CIVector(x: RW, y: 0)]).cropped(to: full)
        let grad = CIFilter(name: "CILinearGradient", parameters: [
            "inputPoint0": CIVector(x: 0, y: RH * 0.88), "inputColor0": CIColor(red: 0, green: 0, blue: 0),
            "inputPoint1": CIVector(x: 0, y: RH * 0.45), "inputColor1": CIColor(red: 1, green: 1, blue: 1)])?.outputImage?.cropped(to: full)
        if let g = grad { im = MEngineTrans.masked(im, g) }
        return MEngineTrans.alpha(im, fade(c, t: t))
    }

    // MARK: титр-подложка: готовая картинка, центр (tx, ty), размер в долях кадра

    private static var plates: [String: CIImage] = [:]
    static func plate(_ c: MClip, path: String, t: Double, sc: MEngineScene) -> CIImage? {
        lock.lock()
        var pi = plates[path]
        lock.unlock()
        if pi == nil, let src = CGImageSourceCreateWithURL(URL(fileURLWithPath: path) as CFURL, nil), let cg = CGImageSourceCreateImageAtIndex(src, 0, nil) {
            pi = CIImage(cgImage: cg)
            lock.lock(); if plates.count > 24 { plates.removeAll() }; plates[path] = pi; lock.unlock()
        }
        guard var im = pi else { return nil }
        let RW = sc.RW, RH = sc.RH
        let pw = max(32 * sc.k, RW * CGFloat(c.plateW ?? 0.8)), ph = max(32 * sc.k, RH * CGFloat(c.plateH ?? 0.2))
        im = im.transformed(by: CGAffineTransform(scaleX: pw / max(1, im.extent.width), y: ph / max(1, im.extent.height)))
        var a = MEngineTrans.alpha(im, max(0, min(1, c.plateOpacity ?? 1)) * fade(c, t: t))
        var x = RW * CGFloat(c.tx ?? 0.5) - pw / 2, yTop = RH * CGFloat(c.ty ?? 0.5) - ph / 2
        if let an = anim(c, t: t, RW: RW, RH: RH) {
            if let w = an.wipe { a = a.cropped(to: CGRect(x: 0, y: 0, width: pw * CGFloat(w), height: ph)) }
            x += an.dx; yTop += an.dy
        }
        return a.transformed(by: CGAffineTransform(translationX: x, y: RH - yTop - ph))
    }
}
