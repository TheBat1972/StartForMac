// Миниатюры клипов на монтажном столе: кадры видео, форма звука, картинки. Считаются в фоне и запоминаются.
import Foundation
import AppKit
import SwiftUI
import ImageIO

final class MontageThumbs: ObservableObject {
    static let shared = MontageThumbs()

    @Published private(set) var version = 0
    private(set) var frames: [String: [NSImage?]] = [:]      // путь → кадры, равномерно по всей длительности файла
    private(set) var waves: [String: [Float]] = [:]          // путь → размах звука по 20 мс (0…1)
    static let waveRate = 50.0

    private var askedVideo: [String: Double] = [:]
    private var askedImage = Set<String>()
    private var askedAudio = Set<String>()
    private var startedVideo = Set<String>()
    private var startedImage = Set<String>()
    private var startedAudio = Set<String>()
    // кадры и звук считаются параллельно и независимо друг от друга; готовое хранится на диске
    private let frameOps: OperationQueue = { let q = OperationQueue(); q.maxConcurrentOperationCount = 3; q.qualityOfService = .utility; return q }()
    private let waveOps: OperationQueue = { let q = OperationQueue(); q.maxConcurrentOperationCount = 2; q.qualityOfService = .utility; return q }()
    private let imageQueue = DispatchQueue(label: "montage.thumbs.img", qos: .utility)

    private init() {
        NotificationCenter.default.addObserver(forName: .toolsReady, object: nil, queue: .main) { [weak self] _ in self?.kick() }
    }

    func ensure(_ c: MClip) {
        guard !c.path.isEmpty else { return }
        switch c.kind {
        case .video:
            askedVideo[c.path] = max(0.1, c.srcDuration)
            if c.hasAudio { askedAudio.insert(c.path) }      // форма звука нужна для индикатора уровня
        case .image: askedImage.insert(c.path)
        case .audio: askedAudio.insert(c.path)
        case .title: return
        }
        kick()
    }

    private func kick() {
        for (p, d) in askedVideo where !startedVideo.contains(p) { startVideo(p, d) }
        for p in askedImage where !startedImage.contains(p) { startImage(p) }
        for p in askedAudio where !startedAudio.contains(p) { startAudio(p) }
    }

    /// Файл снова доступен: забыть неудачные попытки и посчитать миниатюры заново
    func retry(_ path: String) {
        startedVideo.remove(path); startedImage.remove(path); startedAudio.remove(path)
        frames[path] = nil
        waves[path] = nil
        bump()
        kick()
    }

    /// Посчитать заново всё, что не получилось (например, пока не было доступа к файлу)
    func retryFailed() {
        var bad = Set<String>()
        for p in startedVideo where (frames[p] ?? []).allSatisfy({ $0 == nil }) { bad.insert(p) }
        for p in startedAudio where (waves[p] ?? []).isEmpty { bad.insert(p) }
        for p in bad where FileManager.default.isReadableFile(atPath: p) { retry(p) }
    }

    private func bump() { version &+= 1 }

    // MARK: диск

    private static var cacheDir: URL {
        let u = ToolsManager.supportDir.appendingPathComponent("Montage/thumbs", isDirectory: true)
        try? FileManager.default.createDirectory(at: u, withIntermediateDirectories: true)
        return u
    }

    /// Устойчивое имя для файла: путь, размер и время изменения (при смене файла кеш не используется)
    private static func stableKey(_ path: String) -> String? {
        guard let a = try? FileManager.default.attributesOfItem(atPath: path) else { return nil }
        let size = (a[.size] as? NSNumber)?.uint64Value ?? 0
        let mt = (a[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0
        var h: UInt64 = 14695981039346656037
        for b in "\(path)|\(size)|\(Int(mt))".utf8 { h = (h ^ UInt64(b)) &* 1099511628211 }
        return String(h, radix: 16)
    }

    // MARK: картинки

    private func startImage(_ path: String) {
        startedImage.insert(path)
        imageQueue.async {
            var img: NSImage?
            if let src = CGImageSourceCreateWithURL(URL(fileURLWithPath: path) as CFURL, nil) {
                let opts: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true,
                                             kCGImageSourceCreateThumbnailWithTransform: true,
                                             kCGImageSourceThumbnailMaxPixelSize: 200]
                if let cg = CGImageSourceCreateThumbnailAtIndex(src, 0, opts as CFDictionary) {
                    img = NSImage(cgImage: cg, size: NSSize(width: cg.width, height: cg.height))
                }
            }
            DispatchQueue.main.async {
                if let i = img { self.frames[path] = [i]; self.bump() }
            }
        }
    }

    // MARK: кадры видео

    private func startVideo(_ path: String, _ dur: Double) {
        guard let tools = ToolsManager.shared.tools else { return }
        startedVideo.insert(path)
        let k = max(6, min(80, Int(dur / 2)))
        frames[path] = Array(repeating: nil, count: k)
        // сначала редкие кадры, потом всё чаще — картинка появляется сразу вся и уточняется
        var order: [Int] = []
        var seen = Set<Int>()
        for step in [16, 8, 4, 2, 1] {
            for i in stride(from: 0, to: k, by: step) where !seen.contains(i) { seen.insert(i); order.append(i) }
        }
        let ffmpeg = tools.ffmpeg
        let key = Self.stableKey(path)
        frameOps.addOperation {
            let dir = key.map { Self.cacheDir.appendingPathComponent("\($0)-\(k)", isDirectory: true) }
            if let d = dir { try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true) }
            // 1) то, что уже есть на диске
            var have: [Int: NSImage] = [:]
            if let d = dir {
                for i in 0..<k {
                    if let data = try? Data(contentsOf: d.appendingPathComponent("\(i).jpg")), let im = NSImage(data: data) { have[i] = im }
                }
            }
            if !have.isEmpty {
                DispatchQueue.main.async {
                    guard var arr = self.frames[path] else { return }
                    for (i, im) in have where i < arr.count { arr[i] = im }
                    self.frames[path] = arr
                    self.bump()
                }
            }
            // 2) недостающее
            var n = 0
            for i in order where have[i] == nil {
                let t = (Double(i) + 0.5) / Double(k) * dur
                guard let data = Self.grabFrame(ffmpeg, path, t), let im = NSImage(data: data) else { continue }
                if let d = dir { try? data.write(to: d.appendingPathComponent("\(i).jpg")) }
                n += 1
                DispatchQueue.main.async {
                    guard var arr = self.frames[path], i < arr.count else { return }
                    arr[i] = im
                    self.frames[path] = arr
                    if n % 3 == 0 { self.bump() }
                }
            }
            DispatchQueue.main.async { self.bump() }
        }
    }

    private static func grabFrame(_ ffmpeg: URL, _ path: String, _ t: Double) -> Data? {
        let p = Process()
        p.executableURL = ffmpeg
        p.arguments = ["-v", "error", "-ss", String(format: "%.3f", t), "-i", path, "-frames:v", "1",
                       "-vf", "scale=-2:80", "-pix_fmt", "yuvj420p", "-f", "image2pipe", "-c:v", "mjpeg", "-q:v", "5", "-"]
        let out = Pipe()
        p.standardOutput = out
        p.standardError = FileHandle.nullDevice
        do { try p.run() } catch { return nil }
        let data = out.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        return data.isEmpty ? nil : data
    }

    // MARK: форма звука

    private func startAudio(_ path: String) {
        guard let tools = ToolsManager.shared.tools else { return }
        startedAudio.insert(path)
        let ffmpeg = tools.ffmpeg
        let key = Self.stableKey(path)
        waveOps.addOperation {
            let file = key.map { Self.cacheDir.appendingPathComponent("\($0).wave") }
            if let f = file, let data = try? Data(contentsOf: f), data.count >= 4 {
                let arr: [Float] = data.withUnsafeBytes { Array($0.bindMemory(to: Float.self)) }
                DispatchQueue.main.async { self.waves[path] = arr; self.bump() }
                return
            }
            let p = Process()
            p.executableURL = ffmpeg
            p.arguments = ["-v", "error", "-i", path, "-vn", "-ac", "1", "-ar", "2000", "-f", "s16le", "-"]
            let out = Pipe()
            p.standardOutput = out
            p.standardError = FileHandle.nullDevice
            var peaks: [Float] = []
            if (try? p.run()) != nil {
                setpriority(PRIO_PROCESS, id_t(p.processIdentifier), 15)
                let data = out.fileHandleForReading.readDataToEndOfFile()
                p.waitUntilExit()
                let per = Int(2000 / MontageThumbs.waveRate)          // отсчётов в одной полоске
                data.withUnsafeBytes { raw in
                    let s = raw.bindMemory(to: Int16.self)
                    var i = 0
                    while i < s.count {
                        var m: Int32 = 0
                        let e = min(s.count, i + per)
                        for j in i..<e { m = max(m, abs(Int32(s[j]))) }
                        peaks.append(Float(Double(m) / 32768).squareRoot())    // корень — чтобы тихое тоже было видно
                        i = e
                    }
                }
            }
            if let f = file, !peaks.isEmpty { try? peaks.withUnsafeBytes { Data($0) }.write(to: f) }
            DispatchQueue.main.async {
                self.waves[path] = peaks
                self.bump()
            }
        }
    }
}

/// Цвет по имени, которое понимает ffmpeg (или 0xRRGGBB)
func mtNamedColor(_ name: String) -> Color {
    if name.hasPrefix("0x"), let v = UInt32(name.dropFirst(2), radix: 16) {
        return Color(red: Double((v >> 16) & 255) / 255, green: Double((v >> 8) & 255) / 255, blue: Double(v & 255) / 255)
    }
    switch name {
    case "white": return .white
    case "black": return .black
    case "gray": return .gray
    case "red": return .red
    case "orange": return .orange
    case "yellow": return .yellow
    case "lime": return Color(red: 0.2, green: 0.9, blue: 0.2)
    case "green": return Color(red: 0, green: 0.5, blue: 0)
    case "cyan": return .cyan
    case "blue": return .blue
    case "navy": return Color(red: 0, green: 0, blue: 0.5)
    case "purple": return .purple
    case "magenta": return Color(red: 1, green: 0, blue: 1)
    case "pink": return .pink
    case "brown": return .brown
    case "gold": return Color(red: 1, green: 0.84, blue: 0)
    default: return .white
    }
}

/// Лицо клипа на дорожке: кадры для видео и картинок, форма звука для звука
/// Лицо клипа (кадры или волна). Длинный клип рисуется кусками не шире 1500 пикселей: слишком широкий Canvas
/// перестаёт рисоваться, и при большом масштабе превью пропадало
struct MClipFace: View {
    let clip: MClip
    let width: CGFloat
    private let seg: CGFloat = 1500

    var body: some View {
        let n = max(1, Int(ceil(width / seg)))
        HStack(spacing: 0) {
            ForEach(0..<n, id: \.self) { i in
                MClipFaceSeg(clip: clip, x0: CGFloat(i) * seg, totalW: width)
                    .frame(width: min(seg, width - CGFloat(i) * seg))
            }
        }
        .frame(width: width, alignment: .leading)
    }
}

struct MClipFaceSeg: View {
    let clip: MClip
    let x0: CGFloat          // где этот кусок начинается в клипе
    let totalW: CGFloat      // полная ширина клипа
    @ObservedObject private var th = MontageThumbs.shared

    var body: some View {
        Canvas { ctx, size in
            switch clip.kind {
            case .video, .image: drawFrames(ctx, size)
            case .audio: drawWave(ctx, size)
            case .title: break
            }
        }
        .allowsHitTesting(false)
        .onAppear { th.ensure(clip) }
        .onChange(of: clip.path) { _ in th.ensure(clip) }
    }

    private func drawFrames(_ ctx: GraphicsContext, _ size: CGSize) {
        guard let arr = th.frames[clip.path], !arr.isEmpty, let any = arr.compactMap({ $0 }).first else { return }
        let h = size.height
        let tw = max(16, h * any.size.width / max(1, any.size.height))
        let dur = max(0.1, clip.srcDuration)
        let k = arr.count
        let first = Int(floor(x0 / tw))
        let last = Int(ceil((x0 + size.width) / tw))
        for i in first..<max(first, last) {
            let x = CGFloat(i) * tw            // положение плитки в клипе
            var idx = 0
            if clip.kind == .video && k > 1 {
                let frac = min(1, Double((x + tw / 2) / max(1, totalW)))
                let t = clip.freeze == true ? (clip.freezeAt ?? clip.inPoint) : clip.isRev ? clip.outPoint - frac * (clip.outPoint - clip.inPoint) : clip.inPoint + frac * (clip.outPoint - clip.inPoint)
                idx = min(k - 1, max(0, Int((t / dur * Double(k)).rounded(.down))))
            }
            var img: NSImage?
            for d in 0..<k {                                  // ближайший уже готовый кадр
                if idx - d >= 0, let f = arr[idx - d] { img = f; break }
                if idx + d < k, let f = arr[idx + d] { img = f; break }
            }
            if let im = img { ctx.draw(Image(nsImage: im), in: CGRect(x: x - x0, y: 0, width: tw, height: h)) }
        }
    }

    private func drawWave(_ ctx: GraphicsContext, _ size: CGSize) {
        guard let p = th.waves[clip.path], !p.isEmpty, clip.outPoint > clip.inPoint else { return }
        let mid = size.height / 2
        let step: CGFloat = 2
        let range = clip.outPoint - clip.inPoint
        var path = Path()
        var x: CGFloat = 0
        while x < size.width {
            let gx = x0 + x
            var t0 = clip.inPoint + Double(gx / max(1, totalW)) * range
            var t1 = clip.inPoint + Double(min(totalW, gx + step) / max(1, totalW)) * range
            if clip.isRev {           // развёрнутый клип: волна идёт справа налево
                t0 = clip.outPoint - Double(gx / max(1, totalW)) * range
                t1 = clip.outPoint - Double(min(totalW, gx + step) / max(1, totalW)) * range
                swap(&t0, &t1)
            }
            let a = max(0, min(p.count - 1, Int(t0 * MontageThumbs.waveRate)))
            let b = min(p.count - 1, max(a, Int(t1 * MontageThumbs.waveRate)))
            var mx: Float = 0
            if a <= b { for j in a...b { mx = max(mx, p[j]) } }
            let hh = max(0.8, CGFloat(mx) * (size.height - 4) / 2)
            path.addRect(CGRect(x: x, y: mid - hh, width: step - 0.6, height: hh * 2))
            x += step
        }
        ctx.fill(path, with: .color(Color.white.opacity(0.85)))
    }
}
