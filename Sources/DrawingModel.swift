import AppKit
import SwiftUI
import UniformTypeIdentifiers
import ImageIO

// «Рисунок»: растровый редактор в духе Paint из Windows. Здесь модель: холст (CGContext), инструменты, выделение, отмена, файлы.
// Координаты холста — в пикселях изображения, начало слева сверху (контекст перевёрнут), поэтому строка памяти y совпадает с y на экране.

/// Рисует картинку в перевёрнутом контексте так, чтобы она стояла прямо
func dDrawImage(_ c: CGContext, _ img: CGImage, _ r: CGRect) {
    c.saveGState()
    c.translateBy(x: r.minX, y: r.maxY)
    c.scaleBy(x: 1, y: -1)
    c.draw(img, in: CGRect(x: 0, y: 0, width: r.width, height: r.height))
    c.restoreGState()
}

enum DTool: String { case select, hand, pencil, fill, text, eraser, picker, magnifier, brush, shape }

enum DBrush: String, CaseIterable {
    case round, calligraphy, spray, marker
    var title: String {
        switch self {
        case .round: return T("Кисть")
        case .calligraphy: return T("Каллиграфия")
        case .spray: return T("Распылитель")
        case .marker: return T("Маркер")
        }
    }
    var symbol: String {
        switch self {
        case .round: return "paintbrush"
        case .calligraphy: return "pencil.line"
        case .spray: return "circle.dotted"
        case .marker: return "highlighter"
        }
    }
}

enum DShape: String, CaseIterable {
    case line, arrow, oval, rect, roundRect, triangle, diamond, pentagon, hexagon, star
    var title: String {
        switch self {
        case .line: return T("Линия")
        case .arrow: return T("Стрелка")
        case .oval: return T("Овал")
        case .rect: return T("Прямоугольник")
        case .roundRect: return T("Скруглённый прямоугольник")
        case .triangle: return T("Треугольник")
        case .diamond: return T("Ромб")
        case .pentagon: return T("Пятиугольник")
        case .hexagon: return T("Шестиугольник")
        case .star: return T("Звезда")
        }
    }
    var isLine: Bool { self == .line || self == .arrow }

    private func ngon(_ n: Int, _ r: CGRect, start: CGFloat) -> [CGPoint] {
        (0..<n).map { i in
            let a = start + CGFloat(i) * 2 * .pi / CGFloat(n)
            return CGPoint(x: r.midX + r.width / 2 * cos(a), y: r.midY + r.height / 2 * sin(a))
        }
    }

    /// Контур фигуры по двум углам (для линии и стрелки — начало и конец); s — толщина, от неё зависит размер наконечника
    func path(a: CGPoint, b: CGPoint, size s: CGFloat) -> CGPath {
        let p = CGMutablePath()
        let r = CGRect(x: min(a.x, b.x), y: min(a.y, b.y), width: abs(a.x - b.x), height: abs(a.y - b.y))
        func poly(_ pts: [CGPoint]) {
            guard let f = pts.first else { return }
            p.move(to: f)
            for q in pts.dropFirst() { p.addLine(to: q) }
            p.closeSubpath()
        }
        switch self {
        case .line:
            p.move(to: a); p.addLine(to: b)
        case .arrow:
            p.move(to: a); p.addLine(to: b)
            let ang = atan2(b.y - a.y, b.x - a.x), len = max(8, s * 4)
            for d in [CGFloat.pi * 0.85, -CGFloat.pi * 0.85] {
                p.move(to: b)
                p.addLine(to: CGPoint(x: b.x + len * cos(ang + d), y: b.y + len * sin(ang + d)))
            }
        case .oval: p.addEllipse(in: r)
        case .rect: p.addRect(r)
        case .roundRect:
            let k = min(r.width, r.height) * 0.2
            p.addRoundedRect(in: r, cornerWidth: k, cornerHeight: k)
        case .triangle: poly([CGPoint(x: r.midX, y: r.minY), CGPoint(x: r.maxX, y: r.maxY), CGPoint(x: r.minX, y: r.maxY)])
        case .diamond: poly([CGPoint(x: r.midX, y: r.minY), CGPoint(x: r.maxX, y: r.midY), CGPoint(x: r.midX, y: r.maxY), CGPoint(x: r.minX, y: r.midY)])
        case .pentagon: poly(ngon(5, r, start: -.pi / 2))
        case .hexagon: poly(ngon(6, r, start: 0))
        case .star:
            poly((0..<10).map { i in
                let k: CGFloat = i % 2 == 0 ? 1 : 0.4
                let ang = -CGFloat.pi / 2 + CGFloat(i) * .pi / 5
                return CGPoint(x: r.midX + r.width / 2 * k * cos(ang), y: r.midY + r.height / 2 * k * sin(ang))
            })
        }
        return p
    }
}

/// Режим заливки фигуры
enum DFill: Int { case outline, both, solid }

/// Строка состояния меняется часто (указатель), поэтому живёт отдельно от остальных настроек
final class DStatus: ObservableObject {
    @Published var cursor: CGPoint?
    @Published var selSize: CGSize?
}

struct DSel {
    var rect: CGRect
    var image: CGImage?
}

enum DPalette {
    static func c(_ r: Int, _ g: Int, _ b: Int) -> NSColor { NSColor(srgbRed: CGFloat(r) / 255, green: CGFloat(g) / 255, blue: CGFloat(b) / 255, alpha: 1) }
    static let rows: [[NSColor]] = [
        [c(0, 0, 0), c(127, 127, 127), c(136, 0, 21), c(237, 28, 36), c(255, 127, 39), c(255, 242, 0), c(34, 177, 76), c(0, 162, 232), c(63, 72, 204), c(163, 73, 164)],
        [c(255, 255, 255), c(195, 195, 195), c(185, 122, 87), c(255, 174, 201), c(255, 201, 14), c(239, 228, 176), c(181, 230, 29), c(153, 217, 234), c(112, 146, 190), c(200, 191, 231)]
    ]
}

/// Текстовая надпись, остаётся редактируемой, пока не «запечена» в рисунок
struct DText: Codable, Equatable {
    var s: String
    var x: Double, y: Double
    var r: Double, g: Double, b: Double
    var font: String
    var size: Int
    var bold: Bool, italic: Bool
    var origin: CGPoint { CGPoint(x: x, y: y) }
    var color: NSColor { NSColor(srgbRed: r, green: g, blue: b, alpha: 1) }
    var nsFont: NSFont {
        var f = NSFont(name: font, size: CGFloat(size)) ?? NSFont.systemFont(ofSize: CGFloat(size))
        let fm = NSFontManager.shared
        if bold { f = fm.convert(f, toHaveTrait: .boldFontMask) }
        if italic { f = fm.convert(f, toHaveTrait: .italicFontMask) }
        return f
    }
    var attrs: [NSAttributedString.Key: Any] { [.font: nsFont, .foregroundColor: color] }
    var rect: CGRect {
        let sz = (s as NSString).size(withAttributes: attrs)
        return CGRect(x: x, y: y, width: max(8, sz.width), height: max(8, sz.height))
    }
}

struct DSnap { var img: CGImage; var texts: [DText] }

final class DModel: ObservableObject {
    static let shared = DModel()

    private(set) var ctx: CGContext
    var width: Int { ctx.width }
    var height: Int { ctx.height }
    var onChange: (() -> Void)?
    var onLayout: (() -> Void)?
    var onTitle: (() -> Void)?
    var finishText: (() -> Void)?
    var onTextStyle: (() -> Void)?
    var beginText: ((CGPoint, NSColor, Int?) -> Void)?
    let status = DStatus()

    @Published var tool: DTool = .pencil { didSet { if oldValue != tool { toolChanged(oldValue) } } }
    @Published var brush: DBrush = .round
    @Published var shape: DShape = .rect
    @Published var fillMode: DFill = .outline
    @Published var size: Int = 3
    @Published var color1: NSColor = DPalette.rows[0][0] { didSet { onTextStyle?() } }
    @Published var color2: NSColor = DPalette.rows[1][0]
    @Published var slot = 1
    @Published var zoom: CGFloat = 1 { didSet { onLayout?() } }
    @Published var fileURL: URL? { didSet { onTitle?() } }
    @Published var dirty = false { didSet { onTitle?() } }
    @Published var undoCount = 0
    @Published var redoCount = 0
    @Published var hasSel = false
    @Published var fontName = "Helvetica Neue" { didSet { onTextStyle?() } }
    @Published var fontSize = 24 { didSet { onTextStyle?() } }
    @Published var bold = false { didSet { onTextStyle?() } }
    @Published var italic = false { didSet { onTextStyle?() } }

    private var undoStack: [DSnap] = []
    private var redoStack: [DSnap] = []
    private(set) var texts: [DText] = []
    private(set) var sel: DSel? { didSet { hasSel = sel != nil; status.selSize = sel.map { $0.rect.size } } }
    private var cache: CGImage?

    private enum Mode { case none, stroke, shape, selNew, selMove }
    private var mode = Mode.none
    private var anchor = CGPoint.zero
    private var last = CGPoint.zero
    private var moveOffset = CGPoint.zero
    private var base: CGImage?
    private var markerPath = CGMutablePath()
    private var strokeColor = NSColor.black
    private var otherColor = NSColor.white
    private var flushWork: DispatchWorkItem?

    // MARK: холст

    static func makeCtx(_ w: Int, _ h: Int, fill: NSColor?) -> CGContext {
        let w = max(1, min(w, 16000)), h = max(1, min(h, 16000))
        let c = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                          space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        c.translateBy(x: 0, y: CGFloat(h))
        c.scaleBy(x: 1, y: -1)
        c.interpolationQuality = .high
        if let f = fill { c.setFillColor(f.cgColor); c.fill(CGRect(x: 0, y: 0, width: w, height: h)) }
        return c
    }

    private static var dir: URL {
        let u = ToolsManager.supportDir.appendingPathComponent("Drawing", isDirectory: true)
        try? FileManager.default.createDirectory(at: u, withIntermediateDirectories: true)
        return u
    }
    private static var stateFile: URL { dir.appendingPathComponent("current.png") }

    private init() {
        ctx = DModel.makeCtx(1280, 720, fill: .white)
        let d = UserDefaults.standard
        func col(_ k: String, _ def: NSColor) -> NSColor {
            let p = (d.string(forKey: k) ?? "").split(separator: ",").compactMap { Double($0) }
            return p.count == 3 ? NSColor(srgbRed: p[0], green: p[1], blue: p[2], alpha: 1) : def
        }
        tool = DTool(rawValue: d.string(forKey: "drawing.tool") ?? "") ?? .pencil
        if tool == .text || tool == .magnifier { tool = .pencil }
        brush = DBrush(rawValue: d.string(forKey: "drawing.brush") ?? "") ?? .round
        shape = DShape(rawValue: d.string(forKey: "drawing.shape") ?? "") ?? .rect
        fillMode = DFill(rawValue: d.integer(forKey: "drawing.fill")) ?? .outline
        if d.object(forKey: "drawing.size") != nil { size = max(1, d.integer(forKey: "drawing.size")) }
        color1 = col("drawing.color1", color1)
        color2 = col("drawing.color2", color2)
        if d.object(forKey: "drawing.zoom") != nil { zoom = CGFloat(min(8, max(0.125, d.double(forKey: "drawing.zoom")))) }
        fontName = d.string(forKey: "drawing.font") ?? fontName
        if d.object(forKey: "drawing.fontSize") != nil { fontSize = max(6, d.integer(forKey: "drawing.fontSize")) }
        bold = d.bool(forKey: "drawing.bold")
        italic = d.bool(forKey: "drawing.italic")
        if let src = CGImageSourceCreateWithURL(DModel.stateFile as CFURL, nil), let img = CGImageSourceCreateImageAtIndex(src, 0, nil) {
            let c = DModel.makeCtx(img.width, img.height, fill: .white)
            dDrawImage(c, img, CGRect(x: 0, y: 0, width: img.width, height: img.height))
            ctx = c
            if let p = d.string(forKey: "drawing.file"), !p.isEmpty { fileURL = URL(fileURLWithPath: p) }
            dirty = d.bool(forKey: "drawing.dirty")
            if let data = d.data(forKey: "drawing.texts"), let t = try? JSONDecoder().decode([DText].self, from: data) { texts = t }
        }
    }

    /// Сохраняет рисунок и настройки: при закрытии «Рисунок» продолжается с того же места
    func saveState(final: Bool = false) {
        flushWork?.cancel()
        if final { finishText?(); commitSelection() }
        let d = UserDefaults.standard
        func hex(_ c: NSColor) -> String {
            let s = c.usingColorSpace(.sRGB) ?? c
            return "\(s.redComponent),\(s.greenComponent),\(s.blueComponent)"
        }
        d.set(tool.rawValue, forKey: "drawing.tool"); d.set(brush.rawValue, forKey: "drawing.brush")
        d.set(shape.rawValue, forKey: "drawing.shape"); d.set(fillMode.rawValue, forKey: "drawing.fill")
        d.set(size, forKey: "drawing.size"); d.set(hex(color1), forKey: "drawing.color1"); d.set(hex(color2), forKey: "drawing.color2")
        d.set(Double(zoom), forKey: "drawing.zoom"); d.set(fontName, forKey: "drawing.font"); d.set(fontSize, forKey: "drawing.fontSize")
        d.set(bold, forKey: "drawing.bold"); d.set(italic, forKey: "drawing.italic")
        d.set(fileURL?.path ?? "", forKey: "drawing.file"); d.set(dirty, forKey: "drawing.dirty")
        d.set(try? JSONEncoder().encode(texts), forKey: "drawing.texts")
        if let img = currentImage(), let dest = CGImageDestinationCreateWithURL(DModel.stateFile as CFURL, UTType.png.identifier as CFString, 1, nil) {
            CGImageDestinationAddImage(dest, img, nil)
            CGImageDestinationFinalize(dest)
        }
    }

    private func scheduleSave() {
        flushWork?.cancel()
        let w = DispatchWorkItem { [weak self] in self?.saveState() }
        flushWork = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 2, execute: w)
    }

    func currentImage() -> CGImage? {
        if cache == nil { cache = ctx.makeImage() }
        return cache
    }

    /// Содержимое изменилось: перерисовать, пометить, отложенно сохранить
    private func changed() {
        cache = nil
        if !dirty { dirty = true }
        onChange?()
        scheduleSave()
    }

    private func layoutChanged() {
        cache = nil
        onLayout?()
        onChange?()
    }

    var title: String {
        T("Рисунок") + " — " + (fileURL?.lastPathComponent ?? T("Без имени")) + (dirty ? " •" : "")
    }

    // MARK: отмена

    private func pushUndo() {
        if let img = ctx.makeImage() {
            undoStack.append(DSnap(img: img, texts: texts))
            if undoStack.count > 40 { undoStack.removeFirst() }
        }
        redoStack.removeAll()
        undoCount = undoStack.count; redoCount = 0
    }

    private func restore(_ snap: DSnap) {
        let img = snap.img
        texts = snap.texts
        if img.width != ctx.width || img.height != ctx.height {
            ctx = DModel.makeCtx(img.width, img.height, fill: nil)
            dDrawImage(ctx, img, CGRect(x: 0, y: 0, width: img.width, height: img.height))
            layoutChanged()
        } else {
            ctx.saveGState()
            ctx.setBlendMode(.copy)
            dDrawImage(ctx, img, CGRect(x: 0, y: 0, width: img.width, height: img.height))
            ctx.restoreGState()
            cache = nil
            onChange?()
        }
    }

    func undo() {
        settleText()
        sel = nil
        guard let prev = undoStack.popLast(), let cur = ctx.makeImage() else { return }
        redoStack.append(DSnap(img: cur, texts: texts))
        restore(prev)
        undoCount = undoStack.count; redoCount = redoStack.count
        dirty = true; scheduleSave()
    }

    func redo() {
        settleText()
        sel = nil
        guard let next = redoStack.popLast(), let cur = ctx.makeImage() else { return }
        undoStack.append(DSnap(img: cur, texts: texts))
        restore(next)
        undoCount = undoStack.count; redoCount = redoStack.count
        dirty = true; scheduleSave()
    }

    // MARK: цвета

    func setColor(_ c: NSColor) { if slot == 1 { color1 = c } else { color2 = c } }
    func swapColors() { let t = color1; color1 = color2; color2 = t }

    private func opaque(_ c: NSColor) -> NSColor { (c.usingColorSpace(.sRGB) ?? c).withAlphaComponent(1) }

    // MARK: мышь

    private func toolChanged(_ old: DTool) {
        finishText?()
        if old == .select && tool != .select { commitSelection() }
    }

    func settleText() { finishText?() }

    /// Завершает текст и выделение перед операцией над всем рисунком
    func settle() { finishText?(); commitSelection(); bakeTexts() }

    func down(_ p: CGPoint, right: Bool, shift: Bool) {
        finishText?()
        strokeColor = opaque(right ? color2 : color1)
        otherColor = opaque(right ? color1 : color2)
        if tool != .select && sel != nil { commitSelection() }
        switch tool {
        case .pencil, .brush, .eraser:
            pushUndo()
            mode = .stroke; anchor = p; last = p
            if tool == .brush && brush == .marker {
                base = ctx.makeImage(); markerPath = CGMutablePath(); markerPath.move(to: p)
            }
            stroke(from: p, to: p)
            changed()
        case .fill:
            pushUndo()
            floodFill(Int(p.x.rounded(.down)), Int(p.y.rounded(.down)), strokeColor)
            changed()
        case .picker:
            if let c = pixel(Int(p.x.rounded(.down)), Int(p.y.rounded(.down))) { if right { color2 = c } else { color1 = c } }
        case .magnifier:
            zoom = min(8, max(0.125, right ? zoom / 2 : zoom * 2))
        case .shape:
            pushUndo()
            mode = .shape; anchor = p; base = ctx.makeImage()
            drawShape(to: p, shift: shift)
        case .text:
            finishText?()
            if let i = textIndex(at: p) {
                let t = texts[i]
                fontName = t.font; fontSize = t.size; bold = t.bold; italic = t.italic
                beginText?(t.origin, t.color, i)
            } else {
                beginText?(p, strokeColor, nil)
            }
        case .hand:
            break
        case .select:
            if let s = sel, s.rect.contains(p) {
                liftIfNeeded()
                mode = .selMove
                moveOffset = CGPoint(x: p.x - (sel?.rect.minX ?? 0), y: p.y - (sel?.rect.minY ?? 0))
            } else {
                commitSelection()
                mode = .selNew; anchor = p
                sel = DSel(rect: CGRect(origin: p, size: .zero), image: nil)
            }
        }
    }

    func drag(_ p: CGPoint, shift: Bool) {
        switch mode {
        case .stroke:
            stroke(from: last, to: p)
            last = p
            changed()
        case .shape:
            drawShape(to: p, shift: shift)
        case .selNew:
            let r = CGRect(x: min(anchor.x, p.x), y: min(anchor.y, p.y), width: abs(p.x - anchor.x), height: abs(p.y - anchor.y))
                .integral.intersection(CGRect(x: 0, y: 0, width: width, height: height))
            sel?.rect = r.isNull ? .zero : r
            onChange?()
        case .selMove:
            if var s = sel {
                s.rect.origin = CGPoint(x: (p.x - moveOffset.x).rounded(), y: (p.y - moveOffset.y).rounded())
                sel = s
                onChange?()
            }
        case .none: break
        }
    }

    func up(_ p: CGPoint) {
        switch mode {
        case .shape, .stroke:
            base = nil
            changed()
        case .selNew:
            if let s = sel, s.rect.width < 1 || s.rect.height < 1 { sel = nil }
            onChange?()
        default: break
        }
        mode = .none
    }

    // MARK: кисти

    private func stroke(from a: CGPoint, to b: CGPoint) {
        let g = ctx
        g.saveGState()
        defer { g.restoreGState() }
        g.setStrokeColor(strokeColor.cgColor)
        g.setFillColor(strokeColor.cgColor)
        let s = CGFloat(size)
        let dist = hypot(b.x - a.x, b.y - a.y)
        let steps = max(1, Int(dist))
        func at(_ i: Int) -> CGPoint {
            let t = CGFloat(i) / CGFloat(steps)
            return CGPoint(x: a.x + (b.x - a.x) * t, y: a.y + (b.y - a.y) * t)
        }
        switch tool {
        case .pencil:
            g.setShouldAntialias(false)
            g.setLineWidth(1); g.setLineCap(.square)
            let pa = CGPoint(x: a.x.rounded(.down) + 0.5, y: a.y.rounded(.down) + 0.5)
            let pb = CGPoint(x: b.x.rounded(.down) + 0.5, y: b.y.rounded(.down) + 0.5)
            g.move(to: pa); g.addLine(to: pb); g.strokePath()
            g.fill(CGRect(x: pb.x - 0.5, y: pb.y - 0.5, width: 1, height: 1))
        case .eraser:
            g.setShouldAntialias(false)
            g.setFillColor(opaque(color2).cgColor)
            let e = max(6, s * 2)
            for i in 0...steps { let q = at(i); g.fillEllipse(in: CGRect(x: (q.x - e / 2).rounded(), y: (q.y - e / 2).rounded(), width: e, height: e)) }
        case .brush:
            switch brush {
            case .round:
                g.setLineWidth(s); g.setLineCap(.round); g.setLineJoin(.round)
                g.move(to: a); g.addLine(to: b); g.strokePath()
            case .marker:
                markerPath.addLine(to: b)
                if let bs = base {
                    g.setBlendMode(.copy)
                    dDrawImage(g, bs, CGRect(x: 0, y: 0, width: bs.width, height: bs.height))
                    g.setBlendMode(.normal)
                }
                g.setStrokeColor(strokeColor.withAlphaComponent(0.5).cgColor)
                g.setLineWidth(s * 1.8); g.setLineCap(.square); g.setLineJoin(.round)
                g.addPath(markerPath); g.strokePath()
            case .calligraphy:
                g.setLineWidth(max(1.5, s / 4)); g.setLineCap(.butt)
                for i in 0...steps {
                    let q = at(i)
                    g.move(to: CGPoint(x: q.x - s / 2, y: q.y + s / 2)); g.addLine(to: CGPoint(x: q.x + s / 2, y: q.y - s / 2)); g.strokePath()
                }
            case .spray:
                g.setShouldAntialias(false)
                for i in 0...steps {
                    let q = at(i)
                    for _ in 0..<max(3, Int(s)) {
                        let ang = Double.random(in: 0..<(2 * Double.pi)), r = Double(s * 1.6) * sqrt(Double.random(in: 0...1))
                        g.fill(CGRect(x: (q.x + CGFloat(cos(ang) * r)).rounded(.down), y: (q.y + CGFloat(sin(ang) * r)).rounded(.down), width: 1, height: 1))
                    }
                }
            }
        default: break
        }
    }

    // MARK: фигуры

    private func drawShape(to end: CGPoint, shift: Bool) {
        guard let bs = base else { return }
        let g = ctx
        g.saveGState()
        defer { g.restoreGState() }
        g.setBlendMode(.copy)
        dDrawImage(g, bs, CGRect(x: 0, y: 0, width: bs.width, height: bs.height))
        g.setBlendMode(.normal)
        var b = end
        let a = anchor
        if shift {
            let dx = b.x - a.x, dy = b.y - a.y
            if shape.isLine {
                let ang = (atan2(dy, dx) / (CGFloat.pi / 4)).rounded() * (CGFloat.pi / 4), len = hypot(dx, dy)
                b = CGPoint(x: a.x + len * cos(ang), y: a.y + len * sin(ang))
            } else {
                let side = max(abs(dx), abs(dy))
                b = CGPoint(x: a.x + (dx < 0 ? -side : side), y: a.y + (dy < 0 ? -side : side))
            }
        }
        let s = CGFloat(size)
        var pa = a, pb = b
        if !shape.isLine {
            let r = CGRect(x: min(a.x, b.x), y: min(a.y, b.y), width: abs(a.x - b.x), height: abs(a.y - b.y))
            let inner = (r.width > s && r.height > s && fillMode != .solid) ? r.insetBy(dx: s / 2, dy: s / 2) : r
            pa = inner.origin; pb = CGPoint(x: inner.maxX, y: inner.maxY)
        }
        let path = shape.path(a: pa, b: pb, size: s)
        g.setLineWidth(s); g.setLineCap(.round); g.setLineJoin(.round)
        if shape.isLine {
            g.setStrokeColor(strokeColor.cgColor)
            g.addPath(path); g.strokePath()
        } else {
            switch fillMode {
            case .outline:
                g.setStrokeColor(strokeColor.cgColor); g.addPath(path); g.strokePath()
            case .both:
                g.setFillColor(otherColor.cgColor); g.addPath(path); g.fillPath()
                g.setStrokeColor(strokeColor.cgColor); g.addPath(path); g.strokePath()
            case .solid:
                g.setFillColor(otherColor.cgColor); g.addPath(path); g.fillPath()
            }
        }
        cache = nil
        onChange?()
    }

    // MARK: пиксели

    private func pixel(_ x: Int, _ y: Int) -> NSColor? {
        guard x >= 0, y >= 0, x < width, y < height, let d = ctx.data?.assumingMemoryBound(to: UInt8.self) else { return nil }
        let i = y * ctx.bytesPerRow + x * 4
        return NSColor(srgbRed: CGFloat(d[i]) / 255, green: CGFloat(d[i + 1]) / 255, blue: CGFloat(d[i + 2]) / 255, alpha: 1)
    }

    private func floodFill(_ sx: Int, _ sy: Int, _ color: NSColor) {
        guard sx >= 0, sy >= 0, sx < width, sy < height, let d = ctx.data?.assumingMemoryBound(to: UInt8.self) else { return }
        let w = width, h = height, bpr = ctx.bytesPerRow
        let c = color.usingColorSpace(.sRGB) ?? color
        let nr = UInt8((c.redComponent * 255).rounded()), ng = UInt8((c.greenComponent * 255).rounded()), nb = UInt8((c.blueComponent * 255).rounded())
        let i0 = sy * bpr + sx * 4
        let tr = d[i0], tg = d[i0 + 1], tb = d[i0 + 2], ta = d[i0 + 3]
        if tr == nr && tg == ng && tb == nb && ta == 255 { return }
        // допуск по цвету: сглаженная кайма вокруг линий тоже закрашивается
        let tol = 48
        var seen = [Bool](repeating: false, count: w * h)
        func match(_ i: Int) -> Bool {
            let pix = i / bpr * w + (i % bpr) / 4
            if seen[pix] { return false }
            return abs(Int(d[i]) - Int(tr)) <= tol && abs(Int(d[i + 1]) - Int(tg)) <= tol
                && abs(Int(d[i + 2]) - Int(tb)) <= tol && abs(Int(d[i + 3]) - Int(ta)) <= tol
        }
        var stack: [(Int, Int)] = [(sx, sy)]
        while let item = stack.popLast() {
            let y = item.1
            var x = item.0
            while x >= 0 && match(y * bpr + x * 4) { x -= 1 }
            x += 1
            var up = false, down = false
            while x < w && match(y * bpr + x * 4) {
                let i = y * bpr + x * 4
                d[i] = nr; d[i + 1] = ng; d[i + 2] = nb; d[i + 3] = 255
                seen[y * w + x] = true
                if y > 0 {
                    let m = match((y - 1) * bpr + x * 4)
                    if m && !up { stack.append((x, y - 1)); up = true } else if !m { up = false }
                }
                if y < h - 1 {
                    let m = match((y + 1) * bpr + x * 4)
                    if m && !down { stack.append((x, y + 1)); down = true } else if !m { down = false }
                }
                x += 1
            }
        }
    }

    // MARK: выделение и буфер обмена

    private func liftIfNeeded() {
        guard var s = sel, s.image == nil, let img = ctx.makeImage() else { return }
        pushUndo()
        s.image = img.cropping(to: s.rect.integral)
        ctx.saveGState()
        ctx.setFillColor(opaque(color2).cgColor)
        ctx.fill(s.rect)
        ctx.restoreGState()
        sel = s
        cache = nil
        onChange?()
        if !dirty { dirty = true }
    }

    func commitSelection() {
        guard let s = sel else { return }
        sel = nil
        if let img = s.image {
            dDrawImage(ctx, img, s.rect)
            changed()
        } else {
            onChange?()
        }
    }

    func selectAll() {
        settle()
        tool = .select
        sel = DSel(rect: CGRect(x: 0, y: 0, width: width, height: height), image: nil)
        onChange?()
    }

    private func selectionImage() -> CGImage? {
        if let s = sel { return s.image ?? ctx.makeImage()?.cropping(to: s.rect.integral) }
        return compositeImage()
    }

    func copy() {
        settleText()
        guard let img = selectionImage() else { return }
        let ns = NSImage(cgImage: img, size: NSSize(width: img.width, height: img.height))
        NSPasteboard.general.clearContents()
        NSPasteboard.general.writeObjects([ns])
    }

    func cut() {
        guard sel != nil else { return }
        copy()
        deleteSelection()
    }

    func deleteSelection() {
        guard let s = sel else { return }
        pushUndo()
        if s.image == nil {
            ctx.saveGState(); ctx.setFillColor(opaque(color2).cgColor); ctx.fill(s.rect); ctx.restoreGState()
        }
        sel = nil
        changed()
    }

    func paste() {
        guard let ns = NSImage(pasteboard: NSPasteboard.general), let cg = ns.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return }
        settle()
        tool = .select
        pushUndo()
        if cg.width > width || cg.height > height { growCanvas(max(width, cg.width), max(height, cg.height)) }
        sel = DSel(rect: CGRect(x: 0, y: 0, width: cg.width, height: cg.height), image: cg)
        if !dirty { dirty = true }
        onChange?()
    }

    func cropToSelection() {
        guard let s = sel else { return }
        let r = s.rect.integral
        settle()
        guard let img = ctx.makeImage()?.cropping(to: r) else { return }
        pushUndo()
        ctx = DModel.makeCtx(img.width, img.height, fill: .white)
        dDrawImage(ctx, img, CGRect(x: 0, y: 0, width: img.width, height: img.height))
        changed(); layoutChanged()
    }

    // MARK: коррекция

    /// Окно «Коррекция»: свет, цвет, фильтры, объём. Правится выделенная часть, а без выделения — весь рисунок вместе с надписями
    func adjust(over win: NSWindow) {
        settleText()
        guard mode == .none, let img = selectionImage() else { NSSound.beep(); return }
        DAdjustWindow.open(img, part: sel != nil, over: win) { [weak self] r in
            guard let self = self, let r = r else { return }
            if self.sel != nil {
                self.liftIfNeeded()
                guard var s = self.sel else { return }
                // середина остаётся на месте, даже если повёрнутая часть стала другого размера
                let w = CGFloat(r.image.width), h = CGFloat(r.image.height)
                s.rect = CGRect(x: (s.rect.midX + r.dx - w / 2).rounded(), y: (s.rect.midY + r.dy - h / 2).rounded(), width: w, height: h)
                s.image = r.image
                self.sel = s
                if !self.dirty { self.dirty = true }
                self.onChange?()
            } else {
                self.pushUndo()
                // прозрачные места закрывает второй цвет, как и при увеличении холста
                let n = DModel.makeCtx(r.image.width, r.image.height, fill: self.opaque(self.color2))
                dDrawImage(n, r.image, CGRect(x: 0, y: 0, width: n.width, height: n.height))
                self.ctx = n
                self.texts = []
                self.changed(); self.layoutChanged()
            }
        }
    }

    // MARK: размер и преобразования

    private func growCanvas(_ w: Int, _ h: Int) {
        guard let old = ctx.makeImage() else { return }
        let n = DModel.makeCtx(w, h, fill: opaque(color2))
        dDrawImage(n, old, CGRect(x: 0, y: 0, width: old.width, height: old.height))
        ctx = n
        layoutChanged()
    }

    /// Новый размер холста: рисунок остаётся в левом верхнем углу, новое место заливается вторым цветом
    func resizeCanvas(_ w: Int, _ h: Int) {
        settle()
        guard w != width || h != height else { return }
        pushUndo()
        growCanvas(w, h)
        changed()
    }

    /// Изменение размера изображения: рисунок масштабируется
    func scaleImage(_ w: Int, _ h: Int) {
        settle()
        guard let old = ctx.makeImage() else { return }
        pushUndo()
        let n = DModel.makeCtx(w, h, fill: .white)
        dDrawImage(n, old, CGRect(x: 0, y: 0, width: n.width, height: n.height))
        ctx = n
        changed(); layoutChanged()
    }

    /// 0 — повернуть вправо, 1 — влево, 2 — на 180°, 3 — отразить сверху вниз, 4 — слева направо
    func transform(_ k: Int) {
        settle()
        guard let old = ctx.makeImage() else { return }
        pushUndo()
        let w = old.width, h = old.height
        let swap = k == 0 || k == 1
        let n = DModel.makeCtx(swap ? h : w, swap ? w : h, fill: nil)
        let fw = CGFloat(w), fh = CGFloat(h)
        n.saveGState()
        switch k {
        case 0: n.translateBy(x: fh / 2, y: fw / 2); n.rotate(by: CGFloat.pi / 2); n.translateBy(x: -fw / 2, y: -fh / 2)
        case 1: n.translateBy(x: fh / 2, y: fw / 2); n.rotate(by: -CGFloat.pi / 2); n.translateBy(x: -fw / 2, y: -fh / 2)
        case 2: n.translateBy(x: fw / 2, y: fh / 2); n.rotate(by: CGFloat.pi); n.translateBy(x: -fw / 2, y: -fh / 2)
        case 3: n.translateBy(x: 0, y: fh); n.scaleBy(x: 1, y: -1)
        default: n.translateBy(x: fw, y: 0); n.scaleBy(x: -1, y: 1)
        }
        dDrawImage(n, old, CGRect(x: 0, y: 0, width: fw, height: fh))
        n.restoreGState()
        ctx = n
        changed(); layoutChanged()
    }

    func invertColors() {
        let region = sel?.rect.integral ?? CGRect(x: 0, y: 0, width: width, height: height)
        settle()
        pushUndo()
        guard let d = ctx.data?.assumingMemoryBound(to: UInt8.self) else { return }
        let bpr = ctx.bytesPerRow
        let x0 = max(0, Int(region.minX)), x1 = min(width, Int(region.maxX)), y0 = max(0, Int(region.minY)), y1 = min(height, Int(region.maxY))
        if x0 < x1 && y0 < y1 {
            for y in y0..<y1 { for x in x0..<x1 { let i = y * bpr + x * 4; d[i] = 255 - d[i]; d[i + 1] = 255 - d[i + 1]; d[i + 2] = 255 - d[i + 2] } }
        }
        changed()
    }

    // MARK: текст

    func makeFont() -> NSFont {
        var f = NSFont(name: fontName, size: CGFloat(fontSize)) ?? NSFont.systemFont(ofSize: CGFloat(fontSize))
        let fm = NSFontManager.shared
        if bold { f = fm.convert(f, toHaveTrait: .boldFontMask) }
        if italic { f = fm.convert(f, toHaveTrait: .italicFontMask) }
        return f
    }

    func textIndex(at p: CGPoint) -> Int? {
        for i in texts.indices.reversed() where texts[i].rect.insetBy(dx: -3, dy: -3).contains(p) { return i }
        return nil
    }

    func drawTexts(_ list: [DText], in cg: CGContext, skip: Int? = nil) {
        let gc = NSGraphicsContext(cgContext: cg, flipped: true)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = gc
        for (i, t) in list.enumerated() where i != skip && !t.s.isEmpty {
            (t.s as NSString).draw(at: t.origin, withAttributes: t.attrs)
        }
        NSGraphicsContext.restoreGraphicsState()
    }

    /// Рисунок вместе с текстами — для сохранения и буфера обмена
    func compositeImage() -> CGImage? {
        guard !texts.isEmpty else { return ctx.makeImage() }
        let c = DModel.makeCtx(width, height, fill: nil)
        if let base = ctx.makeImage() { dDrawImage(c, base, CGRect(x: 0, y: 0, width: width, height: height)) }
        drawTexts(texts, in: c)
        return c.makeImage()
    }

    /// Вшивает тексты в рисунок (перед операциями над всей картинкой)
    func bakeTexts() {
        guard !texts.isEmpty else { return }
        pushUndo()
        drawTexts(texts, in: ctx)
        texts = []
        changed()
    }

    /// Фиксирует правку: index == nil — новая надпись, иначе правка существующей (пустая — удаляется)
    func commitText(_ str: String, at p: CGPoint, color: NSColor, index: Int?) {
        let c = (color.usingColorSpace(.sRGB) ?? color)
        let t = DText(s: str, x: Double(p.x), y: Double(p.y), r: Double(c.redComponent), g: Double(c.greenComponent), b: Double(c.blueComponent),
                      font: fontName, size: fontSize, bold: bold, italic: italic)
        if let i = index, i < texts.count {
            if texts[i] == t { onChange?(); return }
            pushUndo()
            if str.isEmpty { texts.remove(at: i) } else { texts[i] = t }
        } else {
            guard !str.isEmpty else { return }
            pushUndo()
            texts.append(t)
        }
        changed()
    }

    // MARK: файлы

    private func replaceCanvas(with img: CGImage?, w: Int, h: Int) {
        settle()
        let c = DModel.makeCtx(img?.width ?? w, img?.height ?? h, fill: .white)
        if let i = img { dDrawImage(c, i, CGRect(x: 0, y: 0, width: i.width, height: i.height)) }
        ctx = c
        undoStack.removeAll(); redoStack.removeAll(); undoCount = 0; redoCount = 0
        texts = []
        sel = nil
        layoutChanged()
    }

    func confirmDiscard() -> Bool {
        guard dirty else { return true }
        let al = NSAlert()
        al.messageText = T("Сохранить изменения?")
        al.informativeText = fileURL?.lastPathComponent ?? T("Без имени")
        al.addButton(withTitle: T("Сохранить")); al.addButton(withTitle: T("Не сохранять")); al.addButton(withTitle: T("Отмена"))
        switch al.runModal() {
        case .alertFirstButtonReturn: return save()
        case .alertSecondButtonReturn: return true
        default: return false
        }
    }

    func askSize(_ title: String, _ w: Int, _ h: Int) -> (Int, Int)? {
        let al = NSAlert()
        al.messageText = title
        let fw = NSTextField(string: "\(w)"), fh = NSTextField(string: "\(h)")
        for f in [fw, fh] { f.widthAnchor.constraint(equalToConstant: 80).isActive = true }
        let stack = NSStackView(views: [fw, NSTextField(labelWithString: "×"), fh, NSTextField(labelWithString: T("пикс."))])
        stack.orientation = .horizontal; stack.spacing = 6
        stack.frame = NSRect(x: 0, y: 0, width: 260, height: 24)
        al.accessoryView = stack
        al.addButton(withTitle: "OK"); al.addButton(withTitle: T("Отмена"))
        guard al.runModal() == .alertFirstButtonReturn,
              let nw = Int(fw.stringValue.trimmingCharacters(in: .whitespaces)), let nh = Int(fh.stringValue.trimmingCharacters(in: .whitespaces)),
              nw > 0, nh > 0 else { return nil }
        return (min(nw, 16000), min(nh, 16000))
    }

    func newDocument() {
        guard confirmDiscard(), let size = askSize(T("Новый рисунок"), width, height) else { return }
        replaceCanvas(with: nil, w: size.0, h: size.1)
        fileURL = nil; dirty = false
        scheduleSave()
    }

    func open(url: URL? = nil) {
        guard confirmDiscard() else { return }
        var u = url
        if u == nil {
            let p = NSOpenPanel()
            p.allowedContentTypes = [.image]
            p.canChooseDirectories = false
            guard p.runModal() == .OK else { return }
            u = p.url
        }
        guard let f = u, let src = CGImageSourceCreateWithURL(f as CFURL, nil), let img = CGImageSourceCreateImageAtIndex(src, 0, nil) else {
            let al = NSAlert(); al.messageText = T("Не получилось открыть файл"); al.runModal()
            return
        }
        replaceCanvas(with: img, w: img.width, h: img.height)
        fileURL = f; dirty = false
        NSDocumentController.shared.noteNewRecentDocumentURL(f)
        scheduleSave()
    }

    @discardableResult
    func save() -> Bool {
        guard let f = fileURL else { return saveAs() }
        return write(to: f)
    }

    @discardableResult
    func saveAs() -> Bool {
        let p = NSSavePanel()
        p.allowedContentTypes = [.png, .jpeg, .bmp, .tiff, .gif]
        p.nameFieldStringValue = fileURL?.lastPathComponent ?? (T("Без имени") + ".png")
        guard p.runModal() == .OK, let u = p.url else { return false }
        return write(to: u)
    }

    private func write(to url: URL) -> Bool {
        finishText?(); commitSelection()
        guard let img = compositeImage() else { return false }
        let rep = NSBitmapImageRep(cgImage: img)
        var data: Data?
        switch url.pathExtension.lowercased() {
        case "jpg", "jpeg": data = rep.representation(using: .jpeg, properties: [.compressionFactor: 0.92])
        case "bmp": data = rep.representation(using: .bmp, properties: [:])
        case "tif", "tiff": data = rep.representation(using: .tiff, properties: [:])
        case "gif": data = rep.representation(using: .gif, properties: [:])
        default: data = rep.representation(using: .png, properties: [:])
        }
        do {
            guard let d = data else { throw NSError(domain: "Drawing", code: 1) }
            try d.write(to: url)
            fileURL = url; dirty = false
            saveState()
            return true
        } catch {
            let al = NSAlert(); al.messageText = T("Не получилось сохранить"); al.informativeText = error.localizedDescription; al.runModal()
            return false
        }
    }

    func setZoom(_ z: CGFloat) { zoom = min(8, max(0.125, z)) }
}
