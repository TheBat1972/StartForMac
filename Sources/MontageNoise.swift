import Foundation

/// Шумоподавление «по образцу»: из куска записи, где слышен один шум (комната, гул, шипение), берётся его спектр
/// по 15 полосам; при выводе afftfilt вычитает этот спектр из звука клипа.
enum MNoise {
    static let size = 2048
    /// Центры 15 полос, Гц (шаг ×1,5 — как в шумодаве ffmpeg)
    static let centers: [Double] = {
        var c: [Double] = [80]
        for _ in 0..<14 { c.append((1.5 * c.last! + 5).rounded()) }
        return c
    }()
    static var edges: [Double] { (0..<14).map { (centers[$0] * centers[$0 + 1]).squareRoot() } }

    /// Спектр образца: средняя величина (по окну Хэннинга 2048) в каждой из 15 полос. Блокирует поток — вызывать не из главного
    static func measure(path: String, from: Double, to: Double) -> [Double]? {
        guard to - from >= 0.25, let t = ToolsManager.shared.tools else { return nil }
        let p = Process()
        p.executableURL = t.ffmpeg
        p.arguments = ["-v", "error", "-ss", String(format: "%.3f", from), "-t", String(format: "%.3f", to - from), "-i", path,
                       "-vn", "-ac", "1", "-ar", "44100", "-f", "f32le", "-"]
        let out = Pipe()
        p.standardOutput = out
        p.standardError = FileHandle.nullDevice
        p.standardInput = FileHandle.nullDevice
        do { try p.run() } catch { return nil }
        let data = out.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        let n = data.count / 4
        guard n >= size * 2 else { return nil }
        var x = [Float](repeating: 0, count: n)
        _ = x.withUnsafeMutableBytes { data.copyBytes(to: $0) }
        let win = (0..<size).map { 0.5 - 0.5 * cos(2 * Double.pi * Double($0) / Double(size)) }
        let sr = 44100.0
        let edgeList = edges
        func band(_ bin: Int) -> Int {
            let f = Double(bin) * sr / Double(size)
            for (i, e) in edgeList.enumerated() where f < e { return i }
            return 14
        }
        var sum = [Double](repeating: 0, count: 15), cnt = [Double](repeating: 0, count: 15)
        var pos = 0
        while pos + size <= n {
            var re = (0..<size).map { Double(x[pos + $0]) * win[$0] }
            var im = [Double](repeating: 0, count: size)
            fft(&re, &im)
            for k in 1..<(size / 2) {
                let b = band(k)
                sum[b] += (re[k] * re[k] + im[k] * im[k]).squareRoot(); cnt[b] += 1
            }
            pos += size / 4
        }
        var out15 = (0..<15).map { cnt[$0] > 0 ? sum[$0] / cnt[$0] : 0 }
        // пустые полосы (выше частоты дискретизации образца) — как соседняя
        for i in 1..<15 where out15[i] == 0 { out15[i] = out15[i - 1] }
        if out15.allSatisfy({ $0 <= 0 }) { return nil }
        return out15
    }

    private static func fft(_ re: inout [Double], _ im: inout [Double]) {
        let n = re.count
        var j = 0
        for i in 1..<n {
            var bit = n >> 1
            while j & bit != 0 { j ^= bit; bit >>= 1 }
            j ^= bit
            if i < j { re.swapAt(i, j); im.swapAt(i, j) }
        }
        var len = 2
        while len <= n {
            let ang = -2 * Double.pi / Double(len)
            let wr = cos(ang), wi = sin(ang)
            var i = 0
            while i < n {
                var cr = 1.0, ci = 0.0
                for k in 0..<(len / 2) {
                    let a = i + k, b = i + k + len / 2
                    let tr = re[b] * cr - im[b] * ci, ti = re[b] * ci + im[b] * cr
                    re[b] = re[a] - tr; im[b] = im[a] - ti
                    re[a] += tr; im[a] += ti
                    let nr = cr * wr - ci * wi
                    ci = cr * wi + ci * wr; cr = nr
                }
                i += len
            }
            len <<= 1
        }
    }

    private static func num(_ v: Double) -> String { String(format: "%.5g", v) }

    /// Фильтр ffmpeg: из каждой частоты вычитается шум образца (amount 0…1 — от мягкого до сильного)
    static func filter(_ p: [Double], amount: Double) -> String {
        guard p.count == 15 else { return "" }
        let a = min(1, max(0, amount))
        let alpha = 1 + 3.5 * a, floor = 0.12 - 0.09 * a
        let e = edges
        var s = num(p[14])
        for k in stride(from: 13, through: 0, by: -1) { s = "if(lt(b*sr/\(size),\(num(e[k]))),\(num(p[k])),\(s))" }
        let g = "clip(1-\(num(alpha))*(\(s))/max(hypot(re,im),0.000001),\(num(floor)),1)"
        return "afftfilt=real='re*\(g)':imag='im*\(g)':win_size=\(size):overlap=0.75"
    }
}

extension MontageModel {
    /// Взять образец шума клипа. kind: 0 — между метками «вход» и «выход», 1 — первая секунда клипа, 2 — секунда от маркера
    func captureNoise(_ id: UUID, kind: Int) {
        guard let c = clip(id), c.kind == .video || c.kind == .audio else { return }
        var a: Double, b: Double       // секунды клипа на столе
        switch kind {
        case 0:
            guard let mi = project.markIn, let mo = project.markOut, mo > mi else { message = T("Поставьте метки «вход» и «выход» на участке с одним шумом"); return }
            a = max(mi, c.start) - c.start; b = min(mo, c.start + c.duration) - c.start
        case 1: a = 0; b = min(1, c.duration)
        default: a = min(max(0, playhead - c.start), max(0, c.duration - 1)); b = min(c.duration, a + 1)
        }
        guard b - a >= 0.25 else { message = T("Образец шума слишком короткий (нужно хотя бы четверть секунды)"); return }
        let s1 = c.srcTime(at: a), s2 = c.srcTime(at: b)
        let path = c.path, lo = min(s1, s2), hi = max(s1, s2)
        // в фоне: ход слева внизу
        guard !bgBusy(title: T("Измеряю шум…")) else { return }
        let task = startBg(T("Измеряю шум…"), clip: id)
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let prof = MNoise.measure(path: path, from: lo, to: hi)
            DispatchQueue.main.async {
                guard let self = self else { return }
                self.finishBg(task)
                if task.cancelled || self.clip(id) == nil { return }
                guard let prof = prof else { self.message = T("Не удалось измерить шум"); return }
                self.checkpoint()
                self.edit(id) { c in
                    var f = c.fx ?? MAudioFx()
                    f.profile = prof
                    c.fx = f
                }
            }
        }
    }
}
