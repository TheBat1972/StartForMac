// MontageEngineHDR.swift — HDR с телефона в новом движке просмотра переводится в обычный цвет ровно той же формулой, что и вывод
// (ffmpeg: опорный белый 203 нита → белый, mobius сжимает только блики, насыщенность сохраняется). Система переводит HDR по-своему
// и сжимает насыщенные цвета (красный уходит в оранжевый), поэтому кадры HDR берутся «как есть» и проходят через таблицу цвета,
// которую один раз считает сам ffmpeg по эталонной картинке всех цветов. Таблица хранится на диске и считается заново, только если её нет.
import Foundation
import CoreImage
import CoreVideo
import ImageIO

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
    static let ffmpegToSDR = "zscale=t=linear:npl=203,format=gbrpf32le,zscale=p=bt709,tonemap=tonemap=mobius:param=0.5:desat=0,zscale=t=bt709,format=gbrp16le,"
        + sysCurve + ",zscale=m=bt709:r=tv,format=yuv420p"
    enum Kind: String { case hlg, pq }

    private static let lock = NSLock()
    private static var cubes: [Kind: Data] = [:]
    private static var working: Set<Kind> = []
    private static let queue = DispatchQueue(label: "montage.engine.hdr", qos: .userInitiated)
    static let dim = 64
    private static let version = "v2"     // v2: с поправкой sysCurve, как у вывода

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
        guard let data = cube(k) else { return CIImage(cvPixelBuffer: pb) }       // пока таблица считается — системный перевод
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
                let d = load(k) ?? make(k)
                lock.lock()
                if let d = d { cubes[k] = d }
                lock.unlock()
                if d != nil { DispatchQueue.main.async { NotificationCenter.default.post(name: .montageEngineCube, object: nil) } }
            }
        }
        return nil
    }

    private static func file(_ k: Kind) -> URL {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("StartForMac/MontageEngine", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("hdr-\(k.rawValue)-\(version).cube")
    }

    private static func load(_ k: Kind) -> Data? {
        guard let d = try? Data(contentsOf: file(k)), d.count == dim * dim * dim * 4 * 4 else { return nil }
        return d
    }

    /// Та же цепочка, что у вывода (MontageRender: toneMap), только вход задан явно: эталонная картинка не несёт меток HDR
    private static func make(_ k: Kind) -> Data? {
        guard let t = ToolsManager.shared.tools else { return nil }
        let out = FileManager.default.temporaryDirectory.appendingPathComponent("mthdr-\(UUID().uuidString).png")
        defer { try? FileManager.default.removeItem(at: out) }
        let tin = k == .hlg ? "arib-std-b67" : "smpte2084"
        let vf = "zscale=tin=\(tin):pin=bt2020:min=gbr:rin=full:t=linear:npl=203:p=bt2020:m=gbr:r=full,format=gbrpf32le,zscale=p=bt709,"
            + "tonemap=tonemap=mobius:param=0.5:desat=0,zscale=t=bt709:r=full,format=gbrp16le," + sysCurve + ",format=rgb24"     // как у вывода: с поправкой под системный перевод
        let args = ["-hide_banner", "-nostdin", "-y", "-loglevel", "error", "-f", "lavfi", "-i", "haldclutsrc=level=8",
                    "-vf", vf, "-frames:v", "1", out.path]
        let r = FFmpegRunner.run(t.ffmpeg, args: args, duration: nil, register: { _ in }, lowPriority: false, progress: { _ in })
        guard r.status == 0, let src = CGImageSourceCreateWithURL(out as CFURL, nil),
              let img = CGImageSourceCreateImageAtIndex(src, 0, nil), img.width == 512, img.height == 512 else { return nil }
        var px = [UInt8](repeating: 0, count: 512 * 512 * 4)
        guard let ctx = CGContext(data: &px, width: 512, height: 512, bitsPerComponent: 8, bytesPerRow: 512 * 4,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        ctx.draw(img, in: CGRect(x: 0, y: 0, width: 512, height: 512))
        var f = [Float](repeating: 1, count: 512 * 512 * 4)
        for i in 0..<(512 * 512) {
            f[i * 4] = Float(px[i * 4]) / 255
            f[i * 4 + 1] = Float(px[i * 4 + 1]) / 255
            f[i * 4 + 2] = Float(px[i * 4 + 2]) / 255
        }
        let d = f.withUnsafeBufferPointer { Data(buffer: $0) }
        try? d.write(to: file(k))
        return d
    }
}
