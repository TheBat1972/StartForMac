// Миниатюры клипов на монтажном столе: кадры видео, форма звука, картинки. Считаются в фоне и запоминаются.
import Foundation
import AppKit
import SwiftUI
import ImageIO
import AVFoundation
import UniformTypeIdentifiers

final class MontageThumbs: ObservableObject {
    static let shared = MontageThumbs()

    @Published private(set) var version = 0
    private(set) var frames: [String: [NSImage?]] = [:]      // путь → кадры, равномерно по всей длительности файла
    private(set) var waves: [String: [Float]] = [:]          // путь → размах звука по 1 мс (0…1)
    private(set) var waveMips: [String: [[Float]]] = [:]     // уровни покрупнее: каждый в 8 раз реже предыдущего (пирамида): при мелком масштабе читается не весь файл

    private static func mips(_ base: [Float]) -> [[Float]] {
        var out: [[Float]] = []
        var cur = base
        while cur.count >= 64 {
            var next = [Float](); next.reserveCapacity(cur.count / 8 + 1)
            var i = 0
            while i < cur.count { var m: Float = 0; for j in i..<min(cur.count, i + 8) { m = max(m, cur[j]) }; next.append(m); i += 8 }
            out.append(next); cur = next
        }
        return out
    }

    /// Размах звука файла на отрезке [t0, t1] (секунды файла): берётся тот уровень пирамиды, где в отрезке около одной полоски
    func wavePeak(_ path: String, _ t0: Double, _ t1: Double) -> Float {
        guard let base = waves[path], !base.isEmpty else { return 0 }
        let bins = max(1.0, (t1 - t0) * Self.waveRate)
        var level = 0
        var f = 1.0
        let mips = waveMips[path] ?? []
        while level < mips.count && f * 8 <= bins { f *= 8; level += 1 }
        let arr = level == 0 ? base : mips[level - 1]
        let rate = Self.waveRate / f
        let a = max(0, min(arr.count - 1, Int(t0 * rate)))
        let b = min(arr.count - 1, max(a, Int(t1 * rate)))
        var m: Float = 0
        for j in a...b { m = max(m, arr[j]) }
        return m
    }
    /// Поправка нормализации, дБ: пик звука файла на отрезке [t0, t1] — до −1 дБ (от −20 до +30); nil — волна ещё не посчитана
    func normGainDB(_ path: String, _ t0: Double, _ t1: Double) -> Double? {
        guard let w = waves[path], !w.isEmpty, t1 > t0 else { return nil }
        let pk = Double(wavePeak(path, t0, t1))
        let amp = max(pk * pk, 1e-5)          // в волне хранится корень размаха
        return min(30, max(-20, -1 - 20 * log10(amp)))
    }
    static let waveRate = 1000.0      // полосок формы звука в секунду (по 1 мс): при самом крупном масштабе волна читается до отсчётов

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

    /// Дисковый кеш не растёт без границы: старше всего удаляются папки точных кадров, пока не останется меньше 1 ГБ
    private static func pruneCache() {
        DispatchQueue.global(qos: .background).async {
            let fm = FileManager.default
            guard let dirs = try? fm.contentsOfDirectory(at: cacheDir, includingPropertiesForKeys: [.contentModificationDateKey], options: []) else { return }
            var items: [(URL, Date, Int)] = []
            for d in dirs where d.lastPathComponent.hasPrefix("x-") {
                var size = 0
                if let en = fm.enumerator(at: d, includingPropertiesForKeys: [.fileSizeKey]) {
                    for case let f as URL in en { size += (try? f.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0 }
                }
                let mt = (try? d.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
                items.append((d, mt, size))
            }
            var total = items.reduce(0) { $0 + $1.2 }
            let limit = 1_000_000_000
            guard total > limit else { return }
            for it in items.sorted(by: { $0.1 < $1.1 }) where total > limit * 8 / 10 { try? fm.removeItem(at: it.0); total -= it.2 }
        }
    }

    private init() {
        Self.pruneCache()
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

    // MARK: быстрый значок для библиотеки
    // Значок файла появляется сразу, как файл показан в библиотеке: не ждёт ни разбора файла, ни общей очереди кадров (она идёт по роликам по очереди,
    // и значки последних файлов приходили с большим опозданием). Кадр берёт системный декодер, а если он не справился — ffmpeg; готовое лежит на диске

    private var quickPosters: [String: NSImage] = [:]       // только главный поток
    private var quickAsked = Set<String>()                  // только главный поток
    private let quickOps: OperationQueue = { let q = OperationQueue(); q.maxConcurrentOperationCount = 4; q.qualityOfService = .userInitiated; return q }()

    func ensureQuickPoster(_ path: String) {
        guard !path.isEmpty, quickPosters[path] == nil, !quickAsked.contains(path) else { return }
        quickAsked.insert(path)
        let key = Self.stableKey(path)
        quickOps.addOperation { [weak self] in
            let file = key.map { Self.cacheDir.appendingPathComponent("p-\($0).jpg") }
            var img: NSImage?
            if let f = file, let data = try? Data(contentsOf: f) { img = NSImage(data: data) }
            if img == nil {
                img = Self.quickFrame(path)
                if let im = img, let f = file, let tiff = im.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff),
                   let jpg = rep.representation(using: .jpeg, properties: [.compressionFactor: 0.8]) {
                    try? FileManager.default.createDirectory(at: Self.cacheDir, withIntermediateDirectories: true)
                    try? jpg.write(to: f)
                }
            }
            DispatchQueue.main.async {
                guard let self = self else { return }
                if let im = img { self.quickPosters[path] = im; self.bump() }
                else { self.quickAsked.remove(path) }          // не вышло (например, нет доступа к файлу): в следующий раз попробуем снова
            }
        }
    }

    private static func quickFrame(_ path: String) -> NSImage? {
        let url = URL(fileURLWithPath: path)
        // картинка: миниатюра из самого файла
        if UTType(filenameExtension: url.pathExtension.lowercased())?.conforms(to: .image) == true,
           let src = CGImageSourceCreateWithURL(url as CFURL, nil) {
            let opts: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true,
                                         kCGImageSourceCreateThumbnailWithTransform: true,
                                         kCGImageSourceThumbnailMaxPixelSize: 240]
            if let cg = CGImageSourceCreateThumbnailAtIndex(src, 0, opts as CFDictionary) {
                return NSImage(cgImage: cg, size: NSSize(width: cg.width, height: cg.height))
            }
        }
        // видео: кадр из первой четверти ролика (первые кадры часто чёрные)
        let asset = AVURLAsset(url: url)
        var d = asset.duration.seconds
        if !d.isFinite || d <= 0 { d = 4 }
        let g = AVAssetImageGenerator(asset: asset)
        g.appliesPreferredTrackTransform = true
        g.maximumSize = CGSize(width: 320, height: 240)
        g.requestedTimeToleranceBefore = CMTime(seconds: 1, preferredTimescale: 600)
        g.requestedTimeToleranceAfter = CMTime(seconds: 1, preferredTimescale: 600)
        if let cg = try? g.copyCGImage(at: CMTime(seconds: d * 0.25, preferredTimescale: 600), actualTime: nil) {
            return NSImage(cgImage: cg, size: NSSize(width: cg.width, height: cg.height))
        }
        // системный декодер не читает кодек (например, AV1 или MKV): ffmpeg
        if let ff = ToolsManager.shared.tools?.ffmpeg {
            let p = Process()
            p.executableURL = ff
            p.arguments = ["-v", "error", "-ss", String(format: "%.3f", d * 0.25), "-i", path, "-frames:v", "1",
                           "-vf", "scale=-2:240", "-pix_fmt", "yuvj420p", "-f", "image2pipe", "-c:v", "mjpeg", "-q:v", "4", "-"]
            let out = Pipe()
            p.standardOutput = out; p.standardError = FileHandle.nullDevice
            if (try? p.run()) != nil {
                let data = out.fileHandleForReading.readDataToEndOfFile()
                p.waitUntilExit()
                if !data.isEmpty { return NSImage(data: data) }
            }
        }
        return nil
    }

    /// Файл библиотеки: заказать кадры для превью-значка (видео — после того как известна длительность)
    func ensureMedia(_ x: MMedia) {
        guard !x.path.isEmpty else { return }
        if x.isImage { askedImage.insert(x.path) }
        else if x.hasVideo { guard x.probed, x.duration > 0 else { return }; if askedVideo[x.path] == nil { askedVideo[x.path] = max(0.1, x.duration) } }
        else { return }                                                      // у звука превью — значок
        kick()
    }

    /// Кадр для значка в библиотеке: из первой четверти ролика (первые кадры часто чёрные) или готовый, какой есть
    func poster(_ path: String) -> NSImage? {
        if let q = quickPosters[path] { return q }
        guard let a = frames[path], !a.isEmpty else { return nil }
        let i = min(a.count - 1, a.count / 4)
        return a[i] ?? a.compactMap { $0 }.first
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
        waveMips[path] = nil
        avLock.lock(); avGen[path] = nil; avLocks[path] = nil; avFails[path] = nil; avLock.unlock()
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

    // MARK: точные кадры для плиток (кадр ровно в том месте, где плитка начинается на столе)

    private struct ExactJob { let key: String; let path: String; let q: Double; let idx: Int; let tt: Double; var seq: Int; var asked: Date; let created: Date }
    private var exact: [String: NSImage] = [:]            // только главный поток
    private var jobs: [String: ExactJob] = [:]            // под exactLock
    private var exactBusy = Set<String>()                 // под exactLock
    private var seqCounter = 0
    private var workers = 0
    private var bumpPending = false
    private let exactLock = NSLock()
    private let exactQueue = DispatchQueue(label: "montage.thumbs.exact", qos: .userInitiated, attributes: .concurrent)
    private static let exactSteps: [Double] = [0.04, 0.1, 0.2, 0.5, 1, 2, 5, 10, 20, 30]
    // декодер macOS даёт кадр за несколько миллисекунд; ffmpeg запускается только для форматов, которые он не читает
    private var avGen: [String: AVAssetImageGenerator] = [:]
    private var avLocks: [String: NSLock] = [:]
    private var avFails: [String: Int] = [:]
    private let avLock = NSLock()

    /// Кадр файла в момент t с точностью step (секунды, из ряда 0,04 … 30). Нет в памяти — встаёт в очередь (самые свежие просьбы первыми),
    /// возвращается nil, а когда кадр готов, плитка перерисуется. Просьбы, которые давно не повторялись (плитка уехала с экрана), пропускаются
    func exactFrame(path: String, dur: Double, t: Double, step: Double) -> NSImage? {
        let q = Self.exactSteps.first { $0 >= step } ?? 30
        let idx = Int(floor(max(0, t) / q + 1e-6))
        let key = "\(path)|\(q)|\(idx)"
        if let im = exact[key] { return im }
        guard ToolsManager.shared.tools != nil || !avFailedPath(path) else { return nil }
        let tt = min(max(0, Double(idx) * q), max(0, dur - 0.05))
        exactLock.lock()
        seqCounter += 1
        if var j = jobs[key] {
            j.seq = seqCounter; j.asked = Date(); jobs[key] = j
        } else if !exactBusy.contains(key) {
            exactBusy.insert(key)
            jobs[key] = ExactJob(key: key, path: path, q: q, idx: idx, tt: tt, seq: seqCounter, asked: Date(), created: Date())
        }
        let start = workers < 3 && !jobs.isEmpty
        if start { workers += 1 }
        exactLock.unlock()
        if start { exactQueue.async { [weak self] in self?.runWorker() } }
        return nil
    }

    private func avFailedPath(_ path: String) -> Bool { avLock.lock(); defer { avLock.unlock() }; return (avFails[path] ?? 0) >= 3 }

    private func runWorker() {
        while true {
            exactLock.lock()
            let now = Date()
            for (k, j) in jobs where now.timeIntervalSince(j.asked) > 1.5 { jobs[k] = nil; exactBusy.remove(k) }
            if jobs.isEmpty { workers -= 1; exactLock.unlock(); return }
            // дебаунс: пока масштаб или прокрутка меняются, свежие просьбы (моложе 0,1 с) не трогаем — берём те, что уже «устоялись»
            guard let j = jobs.values.filter({ now.timeIntervalSince($0.created) >= 0.1 }).max(by: { $0.seq < $1.seq }) else {
                exactLock.unlock(); Thread.sleep(forTimeInterval: 0.04); continue
            }
            jobs[j.key] = nil
            exactLock.unlock()
            let im = render(j)
            DispatchQueue.main.async {
                self.exactLock.lock(); self.exactBusy.remove(j.key); self.exactLock.unlock()
                guard let im = im else { return }
                if self.exact.count > 800 { self.exact.removeAll() }      // примерно до 100 МБ в памяти
                self.exact[j.key] = im
                if !self.bumpPending {
                    self.bumpPending = true
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.06) { self.bumpPending = false; self.bump() }
                }
            }
        }
    }

    /// Кадр: сначала дисковый кеш (ключ — файл с размером и датой, момент и точность), затем декодер macOS, затем ffmpeg
    private func render(_ j: ExactJob) -> NSImage? {
        var file: URL?
        if let k = Self.stableKey(j.path) {
            let d = Self.cacheDir.appendingPathComponent("x-\(k)", isDirectory: true)
            try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
            file = d.appendingPathComponent("\(Int((j.q * 1000).rounded()))_\(j.idx).jpg")
        }
        if let f = file, let data = try? Data(contentsOf: f), let im = NSImage(data: data) { return im }
        if !avFailedPath(j.path), let cg = avFrame(j.path, j.tt, tolerance: j.q / 2) {
            if let f = file, let jpg = NSBitmapImageRep(cgImage: cg).representation(using: .jpeg, properties: [.compressionFactor: 0.7]) { try? jpg.write(to: f) }
            return NSImage(cgImage: cg, size: NSSize(width: cg.width, height: cg.height))
        }
        guard let tools = ToolsManager.shared.tools, let d = Self.grabFrame(tools.ffmpeg, j.path, j.tt) else { return nil }
        if let f = file { try? d.write(to: f) }
        return NSImage(data: d)
    }

    private func avFrame(_ path: String, _ t: Double, tolerance: Double) -> CGImage? {
        avLock.lock()
        var gen = avGen[path]
        var lock = avLocks[path]
        if gen == nil {
            let asset = AVURLAsset(url: URL(fileURLWithPath: path))
            if asset.tracks(withMediaType: .video).isEmpty { avFails[path] = 3; avLock.unlock(); return nil }
            let g = AVAssetImageGenerator(asset: asset)
            g.appliesPreferredTrackTransform = true
            g.maximumSize = CGSize(width: 320, height: 120)
            avGen[path] = g; gen = g
            let l = NSLock(); avLocks[path] = l; lock = l
        }
        avLock.unlock()
        guard let g = gen, let l = lock else { return nil }
        l.lock(); defer { l.unlock() }
        let tol = CMTime(seconds: max(0, tolerance), preferredTimescale: 600)
        g.requestedTimeToleranceBefore = tol
        g.requestedTimeToleranceAfter = tol
        if let cg = try? g.copyCGImage(at: CMTime(seconds: t, preferredTimescale: 600), actualTime: nil) {
            avLock.lock(); avFails[path] = 0; avLock.unlock()
            return cg
        }
        avLock.lock(); avFails[path, default: 0] += 1; avLock.unlock()
        return nil
    }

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
        if !data.isEmpty { return data }
        // ffmpeg этот кодек не читает (например, AV1 из скачанного ролика) — кадр берёт декодер macOS
        let g = AVAssetImageGenerator(asset: AVURLAsset(url: URL(fileURLWithPath: path)))
        g.appliesPreferredTrackTransform = true
        g.maximumSize = CGSize(width: 320, height: 80)
        g.requestedTimeToleranceBefore = CMTime(seconds: 0.5, preferredTimescale: 600)
        g.requestedTimeToleranceAfter = CMTime(seconds: 0.5, preferredTimescale: 600)
        guard let cg = try? g.copyCGImage(at: CMTime(seconds: t, preferredTimescale: 600), actualTime: nil) else { return nil }
        return NSBitmapImageRep(cgImage: cg).representation(using: .jpeg, properties: [.compressionFactor: 0.7])
    }

    // MARK: форма звука

    /// Волна звука после обработки клипа (шумоподавление, эквалайзер, компрессор…): считается в фоне по тому же файлу с теми же фильтрами;
    /// ключ — путь и фильтры, пока не готова — рисуется исходная
    private var startedProc = Set<String>()
    func processedKey(_ path: String, _ filters: String) -> String {
        let k = path + "|" + filters
        if waves[k] == nil, !startedProc.contains(k), let tools = ToolsManager.shared.tools { startProcessed(k, path, filters, tools.ffmpeg) }
        return waves[k] == nil ? path : k
    }

    private func startProcessed(_ k: String, _ path: String, _ filters: String, _ ffmpeg: URL) {
        startedProc.insert(k)
        waveOps.addOperation {
            var h: UInt64 = 14695981039346656037
            for b in filters.utf8 { h = (h ^ UInt64(b)) &* 1099511628211 }
            let file = Self.stableKey(path).map { Self.cacheDir.appendingPathComponent("\($0)-\(String(h, radix: 16))-w\(Int(MontageThumbs.waveRate)).wave") }
            var peaks: [Float] = []
            if let f = file, let data = try? Data(contentsOf: f), data.count >= 4 {
                peaks = data.withUnsafeBytes { Array($0.bindMemory(to: Float.self)) }
            } else {
                peaks = Self.readPeaks(ffmpeg, path, filters: filters)
                if let f = file, !peaks.isEmpty { try? peaks.withUnsafeBytes { Data($0) }.write(to: f) }
            }
            guard !peaks.isEmpty else { return }
            let mp = Self.mips(peaks)
            DispatchQueue.main.async { self.waves[k] = peaks; self.waveMips[k] = mp; self.bump() }
        }
    }

    /// Размах звука файла по 1 мс (корень — чтобы тихое было видно); filters — обработка перед замером
    private static func readPeaks(_ ffmpeg: URL, _ path: String, filters: String?) -> [Float] {
        let p = Process()
        p.executableURL = ffmpeg
        let af = "aresample=async=1:first_pts=0" + (filters.map { "," + $0 } ?? "")
        p.arguments = ["-v", "error", "-i", path, "-vn", "-af", af, "-ac", "1", "-ar", "8000", "-f", "s16le", "-"]
        let out = Pipe()
        p.standardOutput = out
        p.standardError = FileHandle.nullDevice
        var peaks: [Float] = []
        guard (try? p.run()) != nil else { return [] }
        setpriority(PRIO_PROCESS, id_t(p.processIdentifier), 15)
        let data = out.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        let per = Int(8000 / MontageThumbs.waveRate)
        data.withUnsafeBytes { raw in
            let s = raw.bindMemory(to: Int16.self)
            var i = 0
            while i < s.count {
                var m: Int32 = 0
                let e = min(s.count, i + per)
                for j in i..<e { m = max(m, abs(Int32(s[j]))) }
                peaks.append(Float(Double(m) / 32768).squareRoot())
                i = e
            }
        }
        return peaks
    }

    private func startAudio(_ path: String) {
        guard let tools = ToolsManager.shared.tools else { return }
        startedAudio.insert(path)
        let ffmpeg = tools.ffmpeg
        let key = Self.stableKey(path)
        waveOps.addOperation {
            let file = key.map { Self.cacheDir.appendingPathComponent("\($0)-w\(Int(MontageThumbs.waveRate)).wave") }
            if let f = file, let data = try? Data(contentsOf: f), data.count >= 4 {
                let arr: [Float] = data.withUnsafeBytes { Array($0.bindMemory(to: Float.self)) }
                let mp = Self.mips(arr)
                DispatchQueue.main.async { self.waves[path] = arr; self.waveMips[path] = mp; self.bump() }
                return
            }
            let p = Process()
            p.executableURL = ffmpeg
            // aresample с first_pts=0: если звук в файле начинается позже нуля, перед ним ставится тишина — волна ложится на те же секунды, что и звук при воспроизведении
            p.arguments = ["-v", "error", "-i", path, "-vn", "-af", "aresample=async=1:first_pts=0", "-ac", "1", "-ar", "8000", "-f", "s16le", "-"]
            let out = Pipe()
            p.standardOutput = out
            p.standardError = FileHandle.nullDevice
            var peaks: [Float] = []
            if (try? p.run()) != nil {
                setpriority(PRIO_PROCESS, id_t(p.processIdentifier), 15)
                let data = out.fileHandleForReading.readDataToEndOfFile()
                p.waitUntilExit()
                let per = Int(8000 / MontageThumbs.waveRate)          // отсчётов в одной полоске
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
            let mp = Self.mips(peaks)
            DispatchQueue.main.async {
                self.waves[path] = peaks
                self.waveMips[path] = mp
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
/// Какая часть стола сейчас на экране (в координатах стола, с запасом по краям): клипы рисуют только её, а не всю свою длину
final class MViewport: ObservableObject {
    static let shared = MViewport()
    @Published private(set) var lo: CGFloat = 0
    @Published private(set) var hi: CGFloat = 4000
    /// Вызывается при любой прокрутке стола; обновляет значения, только если сдвиг заметный (запас 400 пикселей, порог 200)
    func update(_ vis: NSRect) {
        let nl = max(0, vis.minX - 400), nh = vis.maxX + 400
        guard abs(nl - lo) > 200 || abs(nh - hi) > 200 else { return }
        DispatchQueue.main.async { self.lo = nl; self.hi = nh }
    }
}

struct MClipFace: View {
    let clip: MClip
    let width: CGFloat
    let origin: CGFloat          // где клип начинается на столе
    @ObservedObject private var vp = MViewport.shared
    private let seg: CGFloat = 1500

    var body: some View {
        let n = max(1, Int(ceil(width / seg)))
        let a = max(0, Int(floor((vp.lo - origin) / seg)))
        let b = min(n - 1, Int(floor((vp.hi - origin) / seg)))
        HStack(spacing: 0) {
            if a > 0 { Color.clear.frame(width: CGFloat(a) * seg) }
            if b >= a {
                ForEach(a...b, id: \.self) { i in
                    MClipFaceSeg(clip: clip, x0: CGFloat(i) * seg, totalW: width, visLo: vp.lo - origin, visHi: vp.hi - origin)
                        .frame(width: min(seg, width - CGFloat(i) * seg))
                }
            }
        }
        .frame(width: width, alignment: .leading)
    }
}

struct MClipFaceSeg: View {
    let clip: MClip
    let x0: CGFloat          // где этот кусок начинается в клипе
    let totalW: CGFloat      // полная ширина клипа
    let visLo: CGFloat       // видимая часть стола в координатах клипа
    let visHi: CGFloat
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
        let xa = max(x0, visLo), xb = min(x0 + size.width, visHi)
        guard xb > xa else { return }
        let first = Int(floor(xa / tw))
        let last = Int(ceil(xb / tw))
        for i in first..<max(first, last) {
            let x = CGFloat(i) * tw            // положение плитки в клипе
            var idx = 0
            var img: NSImage?
            if clip.kind == .video && k > 1 {
                // плитка показывает кадр из середины своего отрезка: положение плитки на столе однозначно определяет время кадра в исходнике
                let frac = min(1, Double((x + tw / 2) / max(1, totalW)))
                let range = clip.outPoint - clip.inPoint
                let t = clip.freeze == true ? (clip.freezeAt ?? clip.inPoint) : clip.isRev ? clip.outPoint - frac * range : clip.inPoint + frac * range
                idx = min(k - 1, max(0, Int((t / dur * Double(k)).rounded(.down))))
                let perTile = abs(range) * Double(tw / max(1, totalW))
                img = th.exactFrame(path: clip.path, dur: dur, t: t, step: max(0.04, perTile / 4))
            }
            for d in 0..<k where img == nil {                                  // ближайший уже готовый кадр
                if idx - d >= 0, let f = arr[idx - d] { img = f; break }
                if idx + d < k, let f = arr[idx + d] { img = f; break }
            }
            if let im = img { ctx.draw(Image(nsImage: im), in: CGRect(x: x - x0, y: 0, width: tw, height: h)) }
        }
    }

    private func drawWave(_ ctx: GraphicsContext, _ size: CGSize) {
        guard th.waves[clip.path] != nil, clip.outPoint > clip.inPoint else { return }
        // обработка звука клипа (шумоподавление, эквалайзер…) — волна после неё, когда посчитается
        let wkey = clip.waveFilters.map { th.processedKey(clip.path, $0) } ?? clip.path
        let dur = clip.duration
        let normDB = clip.normalize == true ? (th.normGainDB(clip.path, clip.inPoint, clip.outPoint) ?? 0) : 0
        var over = Path()
        let mid = size.height / 2
        let range = clip.outPoint - clip.inPoint
        let xs = max(0, floor(visLo - x0)), xe = min(size.width, ceil(visHi - x0))
        guard xe > xs else { return }
        var path = Path()
        var x = xs
        while x < xe {
            let gx = x0 + x
            var t0 = clip.inPoint + Double(gx / max(1, totalW)) * range
            var t1 = clip.inPoint + Double(min(totalW, gx + 1) / max(1, totalW)) * range
            if clip.isRev {           // развёрнутый клип: волна идёт справа налево
                t0 = clip.outPoint - Double(gx / max(1, totalW)) * range
                t1 = clip.outPoint - Double(min(totalW, gx + 1) / max(1, totalW)) * range
                swap(&t0, &t1)
            }
            // громкость клипа, её ключи и появление/затухание: волна выше или ниже (размах — корень амплитуды, поэтому и усиление под корнем)
            let u = Double(gx / max(1, totalW)) * dur
            let mx = th.wavePeak(wkey, t0, t1) * Float(clip.waveGain(at: u, extraDB: normDB).squareRoot())
            let hh = max(0.8, CGFloat(min(mx, 1)) * (size.height - 4) / 2)
            if mx > 1.0 { over.addRect(CGRect(x: x, y: mid - hh, width: 1, height: hh * 2)) }     // перегруз — красным
            else { path.addRect(CGRect(x: x, y: mid - hh, width: 1, height: hh * 2)) }
            x += 1
        }
        ctx.fill(path, with: .color(Color.white.opacity(0.85)))
        ctx.fill(over, with: .color(Color.red.opacity(0.9)))
    }
}
