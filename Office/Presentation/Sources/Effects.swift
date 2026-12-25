// Мягкие края, отражение и экспресс-стили рисунков и видео. Записываются родными эффектами PowerPoint.
import AppKit
import SwiftUI
import CoreImage

extension Renderer {
    private struct Made { let node: XNode, slide: XNode, image: CGImage, box: CGRect, mirror: (CGImage, CGRect)? }
    private struct MadeKey: Hashable { let id: ObjectIdentifier; let w: Int, h: Int, r: Int, k: Int, n: Int; let editing: Bool, mirror: Bool }
    private static var made: [MadeKey: Made] = [:]
    private static let lab = CIContext(options: nil)
    static func flushEffects() { made = [:] }

    /// Место, которое объект занимает на слайде вместе с контуром и толщиной
    private func extent(_ it: Item, _ s: Solid?) -> CGRect {
        let f = it.frame, still = Frame(x: f.x, y: f.y, w: f.w, h: f.h, flipH: f.flipH, flipV: f.flipV)
        let turn = Frame(x: f.x, y: f.y, w: f.w, h: f.h, rot: f.rot).transform(flip: false)
        let cam = s.map { SolidCamera($0, still) }, back = s.map { $0.depth + ($0.bevel.isEmpty ? 0 : $0.bevelH) } ?? 0
        var xs: [CGFloat] = [], ys: [CGFloat] = []
        for z in back > 0 ? [0, -back] : [0] {
            for p in [P(f.x, f.y), P(f.x + f.w, f.y), P(f.x + f.w, f.y + f.h), P(f.x, f.y + f.h)] {
                let q = (cam?.project(p, z).p ?? p).applying(turn)
                xs.append(q.x); ys.append(q.y)
            }
        }
        let pad = CGFloat((s?.contour ?? 0) * 1.5 + (ctx.shapeLine(it.node, it.part)?.width ?? 0) * 1.5 + 3)
        return CGRect(x: xs.min()!, y: ys.min()!, width: xs.max()! - xs.min()!, height: ys.max()! - ys.min()!).insetBy(dx: -pad, dy: -pad)
    }

    /// Объект с мягкими краями (soft, пт) или отражением. false — рисовать обычным способом
    func drawSpecial(_ cg: CGContext, _ it: Item, soft: Double, mirror: XNode?, _ s: Solid?) -> Bool {
        let f = it.frame
        guard f.w > 1, f.h > 1 else { return false }
        let area = extent(it, s), m = cg.ctm
        let k = min(min(max(fine, Double(abs(m.a * m.d - m.b * m.c)).squareRoot()), 8), 3200 / Double(max(area.width, area.height)))
        // Под играющим видео нужна только его отражённая заставка
        let playing = hollow.contains(it.node.at("nvPicPr/cNvPr")?["id"] ?? "")
        let keep = hollow
        hollow = []; defer { hollow = keep }

        func make() -> Made? {
            textless = true; defer { textless = false }
            guard var i = Renderer.bitmap(area, k, { c in if let s = s { self.drawSolid(c, it, s) } else { self.drawFlat(c, it, shaded: false) } }) else { return nil }
            let real = Double(i.width) / Double(area.width)
            if soft > 0 { i = Renderer.feather(i, soft * real) }
            let r = mirror.flatMap { Renderer.reflect(i, $0, area, real) }
            return Made(node: it.node, slide: ctx.slide, image: i, box: area.offsetBy(dx: CGFloat(-f.x), dy: CGFloat(-f.y)), mirror: r.map { ($0.0, $0.1.offsetBy(dx: CGFloat(-f.x), dy: CGFloat(-f.y))) })
        }
        var r: Made?
        if solid == nil, replacement == nil, opacity == nil {
            let key = MadeKey(id: ObjectIdentifier(it.node), w: Int(f.w * 20), h: Int(f.h * 20), r: Int(f.rot * 20), k: Int(k * 50), n: slideNumber, editing: editing, mirror: mirror != nil)
            if let c = Renderer.made[key], c.node === it.node, c.slide === ctx.slide { r = c } else {
                r = make()
                if Renderer.made.count > 24 { Renderer.made = [:] }      // картинки большие
                if let x = r { Renderer.made[key] = x }
            }
        } else { r = make() }
        guard let x = r else { return false }
        func put(_ i: CGImage, _ b: CGRect) {
            cg.saveGState()
            cg.interpolationQuality = .high
            cg.translateBy(x: b.minX + CGFloat(f.x), y: b.maxY + CGFloat(f.y)); cg.scaleBy(x: 1, y: -1)
            cg.draw(i, in: CGRect(origin: .zero, size: b.size))
            cg.restoreGState()
        }
        if let q = x.mirror { put(q.0, q.1) }
        if !playing { cg.saveGState(); shadow(cg, it) { put(x.image, x.box) }; cg.restoreGState() }
        if s == nil, let tb = it.node.first("txBody") { drawText(cg, it, tb, outline(it)) }      // текст фигуры остаётся чётким
        return true
    }

    /// От самого края, где объект исчезает, до полной плотности — r точек. Углы при этом скругляются
    private static func feather(_ g: CGImage, _ r: Double) -> CGImage {
        let i = CIImage(cgImage: g), e = i.extent
        let one = CIVector(x: 0, y: 0, z: 0, w: 1), zero = CIVector(x: 0, y: 0, z: 0, w: 0)
        let a = i.applyingFilter("CIColorMatrix", parameters: ["inputRVector": one, "inputGVector": one, "inputBVector": one, "inputAVector": zero, "inputBiasVector": one])
        let b = a.clampedToExtent().applyingFilter("CIGaussianBlur", parameters: ["inputRadius": max(0.3, r / 2)]).cropped(to: e)
        let m = b.applyingFilter("CIColorMatrix", parameters: ["inputRVector": CIVector(x: 2, y: 0, z: 0, w: 0), "inputGVector": CIVector(x: 0, y: 2, z: 0, w: 0), "inputBVector": CIVector(x: 0, y: 0, z: 2, w: 0),
                                                                "inputBiasVector": CIVector(x: -1, y: -1, z: -1, w: 0)]).applyingFilter("CIColorClamp")
        let out = i.applyingFilter("CIBlendWithMask", parameters: ["inputBackgroundImage": CIImage.empty(), "inputMaskImage": m]).cropped(to: e)
        return lab.createCGImage(out, from: e, format: .RGBA8, colorSpace: CGColorSpace(name: CGColorSpace.sRGB)!) ?? g
    }

    /// Отражение под объектом: перевёрнутая картинка, тающая книзу. k — точек картинки в пункте
    private static func reflect(_ g: CGImage, _ n: XNode, _ area: CGRect, _ k: Double) -> (CGImage, CGRect)? {
        let space = CGColorSpace(name: CGColorSpace.sRGB)!, kind = CGImageAlphaInfo.premultipliedLast.rawValue, H = g.height, W = g.width
        // Где у объекта верх и низ
        let nw = 32
        guard let c = CGContext(data: nil, width: nw, height: H, bitsPerComponent: 8, bytesPerRow: nw * 4, space: space, bitmapInfo: kind) else { return nil }
        c.draw(g, in: CGRect(x: 0, y: 0, width: nw, height: H))
        guard let d = c.data?.assumingMemoryBound(to: UInt8.self) else { return nil }
        func full(_ y: Int) -> Bool { for x in 0..<nw where d[(y * nw + x) * 4 + 3] > 24 { return true }; return false }
        let ends: (Int, Int)? = withExtendedLifetime(c) {
            guard let a = (0..<H).first(where: full), let b = (0..<H).reversed().first(where: full), b > a else { return nil }
            return (a, b)
        }
        guard let (top, low) = ends else { return nil }
        let bottom = low + 1
        func part(_ a: String, _ v: Double) -> Double { min(1, max(0, (n.dbl(a) ?? v) / 100000)) }
        let from = part("stPos", 0), till = max(from + 0.01, part("endPos", 100000))
        let h = max(2, Int((Double(bottom - top) * till).rounded()))
        guard let o = CGContext(data: nil, width: W, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: space, bitmapInfo: kind) else { return nil }
        o.saveGState()
        o.translateBy(x: 0, y: CGFloat(h - bottom + H)); o.scaleBy(x: 1, y: -1)
        o.draw(g, in: CGRect(x: 0, y: 0, width: W, height: H))
        o.restoreGState()
        o.setBlendMode(.destinationIn)
        let shades = [CGColor(srgbRed: 0, green: 0, blue: 0, alpha: CGFloat(part("stA", 100000))), CGColor(srgbRed: 0, green: 0, blue: 0, alpha: CGFloat(part("endA", 0)))]
        guard let grad = CGGradient(colorsSpace: space, colors: shades as CFArray, locations: [CGFloat(from / till), 1]) else { return nil }
        o.drawLinearGradient(grad, start: CGPoint(x: 0, y: h), end: .zero, options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
        guard var i = o.makeImage() else { return nil }
        let blur = (n.dbl("blurRad") ?? 0) / 12700 * k / 2
        if blur > 0.6 {
            let x = CIImage(cgImage: i)
            i = lab.createCGImage(x.applyingFilter("CIGaussianBlur", parameters: ["inputRadius": blur]), from: x.extent, format: .RGBA8, colorSpace: space) ?? i
        }
        let y = Double(area.minY) + Double(bottom) / k + (n.dbl("dist") ?? 0) / 12700
        return (i, CGRect(x: Double(area.minX), y: y, width: Double(W) / k, height: Double(h) / k))
    }
}

// MARK: - Мягкие края

extension Editor {
    var soft: Double {
        guard let k = spTree?.kids else { return 0 }
        return selection.sorted().filter { $0 < k.count }.flatMap { leaves(k[$0]) }.compactMap { $0.at("spPr/effectLst/softEdge")?.dbl("rad") }.first.map { $0 / 12700 } ?? 0
    }
    func setSoft(_ r: Double) {
        withSelected("Мягкие края") { ns in
            for n in ns.flatMap({ leaves($0) }) where ["sp", "pic"].contains(n.local) {
                let pr = n.ensure("p:spPr", before: ["style", "txBody", "extLst"])
                pr.remove("effectDag")
                if r <= 0.01 { pr.first("effectLst")?.remove("softEdge"); continue }
                pr.ensure("a:effectLst", before: ["scene3d", "sp3d", "extLst"]).ensure("a:softEdge")["rad"] = String(emu(r))
            }
        }
    }
}

struct SoftPanel: View {
    @ObservedObject var e: Editor
    @State private var r = 0.0
    @State private var drag = UUID().uuidString
    @State private var last = Date.distantPast
    private static let steps = [0, 2.5, 5, 10, 25, 50]

    private func apply(force: Bool) {
        guard force || Date().timeIntervalSince(last) > 0.08 else { return }
        last = Date()
        e.merging = drag; e.setSoft(r); e.merging = nil
    }
    private func tile(_ v: Double) -> some View {
        let on = abs(v - r) < 0.05, b = CGFloat(v) / 7
        return Button { r = v; drag = UUID().uuidString; apply(force: true) } label: {
            VStack(spacing: 4) {
                LinearGradient(colors: [Color(red: 0.45, green: 0.70, blue: 0.98), Color(red: 0.45, green: 0.78, blue: 0.45)], startPoint: .top, endPoint: .bottom)
                    .mask(Rectangle().padding(b).blur(radius: b / 1.4)).frame(width: 44, height: 32)
                    .padding(3).background(RoundedRectangle(cornerRadius: 5).fill(Color.white)).overlay(RoundedRectangle(cornerRadius: 5).stroke(on ? Tint.violet : Theme.line, lineWidth: on ? 2.5 : 1))
                Text(v == 0 ? T("Нет") : (v == 2.5 ? (Loc.english ? "2.5" : "2,5") : String(Int(v)))).font(.system(size: 10, weight: on ? .semibold : .regular)).foregroundColor(on ? Tint.violet : .primary)
            }
        }.buttonStyle(.plain)
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 11) {
            Text(T("Мягкие края")).font(.system(size: 13, weight: .bold))
            HStack(spacing: 7) { ForEach(SoftPanel.steps, id: \.self) { tile($0) } }
            HStack(spacing: 8) {
                Text(T("Ширина")).font(.system(size: 11.5)).frame(width: 60, alignment: .leading)
                Slider(value: Binding(get: { min(r, 100) }, set: { r = $0.rounded(); apply(force: false) }), in: 0...100) { on in if on { drag = UUID().uuidString } else { apply(force: true) } }.controlSize(.small)
                NumberField(value: r, digits: 1) { x in r = min(max(0, x), 100); drag = UUID().uuidString; apply(force: true) }.frame(width: 48, height: 20)
                Text(T("пт")).font(.system(size: 11)).foregroundColor(.secondary)
            }
            Text(T("Края плавно становятся прозрачными")).font(.system(size: 11)).foregroundColor(.secondary)
        }.padding(14).frame(width: 372).onAppear { r = e.soft }
    }
}

// MARK: - Отражение

struct MirrorSpec: Equatable {
    var on = false
    var strength = 42.0, size = 30.0        // %
    var distance = 3.0                      // пт
}

extension Editor {
    var mirror: MirrorSpec {
        guard let k = spTree?.kids, let n = selection.sorted().filter({ $0 < k.count }).flatMap({ leaves(k[$0]) }).compactMap({ $0.at("spPr/effectLst/reflection") }).first else { return MirrorSpec() }
        return MirrorSpec(on: true, strength: (n.dbl("stA") ?? 100000) / 1000, size: (n.dbl("endPos") ?? 100000) / 1000, distance: (n.dbl("dist") ?? 0) / 12700)
    }
    func setMirror(_ m: MirrorSpec) {
        withSelected("Отражение") { ns in
            for n in ns.flatMap({ leaves($0) }) where ["sp", "pic"].contains(n.local) {
                let pr = n.ensure("p:spPr", before: ["style", "txBody", "extLst"])
                pr.remove("effectDag")
                guard m.on else { pr.first("effectLst")?.remove("reflection"); continue }
                let list = pr.ensure("a:effectLst", before: ["scene3d", "sp3d", "extLst"]), new = list.first("reflection") == nil
                let x = list.ensure("a:reflection", before: ["softEdge"])
                if new { for (k, v) in [("blurRad", "6350"), ("dir", "5400000"), ("sy", "-100000"), ("algn", "bl"), ("rotWithShape", "0")] { x[k] = v } }
                x["stA"] = String(Int((m.strength * 1000).rounded())); x["endPos"] = String(Int((m.size * 1000).rounded())); x["dist"] = String(emu(m.distance))
            }
        }
    }
}

struct MirrorPanel: View {
    @ObservedObject var e: Editor
    @State private var m = MirrorSpec()
    @State private var drag = UUID().uuidString
    @State private var last = Date.distantPast

    private func apply(force: Bool) {
        guard force || Date().timeIntervalSince(last) > 0.08 else { return }
        last = Date()
        e.merging = drag; e.setMirror(m); e.merging = nil
    }
    private func row(_ title: String, _ v: WritableKeyPath<MirrorSpec, Double>, _ range: ClosedRange<Double>, _ unit: String) -> some View {
        HStack(spacing: 8) {
            Text(T(title)).font(.system(size: 11.5)).frame(width: 84, alignment: .leading)
            Slider(value: Binding(get: { min(max(m[keyPath: v], range.lowerBound), range.upperBound) }, set: { m[keyPath: v] = $0.rounded(); m.on = true; apply(force: false) }), in: range) { on in
                if on { drag = UUID().uuidString } else { apply(force: true) }
            }.controlSize(.small)
            NumberField(value: m[keyPath: v], digits: 0) { x in m[keyPath: v] = min(max(x, range.lowerBound), range.upperBound); m.on = true; drag = UUID().uuidString; apply(force: true) }.frame(width: 44, height: 20)
            Text(T(unit)).font(.system(size: 11)).foregroundColor(.secondary).frame(width: 18, alignment: .leading)
        }
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 11) {
            Toggle(T("Отражение"), isOn: Binding(get: { m.on }, set: { m.on = $0; drag = UUID().uuidString; apply(force: true) })).font(.system(size: 13, weight: .bold))
            row("Заметность", \.strength, 1...100, "%")
            row("Высота", \.size, 1...100, "%")
            row("Расстояние", \.distance, 0...50, "пт")
        }.padding(14).frame(width: 340).onAppear { m = e.mirror }
    }
}

// MARK: - Экспресс-стили

struct PicStyle: Identifiable {
    let id: String, body: String
    var node: XNode { XNode.make("<p:spPr>" + body + "</p:spPr>") }

    private static func geom(_ p: String, _ adj: [(String, Int)] = []) -> String {
        "<a:prstGeom prst=\"\(p)\"><a:avLst>" + adj.map { "<a:gd name=\"\($0.0)\" fmla=\"val \($0.1)\"/>" }.joined() + "</a:avLst></a:prstGeom>"
    }
    private static func line(_ w: Double, _ c: String, double: Bool = false, round: Bool = false) -> String {
        let color = c.count == 6 ? "<a:srgbClr val=\"\(c)\"/>" : "<a:schemeClr val=\"\(c)\"/>"
        let cap = round ? "rnd" : "sq", kind = double ? "dbl" : "sng"
        let join = round ? "<a:round/>" : "<a:miter lim=\"800000\"/>"
        return "<a:ln w=\"\(emu(w))\" cap=\"\(cap)\" cmpd=\"\(kind)\"><a:solidFill>" + color + "</a:solidFill>" + join + "</a:ln>"
    }
    private static func cast(_ blur: Double, _ dist: Double, _ dir: Int, _ a: Int) -> String {
        "<a:outerShdw blurRad=\"\(emu(blur))\" dist=\"\(emu(dist))\" dir=\"\(dir * 60000)\" algn=\"ctr\" rotWithShape=\"0\"><a:srgbClr val=\"000000\"><a:alpha val=\"\(a * 1000)\"/></a:srgbClr></a:outerShdw>"
    }
    private static let mirror = "<a:reflection blurRad=\"6350\" stA=\"42000\" endPos=\"30000\" dist=\"38100\" dir=\"5400000\" sy=\"-100000\" algn=\"bl\" rotWithShape=\"0\"/>"
    private static func soft(_ r: Double) -> String { "<a:softEdge rad=\"\(emu(r))\"/>" }
    private static func fx(_ s: String) -> String { "<a:effectLst>" + s + "</a:effectLst>" }
    private static func view(_ cam: String, _ lat: Int = 0, _ lon: Int = 0, _ rev: Int = 0, fov: Bool = false) -> String {
        let wide = fov ? " fov=\"2700000\"" : ""
        let turn = "<a:rot lat=\"\(lat * 60000)\" lon=\"\(lon * 60000)\" rev=\"\(rev * 60000)\"/>"
        return "<a:scene3d><a:camera prst=\"\(cam)\"" + wide + ">" + turn + "</a:camera><a:lightRig rig=\"threePt\" dir=\"t\"/></a:scene3d>"
    }
    private static func bevel(_ r: Double) -> String { "<a:sp3d><a:bevelT w=\"\(emu(r))\" h=\"\(emu(r))\"/></a:sp3d>" }

    static let all: [PicStyle] = {
        let rect = geom("rect"), round = geom("roundRect", [("adj", 8600)]), oval = geom("ellipse"), white = "FFFFFF", ink = "1F1F1F"
        var r: [PicStyle] = []
        func s(_ n: String, _ b: String) { r.append(PicStyle(id: n, body: b)) }
        s("Белая рамка", rect + line(7, white) + fx(cast(4.5, 1.5, 90, 42)))
        s("Широкая белая рамка", rect + line(15, white) + fx(cast(4.5, 1.5, 90, 45)))
        s("Тонкая белая рамка", rect + line(3, white) + fx(cast(8, 4, 45, 45)))
        s("Чёрная рамка", rect + line(3, "000000"))
        s("Широкая чёрная рамка", rect + line(15, ink) + fx(cast(5, 2, 90, 40)))
        s("Двойная чёрная рамка", rect + line(9, ink, double: true))
        s("Рамка в цвет темы", rect + line(6, "accent1"))
        s("Мягкая тень", rect + fx(cast(23, 9, 90, 45)))
        s("Тень справа снизу", rect + fx(cast(8, 8, 45, 45)))
        s("Тень вокруг", rect + fx(cast(20, 0, 0, 60)))
        s("Скруглённые углы", round)
        s("Скруглённая белая рамка", round + line(6, white, round: true) + fx(cast(5, 2, 90, 42)))
        s("Скруглённая чёрная рамка", round + line(6, ink, round: true))
        s("Два скруглённых угла", geom("round2DiagRect", [("adj1", 16667), ("adj2", 0)]) + line(6, white, round: true) + fx(cast(8, 3, 45, 42)))
        s("Два срезанных угла", geom("snip2DiagRect", [("adj1", 0), ("adj2", 16667)]) + line(6, white) + fx(cast(8, 3, 45, 42)))
        s("Овал", oval + fx(cast(12, 5, 90, 42)))
        s("Овал в белой рамке", oval + line(6, white) + fx(cast(8, 3, 90, 45)))
        s("Овал в чёрной рамке", oval + line(4, ink))
        s("Мягкие края", rect + fx(soft(9)))
        s("Очень мягкие края", rect + fx(soft(25)))
        s("Мягкий овал", oval + fx(soft(12)))
        s("Отражение", round + fx(mirror))
        s("Белая рамка с отражением", round + line(5, white, round: true) + fx(cast(4, 1, 90, 35) + mirror))
        s("Чёрная рамка с отражением", round + line(5, ink, round: true) + fx(mirror))
        s("Выпуклые края", round + fx(cast(12, 5, 90, 45)) + view("orthographicFront") + bevel(7))
        s("Фото под углом", rect + line(7, white) + fx(cast(8, 4, 45, 45)) + view("orthographicFront", 0, 0, 6))
        s("Поворот вправо", rect + line(7, white) + fx(cast(12, 5, 90, 45)) + view("perspectiveRight", 0, 330, 0, fov: true))
        s("Поворот влево", rect + line(7, white) + fx(cast(12, 5, 90, 45)) + view("perspectiveLeft", 0, 30, 0, fov: true))
        return r
    }()

    private static let own: Set<String> = Ctx.fillNames.union(["prstGeom", "custGeom", "ln", "effectLst", "effectDag", "scene3d", "sp3d"])
    /// Меняет вид, но не место, не обрезку и не коррекцию. nil — просто прямоугольник
    static func apply(_ s: PicStyle?, _ n: XNode) {
        let pr = n.ensure("p:spPr", before: ["style", "extLst"])
        pr.kids.removeAll { own.contains($0.local) }
        n.remove("style")
        for k in (s?.node ?? XNode("p:spPr", [], [Shapes.geometry("rect")])).kids { pr.insert(k.copy(), before: ["extLst"]) }
    }
}

extension Editor {
    func setPicStyle(_ s: PicStyle?) {
        withSelected("Экспресс-стиль") { ns in for n in ns.flatMap({ leaves($0) }) where n.local == "pic" { PicStyle.apply(s, n) } }
    }

    /// Образец стиля на самом рисунке. Рамка образца условная, чтобы тонкие детали были видны
    func stylePreview(_ s: PicStyle, _ image: CGImage?) -> CGImage? {
        guard let r = renderer, let i = selection.sorted().first, let it = r.items().first(where: { $0.path[0] == i && $0.node.local == "pic" }) else { return nil }
        let n = it.node.copy()
        PicStyle.apply(s, n)
        let q = it.frame.w / max(1, it.frame.h), w = q > 1.35 ? 190 : 140 * max(0.45, q), h = q > 1.35 ? 190 / min(q, 3) : 140
        r.editing = false; r.replacement = image; r.fine = 1
        let k = Item(node: n, path: it.path, frame: Frame(x: 0, y: 0, w: w, h: h), outer: .identity, part: it.part, groupFill: nil)
        return Renderer.bitmap(R(w / 2 - 120, h / 2 - 84, 240, 176), 0.84) { r.draw($0, k) }
    }
}

struct StyleGallery: View {
    @ObservedObject var e: Editor
    @Environment(\.dismiss) private var dismiss
    @State private var shots: [String: CGImage] = [:]
    @State private var gone = false

    private func fill() {
        var pic: CGImage?
        let k = e.spTree?.kids ?? []
        if let i = e.selection.sorted().first, i < k.count, let n = e.leaves(k[i]).first(where: { $0.local == "pic" }), let b = e.pictureFile(n)?.blob.image, let r = Raster(b, maxSide: 260) { pic = Raster.image(r.px, r.w, r.h) }
        // По одному за раз, чтобы окно открывалось сразу
        func next(_ i: Int) {
            guard i < PicStyle.all.count, !gone else { return }
            let s = PicStyle.all[i]
            shots[s.id] = e.stylePreview(s, pic)
            DispatchQueue.main.async { next(i + 1) }
        }
        DispatchQueue.main.async { next(0) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack {
                Text(T("Экспресс-стили")).font(.system(size: 13, weight: .bold))
                Spacer()
                Button { dismiss(); e.setPicStyle(nil) } label: {
                    HStack(spacing: 6) { Sym("arrow.uturn.backward"); Text(T("Убрать стиль")).font(.system(size: 11.5, weight: .medium)) }.foregroundColor(Tint.red).padding(.horizontal, 9).frame(height: 24)
                }.buttonStyle(RibbonButton(tint: Tint.red)).help(T("Обычный прямоугольник без рамки и эффектов"))
            }
            LazyVGrid(columns: Array(repeating: GridItem(.fixed(104), spacing: 6), count: 7), spacing: 6) {
                ForEach(PicStyle.all) { s in
                    Button { dismiss(); e.setPicStyle(s) } label: {
                        ZStack {
                            RoundedRectangle(cornerRadius: 6).fill(Color(white: 0.93))
                            if let i = shots[s.id] { Image(decorative: i, scale: 2).interpolation(.high) }
                        }.frame(width: 100, height: 74).clipped().padding(2)
                    }.buttonStyle(RibbonButton(tint: Tint.violet)).help(T(s.id))
                }
            }
        }
        .padding(14).frame(width: 792)
        .onAppear(perform: fill).onDisappear { gone = true }
    }
}
