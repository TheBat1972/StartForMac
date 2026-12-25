// Коррекция и обрезка видео. Сам файл видео не меняется: всё записывается свойствами, которые понимает и PowerPoint.
import AppKit
import SwiftUI
import AVFoundation
import CoreImage

/// Яркость, контраст, перекраска и прозрачность из a:blip. Действуют и на обычные рисунки, если их так настроили в PowerPoint
struct Look: Equatable {
    var bright = 0.0, contrast = 0.0        // −1…1
    var dark: RGBA?, light: RGBA?           // перекраска: во что переходят чёрный и белый
    var opacity = 1.0

    var isNeutral: Bool { bright == 0 && contrast == 0 && dark == nil }
    var id: String { "\(bright) \(contrast) \(dark?.hex ?? "") \(light?.hex ?? "")" }

    static let tones: [(name: String, dark: String?, light: String?)] = [
        ("Обычный", nil, nil), ("Чёрно-белый", "000000", "FFFFFF"), ("Сепия", "1E1408", "FFF1D6"), ("Синий", "051633", "E3F0FF"), ("Зелёный", "06200F", "E6FBE9")]

    static func read(_ blip: XNode?, _ ctx: Ctx) -> Look {
        var r = Look()
        guard let b = blip else { return r }
        if let l = b.first("lum") { r.bright = (l.dbl("bright") ?? 0) / 100000; r.contrast = (l.dbl("contrast") ?? 0) / 100000 }
        if b.first("grayscl") != nil { r.dark = .black; r.light = .white }
        if let d = b.first("duotone"), d.elements.count == 2 {
            let c = d.elements.compactMap { ctx.color(in: XNode("x", [], [$0])) }
            if c.count == 2 { r.dark = c[0]; r.light = c[1] }
        }
        if let a = b.first("alphaModFix")?.dbl("amt") { r.opacity = min(1, max(0, a / 100000)) }
        return r
    }

    func write(_ b: XNode, was: Look) {
        func put(_ n: XNode) { b.insert(n, before: ["extLst"]) }
        if dark != was.dark || light != was.light {
            b.remove("grayscl"); b.remove("duotone")
            if let d = dark, let l = light {
                if d == .black, l == .white { put(XNode("a:grayscl")) }
                else { put(XNode("a:duotone", [], [ColorSpec.rgb(d.hex).node, ColorSpec.rgb(l.hex).node])) }
            }
        }
        b.remove("lum"); b.remove("alphaModFix")
        func n(_ v: Double) -> String { String(Int((v * 100000).rounded())) }
        if bright != 0 || contrast != 0 { put(XNode("a:lum", [(k: "bright", v: n(bright)), (k: "contrast", v: n(contrast))])) }
        if opacity < 1 { put(XNode("a:alphaModFix", [(k: "amt", v: n(opacity))])) }
    }

    /// Считается в тех же «экранных» значениях цвета, что и в PowerPoint, а не в линейном свете
    func paint(_ src: CIImage) -> CIImage {
        guard !isNeutral else { return src }
        let k: Double = contrast >= 0 ? 1 / max(0.01, 1 - contrast) : 1 + contrast
        let shift: Double = 0.5 - 0.5 * k + bright
        var rows: [[Double]] = [[1, 0, 0], [0, 1, 0], [0, 0, 1]], base: [Double] = [0, 0, 0]
        if let d = dark, let l = light {
            let a: [Double] = [d.r, d.g, d.b], z: [Double] = [l.r, l.g, l.b], w: [Double] = [0.299, 0.587, 0.114]
            for i in 0..<3 { let s = z[i] - a[i]; rows[i] = w.map { $0 * s }; base[i] = a[i] }
        }
        func row(_ i: Int) -> CIVector { CIVector(x: CGFloat(rows[i][0] * k), y: CGFloat(rows[i][1] * k), z: CGFloat(rows[i][2] * k), w: 0) }
        let bias = CIVector(x: CGFloat(base[0] * k + shift), y: CGFloat(base[1] * k + shift), z: CGFloat(base[2] * k + shift), w: 0)
        return src.applyingFilter("CILinearToSRGBToneCurve")
            .applyingFilter("CIColorMatrix", parameters: ["inputRVector": row(0), "inputGVector": row(1), "inputBVector": row(2), "inputBiasVector": bias])
            .applyingFilter("CIColorClamp")
            .applyingFilter("CISRGBToneCurveToLinear")
            .cropped(to: src.extent)
    }

    private static let machine = CIContext()
    private static let done = NSCache<NSString, CGImage>()
    /// key — что за картинка: готовое запоминается, пока слайд перерисовывается
    func paint(_ i: CGImage, key: String) -> CGImage {
        guard !isNeutral else { return i }
        let k = (key + " " + id) as NSString
        if let r = Look.done.object(forKey: k) { return r }
        let c = CIImage(cgImage: i)
        guard let r = Look.machine.createCGImage(paint(c), from: c.extent, format: .RGBA8, colorSpace: CGColorSpace(name: CGColorSpace.sRGB)) else { return i }
        Look.done.countLimit = 40
        Look.done.setObject(r, forKey: k)
        return r
    }
}

/// Текущая коррекция для кадров, которые готовятся в другом потоке
final class LookCell {
    private let lock = NSLock()
    private var v = Look()
    var value: Look {
        get { lock.lock(); defer { lock.unlock() }; return v }
        set { lock.lock(); v = newValue; lock.unlock() }
    }
}

extension VideoFile {
    /// Сколько секунд пропускается в начале и в конце
    static func trim(_ n: XNode) -> (start: Double, end: Double) {
        let t = n.at("nvPicPr/nvPr/extLst")?.descend("media")?.first("trim")
        return (max(0, (t?.dbl("st") ?? 0) / 1000), max(0, (t?.dbl("end") ?? 0) / 1000))
    }
}

extension Editor {
    var look: Look {
        guard let r = renderer, let i = selection.first, let k = spTree?.kids, i < k.count else { return Look() }
        return Look.read(k[i].at("blipFill/blip"), r.ctx)
    }
    func setLook(_ l: Look) {
        let was = look
        withSelected("Коррекция видео") { ns in for n in ns { if let b = n.at("blipFill/blip") { l.write(b, was: was) } } }
    }

    func setTrim(_ start: Double, _ end: Double, length: Double) {
        guard let p = part, let i = selection.first, let old = spTree?.kids[i], old.at("nvPicPr/nvPr/extLst")?.descend("media") != nil else { NSSound.beep(); return }
        edit("Обрезка видео") {
            let slide = deck.edit(p)
            guard let n = slide.at("cSld/spTree")?.kids[i], let m = n.at("nvPicPr/nvPr/extLst")?.descend("media") else { return }
            func ms(_ s: Double) -> String { String(Int((s * 1000).rounded())) }
            m.remove("trim")
            if start > 0.0005 || end > 0.0005 {
                var a: [(k: String, v: String)] = []
                if start > 0.0005 { a.append((k: "st", v: ms(start))) }
                if end > 0.0005 { a.append((k: "end", v: ms(end))) }
                m.kids.insert(XNode(m.name.replacingOccurrences(of: "media", with: "trim"), a), at: 0)
            }
            // Если видео запускается само, в анимации записана и его длительность
            let id = n.at("nvPicPr/cNvPr")?["id"] ?? ""
            slide.first("timing")?.walk { c in
                if c.local == "cmd", (c["cmd"] ?? "").hasPrefix("playFrom"), c.at("cBhvr/tgtEl/spTgt")?["spid"] == id { c.at("cBhvr/cTn")?["dur"] = ms(max(0.001, length - start - end)) }
            }
        }
    }
}

// MARK: - Панель коррекции

struct LookPanel: View {
    @ObservedObject var e: Editor
    @State private var l = Look()
    @State private var thumb: CGImage?
    @State private var drag = UUID().uuidString
    @State private var last = Date.distantPast

    private func apply(force: Bool) {
        guard force || Date().timeIntervalSince(last) > 0.08 else { return }
        last = Date()
        e.merging = drag
        e.setLook(l)
        e.merging = nil
    }
    private func now(_ f: () -> Void) { f(); drag = UUID().uuidString; apply(force: true) }

    private func row(_ icon: String, _ title: String, _ v: Binding<Double>, _ range: ClosedRange<Double>) -> some View {
        HStack(spacing: 8) {
            Sym(icon).font(.system(size: 12)).foregroundColor(Tint.pink).frame(width: 18)
            Text(T(title)).font(.system(size: 11.5)).frame(width: 84, alignment: .leading)
            Slider(value: Binding(get: { v.wrappedValue }, set: { v.wrappedValue = $0.rounded(); apply(force: false) }), in: range) { on in
                if on { drag = UUID().uuidString } else { apply(force: true) }
            }.controlSize(.small)
            NumberField(value: v.wrappedValue, digits: 0) { x in now { v.wrappedValue = min(max(x, range.lowerBound), range.upperBound) } }.frame(width: 44, height: 20)
            Text("%").font(.system(size: 11)).foregroundColor(.secondary)
        }
    }
    private func isOn(_ i: Int) -> Bool { Look.tones[i].dark == l.dark?.hex && Look.tones[i].light == l.light?.hex }

    var body: some View {
        VStack(alignment: .leading, spacing: 11) {
            HStack {
                Text(T("Коррекция видео")).font(.system(size: 13, weight: .bold))
                Spacer()
                Button { now { l = Look() } } label: { Sym("arrow.counterclockwise").foregroundColor(Tint.red).frame(width: 26, height: 22) }
                    .buttonStyle(RibbonButton(tint: Tint.red)).help(T("Сбросить всё"))
            }
            HStack(spacing: 6) {
                ForEach(0..<Look.tones.count, id: \.self) { i in
                    let t = Look.tones[i]
                    Button { now { l.dark = RGBA(hex: t.dark); l.light = RGBA(hex: t.light) } } label: {
                        VStack(spacing: 4) {
                            ZStack {
                                Color.gray.opacity(0.25)
                                if let p = thumb { Image(decorative: Look(dark: RGBA(hex: t.dark), light: RGBA(hex: t.light)).paint(p, key: "t\(ObjectIdentifier(p).hashValue)"), scale: 1).resizable().scaledToFill() }
                            }.frame(width: 62, height: 40).clipped().cornerRadius(5)
                                .overlay(RoundedRectangle(cornerRadius: 5).stroke(isOn(i) ? Tint.pink : Theme.line, lineWidth: isOn(i) ? 2.5 : 1))
                            Text(T(t.name)).font(.system(size: 9.5, weight: isOn(i) ? .semibold : .regular)).foregroundColor(isOn(i) ? Tint.pink : .primary).lineLimit(1).minimumScaleFactor(0.8)
                        }.frame(width: 64)
                    }.buttonStyle(.plain)
                }
            }
            row("sun.max", "Яркость", Binding(get: { l.bright * 100 }, set: { l.bright = $0 / 100 }), -100...100)
            row("circle.lefthalf.filled", "Контраст", Binding(get: { l.contrast * 100 }, set: { l.contrast = $0 / 100 }), -100...100)
            row("checkerboard.rectangle", "Прозрачность", Binding(get: { 100 - l.opacity * 100 }, set: { l.opacity = 1 - $0 / 100 }), 0...100)
        }
        .padding(14).frame(width: 372)
        .onAppear {
            l = e.look
            if let i = e.selection.first, let k = e.spTree?.kids, i < k.count, let p = e.pictureFile(k[i])?.blob.image, let r = Raster(p, maxSide: 180) { thumb = Raster.image(r.px, r.w, r.h) }
        }
    }
}
