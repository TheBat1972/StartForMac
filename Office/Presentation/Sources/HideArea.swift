// «Скрыть место»: мозаика, размытие или закраска на выбранных участках рисунка — лица, номера машин, экраны.
// Скрытое запекается в картинку: получатель презентации восстановить его не может. Исходник остаётся только на этом Mac.
import AppKit
import SwiftUI
import CoreImage
import Vision

struct HideSpec: Codable, Equatable {
    enum Kind: String, Codable { case mosaic, blur, fill }
    struct Area: Codable, Equatable { var x: Double, y: Double, w: Double, h: Double, oval: Bool }   // доли картинки, y сверху
    var kind = Kind.mosaic
    var strength = 55.0
    var areas: [Area] = []

    private static let ci = CIContext(options: nil)

    func render(_ g: CGImage) -> CGImage? {
        let w = g.width, h = g.height
        guard let c = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        let full = CGRect(x: 0, y: 0, width: w, height: h)
        c.draw(g, in: full)
        let src = CIImage(cgImage: g)
        for a in areas {
            let r = CGRect(x: a.x * Double(w), y: (1 - a.y - a.h) * Double(h), width: a.w * Double(w), height: a.h * Double(h)).integral.intersection(full)
            guard r.width > 1, r.height > 1 else { continue }
            c.saveGState()
            if a.oval { c.addEllipse(in: r) } else { c.addRect(r) }
            c.clip()
            let side = Double(max(r.width, r.height))
            if kind == .fill { c.setFillColor(CGColor(gray: 0.12, alpha: 1)); c.fill(r) } else {
                // Сила считается от размера участка: крупное лицо и мелкий номер скрываются одинаково надёжно
                var e = src.clampedToExtent()
                if kind == .mosaic {
                    let blocks: Double = 14 - strength / 10
                    e = e.applyingFilter("CIPixellate", parameters: ["inputScale": max(3, side / blocks), "inputCenter": CIVector(x: r.midX, y: r.midY)])
                } else {
                    let radius: Double = side * (0.05 + strength / 500)
                    e = e.applyingFilter("CIGaussianBlur", parameters: ["inputRadius": max(3, radius)])
                }
                if let i = HideSpec.ci.createCGImage(e, from: r, format: .RGBA8, colorSpace: CGColorSpace(name: CGColorSpace.sRGB)!) { c.draw(i, in: r) }
            }
            c.restoreGState()
        }
        return c.makeImage()
    }

    enum Find { case faces, text }
    static func find(_ g: CGImage, _ what: Find) -> [Area] {
        let handler = VNImageRequestHandler(cgImage: g, options: [:])
        var boxes: [CGRect] = []
        switch what {
        case .faces:
            let r = VNDetectFaceRectanglesRequest()
            try? handler.perform([r])
            boxes = (r.results ?? []).map { $0.boundingBox.insetBy(dx: -$0.boundingBox.width * 0.12, dy: -$0.boundingBox.height * 0.18) }
        case .text:
            let r = VNRecognizeTextRequest()
            r.recognitionLevel = .accurate; r.usesLanguageCorrection = false; r.minimumTextHeight = 0.008
            try? handler.perform([r])
            boxes = (r.results ?? []).map { $0.boundingBox.insetBy(dx: -0.004, dy: -0.004) }
        }
        return boxes.map { b in
            let q = b.intersection(CGRect(x: 0, y: 0, width: 1, height: 1))
            return Area(x: Double(q.minX), y: Double(1 - q.maxY), w: Double(q.width), h: Double(q.height), oval: what == .faces)
        }
    }
}

/// Участки и исходник рисунка: чтобы открыть окно снова и подвинуть рамки
enum HideStore {
    private static var folder: URL { Backup.folder.deletingLastPathComponent().appendingPathComponent("Hide", isDirectory: true) }
    private static func key(_ b: Blob) -> String { "\(b.crc)-\(b.size)" }
    static func save(_ s: HideSpec, _ base: Data, _ ext: String, for b: Blob) {
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try? base.write(to: folder.appendingPathComponent(key(b) + ".base." + ext), options: .atomic)
        try? JSONEncoder().encode(s).write(to: folder.appendingPathComponent(key(b) + ".json"), options: .atomic)
    }
    static func load(_ b: Blob) -> (HideSpec, Data, String)? {
        guard let j = try? Data(contentsOf: folder.appendingPathComponent(key(b) + ".json")), let s = try? JSONDecoder().decode(HideSpec.self, from: j),
              let u = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil))?.first(where: { $0.lastPathComponent.hasPrefix(key(b) + ".base.") }),
              let d = try? Data(contentsOf: u) else { return nil }
        return (s, d, u.pathExtension)
    }
}

extension Editor {
    func hideAreas() {
        commit()
        guard let p = part, selection.count == 1, let i = selection.first, let n = spTree?.kids[i], let f = pictureFile(n), let win = canvas?.window else { return }
        var spec = HideSpec(), data: Data, ext: String
        if let s = HideStore.load(f.blob) { spec = s.0; data = s.1; ext = s.2 }
        else if let d = try? f.blob.bytes() { data = d; ext = (f.name as NSString).pathExtension.lowercased() } else { return }
        guard let img = Editor.bitmap(Blob(raw: data, method: 0, crc: 0, size: data.count)) else { NSSound.beep(); return }
        let before = spec
        HideWindow.open(img, spec, over: win) { [weak self] s in
            guard let e = self, s != before else { return }
            if s.areas.isEmpty { e.setPictureData("Скрыть место", p, i, data, ext); return }
            guard let r = s.render(img), let out = r.packed(alpha: img.hasAlpha) else { return }
            HideStore.save(s, data, ext, for: Blob(out.0))
            e.setPictureData("Скрыть место", p, i, out.0, out.1)
        }
    }
}

final class HideModel: ObservableObject {
    @Published var s: HideSpec { didSet { if oldValue != s { refresh() } } }
    @Published var preview: CGImage?
    @Published var chosen: Int?
    @Published var oval = false
    @Published var busy = false
    @Published var message: String?
    let full: CGImage
    private let small: CGImage?
    private var running = false, again = false
    private let queue = DispatchQueue(label: "hide", qos: .userInitiated)

    init(_ i: CGImage, _ s: HideSpec) {
        full = i; self.s = s
        small = Raster(i, maxSide: 1500).flatMap { Raster.image($0.px, $0.w, $0.h) }
        preview = small
    }
    func refresh() {
        guard let g = small else { return }
        if running { again = true; return }
        running = true
        let q = s
        queue.async {
            let i = q.render(g)
            DispatchQueue.main.async {
                self.preview = i ?? self.preview
                self.running = false
                if self.again { self.again = false; self.refresh() }
            }
        }
    }
    func find(_ w: HideSpec.Find) {
        busy = true; message = nil
        let g = full
        queue.async {
            let found = HideSpec.find(g, w)
            DispatchQueue.main.async {
                self.busy = false
                // Уже закрытые места второй раз не добавляются
                let new = found.filter { a in !self.s.areas.contains { b in abs(a.x - b.x) < 0.01 && abs(a.y - b.y) < 0.01 } }
                self.s.areas += new
                self.message = found.isEmpty ? T("Ничего не нашлось. Обведите нужное место мышью.") : Tf("Найдено: %@. Проверьте, всё ли закрыто: мелкое и повёрнутое может быть пропущено.", String(found.count))
            }
        }
    }
}

enum HideWindow {
    static func open(_ i: CGImage, _ s: HideSpec, over win: NSWindow, _ done: @escaping (HideSpec) -> Void) {
        let m = HideModel(i, s)
        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1000, height: 660), styleMask: [.titled], backing: .buffered, defer: false)
        w.isReleasedWhenClosed = false
        func close() { win.endSheet(w); DispatchQueue.main.async { w.contentView = nil } }
        w.contentView = NSHostingView(rootView: HideView(m: m, cancel: { close() }, done: { let r = m.s; close(); done(r) }))
        win.beginSheet(w)
        m.refresh()
    }
}

struct HideView: View {
    @ObservedObject var m: HideModel
    let cancel: () -> Void, done: () -> Void

    private func find(_ icon: String, _ title: String, _ what: HideSpec.Find) -> some View {
        Button { m.find(what) } label: {
            HStack(spacing: 8) { Sym(icon).font(.system(size: 14, weight: .medium)).foregroundColor(Tint.violet).frame(width: 24); Text(T(title)).font(.system(size: 12)); Spacer() }.padding(.horizontal, 8).frame(height: 30)
                .background(RoundedRectangle(cornerRadius: 7).fill(Tint.violet.opacity(0.10)))
        }.buttonStyle(RibbonButton(tint: Tint.violet)).disabled(m.busy)
    }
    private func title(_ s: String) -> some View { Text(T(s)).font(.system(size: 11, weight: .semibold)).foregroundColor(.secondary) }

    var body: some View {
        HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 10) {
                Text(T("Скрыть место")).font(.system(size: 15, weight: .bold))
                Text(T("Обведите мышью лицо, номер или экран")).font(.system(size: 11.5)).foregroundColor(.secondary)
                title("Чем закрыть")
                HStack(spacing: 2) {
                    Big(icon: "mosaic.fill", title: T("Мозаика"), tint: Tint.orange, on: m.s.kind == .mosaic) { m.s.kind = .mosaic }
                    Big(icon: "drop.fill", title: T("Размытие"), tint: Tint.blue, on: m.s.kind == .blur) { m.s.kind = .blur }
                    Big(icon: "rectangle.fill", title: T("Закрасить"), tint: Tint.gray, on: m.s.kind == .fill) { m.s.kind = .fill }
                }
                if m.s.kind != .fill { VStack(alignment: .leading, spacing: 1) { Text(T("Сила")).font(.system(size: 11)); Slider(value: $m.s.strength, in: 10...100).controlSize(.small) } }
                title("Форма нового участка")
                HStack(spacing: 4) {
                    Small(icon: "rectangle", help: T("Прямоугольник"), on: !m.oval, text: T("Прямоугольник"), tint: Tint.green) { m.oval = false }
                    Small(icon: "oval", help: T("Овал"), on: m.oval, text: T("Овал"), tint: Tint.green) { m.oval = true }
                }
                title("Найти самому")
                find("face.dashed", "Лица", .faces)
                find("text.viewfinder", "Номера и надписи", .text)
                if let t = m.message {
                    HStack(alignment: .top, spacing: 6) { Sym("info.circle.fill").foregroundColor(Tint.orange); Text(t).font(.system(size: 11)).fixedSize(horizontal: false, vertical: true) }
                        .padding(8).background(RoundedRectangle(cornerRadius: 7).fill(Tint.orange.opacity(0.12)))
                }
                Spacer()
                HStack {
                    Button { if let i = m.chosen, i < m.s.areas.count { m.chosen = nil; m.s.areas.remove(at: i) } } label: { Label(T("Убрать участок"), systemImage: "trash") }.disabled(m.chosen == nil)
                    Button(T("Убрать все")) { m.chosen = nil; m.s.areas = [] }.disabled(m.s.areas.isEmpty)
                }.controlSize(.small)
            }.padding(16).frame(width: 262).background(Theme.side)
            VStack(spacing: 0) {
                ZStack {
                    HideCanvasHost(m: m)
                    if m.busy { ProgressView().padding(18).background(RoundedRectangle(cornerRadius: 10).fill(Theme.bar)) }
                }
                Rectangle().fill(Theme.line).frame(height: 1)
                HStack(spacing: 8) {
                    Sym("lock.shield.fill").foregroundColor(Tint.green)
                    Text(T("В презентацию попадёт только закрытый вариант, исходник останется на этом Mac")).font(.system(size: 11)).foregroundColor(.secondary)
                    Spacer()
                    Button(T("Отмена"), action: cancel).keyboardShortcut(.cancelAction)
                    Button(T("Готово"), action: done).keyboardShortcut(.defaultAction).disabled(m.busy)
                }.padding(12).background(Theme.bar)
            }
        }.frame(width: 1000, height: 660).accentColor(Tint.orange)
    }
}

struct HideCanvasHost: NSViewRepresentable {
    @ObservedObject var m: HideModel
    func makeNSView(context: Context) -> HideCanvas { HideCanvas(m) }
    func updateNSView(_ v: HideCanvas, context: Context) { v.needsDisplay = true }
}

final class HideCanvas: NSView {
    private let m: HideModel
    private enum Drag { case none, create, move, corner(Int) }
    private var drag = Drag.none
    private var start = CGPoint.zero, origin = HideSpec.Area(x: 0, y: 0, w: 0, h: 0, oval: false)

    init(_ m: HideModel) { self.m = m; super.init(frame: .zero) }
    required init?(coder: NSCoder) { fatalError() }
    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }

    private var area: NSRect {
        let w = CGFloat(m.full.width), h = CGFloat(m.full.height)
        let kx: CGFloat = (bounds.width - 40) / w, ky: CGFloat = (bounds.height - 40) / h
        let k: CGFloat = max(0.001, min(kx, ky, 4))
        return NSRect(x: bounds.midX - w * k / 2, y: bounds.midY - h * k / 2, width: w * k, height: h * k)
    }
    private func rect(_ a: HideSpec.Area) -> NSRect {
        let r = area
        return NSRect(x: r.minX + CGFloat(a.x) * r.width, y: r.minY + CGFloat(a.y) * r.height, width: CGFloat(a.w) * r.width, height: CGFloat(a.h) * r.height)
    }
    private func corners(_ q: NSRect) -> [NSPoint] { [NSPoint(x: q.minX, y: q.minY), NSPoint(x: q.maxX, y: q.minY), NSPoint(x: q.maxX, y: q.maxY), NSPoint(x: q.minX, y: q.maxY)] }

    override func draw(_ d: NSRect) {
        guard let cg = NSGraphicsContext.current?.cgContext else { return }
        cg.setFillColor(NSColor.windowBackgroundColor.cgColor); cg.fill(bounds)
        let r = area
        if let i = m.preview {
            cg.saveGState()
            cg.interpolationQuality = .high
            cg.translateBy(x: r.minX, y: r.maxY); cg.scaleBy(x: 1, y: -1)
            cg.draw(i, in: CGRect(origin: .zero, size: r.size))
            cg.restoreGState()
        }
        for (n, a) in m.s.areas.enumerated() {
            let q = rect(a), on = m.chosen == n
            for (c, w) in [(NSColor.white, on ? 4.0 : 2.5), (on ? Tint.orangeNS : NSColor(white: 0.2, alpha: 1), on ? 2.0 : 1.0)] {
                cg.setStrokeColor(c.cgColor); cg.setLineWidth(CGFloat(w))
                if a.oval { cg.strokeEllipse(in: q) } else { cg.stroke(q) }
            }
            if on {
                for p in corners(q) {
                    let o = CGRect(x: p.x - 5, y: p.y - 5, width: 10, height: 10)
                    cg.setFillColor(NSColor.white.cgColor); cg.fillEllipse(in: o)
                    cg.setStrokeColor(Tint.orangeNS.cgColor); cg.setLineWidth(1.5); cg.strokeEllipse(in: o)
                }
            }
        }
    }

    private func unit(_ e: NSEvent) -> CGPoint {
        let p = convert(e.locationInWindow, from: nil), r = area
        return CGPoint(x: min(max((p.x - r.minX) / r.width, 0), 1), y: min(max((p.y - r.minY) / r.height, 0), 1))
    }

    override func mouseDown(with e: NSEvent) {
        window?.makeFirstResponder(self)
        let p = convert(e.locationInWindow, from: nil)
        start = unit(e)
        if let i = m.chosen, i < m.s.areas.count, let c = corners(rect(m.s.areas[i])).firstIndex(where: { hypot($0.x - p.x, $0.y - p.y) < 10 }) {
            origin = m.s.areas[i]; drag = .corner(c); return
        }
        if let i = m.s.areas.indices.reversed().first(where: { rect(m.s.areas[$0]).contains(p) }) {
            m.chosen = i; origin = m.s.areas[i]; drag = .move; return
        }
        m.chosen = nil
        drag = area.contains(p) ? .create : .none
    }

    override func mouseDragged(with e: NSEvent) {
        let u = unit(e)
        let dx = Double(u.x - start.x), dy = Double(u.y - start.y)
        func box(_ a: CGPoint, _ b: CGPoint, _ oval: Bool) -> HideSpec.Area {
            .init(x: Double(min(a.x, b.x)), y: Double(min(a.y, b.y)), w: Double(abs(a.x - b.x)), h: Double(abs(a.y - b.y)), oval: oval)
        }
        switch drag {
        case .create:
            let a = box(start, u, m.oval)
            if m.chosen == nil {
                guard a.w > 0.004 || a.h > 0.004 else { return }
                m.s.areas.append(a); m.chosen = m.s.areas.count - 1
            } else if let i = m.chosen { m.s.areas[i] = a }
        case .move:
            guard let i = m.chosen else { return }
            var a = origin
            a.x = min(max(origin.x + dx, 0), 1 - origin.w); a.y = min(max(origin.y + dy, 0), 1 - origin.h)
            m.s.areas[i] = a
        case .corner(let c):
            guard let i = m.chosen else { return }
            let o = origin, l = o.x, t = o.y, r = o.x + o.w, b = o.y + o.h
            let fixed = [CGPoint(x: r, y: b), CGPoint(x: l, y: b), CGPoint(x: l, y: t), CGPoint(x: r, y: t)][c]
            m.s.areas[i] = box(fixed, u, o.oval)
        case .none: break
        }
    }

    override func mouseUp(with e: NSEvent) {
        if case .create = drag, let i = m.chosen, i < m.s.areas.count, m.s.areas[i].w < 0.004 || m.s.areas[i].h < 0.004 { m.chosen = nil; m.s.areas.remove(at: i) }
        drag = .none
    }
    override func keyDown(with e: NSEvent) {
        if [51, 117].contains(e.keyCode), let i = m.chosen, i < m.s.areas.count { m.chosen = nil; m.s.areas.remove(at: i) } else { super.keyDown(with: e) }
    }
    override func resetCursorRects() { addCursorRect(area, cursor: .crosshair) }
}
