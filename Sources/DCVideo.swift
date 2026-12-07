// Инструмент «Загрузка и конвертация» (раньше — отдельное приложение Download and Convert).
// Конвертация видео любого формата в MP4 (HEVC/H.264) с обрезкой.
import Foundation
import AppKit

// MARK: - Настройки

enum Codec: String, CaseIterable, Identifiable {
    case hevc, h264
    var id: String { rawValue }
    var title: String { self == .hevc ? "HEVC (H.265)" : "H.264" }
    var hint: String { self == .hevc ? L("vid.hint.hevc") : L("vid.hint.h264") }
}

/// Что делать со звуком: взаимоисключающие режимы
enum SoundMode: String, CaseIterable, Identifiable {
    case both, muted, only
    var id: String { rawValue }
    var title: String {
        switch self {
        case .both: return L("vid.sound.both")
        case .muted: return L("vid.sound.muted")
        case .only: return L("vid.sound.only")
        }
    }
}

/// Во что конвертируем видео
enum VideoFormat: String, CaseIterable, Identifiable {
    case mp4, mov, mkv, webm, avi, gif
    var id: String { rawValue }
    var ext: String { rawValue }
    var title: String {
        switch self {
        case .mp4: return "MP4"
        case .mov: return "MOV"
        case .mkv: return "MKV"
        case .webm: return "WebM"
        case .avi: return "AVI"
        case .gif: return "GIF"
        }
    }
    var muxer: String {
        switch self {
        case .mp4: return "mp4"
        case .mov: return "mov"
        case .mkv: return "matroska"
        case .webm: return "webm"
        case .avi: return "avi"
        case .gif: return "gif"
        }
    }
    /// В MP4, MOV и MKV можно выбрать кодек (HEVC или H.264); WebM и GIF имеют свой
    var usesCodecChoice: Bool { self == .mp4 || self == .mov || self == .mkv }
    var hasAudio: Bool { self != .gif }
    var hint: String { L("vid.fmt." + rawValue) }
}

/// Размер кадра: готовые варианты по короткой стороне («720p») и свой размер в рамке
enum VideoSize: String, CaseIterable, Identifiable {
    case original, p2160, p1080, p720, p480, p360, p240, custom
    var id: String { rawValue }
    var title: String {
        switch self {
        case .original: return L("vid.size.original")
        case .p2160: return "4K (2160p)"
        case .p1080: return "Full HD (1080p)"
        case .p720: return "HD (720p)"
        case .p480: return "480p"
        case .p360: return "360p"
        case .p240: return "240p"
        case .custom: return L("vid.size.custom")
        }
    }
    var side: Int? {
        switch self {
        case .p2160: return 2160
        case .p1080: return 1080
        case .p720: return 720
        case .p480: return 480
        case .p360: return 360
        case .p240: return 240
        default: return nil
        }
    }
}

enum VideoQuality: String, CaseIterable, Identifiable {
    case best, transparent, small
    var id: String { rawValue }
    var title: String {
        switch self {
        case .best: return L("vid.q.best")
        case .transparent: return L("vid.q.transparent")
        case .small: return L("vid.q.small")
        }
    }
    /// CRF: чем меньше, тем выше качество и больше файл
    func crf(_ c: Codec) -> Int {
        switch (self, c) {
        case (.best, .hevc): return 18
        case (.best, .h264): return 16
        case (.transparent, .hevc): return 22
        case (.transparent, .h264): return 19
        case (.small, .hevc): return 26
        case (.small, .h264): return 23
        }
    }
    var audioBitrate: String { self == .small ? "128k" : "160k" }
    /// VP9 (WebM): шкала CRF 0–63
    var vp9CRF: Int {
        switch self {
        case .best: return 24
        case .transparent: return 31
        case .small: return 36
        }
    }
    /// AVI (кодек MPEG-4): шкала качества 2–31, меньше — лучше
    var mpeg4Q: Int {
        switch self {
        case .best: return 2
        case .transparent: return 4
        case .small: return 7
        }
    }
    /// GIF: ширина и частота кадров
    var gifWidth: Int {
        switch self {
        case .best: return 720
        case .transparent: return 480
        case .small: return 320
        }
    }
    var gifFPS: Int { self == .small ? 10 : 15 }
}

// MARK: - Обрезка

struct Segment { var a: Double; var b: Double; var length: Double { b - a } }

struct Cut: Identifiable, Equatable {
    var id = UUID()
    var from: Double
    var to: Double
}

struct Edit: Equatable {
    var start: Double = 0          // обрезать начало до этого места
    var end: Double? = nil         // обрезать всё после этого места
    var cuts: [Cut] = []           // вырезаемые куски

    var isActive: Bool { start > 0.01 || end != nil || !cuts.isEmpty }

    /// Куски, которые останутся в итоговом видео
    func keep(_ duration: Double) -> [Segment] {
        let a = max(0, min(start, duration)), b = min(end ?? duration, duration)
        guard b > a else { return [] }
        var segs = [Segment(a: a, b: b)]
        for c in cuts.sorted(by: { min($0.from, $0.to) < min($1.from, $1.to) }) {
            let lo = min(c.from, c.to), hi = max(c.from, c.to)
            var next: [Segment] = []
            for s in segs {
                if hi <= s.a || lo >= s.b { next.append(s); continue }
                if lo > s.a { next.append(Segment(a: s.a, b: lo)) }
                if hi < s.b { next.append(Segment(a: hi, b: s.b)) }
            }
            segs = next
        }
        return segs.filter { $0.length > 0.04 }
    }

    func keptDuration(_ duration: Double) -> Double { keep(duration).reduce(0) { $0 + $1.length } }
}

// MARK: - Очередь

struct VideoJob: Identifiable {
    let id = UUID()
    let input: URL
    let inputSize: Int64
    var duration: Double? = nil
    var width: Int? = nil          // размер кадра с учётом поворота и частота кадров: для прогноза размера файла
    var height: Int? = nil
    var fps: Double? = nil
    var probed = false
    var edit = Edit()
    var state: JobState = .waiting
}

// MARK: - Конвертер

final class VideoConverter: ObservableObject {
    static let shared = VideoConverter()

    @Published var jobs: [VideoJob] = []
    @Published private(set) var isRunning = false
    /// Прогноз по ходу работы, как при выводе в «Монтаже»: «Осталось ≈ … · Размер файла ≈ …»
    @Published var forecastText: String?
    private var runStart = Date()

    @Published var format: VideoFormat {
        didSet {
            UserDefaults.standard.set(format.rawValue, forKey: "vid.format")
            if !format.hasAudio { sound = .both }   // у GIF звука нет — режимы звука не применяются
        }
    }
    @Published var codec: Codec { didSet { UserDefaults.standard.set(codec.rawValue, forKey: "vid.codec") } }
    @Published var quality: VideoQuality { didSet { UserDefaults.standard.set(quality.rawValue, forKey: "vid.quality") } }
    /// Склеить все добавленные файлы в один (по порядку добавления); mergeCopy — без перекомпрессии, в контейнере первого файла
    @Published var mergeAll: Bool { didSet { UserDefaults.standard.set(mergeAll, forKey: "vid.mergeAll") } }
    @Published var mergeCopy: Bool { didSet { UserDefaults.standard.set(mergeCopy, forKey: "vid.mergeCopy") } }
    /// Свой битрейт видео вместо трёх режимов качества (Мбит/с, можно с запятой или точкой)
    @Published var customBitrate: Bool { didSet { UserDefaults.standard.set(customBitrate, forKey: "vid.customBitrate") } }
    @Published var bitrateMbps: String { didSet { UserDefaults.standard.set(bitrateMbps, forKey: "vid.bitrateMbps") } }
    /// Введённый битрейт в Мбит/с: число от 0,1 до 200
    var bitrateValue: Double? {
        let t = bitrateMbps.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ",", with: ".")
        guard let v = Double(t), v >= 0.1, v <= 200 else { return nil }
        return v
    }
    /// Кбит/с для кодека; nil — битрейт не задан (работает выбранное качество). У GIF битрейта нет
    var videoKbps: Int? {
        guard customBitrate, format != .gif, let v = bitrateValue else { return nil }
        return Int((v * 1000).rounded())
    }
    /// Размер кадра: по умолчанию не меняем; если включено — вписываем в рамку «ширина × высота»
    @Published var size: VideoSize { didSet { UserDefaults.standard.set(size.rawValue, forKey: "vid.size") } }
    @Published var resizeW: String { didSet { UserDefaults.standard.set(resizeW, forKey: "vid.resizeW") } }
    @Published var resizeH: String { didSet { UserDefaults.standard.set(resizeH, forKey: "vid.resizeH") } }
    /// Введённый размер: оба числа целые и больше нуля
    var resizeBox: (w: Int, h: Int)? {
        guard let w = Int(resizeW.trimmingCharacters(in: .whitespaces)), let h = Int(resizeH.trimmingCharacters(in: .whitespaces)),
              w > 0, h > 0, w <= 16384, h <= 16384 else { return nil }
        return (w, h)
    }
    @Published var limit1080: Bool { didSet { UserDefaults.standard.set(limit1080, forKey: "vid.limit1080") } }
    /// Настройки режима «Только звук»: звуковой формат и битрейт
    @Published var audioFormat: AudioFormat { didSet { UserDefaults.standard.set(audioFormat.rawValue, forKey: "vid.audioFormat") } }
    @Published var audioKbps: Int { didSet { UserDefaults.standard.set(audioKbps, forKey: "vid.audioKbps") } }
    @Published var sound: SoundMode { didSet { UserDefaults.standard.set(sound.rawValue, forKey: "vid.sound") } }
    @Published var outputDir: URL? {
        didSet {
            if let p = outputDir?.path { UserDefaults.standard.set(p, forKey: "vid.outDir") }
            else { UserDefaults.standard.removeObject(forKey: "vid.outDir") }
        }
    }

    private let lock = NSLock()
    private var process: Process?
    private var currentTemp: URL?
    private var stopRequested = false
    private var convertedInRun = 0

    init() {
        let d = UserDefaults.standard
        format = VideoFormat(rawValue: d.string(forKey: "vid.format") ?? "") ?? .mp4
        codec = Codec(rawValue: d.string(forKey: "vid.codec") ?? "") ?? .hevc
        quality = VideoQuality(rawValue: d.string(forKey: "vid.quality") ?? "") ?? .transparent
        customBitrate = d.bool(forKey: "vid.customBitrate")
        mergeAll = d.bool(forKey: "vid.mergeAll")
        mergeCopy = d.object(forKey: "vid.mergeCopy") == nil ? true : d.bool(forKey: "vid.mergeCopy")
        bitrateMbps = d.string(forKey: "vid.bitrateMbps") ?? "8"
        limit1080 = d.bool(forKey: "vid.limit1080")
        // прежний чекбокс «Не больше Full HD» стал пунктом «1080p»
        size = VideoSize(rawValue: d.string(forKey: "vid.size") ?? "") ?? (d.bool(forKey: "vid.limit1080") ? .p1080 : .original)
        resizeW = d.string(forKey: "vid.resizeW") ?? "1920"
        resizeH = d.string(forKey: "vid.resizeH") ?? "1080"
        audioFormat = AudioFormat(rawValue: d.string(forKey: "vid.audioFormat") ?? "") ?? .mp3
        let kb = d.integer(forKey: "vid.audioKbps")
        audioKbps = [128, 192, 256, 320].contains(kb) ? kb : 192
        if let raw = d.string(forKey: "vid.sound"), let m = SoundMode(rawValue: raw) { sound = m }
        else { sound = d.bool(forKey: "vid.removeAudio") ? .muted : .both }
        outputDir = nil; d.removeObject(forKey: "vid.outDir")
        NotificationCenter.default.addObserver(forName: .toolsReady, object: nil, queue: .main) { [weak self] _ in
            self?.probeMissing()
        }
    }

    private func probeMissing() {
        guard let t = ToolsManager.shared.tools else { return }
        let targets = jobs.filter { !$0.probed }.map { ($0.id, $0.input) }
        guard !targets.isEmpty else { return }
        for (id, _) in targets { if let i = jobs.firstIndex(where: { $0.id == id }) { jobs[i].probed = true } }
        DispatchQueue.global(qos: .utility).async {
            for (id, url) in targets {
                let info = MediaInfo.probe(t, url)
                let d = info.duration
                var w = info.width, h = info.height
                if Int(abs(info.rotation).rounded()) % 180 == 90 { swap(&w, &h) }
                var fps: Double? = nil
                let r = capture(t.ffprobe, ["-v", "error", "-select_streams", "v:0", "-show_entries", "stream=r_frame_rate", "-of", "default=nw=1:nk=1", url.path]).text
                    .trimmingCharacters(in: .whitespacesAndNewlines).split(separator: "/").compactMap { Double($0) }
                if r.count == 2, r[1] > 0 { fps = r[0] / r[1] } else if r.count == 1 { fps = r[0] }
                DispatchQueue.main.async {
                    if let i = self.jobs.firstIndex(where: { $0.id == id }) {
                        self.jobs[i].duration = d
                        self.jobs[i].width = w; self.jobs[i].height = h
                        if let f = fps, f > 1, f < 241 { self.jobs[i].fps = f }
                    }
                }
            }
        }
    }

    // MARK: очередь

    func add(_ urls: [URL]) {
        for f in collectFiles(urls, accept: isVideoFile).filter(isVideoFile) {
            let same = f.standardizedFileURL
            if jobs.contains(where: { $0.input.standardizedFileURL == same && !$0.state.isFinished }) { continue }
            jobs.append(VideoJob(input: f, inputSize: fileSize(f)))
        }
        probeMissing()
    }

    func remove(_ id: UUID) { jobs.removeAll { $0.id == id && !$0.state.isRunning } }
    func retry(_ id: UUID) { if let i = jobs.firstIndex(where: { $0.id == id }), jobs[i].state.canRetry { jobs[i].state = .waiting } }
    func clearFinished() { jobs.removeAll { $0.state.isFinished } }
    /// Очищает окно: убирает всё, кроме файла, который конвертируется прямо сейчас
    func clearAll() { jobs.removeAll { !$0.state.isRunning } }

    func setEdit(_ id: UUID, _ e: Edit) {
        guard let i = jobs.firstIndex(where: { $0.id == id }), !jobs[i].state.isRunning else { return }
        if jobs[i].edit != e {
            jobs[i].edit = e
            if jobs[i].state.isFinished { jobs[i].state = .waiting }
        }
    }

    var hasWaiting: Bool { jobs.contains { $0.state == .waiting } }
    var hasFinished: Bool { jobs.contains { $0.state.isFinished } }
    var totalsText: String { queueTotals(jobs.map { ($0.inputSize, $0.state) }) }

    // MARK: запуск

    func start() {
        guard !isRunning, ToolsManager.shared.tools != nil else { return }
        stopRequested = false
        convertedInRun = 0
        isRunning = true
        next()
    }

    func stop() {
        stopRequested = true
        lock.lock(); let p = process; lock.unlock()
        if let p = p, p.isRunning { p.terminate() }
    }

    /// При выходе из программы: прервать и убрать недописанный файл
    func abortForQuit() {
        stopRequested = true
        lock.lock(); let p = process; lock.unlock()
        if let p = p, p.isRunning { p.terminate(); p.waitUntilExit() }
        if let t = currentTemp { try? FileManager.default.removeItem(at: t) }
    }

    private func setProcess(_ p: Process?) { lock.lock(); process = p; lock.unlock() }

    private struct Settings { let format: VideoFormat; let codec: Codec; let quality: VideoQuality; let size: VideoSize; let box: (w: Int, h: Int)?; let resizeInvalid: Bool; let sound: SoundMode
                          let audioFormat: AudioFormat; let audioKbps: Int; let videoKbps: Int? }
    private struct Plan { let args: [String]; let duration: Double? }

    private func next() {
        if mergeAll { nextMerge(); return }      // склейка: все ожидающие файлы идут в один результат
        guard !stopRequested, let t = ToolsManager.shared.tools,
              let i = jobs.firstIndex(where: { $0.state == .waiting }) else {
            let finishedNormally = !stopRequested && convertedInRun > 0
            isRunning = false
            forecastText = nil
            currentTemp = nil
            if finishedNormally {
                NSSound(named: NSSound.Name("Glass"))?.play()
                NSApp.requestUserAttention(.informationalRequest)
            }
            return
        }
        jobs[i].state = .running(-1)
        runStart = Date(); forecastText = nil
        let job = jobs[i]
        let fmt = format
        let ext = (fmt.hasAudio && sound == .only) ? audioFormat.ext : fmt.ext
        let output = Self.outputURL(for: job.input, in: outputDir ?? defaultOutputDir(for: job.input), ext: ext)
        let temp = output.deletingLastPathComponent()
            .appendingPathComponent("." + output.deletingPathExtension().lastPathComponent + ".partial." + ext)
        try? FileManager.default.removeItem(at: temp)
        currentTemp = temp
        let s = Settings(format: fmt, codec: codec, quality: quality, size: size, box: size == .custom ? resizeBox : nil,
                     resizeInvalid: size == .custom && resizeBox == nil, sound: sound,
                     audioFormat: audioFormat, audioKbps: audioKbps, videoKbps: videoKbps)
        let id = job.id

        DispatchQueue.global(qos: .userInitiated).async {
            let info = MediaInfo.probe(t, job.input)
            let plan: Plan
            do {
                plan = try Self.makePlan(t, input: job.input, output: temp, info: info, edit: job.edit, s: s)
            } catch {
                let msg = error.localizedDescription
                DispatchQueue.main.async { self.complete(id, temp: temp, output: output, status: -1, error: msg) }
                return
            }
            if self.stopRequested {
                DispatchQueue.main.async { self.complete(id, temp: temp, output: output, status: 0, error: nil) }
                return
            }
            let r = FFmpegRunner.run(t.ffmpeg, args: plan.args, duration: plan.duration,
                                     register: { self.setProcess($0) },
                                     progress: { v in DispatchQueue.main.async { self.setProgress(id, v) } })
            DispatchQueue.main.async { self.complete(id, temp: temp, output: output, status: r.status, error: r.error) }
        }
    }

    private func setProgress(_ id: UUID, _ v: Double) {
        guard let i = jobs.firstIndex(where: { $0.id == id }), jobs[i].state.isRunning else { return }
        jobs[i].state = .running(v)
        forecastText = currentTemp.flatMap { MontageModel.exportForecast(v, since: runStart, temp: $0) }
    }

    private func complete(_ id: UUID, temp: URL, output: URL, status: Int32, error: String?) {
        setProcess(nil)
        currentTemp = nil
        forecastText = nil
        let fm = FileManager.default
        let state: JobState
        if stopRequested {
            try? fm.removeItem(at: temp)
            state = .cancelled
        } else if status != 0 {
            try? fm.removeItem(at: temp)
            state = .failed(error ?? LF("vid.ffmpegError", String(status)))
        } else {
            do {
                try fm.moveItem(at: temp, to: output)
                state = .done(output: output, size: fileSize(output))
                convertedInRun += 1
            } catch {
                try? fm.removeItem(at: temp)
                state = .failed(error.localizedDescription)
            }
        }
        if let i = jobs.firstIndex(where: { $0.id == id }) { jobs[i].state = state }
        next()
    }

    /// Результат кладётся в выбранную папку (по умолчанию рядом с оригиналом): «имя.mp4», а если занято — «имя (сконвертировано).mp4»
    static func outputURL(for input: URL, in dir: URL, ext: String) -> URL {
        let base = input.deletingPathExtension().lastPathComponent
        let fm = FileManager.default
        let suffix = L("vid.suffix")
        var candidate = dir.appendingPathComponent(base + "." + ext)
        var n = 1
        while fm.fileExists(atPath: candidate.path) {
            candidate = dir.appendingPathComponent(n == 1 ? "\(base) (\(suffix)).\(ext)" : "\(base) (\(suffix) \(n)).\(ext)")
            n += 1
        }
        return candidate
    }

    private static func num(_ v: Double) -> String { String(format: "%.3f", v) }

    /// «Только звук»: из видео берётся звуковая дорожка и кодируется в выбранный звуковой формат
    /// (обрезка и вырезание кусков работают так же)
    private static func makeAudioOnlyPlan(_ t: FFTools, input: URL, output: URL, info: MediaInfo, edit: Edit, s: Settings) throws -> Plan {
        let af = s.audioFormat
        guard t.has(encoder: af.encoder) else { throw Failure(LF("common.noEncoder", af.encoder)) }
        guard info.hasAudio else { throw Failure(L("aud.noAudio")) }

        var args = ["-hide_banner", "-nostdin", "-y"]
        var duration = info.duration
        let map: [String]
        if edit.isActive {
            guard let total = info.duration, total > 0 else { throw Failure(L("vid.noDuration")) }
            let segs = edit.keep(total)
            guard !segs.isEmpty else { throw Failure(L("vid.nothingLeft")) }
            duration = segs.reduce(0) { $0 + $1.length }
            if segs.count == 1 {
                args += ["-ss", num(segs[0].a), "-t", num(segs[0].length), "-i", input.path]
                map = ["-map", "0:a:0"]
            } else {
                var parts: [String] = []
                var pads = ""
                for (i, g) in segs.enumerated() {
                    parts.append("[0:a:0]atrim=start=\(num(g.a)):end=\(num(g.b)),asetpts=PTS-STARTPTS[a\(i)]")
                    pads += "[a\(i)]"
                }
                parts.append("\(pads)concat=n=\(segs.count):v=0:a=1[ac]")
                args += ["-i", input.path, "-filter_complex", parts.joined(separator: ";")]
                map = ["-map", "[ac]"]
            }
        } else {
            args += ["-i", input.path]
            map = ["-map", "0:a:0"]
        }
        args += ["-vn"] + map + ["-map_metadata", "0"]
        args += af.encodeArgs(kbps: s.audioKbps)
        args += ["-progress", "pipe:1", "-nostats", "-loglevel", "error", "-f", af.muxer, output.path]
        return Plan(args: args, duration: duration)
    }

    private static func makePlan(_ t: FFTools, input: URL, output: URL, info: MediaInfo, edit: Edit, s: Settings) throws -> Plan {
        let f = s.format
        if f.hasAudio && s.sound == .only {
            return try makeAudioOnlyPlan(t, input: input, output: output, info: info, edit: edit, s: s)
        }
        let videoEncoder: String
        switch f {
        case .webm: videoEncoder = "libvpx-vp9"
        case .gif: videoEncoder = "gif"
        case .avi: videoEncoder = "mpeg4"
        default: videoEncoder = s.codec == .hevc ? "libx265" : "libx264"
        }
        guard t.has(encoder: videoEncoder) else { throw Failure(LF("common.noEncoder", videoEncoder)) }
        let audio = f.hasAudio && info.hasAudio && s.sound == .both
        if audio && f == .webm {
            guard t.has(encoder: "libopus") else { throw Failure(LF("common.noEncoder", "libopus")) }
        }
        if audio && f == .avi {
            guard t.has(encoder: "libmp3lame") else { throw Failure(LF("common.noEncoder", "libmp3lame")) }
        }
        if s.resizeInvalid { throw Failure(L("vid.resize.bad")) }
        let hevc = f.usesCodecChoice && s.codec == .hevc
        // перевод HDR в обычный цвет без «блёклости»
        let toneMap = "zscale=t=linear:npl=203,format=gbrpf32le,zscale=p=bt709,tonemap=tonemap=mobius:param=0.5:desat=0,zscale=t=bt709:m=bt709:r=tv,format=yuv420p"

        // Видеофильтры: размер, чётные стороны, цвет
        var vf: [String] = []
        var color: [String] = []
        if f == .gif {
            if info.isHDR && t.hasToneMapping { vf.append(toneMap) }
            vf.append("fps=\(s.quality.gifFPS)")
            vf.append("scale=w=min(\(s.quality.gifWidth)\\,iw):h=-2:flags=lanczos")
            vf.append("split[s0][s1];[s0]palettegen=stats_mode=diff[p];[s1][p]paletteuse=dither=bayer:bayer_scale=5")
        } else {
            if let b = s.box {
                // вписываем в рамку, пропорции сохраняются, увеличения нет
                vf.append("scale=w=min(\(b.w)\\,iw):h=min(\(b.h)\\,ih):force_original_aspect_ratio=decrease:flags=lanczos")
            } else if let n = s.size.side {
                // «720p» — по короткой стороне, поэтому подходит и вертикальному видео; меньший кадр не увеличиваем
                vf.append("scale=w=if(gte(iw\\,ih)\\,-2\\,min(\(n)\\,iw)):h=if(gte(iw\\,ih)\\,min(\(n)\\,ih)\\,-2):flags=lanczos")
            }
            vf.append("scale=trunc(iw/2)*2:trunc(ih/2)*2")
            if info.isHDR && hevc {
                // HDR с iPhone: сохраняем 10 бит и цветовые метки — Keynote и QuickTime покажут правильно
                vf.append("format=yuv420p10le")
                if let v = info.primaries { color += ["-color_primaries", v] }
                if let v = info.transfer { color += ["-color_trc", v] }
                if let v = info.colorSpace { color += ["-colorspace", v] }
            } else if info.isHDR && t.hasToneMapping {
                // H.264 и VP9 здесь работают в обычном цвете
                vf.append(toneMap)
                color += ["-color_primaries", "bt709", "-color_trc", "bt709", "-colorspace", "bt709"]
            } else {
                vf.append("format=yuv420p")
            }
        }
        let chain = vf.joined(separator: ",")

        var args = ["-hide_banner", "-nostdin", "-y"]
        var duration = info.duration
        let maps: [String]

        if edit.isActive {
            guard let total = info.duration, total > 0 else { throw Failure(L("vid.noDuration")) }
            let segs = edit.keep(total)
            guard !segs.isEmpty else { throw Failure(L("vid.nothingLeft")) }
            duration = segs.reduce(0) { $0 + $1.length }
            if segs.count == 1 {
                // один кусок — быстрый точный переход
                args += ["-ss", num(segs[0].a), "-t", num(segs[0].length), "-i", input.path, "-vf", chain]
                maps = ["-map", "0:v:0"] + (audio ? ["-map", "0:a:0"] : [])
            } else {
                // несколько кусков — склейка
                var parts: [String] = []
                var pads = ""
                for (i, g) in segs.enumerated() {
                    parts.append("[0:v:0]trim=start=\(num(g.a)):end=\(num(g.b)),setpts=PTS-STARTPTS[v\(i)]")
                    pads += "[v\(i)]"
                    if audio {
                        parts.append("[0:a:0]atrim=start=\(num(g.a)):end=\(num(g.b)),asetpts=PTS-STARTPTS[a\(i)]")
                        pads += "[a\(i)]"
                    }
                }
                parts.append("\(pads)concat=n=\(segs.count):v=1:a=\(audio ? 1 : 0)[vc]\(audio ? "[ac]" : "")")
                parts.append("[vc]\(chain)[vout]")
                args += ["-i", input.path, "-filter_complex", parts.joined(separator: ";")]
                maps = ["-map", "[vout]"] + (audio ? ["-map", "[ac]"] : [])
            }
        } else {
            args += ["-i", input.path, "-vf", chain]
            maps = ["-map", "0:v:0"] + (audio ? ["-map", "0:a:0"] : [])
        }

        args += maps
        args += VideoConverter.videoEncodeArgs(f, codec: s.codec, quality: s.quality, videoKbps: s.videoKbps)
        args += color
        if audio {
            args += VideoConverter.audioEncodeArgs(f, quality: s.quality)
        } else {
            args += ["-an"]
        }
        args += ["-map_metadata", "0", "-map_chapters", "-1"]
        if f == .mp4 || f == .mov { args += ["-movflags", "+faststart"] }
        args += ["-progress", "pipe:1", "-nostats", "-loglevel", "error", "-f", f.muxer, output.path]
        return Plan(args: args, duration: duration)
    }
}


// MARK: - Склейка всех файлов

extension VideoConverter {
    /// Все ожидающие файлы склеиваются в один в порядке добавления. Без перекомпрессии (mergeCopy) — в контейнере первого файла
    /// и с его параметрами, остальные настройки не применяются; иначе — перекодирование с выбранными настройками
    func nextMerge() {
        guard !stopRequested, let t = ToolsManager.shared.tools else { finishRun(); return }
        let waiting = jobs.filter { $0.state == .waiting }
        guard !waiting.isEmpty else { finishRun(); return }
        guard waiting.count >= 2 else {
            if let i = jobs.firstIndex(where: { $0.id == waiting[0].id }) { jobs[i].state = .failed(L("vid.merge.few")) }
            finishRun(); return
        }
        let ids = waiting.map { $0.id }
        for id in ids { if let i = jobs.firstIndex(where: { $0.id == id }) { jobs[i].state = .running(-1) } }
        runStart = Date(); forecastText = nil
        let inputs = waiting.map { $0.input }
        let first = inputs[0]
        let copy = mergeCopy
        let fmt = format
        let ext: String
        if copy { let e = first.pathExtension.lowercased(); ext = e.isEmpty ? "mp4" : e }
        else { ext = (fmt.hasAudio && sound == .only) ? audioFormat.ext : fmt.ext }
        let dir = outputDir ?? defaultOutputDir(for: first)
        let output = Self.mergedURL(first, in: dir, ext: ext)
        let temp = dir.appendingPathComponent("." + output.deletingPathExtension().lastPathComponent + ".partial." + ext)
        try? FileManager.default.removeItem(at: temp)
        currentTemp = temp
        let s = Settings(format: fmt, codec: codec, quality: quality, size: size, box: size == .custom ? resizeBox : nil,
                         resizeInvalid: size == .custom && resizeBox == nil, sound: sound,
                         audioFormat: audioFormat, audioKbps: audioKbps, videoKbps: videoKbps)
        DispatchQueue.global(qos: .userInitiated).async {
            let infos = inputs.map { MediaInfo.probe(t, $0) }
            var list: URL?
            let plan: Plan
            do {
                if copy {
                    let r = try Self.makeCopyMergePlan(inputs: inputs, infos: infos, output: temp)
                    plan = r.plan; list = r.list
                } else {
                    plan = try Self.makeEncodeMergePlan(t, inputs: inputs, infos: infos, output: temp, s: s)
                }
            } catch {
                let msg = error.localizedDescription
                DispatchQueue.main.async { self.completeMerge(ids, temp: temp, output: output, status: -1, error: msg) }
                return
            }
            if self.stopRequested {
                if let l = list { try? FileManager.default.removeItem(at: l) }
                DispatchQueue.main.async { self.completeMerge(ids, temp: temp, output: output, status: 0, error: nil) }
                return
            }
            let r = FFmpegRunner.run(t.ffmpeg, args: plan.args, duration: plan.duration,
                                     register: { self.setProcess($0) },
                                     progress: { v in DispatchQueue.main.async { self.setMergeProgress(ids, v) } })
            if let l = list { try? FileManager.default.removeItem(at: l) }
            DispatchQueue.main.async { self.completeMerge(ids, temp: temp, output: output, status: r.status, error: r.error) }
        }
    }

    private func setMergeProgress(_ ids: [UUID], _ v: Double) {
        for id in ids { if let i = jobs.firstIndex(where: { $0.id == id }), jobs[i].state.isRunning { jobs[i].state = .running(v) } }
        forecastText = currentTemp.flatMap { MontageModel.exportForecast(v, since: runStart, temp: $0) }
    }

    private func completeMerge(_ ids: [UUID], temp: URL, output: URL, status: Int32, error: String?) {
        setProcess(nil)
        currentTemp = nil
        forecastText = nil
        let fm = FileManager.default
        var state: JobState
        if stopRequested {
            try? fm.removeItem(at: temp)
            state = .cancelled
        } else if status != 0 {
            try? fm.removeItem(at: temp)
            state = .failed(error ?? LF("vid.ffmpegError", String(status)))
        } else {
            do {
                try fm.moveItem(at: temp, to: output)
                state = .done(output: output, size: fileSize(output))
                convertedInRun += 1
            } catch {
                try? fm.removeItem(at: temp)
                state = .failed(error.localizedDescription)
            }
        }
        if case .done = state {
            // результат один: он показан в строке первого файла, остальные склеенные строки убираются
            if let i = jobs.firstIndex(where: { $0.id == ids[0] }) { jobs[i].state = state }
            let rest = Set(ids.dropFirst())
            jobs.removeAll { rest.contains($0.id) }
        } else {
            for id in ids { if let i = jobs.firstIndex(where: { $0.id == id }) { jobs[i].state = state } }
        }
        finishRun()
    }

    private func finishRun() {
        let finishedNormally = !stopRequested && convertedInRun > 0
        isRunning = false
        currentTemp = nil
        if finishedNormally {
            NSSound(named: NSSound.Name("Glass"))?.play()
            NSApp.requestUserAttention(.informationalRequest)
        }
    }

    /// «имя первого файла (склеено).ext», а если занято — с номером
    private static func mergedURL(_ first: URL, in dir: URL, ext: String) -> URL {
        let base = first.deletingPathExtension().lastPathComponent + " (" + L("vid.merge.suffix") + ")"
        let fm = FileManager.default
        var candidate = dir.appendingPathComponent(base + "." + ext)
        var n = 2
        while fm.fileExists(atPath: candidate.path) {
            candidate = dir.appendingPathComponent("\(base) \(n).\(ext)")
            n += 1
        }
        return candidate
    }

    /// Без перекомпрессии: поток копируется как есть, файлы должны совпадать по кодеку, размеру кадра и наличию звука
    private static func makeCopyMergePlan(inputs: [URL], infos: [MediaInfo], output: URL) throws -> (plan: Plan, list: URL) {
        let a = infos[0]
        for x in infos.dropFirst() where x.codec != a.codec || x.width != a.width || x.height != a.height || x.hasAudio != a.hasAudio {
            throw Failure(L("vid.merge.mismatch"))
        }
        let total = infos.compactMap { $0.duration }.reduce(0, +)
        let list = FileManager.default.temporaryDirectory.appendingPathComponent("merge-\(UUID().uuidString).txt")
        let text = inputs.map { "file '" + $0.path.replacingOccurrences(of: "'", with: "'\\''") + "'" }.joined(separator: "\n") + "\n"
        try text.write(to: list, atomically: true, encoding: .utf8)
        var args = ["-hide_banner", "-nostdin", "-y", "-f", "concat", "-safe", "0", "-i", list.path,
                    "-map", "0:v?", "-map", "0:a?", "-c", "copy", "-map_metadata", "0", "-map_chapters", "-1",
                    "-avoid_negative_ts", "make_zero"]
        let ext = output.pathExtension.lowercased()
        if ext == "mp4" || ext == "mov" || ext == "m4v" { args += ["-movflags", "+faststart"] }
        args += ["-progress", "pipe:1", "-nostats", "-loglevel", "error", output.path]
        return (Plan(args: args, duration: total > 0 ? total : nil), list)
    }

    /// С перекодированием: все файлы приводятся к кадру первого (с учётом выбранного размера) и кодируются выбранными настройками
    private static func makeEncodeMergePlan(_ t: FFTools, inputs: [URL], infos: [MediaInfo], output: URL, s: Settings) throws -> Plan {
        let f = s.format
        if f == .gif { throw Failure(L("vid.merge.gif")) }
        let total = infos.compactMap { $0.duration }.reduce(0, +)
        let n = inputs.count
        let allAudio = infos.allSatisfy { $0.hasAudio }
        var args = ["-hide_banner", "-nostdin", "-y"]
        for u in inputs { args += ["-i", u.path] }
        if f.hasAudio && s.sound == .only {
            let af = s.audioFormat
            guard t.has(encoder: af.encoder) else { throw Failure(LF("common.noEncoder", af.encoder)) }
            guard allAudio else { throw Failure(L("aud.noAudio")) }
            var parts: [String] = []
            var pads = ""
            for i in 0..<n { parts.append("[\(i):a:0]aresample=48000[a\(i)]"); pads += "[a\(i)]" }
            parts.append("\(pads)concat=n=\(n):v=0:a=1[ac]")
            args += ["-filter_complex", parts.joined(separator: ";"), "-vn", "-map", "[ac]", "-map_metadata", "0"]
            args += af.encodeArgs(kbps: s.audioKbps)
            args += ["-progress", "pipe:1", "-nostats", "-loglevel", "error", "-f", af.muxer, output.path]
            return Plan(args: args, duration: total > 0 ? total : nil)
        }
        let videoEncoder: String
        switch f {
        case .webm: videoEncoder = "libvpx-vp9"
        case .avi: videoEncoder = "mpeg4"
        default: videoEncoder = s.codec == .hevc ? "libx265" : "libx264"
        }
        guard t.has(encoder: videoEncoder) else { throw Failure(LF("common.noEncoder", videoEncoder)) }
        if s.resizeInvalid { throw Failure(L("vid.resize.bad")) }
        let audio = f.hasAudio && allAudio && s.sound == .both
        if audio && f == .webm { guard t.has(encoder: "libopus") else { throw Failure(LF("common.noEncoder", "libopus")) } }
        if audio && f == .avi { guard t.has(encoder: "libmp3lame") else { throw Failure(LF("common.noEncoder", "libmp3lame")) } }
        // кадр результата — кадр первого файла (с учётом поворота), уменьшенный по выбранному размеру, стороны чётные
        var w0 = infos[0].width ?? 1920, h0 = infos[0].height ?? 1080
        if Int(abs(infos[0].rotation).rounded()) % 180 == 90 { swap(&w0, &h0) }
        var k = 1.0
        if let b = s.box { k = min(1, Double(b.w) / Double(w0), Double(b.h) / Double(h0)) }
        else if let side = s.size.side { k = min(1, Double(side) / Double(max(1, min(w0, h0)))) }
        let W = max(2, Int(Double(w0) * k) / 2 * 2), H = max(2, Int(Double(h0) * k) / 2 * 2)
        // частота кадров результата — первого файла: без неё у файлов с разной частотой кадров кодек AVI не открывается
        var fps = 30.0
        let rate = capture(t.ffprobe, ["-v", "error", "-select_streams", "v:0", "-show_entries", "stream=r_frame_rate",
                                       "-of", "default=nw=1:nk=1", inputs[0].path]).text.trimmingCharacters(in: .whitespacesAndNewlines)
        let rp = rate.split(separator: "/").compactMap { Double($0) }
        if rp.count == 2, rp[1] > 0, rp[0] / rp[1] >= 1, rp[0] / rp[1] <= 120 { fps = rp[0] / rp[1] }
        else if rp.count == 1, rp[0] >= 1, rp[0] <= 120 { fps = rp[0] }
        var parts: [String] = []
        var cat = ""
        for i in 0..<n {
            parts.append("[\(i):v:0]scale=\(W):\(H):force_original_aspect_ratio=decrease:flags=lanczos,pad=\(W):\(H):(ow-iw)/2:(oh-ih)/2,setsar=1,format=yuv420p[v\(i)]")
            cat += "[v\(i)]"
            if audio { parts.append("[\(i):a:0]aresample=48000,aformat=channel_layouts=stereo[a\(i)]"); cat += "[a\(i)]" }
        }
        parts.append("\(cat)concat=n=\(n):v=1:a=\(audio ? 1 : 0)[vo]" + (audio ? "[ao]" : ""))
        args += ["-filter_complex", parts.joined(separator: ";"), "-map", "[vo]"] + (audio ? ["-map", "[ao]"] : [])
        args += VideoConverter.videoEncodeArgs(f, codec: s.codec, quality: s.quality, videoKbps: s.videoKbps)
        if audio { args += VideoConverter.audioEncodeArgs(f, quality: s.quality) } else { args += ["-an"] }
        args += ["-r", String(format: "%.3f", fps), "-map_metadata", "0", "-map_chapters", "-1"]
        if f == .mp4 || f == .mov { args += ["-movflags", "+faststart"] }
        args += ["-progress", "pipe:1", "-nostats", "-loglevel", "error", "-f", f.muxer, output.path]
        return Plan(args: args, duration: total > 0 ? total : nil)
    }
}

extension VideoConverter {
    /// Прогноз размера до начала работы по настройкам (по среднему числу бит на пиксель, как при выводе в «Монтаже»):
    /// готовые файлы очереди, длительность берётся с учётом вырезанных кусков
    var sizeEstimate: String? {
        let waiting = jobs.filter { $0.state == .waiting }
        guard !waiting.isEmpty else { return nil }
        if mergeAll && mergeCopy {
            let bytes = waiting.reduce(Int64(0)) { $0 + $1.inputSize }
            return Tf("Размер файла ≈ %@", ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file))
        }
        var bits = 0.0
        var known = 0
        for j in waiting {
            guard let d0 = j.duration, d0 > 0 else { continue }
            let dur = j.edit.isActive ? j.edit.keptDuration(d0) : d0
            known += 1
            if format.hasAudio && sound == .only {
                let kbps: Double
                switch audioFormat {
                case .wav, .aiff: kbps = 1411
                case .flac: kbps = 800
                default: kbps = Double(audioKbps)
                }
                bits += kbps * 1000 * dur
                continue
            }
            var w = Double(j.width ?? 1920), h = Double(j.height ?? 1080)
            if let side = size.side, h > Double(side) { w = (w * Double(side) / h).rounded(); h = Double(side) }
            else if size == .custom, let b = resizeBox {
                let k = min(1, Double(b.w) / max(1, w), Double(b.h) / max(1, h))
                w = (w * k).rounded(); h = (h * k).rounded()
            }
            var bpp: Double
            switch quality { case .best: bpp = 0.12; case .transparent: bpp = 0.07; case .small: bpp = 0.045 }
            switch format {
            case .gif: bpp = 0.35
            case .avi: bpp *= 2.2
            case .webm: bpp *= 0.8
            default: if codec == .hevc { bpp *= 0.6 }
            }
            var v = w * h * (j.fps ?? 30) * bpp * dur
            if let k = videoKbps { v = Double(k) * 1000 * dur }
            bits += v
            if format.hasAudio && sound != .muted && format != .gif { bits += (quality == .small ? 128_000 : 160_000) * dur }
        }
        guard known > 0, bits > 0 else { return nil }
        return Tf("Размер файла ≈ %@", ByteCountFormatter.string(fromByteCount: Int64(bits / 8), countStyle: .file))
    }
}
