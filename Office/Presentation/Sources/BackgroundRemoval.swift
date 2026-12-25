// Удаление фона рисунка. Всё считается на этом Mac, картинка никуда не отправляется.
//  • «Объект» — человека, предмет или животное находит система (Vision);
//  • «Цвет» — убирается ровный фон: логотипы, схемы, скриншоты;
//  • кисть поправляет результат руками.
import AppKit
import SwiftUI
import Vision
import ImageIO

struct BGParams {
    enum Mode { case object, color }
    struct Stroke { var points: [CGPoint]; var radius: Double; var keep: Bool }   // в долях картинки, y сверху вниз
    var mode = Mode.object
    var tolerance = 18.0
    var fromEdges = true
    var soft = 0.0
    var seeds = [CGPoint(x: 0.004, y: 0.004), CGPoint(x: 0.996, y: 0.004), CGPoint(x: 0.004, y: 0.996), CGPoint(x: 0.996, y: 0.996)]
    var strokes: [Stroke] = []
}

/// Точки картинки: RGBA, цвет умножен на прозрачность, первая строка — верхняя
struct Raster {
    let w: Int, h: Int
    var px: [UInt8]

    init?(_ i: CGImage, maxSide: Int?) {
        let k = maxSide.map { min(1, Double($0) / Double(max(i.width, i.height))) } ?? 1
        let ww = max(1, Int((Double(i.width) * k).rounded())), hh = max(1, Int((Double(i.height) * k).rounded()))
        var d = [UInt8](repeating: 0, count: ww * hh * 4)
        let ok = d.withUnsafeMutableBytes { (b: UnsafeMutableRawBufferPointer) -> Bool in
            guard let c = CGContext(data: b.baseAddress, width: ww, height: hh, bitsPerComponent: 8, bytesPerRow: ww * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            c.interpolationQuality = .high
            c.draw(i, in: CGRect(x: 0, y: 0, width: ww, height: hh))
            return true
        }
        guard ok else { return nil }
        w = ww; h = hh; px = d
    }

    static func image(_ px: [UInt8], _ w: Int, _ h: Int) -> CGImage? {
        guard let p = CGDataProvider(data: Data(px) as CFData) else { return nil }
        return CGImage(width: w, height: h, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: w * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                       bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue), provider: p, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
    }
    static func gray(_ px: [UInt8], _ w: Int, _ h: Int) -> CGImage? {
        guard let p = CGDataProvider(data: Data(px) as CFData) else { return nil }
        return CGImage(width: w, height: h, bitsPerComponent: 8, bitsPerPixel: 8, bytesPerRow: w, space: CGColorSpaceCreateDeviceGray(),
                       bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.none.rawValue), provider: p, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
    }

    /// Ровный ли фон: все четыре угла почти одного цвета
    var flatCorners: Bool {
        let last: Int = (h - 1) * w
        let corners: [Int] = [w - 1, last, last + w - 1]
        for i in corners {
            var sum = 0
            for c in 0..<4 {
                let one = Int(px[i * 4 + c]), zero = Int(px[c])
                sum += abs(one - zero)
            }
            if sum >= 30 { return false }
        }
        return true
    }
}

enum BGCore {
    static func render(_ r: Raster, _ p: BGParams, _ subject: CGImage?) -> CGImage? {
        let w = r.w, h = r.h
        var px = r.px
        var mask = [UInt8](repeating: 255, count: w * h)
        switch p.mode {
        case .object:
            if let s = subject { withGray(&mask, w, h) { $0.interpolationQuality = .high; $0.setFillColor(gray: 0, alpha: 1); $0.fill(CGRect(x: 0, y: 0, width: w, height: h)); $0.draw(s, in: CGRect(x: 0, y: 0, width: w, height: h)) } }
        case .color: removeColor(&px, &mask, w, h, p)
        }
        if p.soft > 0.05 {
            let rad: Double = p.soft * Double(max(w, h)) / 1000
            feather(&mask, w, h, max(1, Int(rad.rounded())))
        }
        if !p.strokes.isEmpty {
            withGray(&mask, w, h) { c in
                c.setLineCap(.round); c.setLineJoin(.round)
                for s in p.strokes {
                    c.setStrokeColor(gray: s.keep ? 1 : 0, alpha: 1); c.setFillColor(gray: s.keep ? 1 : 0, alpha: 1)
                    let rad = CGFloat(s.radius * Double(max(w, h)))
                    let pts = s.points.map { CGPoint(x: $0.x * CGFloat(w), y: (1 - $0.y) * CGFloat(h)) }
                    if pts.count == 1 { c.fillEllipse(in: CGRect(x: pts[0].x - rad, y: pts[0].y - rad, width: 2 * rad, height: 2 * rad)) }
                    else if pts.count > 1 { c.setLineWidth(2 * rad); c.beginPath(); c.addLines(between: pts); c.strokePath() }
                }
            }
        }
        px.withUnsafeMutableBufferPointer { b in
            mask.withUnsafeBufferPointer { m in
                for i in 0..<(w * h) where m[i] != 255 {
                    let k = Int(m[i])
                    for c in 0..<4 { b[i * 4 + c] = UInt8(Int(b[i * 4 + c]) * k / 255) }
                }
            }
        }
        return Raster.image(px, w, h)
    }

    private static func withGray(_ m: inout [UInt8], _ w: Int, _ h: Int, _ f: (CGContext) -> Void) {
        m.withUnsafeMutableBytes { (b: UnsafeMutableRawBufferPointer) in
            if let c = CGContext(data: b.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue) { f(c) }
        }
    }

    private static func removeColor(_ px: inout [UInt8], _ mask: inout [UInt8], _ w: Int, _ h: Int, _ p: BGParams) {
        let tol = p.tolerance * 2.2, far = tol * 1.5 + 40
        var seeds: [(Int, (Double, Double, Double))] = []
        for s in p.seeds {
            let sx = Int(Double(s.x) * Double(w)), sy = Int(Double(s.y) * Double(h))
            let x: Int = min(max(sx, 0), w - 1), y: Int = min(max(sy, 0), h - 1)
            let i: Int = y * w + x
            guard px[i * 4 + 3] > 200 else { continue }
            let cr = Double(px[i * 4]), cg = Double(px[i * 4 + 1]), cb = Double(px[i * 4 + 2])
            seeds.append((i, (cr, cg, cb)))
        }
        px.withUnsafeMutableBufferPointer { b in
            mask.withUnsafeMutableBufferPointer { m in
                func dist(_ i: Int, _ c: (Double, Double, Double)) -> Double {
                    let r: Double = Double(b[i * 4]) - c.0
                    let g: Double = Double(b[i * 4 + 1]) - c.1
                    let l: Double = Double(b[i * 4 + 2]) - c.2
                    let sum: Double = r * r + g * g + l * l
                    return sum.squareRoot()
                }
                /// Край буквы или линии наполовину состоит из фона: делаем его полупрозрачным и вычитаем цвет фона, чтобы не было каймы
                func edge(_ i: Int, _ d: Double, _ c: (Double, Double, Double)) {
                    guard m[i] == 255, d < far else { return }
                    let part: Double = (d - tol) / (far - tol)
                    let a: Double = min(1.0, max(0.02, part))
                    m[i] = UInt8(a * 254)
                    let v = [c.0, c.1, c.2]
                    for k in 0..<3 {
                        let old = Double(b[i * 4 + k])
                        let clean: Double = (old - (1 - a) * v[k]) / a
                        b[i * 4 + k] = UInt8(min(255.0, max(0.0, clean)))
                    }
                }
                for (start, c) in seeds {
                    if !p.fromEdges {
                        for i in 0..<(w * h) where m[i] != 0 { let d = dist(i, c); if d <= tol { m[i] = 0 } else { edge(i, d, c) } }
                        continue
                    }
                    guard m[start] != 0 else { continue }
                    var stack = [start]
                    m[start] = 0
                    func visit(_ j: Int) {
                        guard m[j] == 255 else { return }
                        let d = dist(j, c)
                        if d <= tol { m[j] = 0; stack.append(j) } else { edge(j, d, c) }
                    }
                    while let i = stack.popLast() {
                        let x = i % w
                        if x > 0 { visit(i - 1) }
                        if x < w - 1 { visit(i + 1) }
                        if i >= w { visit(i - w) }
                        if i < w * (h - 1) { visit(i + w) }
                    }
                }
            }
        }
    }

    /// Смягчение края внутрь: наружу фон не возвращается
    private static func feather(_ m: inout [UInt8], _ w: Int, _ h: Int, _ r: Int) {
        var t = [Int](repeating: 0, count: w * h)
        let n = 2 * r + 1
        func clamp(_ v: Int, _ top: Int) -> Int { v < 0 ? 0 : (v > top ? top : v) }
        for y in 0..<h {
            let row: Int = y * w
            var s = 0
            for k in -r...r { s += Int(m[row + clamp(k, w - 1)]) }
            for x in 0..<w {
                t[row + x] = s / n
                let add = Int(m[row + clamp(x + r + 1, w - 1)]), sub = Int(m[row + clamp(x - r, w - 1)])
                s += add - sub
            }
        }
        for x in 0..<w {
            var s = 0
            for k in -r...r { s += t[clamp(k, h - 1) * w + x] }
            for y in 0..<h {
                let v: Int = (s / n - 128) * 2
                let add: Int = t[clamp(y + r + 1, h - 1) * w + x], sub: Int = t[clamp(y - r, h - 1) * w + x]
                s += add - sub
                let i: Int = y * w + x
                m[i] = min(m[i], UInt8(clamp(v, 255)))
            }
        }
    }

    /// Маска главного объекта. nil — система ничего не нашла
    static func subject(_ i: CGImage) -> CGImage? {
        let h = VNImageRequestHandler(cgImage: i, options: [:])
        var buf: CVPixelBuffer?
        if #available(macOS 14.0, *) {
            let r = VNGenerateForegroundInstanceMaskRequest()
            guard (try? h.perform([r])) != nil, let o = r.results?.first, !o.allInstances.isEmpty else { return nil }
            buf = try? o.generateScaledMaskForImage(forInstances: o.allInstances, from: h)
        } else {
            let r = VNGeneratePersonSegmentationRequest()   // на старых macOS — только люди
            r.qualityLevel = .accurate; r.outputPixelFormat = kCVPixelFormatType_OneComponent32Float
            guard (try? h.perform([r])) != nil else { return nil }
            buf = r.results?.first?.pixelBuffer
        }
        guard let b = buf, CVPixelBufferGetPixelFormatType(b) == kCVPixelFormatType_OneComponent32Float else { return nil }
        CVPixelBufferLockBaseAddress(b, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(b, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddress(b) else { return nil }
        let w = CVPixelBufferGetWidth(b), hh = CVPixelBufferGetHeight(b), row = CVPixelBufferGetBytesPerRow(b)
        var out = [UInt8](repeating: 0, count: w * hh)
        var any = false
        for y in 0..<hh {
            let f = base.advanced(by: y * row).assumingMemoryBound(to: Float32.self)
            for x in 0..<w {
                let level: Float32 = min(1.0, max(0.0, f[x])) * 255.0
                let v = UInt8(level)
                out[y * w + x] = v
                if v > 128 { any = true }
            }
        }
        return any ? Raster.gray(out, w, hh) : nil
    }
}

/// Исходники рисунков, у которых убран фон: лежат на этом Mac, в саму презентацию прежний фон не попадает
enum Originals {
    private static var folder: URL { Backup.folder.deletingLastPathComponent().appendingPathComponent("Originals", isDirectory: true) }
    private static func prefix(_ b: Blob) -> String { "\(b.crc)-\(b.size)." }
    static func keep(_ original: Data, _ ext: String, for result: Blob) {
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try? original.write(to: folder.appendingPathComponent(prefix(result) + ext), options: .atomic)
    }
    static func find(_ b: Blob) -> URL? {
        (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil))?.first(where: { $0.lastPathComponent.hasPrefix(prefix(b)) })
    }
}

extension Editor {
    func setPictureData(_ name: String, _ p: String, _ i: Int, _ data: Data, _ ext: String) {
        edit(name) {
            let rid = deck.addRel(p, kind: "image", target: deck.addImage(data, ext: ext))
            guard let k = deck.edit(p).at("cSld/spTree")?.kids, i < k.count, let b = k[i].at("blipFill/blip") else { return }
            b.kids.removeAll { $0.local == "extLst" }
            b.attrs.removeAll { $0.k.hasSuffix(":embed") || $0.k.hasSuffix(":link") }
            if ext == "svg" {   // SVG лежит в расширении: в обычном месте PowerPoint его не понимает
                b.kids.append(XNode.make("<a:extLst><a:ext uri=\"{96DAC541-7B7A-43D3-8B79-37D633B846F1}\"><asvg:svgBlip xmlns:asvg=\"http://schemas.microsoft.com/office/drawing/2016/SVG/main\" r:embed=\"\(rid)\"/></a:ext></a:extLst>"))
            } else { b["r:embed"] = rid }
            deck.pruneImages(p)
        }
    }

    func removeBackground() {
        commit()
        guard let p = part, selection.count == 1, let i = selection.first, let n = spTree?.kids[i], let f = pictureFile(n), let win = canvas?.window else { return }
        guard let img = f.blob.image else {
            let a = NSAlert()
            a.messageText = T("У этого рисунка фон убирать не нужно")
            a.informativeText = T("Это векторная картинка (SVG). Обычно фона у неё нет: она прозрачная сама по себе.")
            a.beginSheetModal(for: win)
            return
        }
        let ext = (f.name as NSString).pathExtension.lowercased()
        BGWindow.open(img, over: win) { [weak self] result in
            guard let s = self, let data = result.png() else { return }
            // Если фон убирают второй раз, исходником остаётся самый первый рисунок
            let blob = Blob(data)
            if let first = Originals.find(f.blob), let d = try? Data(contentsOf: first) { Originals.keep(d, first.pathExtension, for: blob) }
            else if let d = try? f.blob.bytes() { Originals.keep(d, ext, for: blob) }
            s.setPictureData("Удаление фона", p, i, data, "png")
        }
    }

    private var originalPicture: URL? {
        guard selection.count == 1, let i = selection.first, let k = spTree?.kids, i < k.count, k[i].local == "pic" else { return nil }
        return pictureFile(k[i]).flatMap { Originals.find($0.blob) }
    }
    var canRestoreBackground: Bool { originalPicture != nil }
    func restoreBackground() {
        commit()
        guard let p = part, let i = selection.first, let u = originalPicture, let d = try? Data(contentsOf: u) else { return }
        setPictureData("Вернуть фон", p, i, d, u.pathExtension)
    }
}

extension CGImage {
    func png() -> Data? {
        let d = NSMutableData()
        guard let o = CGImageDestinationCreateWithData(d as CFMutableData, "public.png" as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(o, self, nil)
        return CGImageDestinationFinalize(o) ? d as Data : nil
    }
}

// MARK: - Окно

final class BGModel: ObservableObject {
    enum Tool { case pick, keep, erase }
    let full: CGImage
    private let small: Raster?
    private var subject: CGImage?
    @Published var p = BGParams() { didSet { refresh() } }
    @Published var tool = Tool.erase
    @Published var brush = 0.03
    @Published var preview: CGImage?
    @Published var busy = false
    @Published var message: String?
    @Published var showOriginal = false
    @Published var back = 0
    private var running = false, again = false, searched = false
    private let queue = DispatchQueue(label: "background", qos: .userInitiated)

    init(_ i: CGImage) {
        full = i
        small = Raster(i, maxSide: 1100)
        preview = i
    }
    func start() { setMode(small?.flatCorners == true ? .color : .object) }

    func setMode(_ m: BGParams.Mode) {
        p.mode = m
        message = nil
        tool = m == .color ? .pick : .erase
        guard m == .object, !searched else { return }
        busy = true
        let img = full
        queue.async {
            let s = BGCore.subject(img)
            DispatchQueue.main.async {
                self.busy = false; self.searched = true; self.subject = s
                if s == nil {
                    self.p.mode = .color; self.tool = .pick
                    self.message = T("Отдельный объект не нашёлся. Уберите фон по цвету или сотрите кистью.")
                } else { self.refresh() }
            }
        }
    }

    /// Пока считается один кадр, следующие изменения не копятся: берётся только последнее
    private func refresh() {
        guard let r = small else { return }
        if running { again = true; return }
        running = true
        let q = p, s = subject
        queue.async {
            let i = BGCore.render(r, q, s)
            DispatchQueue.main.async {
                self.preview = i ?? self.preview
                self.running = false
                if self.again { self.again = false; self.refresh() }
            }
        }
    }

    func finish(_ done: @escaping (CGImage) -> Void) {
        busy = true
        let i = full, q = p, s = subject
        queue.async {
            let out = Raster(i, maxSide: nil).flatMap { BGCore.render($0, q, s) }
            DispatchQueue.main.async { self.busy = false; if let o = out { done(o) } }
        }
    }
}

enum BGWindow {
    static func open(_ img: CGImage, over win: NSWindow, _ done: @escaping (CGImage) -> Void) {
        let m = BGModel(img)
        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 920, height: 620), styleMask: [.titled], backing: .buffered, defer: false)
        w.isReleasedWhenClosed = false
        func close() { win.endSheet(w); DispatchQueue.main.async { w.contentView = nil } }   // окно не держит себя в памяти
        w.contentView = NSHostingView(rootView: BGView(m: m, cancel: { close() }, apply: { m.finish { r in close(); done(r) } }))
        win.beginSheet(w)
        m.start()
    }
}

struct BGView: View {
    @ObservedObject var m: BGModel
    let cancel: () -> Void, apply: () -> Void

    private func mode(_ v: BGParams.Mode, _ icon: String, _ title: String, _ text: String, _ tint: Color) -> some View {
        let on = m.p.mode == v
        return Button { m.setMode(v) } label: {
            HStack(spacing: 10) {
                Sym(icon).font(.system(size: 18, weight: .medium)).foregroundColor(on ? .white : tint).frame(width: 38, height: 34)
                    .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(on ? tint : tint.opacity(0.16)))
                VStack(alignment: .leading, spacing: 1) {
                    Text(T(title)).font(.system(size: 12.5, weight: .semibold))
                    Text(T(text)).font(.system(size: 10.5)).foregroundColor(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
            }.padding(7)
        }.buttonStyle(RibbonButton(on: on, tint: tint))
    }

    private func toolButton(_ t: BGModel.Tool, _ icon: String, _ title: String, _ tint: Color) -> some View {
        Big(icon: icon, title: T(title), tint: tint, on: m.tool == t) { m.tool = t }
    }

    private func slider(_ title: String, _ v: Binding<Double>, _ r: ClosedRange<Double>) -> some View {
        VStack(alignment: .leading, spacing: 1) { Text(T(title)).font(.system(size: 11)); Slider(value: v, in: r).controlSize(.small) }
    }

    var body: some View {
        HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 10) {
                Text(T("Удаление фона")).font(.system(size: 15, weight: .bold))
                mode(.object, "person.and.background.dotted", "Объект", "Человек, предмет или животное на фото", Tint.orange)
                mode(.color, "eyedropper.halffull", "Цвет", "Ровный фон: логотип, схема, скриншот", Tint.blue)
                Divider()
                if m.p.mode == .color {
                    slider("Похожесть цвета", $m.p.tolerance, 1...60)
                    Toggle(T("Только фон снаружи"), isOn: $m.p.fromEdges).font(.system(size: 11.5)).help(T("Включено — такой же цвет внутри рисунка остаётся. Выключено — убирается везде."))
                }
                slider("Мягкость края", $m.p.soft, 0...8)
                Text(T("Поправить руками")).font(.system(size: 11, weight: .semibold)).foregroundColor(.secondary)
                HStack(spacing: 2) {
                    if m.p.mode == .color { toolButton(.pick, "eyedropper", "Указать фон", Tint.blue) }
                    toolButton(.erase, "eraser.fill", "Стереть", Tint.red)
                    toolButton(.keep, "paintbrush.pointed.fill", "Восстановить", Tint.green)
                }
                if m.tool != .pick { slider("Размер кисти", $m.brush, 0.005...0.12) }
                HStack {
                    Button { if !m.p.strokes.isEmpty { m.p.strokes.removeLast() } } label: { Label(T("Мазок назад"), systemImage: "arrow.uturn.backward") }.disabled(m.p.strokes.isEmpty)
                    Button(T("Сбросить")) { let k = m.p.mode; var n = BGParams(); n.mode = k; m.p = n }
                }.controlSize(.small)
                if let t = m.message {
                    HStack(alignment: .top, spacing: 6) { Sym("info.circle.fill").foregroundColor(Tint.orange); Text(t).font(.system(size: 11)).fixedSize(horizontal: false, vertical: true) }
                        .padding(8).background(RoundedRectangle(cornerRadius: 7).fill(Tint.orange.opacity(0.12)))
                }
                Spacer()
            }.padding(16).frame(width: 262).background(Theme.side)
            VStack(spacing: 0) {
                ZStack {
                    BGCanvasHost(m: m)
                    if m.busy { ProgressView().padding(18).background(RoundedRectangle(cornerRadius: 10).fill(Theme.bar)) }
                }
                Rectangle().fill(Theme.line).frame(height: 1)
                HStack(spacing: 8) {
                    ForEach(0..<3, id: \.self) { i in   // на чём смотреть результат
                        Button { m.back = i } label: {
                            Circle().fill(Color(white: [0.78, 1.0, 0.12][i]))
                                .frame(width: 18, height: 18).overlay(Circle().stroke(m.back == i ? Tint.orange : Theme.line, lineWidth: m.back == i ? 2.5 : 1))
                        }.buttonStyle(.plain).help(T(["Клетки", "Белый фон", "Тёмный фон"][i]))
                    }
                    Toggle(T("Показать исходный"), isOn: $m.showOriginal).font(.system(size: 11.5)).padding(.leading, 8)
                    Spacer()
                    Button(T("Отмена"), action: cancel).keyboardShortcut(.cancelAction)
                    Button(T("Готово"), action: apply).keyboardShortcut(.defaultAction).disabled(m.busy)
                }.padding(12).background(Theme.bar)
            }
        }.frame(width: 920, height: 620).accentColor(Tint.orange)
    }
}

struct BGCanvasHost: NSViewRepresentable {
    @ObservedObject var m: BGModel
    func makeNSView(context: Context) -> BGCanvas { BGCanvas(m) }
    func updateNSView(_ v: BGCanvas, context: Context) { v.needsDisplay = true }
}

final class BGCanvas: NSView {
    private let m: BGModel
    private var mouse: NSPoint?
    init(_ m: BGModel) { self.m = m; super.init(frame: .zero) }
    required init?(coder: NSCoder) { fatalError() }
    override var isFlipped: Bool { true }

    private var area: NSRect {
        let w = CGFloat(m.full.width), h = CGFloat(m.full.height)
        let kx: CGFloat = (bounds.width - 40) / w, ky: CGFloat = (bounds.height - 40) / h
        let k: CGFloat = max(0.001, min(kx, ky, 4))
        return NSRect(x: bounds.midX - w * k / 2, y: bounds.midY - h * k / 2, width: w * k, height: h * k)
    }

    override func draw(_ d: NSRect) {
        guard let cg = NSGraphicsContext.current?.cgContext else { return }
        let r = area
        cg.setFillColor(NSColor.windowBackgroundColor.cgColor); cg.fill(bounds)
        cg.saveGState()
        cg.clip(to: r)
        if m.back == 0 {
            cg.setFillColor(NSColor.white.cgColor); cg.fill(r)
            cg.setFillColor(NSColor(white: 0.82, alpha: 1).cgColor)
            let s: CGFloat = 10
            let rows = Int(r.height / s), cols = Int(r.width / s)
            for y in 0...rows {
                for x in 0...cols where (x + y) % 2 == 0 {
                    let px: CGFloat = r.minX + CGFloat(x) * s, py: CGFloat = r.minY + CGFloat(y) * s
                    cg.fill(CGRect(x: px, y: py, width: s, height: s))
                }
            }
        } else { cg.setFillColor(NSColor(white: m.back == 1 ? 1 : 0.12, alpha: 1).cgColor); cg.fill(r) }
        if let i = m.showOriginal ? m.full : m.preview {
            cg.interpolationQuality = .high
            cg.translateBy(x: r.minX, y: r.maxY); cg.scaleBy(x: 1, y: -1)
            cg.draw(i, in: CGRect(origin: .zero, size: r.size))
        }
        cg.restoreGState()
        if m.tool != .pick, let p = mouse, r.insetBy(dx: -20, dy: -20).contains(p) {
            let q = CGFloat(m.brush) * max(r.width, r.height), o = CGRect(x: p.x - q, y: p.y - q, width: 2 * q, height: 2 * q)
            cg.setLineWidth(3); cg.setStrokeColor(NSColor.white.cgColor); cg.strokeEllipse(in: o)
            cg.setLineWidth(1.5); cg.setStrokeColor((m.tool == .keep ? Tint.greenNS : Tint.redNS).cgColor); cg.strokeEllipse(in: o)
        }
    }

    private func unit(_ e: NSEvent) -> CGPoint {
        let p = convert(e.locationInWindow, from: nil), r = area
        return CGPoint(x: (p.x - r.minX) / r.width, y: (p.y - r.minY) / r.height)
    }
    private func track(_ e: NSEvent) { mouse = convert(e.locationInWindow, from: nil); needsDisplay = true }

    override func mouseDown(with e: NSEvent) {
        track(e)
        let u = unit(e)
        if m.tool == .pick {
            guard u.x >= 0, u.x <= 1, u.y >= 0, u.y <= 1 else { return }
            m.p.seeds.append(u)
        } else { m.p.strokes.append(.init(points: [u], radius: m.brush, keep: m.tool == .keep)) }
    }
    override func mouseDragged(with e: NSEvent) {
        track(e)
        guard m.tool != .pick, !m.p.strokes.isEmpty else { return }
        m.p.strokes[m.p.strokes.count - 1].points.append(unit(e))
    }
    override func mouseMoved(with e: NSEvent) { track(e); (m.tool == .pick ? NSCursor.crosshair : NSCursor.arrow).set() }
    override func mouseExited(with e: NSEvent) { mouse = nil; NSCursor.arrow.set(); needsDisplay = true }
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach { removeTrackingArea($0) }
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self, userInfo: nil))
    }
}
