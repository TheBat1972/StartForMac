// «Монтаж»: графические подложки для титров (рваная бумага, крафт, клетка, лента, мазок кисти, маркер, стекло, плашка с акцентом).
// Подложка рисуется программно (CoreGraphics) в PNG нужного размера, кладётся в кэш и ставится в сборку как обычная картинка.

import Foundation
import AppKit
import SwiftUI
import CoreImage
import ImageIO

enum MPlateStyle: String, CaseIterable {
    case paper, kraft, grid, tape, brush, marker, glass, accent
    case custom
    case whitebrush, redstroke, vintage, crumpled, newspaper, watercolor, geometric, diagonal, outline, strips, film
    var title: String {
        switch self {
        case .paper: return T("Рваная бумага")
        case .kraft: return T("Крафт")
        case .grid: return T("Листок в клетку")
        case .tape: return T("Малярная лента")
        case .brush: return T("Мазок кисти")
        case .marker: return T("Маркер")
        case .glass: return T("Стекло")
        case .accent: return T("Плашка с акцентом")
        case .custom: return T("Своя картинка")
        case .whitebrush: return T("Белый мазок")
        case .redstroke: return T("Красный мазок")
        case .vintage: return T("Старая бумага")
        case .crumpled: return T("Мятая бумага")
        case .newspaper: return T("Газетная вырезка")
        case .watercolor: return T("Акварель")
        case .geometric: return T("Геометрическая")
        case .diagonal: return T("Диагональный срез")
        case .outline: return T("Контурная рамка")
        case .strips: return T("Слоистые полосы")
        case .film: return T("Киноплёнка")
        }
    }
}

/// Оформление подложки: что можно менять в панели свойств (nil/0 — как задумано стилем)
struct MPlateLook: Hashable {
    var color: UInt32? = nil        // основной цвет (nil — родной цвет стиля)
    var rough: Double = 1           // неровность краёв: 0 — ровные, 1 — как задумано, до 2
    var border: Double = 0          // контур: толщина в долях высоты подложки
    var borderColor: UInt32 = 0x000000
    var shadow: Double = 1          // сила тени: 0 — без тени, 1 — как задумано, до 2
    var feather: Double = 0         // мягкость краёв: 0 — резкие
    var image: String? = nil        // своя картинка (PNG с прозрачным фоном) для вида «Своя картинка»
    var solid: Bool = false         // окраска сплошной заливкой формы (иначе — тонировка: цвета и тени картинки сохраняются)
    var fit: Bool = true            // картинка вписывается с сохранением пропорций (иначе растягивается)
    /// Устойчивый отпечаток файла картинки: путь и время изменения (при правке файла подложка перерисуется)
    private var imageStamp: String {
        guard let p = image else { return "-" }
        var h: UInt64 = 1469598103934665603
        for b in p.utf8 { h = (h ^ UInt64(b)) &* 1099511628211 }
        let mt = (try? FileManager.default.attributesOfItem(atPath: p)[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0
        return String(h, radix: 16) + "t" + String(Int(mt)) + (fit ? "f" : "s") + (solid ? "S" : "T")
    }
    var key: String { "\(color.map { String($0, radix: 16) } ?? "-")_\(Int(rough * 100))_\(Int(border * 1000))_\(String(borderColor, radix: 16))_\(Int(shadow * 100))_\(Int(feather * 100))_\(imageStamp)" }
}

extension MPlateStyle {
    /// Насколько рваный край у бумажных стилей (доля высоты)
    var tear: Double { self == .kraft ? 0.09 : (self == .vintage ? 0.05 : (self == .newspaper ? 0.08 : 0.07)) }
    /// Родной основной цвет стиля (для показа в панели свойств)
    var defaultColor: UInt32 {
        switch self {
        case .paper: return 0xF5F3EE
        case .kraft: return 0xC8A06A
        case .grid: return 0xFAFAF6
        case .tape: return 0xEFE2A8
        case .brush: return 0x161616
        case .marker: return 0xFFE23B
        case .glass: return 0x14181F
        case .accent: return 0xE63946
        case .custom: return 0xFFFFFF
        case .whitebrush: return 0xF2F2EE
        case .redstroke: return 0xC8102E
        case .vintage: return 0xE6D5A8
        case .crumpled: return 0xF1EEE8
        case .newspaper: return 0xDDD8CC
        case .watercolor: return 0x6FA8DC
        case .geometric: return 0x1F3A5F
        case .diagonal: return 0x14181F
        case .outline: return 0xFFFFFF
        case .strips: return 0xE63946
        case .film: return 0x121212
        }
    }
}

extension MClip {
    /// Оформление подложки из свойств клипа
    var plateLook: MPlateLook {
        func hex(_ s: String?) -> UInt32? { s.flatMap { UInt32($0.dropFirst(2), radix: 16) } }
        return MPlateLook(color: hex(plateColor), rough: plateRough ?? 1, border: plateBorder ?? 0,
                          borderColor: hex(plateBorderColor) ?? 0x000000, shadow: plateShadow ?? 1, feather: plateFeather ?? 0,
                          image: plateImage, solid: plateSolid == true, fit: plateFit ?? true)
    }
}

/// Положение и размер подложки в шаблоне: центр и размер — доли кадра
struct MTitlePlate {
    var style: MPlateStyle
    var cx: Double
    var cy: Double
    var w: Double
    var h: Double
}

private struct MPRNG {
    var s: UInt64
    init(_ seed: String) {
        var h: UInt64 = 1469598103934665603
        for b in seed.utf8 { h = (h ^ UInt64(b)) &* 1099511628211 }
        s = h | 1
    }
    mutating func next() -> Double {
        s = s &* 6364136223846793005 &+ 1442695040888963407
        return Double((s >> 33) & 0xFFFFFF) / Double(0x1000000)
    }
}

/// Плавный шум −1…1: крупная и мелкая волна
private func mpNoise(_ n: Int, _ rng: inout MPRNG, coarse: Int, fine: Int) -> [Double] {
    func layer(_ step: Int, _ rng: inout MPRNG) -> [Double] {
        let cnt = n / max(1, step) + 3
        let pts = (0..<cnt).map { _ in rng.next() * 2 - 1 }
        return (0..<n).map { i in
            let f = Double(i) / Double(max(1, step))
            let a = Int(f), t = f - Double(a)
            return pts[a] * (1 - t) + pts[a + 1] * t
        }
    }
    let a = layer(coarse, &rng), b = layer(fine, &rng)
    return (0..<n).map { 0.65 * a[$0] + 0.35 * b[$0] }
}

private func pc(_ hex: UInt32, _ a: CGFloat = 1) -> CGColor {
    CGColor(red: CGFloat((hex >> 16) & 255) / 255, green: CGFloat((hex >> 8) & 255) / 255, blue: CGFloat(hex & 255) / 255, alpha: a)
}

func mtPlateCGImage(_ st: MPlateStyle, w: Int, h: Int, look: MPlateLook = MPlateLook()) -> CGImage? {
    guard w > 16, h > 16,
          let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                              space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
    var rng = MPRNG(st.rawValue + "\(w)x\(h)")
    let W = Double(w), H = Double(h), m = H * 0.08
    let x0 = m, x1 = W - m, y0 = m, y1 = H - m
    let cs = CGColorSpaceCreateDeviceRGB()
    func shadowOn(_ a: CGFloat = 0.5) {
        let k = look.shadow
        if k <= 0.01 { return }
        ctx.setShadow(offset: CGSize(width: 0, height: -H * 0.025 * k), blur: H * 0.05 * k, color: pc(0x000000, CGFloat(min(1, Double(a) * k))))
    }
    func borderOn(_ path: CGPath) {
        guard look.border > 0.001 else { return }
        ctx.saveGState()
        ctx.setStrokeColor(pc(look.borderColor)); ctx.setLineWidth(max(1, H * look.border)); ctx.setLineJoin(.round)
        ctx.addPath(path); ctx.strokePath()
        ctx.restoreGState()
    }
    func base(_ def: UInt32) -> UInt32 { look.color ?? def }

    /// Неровный верх и низ: края вытянуты внутрь на случайную величину до amp
    func wobblePath(amp: Double, coarse: Int, fine: Int) -> CGMutablePath {
        let n = max(8, Int((x1 - x0) / 3) + 2)
        let nb = mpNoise(n, &rng, coarse: coarse, fine: fine), nt = mpNoise(n, &rng, coarse: coarse, fine: fine)
        let p = CGMutablePath()
        p.move(to: CGPoint(x: x0, y: y0 + amp * (0.5 + 0.5 * nb[0])))
        for i in 1..<n { p.addLine(to: CGPoint(x: x0 + (x1 - x0) * Double(i) / Double(n - 1), y: y0 + amp * (0.5 + 0.5 * nb[i]))) }
        for i in stride(from: n - 1, through: 0, by: -1) {
            p.addLine(to: CGPoint(x: x0 + (x1 - x0) * Double(i) / Double(n - 1), y: y1 - amp * (0.5 + 0.5 * nt[i])))
        }
        p.closeSubpath()
        return p
    }

    switch st {
    case .paper, .kraft, .grid, .vintage, .crumpled, .newspaper:
        let path = wobblePath(amp: (y1 - y0) * st.tear * look.rough, coarse: 40, fine: 6)
        let baseCol = base(st.defaultColor)
        ctx.saveGState()
        shadowOn()
        ctx.setFillColor(pc(baseCol)); ctx.addPath(path); ctx.fillPath()
        ctx.restoreGState()
        ctx.saveGState()
        ctx.addPath(path); ctx.clip()
        if let g = CGGradient(colorsSpace: cs, colors: [pc(0xFFFFFF, 0.25), pc(0x000000, 0.08)] as CFArray, locations: [0, 1]) {
            ctx.drawLinearGradient(g, start: CGPoint(x: 0, y: y1), end: CGPoint(x: 0, y: y0), options: [])
        }
        if st == .grid {
            let step = (y1 - y0) / 6
            ctx.setStrokeColor(pc(0x8DB7E0, 0.55)); ctx.setLineWidth(max(1, H * 0.004))
            var y = y0 + step * 0.5
            while y < y1 { ctx.move(to: CGPoint(x: x0, y: y)); ctx.addLine(to: CGPoint(x: x1, y: y)); y += step }
            var x = x0 + step * 0.5
            while x < x1 { ctx.move(to: CGPoint(x: x, y: y0)); ctx.addLine(to: CGPoint(x: x, y: y1)); x += step }
            ctx.strokePath()
        }
        if st == .vintage {
            for _ in 0..<14 {
                let cx = rng.next() * W, cy = rng.next() * H, r = H * (0.15 + 0.4 * rng.next())
                if let g = CGGradient(colorsSpace: cs, colors: [pc(0x8B5A2B, 0.12), pc(0x8B5A2B, 0)] as CFArray, locations: [0, 1]) {
                    ctx.drawRadialGradient(g, startCenter: CGPoint(x: cx, y: cy), startRadius: 0, endCenter: CGPoint(x: cx, y: cy), endRadius: r, options: [])
                }
            }
            ctx.setStrokeColor(pc(0x7A4E1F, 0.28)); ctx.setLineWidth(H * 0.10)
            ctx.addPath(path); ctx.strokePath()
        }
        if st == .crumpled {
            for _ in 0..<26 {
                let ax = rng.next() * W, ay = rng.next() * H, a = rng.next() * Double.pi, l = H * (0.5 + 1.2 * rng.next())
                ctx.setStrokeColor(pc(0x000000, 0.10)); ctx.setLineWidth(1.6)
                ctx.move(to: CGPoint(x: ax, y: ay)); ctx.addLine(to: CGPoint(x: ax + cos(a) * l, y: ay + sin(a) * l)); ctx.strokePath()
                ctx.setStrokeColor(pc(0xFFFFFF, 0.35)); ctx.setLineWidth(1.2)
                ctx.move(to: CGPoint(x: ax + 1.5, y: ay + 1.5)); ctx.addLine(to: CGPoint(x: ax + 1.5 + cos(a) * l, y: ay + 1.5 + sin(a) * l)); ctx.strokePath()
            }
            for _ in 0..<18 {
                let tri = CGMutablePath()
                tri.move(to: CGPoint(x: rng.next() * W, y: rng.next() * H))
                tri.addLine(to: CGPoint(x: rng.next() * W, y: rng.next() * H))
                tri.addLine(to: CGPoint(x: rng.next() * W, y: rng.next() * H))
                tri.closeSubpath()
                ctx.setFillColor(rng.next() < 0.5 ? pc(0x000000, 0.04) : pc(0xFFFFFF, 0.10)); ctx.addPath(tri); ctx.fillPath()
            }
        }
        if st == .newspaper {
            ctx.setFillColor(pc(0x3A3A3A, 0.28))
            var y = y0 + H * 0.12
            while y < y1 - H * 0.08 {
                var x = x0 + W * 0.02
                while x < x1 - W * 0.04 {
                    let l = W * (0.01 + 0.05 * rng.next())
                    ctx.fill(CGRect(x: x, y: y, width: min(l, x1 - x - W * 0.02), height: max(1.4, H * 0.012)))
                    x += l + W * 0.008
                }
                y += H * 0.07
            }
        }
        for _ in 0..<max(100, w * h / 50) {
            let px = rng.next() * W, py = rng.next() * H
            ctx.setFillColor(rng.next() < 0.55 ? pc(0x3C2A14, CGFloat(0.04 + 0.07 * rng.next())) : pc(0xFFFFFF, 0.08))
            ctx.fill(CGRect(x: px, y: py, width: 1.4, height: 1.4))
        }
        if st == .kraft {
            ctx.setStrokeColor(pc(0x6B4A22, 0.18)); ctx.setLineWidth(1)
            for _ in 0..<max(20, w / 6) {
                let px = rng.next() * W, py = rng.next() * H, a = rng.next() * .pi, l = 8 + rng.next() * 22
                ctx.move(to: CGPoint(x: px, y: py)); ctx.addLine(to: CGPoint(x: px + cos(a) * l, y: py + sin(a) * l))
            }
            ctx.strokePath()
        }
        // светлая кромка рваного края (видна только внутри бумаги)
        ctx.setStrokeColor(st == .kraft ? pc(0xE8CFA0, 0.8) : pc(0xFFFFFF, 0.75)); ctx.setLineWidth(max(2, H * 0.012))
        ctx.addPath(path); ctx.strokePath()
        ctx.restoreGState()
        borderOn(path)

    case .brush, .marker, .whitebrush, .redstroke:
        let brush = st != .marker
        let path = wobblePath(amp: (y1 - y0) * (brush ? 0.06 : 0.03) * look.rough, coarse: 60, fine: 8)
        ctx.saveGState()
        shadowOn(brush ? 0.35 : 0.0)
        ctx.setFillColor(pc(base(st.defaultColor), brush ? 1 : 0.92)); ctx.addPath(path); ctx.fillPath()
        ctx.restoreGState()
        borderOn(path)
        // щетинистые концы: строка за строкой стираются края разной длины
        let rows = max(8, Int((y1 - y0) / 2))
        let nl = mpNoise(rows, &rng, coarse: 12, fine: 2), nr = mpNoise(rows, &rng, coarse: 12, fine: 2)
        let reach = W * (brush ? 0.035 : 0.012) * look.rough
        ctx.setBlendMode(.clear)
        for i in 0..<rows {
            let y = y0 + Double(i) * 2
            let spikeL = rng.next() < 0.2 ? rng.next() * reach * 1.6 : 0, spikeR = rng.next() < 0.2 ? rng.next() * reach * 1.6 : 0
            let lenL = (0.5 + 0.5 * nl[i]) * reach + spikeL, lenR = (0.5 + 0.5 * nr[i]) * reach + spikeR
            ctx.fill(CGRect(x: 0, y: y, width: x0 + lenL, height: 2))
            ctx.fill(CGRect(x: x1 - lenR, y: y, width: W - (x1 - lenR), height: 2))
        }
        if brush {
            // сухие полосы внутри мазка
            for _ in 0..<max(4, h / 30) {
                let y = y0 + rng.next() * (y1 - y0), len = W * (0.04 + 0.12 * rng.next())
                let left = rng.next() < 0.5
                ctx.fill(CGRect(x: left ? x0 : x1 - len, y: y, width: len, height: 1.2))
            }
        }
        ctx.setBlendMode(.normal)

    case .tape:
        let tooth = (y1 - y0) / 5
        let notch = tooth * 0.4 * look.rough
        let p = CGMutablePath()
        p.move(to: CGPoint(x: x0, y: y0))
        p.addLine(to: CGPoint(x: x1, y: y0))
        for j in 1...5 { p.addLine(to: CGPoint(x: x1 - (j % 2 == 1 ? notch : 0), y: y0 + tooth * Double(j))) }
        p.addLine(to: CGPoint(x: x0, y: y1))
        for j in stride(from: 4, through: 0, by: -1) { p.addLine(to: CGPoint(x: x0 + (j % 2 == 1 ? notch : 0), y: y0 + tooth * Double(j))) }
        p.closeSubpath()
        ctx.saveGState()
        shadowOn(0.3)
        ctx.setFillColor(pc(base(st.defaultColor), 0.9)); ctx.addPath(p); ctx.fillPath()
        ctx.restoreGState()
        borderOn(p)
        ctx.saveGState()
        ctx.addPath(p); ctx.clip()
        if let g = CGGradient(colorsSpace: cs, colors: [pc(0xFFFFFF, 0.35), pc(0xFFFFFF, 0.0), pc(0x000000, 0.06)] as CFArray, locations: [0, 0.5, 1]) {
            ctx.drawLinearGradient(g, start: CGPoint(x: 0, y: y1), end: CGPoint(x: 0, y: y0), options: [])
        }
        for _ in 0..<max(60, w * h / 120) {
            ctx.setFillColor(pc(0x8A7A3A, CGFloat(0.04 + 0.05 * rng.next())))
            ctx.fill(CGRect(x: rng.next() * W, y: rng.next() * H, width: 1.3, height: 1.3))
        }
        ctx.restoreGState()

    case .custom:
        let rw = x1 - x0, rh = y1 - y0
        guard let path = look.image, let src = CGImageSourceCreateWithURL(URL(fileURLWithPath: path) as CFURL, nil),
              let im = CGImageSourceCreateImageAtIndex(src, 0, nil) else {
            // картинка не выбрана или не найдена: пунктирная рамка-заглушка
            ctx.setStrokeColor(pc(0xFFFFFF, 0.7)); ctx.setLineWidth(max(2, H * 0.012)); ctx.setLineDash(phase: 0, lengths: [H * 0.06, H * 0.04])
            ctx.stroke(CGRect(x: x0, y: y0, width: rw, height: rh))
            ctx.setLineDash(phase: 0, lengths: [])
            break
        }
        let iw = Double(im.width), ih = Double(im.height)
        var dr = CGRect(x: x0, y: y0, width: rw, height: rh)
        if look.fit {
            let k = min(rw / iw, rh / ih)
            dr = CGRect(x: x0 + (rw - iw * k) / 2, y: y0 + (rh - ih * k) / 2, width: iw * k, height: ih * k)
        }
        var pic = im
        if let tint = look.color, let tc = CGContext(data: nil, width: im.width, height: im.height, bitsPerComponent: 8, bytesPerRow: 0,
                                                     space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) {
            // перекраска: цвет заливает форму картинки, прозрачность остаётся её
            let r = CGRect(x: 0, y: 0, width: iw, height: ih)
            if look.solid {
                tc.setFillColor(pc(tint)); tc.fill(r)                                // сплошная заливка формы
            } else {
                tc.draw(im, in: r)                                                   // тонировка: цвет умножается на картинку
                tc.setBlendMode(.multiply); tc.setFillColor(pc(tint)); tc.fill(r)
            }
            tc.setBlendMode(.destinationIn); tc.draw(im, in: r)
            if let t = tc.makeImage() { pic = t }
        }
        ctx.saveGState()
        shadowOn(0.45)
        ctx.draw(pic, in: dr)
        ctx.restoreGState()
        borderOn(CGPath(rect: dr, transform: nil))

    case .watercolor:
        let col = base(st.defaultColor)
        let bh = y1 - y0
        for _ in 0..<90 {
            let rw = bh * (0.35 + 0.5 * rng.next()), rh = bh * (0.25 + 0.35 * rng.next())
            let cx = x0 + rw * 0.4 + (x1 - x0 - rw * 0.8) * rng.next(), cy = (y0 + y1) / 2 + (rng.next() - 0.5) * bh * 0.5 * look.rough
            ctx.setFillColor(pc(col, CGFloat(0.07 + 0.06 * rng.next())))
            ctx.fillEllipse(in: CGRect(x: cx - rw / 2, y: cy - rh / 2, width: rw, height: rh))
        }
        for _ in 0..<40 {
            let rw = bh * (0.2 + 0.3 * rng.next())
            let cx = x0 + rw * 0.4 + (x1 - x0 - rw * 0.8) * rng.next(), cy = rng.next() < 0.5 ? y0 + bh * 0.12 : y1 - bh * 0.12
            ctx.setFillColor(pc(col, 0.10))
            ctx.fillEllipse(in: CGRect(x: cx - rw / 2, y: cy - rw * 0.2, width: rw, height: rw * 0.4))
        }

    case .geometric:
        let c = (y1 - y0) * 0.28
        let path = CGMutablePath()
        path.move(to: CGPoint(x: x0 + c, y: y0)); path.addLine(to: CGPoint(x: x1, y: y0)); path.addLine(to: CGPoint(x: x1, y: y1 - c))
        path.addLine(to: CGPoint(x: x1 - c, y: y1)); path.addLine(to: CGPoint(x: x0, y: y1)); path.addLine(to: CGPoint(x: x0, y: y0 + c)); path.closeSubpath()
        ctx.saveGState()
        shadowOn(0.45)
        ctx.setFillColor(pc(base(st.defaultColor), 0.95)); ctx.addPath(path); ctx.fillPath()
        ctx.restoreGState()
        ctx.setStrokeColor(pc(0xFFFFFF, 0.22)); ctx.setLineWidth(max(1.5, H * 0.01)); ctx.addPath(path); ctx.strokePath()
        borderOn(path)

    case .diagonal:
        let sk = (y1 - y0) * 0.35
        func para(_ dx: Double, _ dy: Double) -> CGPath {
            let p = CGMutablePath()
            p.move(to: CGPoint(x: x0 + sk + dx, y: y0 + dy)); p.addLine(to: CGPoint(x: x1 + dx, y: y0 + dy))
            p.addLine(to: CGPoint(x: x1 - sk + dx, y: y1 + dy)); p.addLine(to: CGPoint(x: x0 + dx, y: y1 + dy)); p.closeSubpath()
            return p
        }
        let off = H * 0.05
        ctx.setFillColor(pc(0xE63946)); ctx.addPath(para(off, -off)); ctx.fillPath()
        ctx.saveGState()
        shadowOn(0.4)
        ctx.setFillColor(pc(base(st.defaultColor), 0.95)); ctx.addPath(para(-off * 0.5, off * 0.5)); ctx.fillPath()
        ctx.restoreGState()
        borderOn(para(-off * 0.5, off * 0.5))

    case .outline:
        let col = base(st.defaultColor)
        let outer = CGPath(rect: CGRect(x: x0, y: y0, width: x1 - x0, height: y1 - y0), transform: nil)
        let inset = H * 0.07
        let inner = CGPath(rect: CGRect(x: x0 + inset, y: y0 + inset, width: x1 - x0 - 2 * inset, height: y1 - y0 - 2 * inset), transform: nil)
        ctx.saveGState()
        shadowOn(0.5)
        ctx.setStrokeColor(pc(col)); ctx.setLineWidth(max(2, H * 0.03)); ctx.addPath(outer); ctx.strokePath()
        ctx.restoreGState()
        ctx.setStrokeColor(pc(col, 0.8)); ctx.setLineWidth(max(1.2, H * 0.01)); ctx.addPath(inner); ctx.strokePath()
        borderOn(outer)

    case .strips:
        let bh = y1 - y0
        ctx.saveGState()
        shadowOn(0.35)
        ctx.setFillColor(pc(0xFFFFFF, 0.95)); ctx.fill(CGRect(x: x0 + W * 0.04, y: y1 - bh * 0.16, width: x1 - x0 - W * 0.29, height: bh * 0.16))
        ctx.setFillColor(pc(base(st.defaultColor))); ctx.fill(CGRect(x: x0, y: y0 + bh * 0.22, width: x1 - x0, height: bh * 0.56))
        ctx.setFillColor(pc(0x14181F)); ctx.fill(CGRect(x: x0 + W * 0.25, y: y0, width: x1 - x0 - W * 0.28, height: bh * 0.16))
        ctx.restoreGState()
        borderOn(CGPath(rect: CGRect(x: x0, y: y0 + bh * 0.22, width: x1 - x0, height: bh * 0.56), transform: nil))

    case .film:
        let rect = CGRect(x: x0, y: y0, width: x1 - x0, height: y1 - y0)
        ctx.saveGState()
        shadowOn(0.45)
        ctx.setFillColor(pc(base(st.defaultColor), 0.95)); ctx.fill(rect)
        ctx.restoreGState()
        let ph = (y1 - y0) * 0.11
        ctx.setBlendMode(.clear)
        var hx = x0 + ph
        while hx < x1 - ph * 1.5 {
            for hy in [y0 + ph * 0.7, y1 - ph * 1.7] {
                ctx.addPath(CGPath(roundedRect: CGRect(x: hx, y: hy, width: ph, height: ph), cornerWidth: ph * 0.25, cornerHeight: ph * 0.25, transform: nil))
                ctx.fillPath()
            }
            hx += ph * 2
        }
        ctx.setBlendMode(.normal)
        ctx.setStrokeColor(pc(0xFFFFFF, 0.12)); ctx.setLineWidth(max(1, H * 0.006))
        ctx.stroke(CGRect(x: x0 + ph, y: y0 + ph * 2.2, width: x1 - x0 - 2 * ph, height: y1 - y0 - ph * 4.4))
        borderOn(CGPath(rect: rect, transform: nil))

    case .glass:
        let r = H * 0.12
        let rect = CGRect(x: x0, y: y0, width: x1 - x0, height: y1 - y0)
        let path = CGPath(roundedRect: rect, cornerWidth: r, cornerHeight: r, transform: nil)
        ctx.saveGState()
        shadowOn(0.45)
        ctx.setFillColor(pc(base(st.defaultColor), 0.74)); ctx.addPath(path); ctx.fillPath()
        ctx.restoreGState()
        ctx.saveGState()
        ctx.addPath(path); ctx.clip()
        if let g = CGGradient(colorsSpace: cs, colors: [pc(0xFFFFFF, 0.16), pc(0xFFFFFF, 0.0)] as CFArray, locations: [0, 1]) {
            ctx.drawLinearGradient(g, start: CGPoint(x: 0, y: y1), end: CGPoint(x: 0, y: y1 - (y1 - y0) * 0.5), options: [])
        }
        ctx.restoreGState()
        ctx.setStrokeColor(pc(0xFFFFFF, 0.35)); ctx.setLineWidth(max(1.5, H * 0.008))
        ctx.addPath(path); ctx.strokePath()
        borderOn(path)

    case .accent:
        let rect = CGRect(x: x0, y: y0, width: x1 - x0, height: y1 - y0)
        ctx.saveGState()
        shadowOn(0.4)
        ctx.setFillColor(pc(0x101820, 0.88)); ctx.fill(rect)
        ctx.restoreGState()
        ctx.setFillColor(pc(base(st.defaultColor))); ctx.fill(CGRect(x: x0, y: y0, width: max(4, H * 0.07), height: y1 - y0))
        ctx.setFillColor(pc(0xFFFFFF, 0.12)); ctx.fill(CGRect(x: x0, y: y0, width: x1 - x0, height: max(1.5, H * 0.012)))
        borderOn(CGPath(rect: rect, transform: nil))
    }
    guard let img = ctx.makeImage() else { return nil }
    guard look.feather > 0.01 else { return img }
    // мягкие края: размытие всей картинки, обрезка по прежнему размеру
    let ci = CIImage(cgImage: img)
    guard let f = CIFilter(name: "CIGaussianBlur") else { return img }
    f.setValue(ci, forKey: kCIInputImageKey)
    f.setValue(look.feather * H * 0.06, forKey: kCIInputRadiusKey)
    guard let out = f.outputImage?.cropped(to: ci.extent) else { return img }
    return CIContext().createCGImage(out, from: ci.extent) ?? img
}

/// PNG подложки в кэше (создаётся при первом обращении)
func mtPlateFile(_ st: MPlateStyle, w: Int, h: Int, look: MPlateLook = MPlateLook()) -> URL? {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("MontagePlates", isDirectory: true)
    try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    let url = dir.appendingPathComponent("\(st.rawValue)-\(w)x\(h)-\(look.key)-v2.png")
    if FileManager.default.fileExists(atPath: url.path) { return url }
    guard let img = mtPlateCGImage(st, w: w, h: h, look: look),
          let data = NSBitmapImageRep(cgImage: img).representation(using: .png, properties: [:]) else { return nil }
    do { try data.write(to: url, options: .atomic) } catch { return nil }
    return url
}

/// Подложка для карточки в библиотеке и других окон (рисуется в нужный размер, кэшируется)
enum MPlateCache {
    private static var cache: [String: NSImage] = [:]
    static func image(_ st: MPlateStyle, w: Int, h: Int, look: MPlateLook = MPlateLook()) -> NSImage? {
        let key = "\(st.rawValue)-\(w)x\(h)-\(look.key)"
        if let i = cache[key] { return i }
        guard let cg = mtPlateCGImage(st, w: w, h: h, look: look) else { return nil }
        let img = NSImage(cgImage: cg, size: NSSize(width: w, height: h))
        if cache.count > 64 { cache.removeAll() }
        cache[key] = img
        return img
    }
}
