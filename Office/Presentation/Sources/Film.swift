// Плеер видео: один и тот же на слайде во время работы и в показе.
import AppKit
import SwiftUI
import AVFoundation
import Accelerate
import UniformTypeIdentifiers

extension VideoFile {
    struct Source { let id: String; let blob: Blob?; let url: URL; var sound = false }

    /// Откуда играть видео этого объекта. Внутри презентации видео — часть архива, а плеер читает только с диска
    static func source(_ deck: Deck, _ part: String, _ n: XNode) -> Source? {
        guard let nv = n.at("nvPicPr/nvPr"), let v = nv.first("videoFile") ?? nv.first("audioFile") else { return nil }
        let ear = v.local == "audioFile"
        let id = n.at("nvPicPr/cNvPr")?["id"] ?? ""
        for r in [nv.first("extLst")?.descend("media")?.rAttr("embed"), v.rAttr("link")] {
            guard let rel = deck.rel(part, id: r) else { continue }
            if rel.external {
                if let u = URL(string: rel.target), u.isFileURL, FileManager.default.fileExists(atPath: u.path) { return Source(id: id, blob: nil, url: u, sound: ear) }
                continue
            }
            guard let b = deck.blob(rel.target) else { continue }
            let name = "presentation-video-\(b.crc).\((rel.target as NSString).pathExtension)"
            return Source(id: id, blob: b, url: FileManager.default.temporaryDirectory.appendingPathComponent(name), sound: ear)
        }
        return nil
    }

    /// Кладёт видео во временную папку, если его там ещё нет
    static func unpack(_ s: Source) -> URL? {
        guard let b = s.blob else { return s.url }
        if let a = try? FileManager.default.attributesOfItem(atPath: s.url.path), (a[.size] as? Int) == b.size { return s.url }
        guard let d = try? b.bytes(), (try? d.write(to: s.url, options: .atomic)) != nil else { return nil }
        return s.url
    }

    /// Запись о видео в анимации слайда: громкость, повтор
    static func node(_ slide: XNode?, _ id: String) -> XNode? {
        var r: XNode?
        slide?.first("timing")?.walk { if $0.local == "cMediaNode", $0.at("tgtEl/spTgt")?["spid"] == id { r = $0 } }
        return r
    }
    static func sound(_ slide: XNode?, _ id: String) -> (volume: Double, muted: Bool) {
        guard let n = node(slide, id) else { return (0.8, false) }
        return (min(1, max(0, (n.dbl("vol") ?? 50000) / 100000)), n.flag("mute") ?? false)
    }
}

// MARK: - Воспроизведение

final class Film: ObservableObject {
    @Published private(set) var ready = false
    @Published private(set) var failed = false
    @Published private(set) var playing = false
    @Published private(set) var time = 0.0
    @Published private(set) var length = 0.0
    @Published private(set) var volume = 0.8
    @Published private(set) var muted = false
    /// Видна картинка видео; пока оно не запускалось, на его месте заставка
    @Published private(set) var shown = false {
        didSet { CATransaction.begin(); CATransaction.setDisableActions(true); each { $0.isHidden = !shown || isSound }; CATransaction.commit()
            if oldValue != shown { onShown?() }
        }
    }
    var onShown: (() -> Void)?
    // Одно видео может быть видно на нескольких экранах: плеер и звук общие, картинок сколько нужно
    private var twins: [FilmBox] = []
    private func each(_ f: (FilmBox) -> Void) { f(box); twins.forEach(f) }
    func twin() -> FilmBox {
        let b = FilmBox(player)
        b.isHidden = !shown || isSound; b.opacity = box.opacity; b.fade(look.opacity)
        twins.append(b)
        return b
    }
    func drop(_ b: FilmBox) { b.removeFromSuperlayer(); twins.removeAll { $0 === b } }
    /// Что осталось после обрезки по времени
    @Published private(set) var from = 0.0
    @Published private(set) var to = 0.0
    private var cut = (start: 0.0, end: 0.0)
    /// Места, которые при воспроизведении пропускаются (в редакторе видео)
    var holes: [ClosedRange<Double>] = []
    var onReady: (() -> Void)?, onEnd: (() -> Void)?
    var rewind = false                          // в конце вернуться к заставке
    /// Появление и исчезновение, секунды. exact — в показе; при подготовке слайда стоящий кадр виден полностью
    var fades = (start: 0.0, end: 0.0)
    var exact = false
    private(set) var size = CGSize(width: 16, height: 9)
    var asset: AVAsset? { player.currentItem?.asset }
    func screen() -> AVPlayerLayer { let l = AVPlayerLayer(player: player); l.videoGravity = .resizeAspect; return l }
    private let cell = LookCell()
    var look: Look { cell.value }
    /// Сквозь видео или его края виден слайд
    var isClear: Bool { look.opacity < 1 || box.soft || feathered }
    var feathered = false                       // у объекта мягкие края
    private(set) var adjusting = false      // тянут ползунок времени или громкости
    var loop = false
    let box: FilmBox
    private let player = AVPlayer()
    private var wanted = false, resume = false, closed = false
    private var ticks: Any?, rate: NSKeyValueObservation?, end: NSObjectProtocol?

    let isSound: Bool                           // только звук: картинки нет

    init(_ s: VideoFile.Source) {
        isSound = s.sound
        let ear = s.sound
        box = FilmBox(player)
        player.actionAtItemEnd = .pause
        rate = player.observe(\.rate, options: [.new]) { [weak self] _, _ in
            DispatchQueue.main.async { guard let f = self else { return }; let on = f.player.rate != 0; if on != f.playing { f.playing = on; f.level() } }
        }
        ticks = player.addPeriodicTimeObserver(forInterval: CMTime(value: 1, timescale: 30), queue: .main) { [weak self] t in
            guard let f = self, f.ready, !f.adjusting, !f.seeking, t.isNumeric else { return }
            f.time = min(max(t.seconds, f.from), f.to)
            if f.playing, let h = f.holes.first(where: { $0.contains(f.time) && $0.upperBound - f.time > 0.03 }) {
                if h.upperBound >= f.to - 0.05 { f.player.pause() } else { f.move(h.upperBound) }
            }
            f.level()
        }
        // Большое видео распаковывается не мгновенно, слайд его не ждёт
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let a = VideoFile.unpack(s).map { AVURLAsset(url: $0) }
            let good = a.map { $0.isPlayable && !$0.tracks(withMediaType: ear ? .audio : .video).isEmpty } ?? false
            let d = good ? a!.duration.seconds : 0
            let v = good && !ear ? a!.tracks(withMediaType: .video).first : nil
            let z = v.map { CGRect(origin: .zero, size: $0.naturalSize).applying($0.preferredTransform).size }
            DispatchQueue.main.async {
                if let z = z, z.width > 0, z.height > 0 { self?.size = z }
                self?.start(good ? a : nil, d)
            }
        }
    }
    deinit { close() }

    private func start(_ a: AVURLAsset?, _ d: Double) {
        guard !closed else { return }
        guard let a = a else { failed = true; return }
        let i = AVPlayerItem(asset: a)
        end = NotificationCenter.default.addObserver(forName: .AVPlayerItemDidPlayToEndTime, object: i, queue: .main) { [weak self] _ in
            guard let f = self else { return }
            if f.loop, !f.adjusting { f.move(f.from); f.player.play() } else {
                f.time = f.to
                if f.rewind { f.stop() }
                f.onEnd?()
            }
        }
        player.replaceCurrentItem(with: i)
        length = d.isFinite ? d : 0
        ready = true
        dress()
        fence()
        onReady?()
        if wanted { wanted = false; play() }
    }

    func close() {
        guard !closed else { return }
        closed = true
        player.pause()
        if let t = ticks { player.removeTimeObserver(t) }
        if let e = end { NotificationCenter.default.removeObserver(e) }
        ticks = nil; end = nil; rate = nil
        each { $0.removeFromSuperlayer() }
        twins = []
        player.replaceCurrentItem(with: nil)
    }

    func play() {
        guard !failed, !closed else { return }
        guard ready else { wanted = true; return }
        if to > from, time >= to - 0.06 { move(from) }
        shown = true
        level(true)
        player.play()
    }
    func pause() { wanted = false; player.pause() }
    func toggle() { if playing || wanted { pause() } else { play() } }
    /// В начало, на слайде снова заставка
    func stop() { pause(); guard ready else { return }; move(from); shown = false }
    func skip(_ d: Double) { seek(time + d) }
    func step(_ n: Int) {
        guard ready, let i = player.currentItem else { return }
        player.pause(); shown = true
        i.step(byCount: n)
        let t = i.currentTime().seconds
        if t.isFinite { time = min(max(from, t), to) }
    }

    func seek(_ t: Double) { guard ready else { return }; shown = true; move(t) }

    // Пока плеер ищет один кадр, новые просьбы не копятся: берётся только последняя
    private var goal: Double?, seeking = false
    private func move(_ t: Double) {
        let v = min(max(t, from), to)
        time = v; goal = v
        if !seeking { chase() }
    }
    private func chase() {
        guard let g = goal, !closed else { seeking = false; return }
        goal = nil; seeking = true
        player.seek(to: CMTime(seconds: g, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero) { [weak self] _ in
            DispatchQueue.main.async { self?.chase() }
        }
    }

    func span(_ start: Double, _ end: Double) {
        guard cut != (start: start, end: end) else { return }
        cut = (start: start, end: end)
        fence()
    }
    private func fence() {
        guard ready, let i = player.currentItem else { return }
        from = min(cut.start, length); to = max(from, length - cut.end)
        i.forwardPlaybackEndTime = to < length - 0.001 ? CMTime(seconds: to, preferredTimescale: 600) : .invalid
        if time < from || time > to || (!shown && !playing && time != from) { move(time < from || !shown ? from : to) }
    }

    /// Коррекция действует сразу, файл видео при этом прежний
    func dress(_ l: Look) {
        guard l != cell.value else { return }
        cell.value = l
        CATransaction.begin(); CATransaction.setDisableActions(true); each { $0.fade(l.opacity) }; CATransaction.commit()
        dress()
    }
    private func dress() {
        guard ready, let i = player.currentItem else { return }
        if look.isNeutral { if i.videoComposition != nil { i.videoComposition = nil } }
        else if i.videoComposition == nil || !playing {     // на паузе новая композиция перерисовывает стоящий кадр
            let c = cell
            i.videoComposition = AVVideoComposition(asset: i.asset) { r in r.finish(with: c.value.paint(r.sourceImage), context: nil) }
        }
    }

    /// Маленькие кадры на всю длину
    func strip(_ n: Int, _ done: @escaping ([CGImage]) -> Void) {
        guard ready, let a = player.currentItem?.asset, length > 0 else { done([]); return }
        let l = length
        DispatchQueue.global(qos: .userInitiated).async {
            let g = AVAssetImageGenerator(asset: a)
            g.appliesPreferredTrackTransform = true
            g.maximumSize = CGSize(width: 160, height: 120)
            let r = (0..<n).compactMap { k in try? g.copyCGImage(at: CMTime(seconds: l * (Double(k) + 0.5) / Double(n), preferredTimescale: 600), actualTime: nil) }
            DispatchQueue.main.async { done(r) }
        }
    }

    func scrub(_ t: Double) {
        guard ready else { return }
        if !adjusting { adjusting = true; resume = playing; player.pause() }
        seek(t)
    }
    func scrubbed() { guard adjusting else { return }; adjusting = false; if resume { play() }; resume = false }

    func sound(_ v: Double, _ m: Bool, adjusting a: Bool = false) {
        adjusting = a
        if volume != v { volume = v }
        if muted != m { muted = m }
        player.isMuted = m
        level()
    }

    private func level(_ start: Bool = false) {
        var k = 1.0
        if exact || playing || start {
            if fades.start > 0 { k = min(k, (time - from) / fades.start) }
            if fades.end > 0 { k = min(k, (to - time) / fades.end) }
            k = min(1, max(0, k))
        }
        player.volume = Float(volume * k)
        if box.opacity != Float(k) { CATransaction.begin(); CATransaction.setDisableActions(true); each { $0.opacity = Float(k) }; CATransaction.commit() }
    }

    /// Кадр, который сейчас на экране
    func frame(_ done: @escaping (CGImage?) -> Void) {
        guard ready, let a = player.currentItem?.asset else { done(nil); return }
        let t = CMTime(seconds: min(time, max(0, length - 0.05)), preferredTimescale: 600)
        DispatchQueue.global(qos: .userInitiated).async {
            let g = AVAssetImageGenerator(asset: a)
            g.appliesPreferredTrackTransform = true
            g.requestedTimeToleranceBefore = .zero; g.requestedTimeToleranceAfter = .zero
            let i = try? g.copyCGImage(at: t, actualTime: nil)
            DispatchQueue.main.async { done(i) }
        }
    }
}

/// Картинка видео на месте объекта. Поворот, отражение и перспектива — такие же, как у заставки.
/// Контур, фаска, грани и свет от кадра к кадру не меняются: они один раз снимаются в накладку, а видео играет под ней
final class FilmBox: CALayer {
    private let film: CALayer, plane = CALayer(), over = CALayer(), shape = CALayer()
    private(set) var spot = CGRect.zero         // что видно на экране, в координатах слоя-хозяина
    private var key = ""
    private(set) var soft = false               // мягкие края: заставка под видео не нужна

    convenience init(_ p: AVPlayer) {
        let l = AVPlayerLayer(player: p)
        l.videoGravity = .resize
        self.init(l)
    }
    convenience init(live c: Cam) {
        let l = CALayer()
        l.contentsGravity = .resize
        self.init(l)
        c.attach(l)
        isHidden = false
    }
    private init(_ l: CALayer) {
        film = l
        super.init()
        plane.masksToBounds = true
        plane.anchorPoint = .zero
        plane.addSublayer(film)
        addSublayer(plane); addSublayer(over)
        isHidden = true
    }
    override init(layer: Any) { film = CALayer(); super.init(layer: layer) }
    required init?(coder: NSCoder) { fatalError() }

    func fade(_ o: Double) { plane.opacity = Float(o) }

    /// to — из точки слайда в точку слоя-хозяина (ось y вверх); k — во сколько раз слой крупнее слайда; sharp — точек экрана в пункте слайда
    func place(_ it: Item, _ r: Renderer, k: CGFloat, sharp: Double, to: (CGPoint) -> CGPoint) {
        let f = it.frame, still = Frame(x: f.x, y: f.y, w: f.w, h: f.h, flipH: f.flipH, flipV: f.flipV)
        guard f.w > 1, f.h > 1 else { return }
        CATransaction.begin(); CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        let solid = Solid(it.node.first("spPr")).flatMap { $0.isFlat ? nil : $0 }, cam = solid.map { SolidCamera($0, still) }
        let flip = still.transform(flip: true), turn = Frame(x: f.x, y: f.y, w: f.w, h: f.h, rot: f.rot).transform(flip: false).concatenating(it.outer)
        func at(_ x: Double, _ y: Double, _ z: Double) -> CGPoint {
            let p = P(x, y).applying(flip)
            return (cam?.project(p, z).p ?? p).applying(turn)
        }
        // Углы: левый нижний, правый нижний, правый верхний, левый верхний
        let ring = [(f.x, f.y + f.h), (f.x + f.w, f.y + f.h), (f.x + f.w, f.y), (f.x, f.y)]
        let face = ring.map { at($0.0, $0.1, 0) }
        let line = r.ctx.shapeLine(it.node, it.part)
        let back = solid.map { $0.depth + ($0.bevel.isEmpty ? 0 : $0.bevelH) } ?? 0
        var all = face
        if back > 0 { all += ring.map { at($0.0, $0.1, -back) } }
        let xs = all.map { $0.x }, ys = all.map { $0.y }
        let pad = CGFloat((solid?.contour ?? 0) * 1.5 + (line?.width ?? 0) * 1.5 + 2)
        let area = CGRect(x: xs.min()!, y: ys.min()!, width: xs.max()! - xs.min()!, height: ys.max()! - ys.min()!).insetBy(dx: -pad, dy: -pad)
        let low = to(CGPoint(x: area.minX, y: area.maxY))
        frame = CGRect(x: low.x, y: low.y, width: area.width * k, height: area.height * k)
        spot = frame.insetBy(dx: pad * k, dy: pad * k)

        // Видео натягивается на четыре угла
        let w = CGFloat(f.w) * k, h = CGFloat(f.h) * k
        let q = face.map { p -> CGPoint in let s = to(p); return CGPoint(x: s.x - low.x, y: s.y - low.y) }
        plane.transform = CATransform3DIdentity
        plane.bounds = CGRect(x: 0, y: 0, width: w, height: h)
        plane.position = .zero
        plane.transform = FilmBox.stretch(w, h, q)
        let c = VideoFile.crop(it.node)
        let fw = w / max(0.02, 1 - c.l - c.r), fh = h / max(0.02, 1 - c.t - c.b)
        film.frame = CGRect(x: -c.l * fw, y: -c.b * fh, width: fw, height: fh)

        let prst = it.node.at("spPr/prstGeom")?["prst"] ?? (it.node.at("spPr/custGeom") != nil ? "own" : "rect")
        soft = (it.node.at("spPr/effectLst/softEdge")?.dbl("rad") ?? 0) > 600
        guard solid != nil || line != nil || prst != "rect" || soft else { over.contents = nil; mask = nil; key = ""; return }
        over.frame = bounds; shape.frame = bounds
        // Накладка пересчитывается, только когда изменился вид объекта, а не его место
        let zoom = min(max(sharp, 1), 2600 / Double(max(area.width, area.height)))
        var now = "\(Int(f.w * 20)) \(Int(f.h * 20)) \(Int(f.rot * 20)) \(f.flipH) \(f.flipV) \(it.outer) \(Int(zoom * 20)) "
        it.node.first("spPr").map { p in let n = p.copy(); n.remove("xfrm"); n.write(&now) }
        it.node.first("style")?.write(&now)
        guard now != key else { return }
        key = now
        func shot(_ tone: CGFloat, softless: Bool = true) -> CGImage? {
            let s = Renderer(r.ctx, number: r.slideNumber)
            s.replacement = Renderer.bitmap(CGRect(x: 0, y: 0, width: 8, height: 8), 1) { $0.setFillColor(CGColor(srgbRed: tone, green: tone, blue: tone, alpha: 1)); $0.fill(CGRect(x: 0, y: 0, width: 8, height: 8)) }
            s.opacity = 1; s.shadeless = true; s.softless = softless
            return Renderer.bitmap(area, zoom) { s.draw($0, it) }
        }
        guard let white = shot(1), let black = shot(0) else { over.contents = nil; mask = nil; return }
        over.contents = FilmBox.glass(white, black)
        shape.contents = soft ? shot(1, softless: false) ?? white : white      // у маски важна только непрозрачность
        mask = shape
    }

    /// На весь экран: без рамки, формы и объёма, пропорции самого видео
    func full(_ r: CGRect, _ size: CGSize) {
        CATransaction.begin(); CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        let k = min(r.width / size.width, r.height / size.height), w = size.width * k, h = size.height * k
        frame = CGRect(x: r.midX - w / 2, y: r.midY - h / 2, width: w, height: h)
        spot = r
        over.contents = nil; mask = nil; key = ""
        plane.transform = CATransform3DIdentity
        plane.bounds = CGRect(x: 0, y: 0, width: w, height: h); plane.position = .zero
        film.frame = plane.bounds
    }

    /// Прямоугольник → четырёхугольник (углы: левый нижний, правый нижний, правый верхний, левый верхний)
    private static func stretch(_ w: CGFloat, _ h: CGFloat, _ p: [CGPoint]) -> CATransform3D {
        let dx1 = p[1].x - p[2].x, dx2 = p[3].x - p[2].x, sx = p[0].x - p[1].x + p[2].x - p[3].x
        let dy1 = p[1].y - p[2].y, dy2 = p[3].y - p[2].y, sy = p[0].y - p[1].y + p[2].y - p[3].y
        let det = dx1 * dy2 - dx2 * dy1
        guard abs(det) > 0.0001 else { return CATransform3DMakeScale(0, 0, 1) }     // повёрнуто ребром
        let g = (sx * dy2 - dx2 * sy) / det, u = (dx1 * sy - sx * dy1) / det
        var m = CATransform3DIdentity
        m.m11 = (p[1].x - p[0].x + g * p[1].x) / w
        m.m21 = (p[3].x - p[0].x + u * p[3].x) / h
        m.m41 = p[0].x
        m.m12 = (p[1].y - p[0].y + g * p[1].y) / w
        m.m22 = (p[3].y - p[0].y + u * p[3].y) / h
        m.m42 = p[0].y
        m.m14 = g / w
        m.m24 = u / h
        return m
    }

    /// Объект нарисован с белой картинкой и с чёрной. Разница — сколько света доходит от видео, а то, что видно и на чёрной, ложится поверх:
    /// накладка с цветом «чёрного» снимка и непрозрачностью A − (белый − чёрный) даёт ровно тот же вид для любого кадра
    private static func glass(_ white: CGImage, _ black: CGImage) -> CGImage? {
        guard let wd = white.dataProvider?.data as Data?, let bd = black.dataProvider?.data as Data?, wd.count == bd.count,
              white.bytesPerRow == black.bytesPerRow, let space = black.colorSpace else { return nil }
        let n = bd.count / 4, len = vDSP_Length(n)
        var lit = [Float](repeating: 0, count: n), dark = lit, alpha = lit, t = lit, sum = lit, r = lit
        wd.withUnsafeBytes { (p: UnsafeRawBufferPointer) in
            guard let u = p.bindMemory(to: UInt8.self).baseAddress else { return }
            vDSP_vfltu8(u, 4, &lit, 1, len)
        }
        bd.withUnsafeBytes { (p: UnsafeRawBufferPointer) in
            guard let u = p.bindMemory(to: UInt8.self).baseAddress else { return }
            vDSP_vfltu8(u, 4, &dark, 1, len)
            vDSP_vfltu8(u + 3, 4, &alpha, 1, len)
        }
        vDSP_vsub(lit, 1, alpha, 1, &t, 1, len)       // alpha − lit
        vDSP_vadd(t, 1, dark, 1, &sum, 1, len)
        var lo: Float = 0, hi: Float = 255
        vDSP_vclip(sum, 1, &lo, &hi, &r, 1, len)
        var out = [UInt8](bd)
        out.withUnsafeMutableBufferPointer { p in
            guard let u = p.baseAddress else { return }
            vDSP_vfixru8(r, 1, u + 3, 4, len)
        }
        guard let d = CGDataProvider(data: Data(out) as CFData) else { return nil }
        return CGImage(width: black.width, height: black.height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: black.bytesPerRow, space: space,
                       bitmapInfo: black.bitmapInfo, provider: d, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
    }
}

extension VideoFile {
    static func crop(_ n: XNode) -> (l: CGFloat, t: CGFloat, r: CGFloat, b: CGFloat) {
        let s = n.at("blipFill/srcRect")
        func v(_ k: String) -> CGFloat { CGFloat((s?.dbl(k) ?? 0) / 100000) }
        return (v("l"), v("t"), v("r"), v("b"))
    }
}

// MARK: - Пульт

struct FilmBar: View {
    static let height: CGFloat = 40
    @ObservedObject var m: Film
    /// В показе нужны перемотка и стоп, при подготовке слайда — ещё покадровый шаг и заставка
    var poster: (() -> Void)?
    var saveSound: ((Double, Bool) -> Void)?

    static func clock(_ t: Double) -> String {
        let s = Int(max(0, t))
        return s >= 3600 ? String(format: "%d:%02d:%02d", s / 3600, s / 60 % 60, s % 60) : String(format: "%d:%02d", s / 60, s % 60)
    }

    private func key(_ icon: String, _ help: String, _ size: CGFloat = 12, _ f: @escaping () -> Void) -> some View {
        Button(action: f) { Sym(icon).font(.system(size: size, weight: .semibold)).foregroundColor(.white.opacity(0.92)).frame(width: 24, height: 26).contentShape(Rectangle()) }
            .buttonStyle(.plain).help(Keys.help(T(help)))
    }

    var body: some View {
        HStack(spacing: 5) {
            if m.failed {
                Image(systemName: "exclamationmark.triangle.fill").foregroundColor(.yellow)
                Text(T("Этот формат видео Mac не воспроизводит. Подходят MP4, M4V и MOV")).font(.system(size: 11.5)).foregroundColor(.white).lineLimit(1).minimumScaleFactor(0.7)
            } else {
                Button { m.toggle() } label: {
                    ZStack {
                        Circle().fill(LinearGradient(colors: [Color(red: 1.0, green: 0.45, blue: 0.66), Color(red: 0.80, green: 0.16, blue: 0.44)], startPoint: .top, endPoint: .bottom))
                        Image(systemName: m.playing ? "pause.fill" : "play.fill").font(.system(size: 12, weight: .bold)).foregroundColor(.white).offset(x: m.playing ? 0 : 1)
                    }.frame(width: 28, height: 28)
                }.buttonStyle(.plain).help(Keys.help(T(m.playing ? "Пауза" : "Воспроизвести")))
                key("stop.fill", "Остановить и вернуться к началу", 11) { m.stop() }
                if poster == nil {
                    key("gobackward.10", "Назад на 10 секунд", 14) { m.skip(-10) }
                    key("goforward.10", "Вперёд на 10 секунд", 14) { m.skip(10) }
                } else {
                    key("backward.frame.fill", "Предыдущий кадр") { m.step(-1) }
                    key("forward.frame.fill", "Следующий кадр") { m.step(1) }
                }
                Text(FilmBar.clock(m.time - m.from)).font(.system(size: 11, weight: .medium).monospacedDigit()).foregroundColor(.white).fixedSize()
                track
                Text(FilmBar.clock(m.to - m.from)).font(.system(size: 11).monospacedDigit()).foregroundColor(.white.opacity(0.65)).fixedSize()
                key(m.muted || m.volume == 0 ? "speaker.slash.fill" : "speaker.wave.2.fill", m.muted ? "Включить звук" : "Выключить звук") {
                    m.sound(m.volume, !m.muted); saveSound?(m.volume, m.muted)
                }
                level
                if let p = poster { key("camera.fill", "Сделать этот кадр заставкой", 12, p) }
            }
        }
        .padding(.horizontal, 7).frame(maxWidth: .infinity).frame(height: FilmBar.height)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color(white: 0.11).opacity(0.93)))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(Color.white.opacity(0.16), lineWidth: 0.75))
    }

    private func line(_ part: Double, _ thick: CGFloat, _ knob: CGFloat) -> some View {
        GeometryReader { g in
            let x = CGFloat(min(max(part, 0), 1)) * g.size.width
            ZStack(alignment: .leading) {
                Capsule().fill(Color.white.opacity(0.24)).frame(height: thick)
                Capsule().fill(Color(red: 1.0, green: 0.42, blue: 0.64)).frame(width: max(0, x), height: thick)
                Circle().fill(Color.white).frame(width: knob, height: knob).offset(x: min(max(0, x - knob / 2), max(0, g.size.width - knob)))
            }.frame(height: g.size.height).contentShape(Rectangle())
        }
    }
    private var track: some View {
        GeometryReader { g in
            line(m.to > m.from ? (m.time - m.from) / (m.to - m.from) : 0, 4, 11)
                .gesture(DragGesture(minimumDistance: 0)
                    .onChanged { v in m.scrub(m.from + Double(v.location.x / max(1, g.size.width)) * (m.to - m.from)) }
                    .onEnded { _ in m.scrubbed() })
        }.frame(height: 26).frame(minWidth: 60)
    }
    private var level: some View {
        GeometryReader { g in
            line(m.muted ? 0 : m.volume, 3, 9)
                .gesture(DragGesture(minimumDistance: 0)
                    .onChanged { v in m.sound(min(1, max(0, Double(v.location.x / max(1, g.size.width)))), false, adjusting: true) }
                    .onEnded { _ in m.sound(m.volume, false); saveSound?(m.volume, false) })
        }.frame(width: 52, height: 26)
    }
}

// MARK: - Видео на рабочем поле

/// Прозрачная подложка для картинки видео: мышь проходит сквозь неё, объект двигается и меняется как обычно
final class FilmView: NSView {
    override init(frame f: NSRect) { super.init(frame: f); wantsLayer = true }
    required init?(coder: NSCoder) { fatalError() }
    override func hitTest(_ p: NSPoint) -> NSView? { nil }
}

/// Плеер выбранного видео. Пульт лежит поверх прокрутки, поэтому его размер не зависит от масштаба слайда
final class FilmStage {
    private unowned let canvas: CanvasView
    private(set) var film: Film?
    private var key = "", view: FilmView?, bar: NSView?, token: NSObjectProtocol?, box = CGRect.zero
    init(_ c: CanvasView) { canvas = c }

    func show(_ it: Item, _ r: Renderer) {
        guard let s = VideoFile.source(r.ctx.deck, it.part, it.node) else { close(); return }
        let k = it.part + "#" + s.id + "#" + s.url.path
        if k != key || film == nil { close(); open(s); key = k }
        guard let f = film, let v = view else { return }
        if !f.adjusting { let q = VideoFile.sound(r.ctx.slide, s.id); if q.volume != f.volume || q.muted != f.muted { f.sound(q.volume, q.muted) } }
        let t = VideoFile.trim(it.node), p = VideoFile.plan(r.ctx.slide, it.node)
        f.span(t.start, t.end)
        f.fades = (start: p.fadeIn, end: p.fadeOut)
        f.dress(Look.read(it.node.at("blipFill/blip"), r.ctx))
        if v.frame != canvas.bounds { v.frame = canvas.bounds }
        let m = CanvasView.margin, top = canvas.bounds.height
        let sharp = Double((canvas.enclosingScrollView?.magnification ?? 1) * (canvas.window?.backingScaleFactor ?? 2))
        f.box.place(it, r, k: 1, sharp: sharp) { CGPoint(x: $0.x + m, y: top - $0.y - m) }
        let q = f.box.spot
        box = CGRect(x: q.minX, y: top - q.maxY, width: q.width, height: q.height)
        placeBar()
    }

    /// Под прозрачным видео не должна просвечивать его же заставка
    var hollow: Set<String> { film.map { $0.shown && $0.isClear } == true ? [shape] : [] }
    private var shape = ""

    private func open(_ s: VideoFile.Source) {
        let f = Film(s), v = FilmView(frame: canvas.bounds)
        shape = s.id
        f.onShown = { [weak canvas] in canvas?.needsDisplay = true }
        canvas.addSubview(v)
        v.layer?.addSublayer(f.box)
        film = f; view = v
        guard let scroll = canvas.enclosingScrollView else { return }
        let e = canvas.e
        let b = NSHostingView(rootView: FilmBar(m: f, poster: s.sound ? nil : { [weak e] in e?.posterFromFrame() }, saveSound: { [weak e] in e?.setVolume($0, $1) }))
        scroll.addSubview(b)
        bar = b
        scroll.contentView.postsBoundsChangedNotifications = true
        token = NotificationCenter.default.addObserver(forName: NSView.boundsDidChangeNotification, object: scroll.contentView, queue: .main) { [weak self] _ in self?.placeBar() }
    }

    private func placeBar() {
        guard let b = bar, let s = canvas.enclosingScrollView else { return }
        let q = s.convert(box, from: canvas), see = s.contentView.frame.insetBy(dx: 8, dy: 8), h = FilmBar.height
        let w = min(520, see.width)
        let x = min(max(q.midX - w / 2, see.minX), max(see.minX, see.maxX - w))
        // Под видео, а если там нет места — внутри него, у нижнего края окна
        let y = s.isFlipped ? max(see.minY, min(q.maxY + 10, see.maxY - h)) : min(see.maxY - h, max(q.minY - 10 - h, see.minY))
        b.frame = NSRect(x: x, y: y, width: w, height: h)
    }

    func close() {
        film?.close()
        if let t = token { NotificationCenter.default.removeObserver(t) }
        view?.removeFromSuperview(); bar?.removeFromSuperview()
        film = nil; view = nil; bar = nil; token = nil; key = ""
    }
    deinit { close() }
}

// MARK: - Действия

extension Editor {
    private var videoIndex: Int? {
        guard selection.count == 1, let i = selection.first, let k = spTree?.kids, i < k.count, k[i].local == "pic", [.video, .sound].contains(ObjectKind.of(k[i])) else { return nil }
        return i
    }

    var volume: (volume: Double, muted: Bool) {
        guard let p = part, let i = videoIndex, let id = spTree?.kids[i].at("nvPicPr/cNvPr")?["id"] else { return (0.8, false) }
        return VideoFile.sound(deck.tree(p), id)
    }

    func setVolume(_ v: Double, _ mute: Bool) {
        guard let p = part, let i = videoIndex, let id = spTree?.kids[i].at("nvPicPr/cNvPr")?["id"], let n = Int(id) else { return }
        edit("Громкость видео") {
            let s = deck.edit(p)
            if VideoFile.node(s, id) == nil { Editor.addVideoTiming(s, n) }
            guard let m = VideoFile.node(s, id) else { return }
            m["vol"] = String(Int((v * 100000).rounded()))
            m["mute"] = mute ? "1" : nil
        }
    }

    func posterFromFrame() {
        guard let f = canvas?.films.film, videoIndex != nil else { return }
        f.pause()
        let at = part, sel = selection
        f.frame { [weak self] i in
            guard let e = self, let i = i, e.part == at, e.selection == sel else { NSSound.beep(); return }
            e.setPoster(i)
        }
    }

    func posterFromFile() {
        guard let i = videoIndex, let n = spTree?.kids[i], let f = Frame(n.at("spPr/xfrm")), f.w > 0, f.h > 0 else { return }
        let o = NSOpenPanel()
        o.allowedContentTypes = [.image]
        guard o.runModal() == .OK, let u = o.url, let s = CGImageSourceCreateWithURL(u as CFURL, nil), let im = CGImageSourceCreateImageAtIndex(s, 0, nil) else { return }
        // Заставка занимает весь кадр: лишнее по краям срезается, пропорции не искажаются
        let c = VideoFile.crop(n), w = CGFloat(im.width), h = CGFloat(im.height)
        let want = (CGFloat(f.w) / max(0.02, 1 - c.l - c.r)) / (CGFloat(f.h) / max(0.02, 1 - c.t - c.b))
        let cw = min(w, h * want), ch = min(h, w / want)
        setPoster(im.cropping(to: CGRect(x: (w - cw) / 2, y: (h - ch) / 2, width: cw, height: ch).integral) ?? im)
        canvas?.films.film?.stop()
    }

    /// Та же заставка, что ставится при вставке видео
    func posterReset() {
        guard let i = videoIndex, let p = part, let n = spTree?.kids[i], let s = VideoFile.source(deck, p, n), let u = VideoFile.unpack(s), let im = VideoFile.poster(u) else { NSSound.beep(); return }
        setPoster(im)
        canvas?.films.film?.stop()
    }

    private func setPoster(_ im: CGImage) {
        guard let p = part, let i = videoIndex else { return }
        // Не крупнее Full HD: заставка не должна утяжелять файл
        let k = min(1, 1920 / CGFloat(max(im.width, im.height, 1)))
        let w = max(1, Int(CGFloat(im.width) * k)), h = max(1, Int(CGFloat(im.height) * k))
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let cg = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: space, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return }
        let r = CGRect(x: 0, y: 0, width: w, height: h)
        cg.setFillColor(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1)); cg.fill(r)
        cg.interpolationQuality = .high
        cg.draw(im, in: r)
        guard let out = cg.makeImage(), let d = NSBitmapImageRep(cgImage: out).representation(using: .jpeg, properties: [.compressionFactor: 0.9]) else { return }
        edit("Заставка видео") {
            let rid = deck.addRel(p, kind: "image", target: deck.addImage(d, ext: "jpeg"))
            guard let n = deck.edit(p).at("cSld/spTree")?.kids[i], let b = n.at("blipFill/blip") else { return }
            b.kids.removeAll { $0.local == "extLst" }
            b.attrs.removeAll { $0.k.hasSuffix(":embed") || $0.k.hasSuffix(":link") }
            b["r:embed"] = rid
            deck.pruneImages(p)
        }
    }

    func saveVideo() {
        guard let i = videoIndex, let p = part, let n = spTree?.kids[i], let s = VideoFile.source(deck, p, n) else { return }
        let o = NSSavePanel()
        let name = (n.at("nvPicPr/cNvPr")?["name"] ?? "") as NSString, ext = s.url.pathExtension
        o.nameFieldStringValue = (name.length > 0 ? name.deletingPathExtension : T("Видео")) + "." + ext
        guard o.runModal() == .OK, let u = o.url else { return }
        do { try (s.blob?.bytes() ?? Data(contentsOf: s.url)).write(to: u, options: .atomic) } catch { NSAlert(error: error).runModal() }
    }
}

/// Большая кнопка ленты: следит за плеером и меняется с «Воспроизвести» на «Паузу»
struct FilmButton: View {
    @ObservedObject var m: Film
    var body: some View {
        Big(icon: m.playing ? "pause.fill" : "play.fill", title: T(m.playing ? "Пауза" : "Воспроизвести"), tint: Tint.pink, on: m.playing) { m.toggle() }.disabled(m.failed)
    }
}
