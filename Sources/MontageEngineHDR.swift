// MontageEngineHDR.swift — HDR с телефона переводится в обычный цвет по таблице, снятой с самой системы: приложение один раз делает эталонный
// ролик со всеми цветами (HLG или PQ), просит системный декодер показать его как обычное видео и записывает, что получилось. Одну и ту же
// таблицу берут и окно просмотра (CIColorCube), и вывод, снимок кадра и подготовка (ffmpeg lut3d), поэтому цвет совпадает с оригиналом
// и между собой. Таблица хранится на диске и считается заново, только если её нет. Без таблицы (или нужных фильтров ffmpeg) работает
// прежняя формула (zscale + mobius + sysCurve).
import Foundation
import CoreImage
import CoreVideo
import ImageIO
import AVFoundation

enum MEngineHDR {
    /// Поправка после перевода HDR в обычный цвет у ffmpeg (mobius), чтобы вывод совпал с системным переводом — тем, что показывают
    /// монитор «Монтажа» и QuickTime: кривая по каждому каналу (темнее середина, контрастнее), подобрана по кадру с айфона (HLG):
    /// средняя разница с монитором упала с 10 до 2,5 уровня из 255. Работает на 16-битном RGB, значения 0…1
    static let sysCurve: String = {
        func ch(_ a: Double, _ b: Double, _ c: Double, _ d: Double) -> String {
            "'maxval*clip(\(a)*(val/maxval)+\(b)*pow(val/maxval\\,2)\(c)*pow(val/maxval\\,3)\(d)\\,0\\,1)'"
        }
        return "lutrgb=r=" + ch(0.3164, 1.5207, -0.8364, -0.0143) + ":g=" + ch(0.706, 0.758, -0.4181, -0.057) + ":b=" + ch(0.4038, 1.3631, -0.7867, -0.0106)
    }()
    /// HDR → обычный цвет (BT.709, видео-диапазон, yuv420p) для ffmpeg: вывод, подготовка движка
    static let ffmpegToSDRLegacy = "zscale=t=linear:npl=203,format=gbrpf32le,zscale=p=bt709,tonemap=tonemap=mobius:param=0.5:desat=0,zscale=t=bt709,format=gbrp16le,"
        + sysCurve + ",zscale=m=bt709:r=tv,format=yuv420p"
    enum Kind: String { case hlg, pq }

    private static let lock = NSLock()
    private static var cubes: [Kind: Data] = [:]
    private static var working: Set<Kind> = []
    private static let queue = DispatchQueue(label: "montage.engine.hdr", qos: .userInitiated)
    static let dim = 64
    static let version = "v3"     // v3: таблица снята с системного декодера

    /// Вид HDR кадра по меткам буфера (nil — обычный кадр)
    static func kind(_ pb: CVPixelBuffer) -> Kind? {
        guard let tf = CVBufferCopyAttachment(pb, kCVImageBufferTransferFunctionKey, nil) as? String else { return nil }
        if tf == (kCVImageBufferTransferFunction_ITU_R_2100_HLG as String) { return .hlg }
        if tf == (kCVImageBufferTransferFunction_SMPTE_ST_2084_PQ as String) { return .pq }
        return nil
    }

    /// Кадр источника для движка: обычный — как есть (Core Image сам учтёт его цвет), HDR — через таблицу ffmpeg
    static func image(_ pb: CVPixelBuffer) -> CIImage {
        note(pb)
        guard let k = kind(pb) else { return CIImage(cvPixelBuffer: pb) }
        guard let data = tunedCube(k) else { return CIImage(cvPixelBuffer: pb) }       // пока таблица считается — системный перевод
        // значения буфера берутся «как есть» (HLG или PQ, цвета BT.2020) — ровно то, что получает таблица
        let raw = CIImage(cvPixelBuffer: pb, options: [.colorSpace: NSNull()])
        let f = CIFilter(name: "CIColorCube")!
        f.setValue(raw, forKey: kCIInputImageKey)
        f.setValue(dim, forKey: "inputCubeDimension")
        f.setValue(data, forKey: "inputCubeData")
        guard let out = f.outputImage else { return CIImage(cvPixelBuffer: pb) }
        // на выходе таблицы — обычное видео BT.709: так его и понимает дальше Core Image
        return out.matchedToWorkingSpace(from: CGColorSpace(name: CGColorSpace.itur_709)!) ?? out
    }

    /// В журнал просмотра — какие кадры приходят в движок (формат и перенос яркости), по одной строке на вид: чтобы видеть, дошёл ли HDR «как есть»
    private static var lastKey = ""
    private static var notedCount = 0
    private static func note(_ pb: CVPixelBuffer) {
        let f = CVPixelBufferGetPixelFormatType(pb)
        let cc = String([24, 16, 8, 0].map { Character(UnicodeScalar(UInt8((f >> $0) & 0xff))) })
        let tf = (CVBufferCopyAttachment(pb, kCVImageBufferTransferFunctionKey, nil) as? String) ?? "—"
        let pr = (CVBufferCopyAttachment(pb, kCVImageBufferColorPrimariesKey, nil) as? String) ?? "—"
        let key = cc + "/" + tf + "/" + pr
        // в журнал — каждая смена вида кадров (а не только первый раз): видно, приходят ли в какой-то момент кадры HDR без перевода
        lock.lock()
        let changed = key != lastKey && notedCount < 60
        if changed { lastKey = key; notedCount += 1 }
        lock.unlock()
        guard changed else { return }
        let hdr = kind(pb).map { $0 == .hlg ? "HDR HLG" : "HDR PQ" } ?? T("обычный")
        DispatchQueue.main.async {
            let df = DateFormatter(); df.dateFormat = "HH:mm:ss"
            MontageModel.buildLog.append(df.string(from: Date()) + " — " + String(format: T("Кадры в движке: формат %@, перенос %@ (%@)"), cc, tf, hdr) + ", " + pr + (MEngine.split != nil ? " · шторка" : ""))
        }
    }

    /// Готовая таблица или nil (тогда она начинает считаться; по готовности просмотр перерисуется)
    static func cube(_ k: Kind) -> Data? {
        lock.lock()
        if let d = cubes[k] { lock.unlock(); return d }
        let start = !working.contains(k)
        if start { working.insert(k) }
        lock.unlock()
        if start {
            queue.async {
                let d = calibrated(k)
                lock.lock()
                if let d = d { cubes[k] = d }
                lock.unlock()
                if d != nil { DispatchQueue.main.async { NotificationCenter.default.post(name: .montageEngineCube, object: nil) } }
            }
        }
        return nil
    }

    private static func supportDir() -> URL {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("StartForMac/MontageEngine", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }
    /// Таблица для окна просмотра (дробные RGBA подряд)
    private static func file(_ k: Kind) -> URL { supportDir().appendingPathComponent("hdr-\(k.rawValue)-\(version).bin") }
    /// Та же таблица в виде .cube для ffmpeg (lut3d)
    static func lutFile(_ k: Kind) -> URL { supportDir().appendingPathComponent("hdr-\(k.rawValue)-\(version).cube") }

    private static func load(_ k: Kind) -> Data? {
        guard let d = try? Data(contentsOf: file(k)), d.count == dim * dim * dim * 4 * 4,
              FileManager.default.fileExists(atPath: lutFile(k).path) else { return nil }
        return d
    }

    private static let calLock = NSLock()
    private static func calibrated(_ k: Kind) -> Data? {
        calLock.lock(); defer { calLock.unlock() }
        return load(k) ?? make(k)
    }

    /// Таблица .cube для ffmpeg: готовая или снятая сейчас (блокирует поток на несколько секунд один раз)
    static func readyLUT(_ k: Kind) -> URL? {
        guard calibrated(k) != nil else { return nil }
        let u = lutFile(k)
        return FileManager.default.fileExists(atPath: u.path) ? u : nil
    }

    /// HDR → обычный цвет для ffmpeg: по таблице, снятой с системы; без неё — прежняя формула. На главном потоке таблицу не снимает (только готовую)
    /// rgb — вывод в обычный 16-битный RGB (для снимка кадра), иначе — видео yuv420p BT.709
    static func ffmpegToSDR(pq: Bool, rgb: Bool = false) -> String {
        let k: Kind = pq ? .pq : .hlg
        let legacy = rgb ? "zscale=t=linear:npl=203,format=gbrpf32le,zscale=p=bt709,tonemap=tonemap=mobius:param=0.5:desat=0,zscale=t=bt709,format=gbrp16le," + sysCurve : ffmpegToSDRLegacy
        guard let ff = ToolsManager.shared.tools, ff.filters.contains(" lut3d "), ff.filters.contains(" zscale ") else { return legacy }
        if Thread.isMainThread && !FileManager.default.fileExists(atPath: lutFile(k).path) { _ = cube(k); return legacy }
        guard let base = readyLUT(k), let lut = tuneKey.isEmpty ? base : tunedLUT(k), let safe = MontageRender.safeLUT(lut.path) else { return legacy }
        let tin = pq ? "smpte2084" : "arib-std-b67"
        // значения кадра берутся «как есть» (HLG или PQ, цвета BT.2020), проходят таблицу и уходят в обычное видео BT.709 без пересчёта кривой
        let head = "zscale=min=bt2020nc:pin=bt2020:tin=\(tin):rin=tv:m=gbr:p=bt2020:t=\(tin):r=full,format=gbrp16le,"
            + "lut3d=file='\(safe)':interp=tetrahedral"
        if rgb { return head }
        return head + ",zscale=min=gbr:pin=bt709:tin=bt709:rin=full:p=bt709:t=bt709:m=bt709:r=tv,format=yuv420p"
    }

    // MARK: поправка пользователя (настройки «Монтажа»: «Яркость HDR» и «Насыщенность HDR»)
    // Действует только на таблицу перевода HDR, то есть только на HDR-ролики; 0 и 0 — таблица ровно такая, как снята с системы.

    static let brightKey = "montage.hdrBright", satKey = "montage.hdrSat"
    static var bright: Int { min(50, max(-50, UserDefaults.standard.integer(forKey: brightKey))) }
    static var sat: Int { min(50, max(-50, UserDefaults.standard.integer(forKey: satKey))) }
    /// Пусто, пока поправки нет: ключи кешей и имена файлов остаются прежними
    static var tuneKey: String { bright == 0 && sat == 0 ? "" : "|hdr\(bright)/\(sat)" }

    private static var tuned: [Kind: (key: String, data: Data)] = [:]

    /// Поправка изменена в настройках: окно просмотра перерисовывается по новой таблице
    static func tuneChanged() {
        lock.lock(); tuned.removeAll(); lock.unlock()
        NotificationCenter.default.post(name: .montageEngineCube, object: nil)
    }

    private static func adjust(_ base: Data, bright: Int, sat: Int) -> Data {
        if bright == 0 && sat == 0 { return base }
        let gain = Float(1 + Double(bright) / 100), color = Float(1 + Double(sat) / 100)
        var out = base
        out.withUnsafeMutableBytes { (raw: UnsafeMutableRawBufferPointer) in
            guard let b = raw.baseAddress else { return }
            let p = b.assumingMemoryBound(to: Float.self)
            for i in 0..<(dim * dim * dim) {
                var r = p[i * 4], g = p[i * 4 + 1], bl = p[i * 4 + 2]
                let y = 0.2126 * r + 0.7152 * g + 0.0722 * bl
                r = y + (r - y) * color; g = y + (g - y) * color; bl = y + (bl - y) * color
                p[i * 4] = min(1, max(0, r * gain)); p[i * 4 + 1] = min(1, max(0, g * gain)); p[i * 4 + 2] = min(1, max(0, bl * gain))
            }
        }
        return out
    }

    /// Таблица для окна просмотра с поправкой пользователя
    static func tunedCube(_ k: Kind) -> Data? {
        guard let base = cube(k) else { return nil }
        let key = tuneKey
        if key.isEmpty { return base }
        lock.lock()
        if let t = tuned[k], t.key == key { lock.unlock(); return t.data }
        lock.unlock()
        let d = adjust(base, bright: bright, sat: sat)
        lock.lock(); tuned[k] = (key, d); lock.unlock()
        return d
    }

    /// Та же таблица с поправкой для ffmpeg; прежние поправки с диска убираются
    private static func tunedLUT(_ k: Kind) -> URL? {
        let name = "hdr-\(k.rawValue)-\(version)-t\(bright)_\(sat).cube"
        let dir = supportDir()
        let u = dir.appendingPathComponent(name)
        if FileManager.default.fileExists(atPath: u.path) { return u }
        guard let base = calibrated(k) else { return nil }
        guard (try? cubeText(adjust(base, bright: bright, sat: sat), k).write(to: u, atomically: true, encoding: .utf8)) != nil else { return nil }
        if let items = try? FileManager.default.contentsOfDirectory(atPath: dir.path) {
            for f in items where f.hasPrefix("hdr-\(k.rawValue)-\(version)-t") && f != name { try? FileManager.default.removeItem(at: dir.appendingPathComponent(f)) }
        }
        return u
    }

    private static func cubeText(_ d: Data, _ k: Kind) -> String {
        var lines = ["TITLE \"MontageHDR \(k.rawValue)\"", "LUT_3D_SIZE \(dim)", "DOMAIN_MIN 0 0 0", "DOMAIN_MAX 1 1 1"]
        lines.reserveCapacity(dim * dim * dim + 8)
        d.withUnsafeBytes { (raw: UnsafeRawBufferPointer) in
            let p = raw.bindMemory(to: Float.self)
            for i in 0..<(dim * dim * dim) { lines.append(String(format: "%.6f %.6f %.6f", p[i * 4], p[i * 4 + 1], p[i * 4 + 2])) }
        }
        return lines.joined(separator: "\n") + "\n"
    }

    /// Снимает таблицу с системы: эталонный ролик со всеми цветами (как с айфона: 10 бит, BT.2020, HLG или PQ) показывает системный декодер,
    /// то же самое с обычным видео BT.709 даёт кривую показа; из них считается, какие значения обычного видео дают на экране то же, что HDR
    private static func make(_ k: Kind) -> Data? {
        guard let t = ToolsManager.shared.tools else { return nil }
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("mthdr-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmp) }
        let tin = k == .hlg ? "arib-std-b67" : "smpte2084"
        func encode(_ vf: String, _ out: URL, prim: String, trc: String, matrix: String) -> Bool {
            let args = ["-hide_banner", "-nostdin", "-y", "-loglevel", "error", "-f", "lavfi", "-i", "haldclutsrc=level=8:rate=10",
                        "-vf", vf, "-frames:v", "3", "-c:v", "prores_ks", "-profile:v", "4", "-pix_fmt", "yuv444p10le",
                        "-color_primaries", prim, "-color_trc", trc, "-colorspace", matrix, "-color_range", "tv", "-vendor", "apl0", out.path]
            let r = FFmpegRunner.run(t.ffmpeg, args: args, duration: nil, register: { _ in }, lowPriority: false, progress: { _ in })
            return r.status == 0
        }
        let hdrURL = tmp.appendingPathComponent("hdr.mov"), sdrURL = tmp.appendingPathComponent("sdr.mov")
        guard encode("zscale=tin=\(tin):pin=bt2020:min=gbr:rin=full:t=\(tin):p=bt2020:m=bt2020nc:r=tv,format=yuv444p10le", hdrURL, prim: "bt2020", trc: tin, matrix: "bt2020nc"),
              encode("zscale=tin=bt709:pin=bt709:min=gbr:rin=full:t=bt709:p=bt709:m=bt709:r=tv,format=yuv444p10le", sdrURL, prim: "bt709", trc: "bt709", matrix: "bt709")
        else { return nil }

        /// Кадр так, как его отдаёт система (в sRGB, 8 бит)
        func shown(_ url: URL) -> [UInt8]? {
            let g = AVAssetImageGenerator(asset: AVURLAsset(url: url))
            g.appliesPreferredTrackTransform = true
            g.requestedTimeToleranceBefore = .zero
            g.requestedTimeToleranceAfter = .zero
            guard let cg = try? g.copyCGImage(at: .zero, actualTime: nil), cg.width == 512, cg.height == 512 else { return nil }
            var px = [UInt8](repeating: 0, count: 512 * 512 * 4)
            guard let ctx = CGContext(data: &px, width: 512, height: 512, bitsPerComponent: 8, bytesPerRow: 512 * 4,
                                      space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
            ctx.draw(cg, in: CGRect(x: 0, y: 0, width: 512, height: 512))
            return px
        }
        guard let H = shown(hdrURL), let S = shown(sdrURL) else { return nil }

        // кривая показа обычного видео по каждому каналу: серая диагональ эталона (r = g = b)
        var disp = [[Double]](repeating: [Double](repeating: 0, count: dim), count: 3)
        for c in 0..<3 {
            var run = 0.0
            for j in 0..<dim {
                let idx = j + j * dim + j * dim * dim
                run = max(run, Double(S[idx * 4 + c]) / 255)
                disp[c][j] = run
            }
        }
        let dispOK = disp.allSatisfy { $0[0] < 0.1 && $0[dim - 1] > 0.9 }
        func inverse(_ c: Int, _ v: Double) -> Double {
            guard dispOK else { return v }
            let a = disp[c]
            if v <= a[0] { return 0 }
            if v >= a[dim - 1] { return 1 }
            var lo = 0, hi = dim - 1
            while hi - lo > 1 { let m = (lo + hi) / 2; if a[m] <= v { lo = m } else { hi = m } }
            let span = a[hi] - a[lo]
            return (Double(lo) + (span > 1e-9 ? (v - a[lo]) / span : 0)) / Double(dim - 1)
        }

        var f = [Float](repeating: 1, count: dim * dim * dim * 4)
        for i in 0..<(dim * dim * dim) {
            f[i * 4] = Float(inverse(0, Double(H[i * 4]) / 255))
            f[i * 4 + 1] = Float(inverse(1, Double(H[i * 4 + 1]) / 255))
            f[i * 4 + 2] = Float(inverse(2, Double(H[i * 4 + 2]) / 255))
        }
        let d = f.withUnsafeBufferPointer { Data(buffer: $0) }
        guard (try? cubeText(d, k).write(to: lutFile(k), atomically: true, encoding: .utf8)) != nil,
              (try? d.write(to: file(k))) != nil else { return nil }

        // в журнал просмотра: что снято (серые 25, 50, 75 %, белый и насыщенный красный) — по этому видно, перевела ли система HDR
        func sample(_ a: [UInt8], _ r: Int, _ g: Int, _ b: Int) -> String {
            let i = r + g * dim + b * dim * dim
            return "\(a[i * 4])/\(a[i * 4 + 1])/\(a[i * 4 + 2])"
        }
        let line = String(format: T("Таблица HDR (%@) снята с системы: серые 25/50/75 %% → %@ · %@ · %@, белый → %@, красный → %@; кривая показа %@"),
                          k == .hlg ? "HLG" : "PQ", sample(H, 16, 16, 16), sample(H, 32, 32, 32), sample(H, 48, 48, 48), sample(H, 63, 63, 63), sample(H, 63, 0, 0), dispOK ? "ok" : "—")
        DispatchQueue.main.async { MontageModel.buildLog.append(line) }
        return d
    }
}
