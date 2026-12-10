// MontageTitleLayer.swift — простые титры и субтитры в просмотре рисуются слоем поверх плеера, а не вшиваются в куски ffmpeg.
// Правка текста, места, размера, цвета и длительности такого титра ничего не пересобирает: меняется только слой.
// Вывод в файл по-прежнему рисует титры ffmpeg — это эталон. Всё, что слой не умеет (анимация, поворот, плашка, подложка, бегущая строка,
// ключи движения, цвет с прозрачностью, титр под другим клипом), остаётся на прежнем пути и вшивается в кусок.
import SwiftUI
import AppKit
import CoreText

/// Цвет титра по имени ffmpeg или 0xRRGGBB; nil — слой такой цвет не знает, титр остаётся на прежнем пути
enum MTitleLayerColor {
    static func parse(_ s: String) -> NSColor? {
        if s.hasPrefix("0x") || s.hasPrefix("#") {
            let h = s.hasPrefix("#") ? String(s.dropFirst()) : String(s.dropFirst(2))
            guard h.count == 6, let v = UInt32(h, radix: 16) else { return nil }
            return NSColor(srgbRed: CGFloat((v >> 16) & 255) / 255, green: CGFloat((v >> 8) & 255) / 255, blue: CGFloat(v & 255) / 255, alpha: 1)
        }
        let t: [String: (Double, Double, Double)] = [
            "white": (1, 1, 1), "black": (0, 0, 0), "gray": (0.502, 0.502, 0.502), "red": (1, 0, 0), "orange": (1, 0.647, 0),
            "yellow": (1, 1, 0), "lime": (0, 1, 0), "green": (0, 0.502, 0), "cyan": (0, 1, 1), "blue": (0, 0, 1),
            "navy": (0, 0, 0.502), "purple": (0.502, 0, 0.502), "magenta": (1, 0, 1), "pink": (1, 0.753, 0.796),
            "brown": (0.647, 0.165, 0.165), "gold": (1, 0.843, 0)]
        guard let c = t[s] else { return nil }
        return NSColor(srgbRed: CGFloat(c.0), green: CGFloat(c.1), blue: CGFloat(c.2), alpha: 1)
    }
}

extension MontageModel {
    /// Слой титров включён (по умолчанию да). Выключить: defaults write <bundle> montageTitleLayer -bool NO
    static var titleLayerEnabled: Bool { UserDefaults.standard.object(forKey: "montageTitleLayer") as? Bool ?? true }

    /// То, что видно в окне просмотра, без пересчёта нормализации: из него слой берёт свои титры
    var layerBaseProject: MProject {
        guard soloMode, selection != nil else { return project }
        var p = project
        let ids = Set(selectedIDs)
        p.clips = p.clips.filter { ids.contains($0.id) }
        return p
    }

    /// Просмотр без титров слоя (они рисуются поверх плеера); кусок и ключ куска от них не зависят
    func previewKey(_ p: MProject) -> MProject {
        Self.previewProjection(titlesInLayer ? Self.stripLayerTitles(p) : p)
    }

    static func stripLayerTitles(_ p: MProject) -> MProject {
        let ids = layerTitleIDs(p)
        guard !ids.isEmpty else { return p }
        var q = p
        q.clips.removeAll { ids.contains($0.id) }
        return q
    }

    /// Клип, поверх которого идёт переход (как в сборке: на той же дорожке, а если там никого нет — на другой дорожке видео или картинка)
    private static func layerPrev(_ c: MClip, _ all: [MClip]) -> MClip? {
        if let p = all.filter({ $0.track == c.track && $0.isVisual && $0.id != c.id && $0.start < c.start && $0.end > c.start + 0.001 })
            .max(by: { $0.start < $1.start }) { return p }
        guard c.kind == .video || c.kind == .image else { return nil }
        return all.filter { $0.id != c.id && $0.track != c.track && ($0.kind == .video || $0.kind == .image)
                && $0.start < c.start - 0.001 && $0.end > c.start + 0.05 && $0.end <= c.end + 0.001 }
            .max(by: { $0.end < $1.end })
    }

    /// Какие титры рисует слой: простые (текст, цвет, контур, тень, затухание), лежащие выше всего, что с ними пересекается по времени,
    /// и не выходящие за конец остального монтажа
    static func layerTitleIDs(_ p: MProject) -> Set<UUID> {
        guard titleLayerEnabled else { return [] }
        let hidden = Set(p.hideTracks ?? []), solo = Set(p.soloVideoTracks ?? [])
        func visible(_ c: MClip) -> Bool {
            let tn = MTracks.name(c.track)
            return solo.isEmpty ? !hidden.contains(tn) : solo.contains(tn)
        }
        let cand = p.clips.filter { c in
            guard c.kind == .title, c.adj != true, c.plate == nil, c.hide == nil, c.crawl != true, c.boxColor == nil, c.off != true,
                  (c.keys ?? []).isEmpty, abs(c.angle ?? 0) <= 0.05, c.animIn == nil, c.animOut == nil, c.transition == .none,
                  !c.text.isEmpty, c.duration > 0.05, MTitleLayerColor.parse(c.textColor) != nil else { return false }
            if let ow = c.outline, ow > 0, MTitleLayerColor.parse(c.outlineColor ?? "black") == nil { return false }
            return visible(c)
        }
        guard !cand.isEmpty else { return [] }
        let others = p.clips.filter { $0.isVisual && $0.off != true && visible($0) }
        var ids = Set(cand.map { $0.id })
        var changed = true
        while changed {
            changed = false
            let baseEnd = p.clips.filter { !ids.contains($0.id) }.map { $0.end }.max() ?? 0
            for c in cand where ids.contains(c.id) {
                // за концом остального монтажа: старому пути (куски ffmpeg) нужен титр в куске, новый движок рисует слой на всю длину
                var bad = !MEngine.enabled && c.end > baseEnd + 0.01
                if !bad {
                    bad = others.contains { o in
                        guard o.id != c.id, !ids.contains(o.id), o.start < c.end - 0.001, o.end > c.start + 0.001 else { return false }
                        var tr = o.track
                        if o.transition != .none, let pr = layerPrev(o, p.clips), pr.track > o.track { tr = pr.track }
                        return tr >= c.track
                    }
                }
                if bad { ids.remove(c.id); changed = true }
            }
        }
        return ids
    }
}

/// Размеры и шрифт титра для слоя; считаются один раз на сочетание текста, шрифта и размера
struct MTitleMetrics {
    var font: CTFont
    var px: CGFloat
    var top: CGFloat       // от верха текста (самой высокой буквы) до базовой линии первой строки
    var asc: CGFloat       // подъём шрифта: так SwiftUI ставит первую строку
}

enum MTitleMetricsCache {
    private static var store: [String: MTitleMetrics] = [:]
    static func get(_ c: MClip, H: CGFloat) -> MTitleMetrics {
        let px = CGFloat(max(8, (Double(H) * c.textSize).rounded(.down)))
        let key = "\(c.fontName ?? "")|\(c.bold == true)|\(c.italic == true)|\(px)|\(c.text)"
        if let m = store[key] { return m }
        var font: CTFont = CTFontCreateWithName("Helvetica" as CFString, px, nil)
        if let path = MFonts.file(family: c.fontName, bold: c.bold == true, italic: c.italic == true) ?? MontageRender.fontPath(),
           let ds = CTFontManagerCreateFontDescriptorsFromURL(URL(fileURLWithPath: path) as CFURL) as? [CTFontDescriptor], let d = ds.first {
            font = CTFontCreateWithFontDescriptor(d, px, nil)
        }
        var top: CGFloat = 0
        for l in c.text.components(separatedBy: "\n") {
            let attr = NSAttributedString(string: l.isEmpty ? " " : l, attributes: [NSAttributedString.Key(kCTFontAttributeName as String): font])
            let r = CTLineGetBoundsWithOptions(CTLineCreateWithAttributedString(attr), .useGlyphPathBounds)
            top = max(top, r.maxY)
        }
        let asc = CTFontGetAscent(font)
        if top < 1 { top = asc * 0.7 }
        let m = MTitleMetrics(font: font, px: px, top: top, asc: asc)
        if store.count > 300 { store.removeAll() }
        store[key] = m
        return m
    }
}

/// Слой титров над кадром просмотра: те же шрифт, размер, место, цвет, контур, тень и затухание, что у ffmpeg
struct MTitleOverlay: View {
    @ObservedObject var m: MontageModel
    var body: some View {
        GeometryReader { g in
          MLive(m: m) { t in
            let base = m.layerBaseProject
            let ids = MontageModel.layerTitleIDs(base)
            let act = base.clips.filter { ids.contains($0.id) && $0.start <= t + 0.001 && t < $0.end - 0.001 }
                .sorted { ($0.track, $0.start) < ($1.track, $1.start) }
            ZStack(alignment: .topLeading) {
                ForEach(act) { c in MTitleOverlayItem(c: c, m: m, t: t, size: g.size) }
            }
            .frame(width: g.size.width, height: g.size.height, alignment: .topLeading)
          }
        }
        .allowsHitTesting(false)
    }
}

struct MTitleOverlayItem: View {
    let c: MClip
    let m: MontageModel
    let t: Double
    let size: CGSize

    private func line(_ color: Color, _ f: CTFont, _ boxW: CGFloat, _ align: TextAlignment, _ frameAlign: Alignment) -> some View {
        Text(c.text).font(Font(f)).foregroundColor(color).multilineTextAlignment(align).fixedSize()
            .frame(width: boxW, alignment: frameAlign)
    }

    var body: some View { make() }

    private func make() -> some View {
        let W = CGFloat(max(1, m.project.width)), H = CGFloat(max(1, m.project.height))
        let k = size.height / H
        let met = MTitleMetricsCache.get(c, H: H)
        let box = m.titleTextSize(c, size: c.textSize)
        let fx = CGFloat(c.tx ?? Double(c.textPos % 3) / 2), fy = CGFloat(c.ty ?? Double(c.textPos / 3) / 2)
        let x = 24 + (W - box.width - 48) * fx
        let y = 24 + (H - box.height - 48) * fy
        let local = t - c.start
        let fi = min(c.fadeIn, c.duration / 2), fo = min(c.fadeOut, c.duration / 2)
        var alpha = 1.0
        if fo > 0.01, t > c.end - fo { alpha = max(0, (c.end - t) / fo) }
        if fi > 0.01, local < fi { alpha = max(0, local / fi) }
        if c.animOpa, let ks = c.keys {
            alpha *= max(0, min(1, mkInterp(ks.sorted { $0.t < $1.t }, local, ease: true) { $0.opa ?? (c.opacity ?? 1) }))
        } else { alpha *= max(0, min(1, c.opacity ?? 1)) }
        let f = CTFontCreateCopyWithAttributes(met.font, met.px * k, nil, nil)
        let boxW = box.width * k
        let align: TextAlignment = c.textAlign == 1 ? .center : (c.textAlign == 2 ? .trailing : .leading)
        let frameAlign: Alignment = c.textAlign == 1 ? .center : (c.textAlign == 2 ? .trailing : .leading)
        let col = Color(nsColor: MTitleLayerColor.parse(c.textColor) ?? .white)
        let sh = 2 * size.height / 360          // тень ffmpeg в просмотре — 2 точки на кадр высотой 360
        let bw = (c.outline ?? 0) > 0 ? max(1, H * CGFloat(c.textSize) * CGFloat(c.outline ?? 0)) * k : 0
        let oc = Color(nsColor: MTitleLayerColor.parse(c.outlineColor ?? "black") ?? .black)
        return ZStack(alignment: .topLeading) {
            if c.shadow != false { line(Color.black.opacity(0.7), f, boxW, align, frameAlign).offset(x: sh, y: sh) }
            if bw > 0 {
                ForEach(0..<8, id: \.self) { i in
                    line(oc, f, boxW, align, frameAlign)
                        .offset(x: CGFloat(cos(Double(i) * .pi / 4)) * bw, y: CGFloat(sin(Double(i) * .pi / 4)) * bw)
                }
            }
            line(col, f, boxW, align, frameAlign)
        }
        .compositingGroup()
        .opacity(alpha)
        .offset(x: x * k, y: (y + met.top - met.asc) * k)
    }
}
