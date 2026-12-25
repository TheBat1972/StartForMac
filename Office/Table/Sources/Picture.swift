// Правка рисунка на листе: коррекция, обрезка, удаление фона, размер, замена.
// Обрезка и прозрачность записываются свойствами, которые понимает Excel, остальное — готовой картинкой.
import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// Сколько отрезано с каждого края, в долях рисунка
struct PicCut: Equatable {
    var l = 0.0, t = 0.0, r = 0.0, b = 0.0
    var isEmpty: Bool { max(l, t, r, b) < 0.0005 }
    var wide: Double { max(0.01, 1 - l - r) }
    var high: Double { max(0.01, 1 - t - b) }
    func rect(_ z: CGSize) -> CGRect { CGRect(x: Double(z.width) * l, y: Double(z.height) * t, width: max(1, Double(z.width) * wide), height: max(1, Double(z.height) * high)) }
    func turned(_ d: Int) -> PicCut {
        var c = self
        for _ in 0..<((d % 4 + 4) % 4) { c = PicCut(l: c.b, t: c.l, r: c.t, b: c.r) }
        return c
    }
    func flipped(across: Bool) -> PicCut { across ? PicCut(l: r, t: t, r: l, b: b) : PicCut(l: l, t: b, r: r, b: t) }
    /// Самая большая рамка посередине; k — во сколько раз она шире самого рисунка по пропорциям
    static func centered(_ k: Double) -> PicCut {
        if k < 1 { let s = (1 - k) / 2; return PicCut(l: s, t: 0, r: s, b: 0) }
        let s = (1 - 1 / k) / 2
        return PicCut(l: 0, t: s, r: 0, b: s)
    }
    static func read(_ n: XNode) -> PicCut {
        guard let s = n.descend("srcRect") else { return PicCut() }
        func v(_ k: String) -> Double { min(0.98, max(0, (s.dbl(k) ?? 0) / 100000)) }
        return PicCut(l: v("l"), t: v("t"), r: v("r"), b: v("b"))
    }
    func write(_ n: XNode) {
        guard let f = n.descend("blipFill") else { return }
        f.remove("srcRect")
        if isEmpty { return }
        let list: [(k: String, v: String)] = [("l", l), ("t", t), ("r", r), ("b", b)].filter { $0.1 >= 0.0005 }.map { (k: $0.0, v: String(Int(($0.1 * 100000).rounded()))) }
        f.insert(XNode("a:srcRect", [(k: "xmlns:a", v: "http://schemas.openxmlformats.org/drawingml/2006/main")] + list), before: ["tile", "stretch"])
    }
}

/// Исходники исправленных рисунков и положение ползунков: лежат на этом Mac, ключ — содержимое готовой картинки
enum PicStore {
    private static var folder: URL { Backup.folder.deletingLastPathComponent().appendingPathComponent("Pictures", isDirectory: true) }
    private static func key(_ b: Blob) -> String { "\(b.crc)-\(b.size)" }
    private static func put(_ d: Data, _ name: String) {
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try? d.write(to: folder.appendingPathComponent(name), options: .atomic)
    }
    private static func find(_ start: String) -> (Data, String)? {
        guard let u = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil))?.first(where: { $0.lastPathComponent.hasPrefix(start) }), let d = try? Data(contentsOf: u) else { return nil }
        return (d, u.pathExtension)
    }
    /// Основа для ползунков: рисунок до коррекции
    static func saveBase(_ a: Adjust, _ base: Data, _ ext: String, for b: Blob) {
        put(base, key(b) + ".base." + ext)
        if let j = try? JSONEncoder().encode(a) { put(j, key(b) + ".json") }
    }
    static func base(_ b: Blob) -> (Adjust, Data, String)? {
        guard let j = try? Data(contentsOf: folder.appendingPathComponent(key(b) + ".json")), let a = try? JSONDecoder().decode(Adjust.self, from: j), let f = find(key(b) + ".base.") else { return nil }
        return (a, f.0, f.1)
    }
    /// Самый первый вид рисунка, до любых правок
    static func saveFirst(_ d: Data, _ ext: String, for b: Blob) { put(d, key(b) + ".first." + ext) }
    static func first(_ b: Blob) -> (Data, String)? { find(key(b) + ".first.") }
}

extension Art {
    /// Насколько рисунок прозрачен, в процентах
    var clear: Double { 100 - (anchor.first("pic")?.descend("blip")?.first("alphaModFix")?.dbl("amt") ?? 100000) / 1000 }
    var cut: PicCut { anchor.first("pic").map { PicCut.read($0) } ?? PicCut() }
    /// Рисует картинку. r — место на экране или бумаге до поворота
    func drawPicture(_ g: CGContext, _ pack: Pack, _ r: NSRect) {
        guard let b = pack.blob(part) else { return }
        let f = spin(Frame(x: Double(r.minX), y: Double(r.minY), w: Double(r.width), h: Double(r.height))), o = f.rect, c = cut, fade = CGFloat(min(1, max(0, 1 - clear / 100)))
        g.saveGState()
        defer { g.restoreGState() }
        if f.rot != 0 || f.flipH || f.flipV { g.concatenate(f.transform(flip: true)) }
        if let i = b.image {
            let q = c.isEmpty ? i : (i.cropping(to: c.rect(CGSize(width: i.width, height: i.height))) ?? i)
            g.interpolationQuality = .high; g.setAlpha(fade)
            g.translateBy(x: o.minX, y: o.maxY); g.scaleBy(x: 1, y: -1)
            g.draw(q, in: CGRect(origin: .zero, size: o.size))
        } else if let v = b.vector {
            g.clip(to: o)
            let w = o.width / CGFloat(c.wide), h = o.height / CGFloat(c.high)
            v.draw(in: NSRect(x: o.minX - w * CGFloat(c.l), y: o.minY - h * CGFloat(c.t), width: w, height: h), from: .zero, operation: .sourceOver, fraction: fade, respectFlipped: true, hints: nil)
        }
    }
}

extension Editor {
    private struct Source { let params: Adjust, data: Data, ext: String, image: CGImage, current: Blob, id: Int, sheet: Sheet }
    private var pictureArt: Art? { art.flatMap { $0.kind == .picture ? $0 : nil } }

    /// Векторный рисунок для коррекции превращается в обычный большого размера
    static func bitmap(_ b: Blob) -> CGImage? {
        if let i = b.image { return i }
        guard let v = b.vector, v.size.width > 0, v.size.height > 0 else { return nil }
        let k = 2400 / max(v.size.width, v.size.height), w = Int((v.size.width * k).rounded()), h = Int((v.size.height * k).rounded())
        guard w > 0, h > 0, let c = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: c, flipped: false)
        v.draw(in: NSRect(x: 0, y: 0, width: w, height: h))
        NSGraphicsContext.restoreGraphicsState()
        return c.makeImage()
    }
    private func source() -> Source? {
        guard let a = pictureArt, let b = book.pack.blob(a.part), let now = try? b.bytes() else { return nil }
        if let s = PicStore.base(b), let i = Editor.bitmap(Blob(raw: s.1, method: 0, crc: 0, size: s.1.count)) {
            return Source(params: s.0, data: s.1, ext: s.2, image: i, current: b, id: a.id, sheet: sheet)
        }
        guard let i = Editor.bitmap(b) else { return nil }
        return Source(params: Adjust(), data: now, ext: (a.part as NSString).pathExtension.lowercased(), image: i, current: b, id: a.id, sheet: sheet)
    }
    /// Рисунок на листе, как он виден до поворота, в точках при масштабе 100%
    private func frame(_ a: Art) -> Frame? { grid.map { g in let r = g.home(a); return a.spin(Frame(x: Double(r.minX), y: Double(r.minY), w: Double(r.width), h: Double(r.height))) } }
    /// Размер выбранного рисунка в точках листа
    var pictureSize: CGSize? { pictureArt.flatMap { frame($0) }.map { $0.rect.size } }

    // MARK: Запись

    /// Любая правка рисунка — один шаг отмены: новая картинка, новое место и свойства
    private func rewrite(_ name: String, _ s: Sheet, _ id: Int, image: (Data, String)? = nil, to place: Frame? = nil, _ f: (XNode) -> Void = { _ in }) {
        guard let g = grid, s === sheet, let k = s.d.arts.firstIndex(where: { $0.id == id }) else { NSSound.beep(); return }
        edit(name) {
            let old = s.d.arts[k], n = old.node.copy()
            var part = old.part
            if let i = image, let b = n.first("pic")?.descend("blip") {
                part = book.pack.addImage(i.0, i.1)
                let rid = book.pack.addRel(book.drawingHome(s), kind: "image", target: part)
                b.attrs = b.attrs.map { $0.k.hasSuffix(":embed") ? (k: $0.k, v: rid) : $0 }
                b.remove("extLst")
                if part != old.part { book.pack.loosen(old.part) }
            }
            if let p = n.first("pic") { f(p) }
            var x = Art(n, .picture, part, nil)
            x.id = id
            if let q = place, x.movable {
                let e = n.first("pic")?.first("spPr")?.first("xfrm")?.first("ext"), u = Art.unit
                e?["cx"] = String(Int(q.w * u)); e?["cy"] = String(Int(q.h * u))
                // Повёрнутый набок рисунок Excel записывает на месте лежащего
                let w = Art.sideways(q.rot) ? q.h : q.w, h = Art.sideways(q.rot) ? q.w : q.h, l = max(0, q.x + (q.w - w) / 2), t = max(0, q.y + (q.h - h) / 2)
                x.from = g.peg(sheet: CGPoint(x: l, y: t))
                if x.to != nil { x.to = g.peg(sheet: CGPoint(x: l + w, y: t + h)) } else { x.wide = Int(w * u); x.high = Int(h * u) }
            }
            s.d.arts[k] = x
            s.d.touchArts()
        }
    }
    private func setClear(_ n: XNode, _ v: Double) {
        guard let b = n.descend("blip") else { return }
        b.remove("alphaModFix")
        if v > 0.4 { b.insert(XNode("a:alphaModFix", [(k: "xmlns:a", v: "http://schemas.openxmlformats.org/drawingml/2006/main"), (k: "amt", v: String(Int(((100 - v) * 1000).rounded())))]), before: ["extLst"]) }
    }
    /// Новый размер: угол остаётся на месте, у повёрнутого рисунка — середина
    private static func sized(_ f: Frame, _ w: Double, _ h: Double) -> Frame {
        var q = f
        q.w = max(8, w); q.h = max(8, h)
        if f.rot != 0 { q.x = f.x + (f.w - q.w) / 2; q.y = f.y + (f.h - q.h) / 2 }
        return q
    }
    func resizePicture(_ w: Double, _ h: Double) {
        guard let a = pictureArt, let f = frame(a) else { return }
        rewrite("Размер рисунка", sheet, a.id, to: Editor.sized(f, w, h))
    }
    /// Настоящий размер картинки
    func naturalSize() {
        guard let a = pictureArt, let b = book.pack.blob(a.part) else { return }
        let c = a.cut
        if let i = b.image { resizePicture(Double(i.width) * c.wide, Double(i.height) * c.high) } else if let v = b.vector { resizePicture(Double(v.size.width) * 4 / 3 * c.wide, Double(v.size.height) * 4 / 3 * c.high) }
    }

    // MARK: Правка

    func adjustPicture(crop: Bool = false) {
        guard let a = pictureArt, let s = source(), let win = grid?.window else { NSSound.beep(); return }
        let theme = ["bg1", "tx1", "tx2", "accent1", "accent2", "accent3", "accent4", "accent5", "accent6"].map { book.themeColor($0).hex }
        let m = AdjustModel(s.image, s.params, clear: a.clear, cut: a.cut, theme: theme)
        AdjustWindow.open(m, crop: crop, over: win) { [weak self] m, done in self?.apply(s, m.a, m.clear, m.cut, done) }
    }
    private func apply(_ s: Source, _ a: Adjust, _ v: Double, _ cut: PicCut, _ done: @escaping () -> Void) {
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            var out: (Data, String)?
            if a != s.params {
                if a.isNeutral { out = (s.data, s.ext) }          // всё сброшено — возвращается исходник как был
                else if let r = a.render(s.image), let f = r.packed(alpha: s.image.hasAlpha) {
                    let b = Blob(f.0)
                    PicStore.saveBase(a, s.data, s.ext, for: b)
                    let first = PicStore.first(s.current) ?? (s.data, s.ext)
                    PicStore.saveFirst(first.0, first.1, for: b)
                    out = f
                }
            }
            DispatchQueue.main.async {
                done()
                guard let e = self, let x = s.sheet.d.arts.first(where: { $0.id == s.id }), e.book.pack.blob(x.part) === s.current, let f = e.frame(x) else { return }
                let was = x.cut, quarter = (a.turn - s.params.turn) % 2 != 0
                if out == nil, cut == was, abs(v - x.clear) < 0.4 { return }
                // Масштаб прежний: меняется только то, сколько рисунка видно
                var w = f.w / was.wide, h = f.h / was.high, q = f
                if quarter { swap(&w, &h) }
                q.w = max(8, w * cut.wide); q.h = max(8, h * cut.high)
                if f.rot == 0, !f.flipH, !f.flipV, a.turn == s.params.turn, a.flipH == s.params.flipH, a.flipV == s.params.flipV {
                    q.x = max(0, f.x + w * (cut.l - was.l)); q.y = max(0, f.y + h * (cut.t - was.t))      // видимая часть остаётся на своём месте
                } else { q.x = f.x + (f.w - q.w) / 2; q.y = f.y + (f.h - q.h) / 2 }
                e.rewrite("Коррекция рисунка", s.sheet, s.id, image: out, to: q == f ? nil : q) { n in cut.write(n); e.setClear(n, v) }
            }
        }
    }
    func removePictureBackground() {
        guard let a = pictureArt, let b = book.pack.blob(a.part), let win = grid?.window else { NSSound.beep(); return }
        guard let i = b.image else {
            let q = NSAlert()
            q.messageText = T("У этого рисунка фон убирать не нужно")
            q.informativeText = T("Это векторный рисунок. Обычно фона у него нет: он прозрачный сам по себе.")
            q.beginSheetModal(for: win)
            return
        }
        let ext = (a.part as NSString).pathExtension.lowercased(), s = sheet, id = a.id
        BGWindow.open(i, over: win) { [weak self] r in
            guard let e = self, let d = r.png() else { return }
            if let x = PicStore.first(b) { PicStore.saveFirst(x.0, x.1, for: Blob(d)) } else if let x = try? b.bytes() { PicStore.saveFirst(x, ext, for: Blob(d)) }
            e.rewrite("Удаление фона", s, id, image: (d, "png"))
        }
    }
    var canRevertPicture: Bool {
        guard let a = pictureArt else { return false }
        return !a.cut.isEmpty || a.clear > 0.4 || book.pack.blob(a.part).flatMap { PicStore.first($0) } != nil
    }
    func revertPicture() {
        guard let a = pictureArt, let b = book.pack.blob(a.part), let f = frame(a) else { return }
        let first = PicStore.first(b), i = first.flatMap { Editor.bitmap(Blob(raw: $0.0, method: 0, crc: 0, size: $0.0.count)) } ?? Editor.bitmap(b)
        rewrite("Исходный рисунок", sheet, a.id, image: first, to: shaped(f, i)) { n in PicCut().write(n); setClear(n, 0) }
    }
    /// Ширина остаётся, высота берётся по пропорциям картинки
    private func shaped(_ f: Frame, _ i: CGImage?) -> Frame { i.map { Editor.sized(f, f.w, f.w * Double($0.height) / Double(max(1, $0.width))) } ?? f }

    /// Excel понимает не всё, что открывает Mac: остальное переводится в PNG
    static func prepare(_ d: Data, _ ext0: String) -> (Data, String)? {
        let ext = ext0.lowercased() == "jpg" ? "jpeg" : ext0.lowercased()
        guard let i = NSImage(data: d), i.size.width > 0, i.size.height > 0 else { return nil }
        if ["png", "jpeg", "gif", "tiff", "tif", "bmp"].contains(ext) { return (d, ext) }
        guard let t = i.tiffRepresentation, let r = NSBitmapImageRep(data: t)?.representation(using: .png, properties: [:]) else { return nil }
        return (r, "png")
    }
    func replacePicture() {
        guard let a = pictureArt, let w = grid?.window else { return }
        let p = NSOpenPanel(), s = sheet, id = a.id
        p.allowedContentTypes = [.image]
        p.beginSheetModal(for: w) { [weak self] r in
            guard let e = self, r == .OK, let u = p.url, let x = s.d.arts.first(where: { $0.id == id }), let f = e.frame(x) else { return }
            guard let d = try? Data(contentsOf: u), let q = Editor.prepare(d, u.pathExtension) else { e.note = T("Это не картинка"); NSSound.beep(); return }
            e.rewrite("Заменить рисунок", s, id, image: q, to: e.shaped(f, Editor.bitmap(Blob(raw: q.0, method: 0, crc: 0, size: q.0.count)))) { n in PicCut().write(n); e.setClear(n, 0) }
        }
    }
}

// MARK: - Обрезка в окне

struct CropHost: NSViewRepresentable {
    @ObservedObject var m: AdjustModel
    init(m: AdjustModel) { self.m = m }
    func makeNSView(context: Context) -> CropView { CropView(m) }
    func updateNSView(_ v: CropView, context: Context) { v.needsDisplay = true }
}

final class CropView: NSView {
    private let m: AdjustModel
    init(_ m: AdjustModel) { self.m = m; super.init(frame: .zero) }
    required init?(coder: NSCoder) { fatalError() }
    override var isFlipped: Bool { true }

    private var area: NSRect {
        guard let i = m.preview else { return .zero }
        let w = CGFloat(i.width), h = CGFloat(i.height), k = max(0.001, min((bounds.width - 56) / w, (bounds.height - 56) / h))
        return NSRect(x: bounds.midX - w * k / 2, y: bounds.midY - h * k / 2, width: w * k, height: h * k)
    }
    private var box: NSRect { let a = area; return m.cut.rect(a.size).offsetBy(dx: a.minX, dy: a.minY) }
    private static let signs: [(x: CGFloat, y: CGFloat)] = [(-1, -1), (0, -1), (1, -1), (1, 0), (1, 1), (0, 1), (-1, 1), (-1, 0)]

    override func draw(_ d: NSRect) {
        guard let i = m.preview, let cg = NSGraphicsContext.current?.cgContext else { return }
        let a = area, b = box
        NSImage(cgImage: i, size: a.size).draw(in: a, from: .zero, operation: .sourceOver, fraction: CGFloat(1 - m.clear / 100), respectFlipped: true, hints: nil)
        cg.setFillColor(NSColor.black.withAlphaComponent(0.55).cgColor)
        cg.addRect(a); cg.addRect(b); cg.fillPath(using: .evenOdd)
        cg.setStrokeColor(NSColor.white.withAlphaComponent(0.45).cgColor); cg.setLineWidth(0.75)
        for t in [CGFloat(1) / 3, CGFloat(2) / 3] {
            cg.move(to: CGPoint(x: b.minX + b.width * t, y: b.minY)); cg.addLine(to: CGPoint(x: b.minX + b.width * t, y: b.maxY))
            cg.move(to: CGPoint(x: b.minX, y: b.minY + b.height * t)); cg.addLine(to: CGPoint(x: b.maxX, y: b.minY + b.height * t))
        }
        cg.strokePath()
        cg.setStrokeColor(Tint.orangeNS.cgColor); cg.setLineWidth(1.5); cg.stroke(b)
        for s in CropView.signs {
            let c = CGRect(x: b.midX + s.x * b.width / 2 - 5.5, y: b.midY + s.y * b.height / 2 - 5.5, width: 11, height: 11)
            cg.setFillColor(NSColor.white.cgColor); cg.fillEllipse(in: c); cg.strokeEllipse(in: c.insetBy(dx: 0.75, dy: 0.75))
        }
    }
    private func handle(_ p: NSPoint) -> Int? {
        let b = box
        for i in [0, 2, 4, 6, 1, 3, 5, 7] {
            let s = CropView.signs[i], x = b.midX + s.x * b.width / 2, y = b.midY + s.y * b.height / 2
            if abs(p.x - x) <= 10, abs(p.y - y) <= 10 { return i }
        }
        return b.contains(p) ? 8 : nil
    }
    override func mouseDown(with ev: NSEvent) {
        let start = convert(ev.locationInWindow, from: nil), a = area, r = box
        guard let h = handle(start), let w = window, a.width > 1, a.height > 1 else { return }
        while let x = w.nextEvent(matching: [.leftMouseDragged, .leftMouseUp]) {
            if x.type == .leftMouseUp { break }
            let p = convert(x.locationInWindow, from: nil), dx = p.x - start.x, dy = p.y - start.y
            var n = r
            if h == 8 {
                n.origin.x = min(max(r.minX + dx, a.minX), a.maxX - r.width); n.origin.y = min(max(r.minY + dy, a.minY), a.maxY - r.height)
            } else { n = pull(r, a, CropView.signs[h], dx, dy) }
            m.cut = PicCut(l: Double((n.minX - a.minX) / a.width), t: Double((n.minY - a.minY) / a.height), r: Double((a.maxX - n.maxX) / a.width), b: Double((a.maxY - n.maxY) / a.height))
            display()
        }
    }
    private func pull(_ r: NSRect, _ a: NSRect, _ s: (x: CGFloat, y: CGFloat), _ dx: CGFloat, _ dy: CGFloat) -> NSRect {
        let least: CGFloat = 16
        var x0 = r.minX, x1 = r.maxX, y0 = r.minY, y1 = r.maxY
        if s.x < 0 { x0 = min(max(a.minX, r.minX + dx), r.maxX - least) }
        if s.x > 0 { x1 = max(min(a.maxX, r.maxX + dx), r.minX + least) }
        if s.y < 0 { y0 = min(max(a.minY, r.minY + dy), r.maxY - least) }
        if s.y > 0 { y1 = max(min(a.maxY, r.maxY + dy), r.minY + least) }
        guard let q = m.ratio else { return NSRect(x: x0, y: y0, width: x1 - x0, height: y1 - y0) }
        // Пропорции заданы: ведёт та сторона, которую тянут, вторая подстраивается и не выходит за рисунок
        let k = CGFloat(q)
        var w = s.x == 0 ? (y1 - y0) * k : x1 - x0
        if s.x != 0, s.y != 0 { w = max(w, (y1 - y0) * k) }
        let roomW = s.x < 0 ? r.maxX - a.minX : (s.x > 0 ? a.maxX - r.minX : 2 * min(r.midX - a.minX, a.maxX - r.midX))
        let roomH = s.y < 0 ? r.maxY - a.minY : (s.y > 0 ? a.maxY - r.minY : 2 * min(r.midY - a.minY, a.maxY - r.midY))
        w = min(w, roomW, roomH * k)
        let h = w / k
        return NSRect(x: s.x < 0 ? r.maxX - w : (s.x > 0 ? r.minX : r.midX - w / 2), y: s.y < 0 ? r.maxY - h : (s.y > 0 ? r.minY : r.midY - h / 2), width: w, height: h)
    }
}
