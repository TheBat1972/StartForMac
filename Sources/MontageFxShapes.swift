import AppKit
import SwiftUI

// Фигурные области «Панели эффектов»: готовые фигуры из маски и своя, нарисованная на кадре.
// Фигура — многоугольник в квадрате −1…1 (рамка области). По нему строится одна картинка маски с мягким краем:
// её берут и просмотр, и вывод (ffmpeg), поэтому они совпадают. Прямоугольник и овал считаются формулой, как раньше.

enum MFxShapes {
    /// Номера готовых фигур в MShapes (овал 0 и прямоугольник 1 — отдельно, формулой)
    static let extra = [2, 3, 4, 5, 6, 7]
    static let icons = [2: "app", 3: "star", 4: "heart", 5: "triangle", 6: "diamond", 7: "hexagon"]
    static let side = 256

    /// Своя фигура или готовая не из двух простых — маска по картинке
    static func isTextured(_ r: MFxRegion) -> Bool { polygon(r) != nil }

    static func polygon(_ r: MFxRegion) -> [CGPoint]? {
        if let p = r.pts, p.count >= 6 {
            return stride(from: 0, to: p.count - 1, by: 2).map { CGPoint(x: p[$0], y: p[$0 + 1]) }
        }
        guard let k = r.shape, extra.contains(k) else { return nil }
        return flatten(MShapes.path(k, CGRect(x: -1, y: -1, width: 2, height: 2)))
    }

    /// Контур с кривыми — в ломаную
    static func flatten(_ path: CGPath) -> [CGPoint] {
        var out: [CGPoint] = []
        var last = CGPoint.zero
        path.applyWithBlock { e in
            let p = e.pointee.points
            switch e.pointee.type {
            case .moveToPoint, .addLineToPoint: out.append(p[0]); last = p[0]
            case .addQuadCurveToPoint:
                let a = last
                for i in 1...10 {
                    let t = CGFloat(i) / 10, u = 1 - t
                    out.append(CGPoint(x: u * u * a.x + 2 * u * t * p[0].x + t * t * p[1].x, y: u * u * a.y + 2 * u * t * p[0].y + t * t * p[1].y))
                }
                last = p[1]
            case .addCurveToPoint:
                let a = last
                for i in 1...10 {
                    let t = CGFloat(i) / 10, u = 1 - t
                    let k0 = u * u * u, k1 = 3 * u * u * t, k2 = 3 * u * t * t, k3 = t * t * t
                    out.append(CGPoint(x: k0 * a.x + k1 * p[0].x + k2 * p[1].x + k3 * p[2].x, y: k0 * a.y + k1 * p[0].y + k2 * p[1].y + k3 * p[2].y))
                }
                last = p[2]
            default: break
            }
        }
        return out
    }

    private static var cache: [String: [UInt8]] = [:]
    private static let lock = NSLock()

    /// Маска фигуры side×side: внутри — расстояние до края, делённое на мягкость (как у прямоугольника), снаружи — 0
    static func texture(_ poly: [CGPoint], soft: Double) -> [UInt8] {
        let key = String(format: "%.3f|", soft) + poly.map { String(format: "%.3f,%.3f", Double($0.x), Double($0.y)) }.joined(separator: ";")
        lock.lock(); defer { lock.unlock() }
        if let t = cache[key] { return t }
        let n = side
        var px = [UInt8](repeating: 0, count: n * n)
        let xs = poly.map { Double($0.x) }, ys = poly.map { Double($0.y) }, cnt = poly.count
        for row in 0..<n {
            let y = Double(row) / Double(n - 1) * 2 - 1
            for col in 0..<n {
                let x = Double(col) / Double(n - 1) * 2 - 1
                var inside = false
                var best = Double.greatestFiniteMagnitude
                var j = cnt - 1
                for i in 0..<cnt {
                    let ax = xs[j], ay = ys[j], bx = xs[i], by = ys[i]
                    if (ay > y) != (by > y), x < ax + (y - ay) / (by - ay) * (bx - ax) { inside.toggle() }
                    let dx = bx - ax, dy = by - ay, len = dx * dx + dy * dy
                    let t = len > 0 ? min(1, max(0, ((x - ax) * dx + (y - ay) * dy) / len)) : 0
                    let ex = x - ax - t * dx, ey = y - ay - t * dy
                    best = min(best, ex * ex + ey * ey)
                    j = i
                }
                if inside { px[row * n + col] = UInt8(min(1, best.squareRoot() / soft) * 255) }
            }
        }
        if cache.count > 30 { cache.removeAll() }
        cache[key] = px
        return px
    }

    /// Значение маски в точке рамки (dx, dy — от −1 до 1)
    static func sample(_ t: [UInt8], _ dx: Double, _ dy: Double) -> Double {
        guard abs(dx) <= 1, abs(dy) <= 1 else { return 0 }
        let n = side
        let fx = (dx + 1) / 2 * Double(n - 1), fy = (dy + 1) / 2 * Double(n - 1)
        let x0 = Int(fx), y0 = Int(fy), x1 = min(n - 1, x0 + 1), y1 = min(n - 1, y0 + 1)
        let ax = fx - Double(x0), ay = fy - Double(y0)
        let top = Double(t[y0 * n + x0]) * (1 - ax) + Double(t[y0 * n + x1]) * ax
        let bottom = Double(t[y1 * n + x0]) * (1 - ax) + Double(t[y1 * n + x1]) * ax
        return (top * (1 - ay) + bottom * ay) / 255
    }

    /// Картинка для вывода: маски всех фигурных областей эффекта в ряд (PNG во временной папке)
    static func atlas(_ polys: [[CGPoint]], soft: Double) -> String? {
        let n = side, w = n * polys.count
        var px = [UInt8](repeating: 0, count: w * n)
        for (i, p) in polys.enumerated() {
            let t = texture(p, soft: soft)
            for y in 0..<n { for x in 0..<n { px[y * w + i * n + x] = t[y * n + x] } }
        }
        var hash: UInt64 = 1469598103934665603
        for b in px { hash = (hash ^ UInt64(b)) &* 1099511628211 }
        let dir = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("pusk-fxshape", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let url = dir.appendingPathComponent("\(String(hash, radix: 16))-\(polys.count).png")
        if FileManager.default.fileExists(atPath: url.path) { return url.path }
        guard let prov = CGDataProvider(data: Data(px) as CFData),
              let img = CGImage(width: w, height: n, bitsPerComponent: 8, bitsPerPixel: 8, bytesPerRow: w, space: CGColorSpaceCreateDeviceGray(),
                                bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.none.rawValue), provider: prov, decode: nil,
                                shouldInterpolate: false, intent: .defaultIntent),
              let png = NSBitmapImageRep(cgImage: img).representation(using: .png, properties: [:]),
              (try? png.write(to: url, options: .atomic)) != nil else { return nil }
        return url.path
    }
}

/// Контур своей или готовой фигуры для рамки в окне просмотра
struct MFxPolyShape: Shape {
    let points: [CGPoint]                 // в квадрате −1…1
    func path(in r: CGRect) -> Path {
        var p = Path()
        for (i, q) in points.enumerated() {
            let pt = CGPoint(x: r.minX + (q.x + 1) / 2 * r.width, y: r.minY + (q.y + 1) / 2 * r.height)
            if i == 0 { p.move(to: pt) } else { p.addLine(to: pt) }
        }
        p.closeSubpath()
        return p
    }
}

/// Рисование своей фигуры на кадре: тянуть — линия от руки, щелчки — углы многоугольника.
/// Замыкается щелчком по первой точке или кнопкой «Готово»
struct MFxDrawLayer: View {
    @ObservedObject var m: MontageModel
    @ObservedObject var st = MFxPanelState.shared
    let clip: UUID
    let item: UUID
    let warp: MViewWarp                   // кадр клипа в окне просмотра
    @State private var stroke: [CGPoint] = []
    private let space = "mfxdraw"

    private func pt(_ q: CGPoint) -> CGPoint { warp.map(CGPoint(x: warp.area.minX + q.x * warp.area.width, y: warp.area.minY + q.y * warp.area.height)) }
    private func norm(_ p: CGPoint) -> CGPoint { let q = warp.unmap(p); return CGPoint(x: (q.x - warp.area.minX) / warp.area.width, y: (q.y - warp.area.minY) / warp.area.height) }

    var body: some View {
        ZStack(alignment: .topLeading) {
            Color.black.opacity(0.001)
                .gesture(DragGesture(minimumDistance: 0, coordinateSpace: .named(space))
                    .onChanged { v in
                        if hypot(v.translation.width, v.translation.height) < 4 { return }
                        if stroke.isEmpty { stroke = [v.startLocation] }
                        if let l = stroke.last, hypot(v.location.x - l.x, v.location.y - l.y) >= 6 { stroke.append(v.location) }
                    }
                    .onEnded { v in
                        if stroke.isEmpty {
                            if let f = st.draft.first, st.draft.count >= 3, hypot(v.location.x - pt(f).x, v.location.y - pt(f).y) < 10 {
                                m.fxFinishDrawing(clip, item)
                            } else {
                                st.draft.append(norm(v.location))
                            }
                        } else {
                            st.draft += stroke.map(norm)
                            stroke = []
                        }
                    })
            Path { p in
                let pts = st.draft.map(pt) + stroke
                guard let f = pts.first else { return }
                p.move(to: f)
                for q in pts.dropFirst() { p.addLine(to: q) }
            }
            .stroke(Color.yellow, style: StrokeStyle(lineWidth: 2.5, lineJoin: .round))
            .shadow(color: .black.opacity(0.8), radius: 1)
            .allowsHitTesting(false)
            if let f = st.draft.first {
                Circle().fill(Color.yellow).overlay(Circle().stroke(Color.black, lineWidth: 1)).frame(width: 12, height: 12)
                    .position(pt(f)).allowsHitTesting(false)
            }
            Text(T("Обведите область мышкой или щёлкайте по углам. Замкнуть — щелчок по первой точке или «Готово» в панели."))
                .font(.caption).foregroundColor(.white)
                .padding(.horizontal, 8).padding(.vertical, 4)
                .background(Capsule().fill(Color.black.opacity(0.65)))
                .padding(6)
                .allowsHitTesting(false)
        }
        .coordinateSpace(name: space)
    }
}

extension MontageModel {
    func fxStartDrawing(_ item: UUID) {
        MFxPanelState.shared.draft = []
        MFxPanelState.shared.drawing = item
        MFxPanelState.shared.region = nil
    }

    func fxCancelDrawing() {
        MFxPanelState.shared.draft = []
        MFxPanelState.shared.drawing = nil
    }

    /// Нарисованный контур становится областью: рамка — по его краям, точки — внутри рамки
    func fxFinishDrawing(_ clip: UUID, _ item: UUID) {
        let d = MFxPanelState.shared.draft
        defer { fxCancelDrawing() }
        guard d.count >= 3 else { return }
        let x0 = d.map { $0.x }.min()!, x1 = d.map { $0.x }.max()!, y0 = d.map { $0.y }.min()!, y1 = d.map { $0.y }.max()!
        let w = x1 - x0, h = y1 - y0
        guard w > 0.02, h > 0.02 else { return }
        let step = max(1, (d.count + 199) / 200)          // не больше 200 точек
        var pts: [Double] = []
        for i in stride(from: 0, to: d.count, by: step) {
            pts.append(Double((d[i].x - x0) / w * 2 - 1))
            pts.append(Double((d[i].y - y0) / h * 2 - 1))
        }
        guard pts.count >= 6 else { return }
        checkpoint()
        var r = MFxRegion()
        r.pts = pts
        r.keys = [MFxRKey(t: 0, x: Double(x0 + w / 2), y: Double(y0 + h / 2), w: Double(w), h: Double(h))]
        fxItemEdit(clip, item) { $0.regions.append(r) }
        MFxPanelState.shared.region = r.id
    }
}
