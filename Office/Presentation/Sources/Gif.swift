// Анимированные GIF: в показе и в экспортируемом видео двигаются, на рабочем поле стоят на первом кадре
import AppKit
import ImageIO

final class Gif {
    let frames: [CGImage], ends: [Double], loops: Int        // ends — когда кадр заканчивается; loops 0 — без конца
    var length: Double { ends.last ?? 0 }
    private static let done: NSCache<NSString, Gif> = { let c = NSCache<NSString, Gif>(); c.countLimit = 12; return c }()

    private init?(_ d: Data) {
        guard let s = CGImageSourceCreateWithData(d as CFData, nil) else { return nil }
        let n = CGImageSourceGetCount(s)
        guard n > 1, n <= 900 else { return nil }
        // Большие ролики уменьшаются: кадры лежат в памяти целиком
        let first = CGImageSourceCreateImageAtIndex(s, 0, nil), px = Double((first?.width ?? 0) * (first?.height ?? 0)), room = 220_000_000.0 / Double(n) / 4
        let side = px > room ? Int(Double(max(first?.width ?? 1, first?.height ?? 1)) * (room / px).squareRoot()) : nil
        var f: [CGImage] = [], e: [Double] = [], t = 0.0
        for i in 0..<n {
            let img = side.map { CGImageSourceCreateThumbnailAtIndex(s, i, [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceThumbnailMaxPixelSize: $0] as CFDictionary) } ?? CGImageSourceCreateImageAtIndex(s, i, nil)
            guard let c = img else { continue }
            let p = (CGImageSourceCopyPropertiesAtIndex(s, i, nil) as? [CFString: Any])?[kCGImagePropertyGIFDictionary] as? [CFString: Any]
            let raw = (p?[kCGImagePropertyGIFUnclampedDelayTime] as? NSNumber)?.doubleValue ?? 0, w = raw > 0 ? raw : (p?[kCGImagePropertyGIFDelayTime] as? NSNumber)?.doubleValue ?? 0.1
            t += w < 0.015 ? 0.1 : w
            f.append(c); e.append(t)
        }
        guard f.count > 1 else { return nil }
        frames = f; ends = e
        let all = (CGImageSourceCopyProperties(s, nil) as? [CFString: Any])?[kCGImagePropertyGIFDictionary] as? [CFString: Any]
        loops = (all?[kCGImagePropertyGIFLoopCount] as? NSNumber)?.intValue ?? 1
    }
    static func of(_ b: Blob) -> Gif? {
        let k = "\(b.crc) \(b.size)" as NSString
        if let g = done.object(forKey: k) { return g }
        guard let d = try? b.bytes(), let g = Gif(d) else { return nil }
        done.setObject(g, forKey: k)
        return g
    }
    func frame(_ t: Double) -> CGImage {
        let turn = Int(t / max(0.01, length))
        if loops > 0, turn >= loops { return frames[frames.count - 1] }
        let q = t.truncatingRemainder(dividingBy: max(0.01, length))
        return frames[ends.firstIndex { q < $0 } ?? 0]
    }

    struct Spot { let id: String, gif: Gif, item: Item }
    /// Живые картинки слайда. Те, у кого есть своя анимация, показывает она
    static func on(_ r: Renderer) -> [Spot] {
        let busy = Set(Anims.list(r.ctx.slide).map { $0.spid })
        return r.items().compactMap { it in
            guard it.node.local == "pic", it.node.at("nvPicPr/nvPr/videoFile") == nil, let id = it.node.at("nvPicPr/cNvPr")?["id"], !busy.contains(id),
                  let rel = r.ctx.deck.rel(it.part, id: it.node.at("blipFill/blip")?.rAttr("embed")), rel.target.lowercased().hasSuffix(".gif"),
                  let b = r.ctx.deck.blob(rel.target), let g = Gif.of(b) else { return nil }
            return Spot(id: id, gif: g, item: it)
        }
    }
    /// Кадры, уже вписанные в форму, обрезку и поворот рисунка, и место на слайде
    static func layer(_ s: Spot, _ r: Renderer, scale: Double) -> (frames: [CGImage], area: CGRect)? {
        let f = s.item.frame, pad = CGFloat(max(12, 0.06 * max(f.w, f.h)))
        let area = f.rect.applying(f.transform(flip: false)).applying(s.item.outer).insetBy(dx: -pad, dy: -pad)
        // Память на все кадры ограничена
        let px = Double(area.width * area.height) * scale * scale * 4 * Double(s.gif.frames.count), k = min(scale, scale * (400_000_000 / max(1, px)).squareRoot())
        var out: [CGImage] = []
        for i in s.gif.frames {
            r.replacement = i
            if let c = Renderer.bitmap(area, k, { cg in r.draw(cg, s.item) }) { out.append(c) }
        }
        r.replacement = nil
        return out.count == s.gif.frames.count ? (out, area) : nil
    }
    func motion() -> CAKeyframeAnimation {
        let a = CAKeyframeAnimation(keyPath: "contents")
        a.calculationMode = .discrete
        a.keyTimes = [0] + ends.map { NSNumber(value: $0 / length) }
        a.duration = length
        a.repeatCount = loops > 0 ? Float(loops) : .infinity
        a.isRemovedOnCompletion = false
        a.fillMode = .forwards
        return a
    }
}
