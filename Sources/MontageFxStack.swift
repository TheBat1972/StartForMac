import Foundation
import AppKit
import SwiftUI
import CoreImage

// «Панель эффектов»: стопка эффектов у клипа (видео, картинка) или у корректирующего слоя. Каждый эффект действует на весь кадр
// или только в своих областях (прямоугольники и овалы, можно несколько; «наоборот» — везде, кроме них), с мягким краем.
// Сборка — ffmpeg (MFxStack.lines), просмотр — движок Core Image (MFxStack.applyCI) по тем же правилам.
// Цветовые эффекты строятся из тех же фильтров, что и цвет корректирующего слоя (MontageRender.adjustmentFilters / MEngineFx.adjust),
// стили — из MFx.lookLines (у клипа с ними просмотр «запекается»).

/// Один эффект стопки
struct MFxItem: Codable, Identifiable, Equatable {
    var id = UUID()
    var kind: String = "blur"          // вид (MFxKind), стиль — "look:N"
    var on: Bool = true
    var amount: Double = 0.5           // сила или значение (диапазон — у вида)
    var regions: [MFxRegion] = []      // пусто — весь кадр
    var invert: Bool = false           // везде, кроме областей
    var feather: Double = 0.2          // мягкость края областей, 0…1
}

/// Область эффекта: в долях кадра клипа (у корректирующего слоя — кадра проекта); x, y — центр, w, h — размер
struct MFxRegion: Codable, Identifiable, Equatable {
    var id = UUID()
    var ellipse: Bool = false
    var keys: [MFxRKey] = [MFxRKey()]  // один ключ — область стоит на месте
}

/// Положение области в момент t от начала клипа, секунды
struct MFxRKey: Codable, Equatable {
    var t: Double = 0
    var x: Double = 0.5
    var y: Double = 0.5
    var w: Double = 0.4
    var h: Double = 0.4
}

enum MFxKind {
    struct Info {
        let range: ClosedRange<Double>
        let def: Double
        let fmt: (Double) -> String
    }

    static let blurGroup = ["blur", "mosaic", "sharpen"]
    static let colorGroup = ["exposure", "brightness", "contrast", "saturation", "bw", "warmth", "hue"]

    static func lookIndex(_ k: String) -> Int? {
        guard k.hasPrefix("look:"), let i = Int(k.dropFirst(5)), let l = MLook(rawValue: i), l != .none else { return nil }
        return i
    }

    static func title(_ k: String) -> String {
        if let i = lookIndex(k), let l = MLook(rawValue: i) { return T("Стиль") + ": " + l.title }
        switch k {
        case "blur": return T("Размытие")
        case "mosaic": return T("Мозаика")
        case "sharpen": return T("Резкость")
        case "exposure": return T("Экспозиция")
        case "brightness": return T("Яркость")
        case "contrast": return T("Контраст")
        case "saturation": return T("Цветность")
        case "bw": return T("Чёрно-белое")
        case "warmth": return T("Теплота")
        case "hue": return T("Оттенок")
        default: return k
        }
    }

    static func icon(_ k: String) -> String {
        if lookIndex(k) != nil { return "camera.filters" }
        switch k {
        case "blur": return "drop"
        case "mosaic": return "square.grid.3x3"
        case "sharpen": return "triangle"
        case "exposure", "brightness": return "sun.max"
        case "contrast": return "circle.lefthalf.filled"
        case "saturation": return "paintpalette"
        case "bw": return "circle.righthalf.filled"
        case "warmth": return "thermometer"
        case "hue": return "dial.min"
        default: return "sparkles"
        }
    }

    static func info(_ k: String) -> Info {
        let pct: (Double) -> String = { "\(Int(($0 * 100).rounded()))%" }
        switch k {
        case "exposure": return Info(range: -3...3, def: 1, fmt: { String(format: "%+.1f", $0) })
        case "brightness": return Info(range: -1...1, def: 0.3, fmt: pct)
        case "contrast": return Info(range: 0.2...2, def: 1.3, fmt: pct)
        case "saturation": return Info(range: 0...3, def: 1.5, fmt: pct)
        case "bw": return Info(range: 0...1, def: 1, fmt: pct)
        case "warmth": return Info(range: -1...1, def: 0.4, fmt: pct)
        case "hue": return Info(range: -180...180, def: 30, fmt: { "\(Int($0.rounded()))°" })
        case "blur": return Info(range: 0...1, def: 0.4, fmt: pct)
        case "mosaic": return Info(range: 0...1, def: 0.5, fmt: pct)
        case "sharpen": return Info(range: 0...1, def: 0.5, fmt: pct)
        default: return Info(range: 0...1, def: 1, fmt: pct)        // стиль: сила
        }
    }

    /// Цветовой эффект как цвет корректирующего слоя
    static func adj(_ it: MFxItem) -> MColorAdj {
        var k = MColorAdj()
        let a = it.amount
        switch it.kind {
        case "blur": k.blur = max(0, a) * 20
        case "mosaic": k.mosaic = max(0, min(1, a))
        case "sharpen": k.sharpness = max(0, a) * 2
        case "exposure": k.exposure = a
        case "brightness": k.brightness = a
        case "contrast": k.contrast = a
        case "saturation": k.saturation = a
        case "bw": k.saturation = max(0, 1 - a)
        case "warmth": k.warmth = a
        case "hue": k.hue = a
        default: break
        }
        return k
    }
}

enum MFxStack {
    static func supports(_ c: MClip) -> Bool { c.kind == .video || c.kind == .image || (c.kind == .title && c.adj == true && c.hide == nil) }

    /// Включённые эффекты, которые действуют на этот клип (стили — только у видео и картинок)
    static func active(_ c: MClip) -> [MFxItem] {
        guard supports(c) else { return [] }
        return (c.fxStack ?? []).filter { $0.on && (c.adj != true || MFxKind.lookIndex($0.kind) == nil) }
    }

    /// Стиль движок просмотра сам не рисует: клип «запекается»
    static func needsBake(_ c: MClip) -> Bool {
        c.adj != true && active(c).contains { MFxKind.lookIndex($0.kind) != nil }
    }

    static func sorted(_ r: MFxRegion) -> [MFxRKey] {
        r.keys.isEmpty ? [MFxRKey()] : r.keys.sorted { $0.t < $1.t }
    }

    // MARK: сборка (ffmpeg)

    /// Значение ключей во времени — дерево условий (log N шагов), между ключами по прямой
    static func lerp(_ ks: [MFxRKey], _ loc: String, n: (Double) -> String, _ f: (MFxRKey) -> Double) -> String {
        if ks.count == 1 { return "(\(n(f(ks[0]))))" }
        func seg(_ i: Int) -> String {
            let a = ks[i], b = ks[i + 1]
            return "(\(n(f(a)))+(\(n(f(b) - f(a))))*clip((\(loc)-\(n(a.t)))/\(n(max(0.001, b.t - a.t))),0,1))"
        }
        func tree(_ lo: Int, _ hi: Int) -> String {
            if lo == hi { return seg(lo) }
            let mid = (lo + hi) / 2
            return "if(lt(\(loc),\(n(ks[mid + 1].t))),\(tree(lo, mid)),\(tree(mid + 1, hi)))"
        }
        return tree(0, ks.count - 2)
    }

    /// Маска эффекта формулой geq (0…1); nil — весь кадр
    static func maskExpr(_ it: MFxItem, loc: String, n: (Double) -> String) -> String? {
        guard !it.regions.isEmpty else { return nil }
        let soft = n(0.01 + max(0, min(1, it.feather)) * 0.5)
        let parts: [String] = it.regions.map { r in
            let ks = sorted(r)
            let cx = lerp(ks, loc, n: n) { $0.x }, cy = lerp(ks, loc, n: n) { $0.y }
            let hw = lerp(ks, loc, n: n) { max(0.01, $0.w) / 2 }, hh = lerp(ks, loc, n: n) { max(0.01, $0.h) / 2 }
            let dx = "(((X+0.5)/W-\(cx))/\(hw))", dy = "(((Y+0.5)/H-\(cy))/\(hh))"
            let d = r.ellipse ? "hypot(\(dx),\(dy))" : "max(abs(\(dx)),abs(\(dy)))"
            return "clip((1-\(d))/\(soft),0,1)"
        }
        var u = parts[0]
        for p in parts.dropFirst() { u = "max(\(u),\(p))" }
        return it.invert ? "(1-\(u))" : u
    }

    /// Строки схемы: вход inL, выход outL. loc — время от начала клипа в выражении geq (через T)
    static func lines(_ c: MClip, items: [MFxItem], tag: String, inL: String, outL: String, loc: String, kw: Double,
                      n: (Double) -> String) -> [String] {
        guard !items.isEmpty else { return ["[\(inL)]null[\(outL)]"] }
        var out: [String] = []
        var cur = inL
        for (i, it) in items.enumerated() {
            let t = "\(tag)f\(i)", nxt = i == items.count - 1 ? outL : "\(tag)n\(i)"
            let mask = maskExpr(it, loc: loc, n: n)
            out.append("[\(cur)]format=gbrap,split=\(mask == nil ? 2 : 3)[\(t)a][\(t)b]" + (mask == nil ? "" : "[\(t)m]"))
            if let li = MFxKind.lookIndex(it.kind) {
                var k = MColorAdj()
                k.look = li
                k.lookAmount = max(0, min(1, it.amount))
                out += MFx.lookLines(k, tag: "\(t)L", inL: "\(t)b", outL: "\(t)e0", kw: kw, n: n, hasMedian: false)
            } else {
                var tc = c
                tc.color = MFxKind.adj(it); tc.vignette = nil; tc.keys = nil
                let fl = MontageRender.adjustmentFilters(tc, n: n)
                out.append("[\(t)b]\(fl.isEmpty ? "null" : fl.joined(separator: ","))[\(t)e0]")
            }
            // размер после эффекта (мозаика) приводится к исходному
            out.append("[\(t)e0][\(t)a]scale2ref=flags=neighbor[\(t)e1][\(t)a1]")
            if let me = mask {
                // маска считается на кадре вчетверо меньше и растягивается
                out.append("[\(t)m]format=gray,scale=w='max(16,trunc(iw/4))':h='max(16,trunc(ih/4))',geq=lum='255*(\(me))'[\(t)m1]")
                out.append("[\(t)m1][\(t)a1]scale2ref=flags=bilinear[\(t)m2][\(t)a2]")
                out.append("[\(t)m2]format=gbrap[\(t)m3]")
                out.append("[\(t)e1]format=gbrap[\(t)e2]")
                out.append("[\(t)a2][\(t)e2][\(t)m3]maskedmerge[\(nxt)]")
            } else {
                out.append("[\(t)a1]nullsink")
                out.append("[\(t)e1]format=gbrap[\(nxt)]")
            }
            cur = nxt
        }
        return out
    }

    // MARK: просмотр (Core Image)

    static func rect(_ r: MFxRegion, _ local: Double) -> (x: Double, y: Double, w: Double, h: Double) {
        let ks = sorted(r)
        func lerp(_ f: (MFxRKey) -> Double) -> Double {
            guard ks.count > 1 else { return f(ks[0]) }
            if local <= ks[0].t { return f(ks[0]) }
            for i in 0..<(ks.count - 1) where local < ks[i + 1].t {
                let a = ks[i], b = ks[i + 1]
                return f(a) + (f(b) - f(a)) * min(1, max(0, (local - a.t) / max(0.001, b.t - a.t)))
            }
            return f(ks[ks.count - 1])
        }
        return (lerp { $0.x }, lerp { $0.y }, lerp { $0.w }, lerp { $0.h })
    }

    /// Маска эффекта на кадр ext; nil — весь кадр
    static func maskCI(_ it: MFxItem, local: Double, ext: CGRect) -> CIImage? {
        guard !it.regions.isEmpty else { return nil }
        let mw = max(16, Int(ext.width) / 4), mh = max(16, Int(ext.height) / 4)
        let soft = 0.01 + max(0, min(1, it.feather)) * 0.5
        let rs = it.regions.map { r -> (Bool, Double, Double, Double, Double) in
            let q = rect(r, local)
            return (r.ellipse, q.x, q.y, max(0.01, q.w) / 2, max(0.01, q.h) / 2)
        }
        var px = [UInt8](repeating: 0, count: mw * mh)
        for y in 0..<mh {
            let fy = (Double(y) + 0.5) / Double(mh)
            for x in 0..<mw {
                let fx = (Double(x) + 0.5) / Double(mw)
                var u = 0.0
                for r in rs {
                    let dx = (fx - r.1) / r.3, dy = (fy - r.2) / r.4
                    let d = r.0 ? (dx * dx + dy * dy).squareRoot() : max(abs(dx), abs(dy))
                    u = max(u, min(1, max(0, (1 - d) / soft)))
                }
                if it.invert { u = 1 - u }
                px[y * mw + x] = UInt8(u * 255)
            }
        }
        guard let m = MEngineFx.grayImage(px, w: mw, h: mh) else { return nil }
        return m.transformed(by: CGAffineTransform(scaleX: ext.width / CGFloat(mw), y: ext.height / CGFloat(mh)))
            .transformed(by: CGAffineTransform(translationX: ext.minX, y: ext.minY))
    }

    /// Стопка на кадре: effect — как эффект рисуется на всём кадре
    static func applyCI(_ im: CIImage, _ c: MClip, local: Double, effect: (MFxItem, CIImage) -> CIImage) -> CIImage {
        var out = im
        let ext = im.extent
        for it in active(c) where MFxKind.lookIndex(it.kind) == nil {
            let e = effect(it, out).cropped(to: ext)
            if let m = maskCI(it, local: local, ext: ext) {
                out = e.applyingFilter("CIBlendWithMask", parameters: [kCIInputBackgroundImageKey: out, kCIInputMaskImageKey: m]).cropped(to: ext)
            } else {
                out = e
            }
        }
        return out
    }

    /// Эффект у клипа (кадр клипа, до размера и места)
    static func applyClipCI(_ im: CIImage, _ c: MClip, local: Double, ratio: CGFloat) -> CIImage {
        applyCI(im, c, local: local) { it, src in
            var tc = c
            tc.color = MFxKind.adj(it); tc.vignette = nil; tc.keys = nil
            return MEngineColor.apply(src, tc, local: 0, ratio: ratio)
        }
    }

    /// Эффект у корректирующего слоя (всё, что собрано под ним)
    static func applyAdjCI(_ im: CIImage, _ c: MClip, local: Double, sc: MEngineScene) -> CIImage {
        applyCI(im, c, local: local) { it, src in
            var tc = c
            tc.color = MFxKind.adj(it); tc.vignette = nil; tc.keys = nil
            return MEngineFx.adjust(src, tc, sc: sc)
        }
    }
}

// MARK: правки

extension MontageModel {
    func fxStackEdit(_ id: UUID, _ f: (inout [MFxItem]) -> Void) {
        edit(id) { c in
            var s = c.fxStack ?? []
            f(&s)
            c.fxStack = s.isEmpty ? nil : s
        }
    }

    func fxItemEdit(_ id: UUID, _ item: UUID, _ f: (inout MFxItem) -> Void) {
        fxStackEdit(id) { s in
            if let i = s.firstIndex(where: { $0.id == item }) { f(&s[i]) }
        }
    }

    func fxAdd(_ id: UUID, kind: String) {
        checkpoint()
        var it = MFxItem()
        it.kind = kind
        it.amount = MFxKind.info(kind).def
        fxStackEdit(id) { $0.append(it) }
        MFxPanelState.shared.item = it.id
        MFxPanelState.shared.region = nil
    }

    func fxRemove(_ id: UUID, _ item: UUID) {
        checkpoint()
        fxStackEdit(id) { $0.removeAll { $0.id == item } }
    }

    func fxMove(_ id: UUID, _ item: UUID, by d: Int) {
        checkpoint()
        fxStackEdit(id) { s in
            guard let i = s.firstIndex(where: { $0.id == item }) else { return }
            let j = i + d
            guard j >= 0, j < s.count else { return }
            s.swapAt(i, j)
        }
    }

    func fxAddRegion(_ id: UUID, _ item: UUID, ellipse: Bool) {
        checkpoint()
        var r = MFxRegion()
        r.ellipse = ellipse
        // следующая область — чуть в стороне, чтобы не легла ровно на прежнюю
        let cnt = clip(id)?.fxStack?.first { $0.id == item }?.regions.count ?? 0
        let off = Double(cnt % 4) * 0.08
        r.keys = [MFxRKey(t: 0, x: 0.5 + off, y: 0.5 + off * 0.6, w: 0.35, h: 0.35)]
        fxItemEdit(id, item) { $0.regions.append(r) }
        MFxPanelState.shared.region = r.id
    }

    func fxRemoveRegion(_ id: UUID, _ item: UUID, _ region: UUID) {
        checkpoint()
        fxItemEdit(id, item) { $0.regions.removeAll { $0.id == region } }
    }

    /// Перенос области: пока ключ один — область стоит на новом месте всё время клипа; если ключей несколько, ставится ключ на указателе
    func fxSetRegion(_ id: UUID, _ item: UUID, _ region: UUID, x: Double, y: Double, w: Double, h: Double) {
        guard let c = clip(id) else { return }
        let t = keyLocal(c)
        fxItemEdit(id, item) { it in
            guard let i = it.regions.firstIndex(where: { $0.id == region }) else { return }
            var ks = it.regions[i].keys
            let nk = MFxRKey(t: t, x: min(1.2, max(-0.2, x)), y: min(1.2, max(-0.2, y)), w: min(2, max(0.02, w)), h: min(2, max(0.02, h)))
            if ks.count <= 1 {
                var k = nk
                k.t = ks.first?.t ?? 0
                ks = [k]
            } else {
                ks.removeAll { abs($0.t - t) < 0.05 }
                ks.append(nk)
                ks.sort { $0.t < $1.t }
            }
            it.regions[i].keys = ks
        }
    }
}

// MARK: окно

final class MFxPanelState: ObservableObject {
    static let shared = MFxPanelState()
    @Published var open = false
    @Published var item: UUID?          // раскрытый эффект: его области видны в окне просмотра
    @Published var region: UUID?        // выбранная область
}

final class MFxPanelWindow: NSObject, NSWindowDelegate {
    static let shared = MFxPanelWindow()
    private var window: NSWindow?

    func show(_ m: MontageModel) {
        MFxPanelState.shared.open = true
        if let w = window { w.makeKeyAndOrderFront(nil); return }
        let maxH = (NSScreen.main?.visibleFrame.height ?? 900) - 60
        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 380, height: min(640, maxH)),
                         styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
        w.title = T("Панель эффектов")
        w.contentView = NSHostingView(rootView: MFxPanelView(m: m, st: MFxPanelState.shared))
        w.minSize = NSSize(width: 340, height: 360)
        w.isReleasedWhenClosed = false
        w.level = .floating
        w.collectionBehavior = [.fullScreenAuxiliary, .moveToActiveSpace]
        w.delegate = self
        if !MWindowPlace.apply(w, "MontageFxPanel") { w.center() }
        window = w
        w.makeKeyAndOrderFront(nil)
    }

    func windowWillClose(_ notification: Notification) {
        window = nil
        MFxPanelState.shared.open = false
    }
}

struct MFxPanelView: View {
    @ObservedObject var m: MontageModel
    @ObservedObject var st: MFxPanelState

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let c = m.selected, MFxStack.supports(c) {
                HStack {
                    Text(c.name.isEmpty ? T("Клип") : c.name).font(.headline).lineLimit(1)
                    Spacer()
                    addMenu(c)
                }
                Text(c.adj == true ? T("Корректирующий слой: эффекты действуют на всё, что лежит под ним.")
                                   : T("Эффекты действуют на этот клип, сверху вниз по списку."))
                    .font(.caption).foregroundColor(.secondary).fixedSize(horizontal: false, vertical: true)
                let items = c.fxStack ?? []
                if items.isEmpty {
                    Spacer()
                    Text(T("Эффектов пока нет. Нажмите «Добавить эффект»."))
                        .foregroundColor(.secondary).frame(maxWidth: .infinity)
                    Spacer()
                } else {
                    ScrollView {
                        VStack(spacing: 6) {
                            ForEach(Array(items.enumerated()), id: \.element.id) { i, it in
                                card(c, it, index: i, count: items.count)
                            }
                        }
                    }
                }
            } else {
                Spacer()
                Text(T("Выберите на столе видео, картинку или корректирующий слой"))
                    .foregroundColor(.secondary).multilineTextAlignment(.center).frame(maxWidth: .infinity)
                Spacer()
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private func addMenu(_ c: MClip) -> some View {
        Menu {
            ForEach(MFxKind.blurGroup, id: \.self) { k in Button(MFxKind.title(k)) { m.fxAdd(c.id, kind: k) } }
            Divider()
            ForEach(MFxKind.colorGroup, id: \.self) { k in Button(MFxKind.title(k)) { m.fxAdd(c.id, kind: k) } }
            if c.adj != true {
                Divider()
                Menu(T("Стиль")) {
                    ForEach(MLook.allCases.filter { $0 != .none }) { l in
                        Button(l.title) { m.fxAdd(c.id, kind: "look:\(l.rawValue)") }
                    }
                }
            }
        } label: {
            Label(T("Добавить эффект"), systemImage: "plus")
        }
        .menuStyle(.borderlessButton).fixedSize()
    }

    @ViewBuilder
    private func card(_ c: MClip, _ it: MFxItem, index: Int, count: Int) -> some View {
        let open = st.item == it.id
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Toggle("", isOn: Binding(get: { it.on }, set: { v in m.fxItemEdit(c.id, it.id) { $0.on = v } }))
                    .toggleStyle(.checkbox).labelsHidden().help(T("Включить или выключить эффект"))
                Button {
                    st.item = open ? nil : it.id
                    st.region = nil
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: open ? "chevron.down" : "chevron.right").frame(width: 10)
                        Image(systemName: MFxKind.icon(it.kind))
                        Text(MFxKind.title(it.kind)).lineLimit(1)
                        if !it.regions.isEmpty {
                            Text("· " + T("Области") + ": \(it.regions.count)").foregroundColor(.secondary).lineLimit(1)
                        }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                Spacer(minLength: 4)
                Button { m.fxMove(c.id, it.id, by: -1) } label: { Image(systemName: "arrow.up") }
                    .buttonStyle(.plain).disabled(index == 0).help(T("Выше (раньше в цепочке)"))
                Button { m.fxMove(c.id, it.id, by: 1) } label: { Image(systemName: "arrow.down") }
                    .buttonStyle(.plain).disabled(index == count - 1).help(T("Ниже (позже в цепочке)"))
                Button {
                    mConfirmClear(Tf("Удалить эффект «%@»?", MFxKind.title(it.kind)),
                                  T("Эффект и его области будут удалены только у этого клипа. Вернуть можно сочетанием ⌘Z.")) {
                        m.fxRemove(c.id, it.id)
                    }
                } label: { Image(systemName: "trash") }
                    .buttonStyle(.plain).foregroundColor(.secondary).help(T("Удалить эффект"))
            }
            if open { details(c, it) }
        }
        .padding(8)
        .background(RoundedRectangle(cornerRadius: 6).fill(Color.primary.opacity(open ? 0.08 : 0.04)))
        .opacity(it.on ? 1 : 0.6)
    }

    @ViewBuilder
    private func details(_ c: MClip, _ it: MFxItem) -> some View {
        let inf = MFxKind.info(it.kind)
        let isLook = MFxKind.lookIndex(it.kind) != nil
        slider(isLook ? T("Сила") : T("Значение"), it.amount, inf.range, inf.fmt(it.amount), def: inf.def) { v in
            m.fxItemEdit(c.id, it.id) { $0.amount = v }
        }
        Divider()
        Text(T("Где действует")).font(.caption).foregroundColor(.secondary)
        if it.regions.isEmpty {
            Text(T("На весь кадр. Добавьте область, чтобы эффект действовал только в ней."))
                .font(.caption).foregroundColor(.secondary).fixedSize(horizontal: false, vertical: true)
        }
        ForEach(Array(it.regions.enumerated()), id: \.element.id) { j, r in
            HStack(spacing: 6) {
                Button { st.region = r.id } label: {
                    HStack(spacing: 4) {
                        Image(systemName: r.ellipse ? "circle" : "rectangle")
                        Text(T("Область") + " \(j + 1)")
                        if r.keys.count > 1 { Image(systemName: "diamond.fill").font(.system(size: 8)).foregroundColor(.secondary) }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .foregroundColor(st.region == r.id ? .accentColor : .primary)
                Spacer()
                Picker("", selection: Binding(get: { r.ellipse }, set: { v in
                    m.fxItemEdit(c.id, it.id) { x in if let k = x.regions.firstIndex(where: { $0.id == r.id }) { x.regions[k].ellipse = v } }
                })) {
                    Image(systemName: "rectangle").tag(false)
                    Image(systemName: "circle").tag(true)
                }
                .pickerStyle(.segmented).labelsHidden().frame(width: 70)
                .help(T("Прямоугольник или овал"))
                Button {
                    mConfirmClear(Tf("Удалить область %@?", "\(j + 1)"), T("Область будет удалена только у этого эффекта. Вернуть можно сочетанием ⌘Z.")) {
                        m.fxRemoveRegion(c.id, it.id, r.id)
                    }
                } label: { Image(systemName: "xmark.circle") }
                    .buttonStyle(.plain).foregroundColor(.secondary).help(T("Удалить область"))
            }
        }
        HStack(spacing: 8) {
            Button { m.fxAddRegion(c.id, it.id, ellipse: false) } label: { Label(T("Прямоугольник"), systemImage: "plus.rectangle") }
            Button { m.fxAddRegion(c.id, it.id, ellipse: true) } label: { Label(T("Овал"), systemImage: "plus.circle") }
        }
        .controlSize(.small)
        if !it.regions.isEmpty {
            slider(T("Мягкость края"), it.feather, 0...1, "\(Int((it.feather * 100).rounded()))%", def: 0.2) { v in
                m.fxItemEdit(c.id, it.id) { $0.feather = v }
            }
            Toggle(T("Наоборот: везде, кроме областей"), isOn: Binding(get: { it.invert }, set: { v in m.fxItemEdit(c.id, it.id) { $0.invert = v } }))
                .toggleStyle(.checkbox)
            Text(T("Области тянутся мышкой в окне просмотра, квадратик в углу меняет размер."))
                .font(.caption).foregroundColor(.secondary).fixedSize(horizontal: false, vertical: true)
        }
    }

    private func slider(_ title: String, _ v: Double, _ range: ClosedRange<Double>, _ text: String, def: Double,
                        _ set: @escaping (Double) -> Void) -> some View {
        HStack(spacing: 6) {
            Text(title).font(.caption).frame(width: 84, alignment: .leading).lineLimit(1).minimumScaleFactor(0.8)
            Slider(value: Binding(get: { v }, set: set), in: range)
            Text(text).mNum(10.5).lineLimit(1).minimumScaleFactor(0.8).frame(width: 44, alignment: .trailing)
            Button { set(def) } label: { Image(systemName: "arrow.counterclockwise") }
                .buttonStyle(.plain).frame(width: 16).foregroundColor(.secondary).help(T("Сбросить"))
        }
    }
}

// MARK: области в окне просмотра

/// Области раскрытого в «Панели эффектов» эффекта поверх кадра: тянутся мышкой, угловой квадратик меняет размер
struct MFxRegionLayer: View {
    @ObservedObject var m: MontageModel
    @ObservedObject var st = MFxPanelState.shared
    let id: UUID

    private struct Live { var id: UUID; var x, y, w, h: Double }
    @State private var live: Live?
    private let space = "mfxregions"

    var body: some View {
        if st.open, let c = m.clip(id), let itID = st.item, let it = c.fxStack?.first(where: { $0.id == itID }), !it.regions.isEmpty {
            GeometryReader { g in
                let W = CGFloat(m.project.width), H = CGFloat(m.project.height)
                let s = min(g.size.width / W, g.size.height / H)
                let ox = (g.size.width - W * s) / 2, oy = (g.size.height - H * s) / 2
                let area = c.adj == true ? CGRect(x: 0, y: 0, width: W, height: H) : (m.frameRect(c) ?? CGRect(x: 0, y: 0, width: W, height: H))
                let ax = ox + area.minX * s, ay = oy + area.minY * s, aw = max(1, area.width * s), ah = max(1, area.height * s)
                let local = m.keyLocal(c)
                ZStack(alignment: .topLeading) {
                    ForEach(it.regions) { r in
                        regionView(c.id, it.id, r, local: local, ax: ax, ay: ay, aw: aw, ah: ah)
                    }
                }
                .coordinateSpace(name: space)
            }
            .help(T("Тяните область мышкой; квадратик в углу меняет размер. Если у области несколько ключей, перенос ставит ключ на указателе."))
        }
    }

    private func regionView(_ cid: UUID, _ iid: UUID, _ r: MFxRegion, local: Double, ax: CGFloat, ay: CGFloat, aw: CGFloat, ah: CGFloat) -> some View {
        let b = MFxStack.rect(r, local)
        let cur = (live?.id == r.id) ? (live!.x, live!.y, live!.w, live!.h) : (b.x, b.y, b.w, b.h)
        let rw = CGFloat(cur.2) * aw, rh = CGFloat(cur.3) * ah
        let rx = ax + CGFloat(cur.0) * aw - rw / 2, ry = ay + CGFloat(cur.1) * ah - rh / 2
        let sel = st.region == r.id
        let style = StrokeStyle(lineWidth: sel ? 2 : 1.5, dash: sel ? [] : [6, 4])
        let col = sel ? Color.yellow : Color.white
        return ZStack(alignment: .topLeading) {
            Group {
                if r.ellipse { Ellipse().stroke(col, style: style) } else { Rectangle().stroke(col, style: style) }
            }
            .shadow(color: .black.opacity(0.8), radius: 1)
            .background(Color.white.opacity(0.001))
            .frame(width: max(4, rw), height: max(4, rh))
            .offset(x: rx, y: ry)
            .gesture(DragGesture(minimumDistance: 2, coordinateSpace: .named(space))
                .onChanged { v in
                    if st.region != r.id { st.region = r.id }
                    live = Live(id: r.id, x: b.x + Double(v.translation.width / aw), y: b.y + Double(v.translation.height / ah), w: b.w, h: b.h)
                }
                .onEnded { _ in
                    if let l = live { m.fxSetRegion(cid, iid, r.id, x: l.x, y: l.y, w: l.w, h: l.h) }
                    live = nil
                })
            .onTapGesture { st.region = r.id }
            Rectangle().fill(Color.white).overlay(Rectangle().stroke(Color.black, lineWidth: 1))
                .frame(width: 11, height: 11)
                .offset(x: rx + rw - 5.5, y: ry + rh - 5.5)
                .gesture(DragGesture(minimumDistance: 1, coordinateSpace: .named(space))
                    .onChanged { v in
                        if st.region != r.id { st.region = r.id }
                        live = Live(id: r.id, x: b.x, y: b.y,
                                    w: max(0.03, b.w + 2 * Double(v.translation.width / aw)), h: max(0.03, b.h + 2 * Double(v.translation.height / ah)))
                    }
                    .onEnded { _ in
                        if let l = live { m.fxSetRegion(cid, iid, r.id, x: l.x, y: l.y, w: l.w, h: l.h) }
                        live = nil
                    })
        }
    }
}
