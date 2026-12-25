// Экспорт: показ в видео MP4 и все слайды картинками.
// Видео собирается по кадрам и не зависит от скорости Mac: у анимации на это время свои часы.
import AppKit
import SwiftUI
import AVFoundation
import CoreImage
import VideoToolbox
import UniformTypeIdentifiers

/// Часы анимации. Обычно — настоящие, при экспорте — время ролика
enum Clock {
    static var fixed: Double?
    static var now: Double { fixed ?? CACurrentMediaTime() }
}

/// Кадры видео со слайда по порядку
private final class Reel {
    private let reader: AVAssetReader, out: AVAssetReaderVideoCompositionOutput
    private var now: CGImage?, next: (t: Double, b: CVPixelBuffer)?, over = false
    let from: Double

    init?(_ a: AVAsset, from: Double, to: Double) {
        let v = a.tracks(withMediaType: .video)
        guard !v.isEmpty, let r = try? AVAssetReader(asset: a) else { return nil }
        let o = AVAssetReaderVideoCompositionOutput(videoTracks: v, videoSettings: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA])
        o.videoComposition = AVMutableVideoComposition(propertiesOf: a)      // учитывает поворот снятого телефоном
        o.alwaysCopiesSampleData = false
        guard r.canAdd(o) else { return nil }
        r.add(o)
        r.timeRange = CMTimeRange(start: CMTime(seconds: from, preferredTimescale: 600), end: CMTime(seconds: max(from + 0.05, to), preferredTimescale: 600))
        guard r.startReading() else { return nil }
        reader = r; out = o; self.from = from
    }
    deinit { reader.cancelReading() }
    /// t — время внутри файла
    func frame(_ t: Double) -> CGImage? {
        while !over {
            if next == nil {
                guard let s = out.copyNextSampleBuffer() else { over = true; break }
                guard let b = CMSampleBufferGetImageBuffer(s) else { continue }
                next = (CMSampleBufferGetPresentationTimeStamp(s).seconds, b)
            }
            guard let n = next, n.t <= t + 0.001 || now == nil else { break }
            var i: CGImage?
            VTCreateCGImageFromCVPixelBuffer(n.b, options: nil, imageOut: &i)
            now = i ?? now
            next = nil
        }
        return now
    }
}

final class MovieModel: ObservableObject {
    enum Size: Int, CaseIterable { case hd = 720, full = 1080, ultra = 2160; var title: String { self == .hd ? "720p" : (self == .full ? "1080p" : "4K") } }
    @Published var size = Size(rawValue: Int(Habit.number("movie.size", 1080))) ?? .full { didSet { Habit.set("movie.size", Double(size.rawValue)) } }
    @Published var hold = Habit.number("movie.hold", 5) { didSet { Habit.set("movie.hold", hold) } }            // сколько держится слайд без своего времени
    @Published var gap = Habit.number("movie.gap", 1.5) { didSet { Habit.set("movie.gap", gap) } }             // пауза между шагами анимации, которые ждут щелчка
    @Published var told = Habit.flag("movie.told", true) { didSet { Habit.set("movie.told", told) } }           // брать записанные времена и рассказ
    @Published private(set) var share = 0.0
    @Published private(set) var slide = 0
    @Published private(set) var going = false
    @Published private(set) var shot: NSImage?
    @Published private(set) var trouble: String?
    let e: Editor
    let count: Int, hasTold: Bool
    var finished: (() -> Void)?

    // Ролик
    private struct Sound {
        let url: URL, at: Double, from: Double, to: Double, volume: Double, fadeIn: Double, fadeOut: Double, loop: Bool
        var left: Int
        var end: Double? = nil
    }
    private struct Playing {
        let id: String, src: VideoFile.Source, item: Item, plan: FilmPlan, len: Double, from: Double, asset: AVURLAsset, look: Look
        var begin: Double
        var on = true
        var sound: Int? = nil
        var reel: Reel? = nil
        var last: CGImage? = nil
    }
    private var order: [Int] = [], k = 0, t = 0.0, stop = false
    private var writer: AVAssetWriter?, input: AVAssetWriterInput?, glue: AVAssetWriterInputPixelBufferAdaptor?
    private var sounds: [Sound] = [], target: URL?, silent: URL?
    private var phase = Phase.open
    private enum Phase { case open, transit(TransitPlay, Double, Double), show, done }
    private var stage: AnimStage?, base: CGImage?, prior: (page: TransitPlay.Page, image: CGImage?)?, r: Renderer?, films: [Playing] = [], gifs: [Gif.Spot] = []
    private var started = 0.0, event = 0.0, clicks: [Double] = [], limit: Double?, queue: [(String, String)] = [], W = 1920, H = 1080
    private static let fps = 30.0

    init(_ e: Editor) {
        self.e = e
        let l = e.slides
        count = l.filter { !e.deck.isHidden($0) }.count
        hasTold = l.contains { e.isTold($0) }
    }

    func start(_ u: URL) {
        let s = e.slides, z = e.deck.size
        order = s.indices.filter { !e.deck.isHidden(s[$0]) }
        guard !order.isEmpty else { return }
        H = size.rawValue; W = Int((Double(H) * Double(z.width) / Double(z.height)).rounded())
        if W % 2 == 1 { W += 1 }
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("presentation-movie-" + UUID().uuidString + ".mp4")
        let rate = size == .hd ? 5_000_000 : (size == .full ? 10_000_000 : 32_000_000)
        guard let w = try? AVAssetWriter(outputURL: tmp, fileType: .mp4) else { fail(T("Не удалось создать файл видео")); return }
        let i = AVAssetWriterInput(mediaType: .video, outputSettings: [AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: W, AVVideoHeightKey: H,
            AVVideoCompressionPropertiesKey: [AVVideoAverageBitRateKey: rate, AVVideoMaxKeyFrameIntervalKey: 60, AVVideoProfileLevelKey: AVVideoProfileLevelH264HighAutoLevel] as [String: Any]])
        i.expectsMediaDataInRealTime = false
        let g = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: i, sourcePixelBufferAttributes: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA, kCVPixelBufferWidthKey as String: W, kCVPixelBufferHeightKey as String: H, kCVPixelBufferCGImageCompatibilityKey as String: true, kCVPixelBufferCGBitmapContextCompatibilityKey as String: true])
        guard w.canAdd(i) else { fail(T("Не удалось создать файл видео")); return }
        w.add(i)
        guard w.startWriting() else { fail(w.error?.localizedDescription ?? T("Не удалось создать файл видео")); return }
        w.startSession(atSourceTime: .zero)
        writer = w; input = i; glue = g; target = u; silent = tmp
        k = 0; t = 0; stop = false; sounds = []; prior = nil; phase = .open; trouble = nil; share = 0
        going = true
        work()
    }
    func cancel() {
        stop = true
        guard going else { return }
        going = false
        clear()
        writer?.cancelWriting(); writer = nil
        if let u = silent { try? FileManager.default.removeItem(at: u) }
    }
    private func fail(_ s: String) { cancel(); trouble = s }
    private func clear() { stage?.stop(); stage = nil; films = []; gifs = []; r = nil; base = nil }

    /// Работа идёт короткими кусками, чтобы окно отзывалось и показывало ход
    private func work() {
        guard going, !stop else { return }
        let until = CACurrentMediaTime() + 0.05
        while CACurrentMediaTime() < until {
            guard let i = input, i.isReadyForMoreMediaData else { break }
            var more = true
            autoreleasepool { Clock.fixed = 1000 + t; more = tick(); Clock.fixed = nil }
            if !going || stop { return }
            if !more { seal(); return }
        }
        share = min(0.97, (Double(k) + min(0.95, phaseShare)) / Double(max(1, order.count)) * 0.97)
        DispatchQueue.main.async { [weak self] in self?.work() }
    }
    private var phaseShare: Double { if case .show = phase { return min(1, (t - started) / max(1, limit ?? hold)) }; return 0 }

    // MARK: Кадр за кадром

    private func tick() -> Bool {
        switch phase {
        case .open:
            guard k < order.count else { phase = .done; return false }
            open()
            return true
        case .transit(let p, let begin, let dur):
            let q = (t - begin) / dur
            if q >= 1 { settle(); return true }
            if let i = p.still(q, W, H) { put(i) }
            t += 1 / MovieModel.fps
            return true
        case .show: return show()
        case .done: return false
        }
    }
    private func open() {
        let n = order[k], p = e.slides[n], rr = Renderer(Ctx(e.deck, p), number: n + 1)
        rr.fine = 2
        r = rr
        slide = n + 1
        // Живой камеры в ролике нет, а спрятанные звуки не рисуются
        var hollow = Cameo.hush(rr.ctx.slide)
        for it in rr.items() where Cameo.isCameo(it.node) && !Cameo.isTaken(it.node) { hollow.insert(Cameo.id(it.node)) }
        rr.hollow = hollow
        gifs = Gif.on(rr)
        for g in gifs { hollow.insert(g.id) }          // под живой картинкой её первого кадра быть не должно
        base = Renderer.image(e.deck, p, number: n + 1, width: Double(W), scale: 1, hollow: hollow)?.cgImage(forProposedRect: nil, context: nil, hints: nil)
        let l = Anims.list(rr.ctx.slide)
        queue = []
        if !l.isEmpty {
            let s = AnimStage(e.deck, p, number: n + 1, width: Double(W), l, hollow: hollow)
            s.onMedia = { [weak self] c, id in self?.queue.append((c, id)) }
            stage = s
        } else { stage = nil }
        films = []
        let tr = Transit.read(rr.ctx.slide), say = told ? Told.read(rr.ctx.slide) : nil
        clicks = say?.clicks ?? []
        limit = say != nil || told ? tr.after ?? say?.after : nil
        shot = base.map { NSImage(cgImage: $0, size: NSSize(width: 480, height: 480 * CGFloat($0.height) / CGFloat(max(1, $0.width)))) }
        started = t
        if tr.id != "none", let b = scene(), let x = TransitPlay(tr, e.deck, from: prior?.page, to: (part: p, number: n + 1), a: prior?.image, b: b, absent: stage?.unseen ?? []) {
            phase = .transit(x, t, max(0.05, tr.dur))
        } else { settle() }
    }
    private func picture() -> CGImage? { stage.flatMap { $0.isFlat ? nil : $0.compose() } ?? base }

    private func settle() {
        phase = .show
        started = t; event = t
        guard let rr = r else { return }
        stage?.start()
        // Видео, которое ждёт щелчка по себе самому, в ролике играет сразу
        let known = Set(Anims.list(rr.ctx.slide).filter { $0.cls == .media }.map { $0.spid })
        for it in rr.items() { if let s = VideoFile.source(e.deck, rr.ctx.part, it.node), !known.contains(s.id) { queue.append(("playFrom(0)", s.id)) } }
    }
    private func command(_ c: String, _ id: String) {
        guard let rr = r else { return }
        let old = films.firstIndex { $0.id == id }
        if c.hasPrefix("play") || (c == "togglePause" && (old == nil || !films[old!].on)) {
            if let i = old { finish(i); films.remove(at: i) }
            guard let it = rr.items().first(where: { $0.node.at("nvPicPr/cNvPr")?["id"] == id }), let s = VideoFile.source(e.deck, rr.ctx.part, it.node), let u = VideoFile.unpack(s) else { return }
            let a = AVURLAsset(url: u), cut = VideoFile.trim(it.node), q = VideoFile.sound(rr.ctx.slide, id), plan = VideoFile.plan(rr.ctx.slide, it.node), whole = a.duration.seconds
            guard whole.isFinite, whole > 0.05 else { return }
            let len = max(0.05, whole - cut.start - cut.end)
            var no: Int?
            if !q.muted, q.volume > 0.001, !a.tracks(withMediaType: .audio).isEmpty {
                let many = s.sound ? VideoFile.node(rr.ctx.slide, id)?.int("numSld") ?? 1 : 1
                sounds.append(Sound(url: u, at: t, from: cut.start, to: cut.start + len, volume: q.volume, fadeIn: plan.fadeIn, fadeOut: plan.fadeOut, loop: plan.end == .loop, left: many - 1))
                no = sounds.count - 1
            }
            films.append(Playing(id: id, src: s, item: it, plan: plan, len: len, from: cut.start, asset: a, look: Look.read(it.node.at("blipFill/blip"), rr.ctx), begin: t, sound: no, reel: s.sound ? nil : Reel(a, from: cut.start, to: cut.start + len)))
        } else if let i = old, c == "pause" || c == "stop" || c == "togglePause" { finish(i); films[i].on = false }
    }
    private func finish(_ i: Int) { if let n = films[i].sound, sounds[n].end == nil { sounds[n].end = t } }

    private func show() -> Bool {
        guard let rr = r else { return false }
        stage?.pump()
        let now = t - started
        // Щелчки: записанные — в своё время, остальные — после паузы, когда всё успокоилось
        if let s = stage, s.hasNext {
            let calm = !s.busy && !films.contains { $0.on && $0.plan.end != .loop && t < $0.begin + $0.len }
            if !clicks.isEmpty { if now >= clicks[0] { clicks.removeFirst(); s.next(); event = t } } else if calm {
                if event < 0 { event = t }
                if t - event >= gap { s.next(); event = -1 }
            } else { event = -1 }
        }
        while !queue.isEmpty { let q = queue.removeFirst(); command(q.0, q.1) }
        for i in films.indices where films[i].on && t >= films[i].begin + films[i].len {
            if films[i].plan.end == .loop { films[i].begin += films[i].len; if !films[i].src.sound { films[i].reel = Reel(films[i].asset, from: films[i].from, to: films[i].from + films[i].len) } } else { finish(i); films[i].on = false; films[i].reel = nil }
        }
        // Конец слайда
        let lively = stage?.busy == true, playing = films.contains { $0.on && $0.plan.end != .loop && !($0.src.sound && ($0.sound.map { sounds[$0].left > 0 } ?? false)) }
        let rest = stage?.hasNext == true
        if !lively, !playing, !rest, now >= (limit ?? hold) { close(); return true }
        frame(rr)
        // Пока ничего не движется, кадры идут реже
        let moves = stage?.moving == true || !gifs.isEmpty || films.contains { $0.on && $0.reel != nil }
        t += moves ? 1 / MovieModel.fps : 0.2
        return true
    }
    private func close() {
        // Музыка, рассчитанная на несколько слайдов, идёт дальше, остальное замолкает
        for i in films.indices where films[i].on { if let n = films[i].sound, sounds[n].left > 0 { continue }; finish(i) }
        for i in sounds.indices where sounds[i].end == nil && !films.contains(where: { $0.sound == i }) {
            sounds[i].left -= 1
            if sounds[i].left < 1 { sounds[i].end = t }
        }
        let n = order[k]
        prior = (page: (part: e.slides[n], number: n + 1), image: scene() ?? base)
        clear()
        k += 1
        phase = .open
    }

    /// Слайд вместе с играющими видео и живыми картинками
    private func scene() -> CGImage? {
        guard let rr = r, let p = picture() else { return nil }
        let live = films.indices.filter { !films[$0].src.sound }
        guard !live.isEmpty || !gifs.isEmpty else { return p }
        let z = e.deck.size, full = CGRect(origin: .zero, size: z)
        for i in live where films[i].on { if let q = films[i].reel?.frame(films[i].from + t - films[i].begin) { films[i].last = films[i].look.isNeutral ? q : dressed(q, films[i].look) } }
        return Renderer.bitmap(full, Double(W) / Double(z.width)) { cg in
            cg.saveGState(); cg.translateBy(x: 0, y: z.height); cg.scaleBy(x: 1, y: -1); cg.draw(p, in: full); cg.restoreGState()
            for g in gifs { rr.replacement = g.gif.frame(t - started); rr.draw(cg, g.item) }
            for i in live {
                let f = films[i]
                guard let q = f.last, f.on || f.plan.end == .stay, stage?.hides(f.id) != true else { continue }
                if f.plan.full {
                    if !f.on { continue }
                    cg.setFillColor(NSColor.black.cgColor); cg.fill(full)
                    let k = min(z.width / CGFloat(q.width), z.height / CGFloat(q.height)), w = CGFloat(q.width) * k, h = CGFloat(q.height) * k
                    cg.saveGState(); cg.translateBy(x: (z.width - w) / 2, y: (z.height + h) / 2); cg.scaleBy(x: 1, y: -1); cg.draw(q, in: CGRect(x: 0, y: 0, width: w, height: h)); cg.restoreGState()
                } else { rr.replacement = q; rr.shadeless = true; rr.draw(cg, f.item); rr.shadeless = false }      // тень уже есть под заставкой
            }
            rr.replacement = nil
        }
    }
    private let machine = CIContext()
    private func dressed(_ i: CGImage, _ l: Look) -> CGImage { let c = CIImage(cgImage: i); return machine.createCGImage(l.paint(c), from: c.extent) ?? i }
    private func frame(_ rr: Renderer) { if let i = scene() { put(i) } }

    private func put(_ i: CGImage) {
        guard let g = glue, let pool = g.pixelBufferPool else { return }
        var b: CVPixelBuffer?
        CVPixelBufferPoolCreatePixelBuffer(nil, pool, &b)
        guard let p = b else { return }
        CVPixelBufferLockBaseAddress(p, [])
        if let c = CGContext(data: CVPixelBufferGetBaseAddress(p), width: W, height: H, bitsPerComponent: 8, bytesPerRow: CVPixelBufferGetBytesPerRow(p), space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue) {
            c.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1)); c.fill(CGRect(x: 0, y: 0, width: W, height: H))
            c.interpolationQuality = .high
            c.draw(i, in: CGRect(x: 0, y: 0, width: W, height: H))
        }
        CVPixelBufferUnlockBaseAddress(p, [])
        if !g.append(p, withPresentationTime: CMTime(seconds: t, preferredTimescale: 6000)) { fail(writer?.error?.localizedDescription ?? T("Не удалось создать файл видео")) }
    }

    // MARK: Звук и готовый файл

    private func seal() {
        guard let w = writer, let i = input else { return }
        let end = t
        for n in sounds.indices where sounds[n].end == nil { sounds[n].end = end }
        i.markAsFinished()
        w.endSession(atSourceTime: CMTime(seconds: end, preferredTimescale: 6000))
        share = 0.98
        w.finishWriting { [weak self] in DispatchQueue.main.async { guard let s = self, s.going else { return }; if w.status == .completed { s.mix(end) } else { s.fail(w.error?.localizedDescription ?? T("Не удалось создать файл видео")) } } }
    }
    private func mix(_ end: Double) {
        guard let film = silent, let out = target else { return }
        func ready(_ u: URL) {
            do {
                if FileManager.default.fileExists(atPath: out.path) { _ = try FileManager.default.replaceItemAt(out, withItemAt: u) } else { try FileManager.default.moveItem(at: u, to: out) }
                share = 1; going = false; writer = nil
                finished?()
            } catch { fail(error.localizedDescription) }
        }
        let c = AVMutableComposition(), m = AVMutableAudioMix()
        var params: [AVMutableAudioMixInputParameters] = [], keep: [AVURLAsset] = []
        func time(_ s: Double) -> CMTime { CMTime(seconds: s, preferredTimescale: 6000) }
        for s in sounds {
            let asset = AVURLAsset(url: s.url)
            keep.append(asset)
            guard let stop = s.end, stop - s.at > 0.03, let a = asset.tracks(withMediaType: .audio).first, let tr = c.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid) else { continue }
            var at = s.at
            repeat {
                let len = min(s.to - s.from, stop - at)
                if len < 0.02 { break }
                try? tr.insertTimeRange(CMTimeRange(start: time(s.from), duration: time(len)), of: a, at: time(at))
                at += s.to - s.from
            } while s.loop && at < stop
            let p = AVMutableAudioMixInputParameters(track: tr), last = min(stop, s.loop ? stop : s.at + s.to - s.from)
            p.setVolume(Float(s.volume), at: time(s.at))
            if s.fadeIn > 0.05, s.at + s.fadeIn < last { p.setVolumeRamp(fromStartVolume: 0, toEndVolume: Float(s.volume), timeRange: CMTimeRange(start: time(s.at), duration: time(s.fadeIn))) }
            if s.fadeOut > 0.05, last - s.fadeOut > s.at + s.fadeIn { p.setVolumeRamp(fromStartVolume: Float(s.volume), toEndVolume: 0, timeRange: CMTimeRange(start: time(last - s.fadeOut), duration: time(s.fadeOut))) }
            params.append(p)
        }
        guard !params.isEmpty else { ready(film); return }
        m.inputParameters = params
        let dir = FileManager.default.temporaryDirectory, voice = dir.appendingPathComponent("presentation-sound-" + UUID().uuidString + ".m4a"), whole = dir.appendingPathComponent("presentation-whole-" + UUID().uuidString + ".mp4")
        guard let x = AVAssetExportSession(asset: c, presetName: AVAssetExportPresetAppleM4A) else { ready(film); return }
        x.outputURL = voice; x.outputFileType = .m4a; x.audioMix = m
        x.exportAsynchronously { [weak self] in DispatchQueue.main.async {
            guard let s = self, s.going else { return }
            _ = keep
            guard x.status == .completed else { s.fail(x.error?.localizedDescription ?? T("Не удалось добавить звук")); return }
            // Готовые картинка и звук складываются в один файл без нового сжатия
            let all = AVMutableComposition(), v = AVURLAsset(url: film), a = AVURLAsset(url: voice)
            guard let vt = v.tracks(withMediaType: .video).first, let at = a.tracks(withMediaType: .audio).first,
                  let cv = all.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid), let ca = all.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid),
                  (try? cv.insertTimeRange(CMTimeRange(start: .zero, duration: v.duration), of: vt, at: .zero)) != nil,
                  (try? ca.insertTimeRange(CMTimeRange(start: .zero, duration: CMTimeMinimum(a.duration, v.duration)), of: at, at: .zero)) != nil,
                  let y = AVAssetExportSession(asset: all, presetName: AVAssetExportPresetPassthrough) else { s.fail(T("Не удалось добавить звук")); return }
            y.outputURL = whole; y.outputFileType = .mp4; y.shouldOptimizeForNetworkUse = true
            y.exportAsynchronously { DispatchQueue.main.async {
                guard s.going else { return }
                try? FileManager.default.removeItem(at: voice)
                if y.status == .completed { try? FileManager.default.removeItem(at: film); ready(whole) } else { s.fail(y.error?.localizedDescription ?? T("Не удалось добавить звук")) }
            } }
        } }
    }
}

struct MovieView: View {
    @ObservedObject var m: MovieModel
    let go: () -> Void, cancel: () -> Void
    private func row<C: View>(_ icon: String, _ t: String, _ c: Color, @ViewBuilder _ v: () -> C) -> some View {
        HStack(spacing: 10) { Sym(icon).foregroundColor(c).frame(width: 22); Text(T(t)).font(.system(size: 12.5)); Spacer(); v() }.padding(.horizontal, 12).frame(height: 38).background(RoundedRectangle(cornerRadius: 8).fill(Theme.card)).overlay(RoundedRectangle(cornerRadius: 8).stroke(Theme.line, lineWidth: 0.75))
    }
    private func seconds(_ v: Double) -> String { String(format: "%.1f", v).replacingOccurrences(of: ".", with: Loc.english ? "." : ",") + " " + T("с") }
    private var status: String {
        if m.share > 0.975 { return T("Добавляется звук…") }
        return Tf("Слайд %@", String(m.slide)) + " · " + String(Int(m.share * 100)) + "%"
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) { Sym("film.stack.fill").font(.system(size: 20)).foregroundColor(Tint.pink); Text(T("Сохранить показ как видео")).font(.system(size: 15, weight: .bold)) }
            if m.going {
                Spacer(minLength: 0)
                Group { if let i = m.shot { Image(nsImage: i).resizable().aspectRatio(contentMode: .fit) } else { Color.black } }.frame(height: 190).frame(maxWidth: .infinity).clipShape(RoundedRectangle(cornerRadius: 8))
                ProgressView(value: m.share).tint(Tint.pink)
                Text(status).font(.system(size: 12)).foregroundColor(.secondary)
                Spacer(minLength: 0)
            } else {
                row("4k.tv.fill", "Качество", Tint.pink) { Picker("", selection: $m.size) { ForEach(MovieModel.Size.allCases, id: \.self) { Text($0.title).tag($0) } }.pickerStyle(.segmented).labelsHidden().frame(width: 200) }
                row("timer", "Показывать каждый слайд", Tint.steel) { Slider(value: $m.hold, in: 1...30, step: 0.5).frame(width: 150); Text(seconds(m.hold)).font(.system(size: 12)).monospacedDigit().frame(width: 48, alignment: .trailing) }
                row("cursorarrow.click.2", "Пауза между шагами анимации", Tint.violet) { Slider(value: $m.gap, in: 0.5...10, step: 0.5).frame(width: 150); Text(seconds(m.gap)).font(.system(size: 12)).monospacedDigit().frame(width: 48, alignment: .trailing) }
                row("record.circle", m.hasTold ? "Записанный рассказ и время слайдов" : "Время, заданное у слайдов", Tint.red) { Toggle("", isOn: $m.told).toggleStyle(.switch).labelsHidden() }
                Text(T("В видео попадут переходы, анимация, звук и видео со слайдов. Скрытые слайды пропускаются.")).font(.system(size: 11.5)).foregroundColor(.secondary).fixedSize(horizontal: false, vertical: true)
                if let x = m.trouble { Label(x, systemImage: "exclamationmark.triangle.fill").font(.system(size: 11.5)).foregroundColor(Tint.red) }
                Spacer(minLength: 0)
            }
            HStack {
                Spacer()
                Button(T(m.going ? "Остановить" : "Отмена"), action: cancel).keyboardShortcut(.cancelAction)
                if !m.going { Button(T("Сохранить…"), action: go).keyboardShortcut(.defaultAction).disabled(m.count == 0) }
            }
        }.padding(18).frame(width: 500, height: 380).background(Theme.bar)
    }
}

extension Editor {
    private var title: String { document?.fileURL?.deletingPathExtension().lastPathComponent ?? T("Презентация") }

    func exportMovie() {
        document?.finishInput()
        setMaster(false)
        guard let win = canvas?.window else { return }
        canvas?.films.film?.pause()
        let m = MovieModel(self), w = Editor.dialog(500, 380)
        func close() { win.endSheet(w); DispatchQueue.main.async { w.contentView = nil } }
        w.contentView = NSHostingView(rootView: MovieView(m: m, go: { [weak self] in
            let p = NSSavePanel()
            p.allowedContentTypes = [.mpeg4Movie]
            p.nameFieldStringValue = (self?.title ?? "") + ".mp4"
            guard p.runModal() == .OK, let u = p.url else { return }
            m.finished = { close(); NSWorkspace.shared.activateFileViewerSelecting([u]) }
            m.start(u)
        }, cancel: { let was = m.going; m.cancel(); if !was { close() } }))
        win.beginSheet(w)
    }

    /// Каждый слайд — отдельным файлом в новой папке
    func exportImages() {
        document?.finishInput()
        setMaster(false)
        let o = NSOpenPanel(), kind = NSPopUpButton(frame: NSRect(x: 0, y: 0, width: 220, height: 26)), wide = NSPopUpButton(frame: NSRect(x: 0, y: 0, width: 220, height: 26))
        o.canChooseDirectories = true; o.canChooseFiles = false; o.canCreateDirectories = true
        o.prompt = T("Сохранить"); o.message = T("Где создать папку с картинками слайдов")
        kind.addItems(withTitles: ["PNG", "JPEG"]); wide.addItems(withTitles: ["1920", "2560", "3840"])
        kind.selectItem(at: min(1, Int(Habit.number("images.kind", 0)))); wide.selectItem(at: min(2, Int(Habit.number("images.wide", 0))))
        let row = NSStackView(views: [NSTextField(labelWithString: T("Формат")), kind, NSTextField(labelWithString: T("Ширина, точек")), wide])
        row.edgeInsets = NSEdgeInsets(top: 10, left: 16, bottom: 10, right: 16)
        o.accessoryView = row; o.isAccessoryViewDisclosed = true
        guard o.runModal() == .OK, let u = o.url else { return }
        Habit.set("images.kind", Double(kind.indexOfSelectedItem)); Habit.set("images.wide", Double(wide.indexOfSelectedItem))
        let jpg = kind.indexOfSelectedItem == 1, width = Double(wide.titleOfSelectedItem ?? "1920") ?? 1920, l = slides, some = l.indices.filter { !deck.isHidden(l[$0]) }
        var dir = u.appendingPathComponent(title), n = 2
        while FileManager.default.fileExists(atPath: dir.path) { dir = u.appendingPathComponent(title + " \(n)"); n += 1 }
        do {
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            for i in some {
                try autoreleasepool { () throws -> Void in
                    guard let c = Renderer.image(deck, l[i], number: i + 1, width: width, scale: 1)?.cgImage(forProposedRect: nil, context: nil, hints: nil),
                          let d = NSBitmapImageRep(cgImage: c).representation(using: jpg ? .jpeg : .png, properties: jpg ? [.compressionFactor: 0.92] : [:]) else { throw PptxError(T("Не удалось создать картинку")) }
                    try d.write(to: dir.appendingPathComponent(T("Слайд") + String(format: " %02d.", i + 1) + (jpg ? "jpg" : "png")), options: .atomic)
                }
            }
            NSWorkspace.shared.activateFileViewerSelecting([dir])
        } catch { NSAlert(error: error).runModal() }
    }
}
