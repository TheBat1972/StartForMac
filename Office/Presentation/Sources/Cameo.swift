// Камео: место на слайде, где в показе видна живая камера. В файле это рисунок с пометкой liveFeedProps, как у PowerPoint.
// Записанное выступление ложится в то же место обычным видео.
import AppKit
import SwiftUI
import UniformTypeIdentifiers

enum Cameo {
    private static let ns = "http://schemas.microsoft.com/office/drawing/2021/livefeed", mark = "{51228E76-BA90-4043-B771-695A4F85340A}"
    static let media = "{DAA4B4D4-6D71-4841-9C94-3DE7FCFB9230}"

    static func props(_ n: XNode) -> XNode? { n.local == "pic" ? n.descend("liveFeedProps") : nil }
    static func isCameo(_ n: XNode) -> Bool { props(n) != nil }
    /// Вместо живой камеры здесь уже лежит запись
    static func isTaken(_ n: XNode) -> Bool { isCameo(n) && n.at("nvPicPr/nvPr/videoFile") != nil }
    static func id(_ n: XNode) -> String { n.at("nvPicPr/cNvPr")?["id"] ?? "" }
    static func on(_ slide: XNode?) -> Int? { slide?.at("cSld/spTree")?.kids.firstIndex { isCameo($0) } }

    static func back(_ n: XNode) -> Cam.Back { props(n)?.first("backgroundProps")?.elements.first.flatMap { Cam.Back(rawValue: $0.local) } ?? .plain }
    static func setBack(_ n: XNode, _ b: Cam.Back) {
        guard let p = props(n) else { return }
        let pre = String(p.name.split(separator: ":").first ?? "alf")
        p.remove("backgroundProps")
        p.kids.insert(XNode("\(pre):backgroundProps", [], [XNode("\(pre):\(b.rawValue)")]), at: 0)
    }

    // MARK: Вид

    enum Form: String, CaseIterable {
        case round, soft, tall, wide
        var title: String { self == .round ? "Круг" : (self == .soft ? "Квадрат" : (self == .tall ? "Портрет" : "Широкий кадр")) }
        var icon: String { self == .round ? "circle.fill" : (self == .soft ? "square.fill" : (self == .tall ? "rectangle.portrait.fill" : "rectangle.fill")) }
        var prst: String { self == .round ? "ellipse" : "roundRect" }
        var ratio: Double { self == .tall ? 0.75 : (self == .wide ? 16 / 9.0 : 1) }
    }
    static func place(_ s: CGSize, _ form: Form = .round) -> Frame {
        let h = Double(s.height) * 0.30, w = h * form.ratio, m = Double(s.height) * 0.04
        return Frame(x: Double(s.width) - w - m, y: Double(s.height) - h - m, w: w, h: h)
    }
    private static func geometry(_ form: Form) -> String { "<a:prstGeom prst=\"\(form.prst)\"><a:avLst>" + (form == .round ? "" : "<a:gd name=\"adj\" fmla=\"val 9000\"/>") + "</a:avLst></a:prstGeom>" }
    /// Кадр 16:9 заполняет место целиком, лишнее по краям срезается
    static func fit(_ n: XNode, _ f: Frame) {
        guard let b = n.first("blipFill"), f.w > 0, f.h > 0 else { return }
        let a = (f.w / f.h) / (Double(Cam.size.width) / Double(Cam.size.height))
        b.remove("srcRect")
        let side = Int(((1 - min(a, 1 / a)) / 2 * 100000).rounded())
        guard side > 50 else { return }
        b.insert(XNode("a:srcRect", a < 1 ? [(k: "l", v: String(side)), (k: "r", v: String(side))] : [(k: "t", v: String(side)), (k: "b", v: String(side))]), before: ["tile", "stretch"])
    }
    static func node(id: Int, poster: String, _ f: Frame, _ form: Form = .round) -> XNode {
        let look = "<a:ln w=\"38100\"><a:solidFill><a:srgbClr val=\"FFFFFF\"/></a:solidFill></a:ln><a:effectLst><a:outerShdw blurRad=\"165100\" dist=\"50800\" dir=\"5400000\" algn=\"t\" rotWithShape=\"0\"><a:srgbClr val=\"000000\"><a:alpha val=\"35000\"/></a:srgbClr></a:outerShdw></a:effectLst>"
        let n = XNode.make("<p:pic><p:nvPicPr><p:cNvPr id=\"\(id)\" name=\"Camera \(id - 1)\"/><p:cNvPicPr><a:picLocks noChangeAspect=\"1\"/><a:extLst><a:ext uri=\"\(mark)\"><alf:liveFeedProps xmlns:alf=\"\(ns)\"><alf:backgroundProps><alf:Normal/></alf:backgroundProps></alf:liveFeedProps></a:ext></a:extLst></p:cNvPicPr><p:nvPr/></p:nvPicPr>"
            + "<p:blipFill><a:blip r:embed=\"\(poster)\"/><a:stretch><a:fillRect/></a:stretch></p:blipFill><p:spPr>\(Snip.xfrm(f))\(geometry(form))\(look)</p:spPr></p:pic>")
        fit(n, f)
        return n
    }
    static func shape(_ n: XNode, _ form: Form) {
        guard let f = Frame(n.at("spPr/xfrm")), let sp = n.first("spPr") else { return }
        let h = f.h, w = h * form.ratio, new = Frame(x: f.x + (f.w - w) / 2, y: f.y, w: w, h: h, rot: f.rot, flipH: f.flipH, flipV: f.flipV)
        Editor.setFrame(n, new)
        sp.kids.removeAll { ["prstGeom", "custGeom"].contains($0.local) }
        sp.insert(XNode.make(geometry(form)), before: ["noFill", "solidFill", "gradFill", "blipFill", "pattFill", "ln", "effectLst", "effectDag", "scene3d", "sp3d", "extLst"])
        fit(n, new)
    }

    /// Пока камера выключена, на её месте силуэт
    static let poster: Data = {
        let w = 1280, h = 720, W = CGFloat(w), H = CGFloat(h), sp = CGColorSpace(name: CGColorSpace.sRGB)!
        guard let c = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: sp, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return Data() }
        let g = CGGradient(colorsSpace: sp, colors: [CGColor(srgbRed: 0.42, green: 0.36, blue: 0.86, alpha: 1), CGColor(srgbRed: 0.16, green: 0.52, blue: 0.86, alpha: 1)] as CFArray, locations: [0, 1])!
        c.drawLinearGradient(g, start: CGPoint(x: W * 0.25, y: H), end: CGPoint(x: W * 0.75, y: 0), options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
        c.setFillColor(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 0.92))
        c.fillEllipse(in: CGRect(x: W / 2 - 92, y: H * 0.50, width: 184, height: 184))
        c.addPath(CGPath(roundedRect: CGRect(x: W / 2 - 178, y: -160, width: 356, height: H * 0.44 + 160), cornerWidth: 150, cornerHeight: 150, transform: nil)); c.fillPath()
        return c.makeImage()?.png() ?? Data()
    }()
    static let speaker: Data = {
        let n = 256, N = CGFloat(n), sp = CGColorSpace(name: CGColorSpace.sRGB)!
        guard let c = CGContext(data: nil, width: n, height: n, bitsPerComponent: 8, bytesPerRow: 0, space: sp, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return Data() }
        c.setFillColor(CGColor(srgbRed: 0.80, green: 0.20, blue: 0.48, alpha: 1)); c.fillEllipse(in: CGRect(x: 6, y: 6, width: N - 12, height: N - 12))
        let white = CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1)
        c.setFillColor(white); c.setStrokeColor(white); c.setLineWidth(13); c.setLineCap(.round)
        c.addLines(between: [CGPoint(x: 62, y: 104), CGPoint(x: 92, y: 104), CGPoint(x: 130, y: 70), CGPoint(x: 130, y: 186), CGPoint(x: 92, y: 152), CGPoint(x: 62, y: 152)]); c.closePath(); c.fillPath()
        for r in [28, 54] as [CGFloat] { c.addArc(center: CGPoint(x: 138, y: 128), radius: r, startAngle: -0.85, endAngle: 0.85, clockwise: false); c.strokePath() }
        return c.makeImage()?.png() ?? Data()
    }()

    /// Значок звука, который в показе прячется
    static func hush(_ slide: XNode?) -> Set<String> {
        var r = Set<String>()
        slide?.first("timing")?.walk { n in
            if n.local == "audio", let m = n.first("cMediaNode"), m.flag("showWhenStopped") == false, let id = m.at("tgtEl/spTgt")?["spid"] { r.insert(id) }
        }
        return r
    }
    /// Звук, записанный вместе с показом
    static func told(_ slide: XNode?) -> Set<String> {
        var r = Set<String>()
        slide?.first("timing")?.walk { n in if n.local == "audio", n.flag("isNarration") == true, let id = n.at("cMediaNode/tgtEl/spTgt")?["spid"] { r.insert(id) } }
        return r
    }
}

// MARK: - Действия

extension Editor {
    static func freeID(_ slide: XNode) -> Int {
        var m = 1
        slide.first("cSld")?.walk { if $0.local == "cNvPr" { m = max(m, $0.int("id") ?? 0) } }
        return m + 1
    }
    /// Новый объект поверх остальных
    static func put(_ n: XNode, _ slide: XNode) -> Int? {
        guard let t = slide.at("cSld/spTree") else { return nil }
        let i = t.kids.firstIndex(where: { $0.local == "extLst" }) ?? t.kids.count
        t.kids.insert(n, at: i)
        return i
    }

    var hasCameo: Bool { slides.contains { Cameo.on(deck.tree($0)) != nil } }
    /// Выбранное камео, а если ничего не выбрано — то, что есть на слайде
    var cameo: Int? {
        guard let k = spTree?.kids else { return nil }
        if selection.count == 1, let i = selection.first, i < k.count, Cameo.isCameo(k[i]) { return i }
        return k.firstIndex { Cameo.isCameo($0) }
    }

    func addCameo(all: Bool) {
        commit()
        let list = all ? slides : [part].compactMap { $0 }
        let empty = list.filter { Cameo.on(deck.tree($0)) == nil }
        guard !empty.isEmpty else { if let i = cameo { selection = [i] } else { NSSound.beep() }; return }
        edit("Камео") {
            let img = deck.addImage(Cameo.poster, ext: "png")
            for p in empty {
                let s = deck.edit(p), i = Editor.put(Cameo.node(id: Editor.freeID(s), poster: deck.addRel(p, kind: "image", target: img), Cameo.place(deck.size)), s)
                if p == part, let i = i { selection = [i] }
            }
        }
        liveCam = true
    }
    func removeCameos() {
        commit()
        let list = slides.filter { Cameo.on(deck.tree($0)) != nil }
        guard !list.isEmpty else { NSSound.beep(); return }
        edit("Удаление камео") {
            for p in list {
                let s = deck.edit(p)
                guard let t = s.at("cSld/spTree") else { continue }
                let gone = Set(t.kids.filter { Cameo.isCameo($0) }.map { Cameo.id($0) })
                t.kids.removeAll { Cameo.isCameo($0) }
                Editor.cleanTiming(s, gone)
                deck.pruneImages(p)
            }
            selection = []
        }
    }
    func setCameo(_ name: String, _ f: (XNode) -> Void) {
        guard let p = part, let i = cameo else { NSSound.beep(); return }
        commit()
        edit(name) { if let n = deck.edit(p).at("cSld/spTree")?.kids[i] { f(n) } }
    }
    func setCameoBack(_ b: Cam.Back, all: Bool = false) {
        guard all else { setCameo("Фон камео") { Cameo.setBack($0, b) }; return }
        edit("Фон камео") { for p in slides { if let i = Cameo.on(deck.tree(p)), let n = deck.edit(p).at("cSld/spTree")?.kids[i] { Cameo.setBack(n, b) } } }
    }
}

// MARK: - Живая камера на рабочем поле

final class CamStage {
    private unowned let canvas: CanvasView
    private var view: FilmView?, box: FilmBox?
    private(set) var hollow = Set<String>()
    init(_ c: CanvasView) { canvas = c }

    func show(_ it: Item, _ r: Renderer) {
        Cam.shared.want("editor", camera: true)
        Cam.shared.setBack(Cameo.back(it.node))
        let v: FilmView, b: FilmBox
        if let x = view, let y = box { v = x; b = y } else {
            v = FilmView(frame: canvas.bounds); b = FilmBox(live: Cam.shared)
            canvas.addSubview(v)
            v.layer?.addSublayer(b)
            view = v; box = b
        }
        if v.frame != canvas.bounds { v.frame = canvas.bounds }
        let m = CanvasView.margin, top = canvas.bounds.height
        b.isHidden = !Cam.shared.live
        hollow = Cam.shared.live ? [Cameo.id(it.node)] : []
        b.place(it, r, k: 1, sharp: Double((canvas.enclosingScrollView?.magnification ?? 1) * (canvas.window?.backingScaleFactor ?? 2))) { CGPoint(x: $0.x + m, y: top - $0.y - m) }
    }
    func close() {
        guard view != nil else { return }
        Cam.shared.want("editor", camera: false)
        view?.removeFromSuperview(); view = nil; box = nil; hollow = []
    }
    deinit { close() }
}

// MARK: - Лента

struct CameoGroup: View {
    @ObservedObject var e: Editor
    @ObservedObject var cam = Cam.shared
    init(e: Editor) { self.e = e }
    var body: some View {
        let i = e.cameo, n = i.flatMap { e.spTree?.kids[$0] }, back = n.map { Cameo.back($0) } ?? .plain, taken = n.map { Cameo.isTaken($0) } ?? false
        Group2(title: T("Камео")) {
            Big(icon: e.liveCam ? "video.fill" : "video.slash.fill", title: T("Показать себя"), tint: Tint.pink, on: e.liveCam) { e.toggleCam() }.disabled(i == nil || taken)
            VStack(alignment: .leading, spacing: 0) {
                Drop(icon: back.icon, text: T(back.title), help: T("Фон за человеком"), tint: Tint.violet) {
                    DropTitle(T("Фон за человеком"))
                    ForEach(Cam.Back.allCases, id: \.self) { b in DropRow(title: T(b.title), tint: b == back ? Theme.accent : Tint.violet, action: { e.setCameoBack(b) }) { Sym(b.icon).frame(width: 24) } }
                    DropRow(title: T("Такой же на всех слайдах"), tint: Tint.gray, action: { e.setCameoBack(back, all: true) }) { Sym("square.stack.fill").frame(width: 24) }
                }.disabled(i == nil || taken)
                Drop(icon: "square.on.circle", text: T("Форма"), help: T("Форма камео"), tint: Tint.green) {
                    ForEach(Cameo.Form.allCases, id: \.self) { f in DropRow(title: T(f.title), tint: Tint.green, action: { e.setCameo("Форма камео") { Cameo.shape($0, f) } }) { Sym(f.icon).frame(width: 24) } }
                }.disabled(i == nil)
                Drop(icon: "web.camera.fill", text: cam.cameraNow?.localizedName ?? T("Камера не найдена"), help: T("Какая камера снимает"), tint: Tint.steel) {
                    DropTitle(T("Какая камера снимает"))
                    ForEach(cam.cameras, id: \.uniqueID) { d in DropRow(title: d.localizedName, tint: d.uniqueID == cam.cameraNow?.uniqueID ? Theme.accent : Tint.steel, action: { cam.camera = d.uniqueID }) { Sym(d.uniqueID == cam.cameraNow?.uniqueID ? "checkmark.circle.fill" : "web.camera").frame(width: 24) } }
                }.disabled(cam.cameras.isEmpty)
            }
        }
    }
}

extension Editor {
    func toggleCam() {
        if liveCam { liveCam = false; return }
        Cam.ready(camera: true, mic: false) { [weak self] ok in if ok { self?.liveCam = true } else { Cam.refused() } }
    }
}
