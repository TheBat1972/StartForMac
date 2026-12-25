import ImageIO
import SwiftUI
import AppKit
import CoreImage

// «Ручная маска»: фигуры (готовые и нарисованные), которые человек сам ставит на кадр и анимирует ключами.
// Хранится в той же MAutoMask (поле hand), поэтому фон, край, мягкость, инверсия и «Панель эффектов» работают как у автоматической.
// Время ключей — секунды исходника: разрезание, подрезка и смена скорости клипа движение не сбивают.

/// Положение фигуры в один момент: центр и размер в долях «родного» кадра клипа, поворот в градусах
struct MHandKey: Codable, Equatable {
    var t = 0.0
    var x = 0.5, y = 0.5, w = 0.3, h = 0.4
    var ang = 0.0
    var ease: Int? = nil        // как идёт отрезок к следующему ключу (MEase); nil — плавно
    var bz: [Double]? = nil     // своя кривая (ease = 5)
}

struct MHandShape: Codable, Identifiable, Equatable {
    var id = UUID()
    var kind = 0                // номер из MShapes; MShapes.custom — нарисованная
    var pts: [Double]? = nil    // точки нарисованной фигуры в квадрате −1…1
    var op = 0                  // как складывается с фигурами выше: 0 добавить, 1 вычесть, 2 пересечь, 3 кроме общего
    var keys: [MHandKey] = [MHandKey()]
}

enum MHand {
    static let opNames = ["Добавить", "Вычесть", "Пересечь", "Кроме общего"]

    static func name(_ k: Int) -> String { k < MShapes.names.count ? T(MShapes.names[k]) : T("Своя фигура") }

    /// Положение фигуры в момент t исходника
    static func value(_ s: MHandShape, _ t: Double) -> MHandKey {
        let ks = s.keys
        guard let first = ks.first else { return MHandKey() }
        if ks.count == 1 || t <= first.t { return first }
        guard let i = ks.lastIndex(where: { $0.t <= t }) else { return first }
        if i == ks.count - 1 { return ks[i] }
        let a = ks[i], b = ks[i + 1]
        let u = (t - a.t) / max(0.0001, b.t - a.t)
        let e = MEase.shape(u, MKey(t: 0, x: 0, y: 0, ease: a.ease, bz: a.bz), def: true)
        func mix(_ p: Double, _ q: Double) -> Double { p + (q - p) * e }
        return MHandKey(t: t, x: mix(a.x, b.x), y: mix(a.y, b.y), w: max(0.005, mix(a.w, b.w)), h: max(0.005, mix(a.h, b.h)), ang: mix(a.ang, b.ang))
    }

    /// Контур фигуры в точках кадра W×H (ось Y вниз)
    static func path(_ s: MHandShape, _ k: MHandKey, _ W: Double, _ H: Double) -> CGPath {
        let r = CGRect(x: -k.w * W / 2, y: -k.h * H / 2, width: k.w * W, height: k.h * H)
        var tr = CGAffineTransform(translationX: CGFloat(k.x * W), y: CGFloat(k.y * H)).rotated(by: CGFloat(k.ang * .pi / 180))
        let base = MShapes.path(s.kind, r, pts: s.pts)
        return base.copy(using: &tr) ?? base
    }

    /// Маска кадра: байты 0…255, строки сверху вниз
    static func raster(_ shapes: [MHandShape], _ t: Double, _ w: Int, _ h: Int, base: [UInt8]? = nil) -> [UInt8] {
        var out = base ?? [UInt8](repeating: 0, count: w * h)
        var one = [UInt8](repeating: 0, count: w * h)
        for (j, s) in shapes.enumerated() {
            one.withUnsafeMutableBytes { buf in
                guard let ctx = CGContext(data: buf.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w,
                                          space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return }
                ctx.setFillColor(gray: 0, alpha: 1); ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
                ctx.translateBy(x: 0, y: CGFloat(h)); ctx.scaleBy(x: 1, y: -1)
                ctx.addPath(path(s, value(s, t), Double(w), Double(h)))
                ctx.setFillColor(gray: 1, alpha: 1); ctx.fillPath()
            }
            if j == 0 && base == nil { out = one; continue }
            for i in 0..<out.count {
                let u = Int(out[i]), v = Int(one[i])
                switch s.op {
                case 1: out[i] = UInt8(u * (255 - v) / 255)
                case 2: out[i] = UInt8(min(u, v))
                case 3: out[i] = UInt8(abs(u - v))
                default: out[i] = UInt8(max(u, v))
                }
            }
        }
        return out
    }

    private static func autoIndex(_ am: MAutoMask, _ t: Double) -> Int { max(0, Int(((t - am.from) * Double(am.fps)).rounded(.down))) }

    /// Кадр автоматической маски байтами (строки сверху вниз); nil — автоматической нет
    static func autoFrame(_ am: MAutoMask, _ t: Double) -> [UInt8]? {
        guard !am.dir.isEmpty else { return nil }
        var i = autoIndex(am, t)
        while i > 0 && !FileManager.default.fileExists(atPath: am.dir + String(format: "/m%05d.png", i)) { i -= 1 }
        guard let src = CGImageSourceCreateWithURL(URL(fileURLWithPath: am.dir + String(format: "/m%05d.png", i)) as CFURL, nil),
              let img = CGImageSourceCreateImageAtIndex(src, 0, nil) else { return nil }
        var out = [UInt8](repeating: 0, count: am.w * am.h)
        out.withUnsafeMutableBytes { buf in
            CGContext(data: buf.baseAddress, width: am.w, height: am.h, bitsPerComponent: 8, bytesPerRow: am.w,
                      space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue)?
                .draw(img, in: CGRect(x: 0, y: 0, width: am.w, height: am.h))
        }
        return out
    }

    /// Сложение двух масок в просмотре: 0 добавить, 1 вычесть, 2 пересечь, 3 кроме общего
    static func combine(_ base: CIImage, _ layer: CIImage, _ op: Int) -> CIImage {
        let name: String
        var top = layer
        switch op {
        case 1: name = "CIMultiplyCompositing"; top = layer.applyingFilter("CIColorInvert")
        case 2: name = "CIMinimumCompositing"
        case 3: name = "CIDifferenceBlendMode"
        default: name = "CIMaximumCompositing"
        }
        return top.applyingFilter(name, parameters: [kCIInputBackgroundImageKey: base]).cropped(to: base.extent)
    }

    /// Состояние всех фигур в момент t: одинаковая строка — одинаковый кадр маски
    private static func state(_ shapes: [MHandShape], _ t: Double) -> String {
        shapes.map { s in
            let k = value(s, t)
            return String(format: "%d,%d,%.4f,%.4f,%.4f,%.4f,%.2f", s.kind, s.op, k.x, k.y, k.w, k.h, k.ang) + (s.pts?.map { String(format: ",%.3f", $0) }.joined() ?? "")
                + (s.pts.map { $0.map { String(format: "%.3f", $0) }.joined(separator: ",") } ?? "")
        }.joined(separator: ";")
    }

    /// Кадры маски для вывода (ffmpeg): с момента from исходника на span секунд. still — фигуры стоят на месте, кадр один
    static func render(_ am: MAutoMask, from: Double, span: Double) throws -> (dir: String, still: Bool) {
        let shapes = am.hand ?? []
        let still = am.dir.isEmpty && shapes.allSatisfy { $0.keys.count <= 1 }
        let n = still ? 1 : max(1, Int((span * Double(am.fps)).rounded(.up)))
        let states = (0..<n).map { i -> String in
            let t = from + Double(i) / Double(am.fps)
            return state(shapes, t) + (am.dir.isEmpty ? "" : "#\(am.dir)#\(autoIndex(am, t))")
        }
        var hash: UInt64 = 1469598103934665603        // FNV-1a: имя папки зависит только от содержимого маски
        for b in "\(am.w)x\(am.h)@\(am.fps)|\(states.joined(separator: "|"))".utf8 { hash = (hash ^ UInt64(b)) &* 1099511628211 }
        let root = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("pusk-handmask")
        let dir = root.appendingPathComponent(String(hash, radix: 16))
        let fm = FileManager.default
        if fm.fileExists(atPath: dir.path + String(format: "/m%05d.png", n - 1)) { return (dir.path, still) }
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        var last = "", data = Data()
        for i in 0..<n {
            if states[i] != last {
                let t = from + Double(i) / Double(am.fps)
                var px = raster(shapes, t, am.w, am.h, base: autoFrame(am, t))
                let img = px.withUnsafeMutableBytes { buf in
                    CGContext(data: buf.baseAddress, width: am.w, height: am.h, bitsPerComponent: 8, bytesPerRow: am.w,
                              space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue)?.makeImage()
                }
                guard let cg = img, let png = NSBitmapImageRep(cgImage: cg).representation(using: .png, properties: [:]) else { throw MError(T("Маска не получилась")) }
                data = png; last = states[i]
            }
            try data.write(to: dir.appendingPathComponent(String(format: "m%05d.png", i)))
        }
        return (dir.path, still)
    }
}

/// Состояние правки ручной маски (общее для свойств клипа и окна просмотра)
final class MHandState: ObservableObject {
    static let shared = MHandState()
    @Published var selected: UUID?
    @Published var edit = true                 // фигуры видны и двигаются в окне просмотра
    @Published var drawing: UUID?              // клип, на котором рисуют свою фигуру
    @Published var draft: [CGPoint] = []       // нарисованное, доли «родного» кадра
}

extension MontageModel {
    func handTime(_ c: MClip) -> Double { c.inPoint + keyLocal(c) * c.speed }

    private func handEdit(_ id: UUID, _ f: (inout [MHandShape]) -> Void) {
        editClip(id) { c in
            guard var am = c.amask, var list = am.hand else { return }
            f(&list)
            am.hand = list
            c.amask = am
        }
    }

    func handShapeEdit(_ id: UUID, _ shape: UUID, _ f: (inout MHandShape) -> Void) {
        handEdit(id) { list in if let i = list.firstIndex(where: { $0.id == shape }) { f(&list[i]) } }
    }

    /// Новая фигура; у клипа без маски заодно появляется сама ручная маска
    func handAdd(_ id: UUID, kind: Int, pts: [Double]? = nil, rect: CGRect? = nil) {
        guard let c = clip(id) else { return }
        if isLocked(c) { warnLocked(); return }
        var am = c.amask ?? MAutoMask()
        if c.amask == nil {
            guard let tools = ToolsManager.shared.tools, let native = MAutoMaskMaker.nativeSize(tools, c.path, at: c.inPoint) else {
                message = T("Не удалось прочитать кадры клипа"); return
            }
            let long = max(native.0, native.1), k = min(1.0, 1280 / Double(max(1, long)))
            am.w = max(2, Int(Double(native.0) * k) / 2 * 2); am.h = max(2, Int(Double(native.1) * k) / 2 * 2)
            am.fps = min(30, max(12, project.fps)); am.feather = 0.15
        }
        if am.hand == nil { am.hand = [] }
        var s = MHandShape()
        s.kind = kind; s.pts = pts
        var key = MHandKey(t: handTime(c))
        let off = Double((am.hand?.count ?? 0) % 4) * 0.07
        if let r = rect {
            key.x = Double(r.midX); key.y = Double(r.midY); key.w = Double(r.width); key.h = Double(r.height)
        } else {
            key.x += off; key.y += off
            // круг, квадрат, звезда — без растяжения по кадру
            key.w = key.h * Double(am.h) / Double(max(1, am.w))
        }
        s.keys = [key]
        am.hand?.append(s)
        checkpoint()
        editClip(id) { $0.amask = am }
        MHandState.shared.selected = s.id
        MHandState.shared.edit = true
    }

    /// Правка положения: пока ключ один — фигура стоит на новом месте всё время; с несколькими ставится ключ на указателе
    func handSet(_ id: UUID, _ shape: UUID, _ f: (inout MHandKey) -> Void) {
        guard let c = clip(id) else { return }
        let t = handTime(c)
        handShapeEdit(id, shape) { s in
            if s.keys.count <= 1 {
                var k = s.keys.first ?? MHandKey(t: t)
                f(&k); s.keys = [k]
            } else if let i = s.keys.firstIndex(where: { abs($0.t - t) < 0.04 }) {
                f(&s.keys[i])
            } else {
                var k = MHand.value(s, t)
                k.t = t; k.ease = s.keys.last(where: { $0.t < t })?.ease; k.bz = s.keys.last(where: { $0.t < t })?.bz
                f(&k)
                s.keys.append(k); s.keys.sort { $0.t < $1.t }
            }
        }
    }

    /// Ключ на указателе. Первый ключ в другом месте клипа превращает «стоит на месте» в движение
    func handAddKey(_ id: UUID, _ shape: UUID) {
        guard let c = clip(id) else { return }
        let t = handTime(c)
        checkpoint()
        handShapeEdit(id, shape) { s in
            guard !s.keys.contains(where: { abs($0.t - t) < 0.04 }) else { return }
            var k = MHand.value(s, t)
            k.t = t
            s.keys.append(k); s.keys.sort { $0.t < $1.t }
        }
    }

    func handClearKeys(_ id: UUID, _ shape: UUID) {
        guard let c = clip(id) else { return }
        let t = handTime(c)
        guard handConfirm(T("Убрать движение?"), T("Все ключи этой фигуры будут удалены, она останется там, где стоит на указателе.")) else { return }
        checkpoint()
        handShapeEdit(id, shape) { s in
            var k = MHand.value(s, t)
            k.t = t; k.ease = nil; k.bz = nil
            s.keys = [k]
        }
    }

    func handRemove(_ id: UUID, _ shape: UUID) {
        guard handConfirm(T("Удалить фигуру?"), T("Фигура и её ключи будут удалены из маски этого клипа.")) else { return }
        checkpoint()
        editClip(id) { c in
            c.amask?.hand?.removeAll { $0.id == shape }
            if c.amask?.hand?.isEmpty == true { c.amask?.hand = nil; if c.amask?.dir.isEmpty == true { c.amask = nil } }
        }
    }

    func handRemoveMask(_ id: UUID) {
        guard handConfirm(T("Убрать ручную маску?"), T("Все фигуры и ключи маски этого клипа будут удалены.")) else { return }
        checkpoint()
        MHandState.shared.drawing = nil
        editClip(id) { c in
            c.amask?.hand = nil
            if c.amask?.dir.isEmpty == true { c.amask = nil }
        }
    }

    private func handConfirm(_ title: String, _ text: String) -> Bool {
        let al = NSAlert()
        al.messageText = title
        al.informativeText = text
        al.alertStyle = .warning
        al.addButton(withTitle: T("Удалить"))
        al.addButton(withTitle: T("Отмена"))
        return al.runModal() == .alertFirstButtonReturn
    }

    /// Замыкает нарисованный контур и добавляет его фигурой
    func handFinishDrawing() {
        let st = MHandState.shared
        let d = st.draft, id = st.drawing
        st.draft = []; st.drawing = nil
        guard let cid = id, d.count >= 3 else { return }
        let x0 = d.map { $0.x }.min()!, x1 = d.map { $0.x }.max()!, y0 = d.map { $0.y }.min()!, y1 = d.map { $0.y }.max()!
        let w = x1 - x0, h = y1 - y0
        guard w > 0.01, h > 0.01 else { return }
        let step = max(1, (d.count + 199) / 200)
        var pts: [Double] = []
        for i in stride(from: 0, to: d.count, by: step) {
            pts.append(Double((d[i].x - x0) / w * 2 - 1))
            pts.append(Double((d[i].y - y0) / h * 2 - 1))
        }
        guard pts.count >= 6 else { return }
        handAdd(cid, kind: MShapes.custom, pts: pts, rect: CGRect(x: x0, y: y0, width: w, height: h))
    }

    /// Фигура следит за предметом по всему клипу (от указателя вперёд и назад): получаются ключи, их можно править
    func handTrack(_ id: UUID, _ shape: UUID) {
        guard let c = clip(id), let s = c.amask?.hand?.first(where: { $0.id == shape }), let tools = ToolsManager.shared.tools else { return }
        let t0 = playhead
        guard t0 >= c.start, t0 < c.end - 0.2 else { message = T("Поставьте указатель внутри клипа"); return }
        guard !bgBusy(clip: id) else { message = T("Для этого клипа уже идёт работа — ход слева внизу"); return }
        let srcStart = handTime(c), back = (t0 - c.start) * c.speed, ahead = (c.end - t0) * c.speed, step = 0.1
        let k0 = MHand.value(s, srcStart)
        let task = startBg(T("Слежу за предметом…"), clip: id)
        task.progress = 0
        let path = c.path, ffmpeg = tools.ffmpeg
        Task.detached { [model = self] in
            let found = await MFxTracker.around(ffmpeg: ffmpeg, path: path, srcMark: srcStart, back: back, ahead: ahead, speed: 1, step: step,
                                                start: (k0.x, k0.y, k0.w, k0.h), task: task)
            var keys = [MFxRKey(t: srcStart, x: k0.x, y: k0.y, w: k0.w, h: k0.h)]
            for (i, q) in found { keys.append(MFxRKey(t: srcStart + Double(i) * step, x: q.x, y: q.y, w: q.w, h: q.h)) }
            keys.sort { $0.t < $1.t }
            let result = MFxTracker.thin(keys)
            await MainActor.run {
                model.finishBg(task)
                if task.cancelled { return }
                guard result.count >= 2 else { model.message = T("Не удалось проследить за предметом: поставьте рамку точно на предмет и попробуйте ещё раз"); return }
                model.checkpoint()
                model.handShapeEdit(id, shape) { s in
                    var ks = s.keys.count <= 1 ? [] : s.keys.filter { $0.t < result[0].t - 0.001 }
                    ks.append(contentsOf: result.map { MHandKey(t: $0.t, x: $0.x, y: $0.y, w: $0.w, h: $0.h, ang: k0.ang, ease: 0) })
                    s.keys = ks.sorted { $0.t < $1.t }
                }
            }
        }
    }
}

/// Фигуры ручной маски поверх кадра: двигать, растягивать за угол, поворачивать, рисовать свою
/// Пока в окне просмотра правят маску или области эффекта, рамка клипа (размер, обрезка, геометрия) выключена:
/// иначе её ручки постоянно цепляют вместо ручек маски
struct MHandleGate: ViewModifier {
    @ObservedObject var m: MontageModel
    let hides: Bool      // ручки в кадре прячутся, кнопки под кадром — гаснут
    @ObservedObject var fx = MFxPanelState.shared
    @ObservedObject var hand = MHandState.shared
    @ObservedObject var shown = MViewTime.shared
    @AppStorage("montageInspectorOpen") private var openSections = ""

    private var busy: Bool {
        guard m.sourcePath == nil, let c = m.selected else { return false }
        if fx.open, let itID = fx.item, let it = c.fxStack?.first(where: { $0.id == itID }),
           !it.regions.isEmpty || fx.drawing == itID, c.adj == true || m.shownLocal(c) != nil { return true }
        guard c.kind == .video, m.shownLocal(c) != nil else { return false }
        if hand.drawing == c.id { return true }
        return hand.edit && c.amask?.hand?.isEmpty == false && openSections.split(separator: ",").contains("handmask")
    }

    @ViewBuilder func body(content: Content) -> some View {
        if hides {
            if !busy { content }
        } else {
            content.disabled(busy)
        }
    }
}

struct MHandMaskLayer: View {
    @ObservedObject var m: MontageModel
    @ObservedObject var st = MHandState.shared
    @ObservedObject var shown = MViewTime.shared      // перерисовка, когда в окне другой кадр
    let id: UUID

    @State private var live: (id: UUID, key: MHandKey)?
    @State private var freehand: [CGPoint] = []
    @State private var moved = false
    @AppStorage("montageInspectorOpen") private var openSections = ""
    private let space = "mhandmask"

    /// Маску правят, пока раскрыт раздел «Ручная маска» и включено «Править в окне просмотра»
    private var editing: Bool { st.edit && openSections.split(separator: ",").contains("handmask") }

    var body: some View {
        if let c = m.clip(id), c.kind == .video, st.drawing == id || c.amask?.hand?.isEmpty == false, let local = m.shownLocal(c) {
            GeometryReader { g in
                let (tr, warp) = transform(c, g.size, local: local)
                let srcT = c.inPoint + local * c.speed
                let W = Double(c.amask?.w ?? 1000), H = Double(c.amask?.h ?? Int(1000 / max(0.2, m.aspect(of: c))))
                let toView = CGAffineTransform(scaleX: CGFloat(1 / W), y: CGFloat(1 / H)).concatenating(tr)
                ZStack(alignment: .topLeading) {
                    ForEach(Array((c.amask?.hand ?? []).enumerated()), id: \.element.id) { j, s in
                        if editing { shapeView(s, j, W: W, H: H, toView: toView, warp: warp, t: srcT) }
                        else { hint(s, j, W: W, H: H, toView: toView, warp: warp, t: srcT) }
                    }
                    if st.drawing == id { drawLayer(tr, warp) }
                }
                .frame(width: g.size.width, height: g.size.height, alignment: .topLeading)
                .coordinateSpace(name: space)
            }
        }
    }

    /// Доли «родного» кадра клипа → точки окна: отражение, поворот, обрезка и место клипа
    private func transform(_ c: MClip, _ size: CGSize, local: Double) -> (CGAffineTransform, MViewWarp) {
        let W = CGFloat(m.project.width), H = CGFloat(m.project.height)
        let s = min(size.width / W, size.height / H)
        let ox = (size.width - W * s) / 2, oy = (size.height - H * s) / 2
        let a = m.frameRect(c, local: local) ?? CGRect(x: 0, y: 0, width: W, height: H)
        let area = CGRect(x: ox + a.minX * s, y: oy + a.minY * s, width: max(1, a.width * s), height: max(1, a.height * s))
        let cr = m.cropAt(c, local: local)
        func f(_ u0: CGFloat, _ v0: CGFloat) -> CGPoint {
            var u = u0, v = v0
            if c.flipH == true { u = 1 - u }
            if c.flipV == true { v = 1 - v }
            switch (c.rot ?? 0) % 4 {
            case 1: (u, v) = (1 - v, u)
            case 2: (u, v) = (1 - u, 1 - v)
            case 3: (u, v) = (v, 1 - u)
            default: break
            }
            if let k = cr, k.isActive {
                u = (u - CGFloat(k.l)) / CGFloat(max(0.1, 1 - k.l - k.r))
                v = (v - CGFloat(k.t)) / CGFloat(max(0.1, 1 - k.t - k.b))
            }
            return CGPoint(x: area.minX + u * area.width, y: area.minY + v * area.height)
        }
        let o = f(0, 0), x = f(1, 0), y = f(0, 1)
        return (CGAffineTransform(a: x.x - o.x, b: x.y - o.y, c: y.x - o.x, d: y.y - o.y, tx: o.x, ty: o.y), m.viewWarp(c, area: area, local: local))
    }

    /// Вне правки — только едва заметный контур с номером: видно, где какая маска, но тронуть нельзя
    private func hint(_ s: MHandShape, _ j: Int, W: Double, H: Double, toView: CGAffineTransform, warp: MViewWarp, t: Double) -> some View {
        let k = MHand.value(s, t)
        var tv = toView
        let p = MHand.path(s, k, W, H)
        let col = MFxStack.regionColor(j)
        return ZStack(alignment: .topLeading) {
            warp.path(p.copy(using: &tv) ?? p).stroke(col, style: StrokeStyle(lineWidth: 1.5, dash: [5, 4]))
                .shadow(color: .black.opacity(0.9), radius: 1)
            Text("\(j + 1)").font(.system(size: 10, weight: .bold)).foregroundColor(col)
                .padding(.horizontal, 5).padding(.vertical, 1)
                .background(Capsule().fill(Color.black.opacity(0.55)))
                .position(warp.map(CGPoint(x: k.x * W, y: k.y * H).applying(toView)))
        }
        .opacity(0.9)
        .allowsHitTesting(false)
    }

    private func shapeView(_ s: MHandShape, _ j: Int, W: Double, H: Double, toView: CGAffineTransform, warp: MViewWarp, t: Double) -> some View {
        let k = (live?.id == s.id) ? live!.key : MHand.value(s, t)
        let sel = st.selected == s.id
        let col = MFxStack.regionColor(j)
        var tv = toView
        let p = MHand.path(s, k, W, H)
        let shown = warp.path(p.copy(using: &tv) ?? p)
        let a = k.ang * .pi / 180
        // точка фигуры: dx, dy — в половинах её ширины и высоты от центра
        func at(_ dx: Double, _ dy: Double) -> CGPoint {
            let px = dx * k.w * W / 2, py = dy * k.h * H / 2
            return warp.map(CGPoint(x: k.x * W + px * cos(a) - py * sin(a), y: k.y * H + px * sin(a) + py * cos(a)).applying(toView))
        }
        let corner = at(1, 1), top = at(0, -1), knob = at(0, -1.35)
        let back = toView.inverted()
        return ZStack(alignment: .topLeading) {
            shown.stroke(col, style: StrokeStyle(lineWidth: sel ? 3 : 2, dash: sel ? [] : [7, 4]))
                .shadow(color: .black.opacity(0.8), radius: 1)
            shown.fill(Color.white.opacity(0.001))
                .gesture(DragGesture(minimumDistance: 2, coordinateSpace: .named(space))
                    .onChanged { v in
                        st.selected = s.id
                        let d0 = warp.unmap(v.startLocation).applying(back), d1 = warp.unmap(v.location).applying(back)
                        var n = MHand.value(s, t)
                        n.x += Double(d1.x - d0.x) / W; n.y += Double(d1.y - d0.y) / H
                        live = (s.id, n)
                    }
                    .onEnded { _ in commit(s.id) })
                .onTapGesture { st.selected = s.id }
            if sel {
                Path { q in q.move(to: top); q.addLine(to: knob) }.stroke(col, lineWidth: 1.5)
                Circle().fill(col).overlay(Circle().stroke(Color.black, lineWidth: 1))
                    .frame(width: 12, height: 12).position(knob)
                    .gesture(DragGesture(minimumDistance: 1, coordinateSpace: .named(space))
                        .onChanged { v in
                            let q = warp.unmap(v.location).applying(back)
                            var n = MHand.value(s, t)
                            var deg = atan2(Double(q.y) - n.y * H, Double(q.x) - n.x * W) * 180 / .pi + 90
                            // без лишнего оборота: от прежнего угла по кратчайшему пути
                            deg -= 360 * ((deg - n.ang) / 360).rounded()
                            n.ang = deg
                            live = (s.id, n)
                        }
                        .onEnded { _ in commit(s.id) })
                Rectangle().fill(col).overlay(Rectangle().stroke(Color.black, lineWidth: 1))
                    .frame(width: 11, height: 11).position(corner)
                    .gesture(DragGesture(minimumDistance: 1, coordinateSpace: .named(space))
                        .onChanged { v in
                            let q = warp.unmap(v.location).applying(back)
                            var n = MHand.value(s, t)
                            let ca = cos(n.ang * .pi / 180), sa = sin(n.ang * .pi / 180)
                            let dx = Double(q.x) - n.x * W, dy = Double(q.y) - n.y * H
                            n.w = max(0.01, 2 * abs(dx * ca + dy * sa) / W)
                            n.h = max(0.01, 2 * abs(dy * ca - dx * sa) / H)
                            live = (s.id, n)
                        }
                        .onEnded { _ in commit(s.id) })
            }
            HStack(spacing: 3) {
                Text("\(j + 1)").font(.system(size: 11, weight: .bold))
                if s.keys.count > 1 { Image(systemName: "diamond.fill").font(.system(size: 7)) }
            }
            .foregroundColor(.black)
            .padding(.horizontal, 6).padding(.vertical, 2)
            .background(Capsule().fill(col))
            .position(warp.map(CGPoint(x: k.x * W, y: k.y * H).applying(toView)))
            .allowsHitTesting(false)
        }
    }

    private func commit(_ shape: UUID) {
        if let l = live, l.id == shape {
            let n = l.key
            m.checkpoint()
            m.handSet(id, shape) { k in k.x = n.x; k.y = n.y; k.w = n.w; k.h = n.h; k.ang = n.ang }
        }
        live = nil
    }

    private func drawLayer(_ tr: CGAffineTransform, _ warp: MViewWarp) -> some View {
        let inv = tr.inverted()
        func back(_ p: CGPoint) -> CGPoint { warp.unmap(p).applying(inv) }
        func fwd(_ p: CGPoint) -> CGPoint { warp.map(p.applying(tr)) }
        let pts = (st.draft + freehand).map { fwd($0) }
        return ZStack(alignment: .topLeading) {
            Color.black.opacity(0.12)
                .gesture(DragGesture(minimumDistance: 0, coordinateSpace: .named(space))
                    .onChanged { v in
                        if !moved, hypot(v.translation.width, v.translation.height) < 4 { return }
                        if !moved { moved = true; freehand = [back(v.startLocation)] }
                        if let l = freehand.last.map({ fwd($0) }), hypot(v.location.x - l.x, v.location.y - l.y) >= 5 { freehand.append(back(v.location)) }
                    }
                    .onEnded { v in
                        if moved {
                            let start = st.draft.isEmpty
                            st.draft += freehand; freehand = []; moved = false
                            if start { m.handFinishDrawing() }          // одна линия от руки замыкается сама
                        } else if st.draft.count >= 3, let f = st.draft.first.map({ fwd($0) }), hypot(v.location.x - f.x, v.location.y - f.y) < 10 {
                            m.handFinishDrawing()
                        } else {
                            st.draft.append(back(v.location))
                        }
                    })
            if let first = pts.first {
                Path { q in q.move(to: first); for p in pts.dropFirst() { q.addLine(to: p) } }.stroke(Color.cyan, lineWidth: 2.5).allowsHitTesting(false)
                Circle().fill(Color.cyan).frame(width: 12, height: 12).position(first).allowsHitTesting(false)
            }
            Text(T("Обведите фигуру мышкой или щёлкайте по углам; замкнуть — щелчок по первой точке"))
                .font(.system(size: 11)).foregroundColor(.white).padding(6).background(Color.black.opacity(0.65)).cornerRadius(6)
                .padding(8).allowsHitTesting(false)
        }
    }
}
