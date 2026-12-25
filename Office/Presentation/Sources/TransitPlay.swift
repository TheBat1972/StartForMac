// Проигрывание перехода: на экранах показа, на рабочем поле и в образцах на ленте.
import AppKit
import Metal
import IOSurface

final class TransitGPU {
    static private(set) var problem: String?
    static let shared: TransitGPU? = TransitGPU()

    let device: MTLDevice
    private let queue: MTLCommandQueue, pipe: MTLRenderPipelineState

    private init?() {
        guard let d = MTLCreateSystemDefaultDevice(), let q = d.makeCommandQueue() else { TransitGPU.problem = "Metal"; return nil }
        do {
            let lib = try d.makeLibrary(source: TransitShader.source, options: nil)
            let p = MTLRenderPipelineDescriptor()
            p.vertexFunction = lib.makeFunction(name: "transit_v")
            p.fragmentFunction = lib.makeFunction(name: "transit_f")
            p.colorAttachments[0].pixelFormat = .bgra8Unorm
            pipe = try d.makeRenderPipelineState(descriptor: p)
        } catch {
            TransitGPU.problem = error.localizedDescription
            NSLog("Transitions: %@", "\(error)")
            return nil
        }
        device = d; queue = q
    }

    /// Слайд для видеокарты. Крупнее 2880 точек в движении не нужно, а работа и память растут вчетверо
    func texture(_ i: CGImage) -> MTLTexture? {
        let k = min(1, 2880 / Double(max(i.width, i.height, 1))), w = max(1, Int((Double(i.width) * k).rounded())), h = max(1, Int((Double(i.height) * k).rounded())), row = w * 4
        guard let c = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: row, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        c.interpolationQuality = .high
        c.draw(i, in: CGRect(x: 0, y: 0, width: w, height: h))
        let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba8Unorm, width: w, height: h, mipmapped: max(w, h) > 1)
        d.usage = .shaderRead
        d.storageMode = device.hasUnifiedMemory ? .shared : .managed
        guard let p = c.data, let t = device.makeTexture(descriptor: d) else { return nil }
        t.replace(region: MTLRegionMake2D(0, 0, w, h), mipmapLevel: 0, withBytes: p, bytesPerRow: row)
        if t.mipmapLevelCount > 1, let cmd = queue.makeCommandBuffer(), let b = cmd.makeBlitCommandEncoder() {      // уменьшенные копии: дальние и мелкие куски не рябят
            b.generateMipmaps(for: t)
            b.endEncoding()
            cmd.commit()
        }
        return t
    }

    static func ease(_ t: Double) -> Double { t < 0.5 ? 4 * t * t * t : 1 - pow(-2 * t + 2, 3) / 2 }

    /// tex: прежний, новый, фон прежнего, фон нового
    private func encode(_ cmd: MTLCommandBuffer, _ out: MTLTexture, _ tex: [MTLTexture], _ k: TransitKind, _ o: TransitOpt, _ t: Double) {
        let p = MTLRenderPassDescriptor()
        p.colorAttachments[0].texture = out
        p.colorAttachments[0].loadAction = .dontCare
        p.colorAttachments[0].storeAction = .store
        guard tex.count == 4, let e = cmd.makeRenderCommandEncoder(descriptor: p) else { return }
        let w = Float(out.width), h = Float(out.height)
        var c: [Float] = [Float(t), Float(TransitGPU.ease(t)), Float(k.gpu), Float(o.x), Float(o.y), Float(o.o), w / h, w, h, k.live ? 1 : 0]
        e.setRenderPipelineState(pipe)
        e.setFragmentBytes(&c, length: c.count * MemoryLayout<Float>.stride, index: 0)
        for i in 0..<4 { e.setFragmentTexture(tex[i], index: i) }
        e.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        e.endEncoding()
    }

    /// Кадры для одного экрана: видеокарта рисует прямо в память, которую показывает слой, поэтому копировать ничего не нужно
    final class Screen {
        let layer = CALayer()
        fileprivate var frames: [(surface: IOSurface, texture: MTLTexture)] = [], next = 0
    }

    func screen(_ w: Int, _ h: Int) -> Screen? {
        let s = Screen()
        let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: w, height: h, mipmapped: false)
        d.usage = [.renderTarget, .shaderRead]
        d.storageMode = device.hasUnifiedMemory ? .shared : .managed
        // Три кадра по кругу: пока один на экране, рисуется другой
        for _ in 0..<3 {
            guard let m = IOSurface(properties: [.width: w, .height: h, .bytesPerElement: 4, .pixelFormat: 0x42475241 as UInt32]),
                  let t = device.makeTexture(descriptor: d, iosurface: unsafeBitCast(m, to: IOSurfaceRef.self), plane: 0) else { return nil }
            IOSurfaceSetValue(unsafeBitCast(m, to: IOSurfaceRef.self), "IOSurfaceColorSpace" as CFString, CGColorSpace.sRGB)
            s.frames.append((m, t))
        }
        return s
    }

    func draw(_ s: Screen, _ tex: [MTLTexture], _ k: TransitKind, _ o: TransitOpt, _ t: Double) {
        guard let cmd = queue.makeCommandBuffer() else { return }
        let f = s.frames[s.next]
        s.next = (s.next + 1) % s.frames.count
        encode(cmd, f.texture, tex, k, o, t)
        cmd.commit()
        cmd.waitUntilCompleted()
        CATransaction.begin(); CATransaction.setDisableActions(true)
        s.layer.contents = f.surface
        CATransaction.commit()
    }

    /// Один кадр картинкой: образцы на ленте
    func image(_ tex: [MTLTexture], _ k: TransitKind, _ o: TransitOpt, _ t: Double, _ w: Int, _ h: Int) -> CGImage? {
        let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: w, height: h, mipmapped: false)
        d.usage = [.renderTarget, .shaderRead]
        d.storageMode = device.hasUnifiedMemory ? .shared : .managed
        guard let out = device.makeTexture(descriptor: d), let cmd = queue.makeCommandBuffer() else { return nil }
        encode(cmd, out, tex, k, o, t)
        if d.storageMode == .managed, let b = cmd.makeBlitCommandEncoder() { b.synchronize(resource: out); b.endEncoding() }
        cmd.commit()
        cmd.waitUntilCompleted()
        var data = Data(count: w * h * 4)
        data.withUnsafeMutableBytes { p in if let a = p.baseAddress { out.getBytes(a, bytesPerRow: w * 4, from: MTLRegionMake2D(0, 0, w, h), mipmapLevel: 0) } }
        guard let p = CGDataProvider(data: data as CFData) else { return nil }
        let info = CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedFirst.rawValue).union(.byteOrder32Little)
        return CGImage(width: w, height: h, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: w * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: info, provider: p, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
    }
}

/// Один переход, сразу на нескольких экранах
final class TransitPlay {
    typealias Page = (part: String, number: Int)
    private let kind: TransitKind, opt: TransitOpt, dur: Double
    private var tex: [MTLTexture] = [], layers: [TransitGPU.Screen] = [], morph: Morph?, done: (() -> Void)?
    private var timer: Timer?, begin = 0.0

    /// a — прежний слайд (nil — чёрный экран), b — новый
    init?(_ t: Transit, _ deck: Deck, from: Page?, to: Page, a: CGImage?, b: CGImage, absent: Set<Int> = []) {
        var k = TransitKind.of(t.id) ?? TransitKind.of("fade")!, o = k.opt(t.opt)
        if k.gpu == -2, let r = TransitKind.all.filter({ $0.gpu >= 0 && !$0.live }).randomElement() { k = r; o = r.opts.randomElement() ?? r.opts[0] }
        if k.gpu == -1 {
            if let f = from, let m = Morph(deck, f, to, width: Double(b.width), absent) { morph = m } else { k = TransitKind.of("fade")!; o = k.opts[0] }
        }
        kind = k; opt = o; dur = max(0.05, t.dur)
        if morph != nil { return }
        guard let gpu = TransitGPU.shared else { return nil }
        guard let black = TransitPlay.blank(1), let clear = TransitPlay.blank(0) else { return nil }
        var pics: [CGImage] = [a ?? black, b, black, black]
        if k.live {
            func only(_ p: Page?, _ layer: Renderer.Layer, _ gone: Set<Int> = []) -> CGImage? {
                guard let p = p else { return layer == .back ? black : clear }
                return Renderer.image(deck, p.part, number: p.number, width: Double(b.width), scale: 1, layer: layer, absent: gone)?.cgImage(forProposedRect: nil, context: nil, hints: nil)
            }
            guard let ca = only(from, .front), let cb = only(to, .front, absent), let ga = only(from, .back), let gb = only(to, .back) else { return nil }
            pics = [ca, cb, ga, gb]
        }
        tex = pics.compactMap { gpu.texture($0) }
        guard tex.count == 4 else { NSLog("Transitions: no textures for %d x %d", b.width, b.height); return nil }
    }

    private static func blank(_ alpha: CGFloat) -> CGImage? {
        guard let c = CGContext(data: nil, width: 4, height: 4, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        c.setFillColor(red: 0, green: 0, blue: 0, alpha: alpha); c.fill(CGRect(x: 0, y: 0, width: 4, height: 4))
        return c.makeImage()
    }

    /// host — слой экрана, r — место слайда на нём, scale — точек экрана в единице слоя
    func add(_ host: CALayer, _ r: CGRect, _ scale: CGFloat, z: CGFloat) {
        guard r.width > 4, r.height > 4 else { return }
        if let m = morph { m.add(host, r, z: z); return }
        guard let gpu = TransitGPU.shared else { return }
        let k = min(1, 2880 / (r.width * scale))          // в движении большей чёткости не видно, а кадры идут ровно
        guard let s = gpu.screen(max(16, Int((r.width * scale * k).rounded())), max(16, Int((r.height * scale * k).rounded()))) else { return }
        CATransaction.begin(); CATransaction.setDisableActions(true)
        s.layer.frame = r
        s.layer.zPosition = z
        s.layer.contentsGravity = .resize
        s.layer.isOpaque = true
        host.addSublayer(s.layer)
        CATransaction.commit()
        layers.append(s)
        gpu.draw(s, tex, kind, opt, 0)
    }

    /// Один кадр перехода картинкой; t от 0 до 1
    func still(_ t: Double, _ w: Int, _ h: Int) -> CGImage? {
        if let m = morph { return m.still(t, w) }
        return TransitGPU.shared?.image(tex, kind, opt, t, w, h)
    }
    func start(_ f: @escaping () -> Void) {
        done = f
        morph?.run(dur)
        let t = Timer(timeInterval: 1.0 / Double(max(60, NSScreen.screens.map { $0.maximumFramesPerSecond }.max() ?? 60)), repeats: true) { [weak self] _ in self?.tick() }
        t.tolerance = 0
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }
    private func tick() {
        let now = CACurrentMediaTime()
        if begin == 0 { begin = now }                     // время идёт с первого кадра: подготовка его не съедает
        let t = min(1, (now - begin) / dur)
        if let gpu = TransitGPU.shared { for l in layers { gpu.draw(l, tex, kind, opt, t) } }
        guard t >= 1 else { return }
        let f = done
        stop()
        f?()
    }
    func stop() {
        timer?.invalidate(); timer = nil
        done = nil
        CATransaction.begin(); CATransaction.setDisableActions(true)
        layers.forEach { $0.layer.removeFromSuperlayer() }
        morph?.remove()
        CATransaction.commit()
        layers = []
    }
}

// MARK: - Трансформация

/// Одинаковые объекты двух слайдов плавно переезжают на новое место, остальное растворяется.
/// Пара находится по имени (с «!!» в начале — всегда, как в PowerPoint), по номеру объекта или по одинаковому содержимому
private final class Morph {
    private struct Shot { let image: CGImage, frame: Frame, pad: Double }
    private struct Piece { let a: Shot?, b: Shot?, same: Bool, z: Double }
    private struct Thing { let index: Int, node: XNode, id: String, name: String, kind: ObjectKind, look: String, text: String }
    private let size: CGSize, backA: CGImage, backB: CGImage
    private var pieces: [Piece] = []
    private var hosts: [(host: CALayer, moves: [(CALayer, [String: (Any, Any)], [NSNumber]?)])] = []

    init?(_ deck: Deck, _ from: TransitPlay.Page, _ to: TransitPlay.Page, width: Double, _ absent: Set<Int>) {
        size = deck.size
        func back(_ p: TransitPlay.Page) -> CGImage? { Renderer.image(deck, p.part, number: p.number, width: width, scale: 1, layer: .back)?.cgImage(forProposedRect: nil, context: nil, hints: nil) }
        guard let x = back(from), let y = back(to) else { return nil }
        backA = x; backB = y
        let k = width / Double(size.width)
        let ra = Renderer(Ctx(deck, from.part), number: from.number), rb = Renderer(Ctx(deck, to.part), number: to.number)
        let la = Morph.things(ra), lb = Morph.things(rb).filter { !absent.contains($0.index) }
        var pair: [Int: Int] = [:], taken = Set<Int>()         // номер в lb → номер в la
        func match(_ same: (Thing, Thing) -> Bool) {
            for j in lb.indices where pair[j] == nil { if let i = la.indices.first(where: { !taken.contains($0) && same(la[$0], lb[j]) }) { pair[j] = i; taken.insert(i) } }
        }
        match { $0.name.hasPrefix("!!") && $0.name == $1.name }
        match { $0.id == $1.id && $0.name == $1.name && $0.kind == $1.kind }
        match { $0.look == $1.look }
        match { $0.kind == $1.kind && !$0.text.isEmpty && $0.text == $1.text }
        for i in la.indices where !taken.contains(i) { pieces.append(Piece(a: Morph.shot(ra, la[i].index, k), b: nil, same: false, z: Double(i) - 0.5)) }
        for (j, t) in lb.enumerated() {
            guard let b = Morph.shot(rb, t.index, k) else { continue }
            let o = pair[j].map { la[$0] }, a = o.flatMap { Morph.shot(ra, $0.index, k) }
            // Растянутый текст переносится иначе, поэтому одной картинкой обходится только то, что не меняло размер, и рисунки
            let fit = a.map { abs($0.frame.w - b.frame.w) < 0.5 && abs($0.frame.h - b.frame.h) < 0.5 } ?? false
            pieces.append(Piece(a: a, b: b, same: o.map { $0.look == t.look && (fit || t.kind == .picture || t.kind == .ink) } ?? false, z: Double(j)))
        }
    }

    private static func things(_ r: Renderer) -> [Thing] {
        let shown = Set(r.items().map { $0.path[0] })
        return (r.ctx.slide.at("cSld/spTree")?.kids ?? []).enumerated().compactMap { i, n in
            guard shown.contains(i) else { return nil }
            let c = n.descend("cNvPr"), x = n.copy()
            // Внешность без места, номеров и имён
            x.walk { q in
                q.kids.removeAll { ["xfrm", "extLst"].contains($0.local) }
                if q.local == "cNvPr" { q.attrs = [] }
                for (j, a) in q.attrs.enumerated() where a.k.hasPrefix("r:") { q.attrs[j].v = r.ctx.deck.rel(r.ctx.part, id: a.v).map { $0.kind == "customXml" ? String(r.ctx.deck.blob($0.target)?.crc ?? 0) : $0.target } ?? "" }
            }
            var s = ""
            x.write(&s)
            return Thing(index: i, node: n, id: c?["id"] ?? "", name: c?["name"] ?? "", kind: ObjectKind.of(n), look: s, text: n.first("txBody")?.innerText ?? "")
        }
    }

    /// Объект отдельной картинкой и без поворота: поворачивать его будет сам переход
    private static func shot(_ r: Renderer, _ i: Int, _ k: Double) -> Shot? {
        guard var f = r.topFrame(i) else { return nil }
        let node = r.ctx.slide.at("cSld/spTree")?.kids[i], fixed = node.map { $0.local == "AlternateContent" && !Ink.isInk($0) } ?? true
        var flat = f
        flat.rot = 0
        if fixed { f.rot = 0 } else { r.overrides = [i: flat] }
        let list = r.items().filter { $0.path[0] == i }
        r.overrides = [:]
        let pad = max(36, 0.15 * max(f.w, f.h)), area = flat.rect.insetBy(dx: CGFloat(-pad), dy: CGFloat(-pad))
        let sharp = min(k, 3400 / Double(max(area.width, area.height)))
        guard let c = Renderer.bitmap(area, sharp, { cg in for it in list { r.draw(cg, it) } }) else { return nil }
        return Shot(image: c, frame: f, pad: pad)
    }

    func add(_ top: CALayer, _ r: CGRect, z: CGFloat) {
        let host = CALayer(), s = r.width / size.width, full = CGRect(origin: .zero, size: r.size)
        var moves: [(CALayer, [String: (Any, Any)], [NSNumber]?)] = []
        CATransaction.begin(); CATransaction.setDisableActions(true)
        host.frame = r; host.masksToBounds = true; host.zPosition = z; host.backgroundColor = NSColor.black.cgColor
        for (i, c) in [backA, backB].enumerated() {
            let l = CALayer()
            l.frame = full; l.contents = c; l.zPosition = -100 + CGFloat(i)
            host.addSublayer(l)
            if i == 1 { l.opacity = 0; moves.append((l, ["opacity": (0.0, 1.0)], nil)) }
        }
        func place(_ q: Shot, _ start: Frame, _ end: Frame, _ z: Double, _ fade: (Double, Double)?, _ times: [NSNumber]?) {
            let l = CALayer(), w = q.frame.w + 2 * q.pad, h = q.frame.h + 2 * q.pad
            l.bounds = CGRect(x: 0, y: 0, width: CGFloat(w) * s, height: CGFloat(h) * s)
            l.contents = q.image
            l.zPosition = CGFloat(z)
            func spot(_ f: Frame) -> NSPoint { NSPoint(x: f.center.x * s, y: (size.height - f.center.y) * s) }
            func shape(_ f: Frame, _ rot: Double) -> CATransform3D {
                let turn = CATransform3DMakeRotation(CGFloat(-rot * .pi / 180), 0, 0, 1)
                return CATransform3DScale(turn, CGFloat(max(f.w, 1) / max(q.frame.w, 1)), CGFloat(max(f.h, 1) / max(q.frame.h, 1)), 1)
            }
            var d = (end.rot - start.rot).truncatingRemainder(dividingBy: 360)      // поворот короткой дорогой
            if d > 180 { d -= 360 } else if d < -180 { d += 360 }
            l.position = spot(start); l.transform = shape(start, start.rot)
            var m: [String: (Any, Any)] = ["position": (NSValue(point: spot(start)), NSValue(point: spot(end))),
                                           "transform": (NSValue(caTransform3D: shape(start, start.rot)), NSValue(caTransform3D: shape(end, start.rot + d)))]
            if let f = fade { l.opacity = Float(f.0); m["opacity"] = (f.0, f.1) }
            host.addSublayer(l)
            moves.append((l, m, times))
        }
        for p in pieces {
            if let a = p.a, let b = p.b {
                if p.same { place(a.image.width > b.image.width ? a : b, a.frame, b.frame, p.z, nil, nil); continue }
                place(a, a.frame, b.frame, p.z, (1, 0), [0.45, 1])
                place(b, a.frame, b.frame, p.z + 0.2, (0, 1), [0, 0.7])
            } else if let a = p.a { place(a, a.frame, a.frame, p.z, (1, 0), [0, 0.45]) }
            else if let b = p.b { place(b, b.frame, b.frame, p.z, (0, 1), [0.5, 1]) }
        }
        top.addSublayer(host)
        CATransaction.commit()
        hosts.append((host, moves))
    }

    /// Тот же ход, что у слоёв ниже, но нарисованный: для видеофайла
    func still(_ t: Double, _ w: Int) -> CGImage? {
        // Кривая 0.45, 0, 0.2, 1
        func bez(_ a: Double, _ b: Double, _ u: Double) -> Double { 3 * (1 - u) * (1 - u) * u * a + 3 * (1 - u) * u * u * b + u * u * u }
        var lo = 0.0, hi = 1.0
        for _ in 0..<24 { let m = (lo + hi) / 2; if bez(0.45, 0.2, m) < t { lo = m } else { hi = m } }
        let q = bez(0, 1, (lo + hi) / 2), full = CGRect(origin: .zero, size: size)
        func mix(_ a: Double, _ b: Double) -> Double { a + (b - a) * q }
        func fade(_ a: Double, _ b: Double, _ x: Double, _ y: Double) -> Double { q <= x ? a : (q >= y ? b : a + (b - a) * (q - x) / max(1e-6, y - x)) }
        return Renderer.bitmap(full, Double(w) / Double(size.width)) { cg in
            func put(_ i: CGImage, _ r: CGRect, _ alpha: Double) {
                guard alpha > 0.002 else { return }
                cg.saveGState(); cg.setAlpha(CGFloat(alpha)); cg.translateBy(x: r.minX, y: r.maxY); cg.scaleBy(x: 1, y: -1); cg.draw(i, in: CGRect(origin: .zero, size: r.size)); cg.restoreGState()
            }
            put(backA, full, 1); put(backB, full, q)
            func place(_ s: Shot, _ a: Frame, _ b: Frame, _ alpha: Double) {
                var d = (b.rot - a.rot).truncatingRemainder(dividingBy: 360)
                if d > 180 { d -= 360 } else if d < -180 { d += 360 }
                let kx = mix(max(a.w, 1), max(b.w, 1)) / max(s.frame.w, 1), ky = mix(max(a.h, 1), max(b.h, 1)) / max(s.frame.h, 1)
                cg.saveGState()
                cg.translateBy(x: CGFloat(mix(Double(a.center.x), Double(b.center.x))), y: CGFloat(mix(Double(a.center.y), Double(b.center.y))))
                cg.rotate(by: CGFloat((a.rot + d * q) * .pi / 180)); cg.scaleBy(x: CGFloat(kx), y: CGFloat(ky))
                let ww = s.frame.w + 2 * s.pad, hh = s.frame.h + 2 * s.pad
                put(s.image, R(-ww / 2, -hh / 2, ww, hh), alpha)
                cg.restoreGState()
            }
            for p in pieces.sorted(by: { $0.z < $1.z }) {
                if let a = p.a, let b = p.b {
                    if p.same { place(a.image.width > b.image.width ? a : b, a.frame, b.frame, 1); continue }
                    place(a, a.frame, b.frame, fade(1, 0, 0.45, 1)); place(b, a.frame, b.frame, fade(0, 1, 0, 0.7))
                } else if let a = p.a { place(a, a.frame, a.frame, fade(1, 0, 0, 0.45)) } else if let b = p.b { place(b, b.frame, b.frame, fade(0, 1, 0.5, 1)) }
            }
        }
    }

    func run(_ dur: Double) {
        let now = CACurrentMediaTime()
        for h in hosts {
            for (l, m, times) in h.moves {
                for (key, v) in m {
                    let a: CAPropertyAnimation
                    if key == "opacity", let t = times {
                        let k = CAKeyframeAnimation(keyPath: key)
                        k.values = [v.0, v.0, v.1, v.1]; k.keyTimes = [0, t[0], t[1], 1]
                        a = k
                    } else {
                        let b = CABasicAnimation(keyPath: key)
                        b.fromValue = v.0; b.toValue = v.1
                        a = b
                    }
                    a.duration = dur
                    a.beginTime = l.convertTime(now, from: nil)
                    a.timingFunction = CAMediaTimingFunction(controlPoints: 0.45, 0, 0.2, 1)
                    a.fillMode = .both
                    a.isRemovedOnCompletion = false
                    l.add(a, forKey: key)
                }
            }
        }
    }
    func remove() { hosts.forEach { $0.host.removeFromSuperlayer() }; hosts = [] }
}

// MARK: - На рабочем поле

/// Просмотр перехода прямо в редакторе
final class TransitView: NSView {
    private var play: TransitPlay?
    override func hitTest(_ p: NSPoint) -> NSView? { nil }
    init(_ f: NSRect) { super.init(frame: f); layer = CALayer(); wantsLayer = true; layer?.masksToBounds = true }
    required init?(coder: NSCoder) { fatalError() }

    func run(_ p: TransitPlay, scale: CGFloat) {
        guard let l = layer else { return }
        play = p
        p.add(l, bounds, scale, z: 1)
        p.start { [weak self] in self?.close() }
    }
    func close() { play?.stop(); play = nil; removeFromSuperview() }
}

extension Editor {
    func previewTransit() {
        guard !sorting, let c = canvas, let to = part, transit.id != "none" else { return }
        commit()
        c.stopPreview()
        let s = slides, scale = c.k * (c.window?.backingScaleFactor ?? 2), width = Double(min(2560, max(640, deck.size.width * scale)))
        func shot(_ p: String, _ n: Int) -> CGImage? { Renderer.image(deck, p, number: n, width: width, scale: 1)?.cgImage(forProposedRect: nil, context: nil, hints: nil) }
        // Прежний слайд — предыдущий не скрытый
        let before = (0..<index).last(where: { !deck.isHidden(s[$0]) }).map { (part: s[$0], number: $0 + 1) }
        guard let b = shot(to, index + 1), let p = TransitPlay(transit, deck, from: before, to: (part: to, number: index + 1), a: before.flatMap { shot($0.part, $0.number) }, b: b) else {
            // Молча ничего не делать нельзя: пусть будет видно, в чём причина
            let a = NSAlert()
            a.messageText = T("Переход не проигрывается"); a.informativeText = T("Видеокарта не смогла подготовить переходы") + ".\n" + (TransitGPU.problem ?? "—")
            a.runModal()
            return
        }
        c.preview(p, scale)
    }
}
