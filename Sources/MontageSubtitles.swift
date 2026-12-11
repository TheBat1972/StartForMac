import Foundation
import AppKit
import UniformTypeIdentifiers

/// Субтитры: каждая реплика — обычный титр с пометкой sub, поэтому редактируется, двигается и вшивается в картинку как любой титр.
/// Реплики приходят из файла SRT; обратно они сохраняются в SRT.
enum MSubs {
    struct Word { var text: String; var start: Double; var end: Double }
    struct Cue { var text: String; var start: Double; var end: Double }

    /// Слова с метками времени → реплики: до ~42 знаков и ~5 секунд, новая реплика после паузы или конца предложения
    static func group(_ words: [Word]) -> [Cue] {
        var cues: [Cue] = []
        var cur: [Word] = []
        func flush() {
            guard let f = cur.first, let l = cur.last else { return }
            cues.append(Cue(text: cur.map { $0.text }.joined(separator: " "), start: f.start, end: max(l.end, f.start + 0.4)))
            cur = []
        }
        for w in words {
            if let l = cur.last {
                let len = cur.map { $0.text }.joined(separator: " ").count + 1 + w.text.count
                let ended = ".!?…".contains(l.text.last ?? " ")
                if w.start - l.end > 0.7 || len > 42 || w.end - cur[0].start > 5 || (ended && len > 20) { flush() }
            }
            cur.append(w)
        }
        flush()
        // реплики не налезают друг на друга
        for i in cues.indices.dropLast() where cues[i].end > cues[i + 1].start { cues[i].end = max(cues[i].start + 0.2, cues[i + 1].start) }
        return cues
    }

    static func stamp(_ t: Double) -> String {
        let ms = Int((max(0, t) * 1000).rounded())
        return String(format: "%02d:%02d:%02d,%03d", ms / 3_600_000, ms / 60_000 % 60, ms / 1000 % 60, ms % 1000)
    }

    static func srt(_ cues: [Cue]) -> String {
        cues.enumerated().map { "\($0.offset + 1)\n\(stamp($0.element.start)) --> \(stamp($0.element.end))\n\($0.element.text)\n" }.joined(separator: "\n")
    }

    static func parseSRT(_ text: String) -> [Cue] {
        func secs(_ s: Substring) -> Double? {
            let p = s.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ",", with: ".").split(separator: ":")
            guard p.count == 3, let h = Double(p[0]), let m = Double(p[1]), let sec = Double(p[2]) else { return nil }
            return h * 3600 + m * 60 + sec
        }
        var out: [Cue] = []
        let blocks = text.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\u{FEFF}", with: "").components(separatedBy: "\n\n")
        for b in blocks {
            let lines = b.split(separator: "\n", omittingEmptySubsequences: true)
            guard let ti = lines.firstIndex(where: { $0.contains("-->") }) else { continue }
            let t = lines[ti].components(separatedBy: "-->")
            guard t.count == 2, let a = secs(Substring(t[0])), let e = secs(Substring(t[1].split(separator: " ").first(where: { !$0.isEmpty }) ?? "")) else { continue }
            let body = lines[(ti + 1)...].joined(separator: "\n")
            if !body.isEmpty { out.append(Cue(text: body, start: a, end: e)) }
        }
        return out
    }
}

extension MontageModel {
    var subtitleClips: [MClip] { project.clips.filter { $0.kind == .title && $0.sub == true }.sorted { $0.start < $1.start } }

    /// Реплики из подписей проекта для файла SRT (время — от начала отрезка offset)
    static func srtText(_ clips: [MClip], offset: Double = 0, to: Double = .greatestFiniteMagnitude) -> String {
        let cues = clips.filter { $0.end > offset && $0.start < to }.sorted { $0.start < $1.start }
            .map { MSubs.Cue(text: $0.text, start: max(0, $0.start - offset), end: min($0.end, to) - offset) }
        return MSubs.srt(cues)
    }

    /// Ставит реплики титрами на одну верхнюю дорожку; старые субтитры на этом участке заменяются
    func placeSubtitles(_ cues: [MSubs.Cue]) {
        guard !cues.isEmpty else { return }
        let t0 = cues.map { $0.start }.min() ?? 0, t1 = cues.map { $0.end }.max() ?? 0
        checkpoint()
        project.clips.removeAll { $0.kind == .title && $0.sub == true && $0.end > t0 && $0.start < t1 }
        func free(_ tr: Int) -> Bool { !project.clips.contains { $0.track == tr && $0.start < t1 - 0.01 && $0.end > t0 + 0.01 } }
        var track = MTracks.videoTracks.reversed().first(where: free)
        while track == nil, MTracks.video < MTracks.maxVideo { insertVideoTrack(); track = MTracks.videoTracks.reversed().first(where: free) }
        guard let tr = track else { message = T("Нет свободной дорожки для субтитров"); return }
        var first: UUID?
        for q in cues {
            var c = MClip(kind: .title, track: tr)
            c.name = T("Субтитр")
            c.text = q.text
            c.sub = true
            c.start = q.start
            c.outPoint = max(0.2, q.end - q.start)
            c.textSize = 0.055
            c.textPos = 7
            c.bold = true
            let fit = subtitleFit(c)      // размер, жирность и перенос в две строки: реплика помещается в кадр
            c.text = fit.text; c.textSize = fit.size; c.bold = fit.bold; c.textAlign = 1
            project.clips.append(c)
            if first == nil { first = c.id }
        }
        selection = first
        extra.removeAll()
        message = String(format: T("Субтитров на столе: %d"), cues.count)
    }

    // MARK: SRT

    func exportSRT() {
        let clips = subtitleClips
        guard !clips.isEmpty else { message = T("На столе нет субтитров"); return }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.init(filenameExtension: "srt") ?? .plainText]
        panel.nameFieldStringValue = ((projectURL?.deletingPathExtension().lastPathComponent) ?? T("Субтитры")) + ".srt"
        if let d = projectURL?.deletingLastPathComponent() { panel.directoryURL = d }
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do { try Self.srtText(clips).write(to: url, atomically: true, encoding: .utf8) }
        catch { message = error.localizedDescription }
    }

    func importSRT() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.init(filenameExtension: "srt") ?? .plainText]
        if let d = projectURL?.deletingLastPathComponent() { panel.directoryURL = d }
        guard panel.runModal() == .OK, let url = panel.url else { return }
        guard let text = (try? String(contentsOf: url, encoding: .utf8)) ?? (try? String(contentsOf: url, encoding: .windowsCP1251)) else {
            message = T("Не удалось прочитать файл"); return
        }
        let cues = MSubs.parseSRT(text).map { MSubs.Cue(text: $0.text, start: $0.start + playhead, end: $0.end + playhead) }
        guard !cues.isEmpty else { message = T("В файле нет субтитров"); return }
        placeSubtitles(cues)
    }
}
