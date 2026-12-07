import Cocoa
import AVFoundation

/// Темп и громкость звукового файла считаются по самому звуку (первые 90 секунд), а не со слов модели.
struct AITempo { var bpm: Int; var energy: Double }

enum AIMusicTempo {
    static var cache: [String: AITempo] = [:]

    /// Темп (уд/мин) по автокорреляции всплесков громкости и средняя громкость 0…1. nil — не удалось прочитать
    static func analyse(path: String) -> AITempo? {
        if let c = cache[path] { return c }
        let asset = AVURLAsset(url: URL(fileURLWithPath: path))
        guard let track = asset.tracks(withMediaType: .audio).first, let reader = try? AVAssetReader(asset: asset) else { return nil }
        let rate = 11025.0
        let settings: [String: Any] = [AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: rate, AVNumberOfChannelsKey: 1,
                                       AVLinearPCMBitDepthKey: 16, AVLinearPCMIsFloatKey: false, AVLinearPCMIsBigEndianKey: false]
        let out = AVAssetReaderTrackOutput(track: track, outputSettings: settings)
        reader.timeRange = CMTimeRange(start: .zero, duration: CMTime(seconds: 90, preferredTimescale: 600))
        guard reader.canAdd(out) else { return nil }
        reader.add(out)
        guard reader.startReading() else { return nil }
        let hop = 256
        var env: [Double] = []
        var acc = 0.0, n = 0
        while let buf = out.copyNextSampleBuffer() {
            guard let bb = CMSampleBufferGetDataBuffer(buf) else { continue }
            let len = CMBlockBufferGetDataLength(bb)
            var data = [Int16](repeating: 0, count: len / 2)
            CMBlockBufferCopyDataBytes(bb, atOffset: 0, dataLength: len / 2 * 2, destination: &data)
            for v in data {
                let f = Double(v) / 32768
                acc += f * f; n += 1
                if n == hop { env.append((acc / Double(hop)).squareRoot()); acc = 0; n = 0 }
            }
        }
        guard env.count > 600 else { return nil }
        let mean = env.reduce(0, +) / Double(env.count)
        var d = [Double](repeating: 0, count: env.count)
        for i in 1..<env.count { d[i] = max(0, env[i] - env[i - 1]) }
        let dm = d.reduce(0, +) / Double(d.count)
        for i in 0..<d.count { d[i] -= dm }
        let fr = rate / Double(hop)
        var bestLag = 0, bestR = -Double.infinity
        for lag in Int(fr * 60 / 170)...Int(fr * 60 / 65) {
            var r = 0.0
            for i in 0..<(d.count - lag) { r += d[i] * d[i + lag] }
            r /= Double(d.count - lag)
            // слабый перевес за «обычные» 80…150: исключает удвоение и половинение темпа
            let bpm = fr * 60 / Double(lag)
            if bpm >= 80 && bpm <= 150 { r *= 1.08 }
            if r > bestR { bestR = r; bestLag = lag }
        }
        guard bestLag > 0 else { return nil }
        let t = AITempo(bpm: Int((fr * 60 / Double(bestLag)).rounded()), energy: min(1, mean / 0.2))
        cache[path] = t
        return t
    }
}

extension MontageModel {
    /// Какой темп нужен ролику: по средней длине клипа рабочего набора (чем короче планы, тем быстрее музыка)
    static func aiWantedTempo(pace: Double, request: String) -> (lo: Int, hi: Int, energy: Double, text: String) {
        let low = request.lowercased()
        func has(_ w: [String]) -> Bool { w.contains { low.contains($0) } }
        var lo = 85, hi = 125, en = 0.45
        if pace > 0 && pace >= 6 { lo = 60; hi = 100; en = 0.3 }
        else if pace > 0 && pace < 3 { lo = 110; hi = 150; en = 0.65 }
        if has(["спокойн", "тих", "мягк", "нежн", "медитатив", "релакс", "лирич", "задумчив", "плавн", "calm", "soft", "relax"]) { lo = min(lo, 60); hi = min(hi, 100); en = min(en, 0.3) }
        if has(["энергич", "бодр", "динамич", "быстр", "драйв", "весел", "ритмич", "активн", "energetic", "upbeat", "fast"]) { lo = max(lo, 110); hi = max(hi, 150); en = max(en, 0.65) }
        let text = "\(lo)–\(hi) уд/мин, громкость \(en < 0.4 ? "тихая" : (en > 0.55 ? "высокая" : "средняя"))"
        return (lo, hi, en, text)
    }

    /// Оценка файла: совпадение слов запроса с описанием + попадание в нужный темп и громкость. Больше — лучше
    static func aiMusicScore(_ e: VCEntry, tempo: AITempo?, request: String, want: (lo: Int, hi: Int, energy: Double, text: String)) -> Double {
        let hay = (e.name + " " + e.scene + " " + e.mood + " " + e.tags.joined(separator: " ")).lowercased()
        var hits = 0.0
        for w in request.lowercased().split(whereSeparator: { !$0.isLetter }) where w.count >= 4 {
            if hay.contains(String(w.prefix(max(4, w.count - 2)))) { hits += 1 }
        }
        var s = min(hits, 4) * 1.5
        if let t = tempo {
            let dist = t.bpm < want.lo ? want.lo - t.bpm : (t.bpm > want.hi ? t.bpm - want.hi : 0)
            s += max(0, 3 - Double(dist) / 15)
            s += max(0, 2 - abs(t.energy - want.energy) * 4)
        }
        return s
    }
}
