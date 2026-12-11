// Инструмент «Загрузка и конвертация», раздел «Картинки»: мини-редактор перед конвертацией.
// Простые вещи: поворот на 90°, отражение, кадрирование рамкой (свободно или в пропорции), яркость, контраст, насыщенность, чёрно-белое.
// Правка применяется при конвертации (Core Image, встроенными средствами macOS); исходный файл не меняется.
import SwiftUI
import AppKit
import CoreImage
import ImageIO

/// Правка картинки из мини-редактора
struct ImgEdit: Equatable {
    var rotate = 0                 // поворот по часовой стрелке: 0, 90, 180, 270
    var flipH = false
    var flipV = false
    /// Кадрирование: доли повёрнутой картинки, начало — левый верхний угол; nil — без кадрирования
    var crop: CGRect? = nil
    var brightness = 0.0           // −0,5…0,5
    var contrast = 1.0             // 0,5…1,5
    var saturation = 1.0           // 0…2
    var mono = false

    var isActive: Bool {
        rotate % 360 != 0 || flipH || flipV || crop != nil || abs(brightness) > 0.001 || abs(contrast - 1) > 0.001
            || abs(saturation - 1) > 0.001 || mono
    }

    /// Отражения и поворот (то, что меняет раскладку картинки)
    func oriented(_ i: CIImage) -> CIImage {
        var x = i
        if flipH { x = x.oriented(.upMirrored) }
        if flipV { x = x.oriented(.downMirrored) }
        switch ((rotate % 360) + 360) % 360 {
        case 90: x = x.oriented(.right)
        case 180: x = x.oriented(.down)
        case 270: x = x.oriented(.left)
        default: break
        }
        return x.transformed(by: CGAffineTransform(translationX: -x.extent.minX, y: -x.extent.minY))
    }

    /// Цвет: яркость, контраст, насыщенность, чёрно-белое
    func colored(_ i: CIImage) -> CIImage {
        guard abs(brightness) > 0.001 || abs(contrast - 1) > 0.001 || abs(saturation - 1) > 0.001 || mono else { return i }
        return i.applyingFilter("CIColorControls", parameters: [
            kCIInputBrightnessKey: brightness, kCIInputContrastKey: contrast, kCIInputSaturationKey: mono ? 0 : saturation])
    }

    /// Всё вместе: раскладка, кадрирование, цвет
    func apply(_ i: CIImage) -> CIImage {
        var x = oriented(i)
        if let c = crop {
            let W = x.extent.width, H = x.extent.height
            let r = CGRect(x: c.minX * W, y: (1 - c.maxY) * H, width: c.width * W, height: c.height * H).integral
                .intersection(x.extent)
            if r.width >= 1, r.height >= 1 {
                x = x.cropped(to: r).transformed(by: CGAffineTransform(translationX: -r.minX, y: -r.minY))
            }
        }
        return colored(x)
    }

    private static let ctx = CIContext(options: [.workingColorSpace: CGColorSpace(name: CGColorSpace.sRGB) as Any])

    /// Правка готовой картинки (для конвертации); maxSide > 0 — после правки уменьшить до этой длинной стороны
    func render(_ cg: CGImage, maxSide: Int) -> CGImage? {
        var x = apply(CIImage(cgImage: cg))
        let longest = max(x.extent.width, x.extent.height)
        if maxSide > 0, CGFloat(maxSide) < longest {
            let k = CGFloat(maxSide) / longest
            x = x.applyingFilter("CILanczosScaleTransform", parameters: [kCIInputScaleKey: k, kCIInputAspectRatioKey: 1])
            x = x.transformed(by: CGAffineTransform(translationX: -x.extent.minX, y: -x.extent.minY))
        }
        let r = x.extent.integral
        return Self.ctx.createCGImage(x, from: r, format: .RGBA8, colorSpace: CGColorSpace(name: CGColorSpace.sRGB))
    }
}

/// Пропорции рамки кадрирования
enum CropAspect: Int, CaseIterable, Identifiable {
    case free, square, r43, r32, r169, r916, r34
    var id: Int { rawValue }
    var title: String {
        switch self {
        case .free: return L("ie.free")
        case .square: return "1:1"
        case .r43: return "4:3"
        case .r32: return "3:2"
        case .r169: return "16:9"
        case .r916: return "9:16"
        case .r34: return "3:4"
        }
    }
    var ratio: CGFloat? {
        switch self {
        case .free: return nil
        case .square: return 1
        case .r43: return 4.0 / 3
        case .r32: return 3.0 / 2
        case .r169: return 16.0 / 9
        case .r916: return 9.0 / 16
        case .r34: return 3.0 / 4
        }
    }
}

struct ImageEditorView: View {
    let jobID: UUID
    @Environment(\.dismiss) private var dismiss
    @State private var edit: ImgEdit
    @State private var base: CIImage?           // уменьшенная копия для просмотра (с поворотом из EXIF)
    @State private var preview: NSImage?
    @State private var aspect: CropAspect = .free
    @State private var cropOn: Bool
    @State private var dragStart: CGRect?
    private let title: String
    private let input: URL?
    private static let ctx = CIContext()

    init(jobID: UUID) {
        self.jobID = jobID
        let job = ImageConverter.shared.jobs.first { $0.id == jobID }
        title = job?.input.lastPathComponent ?? ""
        input = job?.input
        _edit = State(initialValue: job?.edit ?? ImgEdit())
        _cropOn = State(initialValue: job?.edit.crop != nil)
    }

    /// Размер повёрнутой картинки (для пропорций рамки)
    private var orientedSize: CGSize { base.map { edit.oriented($0).extent.size } ?? CGSize(width: 1, height: 1) }

    var body: some View {
        VStack(spacing: 8) {
            ToolHeaderCard(symbol: "photo", title: title, subtitle: L("ie.sub"))

            // просмотр: картинка с поворотом и цветом; при кадрировании — рамка поверх, вне рамки затемнено
            GeometryReader { g in
                let fit = fitRect(in: g.size)
                ZStack(alignment: .topLeading) {
                    Color.black.opacity(0.85)
                    if let img = preview {
                        Image(nsImage: img).resizable().frame(width: fit.width, height: fit.height).offset(x: fit.minX, y: fit.minY)
                    } else {
                        ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                    if cropOn, let c = edit.crop, preview != nil { cropOverlay(c, fit) }
                }
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            }
            .frame(minHeight: 340)
            .padding(8)
            .mZone()

            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 8) {
                    MToolGroup {
                        Button { rotate(-90) } label: { MLabel(L("ie.rotL"), "rotate.left", .blue) }.help(L("ie.rotLHelp"))
                        Button { rotate(90) } label: { MLabel(L("ie.rotR"), "rotate.right", .blue) }.help(L("ie.rotRHelp"))
                    }
                    MToolGroup {
                        Button { edit.flipH.toggle(); resetCrop() } label: { MLabel(L("ie.flipH"), "arrow.left.and.right.righttriangle.left.righttriangle.right", .purple) }
                        Button { edit.flipV.toggle(); resetCrop() } label: { MLabel(L("ie.flipV"), "arrow.up.and.down.righttriangle.up.righttriangle.down", .purple) }
                    }
                    MToolGroup {
                        Toggle(isOn: Binding(get: { cropOn }, set: { v in
                            cropOn = v
                            if v { setAspect(aspect) } else { edit.crop = nil }
                        })) { MLabel(L("ie.crop"), "crop", .orange) }
                            .toggleStyle(.button)
                        Picker("", selection: Binding(get: { aspect }, set: { a in aspect = a; if cropOn { setAspect(a) } })) {
                            ForEach(CropAspect.allCases) { Text($0.title).tag($0) }
                        }
                        .labelsHidden().fixedSize()
                        .disabled(!cropOn)
                    }
                    Spacer(minLength: 0)
                }
                slider(L("ie.brightness"), value: $edit.brightness, range: -0.5...0.5, neutral: 0)
                slider(L("ie.contrast"), value: $edit.contrast, range: 0.5...1.5, neutral: 1)
                HStack(spacing: 10) {
                    slider(L("ie.saturation"), value: $edit.saturation, range: 0...2, neutral: 1).disabled(edit.mono)
                    Toggle(L("ie.mono"), isOn: $edit.mono).toggleStyle(.checkbox).fixedSize()
                }
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .mZone()

            MButtonPanel(status: statusText) {
                mPanelButton(L("ed.resetAll")) { edit = ImgEdit(); cropOn = false; aspect = .free }
                    .disabled(!edit.isActive)
                mPanelButton(L("common.cancel")) { dismiss() }.keyboardShortcut(.cancelAction)
                mPanelButton(L("common.done"), prominent: true) {
                    var e = edit
                    if !cropOn { e.crop = nil }
                    ImageConverter.shared.setEdit(jobID, e)
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(10)
        .frame(width: 820, height: 720)
        .background(MTheme.window)
        .mToolStyle()
        .onAppear(perform: load)
        .onChange(of: edit) { _ in redraw() }
    }

    // MARK: просмотр

    private var statusText: String {
        let s = orientedSize
        guard let c = edit.crop, cropOn, base != nil, let px = sourcePixels else { return edit.isActive ? L("ie.willApply") : L("ie.noChanges") }
        // размер результата кадрирования в пикселях оригинала
        let k = max(px.width, px.height) / max(s.width, s.height)
        return LF("ie.cropSize", String(Int((c.width * s.width * k).rounded())), String(Int((c.height * s.height * k).rounded())))
    }

    /// Размер оригинала с учётом поворота из EXIF
    @State private var sourcePixels: CGSize?

    private func load() {
        guard let u = input else { return }
        DispatchQueue.global(qos: .userInitiated).async {
            guard let src = CGImageSourceCreateWithURL(u as CFURL, nil) else { return }
            let opts: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true,
                                         kCGImageSourceCreateThumbnailWithTransform: true,
                                         kCGImageSourceThumbnailMaxPixelSize: 1600]
            guard let cg = CGImageSourceCreateThumbnailAtIndex(src, 0, opts as CFDictionary) else { return }
            var px: CGSize?
            if let p = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any],
               let w = p[kCGImagePropertyPixelWidth] as? Int, let h = p[kCGImagePropertyPixelHeight] as? Int {
                let o = (p[kCGImagePropertyOrientation] as? Int) ?? 1
                px = o >= 5 ? CGSize(width: h, height: w) : CGSize(width: w, height: h)
            }
            let ci = CIImage(cgImage: cg)
            DispatchQueue.main.async {
                base = ci
                sourcePixels = px
                if cropOn && edit.crop == nil { setAspect(aspect) }
                redraw()
            }
        }
    }

    /// Просмотр: поворот, отражение и цвет (кадрирование показывается рамкой, а не обрезкой)
    private func redraw() {
        guard let b = base else { return }
        let x = edit.colored(edit.oriented(b))
        guard let cg = Self.ctx.createCGImage(x, from: x.extent) else { return }
        preview = NSImage(cgImage: cg, size: x.extent.size)
    }

    /// Где картинка лежит в области просмотра (вписана по центру)
    private func fitRect(in area: CGSize) -> CGRect {
        let s = orientedSize
        let k = min(area.width / max(1, s.width), area.height / max(1, s.height))
        let w = s.width * k, h = s.height * k
        return CGRect(x: (area.width - w) / 2, y: (area.height - h) / 2, width: w, height: h)
    }

    // MARK: правка

    private func rotate(_ d: Int) {
        edit.rotate = ((edit.rotate + d) % 360 + 360) % 360
        resetCrop()
    }

    /// Раскладка поменялась — рамка кадрирования ставится заново (в той же пропорции)
    private func resetCrop() { if cropOn { setAspect(aspect) } }

    /// Рамка в выбранной пропорции: самая большая по центру
    private func setAspect(_ a: CropAspect) {
        let s = orientedSize
        guard let r = a.ratio else {
            edit.crop = edit.crop ?? CGRect(x: 0.05, y: 0.05, width: 0.9, height: 0.9)
            return
        }
        // r — ширина / высота в пикселях; в долях: w_n * W / (h_n * H) = r
        var w: CGFloat = 1, h = (s.width / max(1, s.height)) / r
        if h > 1 { h = 1; w = r * s.height / max(1, s.width) }
        edit.crop = CGRect(x: (1 - w) / 2, y: (1 - h) / 2, width: w, height: h)
    }

    /// Рамка кадрирования: тянуть за любое место внутри рамки — двигать, за углы — менять размер (в выбранной пропорции)
    @ViewBuilder
    private func cropOverlay(_ c: CGRect, _ fit: CGRect) -> some View {
        let r = CGRect(x: fit.minX + c.minX * fit.width, y: fit.minY + c.minY * fit.height, width: c.width * fit.width, height: c.height * fit.height)
        ZStack(alignment: .topLeading) {
            // затемнение вне рамки
            Path { p in p.addRect(fit); p.addRect(r) }
                .fill(Color.black.opacity(0.5), style: FillStyle(eoFill: true))
                .allowsHitTesting(false)
            Rectangle().strokeBorder(Color.white, lineWidth: 1.5)
                .frame(width: r.width, height: r.height).offset(x: r.minX, y: r.minY)
                .allowsHitTesting(false)
            // перемещение: схватить можно рамку в любом её месте (в любом режиме пропорций) — она едет за мышью на то же расстояние; жест в общих координатах окна, поэтому не сбивается, когда рамка едет (а не на самой рамке, которая едет за мышью); берётся, если нажали внутри рамки
            Color.clear
                .frame(width: r.width, height: r.height)
                .contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 1, coordinateSpace: .global).onChanged { v in
                    if dragStart == nil { dragStart = c }
                    guard let s0 = dragStart else { return }
                    var n = s0
                    n.origin.x = max(0, min(s0.minX + v.translation.width / fit.width, 1 - s0.width))
                    n.origin.y = max(0, min(s0.minY + v.translation.height / fit.height, 1 - s0.height))
                    edit.crop = n
                }.onEnded { _ in dragStart = nil })
                .offset(x: r.minX, y: r.minY)      // сдвиг — после contentShape: иначе область нажатия остаётся в углу, а не на рамке
            ForEach(0..<4, id: \.self) { k in
                let px = k % 2 == 0 ? r.minX : r.maxX, py = k < 2 ? r.minY : r.maxY
                RoundedRectangle(cornerRadius: 2).fill(Color.white)
                    .frame(width: 12, height: 12)
                    .shadow(color: .black.opacity(0.4), radius: 1)
                    .offset(x: px - 6, y: py - 6)
                    .gesture(DragGesture(coordinateSpace: .named("imgCrop")).onChanged { v in
                        if dragStart == nil { dragStart = c }
                        guard let s0 = dragStart else { return }
                        edit.crop = resized(s0, corner: k, dx: v.translation.width / fit.width, dy: v.translation.height / fit.height)
                    }.onEnded { _ in dragStart = nil })
            }
        }
        .coordinateSpace(name: "imgCrop")
    }

    /// Рамка после того, как угол k (0 — левый верхний, 1 — правый верхний, 2 — левый нижний, 3 — правый нижний) сдвинули на dx, dy
    private func resized(_ s0: CGRect, corner k: Int, dx: CGFloat, dy: CGFloat) -> CGRect {
        let minS: CGFloat = 0.03
        var x0 = s0.minX, y0 = s0.minY, x1 = s0.maxX, y1 = s0.maxY
        if k % 2 == 0 { x0 = min(max(0, x0 + dx), x1 - minS) } else { x1 = max(min(1, x1 + dx), x0 + minS) }
        if k < 2 { y0 = min(max(0, y0 + dy), y1 - minS) } else { y1 = max(min(1, y1 + dy), y0 + minS) }
        if let ratio = aspect.ratio {
            // пропорция: высота — по ширине, угол напротив стоит на месте; не помещается — ширина по высоте
            let s = orientedSize
            let toH = (s.width / max(1, s.height)) / ratio
            var w = x1 - x0, h = w * toH
            let maxH = k < 2 ? y1 : 1 - y0
            if h > maxH { h = maxH; w = h / toH }
            if k % 2 == 0 { x0 = x1 - w } else { x1 = x0 + w }
            if k < 2 { y0 = y1 - h } else { y1 = y0 + h }
        }
        return CGRect(x: x0, y: y0, width: x1 - x0, height: y1 - y0)
    }

    private func slider(_ title: String, value: Binding<Double>, range: ClosedRange<Double>, neutral: Double) -> some View {
        HStack(spacing: 8) {
            Text(title).frame(width: 110, alignment: .leading)
            Slider(value: value, in: range)
            Text(String(format: "%+.0f", (value.wrappedValue - neutral) / (range.upperBound - range.lowerBound) * 200))
                .monospacedDigit().foregroundColor(.secondary).frame(width: 40, alignment: .trailing)
            Button { value.wrappedValue = neutral } label: { Image(systemName: "arrow.counterclockwise") }
                .buttonStyle(.borderless)
                .disabled(abs(value.wrappedValue - neutral) < 0.001)
                .help(L("ed.reset"))
        }
    }
}
