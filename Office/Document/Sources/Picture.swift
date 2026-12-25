// Правка рисунка, где бы он ни стоял: размер, обрезка, поворот, коррекция, замена.
// Обрезка и прозрачность записываются свойствами, которые понимает Word, остальное — готовой картинкой.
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

extension Editor {
    private struct Source { let params: Adjust, data: Data, ext: String, image: CGImage, current: Blob, bytes: Data, name: String }

    /// Выбранный рисунок: на листе или в строке
    var pictureBox: OBox? { if let s = spot { return s.box.picture != nil || s.box.chart ? OBox(s.box.node) : nil }; return sel.length == 1 ? (store.at(.dxObj, sel.location) as OBox?).flatMap { $0.picture != nil || $0.chart ? $0 : nil } : nil }
    private func file(_ o: OBox) -> (name: String, blob: Blob)? {
        guard let r = book.pack.rel(now.part, o.picture?.rAttr("embed")), !r.external, let b = book.pack.blob(r.target) else { return nil }
        return (name: r.target, blob: b)
    }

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
        guard let o = pictureBox, let f = file(o), let now = try? f.blob.bytes() else { return nil }
        if let s = PicStore.base(f.blob), let i = Editor.bitmap(Blob(raw: s.1, method: 0, crc: 0, size: s.1.count)) {
            return Source(params: s.0, data: s.1, ext: s.2, image: i, current: f.blob, bytes: now, name: f.name)
        }
        guard let i = Editor.bitmap(f.blob) else { return nil }
        return Source(params: Adjust(), data: now, ext: (f.name as NSString).pathExtension.lowercased(), image: i, current: f.blob, bytes: now, name: f.name)
    }

    // MARK: Запись

    /// Больше листа рисунок не бывает: пропорции сохраняются
    func fitted(_ w: Double, _ h: Double) -> (Double, Double) {
        let a = max(8, w), b = max(8, h), k = min(1, geo.w / a, (spot != nil ? geo.h : book.tall) / b)
        return (a * k, b * k)
    }
    /// Любая правка рисунка: меняется копия записи, на экране он рисуется заново
    func rewrite(_ name: String, _ f: (XNode) -> Void) {
        guard let node = aim.flatMap({ $0.box.table == nil ? $0.box.node : nil }) ?? pictureBox?.node else { return }
        if Place.isLocked(node), name != "Снять блокировку" { NSSound.beep(); return }
        if let s = aim {
            setFloat(name, s) { n, p in
                f(n)
                let q = Place.read(n)
                p.w = q.w; p.h = q.h; p.angle = q.angle; p.flipH = q.flipH; p.flipV = q.flipV; p.locked = q.locked
                if p.wrap == .shape { p.poly = contour(n) }
            }
            return
        }
        let n = node.copy()
        f(n)
        let r = NSRange(location: sel.location, length: 1), art = Art.object(n, book, now.part, 5000)
        change(r, name) { s in s.addAttributes([.dxObj: OBox(n), .attachment: art], range: r) }
        pane?.setSelectedRange(r)
        update()
    }
    private func size(_ n: XNode, _ w: Double, _ h: Double) {
        let z = fitted(w, h), cx = String(Int((z.0 * 12700).rounded())), cy = String(Int((z.1 * 12700).rounded()))
        n.walk { x in if x.local == "extent" || (x.local == "ext" && x["cx"] != nil) { x["cx"] = cx; x["cy"] = cy } }
    }
    private func image(_ n: XNode, _ d: Data, _ ext: String) {
        guard let b = n.descend("blip") else { return }
        if let r = book.pack.rel(now.part, b.rAttr("embed")) { book.pack.loosen(r.target) }
        let id = book.pack.addRel(now.part, kind: "image", target: book.pack.addImage(d, ext))
        b.attrs = b.attrs.map { $0.k.hasSuffix(":embed") ? (k: $0.k, v: id) : $0 }
        b.remove("extLst")
    }
    private func clear(_ n: XNode, _ v: Double) {
        guard let b = n.descend("blip") else { return }
        b.remove("alphaModFix")
        if v > 0.4 { b.insert(XNode("a:alphaModFix", [(k: "xmlns:a", v: "http://schemas.openxmlformats.org/drawingml/2006/main"), (k: "amt", v: String(Int(((100 - v) * 1000).rounded())))]), before: ["extLst"]) }
    }
    private func clearness(_ n: XNode) -> Double { 100 - (n.descend("blip")?.first("alphaModFix")?.dbl("amt") ?? 100000) / 1000 }

    var pictureSize: CGSize? { pictureBox.flatMap { Art.size($0.node) } }
    func resizePicture(_ w: Double, _ h: Double) {
        if let s = mathSpot {
            let a = w / max(1, Double(s.rect.width)), b = h / max(1, Double(s.rect.height))
            scaleMath(abs(a - 1) >= abs(b - 1) ? a : b, nil)
            return
        }
        rewrite("Размер рисунка") { n in size(n, w, h) }
    }

    // MARK: Правка

    func adjustPicture(crop: Bool = false) {
        if hasChart { DispatchQueue.main.async { [weak self] in self?.editChart() }; return }
        guard !state.pic.locked, let s = source(), let o = pictureBox, let win = pane?.window else { NSSound.beep(); return }
        let theme = ["bg1", "tx1", "tx2", "accent1", "accent2", "accent3", "accent4", "accent5", "accent6"].map { book.themeColor($0).hex }
        let m = AdjustModel(s.image, s.params, clear: clearness(o.node), cut: PicCut.read(o.node), theme: theme)
        AdjustWindow.open(m, crop: crop, over: win) { [weak self] m, done in self?.apply("Коррекция рисунка", s, m.a, m.clear, m.cut, done) }
    }
    func turnPicture(_ d: Int) { turnInline { a, h, v in (a + Double(d) * 90, h, v) } }
    /// Отражается то, что видно: у повёрнутого рисунка наклон меняется на обратный
    func flipPicture(across: Bool) { turnInline { a, h, v in (360 - a, across ? !h : h, across ? v : !v) } }
    /// Поворот и отражение — свойства рисунка: сама картинка не портится
    func turnInline(_ f: (Double, Bool, Bool) -> (Double, Bool, Bool)) {
        rewrite("Поворот рисунка") { n in
            guard let x = n.descend("xfrm") else { return }
            let z = f((x.dbl("rot") ?? 0) / 60000, x.flag("flipH") == true, x.flag("flipV") == true)
            Place.turn(n, z.0, z.1, z.2)
        }
    }
    private func apply(_ name: String, _ s: Source, _ a: Adjust, _ v: Double, _ cut: PicCut, _ done: @escaping () -> Void) {
        let place = sel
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
                guard let e = self else { return }
                e.pane?.setSelectedRange(place)
                guard let o = e.pictureBox, e.file(o)?.blob === s.current else { return }
                let was = PicCut.read(o.node)
                if out == nil, cut == was, abs(v - e.clearness(o.node)) < 0.4 { return }
                e.rewrite(name) { n in
                    if let f = out { e.image(n, f.0, f.1) }
                    if let z = Art.size(n) {
                        // Масштаб прежний: меняется только то, сколько рисунка видно
                        var w = Double(z.width) / was.wide, h = Double(z.height) / was.high
                        if (a.turn - s.params.turn) % 2 != 0 { swap(&w, &h) }
                        e.size(n, w * cut.wide, h * cut.high)
                    }
                    cut.write(n)
                    e.clear(n, v)
                }
            }
        }
    }
    func removePictureBackground() {
        guard !state.pic.locked, let o = pictureBox, let f = file(o), let win = pane?.window else { NSSound.beep(); return }
        guard let i = f.blob.image else {
            let a = NSAlert()
            a.messageText = T("У этого рисунка фон убирать не нужно")
            a.informativeText = T("Это векторный рисунок. Обычно фона у него нет: он прозрачный сам по себе.")
            a.beginSheetModal(for: win)
            return
        }
        let ext = (f.name as NSString).pathExtension.lowercased(), place = sel
        BGWindow.open(i, over: win) { [weak self] r in
            guard let e = self, let d = r.png() else { return }
            if let x = PicStore.first(f.blob) { PicStore.saveFirst(x.0, x.1, for: Blob(d)) } else if let x = try? f.blob.bytes() { PicStore.saveFirst(x, ext, for: Blob(d)) }
            e.pane?.setSelectedRange(place)
            e.rewrite("Удаление фона") { n in e.image(n, d, "png") }
        }
    }
    var canRevertPicture: Bool {
        guard let o = pictureBox else { return false }
        return !PicCut.read(o.node).isEmpty || clearness(o.node) > 0.4 || file(o).flatMap { PicStore.first($0.blob) } != nil
    }
    func revertPicture() {
        guard let o = pictureBox, let f = file(o) else { return }
        let first = PicStore.first(f.blob)
        rewrite("Исходный рисунок") { n in
            if let x = first { image(n, x.0, x.1) }
            PicCut().write(n); clear(n, 0)
            shape(n, first.flatMap { Editor.bitmap(Blob(raw: $0.0, method: 0, crc: 0, size: $0.0.count)) } ?? Editor.bitmap(f.blob))
        }
    }
    /// Ширина остаётся, высота берётся по пропорциям картинки
    private func shape(_ n: XNode, _ i: CGImage?) {
        guard let g = i, let z = Art.size(n), g.width > 0 else { return }
        size(n, Double(z.width), Double(z.width) * Double(g.height) / Double(g.width))
    }
    func replacePicture() {
        let p = NSOpenPanel()
        p.allowedContentTypes = [.image]
        guard p.runModal() == .OK, let u = p.url else { return }
        guard let d = try? Data(contentsOf: u), let (data, ext, _) = Editor.prepare(d, u.pathExtension) else { NSSound.beep(); return }
        rewrite("Замена рисунка") { n in
            image(n, data, ext)
            PicCut().write(n)
            shape(n, Editor.bitmap(Blob(raw: data, method: 0, crc: 0, size: data.count)))
        }
    }

    // MARK: Рамка на листе

    /// Где в тексте стоит рисунок из строки
    func pictureSpot() -> (view: NSTextView, rect: NSRect, image: NSImage?)? {
        guard picked == nil, pictureBox != nil, let l = pane?.layoutManager as? PageLayout, let v = l.view(sel.location), let a: NSTextAttachment = store.at(.attachment, sel.location) else { return nil }
        let g = l.glyphIndexForCharacter(at: sel.location), line = l.lineFragmentRect(forGlyphAt: g, effectiveRange: nil), p = l.location(forGlyphAt: g), z = a.bounds.size
        return (view: v, rect: NSRect(x: line.minX + p.x, y: line.minY + p.y - z.height - a.bounds.minY, width: z.width, height: z.height), image: a.image)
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
