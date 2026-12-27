import AppKit
import SwiftUI
import CoreImage

// Коррекция в «Рисунке»: то же окно, что у рисунков в «Презентации», — свет, цвет, детали, эффекты, фильтры, перекраска, объём и поворот.
// Правится весь рисунок или выделенная часть. Считается на этом Mac (Core Image); объём — в DrawingSolid.swift.
// Код взят из Office/Presentation/Sources/PictureAdjust.swift; имена начинаются с D, чтобы не пересекаться с остальным «Пуском».

struct DAdjust: Codable, Equatable {
    var auto = false
    var exposure = 0.0, brightness = 0.0, contrast = 0.0, highlights = 0.0, shadows = 0.0, gamma = 0.0
    var saturation = 0.0, vibrance = 0.0, warmth = 0.0, tint = 0.0, hue = 0.0
    var sharp = 0.0, clarity = 0.0, noise = 0.0
    var blur = 0.0, mosaic = 0.0, vignette = 0.0
    var preset = ""
    var paint = "", paintAmount = 100.0, paintSolid = false      // цвет перекраски (RRGGBB), сила, заливка силуэта

    var isNeutral: Bool { var x = self; x.paintAmount = 100; x.paintSolid = false; return x == DAdjust() }

    static let presets: [(id: String, name: String)] = [
        ("", "Без фильтра"), ("CIPhotoEffectChrome", "Хром"), ("CIPhotoEffectFade", "Выцветший"), ("CIPhotoEffectInstant", "Моментальный"), ("CIPhotoEffectProcess", "Холодный"),
        ("CIPhotoEffectTransfer", "Тёплый"), ("CIPhotoEffectMono", "Чёрно-белый"), ("CIPhotoEffectTonal", "Мягкий ч/б"), ("CIPhotoEffectNoir", "Нуар"), ("CISepiaTone", "Сепия"), ("CIColorInvert", "Негатив")]

    func apply(_ src: CIImage) -> CIImage {
        let area = src.extent, side = Double(max(area.width, area.height))
        var i = src
        if auto {
            for f in src.autoAdjustmentFilters(options: [.redEye: false]) { f.setValue(i, forKey: kCIInputImageKey); i = f.outputImage ?? i }
        }
        // Свет
        if exposure != 0 { i = i.applyingFilter("CIExposureAdjust", parameters: ["inputEV": exposure / 50]) }
        if highlights != 0 || shadows != 0 {
            let hi: Double = 1 + highlights / 100, lo: Double = shadows / 100
            i = i.applyingFilter("CIHighlightShadowAdjust", parameters: ["inputHighlightAmount": hi, "inputShadowAmount": lo])
        }
        if gamma != 0 { let power: Double = pow(2.0, -gamma / 100); i = i.applyingFilter("CIGammaAdjust", parameters: ["inputPower": power]) }
        if brightness != 0 || contrast != 0 || saturation != 0 {
            let c: Double = contrast > 0 ? 1 + contrast / 125 : 1 + contrast / 160
            let b: Double = brightness / 280, s: Double = 1 + saturation / 100
            i = i.applyingFilter("CIColorControls", parameters: ["inputBrightness": b, "inputContrast": c, "inputSaturation": s])
        }
        // Цвет
        if vibrance != 0 { i = i.applyingFilter("CIVibrance", parameters: ["inputAmount": vibrance / 100]) }
        if warmth != 0 || tint != 0 {
            let t = warmth / 100, g = tint / 100
            let r = CGFloat(1 + 0.22 * t), gr = CGFloat(1 - 0.18 * g), b = CGFloat(1 - 0.28 * t)
            let rv = CIVector(x: r, y: 0, z: 0, w: 0), gv = CIVector(x: 0, y: gr, z: 0, w: 0), bv = CIVector(x: 0, y: 0, z: b, w: 0)
            i = i.applyingFilter("CIColorMatrix", parameters: ["inputRVector": rv, "inputGVector": gv, "inputBVector": bv])
        }
        if hue != 0 { let angle: Double = hue / 180 * Double.pi; i = i.applyingFilter("CIHueAdjust", parameters: ["inputAngle": angle]) }
        // Детали. Радиусы — в долях картинки, чтобы предпросмотр совпадал с итогом
        if noise > 0 { i = i.applyingFilter("CINoiseReduction", parameters: ["inputNoiseLevel": noise / 1200, "inputSharpness": 0.4]) }
        if clarity > 0 { i = i.clampedToExtent().applyingFilter("CIUnsharpMask", parameters: ["inputRadius": side * 0.02, "inputIntensity": clarity / 130]).cropped(to: area) }
        if sharp > 0 { i = i.clampedToExtent().applyingFilter("CIUnsharpMask", parameters: ["inputRadius": max(0.8, side * 0.0012), "inputIntensity": sharp / 40]).cropped(to: area) }
        if !preset.isEmpty { i = i.applyingFilter(preset) }
        if let c = DRGBA(hex: paint) {
            let color = CIColor(red: CGFloat(c.r), green: CGFloat(c.g), blue: CGFloat(c.b)), k = paintAmount / 100
            if paintSolid {
                let flat = CIImage(color: CIColor(red: color.red, green: color.green, blue: color.blue, alpha: CGFloat(k))).cropped(to: area)
                i = flat.applyingFilter("CISourceAtopCompositing", parameters: ["inputBackgroundImage": i])
            } else { i = i.applyingFilter("CIColorMonochrome", parameters: ["inputColor": color, "inputIntensity": k]) }
        }
        if vignette > 0 { i = i.applyingFilter("CIVignette", parameters: ["inputIntensity": vignette / 45, "inputRadius": 1.6]) }
        // Прозрачные места остаются прозрачными
        i = i.cropped(to: area).applyingFilter("CISourceInCompositing", parameters: ["inputBackgroundImage": src])
        if mosaic > 0 {
            let s = max(2, side * mosaic / 1600)
            i = i.clampedToExtent().applyingFilter("CIPixellate", parameters: ["inputScale": s, "inputCenter": CIVector(x: area.midX, y: area.midY)]).cropped(to: area)
        }
        if blur > 0 { i = i.clampedToExtent().applyingFilter("CIGaussianBlur", parameters: ["inputRadius": side * blur / 3500]).cropped(to: area) }
        return i.cropped(to: area)
    }

    private static let context = CIContext(options: nil)
    func render(_ g: CGImage) -> CGImage? {
        let i = CIImage(cgImage: g)
        return DAdjust.context.createCGImage(apply(i), from: i.extent, format: .RGBA8, colorSpace: CGColorSpace(name: CGColorSpace.sRGB)!)
    }
}

// MARK: - Окно

final class DAdjustModel: ObservableObject {
    @Published var a: DAdjust { didSet { if oldValue != a { refresh() } } }
    @Published var clear: Double
    @Published var preview: CGImage?
    @Published var thumbs: [String: CGImage] = [:]
    @Published var busy = false
    @Published var original = false
    let small: CGImage?, theme: [String], part: Bool        // part — правится выделенный кусок
    private var running = false, again = false
    private let queue = DispatchQueue(label: "adjust", qos: .userInitiated)

    init(_ i: CGImage, _ a: DAdjust, clear: Double, theme: [String], part: Bool) {
        self.a = a; self.clear = clear; self.theme = theme; self.part = part
        let r = DRaster(i, maxSide: 1200)
        small = r.flatMap { DRaster.image($0.px, $0.w, $0.h) }
        preview = small
    }

    func start() {
        refresh()
        guard let s = small, let t = DRaster(s, maxSide: 150), let tiny = DRaster.image(t.px, t.w, t.h) else { return }
        queue.async {
            for p in DAdjust.presets {
                var a = DAdjust(); a.preset = p.id
                let i = a.render(tiny)
                DispatchQueue.main.async { self.thumbs[p.id] = i }
            }
        }
    }

    /// Считается только последнее положение ползунков, промежуточные не копятся
    private func refresh() {
        guard let s = small else { return }
        if running { again = true; return }
        running = true
        let q = a
        queue.async {
            let i = q.render(s)
            DispatchQueue.main.async {
                self.preview = i ?? self.preview
                self.running = false
                if self.again { self.again = false; self.refresh() }
            }
        }
    }
}

/// Итог коррекции: картинка и сдвиг её середины (в точках) — повёрнутый в объёме рисунок занимает другое место
struct DAdjustResult { let image: CGImage, dx: CGFloat, dy: CGFloat }

enum DAdjustWindow {
    private static let colors = ["000000", "7F7F7F", "FFFFFF", "ED1C24", "FF7F27", "FFF200", "22B14C", "00A2E8", "A349A4"]

    /// done получает итог или nil, если ничего не изменили
    static func open(_ i: CGImage, part: Bool, over win: NSWindow, _ done: @escaping (DAdjustResult?) -> Void) {
        let m = DAdjustModel(i, DAdjust(), clear: 0, theme: colors, part: part), sm = DSolidModel(DSolid())
        sm.render = { [weak m] s, w, h in
            guard let m = m, let p = m.preview else { return nil }
            return DSolidRender.preview(p, s, alpha: 1 - m.clear / 100, w, h)
        }
        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1040, height: 700), styleMask: [.titled], backing: .buffered, defer: false)
        w.isReleasedWhenClosed = false
        func close() { win.endSheet(w); DispatchQueue.main.async { w.contentView = nil } }
        func apply() {
            let a = m.a, s = sm.s, alpha = 1 - m.clear / 100
            if a.isNeutral, s.isFlat, alpha == 1 { close(); done(nil); return }
            m.busy = true
            DispatchQueue.global(qos: .userInitiated).async {
                let r = (a.isNeutral ? i : a.render(i)).flatMap { DSolidRender.finish($0, s, alpha: alpha) }
                DispatchQueue.main.async { m.busy = false; close(); if r == nil { NSSound.beep() }; done(r) }
            }
        }
        w.contentView = NSHostingView(rootView: DAdjustView(m: m, sm: sm, cancel: { close() }, done: { apply() }))
        win.beginSheet(w)
        m.start()
    }
}

struct DAdjustView: View {
    @ObservedObject var m: DAdjustModel
    @ObservedObject var sm: DSolidModel
    @State private var tab = 0
    let cancel: () -> Void, done: () -> Void
    @State private var custom = Color.orange

    private func section<V: View>(_ icon: String, _ title: String, _ tint: Color, @ViewBuilder _ v: () -> V) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 7) {
                DSym(icon).font(.system(size: 11, weight: .semibold)).foregroundColor(.white).frame(width: 22, height: 22).background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(tint))
                Text(T(title)).font(.system(size: 12.5, weight: .semibold))
            }
            v()
        }
        .padding(10).frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(DTheme.card))
        .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).stroke(DTheme.line, lineWidth: 0.75))
    }

    /// Ползунок: двойной щелчок по названию возвращает ноль
    private func row(_ title: String, _ v: Binding<Double>, _ r: ClosedRange<Double> = -100...100) -> some View {
        HStack(spacing: 8) {
            Text(T(title)).font(.system(size: 11.5)).foregroundColor(v.wrappedValue == 0 ? .primary : DTint.orange).frame(width: 96, alignment: .leading)
                .contentShape(Rectangle()).onTapGesture(count: 2) { v.wrappedValue = 0 }.help(T("Двойной щелчок по названию — сбросить"))
            Slider(value: Binding(get: { v.wrappedValue }, set: { v.wrappedValue = abs($0) < 2 ? 0 : $0.rounded() }), in: r).controlSize(.small)   // у нуля ползунок «прилипает»
            DNumberField(value: v.wrappedValue, digits: 0) { v.wrappedValue = min(max($0, r.lowerBound), r.upperBound) }.frame(width: 42, height: 20)
        }
    }

    private func dot(_ hex: String) -> some View {
        Button { m.a.paint = m.a.paint == hex ? "" : hex } label: {
            Circle().fill(Color(nsColor: (DRGBA(hex: hex) ?? .black).ns)).frame(width: 19, height: 19)
                .overlay(Circle().stroke(m.a.paint == hex ? DTint.orange : DTheme.line, lineWidth: m.a.paint == hex ? 2.5 : 1))
        }.buttonStyle(.plain)
    }

    private var sliders: some View {
        VStack(spacing: 10) {
            section("sun.max.fill", "Свет", Color(red: 0.92, green: 0.62, blue: 0.10)) {
                row("Яркость", $m.a.brightness); row("Контраст", $m.a.contrast); row("Экспозиция", $m.a.exposure)
                row("Светлые места", $m.a.highlights, -100...0); row("Тени", $m.a.shadows); row("Гамма", $m.a.gamma)
            }
            section("paintpalette.fill", "Цвет", DTint.pink) {
                row("Насыщенность", $m.a.saturation); row("Сочность", $m.a.vibrance); row("Температура", $m.a.warmth)
                row("Оттенок", $m.a.tint); row("Сдвиг цвета", $m.a.hue, -180...180)
            }
            section("circle.lefthalf.filled", "Прозрачность", DTint.teal) { row("Прозрачность", $m.clear, 0...100) }
            section("triangle.fill", "Детали", DTint.blue) {
                row("Резкость", $m.a.sharp, 0...100); row("Чёткость", $m.a.clarity, 0...100); row("Убрать шум", $m.a.noise, 0...100)
            }
            section("sparkles", "Эффекты", DTint.violet) {
                row("Размытие", $m.a.blur, 0...100); row("Мозаика", $m.a.mosaic, 0...100); row("Виньетка", $m.a.vignette, 0...100)
            }
            section("paintbrush.fill", "Перекрасить", DTint.green) {
                HStack(spacing: 6) { ForEach(m.theme.indices, id: \.self) { dot(m.theme[$0]) } }
                HStack {
                    ColorPicker(T("Другой цвет"), selection: $custom, supportsOpacity: false).font(.system(size: 11.5))
                        .onChange(of: custom) { c in if let n = NSColor(c).usingColorSpace(.sRGB) { m.a.paint = DRGBA(r: Double(n.redComponent), g: Double(n.greenComponent), b: Double(n.blueComponent)).hex } }
                    Spacer()
                    Button(T("Не красить")) { m.a.paint = "" }.controlSize(.small).disabled(m.a.paint.isEmpty)
                }
                if !m.a.paint.isEmpty {
                    row("Сила", $m.a.paintAmount, 0...100)
                    Toggle(T("Одним цветом, как силуэт"), isOn: $m.a.paintSolid).font(.system(size: 11.5)).help(T("Для логотипов и значков: рисунок станет одного цвета"))
                }
            }
        }
    }

    private var filters: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(DAdjust.presets, id: \.id) { p in
                    let on = m.a.preset == p.id
                    Button { m.a.preset = p.id } label: {
                        VStack(spacing: 4) {
                            ZStack {
                                Color(white: 0.9)
                                if let i = m.thumbs[p.id] { Image(decorative: i, scale: 1).resizable().aspectRatio(contentMode: .fill) }
                            }.frame(width: 74, height: 50).clipShape(RoundedRectangle(cornerRadius: 6)).overlay(RoundedRectangle(cornerRadius: 6).stroke(on ? DTint.orange : DTheme.line, lineWidth: on ? 2.5 : 1))
                            Text(T(p.name)).font(.system(size: 10, weight: on ? .semibold : .regular)).foregroundColor(on ? DTint.orange : .primary).lineLimit(1)
                        }.frame(width: 80)
                    }.buttonStyle(.plain)
                }
            }.padding(.horizontal, 14).padding(.vertical, 10)
        }.background(DTheme.bar)
    }

    private var controls: some View {
        VStack(spacing: 0) {
            HStack {
                VStack(alignment: .leading, spacing: 1) {
                    Text(T("Коррекция")).font(.system(size: 15, weight: .bold))
                    if m.part { Text(T("Только выделенная часть")).font(.system(size: 11)).foregroundColor(DTint.orange) }
                }
                Spacer()
                if tab == 0 { Button { m.a.auto.toggle() } label: { HStack(spacing: 5) { DSym("wand.and.stars"); Text(T("Улучшить")) }.font(.system(size: 11.5, weight: .medium)).foregroundColor(DTint.violet).padding(.horizontal, 9).frame(height: 24) }
                    .buttonStyle(DRibbonButton(on: m.a.auto, tint: DTint.violet)).help(T("Автоматически подобрать свет и цвет")) }
                Button { if tab == 0 { m.a = DAdjust(); m.clear = 0 } else { sm.s = DSolid() } } label: { DSym("arrow.counterclockwise").foregroundColor(DTint.red).frame(width: 26, height: 24) }
                    .buttonStyle(DRibbonButton(tint: DTint.red)).help(T(tab == 0 ? "Сбросить всё" : "Убрать объём и поворот"))
            }.padding(.horizontal, 14).padding(.vertical, 11)
            DSolidTabs(tabs: [(id: 0, icon: "slider.horizontal.3", name: "Рисунок", tint: DTint.orange), DSolidTabs.form, DSolidTabs.turn], tab: $tab)
            ScrollView {
                Group { if tab == 0 { sliders } else { DSolidSide(m: sm, turn: tab == 2) } }.padding(.horizontal, 12).padding(.bottom, 12)
            }
        }.frame(width: 338).background(DTheme.side)
    }

    private var stage: some View {
        VStack(spacing: 0) {
            if tab != 0 {
                DSolidStage(m: sm, turn: tab == 2).overlay { if m.busy { ProgressView().padding(18).background(RoundedRectangle(cornerRadius: 10).fill(DTheme.bar)) } }
            } else {
            ZStack {
                DChecker()
                if let i = m.original ? m.small : m.preview {
                    Image(decorative: i, scale: 1).resizable().interpolation(.high).aspectRatio(contentMode: .fit).opacity(m.original ? 1 : 1 - m.clear / 100).padding(18)
                }
                if m.busy { ProgressView().padding(18).background(RoundedRectangle(cornerRadius: 10).fill(DTheme.bar)) }
            }.frame(maxWidth: .infinity, maxHeight: .infinity).clipped()
            Rectangle().fill(DTheme.line).frame(height: 1)
            filters
            }
            Rectangle().fill(DTheme.line).frame(height: 1)
            HStack(spacing: 8) {
                if tab == 0 { Toggle(T("Показать исходный"), isOn: $m.original).font(.system(size: 11.5)) }
                Spacer()
                Button(T("Отмена"), action: cancel).keyboardShortcut(.cancelAction)
                Button(T("Готово"), action: done).keyboardShortcut(.defaultAction).disabled(m.busy)
            }.padding(12).background(DTheme.bar)
        }
    }

    var body: some View {
        HStack(spacing: 0) {
            controls
            stage
        }.frame(width: 1040, height: 700).accentColor(tab == 0 ? DTint.orange : (tab == 1 ? DTint.violet : DTint.teal))
        .onChange(of: tab) { t in if t != 0 { sm.refresh() } }
    }
}

/// Клетчатая подложка: видно, где рисунок прозрачный
struct DChecker: View {
    var body: some View {
        Canvas { c, size in
            c.fill(Path(CGRect(origin: .zero, size: size)), with: .color(Color(white: 0.93)))
            let s: CGFloat = 11
            let rows = Int(size.height / s) + 1, cols = Int(size.width / s) + 1
            var p = Path()
            for y in 0..<rows { for x in 0..<cols where (x + y) % 2 == 0 { p.addRect(CGRect(x: CGFloat(x) * s, y: CGFloat(y) * s, width: s, height: s)) } }
            c.fill(p, with: .color(Color(white: 0.84)))
        }
    }
}

struct DRaster {
    let w: Int, h: Int
    var px: [UInt8]

    init?(_ i: CGImage, maxSide: Int) {
        let k = min(1, Double(maxSide) / Double(max(i.width, i.height)))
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
}

// MARK: - Мелкие детали окна

struct DRGBA: Equatable {
    var r = 0.0, g = 0.0, b = 0.0, a = 1.0
    static let black = DRGBA(), edge = DRGBA(r: 0.604, g: 0.604, b: 0.604)
    init(r: Double = 0, g: Double = 0, b: Double = 0, a: Double = 1) { self.r = r; self.g = g; self.b = b; self.a = a }
    init?(hex: String?) {
        guard let h = hex, h.count == 6, let v = UInt32(h, radix: 16) else { return nil }
        self.init(r: Double((v >> 16) & 255) / 255, g: Double((v >> 8) & 255) / 255, b: Double(v & 255) / 255)
    }
    init(_ c: Color) {
        let n = NSColor(c).usingColorSpace(.sRGB) ?? .black
        self.init(r: Double(n.redComponent), g: Double(n.greenComponent), b: Double(n.blueComponent))
    }
    var ns: NSColor { NSColor(srgbRed: CGFloat(r), green: CGFloat(g), blue: CGFloat(b), alpha: CGFloat(a)) }
    var cg: CGColor { ns.cgColor }
    var hex: String { String(format: "%02X%02X%02X", Int((r * 255).rounded()), Int((g * 255).rounded()), Int((b * 255).rounded())) }
}

enum DTint {
    private static func dyn(_ l: (Double, Double, Double), _ d: (Double, Double, Double)) -> Color {
        MTheme.dyn(NSColor(srgbRed: CGFloat(l.0), green: CGFloat(l.1), blue: CGFloat(l.2), alpha: 1), NSColor(srgbRed: CGFloat(d.0), green: CGFloat(d.1), blue: CGFloat(d.2), alpha: 1))
    }
    static let blue = dyn((0.13, 0.42, 0.85), (0.42, 0.68, 1.0)), green = dyn((0.13, 0.56, 0.34), (0.38, 0.80, 0.55))
    static let orange = dyn((0.84, 0.37, 0.06), (1.0, 0.60, 0.30)), violet = dyn((0.45, 0.30, 0.78), (0.70, 0.60, 1.0))
    static let teal = dyn((0.03, 0.52, 0.58), (0.30, 0.80, 0.84)), pink = dyn((0.80, 0.20, 0.48), (1.0, 0.50, 0.70))
    static let red = dyn((0.80, 0.18, 0.18), (1.0, 0.45, 0.42))
}

enum DTheme {
    static let bar = MTheme.dyn(NSColor(white: 0.965, alpha: 1), NSColor(white: 0.19, alpha: 1))
    static let side = MTheme.dyn(NSColor(white: 0.945, alpha: 1), NSColor(white: 0.155, alpha: 1))
    static let line = MTheme.dyn(NSColor.black.withAlphaComponent(0.13), NSColor.white.withAlphaComponent(0.12))
    static let card = MTheme.dyn(NSColor(white: 1, alpha: 0.75), NSColor(white: 1, alpha: 0.045))
}

struct DSym: View {
    let name: String
    init(_ n: String) { name = NSImage(systemSymbolName: n, accessibilityDescription: nil) != nil ? n : "circle.grid.2x2" }
    var body: some View { Image(systemName: name).symbolRenderingMode(.hierarchical) }
}

struct DRibbonButton: ButtonStyle {
    var on = false
    var tint = DTint.orange
    func makeBody(configuration: Configuration) -> some View { Inner(c: configuration, on: on, tint: tint) }
    private struct Inner: View {
        let c: ButtonStyleConfiguration, on: Bool, tint: Color
        @State private var hover = false
        @Environment(\.isEnabled) private var enabled
        private var back: Color { c.isPressed ? tint.opacity(0.32) : (on ? tint.opacity(0.22) : (hover && enabled ? tint.opacity(0.11) : .clear)) }
        var body: some View {
            c.label.background(RoundedRectangle(cornerRadius: 5, style: .continuous).fill(back)).opacity(enabled ? 1 : 0.35).contentShape(Rectangle()).onHover { hover = $0 }
        }
    }
}

struct DNumberField: NSViewRepresentable {
    let value: Double
    var digits = 2
    let set: (Double) -> Void
    func makeCoordinator() -> C { C(self) }
    final class C: NSObject {
        var p: DNumberField
        var shown: String
        init(_ p: DNumberField) { self.p = p; shown = p.text }
        @objc func enter(_ f: NSTextField) { if let v = Double(f.stringValue.replacingOccurrences(of: ",", with: ".")), abs(v - p.value) > 0.004 { p.set(v) } }
    }
    fileprivate var text: String { let s = String(format: "%.\(digits)f", value); return Loc.english ? s : s.replacingOccurrences(of: ".", with: ",") }
    func makeNSView(context: Context) -> NSTextField {
        let f = NSTextField(string: text)
        f.controlSize = .small; f.font = .systemFont(ofSize: 11)
        f.target = context.coordinator; f.action = #selector(C.enter(_:))
        return f
    }
    func updateNSView(_ f: NSTextField, context: Context) {
        let c = context.coordinator, now = text
        c.p = self
        if let ed = f.currentEditor() {
            guard now != c.shown else { return }
            ed.string = now
            ed.selectAll(nil)
        } else if f.stringValue != now { f.stringValue = now }
        c.shown = now
    }
}
