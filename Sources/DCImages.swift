// Раздел «Картинки» в «Загрузке и конвертации»: уменьшить размер картинок и сжать их.
// Работает встроенными средствами macOS (ImageIO), без ffmpeg и без интернета.
import SwiftUI
import AppKit
import ImageIO
import UniformTypeIdentifiers

enum ImgFormat: String, CaseIterable, Identifiable {
    case keep, jpeg, png, heic, tiff
    var id: String { rawValue }
    var title: String {
        switch self {
        case .keep: return L("img.keep")
        case .jpeg: return "JPEG"
        case .png: return "PNG"
        case .heic: return "HEIC"
        case .tiff: return "TIFF"
        }
    }
    /// У JPEG и HEIC качество задаётся ползунком
    var isLossy: Bool { self == .jpeg || self == .heic }
}

struct ImageJob: Identifiable {
    let id = UUID()
    let input: URL
    let inputSize: Int64
    var edit = ImgEdit()           // поворот, отражение, кадрирование, цвет (мини-редактор)
    var state: JobState = .waiting
}

final class ImageConverter: ObservableObject {
    static let shared = ImageConverter()

    @Published var jobs: [ImageJob] = []
    @Published private(set) var isRunning = false
    @Published var format: ImgFormat { didSet { UserDefaults.standard.set(format.rawValue, forKey: "img.format"); settingsChanged() } }
    @Published var quality: Int { didSet { UserDefaults.standard.set(quality, forKey: "img.quality"); settingsChanged() } }
    /// Длинная сторона в пикселях; 0 — как в оригинале, -1 — своё значение из customSide
    @Published var sizeChoice: Int { didSet { UserDefaults.standard.set(sizeChoice, forKey: "img.size"); settingsChanged() } }
    @Published var customSide: String { didSet { UserDefaults.standard.set(customSide, forKey: "img.customSide"); settingsChanged() } }
    /// 0 — по длинной стороне (только уменьшение), 1 — точный размер «ширина × высота»
    @Published var sizeMode: Int { didSet { UserDefaults.standard.set(sizeMode, forKey: "img.sizeMode"); settingsChanged() } }
    @Published var exactW: String { didSet { UserDefaults.standard.set(exactW, forKey: "img.exactW"); settingsChanged() } }
    @Published var exactH: String { didSet { UserDefaults.standard.set(exactH, forKey: "img.exactH"); settingsChanged() } }
    /// Как вогнать в точный размер: 0 — растянуть, 1 — вписать целиком (поля), 2 — заполнить (лишнее обрезается)
    @Published var fitMode: Int { didSet { UserDefaults.standard.set(fitMode, forKey: "img.fitMode"); settingsChanged() } }
    /// Убирать из файла геопозицию, модель камеры и прочие метаданные (по умолчанию — да)
    /// Сделать иконку: 0 — нет, 1 — .icns (Mac), 2 — .ico (Windows), 3 — папка AppIcon.appiconset для Xcode
    @Published var iconKind: Int { didSet { UserDefaults.standard.set(iconKind, forKey: "img.icon"); settingsChanged() } }
    /// Иконка со скруглением и мягкой тенью, как у приложений macOS (картинка заполняет скруглённый квадрат)
    @Published var iconRound: Bool { didSet { UserDefaults.standard.set(iconRound, forKey: "img.iconRound"); settingsChanged() } }
    @Published var stripMeta: Bool { didSet { UserDefaults.standard.set(stripMeta, forKey: "img.strip"); settingsChanged() } }

    static let sizes = [0, 3840, 2560, 1920, 1600, 1280, 1024, 800, 640]
    private var stopRequested = false

    init() {
        let d = UserDefaults.standard
        format = ImgFormat(rawValue: d.string(forKey: "img.format") ?? "") ?? .keep
        iconKind = min(3, max(0, d.integer(forKey: "img.icon")))
        iconRound = d.bool(forKey: "img.iconRound")
        let q = d.integer(forKey: "img.quality")
        quality = (30...100).contains(q) ? q : 80
        let s = d.object(forKey: "img.size") as? Int ?? 0
        sizeChoice = (ImageConverter.sizes + [-1]).contains(s) ? s : 0
        customSide = d.string(forKey: "img.customSide") ?? "1500"
        stripMeta = d.object(forKey: "img.strip") as? Bool ?? true
        sizeMode = d.integer(forKey: "img.sizeMode") == 1 ? 1 : 0
        exactW = d.string(forKey: "img.exactW") ?? "1920"
        exactH = d.string(forKey: "img.exactH") ?? "1080"
        let fm = d.integer(forKey: "img.fitMode")
        fitMode = (0...2).contains(fm) ? fm : 1
    }

    /// Точный размер или nil (режим «по длинной стороне» или размер не введён)
    var exactSize: (w: Int, h: Int)? {
        guard sizeMode == 1, let w = Int(exactW.trimmingCharacters(in: .whitespaces)), let h = Int(exactH.trimmingCharacters(in: .whitespaces)),
              w > 0, h > 0, w <= 20000, h <= 20000 else { return nil }
        return (w, h)
    }

    var hasWaiting: Bool { jobs.contains { $0.state == .waiting } }
    var hasFinished: Bool { jobs.contains { $0.state.isFinished } }
    var totalsText: String { queueTotals(jobs.map { ($0.inputSize, $0.state) }) }

    /// Нужная длинная сторона: 0 — не менять
    var maxSide: Int {
        if sizeChoice == -1 { return max(0, Int(customSide.trimmingCharacters(in: .whitespaces)) ?? 0) }
        return sizeChoice
    }

    static func isImage(_ u: URL) -> Bool {
        guard let t = UTType(filenameExtension: u.pathExtension.lowercased()) else { return false }
        return t.conforms(to: .image) && !t.conforms(to: .pdf) && !t.conforms(to: .svg)
    }

    func add(_ urls: [URL]) {
        let files = collectFiles(urls, accept: Self.isImage).filter(Self.isImage)
        for f in files {
            let same = f.standardizedFileURL
            if jobs.contains(where: { $0.input.standardizedFileURL == same && !$0.state.isFinished }) { continue }
            jobs.append(ImageJob(input: f, inputSize: fileSize(f)))
        }
    }

    /// Настройки поменялись: уже сделанные картинки снова встают в очередь, кнопка «Конвертировать» загорается
    private func settingsChanged() {
        guard !isRunning else { return }
        for i in jobs.indices { if case .done = jobs[i].state { jobs[i].state = .waiting } }
    }

    func remove(_ id: UUID) { jobs.removeAll { $0.id == id && !$0.state.isRunning } }
    func retry(_ id: UUID) { if let i = jobs.firstIndex(where: { $0.id == id }), jobs[i].state.canRetry { jobs[i].state = .waiting } }
    func clearFinished() { jobs.removeAll { $0.state.isFinished } }
    func clearAll() { jobs.removeAll { !$0.state.isRunning } }
    /// Правка из мини-редактора; уже сделанная картинка снова встаёт в очередь
    func setEdit(_ id: UUID, _ e: ImgEdit) {
        guard let i = jobs.firstIndex(where: { $0.id == id }), !jobs[i].state.isRunning else { return }
        jobs[i].edit = e
        if jobs[i].state.isFinished { jobs[i].state = .waiting }
    }

    func start() {
        guard !isRunning else { return }
        stopRequested = false
        isRunning = true
        next(done: 0)
    }

    func stop() { stopRequested = true }
    func abortForQuit() { stopRequested = true }

    private func next(done: Int) {
        guard !stopRequested, let i = jobs.firstIndex(where: { $0.state == .waiting }) else {
            isRunning = false
            if !stopRequested && done > 0 {
                NSSound(named: NSSound.Name("Glass"))?.play()
                NSApp.requestUserAttention(.informationalRequest)
            }
            return
        }
        jobs[i].state = .running(-1)
        let job = jobs[i]
        let icon = iconKind, round = iconRound, fmt = format, q = quality, side = maxSide, strip = stripMeta, exact = exactSize, fit = fitMode
        let dir = defaultOutputDir(for: job.input)
        DispatchQueue.global(qos: .userInitiated).async {
            let r = Self.convert(job.input, format: fmt, quality: q, maxSide: side, strip: strip, dir: dir, exact: exact, fit: fit, edit: job.edit, icon: icon, round: round)
            DispatchQueue.main.async {
                if let k = self.jobs.firstIndex(where: { $0.id == job.id }) {
                    switch r {
                    case .success(let url): self.jobs[k].state = .done(output: url, size: Self.itemSize(url))
                    case .failure(let e): self.jobs[k].state = .failed(e.message)
                    }
                }
                if case .success = r { self.next(done: done + 1) } else { self.next(done: done) }
            }
        }
    }

    struct ImgError: Error { let message: String }

    /// Читает картинку, при необходимости уменьшает (с учётом поворота из EXIF) и записывает в выбранном формате
    static func convert(_ input: URL, format: ImgFormat, quality: Int, maxSide: Int, strip: Bool, dir: URL,
                        exact: (w: Int, h: Int)? = nil, fit: Int = 1, edit: ImgEdit = ImgEdit(), icon: Int = 0, round: Bool = false) -> Result<URL, ImgError> {
        guard let src = CGImageSourceCreateWithURL(input as CFURL, nil), CGImageSourceGetCount(src) > 0,
              let props = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any] else {
            return .failure(ImgError(message: L("img.errOpen")))
        }
        let w = (props[kCGImagePropertyPixelWidth] as? Int) ?? 0
        let h = (props[kCGImagePropertyPixelHeight] as? Int) ?? 0
        let longest = max(w, h)
        // не увеличиваем: если нужная сторона больше исходной, размер остаётся прежним
        // с правкой картинка читается целиком: кадрирование берёт часть, уменьшение — уже после правки
        let target = (icon != 0 || exact != nil || edit.isActive) ? longest : ((maxSide > 0 && maxSide < longest) ? maxSide : longest)
        let opts: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: max(target, 1)]
        guard var cg = CGImageSourceCreateThumbnailAtIndex(src, 0, opts as CFDictionary) else {
            return .failure(ImgError(message: L("img.errOpen")))
        }
        // мини-редактор: поворот, отражение, кадрирование, цвет; затем уменьшение по длинной стороне (если нет точного размера)
        if edit.isActive {
            guard let e = edit.render(cg, maxSide: exact == nil ? maxSide : 0) else { return .failure(ImgError(message: L("img.errWrite"))) }
            cg = e
        }
        // формат результата: «Как есть» оставляет JPEG, PNG, HEIC и TIFF, остальное (WebP, GIF, BMP…) станет PNG
        var out = format
        if out == .keep {
            let t = UTType(filenameExtension: input.pathExtension.lowercased())
            if t?.conforms(to: .jpeg) == true { out = .jpeg }
            else if t?.conforms(to: .heic) == true { out = .heic }
            else if t?.conforms(to: .tiff) == true { out = .tiff }
            else { out = .png }
        }
        if icon != 0 { return makeIcon(cg, base: input.deletingPathExtension().lastPathComponent, kind: icon, dir: dir, round: round) }
        // точный размер: картинка вгоняется в ширину × высоту (здесь можно и увеличивать)
        if let e = exact {
            let alpha = out == .png || out == .tiff || out == .heic
            guard let ctx = CGContext(data: nil, width: e.w, height: e.h, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: alpha ? CGImageAlphaInfo.premultipliedLast.rawValue : CGImageAlphaInfo.noneSkipLast.rawValue) else {
                return .failure(ImgError(message: L("img.errWrite")))
            }
            ctx.interpolationQuality = .high
            let W = CGFloat(e.w), H = CGFloat(e.h), iw = CGFloat(cg.width), ih = CGFloat(cg.height)
            if out != .png && out != .tiff { ctx.setFillColor(NSColor.white.cgColor); ctx.fill(CGRect(x: 0, y: 0, width: W, height: H)) }   // поля: у PNG и TIFF прозрачные
            let rect: CGRect
            switch fit {
            case 0: rect = CGRect(x: 0, y: 0, width: W, height: H)                              // растянуть
            case 2: let k = max(W / iw, H / ih); rect = CGRect(x: (W - iw * k) / 2, y: (H - ih * k) / 2, width: iw * k, height: ih * k)   // заполнить
            default: let k = min(W / iw, H / ih); rect = CGRect(x: (W - iw * k) / 2, y: (H - ih * k) / 2, width: iw * k, height: ih * k)  // вписать
            }
            ctx.draw(cg, in: rect)
            guard let r = ctx.makeImage() else { return .failure(ImgError(message: L("img.errWrite"))) }
            cg = r
        }
        let uti: UTType, ext: String
        switch out {
        case .jpeg: uti = .jpeg; ext = "jpg"
        case .heic: uti = .heic; ext = "heic"
        case .tiff: uti = .tiff; ext = "tiff"
        default: uti = .png; ext = "png"
        }
        let base = input.deletingPathExtension().lastPathComponent + "-min"
        var url = dir.appendingPathComponent(base + "." + ext)
        var n = 1
        while FileManager.default.fileExists(atPath: url.path) {
            url = dir.appendingPathComponent("\(base) (\(n)).\(ext)")
            n += 1
        }
        let temp = dir.appendingPathComponent("." + url.lastPathComponent + ".partial")
        try? FileManager.default.removeItem(at: temp)
        guard let dest = CGImageDestinationCreateWithURL(temp as CFURL, uti.identifier as CFString, 1, nil) else {
            return .failure(ImgError(message: L("img.errWrite")))
        }
        var p: [CFString: Any] = [:]
        if !strip {
            // метаданные оригинала, кроме поворота (он уже применён к пикселям)
            p = props
            p.removeValue(forKey: kCGImagePropertyOrientation)
            p.removeValue(forKey: kCGImagePropertyPixelWidth)
            p.removeValue(forKey: kCGImagePropertyPixelHeight)
            if var tiff = p[kCGImagePropertyTIFFDictionary] as? [CFString: Any] {
                tiff.removeValue(forKey: kCGImagePropertyTIFFOrientation)
                p[kCGImagePropertyTIFFDictionary] = tiff
            }
        }
        if out.isLossy { p[kCGImageDestinationLossyCompressionQuality] = Double(quality) / 100 }
        CGImageDestinationAddImage(dest, cg, p as CFDictionary)
        guard CGImageDestinationFinalize(dest) else {
            try? FileManager.default.removeItem(at: temp)
            return .failure(ImgError(message: L("img.errWrite")))
        }
        do { try FileManager.default.moveItem(at: temp, to: url) }
        catch { try? FileManager.default.removeItem(at: temp); return .failure(ImgError(message: error.localizedDescription)) }
        return .success(url)
    }
}

extension ImageConverter {
    /// Квадрат side×side: картинка вписана целиком, поля прозрачные
    static func iconSquare(_ cg: CGImage, _ side: Int, round: Bool = false) -> CGImage? {
        guard let ctx = CGContext(data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        ctx.interpolationQuality = .high
        let S = CGFloat(side), iw = CGFloat(cg.width), ih = CGFloat(cg.height)
        if round {
            // сетка иконок macOS: тело 80 % холста, углы около 22 %, мягкая тень снизу; картинка заполняет тело
            let body = S * 0.8047, r = body * 0.2237
            let box = CGRect(x: (S - body) / 2, y: (S - body) / 2, width: body, height: body)
            let path = CGPath(roundedRect: box, cornerWidth: r, cornerHeight: r, transform: nil)
            ctx.saveGState()
            ctx.setShadow(offset: CGSize(width: 0, height: -S * 0.01), blur: S * 0.025, color: CGColor(gray: 0, alpha: 0.35))
            ctx.setFillColor(CGColor(gray: 1, alpha: 1))
            ctx.addPath(path); ctx.fillPath()
            ctx.restoreGState()
            ctx.saveGState()
            ctx.addPath(path); ctx.clip()
            let kf = max(body / iw, body / ih)
            ctx.draw(cg, in: CGRect(x: (S - iw * kf) / 2, y: (S - ih * kf) / 2, width: iw * kf, height: ih * kf))
            ctx.restoreGState()
            return ctx.makeImage()
        }
        let k = min(S / iw, S / ih)
        ctx.draw(cg, in: CGRect(x: (S - iw * k) / 2, y: (S - ih * k) / 2, width: iw * k, height: ih * k))
        return ctx.makeImage()
    }

    /// Размер файла или всей папки (набор иконок для Xcode — папка)
    static func itemSize(_ u: URL) -> Int64 {
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: u.path, isDirectory: &isDir), isDir.boolValue,
              let en = FileManager.default.enumerator(at: u, includingPropertiesForKeys: [.fileSizeKey]) else { return fileSize(u) }
        var n: Int64 = 0
        for case let f as URL in en { n += fileSize(f) }
        return n
    }

    static func pngData(_ cg: CGImage) -> Data? {
        let d = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(d, UTType.png.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(dest, cg, nil)
        return CGImageDestinationFinalize(dest) ? d as Data : nil
    }

    private static func freeURL(_ dir: URL, _ base: String, _ ext: String) -> URL {
        var url = dir.appendingPathComponent(base + (ext.isEmpty ? "" : "." + ext))
        var n = 1
        while FileManager.default.fileExists(atPath: url.path) {
            url = dir.appendingPathComponent("\(base) (\(n))" + (ext.isEmpty ? "" : "." + ext))
            n += 1
        }
        return url
    }

    /// Иконка из картинки: 1 — .icns, 2 — .ico, 3 — AppIcon.appiconset для Xcode (внутри папки «имя-icon»)
    static func makeIcon(_ cg: CGImage, base: String, kind: Int, dir: URL, round: Bool = false) -> Result<URL, ImgError> {
        let fail = Result<URL, ImgError>.failure(ImgError(message: L("img.errWrite")))
        func sq(_ s: Int) -> CGImage? { iconSquare(cg, s, round: round) }
        let fm = FileManager.default
        switch kind {
        case 1:
            let url = freeURL(dir, base + "-icon", "icns")
            let temp = dir.appendingPathComponent("." + url.lastPathComponent + ".partial")
            try? fm.removeItem(at: temp)
            guard let t = UTType("com.apple.icns"), let dest = CGImageDestinationCreateWithURL(temp as CFURL, t.identifier as CFString, 6, nil) else { return fail }
            for s in [16, 32, 128, 256, 512, 1024] { if let im = sq(s) { CGImageDestinationAddImage(dest, im, nil) } }
            guard CGImageDestinationFinalize(dest) else { try? fm.removeItem(at: temp); return fail }
            do { try fm.moveItem(at: temp, to: url) } catch { try? fm.removeItem(at: temp); return .failure(ImgError(message: error.localizedDescription)) }
            return .success(url)
        case 2:
            // .ico: заголовок, записи и PNG-картинки внутри (так понимают Windows с Vista и браузеры)
            let sizes = [16, 24, 32, 48, 64, 128, 256]
            var pngs: [(Int, Data)] = []
            for s in sizes { if let im = sq(s), let d = pngData(im) { pngs.append((s, d)) } }
            guard !pngs.isEmpty else { return fail }
            var out = Data()
            func le16(_ v: Int) { out.append(UInt8(v & 255)); out.append(UInt8((v >> 8) & 255)) }
            func le32(_ v: Int) { for i in 0..<4 { out.append(UInt8((v >> (8 * i)) & 255)) } }
            le16(0); le16(1); le16(pngs.count)
            var off = 6 + 16 * pngs.count
            for (s, d) in pngs {
                out.append(UInt8(s >= 256 ? 0 : s)); out.append(UInt8(s >= 256 ? 0 : s)); out.append(0); out.append(0)
                le16(1); le16(32); le32(d.count); le32(off)
                off += d.count
            }
            for (_, d) in pngs { out.append(d) }
            let url = freeURL(dir, base + "-icon", "ico")
            do { try out.write(to: url, options: .atomic) } catch { return .failure(ImgError(message: error.localizedDescription)) }
            return .success(url)
        default:
            // набор для Xcode: «имя-icon/AppIcon.appiconset» с PNG всех размеров и Contents.json (iPhone, iPad и Mac)
            let outer = freeURL(dir, base + "-icon", "")
            let set = outer.appendingPathComponent("AppIcon.appiconset")
            do { try fm.createDirectory(at: set, withIntermediateDirectories: true) } catch { return .failure(ImgError(message: error.localizedDescription)) }
            for s in [16, 32, 64, 128, 256, 512, 1024] {
                guard let im = sq(s), let d = pngData(im) else { return fail }
                do { try d.write(to: set.appendingPathComponent("icon_\(s).png")) } catch { return .failure(ImgError(message: error.localizedDescription)) }
            }
            var imgs = ["{\"filename\":\"icon_1024.png\",\"idiom\":\"universal\",\"platform\":\"ios\",\"size\":\"1024x1024\"}"]
            for (pt, sc) in [(16, 1), (16, 2), (32, 1), (32, 2), (128, 1), (128, 2), (256, 1), (256, 2), (512, 1), (512, 2)] {
                imgs.append("{\"filename\":\"icon_\(pt * sc).png\",\"idiom\":\"mac\",\"scale\":\"\(sc)x\",\"size\":\"\(pt)x\(pt)\"}")
            }
            let json = "{\"images\":[" + imgs.joined(separator: ",") + "],\"info\":{\"author\":\"xcode\",\"version\":1}}"
            do { try json.write(to: set.appendingPathComponent("Contents.json"), atomically: true, encoding: .utf8) } catch { return .failure(ImgError(message: error.localizedDescription)) }
            return .success(outer)
        }
    }
}

func chooseImageFiles() -> [URL] {
    let p = NSOpenPanel()
    p.allowsMultipleSelection = true
    p.canChooseDirectories = true
    p.canChooseFiles = true
    p.allowedContentTypes = [.image, .folder]
    p.prompt = L("common.add")
    return p.runModal() == .OK ? p.urls : []
}

struct ImagesView: View {
    @ObservedObject var c = ImageConverter.shared
    @State private var targeted = false
    @State private var editing: EditTarget?

    var body: some View {
        SectionPage {
            VStack(alignment: .leading, spacing: 9) {
                if c.iconKind == 0 {
                    OptionRow(L("pre.title"), alignment: .center) { PresetBar(presets: c.presets) }
                    OptionRow(L("common.format")) {
                        Picker("", selection: $c.format) {
                            ForEach(ImgFormat.allCases) { Text($0.title).tag($0) }
                        }
                        .pickerStyle(.segmented).labelsHidden().fixedSize()
                    }
                }
                OptionRow(L("img.icon")) {
                    Picker("", selection: $c.iconKind) {
                        Text(L("img.iconNone")).tag(0)
                        Text(".icns").tag(1)
                        Text(".ico").tag(2)
                        Text("Xcode").tag(3)
                    }
                    .pickerStyle(.segmented).labelsHidden().fixedSize()
                }
                if c.iconKind != 0 {
                    OptionRow("") { Toggle(L("img.iconRound"), isOn: $c.iconRound).toggleStyle(.checkbox) }
                    OptionRow("") { HintText(L("img.iconHint")) }
                }
                if c.iconKind == 0 {
                OptionRow(L("img.size")) {
                    Picker("", selection: $c.sizeMode) {
                        Text(L("img.byLongSide")).tag(0)
                        Text(L("img.exact")).tag(1)
                    }
                    .pickerStyle(.segmented).labelsHidden().fixedSize()
                }
                if c.sizeMode == 1 {
                OptionRow("") {
                    HStack(spacing: 6) {
                        TextField("", text: $c.exactW).frame(width: 64)
                        Text("×").foregroundColor(.secondary)
                        TextField("", text: $c.exactH).frame(width: 64)
                        Text("px").foregroundColor(.secondary)
                        Picker("", selection: $c.fitMode) {
                            Text(L("img.fitStretch")).tag(0)
                            Text(L("img.fitFit")).tag(1)
                            Text(L("img.fitFill")).tag(2)
                        }
                        .pickerStyle(.segmented).labelsHidden().fixedSize()
                        .padding(.leading, 8)
                    }
                }
                OptionRow("") { HintText(L("img.exactHint")) }
                } else {
                OptionRow("") {
                    HStack(spacing: 8) {
                        Picker("", selection: $c.sizeChoice) {
                            Text(L("img.original")).tag(0)
                            ForEach(ImageConverter.sizes.filter { $0 > 0 }, id: \.self) { Text("\($0) px").tag($0) }
                            Text(L("img.custom")).tag(-1)
                        }
                        .labelsHidden().fixedSize()
                        if c.sizeChoice == -1 {
                            TextField("", text: $c.customSide).frame(width: 70)
                            Text("px").foregroundColor(.secondary)
                        }
                    }
                }
                OptionRow("") { HintText(L("img.sizeHint")) }
                }
                OptionRow(L("common.quality")) {
                    if c.format == .png || c.format == .tiff {
                        Text(L("img.lossless")).foregroundColor(.secondary)
                    } else {
                        HStack(spacing: 8) {
                            Slider(value: Binding(get: { Double(c.quality) }, set: { c.quality = Int($0) }), in: 30...100, step: 5)
                                .frame(width: 200)
                            Text("\(c.quality)%").monospacedDigit().frame(width: 44, alignment: .leading)
                        }
                    }
                }
                OptionRow(L("img.meta")) {
                    Toggle(L("img.metaStrip"), isOn: $c.stripMeta).toggleStyle(.checkbox)
                }
                }
                OptionRow(L("common.saveTo")) { Text(L("common.toDownloads")) }
            }
            .disabled(c.isRunning)
        } content: {
            if c.jobs.isEmpty {
                DropZone(icon: "photo", title: L("img.dropTitle"), subtitle: L("img.dropSub"),
                         targeted: targeted) { c.add(chooseImageFiles()) }
            } else {
                List {
                    ForEach(c.jobs) { job in
                        JobRow(input: job.input, inputSize: job.inputSize, duration: nil, state: job.state,
                               edited: job.edit.isActive,
                               canEdit: !job.state.isRunning,
                               onEdit: { editing = EditTarget(id: job.id) },
                               editIcon: "slider.horizontal.3", editHelp: L("job.editImageHelp"), editedHelp: L("job.willEditImage"),
                               onRetry: { c.retry(job.id) }, onRemove: { c.remove(job.id) })
                    }
                }
            }
        } bottom: {
            HStack {
                Button(L("common.add")) { c.add(chooseImageFiles()) }
                Button(L("common.clearFinished")) { c.clearFinished() }.disabled(!c.hasFinished)
                Button(L("common.clearAll")) { c.clearAll() }.disabled(!c.jobs.contains { !$0.state.isRunning })
                Spacer()
                Text(c.totalsText).font(.caption).foregroundColor(.secondary).lineLimit(1)
                if c.isRunning {
                    Button(L("common.stop")) { c.stop() }
                } else {
                    Button(L("common.convert")) { c.start() }
                        .keyboardShortcut(.defaultAction).buttonStyle(MButtonStyle(prominent: true))
                        .disabled(!c.hasWaiting)
                }
            }
        }
        .fileDrop(targeted: $targeted) { c.add($0) }
        .sheet(item: $editing) { target in
            ImageEditorView(jobID: target.id)
        }
    }
}
