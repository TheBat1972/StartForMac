// Коррекция рисунка: свет, цвет, детали, эффекты, готовые фильтры и перекраска (Core Image, всё на этом Mac).
// В документ попадает готовая картинка, поэтому она одинакова в любой программе. Исходник и положение ползунков
// хранятся рядом с программой: коррекцию можно открыть снова и продолжить с того же места.
import AppKit
import SwiftUI
import CoreImage

struct Adjust: Codable, Equatable {
    var auto = false
    var exposure = 0.0, brightness = 0.0, contrast = 0.0, highlights = 0.0, shadows = 0.0, gamma = 0.0
    var saturation = 0.0, vibrance = 0.0, warmth = 0.0, tint = 0.0, hue = 0.0
    var sharp = 0.0, clarity = 0.0, noise = 0.0
    var blur = 0.0, mosaic = 0.0, vignette = 0.0
    var preset = ""
    var turn = 0, flipH = false, flipV = false                  // четверти оборота по часовой стрелке, до них — отражения
    var paint = "", paintAmount = 100.0, paintSolid = false      // цвет перекраски (RRGGBB), сила, заливка силуэта

    /// Отражение того, что видно сейчас: после четверти оборота стороны меняются местами
    mutating func flip(across: Bool) { if across == (turn % 2 == 0) { flipH.toggle() } else { flipV.toggle() } }

    var isNeutral: Bool { var x = self; x.paintAmount = 100; x.paintSolid = false; return x == Adjust() }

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
        if let c = RGBA(hex: paint) {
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

    private func turned(_ src: CIImage) -> CIImage {
        var i = src
        if flipH { i = i.oriented(.upMirrored) }
        if flipV { i = i.oriented(.downMirrored) }
        switch turn { case 1: i = i.oriented(.right); case 2: i = i.oriented(.down); case 3: i = i.oriented(.left); default: break }
        return i.transformed(by: CGAffineTransform(translationX: -i.extent.minX, y: -i.extent.minY))
    }

    private static let context = CIContext(options: nil)
    func render(_ g: CGImage) -> CGImage? {
        let i = turned(apply(CIImage(cgImage: g)))
        return Adjust.context.createCGImage(i, from: i.extent, format: .RGBA8, colorSpace: CGColorSpace(name: CGColorSpace.sRGB)!)
    }
}

extension CGImage {
    var hasAlpha: Bool { ![.none, .noneSkipFirst, .noneSkipLast].contains(alphaInfo) }

    /// Фотографии без прозрачности — в JPEG, чтобы документ не разбухал
    func packed(alpha: Bool) -> (Data, String)? {
        if alpha { return png().map { ($0, "png") } }
        let d = NSMutableData()
        guard let o = CGImageDestinationCreateWithData(d as CFMutableData, "public.jpeg" as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(o, self, [kCGImageDestinationLossyCompressionQuality: 0.92] as CFDictionary)
        return CGImageDestinationFinalize(o) ? (d as Data, "jpg") : nil
    }
}

// MARK: - Окно

final class AdjustModel: ObservableObject {
    @Published var a: Adjust { didSet { if oldValue != a { refresh() } } }
    @Published var clear: Double
    @Published var preview: CGImage?
    @Published var thumbs: [String: CGImage] = [:]
    @Published var busy = false
    @Published var original = false
    @Published var cut: PicCut
    @Published var ratio: Double?          // ширина к высоте при обрезке; nil — как угодно
    let small: CGImage?, theme: [String]
    private var running = false, again = false
    private let queue = DispatchQueue(label: "adjust", qos: .userInitiated)

    init(_ i: CGImage, _ a: Adjust, clear: Double, cut: PicCut, theme: [String]) {
        self.a = a; self.clear = clear; self.theme = theme; self.cut = cut
        let r = Raster(i, maxSide: 1200)
        small = r.flatMap { Raster.image($0.px, $0.w, $0.h) }
        preview = small
    }

    func start() {
        refresh()
        guard let s = small, let t = Raster(s, maxSide: 150), let tiny = Raster.image(t.px, t.w, t.h) else { return }
        queue.async {
            for p in Adjust.presets {
                var a = Adjust(); a.preset = p.id
                let i = a.render(tiny)
                DispatchQueue.main.async { self.thumbs[p.id] = i }
            }
        }
    }

    /// Показ того, что останется после обрезки
    var shown: CGImage? {
        guard let i = original ? small : preview, !original, !cut.isEmpty else { return original ? small : preview }
        return i.cropping(to: cut.rect(CGSize(width: i.width, height: i.height))) ?? i
    }
    func turn(_ d: Int) { cut = cut.turned(d); ratio = nil; a.turn = (a.turn + d + 4) % 4 }
    func flip(across: Bool) { cut = cut.flipped(across: across); a.flip(across: across) }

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

enum AdjustWindow {
    static func open(_ m: AdjustModel, crop: Bool, over win: NSWindow, _ apply: @escaping (AdjustModel, @escaping () -> Void) -> Void) {
        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1040, height: 700), styleMask: [.titled], backing: .buffered, defer: false)
        w.isReleasedWhenClosed = false
        func close() { win.endSheet(w); DispatchQueue.main.async { w.contentView = nil } }
        w.contentView = NSHostingView(rootView: AdjustView(m: m, crop: crop, cancel: { close() }, done: { m.busy = true; apply(m) { close() } }))
        win.beginSheet(w)
        m.start()
    }
}

struct AdjustView: View {
    @ObservedObject var m: AdjustModel
    @State private var tab: Int
    let cancel: () -> Void, done: () -> Void
    @State private var custom = Color.orange
    init(m: AdjustModel, crop: Bool, cancel: @escaping () -> Void, done: @escaping () -> Void) { self.m = m; _tab = State(initialValue: crop ? 1 : 0); self.cancel = cancel; self.done = done }

    private func section<V: View>(_ icon: String, _ title: String, _ tint: Color, @ViewBuilder _ v: () -> V) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 7) {
                Sym(icon).font(.system(size: 11, weight: .semibold)).foregroundColor(.white).frame(width: 22, height: 22).background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(tint))
                Text(T(title)).font(.system(size: 12.5, weight: .semibold))
            }
            v()
        }
        .padding(10).frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Theme.card))
        .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).stroke(Theme.line, lineWidth: 0.75))
    }

    /// Ползунок: двойной щелчок по названию возвращает ноль
    private func row(_ title: String, _ v: Binding<Double>, _ r: ClosedRange<Double> = -100...100) -> some View {
        HStack(spacing: 8) {
            Text(T(title)).font(.system(size: 11.5)).foregroundColor(v.wrappedValue == 0 ? .primary : Tint.orange).frame(width: 96, alignment: .leading)
                .contentShape(Rectangle()).onTapGesture(count: 2) { v.wrappedValue = 0 }.help(T("Двойной щелчок по названию — сбросить"))
            Slider(value: Binding(get: { v.wrappedValue }, set: { v.wrappedValue = abs($0) < 2 ? 0 : $0.rounded() }), in: r).controlSize(.small)   // у нуля ползунок «прилипает»
            NumberField(value: v.wrappedValue, digits: 0) { v.wrappedValue = min(max($0, r.lowerBound), r.upperBound) }.frame(width: 42, height: 20)
        }
    }

    private func dot(_ hex: String) -> some View {
        Button { m.a.paint = m.a.paint == hex ? "" : hex } label: {
            Circle().fill(Color(nsColor: (RGBA(hex: hex) ?? .black).ns)).frame(width: 19, height: 19)
                .overlay(Circle().stroke(m.a.paint == hex ? Tint.orange : Theme.line, lineWidth: m.a.paint == hex ? 2.5 : 1))
        }.buttonStyle(.plain)
    }

    private var sliders: some View {
        VStack(spacing: 10) {
            section("sun.max.fill", "Свет", Color(red: 0.92, green: 0.62, blue: 0.10)) {
                row("Яркость", $m.a.brightness); row("Контраст", $m.a.contrast); row("Экспозиция", $m.a.exposure)
                row("Светлые места", $m.a.highlights, -100...0); row("Тени", $m.a.shadows); row("Гамма", $m.a.gamma)
            }
            section("paintpalette.fill", "Цвет", Tint.pink) {
                row("Насыщенность", $m.a.saturation); row("Сочность", $m.a.vibrance); row("Температура", $m.a.warmth)
                row("Оттенок", $m.a.tint); row("Сдвиг цвета", $m.a.hue, -180...180)
            }
            section("circle.lefthalf.filled", "Прозрачность", Tint.teal) { row("Прозрачность", $m.clear, 0...100) }
            section("triangle.fill", "Детали", Tint.blue) {
                row("Резкость", $m.a.sharp, 0...100); row("Чёткость", $m.a.clarity, 0...100); row("Убрать шум", $m.a.noise, 0...100)
            }
            section("sparkles", "Эффекты", Tint.violet) {
                row("Размытие", $m.a.blur, 0...100); row("Мозаика", $m.a.mosaic, 0...100); row("Виньетка", $m.a.vignette, 0...100)
            }
            section("paintbrush.fill", "Перекрасить", Tint.green) {
                HStack(spacing: 6) { ForEach(m.theme.indices, id: \.self) { dot(m.theme[$0]) } }
                HStack {
                    ColorPicker(T("Другой цвет"), selection: $custom, supportsOpacity: false).font(.system(size: 11.5))
                        .onChange(of: custom) { c in if let n = NSColor(c).usingColorSpace(.sRGB) { m.a.paint = RGBA(r: Double(n.redComponent), g: Double(n.greenComponent), b: Double(n.blueComponent)).hex } }
                    Spacer()
                    Button(T("Не красить")) { m.a.paint = "" }.controlSize(.small).disabled(m.a.paint.isEmpty)
                }
                if !m.a.paint.isEmpty {
                    row("Сила", $m.a.paintAmount, 0...100)
                    Toggle(T("Одним цветом, как силуэт"), isOn: $m.a.paintSolid).font(.system(size: 11.5)).help(T("Для логотипов и значков: чёрный станет белым или цветом темы"))
                }
            }
        }
    }

    private var filters: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(Adjust.presets, id: \.id) { p in
                    let on = m.a.preset == p.id
                    Button { m.a.preset = p.id } label: {
                        VStack(spacing: 4) {
                            ZStack {
                                Color(white: 0.9)
                                if let i = m.thumbs[p.id] { Image(decorative: i, scale: 1).resizable().aspectRatio(contentMode: .fill) }
                            }.frame(width: 74, height: 50).clipShape(RoundedRectangle(cornerRadius: 6)).overlay(RoundedRectangle(cornerRadius: 6).stroke(on ? Tint.orange : Theme.line, lineWidth: on ? 2.5 : 1))
                            Text(T(p.name)).font(.system(size: 10, weight: on ? .semibold : .regular)).foregroundColor(on ? Tint.orange : .primary).lineLimit(1)
                        }.frame(width: 80)
                    }.buttonStyle(.plain)
                }
            }.padding(.horizontal, 14).padding(.vertical, 10)
        }.background(Theme.bar)
    }

    private static let ratios: [(name: String, value: Double?)] = [("Свободно", nil), ("Как у рисунка", 0), ("1 : 1", 1), ("4 : 3", 4.0 / 3), ("3 : 2", 1.5), ("16 : 9", 16.0 / 9), ("3 : 4", 0.75), ("2 : 3", 2.0 / 3)]
    private func pickRatio(_ v: Double?) {
        guard let i = m.preview else { return }
        let own = Double(i.width) / Double(max(1, i.height))
        guard let x = v else { m.ratio = nil; return }
        let want = x == 0 ? own : x
        m.ratio = want
        m.cut = PicCut.centered(want / own)
    }
    private var cropping: some View {
        VStack(spacing: 10) {
            section("crop", "Обрезка", Tint.orange) {
                Text(T("Тяните края и углы рамки. Рамку можно передвинуть целиком.")).font(.system(size: 11.5)).foregroundColor(.secondary).fixedSize(horizontal: false, vertical: true)
                Text(T("Пропорции")).font(.system(size: 11, weight: .semibold)).foregroundColor(.secondary)
                LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 5) {
                    ForEach(AdjustView.ratios.indices, id: \.self) { i in
                        Button { pickRatio(AdjustView.ratios[i].value) } label: { Text(T(AdjustView.ratios[i].name)).font(.system(size: 11.5)).frame(maxWidth: .infinity).frame(height: 24) }.buttonStyle(RibbonButton(tint: Tint.orange))
                    }
                }
                Button(T("Вернуть края")) { m.cut = PicCut(); m.ratio = nil }.controlSize(.small).disabled(m.cut.isEmpty)
            }
            section("rotate.right", "Поворот", Tint.teal) {
                HStack(spacing: 4) {
                    Small(icon: "rotate.left", help: T("Повернуть влево на 90°"), tint: Tint.teal) { m.turn(-1) }
                    Small(icon: "rotate.right", help: T("Повернуть вправо на 90°"), tint: Tint.teal) { m.turn(1) }
                    Small(icon: "arrow.left.and.right.righttriangle.left.righttriangle.right", help: T("Отразить слева направо"), tint: Tint.teal) { m.flip(across: true) }
                    Small(icon: "arrow.up.and.down.righttriangle.up.righttriangle.down", help: T("Отразить сверху вниз"), tint: Tint.teal) { m.flip(across: false) }
                }
            }
            Text(T("Обрезанные края остаются в файле: обрезку можно изменить позже, в том числе в Excel.")).font(.system(size: 11)).foregroundColor(.secondary).fixedSize(horizontal: false, vertical: true)
        }
    }

    private var controls: some View {
        VStack(spacing: 0) {
            HStack {
                Text(T(tab == 0 ? "Коррекция" : "Обрезка")).font(.system(size: 15, weight: .bold))
                Spacer()
                if tab == 0 { Button { m.a.auto.toggle() } label: { HStack(spacing: 5) { Sym("wand.and.stars"); Text(T("Улучшить")) }.font(.system(size: 11.5, weight: .medium)).foregroundColor(Tint.violet).padding(.horizontal, 9).frame(height: 24) }
                    .buttonStyle(RibbonButton(on: m.a.auto, tint: Tint.violet)).help(T("Автоматически подобрать свет и цвет")) }
                Button { var n = Adjust(); n.turn = m.a.turn; n.flipH = m.a.flipH; n.flipV = m.a.flipV; m.a = n; m.clear = 0 } label: { Sym("arrow.counterclockwise").foregroundColor(Tint.red).frame(width: 26, height: 24) }
                    .buttonStyle(RibbonButton(tint: Tint.red)).help(T("Сбросить коррекцию")).opacity(tab == 0 ? 1 : 0)
            }.padding(.horizontal, 14).padding(.vertical, 11)
            Picker("", selection: $tab) { Text(T("Коррекция")).tag(0); Text(T("Обрезка и поворот")).tag(1) }.pickerStyle(.segmented).labelsHidden().padding(.horizontal, 12).padding(.bottom, 10)
            ScrollView {
                Group { if tab == 0 { sliders } else { cropping } }.padding(.horizontal, 12).padding(.bottom, 12)
            }
        }.frame(width: 338).background(Theme.side)
    }

    private var stage: some View {
        VStack(spacing: 0) {
            ZStack {
                Checker()
                if tab == 1 { CropHost(m: m) }
                else if let i = m.shown {
                    Image(decorative: i, scale: 1).resizable().interpolation(.high).aspectRatio(contentMode: .fit).opacity(m.original ? 1 : 1 - m.clear / 100).padding(18)
                }
                if m.busy { ProgressView().padding(18).background(RoundedRectangle(cornerRadius: 10).fill(Theme.bar)) }
            }.frame(maxWidth: .infinity, maxHeight: .infinity).clipped()
            Rectangle().fill(Theme.line).frame(height: 1)
            if tab == 0 { filters; Rectangle().fill(Theme.line).frame(height: 1) }
            HStack(spacing: 8) {
                if tab == 0 { Toggle(T("Показать исходный"), isOn: $m.original).font(.system(size: 11.5)) }
                Spacer()
                Button(T("Отмена"), action: cancel).keyboardShortcut(.cancelAction)
                Button(T("Готово"), action: done).keyboardShortcut(.defaultAction).disabled(m.busy)
            }.padding(12).background(Theme.bar)
        }
    }

    var body: some View {
        HStack(spacing: 0) {
            controls
            stage
        }.frame(width: 1040, height: 700).accentColor(Tint.orange)
    }
}

/// Клетчатая подложка: видно, где рисунок прозрачный
struct Checker: View {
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
