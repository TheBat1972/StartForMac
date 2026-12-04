import SwiftUI
import AppKit
import Combine
import UniformTypeIdentifiers

// MARK: - Анализатор медиафайлов
// Всё, что можно узнать про аудио- и видеофайл: контейнер, дорожки, кодеки, цвет, HDR, битрейт по времени, громкость, тишина, ошибки.
// Структуру читает ffprobe, звук измеряет ffmpeg (ebur128, astats, silencedetect). Оба скачиваются сами (как для «Загрузки и конвертации»).

struct MAField: Hashable { let k: String; let v: String }

struct MAVerdict: Identifiable {
    let id = UUID()
    let level: Int          // 0 сведения, 1 хорошо, 2 внимание, 3 плохо
    let text: String
    var symbol: String { ["info.circle.fill", "checkmark.circle.fill", "exclamationmark.triangle.fill", "xmark.octagon.fill"][level] }
    var color: Color { [Color.blue, Color.green, Color.orange, Color.red][level] }
}

struct MAStream: Identifiable {
    let id: Int
    let kind: String        // video, audio, subtitle, data, attachment
    let title: String
    let fields: [MAField]
    var symbol: String {
        switch kind {
        case "video": return "film"
        case "audio": return "waveform"
        case "subtitle": return "captions.bubble"
        case "attachment": return "paperclip"
        default: return "doc.text"
        }
    }
}

struct MAReport {
    var rawJSON = ""
    var file: [MAField] = []
    var streams: [MAStream] = []
    var chapters: [String] = []
    var tags: [MAField] = []
    var verdicts: [MAVerdict] = []
    // для списка и таблицы
    var container = ""
    var duration: Double = 0
    var size: Int64 = 0
    var bitrate: Double = 0
    var vcodec = ""
    var resolution = ""
    var fps = ""
    var acodec = ""
    var channels = ""
    var hasVideo = false
    var hasAudio = false
}

struct MAMeasure {
    var fields: [MAField] = []
    var verdicts: [MAVerdict] = []
    var waveform: [Float] = []
}

final class MAItem: ObservableObject, Identifiable {
    let url: URL
    let id = UUID()
    @Published var report: MAReport?
    @Published var error: String?
    @Published var graph: [Double] = []
    @Published var graphNote = ""
    @Published var measure: MAMeasure?
    @Published var measuring = false
    @Published var checking = false
    @Published var progress: Double = 0
    @Published var integrity: [MAVerdict] = []
    var process: Process?
    var cancelled = false

    init(url: URL) { self.url = url }

    var name: String { url.lastPathComponent }
}

// MARK: Разбор ffprobe

enum MAProbe {
    private static func str(_ d: [String: Any], _ k: String) -> String? {
        if let s = d[k] as? String { return (s.isEmpty || s == "N/A" || s == "unknown") ? nil : s }
        if let n = d[k] as? NSNumber { return n.stringValue }
        return nil
    }
    private static func num(_ d: [String: Any], _ k: String) -> Double? { str(d, k).flatMap { Double($0) } }

    static func bps(_ v: Double) -> String {
        v >= 1_000_000 ? String(format: "%.2f ", v / 1_000_000) + T("Мбит/с") : String(format: "%.0f ", v / 1000) + T("кбит/с")
    }

    private static func fraction(_ s: String?) -> Double? {
        guard let s = s else { return nil }
        let p = s.split(separator: "/")
        if p.count == 2, let a = Double(p[0]), let b = Double(p[1]), b != 0 { return a / b }
        return Double(s)
    }

    private static func fpsText(_ v: Double) -> String {
        abs(v - v.rounded()) < 0.005 ? String(format: "%.0f", v) : String(format: "%.3f", v)
    }

    private static func flag(_ d: [String: Any], _ k: String) -> Bool {
        ((d["disposition"] as? [String: Any])?[k] as? NSNumber)?.intValue == 1
    }

    static func analyze(_ t: FFTools, _ url: URL) -> MAReport? {
        let raw = capture(t.ffprobe, ["-v", "error", "-show_format", "-show_streams", "-show_chapters", "-of", "json", url.path]).text
        guard let data = raw.data(using: .utf8),
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              (root["streams"] as? [[String: Any]])?.isEmpty == false || root["format"] != nil else { return nil }
        var r = MAReport()
        r.rawJSON = raw
        let fmt = (root["format"] as? [String: Any]) ?? [:]
        let streams = (root["streams"] as? [[String: Any]]) ?? []
        let at = try? FileManager.default.attributesOfItem(atPath: url.path)
        r.size = (at?[.size] as? NSNumber)?.int64Value ?? Int64(num(fmt, "size") ?? 0)
        r.duration = num(fmt, "duration") ?? 0
        r.bitrate = num(fmt, "bit_rate") ?? 0
        r.container = str(fmt, "format_long_name") ?? str(fmt, "format_name") ?? ""
        let fmtName = str(fmt, "format_name") ?? ""

        // файл
        var f: [MAField] = [MAField(k: T("Имя"), v: url.lastPathComponent), MAField(k: T("Путь"), v: url.path),
                            MAField(k: T("Размер файла"), v: formatBytes(r.size) + String(format: " (%lld %@)", r.size, T("байт")))]
        if !r.container.isEmpty { f.append(MAField(k: T("Контейнер"), v: r.container + (fmtName.isEmpty ? "" : " [\(fmtName)]"))) }
        if r.duration > 0 { f.append(MAField(k: T("Длительность"), v: formatTime(r.duration, precise: true))) }
        if r.bitrate > 0 { f.append(MAField(k: T("Общий битрейт"), v: bps(r.bitrate))) }
        f.append(MAField(k: T("Дорожек"), v: "\(streams.count)"))
        if let d = at?[.modificationDate] as? Date { f.append(MAField(k: T("Изменён"), v: DateFormatter.localizedString(from: d, dateStyle: .medium, timeStyle: .medium))) }
        if let d = at?[.creationDate] as? Date { f.append(MAField(k: T("Создан"), v: DateFormatter.localizedString(from: d, dateStyle: .medium, timeStyle: .medium))) }
        r.file = f
        var ftags: [MAField] = []
        if let tags = fmt["tags"] as? [String: Any] {
            for k in tags.keys.sorted() { if let v = tags[k] as? String, !v.isEmpty { ftags.append(MAField(k: k, v: v)) } }
        }
        r.tags = ftags

        // главы
        for c in (root["chapters"] as? [[String: Any]]) ?? [] {
            let st = num(c, "start_time") ?? 0
            let title = ((c["tags"] as? [String: Any])?["title"] as? String) ?? ""
            r.chapters.append(formatTime(st) + "  " + title)
        }

        // дорожки
        var v: [MAVerdict] = []
        var firstV: [String: Any]?, firstA: [String: Any]?
        var vIndex = 0, aIndex = 0, sIndex = 0
        for st in streams {
            let kind = str(st, "codec_type") ?? "data"
            let idx = Int(num(st, "index") ?? Double(r.streams.count))
            var fields: [MAField] = []
            let codecName = str(st, "codec_name") ?? "?"
            var codec = (str(st, "codec_long_name") ?? codecName)
            if let p = str(st, "profile") { codec += " (\(p))" }
            fields.append(MAField(k: T("Кодек"), v: codec))
            if let tag = str(st, "codec_tag_string"), !tag.hasPrefix("[0]") { fields.append(MAField(k: T("Метка кодека"), v: tag)) }
            var title = ""
            switch kind {
            case "video":
                vIndex += 1
                title = T("Видео") + " #\(vIndex)"
                let isCover = flag(st, "attached_pic")
                if isCover { title = T("Обложка") }
                if firstV == nil && !isCover { firstV = st }
                let w = Int(num(st, "width") ?? 0), h = Int(num(st, "height") ?? 0)
                var rot = num(st, "rotation") ?? 0
                for sd in (st["side_data_list"] as? [[String: Any]]) ?? [] { if let x = num(sd, "rotation") { rot = x } }
                if let tags = st["tags"] as? [String: Any], let x = (tags["rotate"] as? String).flatMap(Double.init) { rot = x }
                if w > 0 && h > 0 {
                    var res = "\(w)×\(h)"
                    if let dar = str(st, "display_aspect_ratio") { res += "  (\(dar))" }
                    fields.append(MAField(k: T("Разрешение"), v: res))
                    if !isCover && r.resolution.isEmpty { r.resolution = "\(w)×\(h)" }
                }
                if let sar = str(st, "sample_aspect_ratio"), sar != "1:1", sar != "0:1" { fields.append(MAField(k: T("Пропорции пикселя"), v: sar)) }
                let avg = fraction(str(st, "avg_frame_rate")), rf = fraction(str(st, "r_frame_rate"))
                if let a = avg, a > 0 {
                    var t = fpsText(a) + " " + T("кадр/с")
                    if let rr = rf, rr > 0, abs(rr - a) / a > 0.02 { t += "  · " + T("переменная") + " (\(fpsText(rr)) / \(fpsText(a)))" }
                    fields.append(MAField(k: T("Частота кадров"), v: t))
                    if !isCover && r.fps.isEmpty { r.fps = fpsText(a) }
                    if let rr = rf, rr > 0, abs(rr - a) / a > 0.02, !isCover {
                        v.append(MAVerdict(level: 2, text: T("Переменная частота кадров: при монтаже и в некоторых плеерах возможен рассинхрон звука")))
                    }
                }
                if let b = num(st, "bit_rate") { fields.append(MAField(k: T("Битрейт"), v: bps(b))) }
                if let pf = str(st, "pix_fmt") { fields.append(MAField(k: T("Пиксельный формат"), v: pf)) }
                let depth = str(st, "bits_per_raw_sample") ?? (str(st, "pix_fmt").map { $0.contains("10") ? "10" : ($0.contains("12") ? "12" : "8") } ?? "")
                if !depth.isEmpty { fields.append(MAField(k: T("Глубина цвета"), v: depth + " " + T("бит"))) }
                var color: [String] = []
                for k in ["color_space", "color_primaries", "color_transfer", "color_range"] { if let x = str(st, k) { color.append(x) } }
                if !color.isEmpty { fields.append(MAField(k: T("Цвет"), v: color.joined(separator: " · "))) }
                let tr = str(st, "color_transfer") ?? ""
                var hdr = ""
                if tr == "smpte2084" { hdr = "HDR10 (PQ)" } else if tr == "arib-std-b67" { hdr = "HLG" }
                for sd in (st["side_data_list"] as? [[String: Any]]) ?? [] {
                    if let ty = str(sd, "side_data_type"), ty.contains("DOVI") || ty.contains("Dolby") { hdr = (hdr.isEmpty ? "" : hdr + " + ") + "Dolby Vision" }
                }
                if !hdr.isEmpty { fields.append(MAField(k: "HDR", v: hdr)); if !isCover { v.append(MAVerdict(level: 0, text: T("Видео в HDR: ") + hdr + T(". На обычном экране цвета без преобразования выглядят блёклыми"))) } }
                if let fo = str(st, "field_order"), fo != "progressive" {
                    fields.append(MAField(k: T("Развёртка"), v: fo))
                    if !isCover && fo != "unknown" { v.append(MAVerdict(level: 2, text: T("Чересстрочная развёртка: для монтажа и современных экранов лучше убрать (деинтерлейс)"))) }
                } else if str(st, "field_order") == "progressive" { fields.append(MAField(k: T("Развёртка"), v: T("прогрессивная"))) }
                if rot != 0 {
                    fields.append(MAField(k: T("Поворот"), v: "\(Int(rot))°"))
                    if !isCover { v.append(MAVerdict(level: 0, text: T("В файле записан поворот кадра: ") + "\(Int(rot))°")) }
                }
                if let n = str(st, "nb_frames") { fields.append(MAField(k: T("Кадров"), v: n)) }
                if let l = str(st, "level") { fields.append(MAField(k: T("Уровень"), v: l)) }
                if let b = str(st, "has_b_frames") { fields.append(MAField(k: T("B-кадры (задержка)"), v: b)) }
                if !isCover && r.vcodec.isEmpty { r.vcodec = codecName.uppercased(); r.hasVideo = true }
                // скорость данных на пиксель: ниже 0,04 бит на пиксель кадра — заметные искажения
                if !isCover, let b = num(st, "bit_rate") ?? (r.bitrate > 0 ? r.bitrate * 0.9 : nil), let a = avg, a > 0, w > 0, h > 0 {
                    let bpp = b / (Double(w * h) * a)
                    let efficient = ["hevc", "av1", "vp9"].contains(codecName)
                    let limit = efficient ? 0.03 : 0.05
                    if bpp < limit { v.append(MAVerdict(level: 2, text: T("Битрейт низкий для такого разрешения и частоты кадров: возможны заметные искажения"))) }
                }
            case "audio":
                aIndex += 1
                title = T("Звук") + " #\(aIndex)"
                if firstA == nil { firstA = st }
                if let sr = num(st, "sample_rate") { fields.append(MAField(k: T("Частота дискретизации"), v: String(format: "%.1f", sr / 1000).replacingOccurrences(of: ".0", with: "") + " " + T("кГц"))) }
                let bits = str(st, "bits_per_raw_sample") ?? str(st, "bits_per_sample").flatMap { $0 == "0" ? nil : $0 }
                if let b = bits { fields.append(MAField(k: T("Разрядность"), v: b + " " + T("бит"))) }
                else if let sf = str(st, "sample_fmt") { fields.append(MAField(k: T("Формат отсчёта"), v: sf)) }
                let ch = Int(num(st, "channels") ?? 0)
                if ch > 0 {
                    var c = "\(ch)"
                    if let l = str(st, "channel_layout") { c += " (\(l))" }
                    fields.append(MAField(k: T("Каналы"), v: c))
                    if r.channels.isEmpty { r.channels = str(st, "channel_layout") ?? "\(ch)" }
                }
                if let b = num(st, "bit_rate") { fields.append(MAField(k: T("Битрейт"), v: bps(b))) }
                if r.acodec.isEmpty { r.acodec = codecName.uppercased(); r.hasAudio = true }
            case "subtitle":
                sIndex += 1
                title = T("Субтитры") + " #\(sIndex)"
            case "attachment":
                title = T("Вложение")
                if let fn = (st["tags"] as? [String: Any])?["filename"] as? String { fields.append(MAField(k: T("Имя"), v: fn)) }
            default:
                title = T("Данные")
            }
            if let d = num(st, "duration"), kind != "attachment" { fields.append(MAField(k: T("Длительность"), v: formatTime(d, precise: true))) }
            if let s0 = num(st, "start_time"), abs(s0) > 0.001, kind != "attachment" { fields.append(MAField(k: T("Начало (сдвиг)"), v: String(format: "%.3f ", s0) + T("с"))) }
            if let tags = st["tags"] as? [String: Any] {
                if let l = tags["language"] as? String, l != "und" { fields.append(MAField(k: T("Язык"), v: l)) }
                if let n = tags["title"] as? String ?? tags["handler_name"] as? String, !n.isEmpty { fields.append(MAField(k: T("Название"), v: n)) }
            }
            var flags: [String] = []
            if flag(st, "default") { flags.append(T("по умолчанию")) }
            if flag(st, "forced") { flags.append(T("принудительная")) }
            if flag(st, "hearing_impaired") { flags.append(T("для слабослышащих")) }
            if flag(st, "attached_pic") { flags.append(T("картинка-обложка")) }
            if !flags.isEmpty { fields.append(MAField(k: T("Признаки"), v: flags.joined(separator: ", "))) }
            r.streams.append(MAStream(id: idx, kind: kind, title: title + " · " + codecName.uppercased(), fields: fields))
        }

        // выводы по файлу
        let isMovMp4 = fmtName.contains("mov") || fmtName.contains("mp4")
        let vc = (firstV.flatMap { str($0, "codec_name") }) ?? ""
        let ac = (firstA.flatMap { str($0, "codec_name") }) ?? ""
        if r.hasVideo || r.hasAudio {
            let vOK = vc.isEmpty || ["h264", "hevc"].contains(vc)
            let aOK = ac.isEmpty || ["aac", "alac", "mp3", "ac3", "eac3", "pcm_s16le", "pcm_s24le"].contains(ac)
            let cOK = isMovMp4 || fmtName.contains("mp3") || fmtName.contains("wav") || fmtName.contains("aiff") || fmtName.contains("ipod")
            if vOK && aOK && cOK { v.append(MAVerdict(level: 1, text: T("По формату воспроизводится на iPhone и iPad без конвертации"))) }
            else {
                var why: [String] = []
                if !cOK { why.append(T("контейнер ") + (fmtName.split(separator: ",").first.map(String.init) ?? "?")) }
                if !vOK { why.append(T("видеокодек ") + vc.uppercased()) }
                if !aOK { why.append(T("звуковой кодек ") + ac.uppercased()) }
                v.append(MAVerdict(level: 2, text: T("На iPhone и iPad может не открыться: ") + why.joined(separator: ", ")))
            }
        }
        if r.hasVideo, let a = firstA, (num(a, "channels") ?? 2) == 1 { v.append(MAVerdict(level: 0, text: T("Звук моно"))) }
        if let fv = firstV, let fa = firstA {
            let sv = num(fv, "start_time") ?? 0, sa = num(fa, "start_time") ?? 0
            if abs(sv - sa) > 0.1 { v.append(MAVerdict(level: 2, text: String(format: T("Звук и видео начинаются с разницей %.2f с: возможен рассинхрон"), abs(sv - sa)))) }
            if let dv = num(fv, "duration"), let da = num(fa, "duration"), abs(dv - da) > 0.5 {
                v.append(MAVerdict(level: 2, text: String(format: T("Длительность видео (%.1f с) и звука (%.1f с) не совпадает"), dv, da)))
            }
        }
        if !r.chapters.isEmpty { v.append(MAVerdict(level: 0, text: Tf("В файле есть главы: %@", "\(r.chapters.count)"))) }
        if streams.contains(where: { flag($0, "attached_pic") }) { v.append(MAVerdict(level: 0, text: T("В файле есть обложка"))) }
        if r.duration <= 0 { v.append(MAVerdict(level: 2, text: T("Длительность в файле не указана: он мог быть записан не до конца"))) }
        if v.isEmpty { v.append(MAVerdict(level: 1, text: T("Замечаний по структуре файла нет"))) }
        r.verdicts = v
        return r
    }

    /// Скорость данных по секундам и сведения о ключевых кадрах (первая видеодорожка, а если видео нет — звук)
    static func graph(_ t: FFTools, _ url: URL, duration: Double, audioOnly: Bool) -> (values: [Double], note: String) {
        let out = capture(t.ffprobe, ["-v", "error", "-select_streams", audioOnly ? "a:0" : "v:0",
                                      "-show_entries", "packet=pts_time,size,flags", "-of", "csv=p=0", url.path]).text
        var pts: [(Double, Double)] = []
        var keys = 0
        out.enumerateLines { line, _ in
            let p = line.split(separator: ",")
            guard p.count >= 2, let t = Double(p[0]), let s = Double(p[1]) else { return }
            pts.append((t, s))
            if p.count >= 3, p[2].hasPrefix("K") { keys += 1 }
        }
        guard !pts.isEmpty else { return ([], "") }
        let total = max(duration, pts.map { $0.0 }.max() ?? 0, 1)
        let n = min(300, max(10, Int(total)))
        let width = total / Double(n)
        var buckets = [Double](repeating: 0, count: n)
        for (t, s) in pts { buckets[min(n - 1, max(0, Int(t / width)))] += s }
        let values = buckets.map { $0 * 8 / width / 1000 }       // кбит/с
        var note = ""
        if !audioOnly && keys > 0 {
            note = Tf("Ключевых кадров: %@, в среднем раз в %@ с", "\(keys)", String(format: "%.1f", total / Double(keys)))
        }
        return (values, note)
    }
}

// MARK: Измерения звука и проверка целостности

enum MAMeasureTool {
    private static func match(_ text: String, _ pattern: String) -> String? {
        guard let r = text.range(of: pattern, options: .regularExpression) else { return nil }
        let s = String(text[r])
        guard let n = s.range(of: #"-?(?:\d+\.?\d*|inf)"#, options: .regularExpression, range: s.range(of: ":").map { $0.upperBound..<s.endIndex }) else { return nil }
        return String(s[n])
    }

    /// Запускает ffmpeg и собирает сообщения (stderr) и данные (stdout); прогресс — по строкам out_time_us в stderr
    private static func run(_ item: MAItem, _ t: FFTools, args: [String], duration: Double,
                            wantData: Bool, progress: @escaping (Double) -> Void) -> (log: String, data: Data) {
        let p = Process()
        p.executableURL = t.ffmpeg
        p.arguments = args
        let out = Pipe(), err = Pipe()
        p.standardOutput = out
        p.standardError = err
        p.standardInput = FileHandle.nullDevice
        let lock = NSLock()
        var log = Data()
        var pcm = Data()
        err.fileHandleForReading.readabilityHandler = { h in
            let d = h.availableData
            guard !d.isEmpty else { return }
            lock.lock(); log.append(d); lock.unlock()
            if duration > 0, let s = String(data: d, encoding: .utf8) {
                var last: Double?
                for line in s.split(separator: "\n") where line.hasPrefix("out_time_us=") {
                    if let us = Double(line.dropFirst(12)) { last = us / 1_000_000 }
                }
                if let l = last { progress(min(1, l / duration)) }
            }
        }
        out.fileHandleForReading.readabilityHandler = { h in
            let d = h.availableData
            guard !d.isEmpty else { return }
            if wantData { lock.lock(); pcm.append(d); lock.unlock() }
        }
        item.process = p
        do { try p.run() } catch { return ("", Data()) }
        p.waitUntilExit()
        err.fileHandleForReading.readabilityHandler = nil
        out.fileHandleForReading.readabilityHandler = nil
        // дочитываем остаток
        let rest = err.fileHandleForReading.readDataToEndOfFile()
        let rest2 = out.fileHandleForReading.readDataToEndOfFile()
        lock.lock()
        log.append(rest)
        if wantData { pcm.append(rest2) }
        lock.unlock()
        item.process = nil
        return (String(decoding: log, as: UTF8.self), pcm)
    }

    static func measure(_ item: MAItem, _ t: FFTools, duration: Double, progress: @escaping (Double) -> Void) -> MAMeasure? {
        let args = ["-nostdin", "-hide_banner", "-nostats", "-progress", "pipe:2", "-i", item.url.path,
                    "-map", "0:a:0", "-af", "ebur128=peak=true:framelog=quiet,astats=metadata=0,silencedetect=n=-50dB:d=2", "-f", "null", "-",
                    "-map", "0:a:0", "-ac", "1", "-ar", "4000", "-f", "s16le", "pipe:1"]
        let res = run(item, t, args: args, duration: duration, wantData: true, progress: progress)
        if item.cancelled { return nil }
        let log = res.log
        var m = MAMeasure()
        var f: [MAField] = []
        var v: [MAVerdict] = []

        let integrated = match(log, #"I:\s+-?(?:\d+\.?\d*|inf)\s+LUFS"#)
        let lra = match(log, #"LRA:\s+\d+\.?\d*\s+LU"#)
        var truePeak: String?
        if let r = log.range(of: "True peak:", options: .backwards) { truePeak = match(String(log[r.lowerBound...]), #"Peak:\s+-?(?:\d+\.?\d*|inf)\s+dBFS"#) }
        var tail = log
        if let r = log.range(of: "Overall", options: .backwards) { tail = String(log[r.lowerBound...]) }
        let peak = match(tail, #"Peak level dB:\s+-?(?:\d+\.?\d*|inf)"#)
        let rms = match(tail, #"RMS level dB:\s+-?(?:\d+\.?\d*|inf)"#)
        let dyn = match(tail, #"Dynamic range:\s+\d+\.?\d*"#)
        let flat = match(tail, #"Flat factor:\s+\d+\.?\d*"#)
        let peakCount = match(tail, #"Peak count:\s+\d+\.?\d*"#)

        if let i = integrated { f.append(MAField(k: T("Громкость (интегральная)"), v: i + " LUFS")) }
        if let l = lra { f.append(MAField(k: T("Диапазон громкости (LRA)"), v: l + " LU")) }
        if let tp = truePeak { f.append(MAField(k: T("Истинный пик"), v: tp + " dBTP")) }
        if let p = peak { f.append(MAField(k: T("Пик сигнала"), v: p + " dBFS")) }
        if let r = rms { f.append(MAField(k: T("Средний уровень (RMS)"), v: r + " dB")) }
        if let d = dyn { f.append(MAField(k: T("Динамический диапазон"), v: d + " dB")) }
        if let c = peakCount { f.append(MAField(k: T("Число пиковых отсчётов"), v: c)) }
        if let fl = flat { f.append(MAField(k: T("Плоские участки (срез)"), v: fl)) }

        // тишина
        var silent = 0.0, parts = 0
        var openStart: Double?
        log.enumerateLines { line, _ in
            if let r = line.range(of: "silence_start: ") { openStart = Double(line[r.upperBound...].trimmingCharacters(in: .whitespaces)) }
            if let r = line.range(of: "silence_duration: ") {
                if let d = Double(line[r.upperBound...].trimmingCharacters(in: .whitespaces)) { silent += d; parts += 1 }
                openStart = nil
            }
        }
        if let st = openStart, duration > st { silent += duration - st; parts += 1 }
        f.append(MAField(k: T("Тишина (ниже −50 dB, от 2 с)"), v: parts == 0 ? T("нет") : Tf("%@ с, участков: %@", String(format: "%.1f", silent), "\(parts)")))

        // оценки
        if let iv = integrated.flatMap(Double.init) {
            if iv > -9 { v.append(MAVerdict(level: 2, text: T("Очень громко: возможна перегрузка и «задавленная» динамика"))) }
            else if iv > -16 && iv <= -12 { v.append(MAVerdict(level: 1, text: T("Громкость близка к уровню стриминговых сервисов (около −14 LUFS)"))) }
            else if abs(iv + 23) <= 1 { v.append(MAVerdict(level: 1, text: T("Громкость соответствует нормам вещания (−23 LUFS)"))) }
            else if iv < -30 { v.append(MAVerdict(level: 2, text: T("Очень тихо: звук стоит поднять"))) }
        }
        if let tp = truePeak.flatMap(Double.init), tp > -1 { v.append(MAVerdict(level: 2, text: T("Истинный пик выше −1 dBTP: при сжатии возможны искажения"))) }
        if let pc = peakCount.flatMap(Double.init), pc > 10, let pk = peak.flatMap(Double.init), pk > -0.2 {
            v.append(MAVerdict(level: 3, text: T("Похоже на клиппинг: есть множество отсчётов на предельном уровне")))
        }
        if let fl = flat.flatMap(Double.init), fl > 1 { v.append(MAVerdict(level: 3, text: T("Есть плоские участки сигнала: звук срезан (перегружен)"))) }
        if duration > 0, silent / duration > 0.2 { v.append(MAVerdict(level: 2, text: Tf("Тишины больше пятой части файла: %@ с", String(format: "%.0f", silent)))) }
        if v.isEmpty && !f.isEmpty { v.append(MAVerdict(level: 1, text: T("Проблем с уровнем звука не найдено"))) }
        if f.isEmpty { return nil }

        // форма волны: 900 столбиков по максимуму модуля
        let samples = res.data.count / 2
        if samples > 0 {
            let n = 900
            var peaks = [Float](repeating: 0, count: n)
            res.data.withUnsafeBytes { (raw: UnsafeRawBufferPointer) in
                let p = raw.bindMemory(to: Int16.self)
                for i in 0..<samples {
                    let b = min(n - 1, i * n / samples)
                    let a = abs(Float(Int16(littleEndian: p[i]))) / 32768
                    if a > peaks[b] { peaks[b] = a }
                }
            }
            m.waveform = peaks
        }
        m.fields = f
        m.verdicts = v
        return m
    }

    /// Полное чтение файла: ошибки декодирования показывают обрезанный или повреждённый файл
    static func integrity(_ item: MAItem, _ t: FFTools, duration: Double, progress: @escaping (Double) -> Void) -> [MAVerdict] {
        let res = run(item, t, args: ["-nostdin", "-v", "error", "-progress", "pipe:2", "-i", item.url.path, "-f", "null", "-"],
                      duration: duration, wantData: false, progress: progress)
        if item.cancelled { return [] }
        var errs: [String] = []
        res.log.enumerateLines { line, _ in
            let l = line.trimmingCharacters(in: .whitespaces)
            if l.isEmpty || l.contains("=") && !l.contains(" ") { return }          // строки прогресса вида key=value
            if l.hasPrefix("progress") { return }
            errs.append(l)
        }
        if errs.isEmpty { return [MAVerdict(level: 1, text: T("Файл прочитан до конца без ошибок"))] }
        var out = [MAVerdict(level: 3, text: Tf("При чтении найдены ошибки: %@. Файл может быть повреждён или обрезан", "\(errs.count)"))]
        for e in errs.prefix(5) { out.append(MAVerdict(level: 0, text: String(e.prefix(200)))) }
        return out
    }
}

// MARK: Модель окна

final class MAModel: ObservableObject {
    static let shared = MAModel()
    @Published var items: [MAItem] = []
    @Published var selection: UUID?
    @Published var table = false
    private var bag = Set<AnyCancellable>()

    static let extensions: Set<String> = ["mp4", "mov", "m4v", "mkv", "avi", "webm", "wmv", "flv", "ts", "mts", "m2ts", "3gp", "mpg", "mpeg", "mxf",
                                          "mp3", "flac", "m4a", "aac", "wav", "ogg", "oga", "opus", "aiff", "aif", "wma", "ape", "alac", "caf", "ac3", "mka"]

    init() {
        // ffmpeg скачался — разбираем то, что ждало
        ToolsManager.shared.$tools.receive(on: DispatchQueue.main).sink { [weak self] t in
            if t != nil { self?.items.filter { $0.report == nil && $0.error == nil }.forEach { self?.probe($0) } }
        }.store(in: &bag)
    }

    var current: MAItem? { items.first { $0.id == selection } ?? items.first }

    func add(_ urls: [URL]) {
        var files: [URL] = []
        let fm = FileManager.default
        for u in urls {
            var isDir: ObjCBool = false
            guard fm.fileExists(atPath: u.path, isDirectory: &isDir) else { continue }
            if isDir.boolValue {
                if let en = fm.enumerator(at: u, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]) {
                    for case let f as URL in en where Self.extensions.contains(f.pathExtension.lowercased()) { files.append(f) }
                }
            } else { files.append(u) }
        }
        for f in files where !items.contains(where: { $0.url == f }) {
            let it = MAItem(url: f)
            items.append(it)
            if selection == nil { selection = it.id }
            probe(it)
        }
        if ToolsManager.shared.tools == nil { ToolsManager.shared.prepare() }
    }

    func remove(_ it: MAItem) {
        it.cancelled = true
        it.process?.terminate()
        items.removeAll { $0.id == it.id }
        if selection == it.id { selection = items.first?.id }
    }

    func clear() {
        items.forEach { $0.cancelled = true; $0.process?.terminate() }
        items = []
        selection = nil
    }

    func probe(_ it: MAItem) {
        guard let t = ToolsManager.shared.tools else { return }
        DispatchQueue.global(qos: .userInitiated).async {
            let r = MAProbe.analyze(t, it.url)
            DispatchQueue.main.async {
                if let r = r { it.report = r } else { it.error = T("Файл не распознан: это не аудио и не видео, либо он повреждён") }
            }
            guard let r = r else { return }
            let g = MAProbe.graph(t, it.url, duration: r.duration, audioOnly: !r.hasVideo)
            DispatchQueue.main.async { it.graph = g.values; it.graphNote = g.note }
        }
    }

    func measure(_ it: MAItem) {
        guard let t = ToolsManager.shared.tools, let r = it.report, !it.measuring, !it.checking else { return }
        guard r.hasAudio else { it.measure = MAMeasure(fields: [], verdicts: [MAVerdict(level: 0, text: T("В файле нет звуковой дорожки"))], waveform: []); return }
        it.cancelled = false
        it.measuring = true
        it.progress = 0
        it.measure = nil
        DispatchQueue.global(qos: .userInitiated).async {
            let m = MAMeasureTool.measure(it, t, duration: r.duration) { p in DispatchQueue.main.async { it.progress = p } }
            DispatchQueue.main.async {
                it.measuring = false
                if it.cancelled { return }
                it.measure = m ?? MAMeasure(fields: [], verdicts: [MAVerdict(level: 3, text: T("Не удалось измерить звук"))], waveform: [])
            }
        }
    }

    func checkIntegrity(_ it: MAItem) {
        guard let t = ToolsManager.shared.tools, let r = it.report, !it.measuring, !it.checking else { return }
        it.cancelled = false
        it.checking = true
        it.progress = 0
        it.integrity = []
        DispatchQueue.global(qos: .userInitiated).async {
            let v = MAMeasureTool.integrity(it, t, duration: r.duration) { p in DispatchQueue.main.async { it.progress = p } }
            DispatchQueue.main.async {
                it.checking = false
                if !it.cancelled { it.integrity = v }
            }
        }
    }

    func stop(_ it: MAItem) {
        it.cancelled = true
        it.process?.terminate()
        it.measuring = false
        it.checking = false
    }

    // MARK: отчёт

    func text(_ it: MAItem) -> String {
        guard let r = it.report else { return it.name }
        var s = "# " + it.name + "\n\n"
        func block(_ title: String, _ f: [MAField]) {
            guard !f.isEmpty else { return }
            s += "## " + title + "\n" + f.map { "\($0.k): \($0.v)" }.joined(separator: "\n") + "\n\n"
        }
        s += "## " + T("Выводы") + "\n" + (r.verdicts + (it.measure?.verdicts ?? []) + it.integrity).map { "- " + $0.text }.joined(separator: "\n") + "\n\n"
        block(T("Файл"), r.file)
        for st in r.streams { block("#\(st.id) " + st.title, st.fields) }
        if !r.chapters.isEmpty { s += "## " + T("Главы") + "\n" + r.chapters.joined(separator: "\n") + "\n\n" }
        block(T("Метаданные"), r.tags)
        if let m = it.measure { block(T("Измерения звука"), m.fields) }
        return s
    }

    func copyReport(_ it: MAItem) {
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(text(it), forType: .string)
    }

    func saveJSON(_ it: MAItem) {
        guard let r = it.report else { return }
        let sp = NSSavePanel()
        sp.allowedContentTypes = [.json]
        sp.nameFieldStringValue = it.url.deletingPathExtension().lastPathComponent + ".json"
        guard sp.runModal() == .OK, let u = sp.url else { return }
        var obj: [String: Any] = [:]
        if let d = r.rawJSON.data(using: .utf8), let j = try? JSONSerialization.jsonObject(with: d) { obj["ffprobe"] = j }
        if let m = it.measure { obj["audio"] = Dictionary(m.fields.map { ($0.k, $0.v) }, uniquingKeysWith: { a, _ in a }) }
        obj["verdicts"] = (r.verdicts + (it.measure?.verdicts ?? []) + it.integrity).map { $0.text }
        if let d = try? JSONSerialization.data(withJSONObject: obj, options: [.prettyPrinted, .sortedKeys]) { try? d.write(to: u) }
    }

    func pickFiles() {
        let p = NSOpenPanel()
        p.canChooseFiles = true
        p.canChooseDirectories = true
        p.allowsMultipleSelection = true
        p.message = T("Выберите аудио- и видеофайлы или папку")
        if p.runModal() == .OK { add(p.urls) }
    }
}

// MARK: Интерфейс

struct MAPanel: View {
    @ObservedObject var m: MAModel
    @ObservedObject var tools = ToolsManager.shared
    @State private var dropTargeted = false

    private func card<V: View>(_ title: String, _ symbol: String, @ViewBuilder _ content: () -> V) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            MZoneTitle(title: title, symbol: symbol)
            content()
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .mZone()
    }

    private func fields(_ f: [MAField]) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            ForEach(Array(f.enumerated()), id: \.offset) { _, x in
                HStack(alignment: .top, spacing: 8) {
                    Text(x.k).font(.system(size: 12)).foregroundColor(.secondary).frame(width: 190, alignment: .leading)
                    Text(x.v).font(.system(size: 12)).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
    }

    private func verdicts(_ v: [MAVerdict]) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            ForEach(v) { x in
                HStack(alignment: .top, spacing: 7) {
                    Image(systemName: x.symbol).foregroundColor(x.color).font(.system(size: 12)).frame(width: 16)
                    Text(x.text).font(.system(size: 12.5)).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                    Spacer(minLength: 0)
                }
            }
        }
    }

    // MARK: список файлов

    private var list: some View {
        VStack(spacing: 0) {
            if m.items.isEmpty {
                VStack(spacing: 8) {
                    Spacer()
                    Image(systemName: "waveform.and.magnifyingglass").font(.system(size: 34)).foregroundColor(.secondary.opacity(0.6))
                    Text(T("Перетащите сюда аудио- и видеофайлы или папку"))
                        .font(.callout).foregroundColor(.secondary).multilineTextAlignment(.center).padding(.horizontal, 16)
                    Spacer()
                }
            } else {
                ScrollView {
                    VStack(spacing: 2) {
                        ForEach(m.items) { it in MAListRow(it: it, selected: m.current?.id == it.id) { m.selection = it.id; m.table = false } remove: { m.remove(it) }
                    }
                    }
                    .padding(6)
                }
            }
        }
        .frame(maxHeight: .infinity)
        .mZone()
    }

    // MARK: подробности

    @ViewBuilder private func detail(_ it: MAItem) -> some View {
        if let e = it.error {
            VStack { Spacer(); Text(e).foregroundColor(.secondary); Spacer() }.frame(maxWidth: .infinity)
        } else if let r = it.report {
            ScrollView {
                VStack(spacing: 8) {
                    card(T("Выводы"), "checklist") { verdicts(r.verdicts + (it.measure?.verdicts ?? []) + it.integrity) }
                    card(T("Файл"), "doc") { fields(r.file) }
                    ForEach(r.streams) { st in
                        card("#\(st.id) · " + st.title, st.symbol) { fields(st.fields) }
                    }
                    if !it.graph.isEmpty {
                        card(T("Скорость данных по времени"), "chart.xyaxis.line") {
                            MALineGraph(values: it.graph).frame(height: 90)
                            if !it.graphNote.isEmpty { Text(it.graphNote).font(.caption).foregroundColor(.secondary) }
                        }
                    }
                    if it.measuring || it.checking {
                        card(it.measuring ? T("Измерение звука") : T("Проверка файла"), "gauge") {
                            ProgressView(value: it.progress)
                            Text(String(format: "%.0f %%", it.progress * 100)).font(.caption).foregroundColor(.secondary)
                        }
                    }
                    if let me = it.measure, !me.fields.isEmpty {
                        card(T("Измерения звука"), "gauge") {
                            if !me.waveform.isEmpty { MAWave(values: me.waveform).frame(height: 70) }
                            fields(me.fields)
                        }
                    }
                    if !r.chapters.isEmpty {
                        card(T("Главы"), "list.number") {
                            VStack(alignment: .leading, spacing: 3) {
                                ForEach(Array(r.chapters.enumerated()), id: \.offset) { _, c in Text(c).font(.system(size: 12)).textSelection(.enabled) }
                            }
                        }
                    }
                    if !r.tags.isEmpty { card(T("Метаданные"), "tag") { fields(r.tags) } }
                }
                .padding(.vertical, 1)
            }
        } else {
            VStack { Spacer(); ProgressView(); Spacer() }.frame(maxWidth: .infinity)
        }
    }

    // MARK: таблица

    private func cell(_ t: String, _ w: CGFloat, bold: Bool = false) -> some View {
        Text(t).font(.system(size: 12, weight: bold ? .semibold : .regular)).lineLimit(1).truncationMode(.middle).frame(width: w, alignment: .leading)
    }

    private var tableView: some View {
        ScrollView([.horizontal, .vertical]) {
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 10) {
                    cell(T("Файл"), 240, bold: true); cell(T("Контейнер"), 150, bold: true); cell(T("Длительность"), 90, bold: true)
                    cell(T("Видео"), 80, bold: true); cell(T("Разрешение"), 100, bold: true); cell(T("Кадр/с"), 70, bold: true)
                    cell(T("Звук"), 80, bold: true); cell(T("Каналы"), 80, bold: true); cell(T("Битрейт"), 100, bold: true); cell(T("Размер"), 90, bold: true)
                }
                .foregroundColor(.secondary).padding(.horizontal, 10).padding(.vertical, 6)
                Divider()
                ForEach(m.items) { it in MATableRow(it: it) { m.selection = it.id; m.table = false } }
            }
        }
        .mZone()
    }

    var body: some View {
        VStack(spacing: 8) {
            ToolHeaderCard(symbol: "waveform.and.magnifyingglass", title: T("Анализатор медиафайлов"),
                           subtitle: T("Всё о аудио- и видеофайле: дорожки, кодеки, цвет, битрейт по времени, громкость, тишина и ошибки"))
            if tools.tools == nil {
                HStack(spacing: 8) {
                    switch tools.state {
                    case .downloading(let p, _): ProgressView(value: p).frame(width: 140); Text(T("Скачиваю ffmpeg…")).font(.caption).foregroundColor(.secondary)
                    case .failed(let e): Image(systemName: "exclamationmark.triangle.fill").foregroundColor(.orange); Text(e).font(.caption)
                    default: ProgressView().scaleEffect(0.5); Text(T("Готовлю ffmpeg…")).font(.caption).foregroundColor(.secondary)
                    }
                    Spacer()
                }
                .padding(10).mZone()
            }
            if m.items.count > 1 {
                MSegmentTabs(selection: Binding(get: { m.table ? 1 : 0 }, set: { m.table = $0 == 1 }),
                             titles: [T("Подробно"), T("Таблица")], tags: [0, 1])
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            HStack(alignment: .top, spacing: 8) {
                list.frame(width: 250)
                Group {
                    if m.table && m.items.count > 1 { tableView }
                    else if let it = m.current { MADetailHost(it: it) { detail(it) } }
                    else {
                        VStack { Spacer(); Text(T("Выберите файлы кнопкой «Добавить» или перетащите их в окно")).foregroundColor(.secondary); Spacer() }
                            .frame(maxWidth: .infinity).mZone()
                    }
                }
            }
            panel
        }
        .padding(10)
        .frame(minWidth: 980, minHeight: 620)
        .background(Color(NSColor.windowBackgroundColor))
        .onDrop(of: [UTType.fileURL], isTargeted: $dropTargeted) { providers in
            for p in providers { loadDroppedFile(p) { u in DispatchQueue.main.async { m.add([u]) } } }
            return true
        }
        .overlay {
            if dropTargeted {
                RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Color.accentColor, style: StrokeStyle(lineWidth: 2, dash: [8, 5])).padding(4)
            }
        }
    }

    private var panel: some View {
        let it = m.current
        let busy = (it?.measuring ?? false) || (it?.checking ?? false)
        return MButtonPanel(status: it.map { $0.report == nil ? $0.name : $0.name } ?? "", busy: busy) {
            mPanelButton(T("Добавить…")) { m.pickFiles() }
            if busy, let it = it {
                mPanelButton(T("Остановить")) { m.stop(it) }
            } else {
                mPanelButton(T("Измерить звук")) { if let it = it { m.measure(it) } }.disabled(it?.report == nil)
            }
            mPanelButton(T("Проверить целостность")) { if let it = it { m.checkIntegrity(it) } }.disabled(it?.report == nil || busy)
            mPanelButton(T("Копировать отчёт")) { if let it = it { m.copyReport(it) } }.disabled(it?.report == nil)
            mPanelButton(T("Сохранить JSON")) { if let it = it { m.saveJSON(it) } }.disabled(it?.report == nil)
            mPanelButton(T("Очистить список")) { m.clear() }.disabled(m.items.isEmpty)
        }
    }
}

/// Подробности выбранного файла: следит за изменениями самого файла-объекта (результаты приходят позже)
struct MADetailHost<Content: View>: View {
    @ObservedObject var it: MAItem
    let content: () -> Content
    init(it: MAItem, @ViewBuilder _ content: @escaping () -> Content) { self.it = it; self.content = content }
    var body: some View { content() }
}

struct MAListRow: View {
    @ObservedObject var it: MAItem
    let selected: Bool
    let pick: () -> Void
    let remove: () -> Void
    @State private var hover = false

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: (it.report?.hasVideo ?? false) ? "film" : "waveform").foregroundColor(.accentColor).frame(width: 18)
            VStack(alignment: .leading, spacing: 1) {
                Text(it.name).font(.system(size: 12.5)).lineLimit(1).truncationMode(.middle)
                Text(it.error != nil ? T("не распознан") : (it.report.map { summary($0) } ?? T("читаю…")))
                    .font(.system(size: 10.5)).foregroundColor(.secondary).lineLimit(1)
            }
            Spacer(minLength: 0)
            if hover { Button(action: remove) { Image(systemName: "xmark.circle.fill") }.buttonStyle(.plain).foregroundColor(.secondary) }
        }
        .padding(.horizontal, 8).padding(.vertical, 5)
        .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(selected ? Color.accentColor.opacity(0.18) : (hover ? Color.primary.opacity(0.06) : Color.clear)))
        .contentShape(Rectangle())
        .onHover { hover = $0 }
        .onTapGesture(perform: pick)
    }

    private func summary(_ r: MAReport) -> String {
        var p: [String] = []
        if r.duration > 0 { p.append(formatTime(r.duration)) }
        if !r.resolution.isEmpty { p.append(r.resolution) }
        if !r.vcodec.isEmpty { p.append(r.vcodec) }
        if !r.acodec.isEmpty { p.append(r.acodec) }
        return p.joined(separator: " · ")
    }
}

struct MATableRow: View {
    @ObservedObject var it: MAItem
    let pick: () -> Void

    private func cell(_ t: String, _ w: CGFloat) -> some View {
        Text(t.isEmpty ? "—" : t).font(.system(size: 12)).lineLimit(1).truncationMode(.middle).frame(width: w, alignment: .leading)
    }

    var body: some View {
        let r = it.report
        return HStack(spacing: 10) {
            cell(it.name, 240); cell(r?.container ?? "", 150); cell(r.map { formatTime($0.duration) } ?? "", 90)
            cell(r?.vcodec ?? "", 80); cell(r?.resolution ?? "", 100); cell(r?.fps ?? "", 70)
            cell(r?.acodec ?? "", 80); cell(r?.channels ?? "", 80)
            cell(r.map { $0.bitrate > 0 ? MAProbe.bps($0.bitrate) : "" } ?? "", 100); cell(r.map { formatBytes($0.size) } ?? "", 90)
        }
        .padding(.horizontal, 10).padding(.vertical, 5)
        .contentShape(Rectangle())
        .onTapGesture(perform: pick)
    }
}

struct MALineGraph: View {
    let values: [Double]
    var body: some View {
        GeometryReader { g in
            let mx = max(values.max() ?? 1, 1)
            ZStack(alignment: .topLeading) {
                RoundedRectangle(cornerRadius: 6, style: .continuous).fill(MTheme.fieldFill)
                Path { p in
                    guard values.count > 1 else { return }
                    for (i, v) in values.enumerated() {
                        let x = g.size.width * CGFloat(i) / CGFloat(values.count - 1)
                        let y = g.size.height - (g.size.height - 14) * CGFloat(v / mx) - 2
                        if i == 0 { p.move(to: CGPoint(x: x, y: y)) } else { p.addLine(to: CGPoint(x: x, y: y)) }
                    }
                }
                .stroke(Color.accentColor, lineWidth: 1.2)
                Text(MAProbe.bps(mx * 1000) + " " + T("максимум")).font(.system(size: 10)).foregroundColor(.secondary).padding(4)
            }
        }
    }
}

struct MAWave: View {
    let values: [Float]
    var body: some View {
        GeometryReader { g in
            ZStack {
                RoundedRectangle(cornerRadius: 6, style: .continuous).fill(MTheme.fieldFill)
                Path { p in
                    let n = values.count
                    guard n > 1 else { return }
                    let mid = g.size.height / 2
                    for (i, v) in values.enumerated() {
                        let x = g.size.width * CGFloat(i) / CGFloat(n - 1)
                        let h = max(0.5, CGFloat(v) * (mid - 2))
                        p.move(to: CGPoint(x: x, y: mid - h))
                        p.addLine(to: CGPoint(x: x, y: mid + h))
                    }
                }
                .stroke(Color.accentColor.opacity(0.85), lineWidth: max(0.6, g.size.width / CGFloat(max(values.count, 1))))
            }
        }
    }
}

struct MAWindowRoot: View {
    @ObservedObject var store: Store
    var body: some View { MAPanel(m: MAModel.shared).id(store.language) }
}

final class MAWindowController: NSObject, NSWindowDelegate {
    static let shared = MAWindowController()
    private var window: NSWindow?

    func show(store: Store, urls: [URL] = []) {
        if window == nil {
            let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1100, height: 720),
                             styleMask: [.titled, .closable, .miniaturizable, .resizable],
                             backing: .buffered, defer: false)
            w.title = T("Анализатор медиафайлов")
            w.isReleasedWhenClosed = false
            w.minSize = NSSize(width: 980, height: 620)
            w.contentView = NSHostingView(rootView: MAWindowRoot(store: store).mToolStyle())
            w.delegate = self
            if !w.setFrameUsingName("MediaAnalyzerWindow") { w.center() }
            w.setFrameAutosaveName("MediaAnalyzerWindow")
            window = w
            NotificationCenter.default.addObserver(self, selector: #selector(languageChanged), name: .languageChanged, object: nil)
        }
        NSApp.windows.compactMap { $0 as? PopupWindow }.forEach { $0.orderOut(nil) }
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
        if !urls.isEmpty { MAModel.shared.add(urls) }
        if ToolsManager.shared.tools == nil { ToolsManager.shared.prepare() }
    }

    func close() { window?.close() }

    @objc private func languageChanged() { window?.title = T("Анализатор медиафайлов") }

    func windowWillClose(_ notification: Notification) {
        MAModel.shared.items.forEach { $0.cancelled = true; $0.process?.terminate() }
        NotificationCenter.default.removeObserver(self, name: .languageChanged, object: nil)
        let w = window
        window = nil
        unloadClosedWindow(w)
    }
}
