import Cocoa
import AVFoundation

/// Биты музыки: огибающая громкости → всплески → темп (автокорреляция) → цепочка битов по динамическому программированию
/// (каждый бит — на всплеске, расстояние между битами держится около периода темпа). Время — секунды файла.
enum MBeats {
    struct Result { var beats: [Double]; var strength: [Double]; var bpm: Double }

    static func detect(path: String, from: Double, to: Double) -> Result? {
        guard to - from > 2 else { return nil }
        let asset = AVURLAsset(url: URL(fileURLWithPath: path))
        guard let track = asset.tracks(withMediaType: .audio).first, let reader = try? AVAssetReader(asset: asset) else { return nil }
        let rate = 11025.0
        let settings: [String: Any] = [AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: rate, AVNumberOfChannelsKey: 1,
                                       AVLinearPCMBitDepthKey: 16, AVLinearPCMIsFloatKey: false, AVLinearPCMIsBigEndianKey: false]
        let out = AVAssetReaderTrackOutput(track: track, outputSettings: settings)
        reader.timeRange = CMTimeRange(start: CMTime(seconds: max(0, from), preferredTimescale: 600),
                                       duration: CMTime(seconds: to - from, preferredTimescale: 600))
        guard reader.canAdd(out) else { return nil }
        reader.add(out)
        guard reader.startReading() else { return nil }
        let hop = 128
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
                if n == hop { env.append(log(1 + 30 * (acc / Double(hop)).squareRoot())); acc = 0; n = 0 }
            }
        }
        let fr = rate / Double(hop)
        guard env.count > Int(fr * 3) else { return nil }
        // всплески громкости
        var d = [Double](repeating: 0, count: env.count)
        for i in 1..<env.count { d[i] = max(0, env[i] - env[i - 1]) }
        let mean = d.reduce(0, +) / Double(d.count)
        let sd = (d.reduce(0) { $0 + ($1 - mean) * ($1 - mean) } / Double(d.count)).squareRoot()
        guard sd > 1e-9 else { return nil }
        for i in 0..<d.count { d[i] = (d[i] - mean) / sd }
        // темп: автокорреляция всплесков
        var bestLag = 0, bestR = -Double.infinity
        let minLag = max(2, Int(fr * 60 / 180)), maxLag = min(d.count / 3, Int(fr * 60 / 60))
        guard minLag < maxLag else { return nil }
        for lag in minLag...maxLag {
            var r = 0.0
            for i in 0..<(d.count - lag) { r += d[i] * d[i + lag] }
            r /= Double(d.count - lag)
            let bpm = fr * 60 / Double(lag)
            if bpm >= 80 && bpm <= 150 { r *= 1.08 }
            if r > bestR { bestR = r; bestLag = lag }
        }
        guard bestLag > 0 else { return nil }
        let T = Double(bestLag)
        // цепочка битов: счёт = сумма всплесков минус штраф за отклонение расстояния от периода
        let lo = max(1, Int((T * 0.5).rounded())), hi = Int((T * 2).rounded())
        var C = d
        var back = [Int](repeating: -1, count: d.count)
        let lam = 60.0
        for i in 0..<d.count {
            var best = 0.0, bj = -1
            if i - lo >= 0 {
                for j in max(0, i - hi)...(i - lo) {
                    let r = Double(i - j) / T
                    let v = C[j] - lam * pow(log(r), 2)
                    if v > best { best = v; bj = j }
                }
            }
            C[i] = d[i] + best
            back[i] = bj
        }
        var last = max(0, d.count - hi)
        for i in last..<d.count where C[i] > C[last] { last = i }
        var idx: [Int] = []
        var k = last
        while k >= 0 { idx.append(k); k = back[k] }
        idx.reverse()
        guard idx.count >= 4 else { return nil }
        return Result(beats: idx.map { max(0, from) + Double($0) / fr }, strength: idx.map { d[$0] }, bpm: fr * 60 / T)
    }
}

extension MontageModel {
    /// Сценарий «Монтаж под ритм музыки»: диалог (как часто резать) и запуск
    func aiBeatScenario() {
        guard busyText == nil else { return }
        let sel = selectedClips
        var targets = sel.filter { $0.kind == .video || $0.kind == .image }
        if targets.isEmpty {
            let vis = project.clips.filter { $0.kind == .video || $0.kind == .image }
            if let tr = vis.map({ $0.track }).min() { targets = vis.filter { $0.track == tr } }
        }
        guard !targets.isEmpty else { message = T("Положите на стол видео или картинки и музыку"); return }
        guard musicClipForBeats() != nil else { message = T("Положите на стол музыку (звуковой клип) или выделите её вместе с клипами"); return }
        let al = NSAlert()
        al.messageText = T("Монтаж под ритм музыки")
        al.informativeText = T("Склейки клипов будут поставлены на биты музыки. Клипы выбираются выделением, а без выделения — все на нижней видеодорожке; музыка — выделенный или самый длинный звуковой клип.")
        let pop = NSPopUpButton(frame: NSRect(x: 0, y: 0, width: 260, height: 26), pullsDown: false)
        pop.addItems(withTitles: [T("Авто (по темпу)"), T("На каждый бит"), T("На каждый 2-й бит"), T("На каждый такт (4 бита)"), T("Раз в 2 такта (8 битов)")])
        pop.selectItem(at: min(4, max(0, UserDefaults.standard.integer(forKey: "montageBeatEvery"))))
        al.accessoryView = pop
        al.addButton(withTitle: T("Подогнать"))
        al.addButton(withTitle: T("Отмена"))
        guard al.runModal() == .alertFirstButtonReturn else { return }
        let choice = pop.indexOfSelectedItem
        UserDefaults.standard.set(choice, forKey: "montageBeatEvery")
        AISel.ids = targets.map { $0.id }
        aiRunScenario(T("Монтаж под ритм"), ops: [AIOp(kind: "beatcut", clip: nil, data: ["op": "beatcut", "every": [0, 1, 2, 4, 8][choice]])])
    }

    /// Музыка: выделенный звуковой клип, иначе самый длинный звуковой клип стола
    private func musicClipForBeats() -> MClip? {
        if let a = selectedClips.first(where: { $0.kind == .audio }) { return a }
        return project.clips.filter { $0.kind == .audio }.max { $0.duration < $1.duration }
    }

    func aiBeatCut(_ op: AIOp, done: @escaping (Bool) -> Void) {
        guard let music = musicClipForBeats(), !music.isRev else { AISel.reason = T("нет музыки на столе"); done(false); return }
        var clips = AISel.ids.compactMap { clip($0) }.filter { $0.kind == .video || $0.kind == .image }
        guard let tr = clips.first?.track else { done(false); return }
        clips = clips.filter { $0.track == tr }.sorted { $0.start < $1.start }
        if clips.contains(where: { isLocked($0) }) || isLocked(music) { warnLocked(); AISel.reason = T("дорожка закрыта замком"); done(false); return }
        let every = Int(aiNum(op.data["every"]) ?? 0)
        let tok = busyEpoch
        busyText = (AISel.stepPrefix ?? "") + T("Ищу биты музыки…")
        busyProgress = nil
        busyCancellable = true
        let path = music.path, lo = music.inPoint, hi = music.outPoint
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let r = MBeats.detect(path: path, from: lo, to: hi)
            DispatchQueue.main.async {
                guard let self = self, tok == self.busyEpoch else { return }
                guard let r = r else { AISel.reason = T("в музыке не удалось найти ритм"); done(false); return }
                self.applyBeatCut(clips, music: music, beats: r, every: every, done: done)
            }
        }
    }

    private func applyBeatCut(_ clips: [MClip], music: MClip, beats r: MBeats.Result, every: Int, done: (Bool) -> Void) {
        // биты на столе
        var tb: [Double] = [], st: [Double] = []
        for (i, b) in r.beats.enumerated() {
            let t = music.start + (b - music.inPoint) / music.speed
            if t >= music.start - 0.001 && t <= music.end + 0.001 { tb.append(t); st.append(r.strength[i]) }
        }
        guard tb.count >= 4 else { AISel.reason = T("в музыке слишком мало битов"); done(false); return }
        let gaps = zip(tb.dropFirst(), tb).map { $0 - $1 }.sorted()
        let period = gaps[gaps.count / 2]
        var step = every
        if step == 0 { step = [1, 2, 4, 8].first { Double($0) * period >= 1.6 } ?? 8 }
        // сильная доля: сдвиг, при котором сумма всплесков на выбранных битах наибольшая
        var off = 0
        if step > 1 {
            var bestSum = -Double.infinity
            for o in 0..<step {
                let sum = stride(from: o, to: st.count, by: step).reduce(0.0) { $0 + st[$1] }
                if sum > bestSum { bestSum = sum; off = o }
            }
        }
        let grid = stride(from: off, to: tb.count, by: step).map { tb[$0] }
        guard grid.count >= 2 else { AISel.reason = T("в музыке слишком мало битов"); done(false); return }
        let bpm = Int(r.bpm.rounded())
        let base = undoStack.count
        checkpoint()

        if clips.count == 1 {
            // один клип: режется на биты
            let c = clips[0]
            let cuts = grid.filter { $0 > c.start + 0.3 && $0 < c.end - 0.3 }
                .map { c.isRev ? c.outPoint - ($0 - c.start) * c.speed : c.inPoint + ($0 - c.start) * c.speed }
            guard !cuts.isEmpty else { AISel.reason = T("внутри клипа нет подходящих битов"); undoStack.removeLast(undoStack.count - base); done(false); return }
            applyScenes([c.id: cuts], minLen: 0.3)
            if undoStack.count > base + 1 { undoStack.removeLast(undoStack.count - base - 1) }
            AISel.reason = String(format: T("клип разрезан на биты: %d, темп ~%d уд/мин"), cuts.count, bpm)
            done(true)
            return
        }

        // несколько клипов: каждый следующий начинается на бит; длина подгоняется обрезкой хвоста или, если в файле есть запас, удлинением
        func available(_ c: MClip) -> Double {
            if c.kind == .image { return .infinity }
            if c.isRev || c.freeze == true { return c.duration }
            let src = media(path: c.path)?.duration ?? 0
            let full = src > 0 ? src : (c.srcDuration > 0 ? c.srcDuration : c.outPoint)
            return max(c.duration, (full - c.inPoint) / c.speed)
        }
        var starts: [Double] = [clips[0].start]
        var lens: [Double] = []
        var off0 = 0
        var s = clips[0].start
        for (k, c) in clips.enumerated() {
            let ov = k + 1 < clips.count ? max(0, c.end - clips[k + 1].start) : 0
            let desired = s + c.duration - ov
            let maxLen = available(c)
            let cands = grid.filter { $0 >= s + 0.4 && $0 - s + ov <= maxLen + 0.001 }
            if let g = cands.min(by: { abs($0 - desired) < abs($1 - desired) }) {
                lens.append(g - s + ov)
                if k + 1 < clips.count { starts.append(g); s = g }
            } else {
                off0 += 1
                let len = min(c.duration, maxLen)
                lens.append(len)
                if k + 1 < clips.count { s = s + len - ov; starts.append(s) }
            }
        }
        var changed = 0
        for (k, c0) in clips.enumerated() {
            guard let i = project.clips.firstIndex(where: { $0.id == c0.id }) else { continue }
            let dS = starts[k] - c0.start, dL = lens[k] - c0.duration
            if abs(dS) > 0.001 || abs(dL) > 0.001 { changed += 1 }
            func apply(_ x: inout MClip) {
                x.start += dS
                if x.isRev { x.inPoint -= dL * x.speed } else { x.outPoint += dL * x.speed }
                if x.inPoint < 0 { x.inPoint = 0 }
            }
            apply(&project.clips[i])
            if let l = c0.linkID {
                for j in project.clips.indices where project.clips[j].linkID == l && project.clips[j].id != c0.id && project.clips[j].kind == .audio { apply(&project.clips[j]) }
            }
        }
        if undoStack.count > base + 1 { undoStack.removeLast(undoStack.count - base - 1) }
        var parts = [String(format: T("склеек на бит: %d из %d"), clips.count - 1 - off0, clips.count - 1),
                     String(format: T("каждый %d-й бит, темп ~%d уд/мин"), step, bpm)]
        if off0 > 0 { parts.append(String(format: T("не на бит (не хватило материала): %d"), off0)) }
        if changed == 0 { parts.append(T("клипы уже стояли на битах")) }
        AISel.reason = parts.joined(separator: ", ")
        done(true)
    }
}
