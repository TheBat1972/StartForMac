// Что выбрано на слайде: от этого зависят подпись у рамки, вкладка ленты и набор инструментов.
import AppKit
import UniformTypeIdentifiers

enum ObjectKind: String {
    case none, text, shape, picture, video, cameo, sound, line, table, chart, smartArt, ink, group, several, other

    var title: String {
        switch self {
        case .none: return ""
        case .text: return T("Надпись")
        case .shape: return T("Фигура")
        case .picture: return T("Рисунок")
        case .video: return T("Видео")
        case .cameo: return T("Камео")
        case .sound: return T("Звук")
        case .line: return T("Линия")
        case .table: return T("Таблица")
        case .chart: return T("Диаграмма")
        case .smartArt: return "SmartArt"
        case .ink: return T("Рисунок от руки")
        case .group: return T("Группа")
        case .several: return T("Несколько объектов")
        case .other: return T("Объект")
        }
    }
    var tabTitle: String {
        switch self {
        case .text: return "Формат надписи"
        case .shape: return "Формат фигуры"
        case .picture: return "Формат рисунка"
        case .video: return "Формат видео"
        case .cameo: return "Камео"
        case .sound: return "Звук"
        case .line: return "Формат линии"
        case .group: return "Формат группы"
        case .chart: return "Формат диаграммы"
        case .several: return "Стиль объектов"
        default: return "Формат объекта"
        }
    }
    /// Есть ли у объекта текст, к которому применимы шрифт и абзац
    var hasText: Bool { [.text, .shape, .table, .group, .several].contains(self) }

    static func of(_ n: XNode) -> ObjectKind {
        if Ink.isInk(n) { return .ink }
        switch n.local {
        case "pic":
            let v = n.at("nvPicPr/nvPr")
            if v?.first("videoFile") != nil { return .video }
            return v?.first("audioFile") != nil ? .sound : (Cameo.isCameo(n) ? .cameo : .picture)
        case "cxnSp": return .line
        case "grpSp": return .group
        case "sp":
            if n.at("spPr/prstGeom")?["prst"] == "line" { return .line }
            if Ctx.ph(n) != nil || n.at("nvSpPr/cNvSpPr")?["txBox"] == "1" { return .text }
            return .shape
        case "graphicFrame":
            let d = n.at("graphic/graphicData")
            if d?.first("tbl") != nil { return .table }
            if d?.first("chart") != nil { return .chart }
            if d?.first("relIds") != nil { return .smartArt }
            return .other
        default: return .other
        }
    }
}

extension Editor {
    var kind: ObjectKind {
        guard let k = spTree?.kids else { return .none }
        let s = selection.filter { $0 < k.count }
        guard let i = s.first else { return .none }
        if s.count == 1 { return ObjectKind.of(k[i]) }
        let kinds = Set(s.map { ObjectKind.of(k[$0]) })
        return kinds.count == 1 && kinds.first != .table ? kinds.first! : .several   // несколько рисунков — всё ещё рисунки
    }

    /// Вкладка под объект открывается сама и сама уходит, когда выделение снято
    func followSelection() {
        canvas?.syncFilm()
        if tab == "anim" { return }          // пока настраивают анимацию, выбор объекта вкладку не меняет
        let own = tab == "format" || tab == "table"
        switch kind {
        case .none: if own { tab = baseTab }
        case .ink: tab = "draw"
        case .smartArt, .other: if own { tab = "home" }
        default:
            if tab == "review", kind.hasText { return }      // при рецензировании текст выбирают, чтобы оставить примечание
            if !own { baseTab = tab }
            tab = kind == .table ? "table" : "format"        // здесь же шрифт и абзац, если у объекта есть текст
        }
    }

    // MARK: Рисунок

    private func pictures(_ name: String, _ f: @escaping (XNode) -> Void) {
        commit()
        guard let p = part else { return }
        let ids = selection
        edit(name) {
            guard let t = deck.edit(p).at("cSld/spTree") else { return }
            for i in ids where i < t.kids.count && t.kids[i].local == "pic" { f(t.kids[i]) }
        }
    }

    func pictureFile(_ n: XNode) -> (blob: Blob, name: String)? {
        guard let p = part, let b = n.at("blipFill/blip") else { return nil }
        for id in [b.rAttr("embed"), b.first("extLst")?.descend("svgBlip")?.rAttr("embed")] {
            if let r = deck.rel(p, id: id), !r.external, let x = deck.blob(r.target) { return (x, r.target) }
        }
        return nil
    }

    func replacePicture() {
        commit()
        guard let p = part, let i = selection.first, let old = spTree?.kids[i], old.local == "pic", let f0 = Frame(old.at("spPr/xfrm")) else { return }
        let o = NSOpenPanel()
        o.allowedContentTypes = [.image]
        guard o.runModal() == .OK, let u = o.url, let d = try? Data(contentsOf: u), let ready = Editor.prepare(d, u.pathExtension),
              let rep = NSBitmapImageRep(data: ready.0), rep.pixelsWide > 0, rep.pixelsHigh > 0 else { return }
        edit("Заменить рисунок") {
            let rid = deck.addRel(p, kind: "image", target: deck.addImage(ready.0, ext: ready.1))
            guard let n = deck.edit(p).at("cSld/spTree")?.kids[i], let bf = n.first("blipFill"), let b = bf.first("blip") else { return }
            b.kids.removeAll { $0.local == "extLst" }   // там мог быть прежний SVG
            b.attrs.removeAll { $0.k.hasSuffix(":embed") || $0.k.hasSuffix(":link") }
            b["r:embed"] = rid
            deck.pruneImages(p)
            bf.remove("srcRect")
            // Ширина и середина остаются, высота — по пропорциям нового рисунка
            var f = f0
            f.h = f.w * Double(rep.pixelsHigh) / Double(rep.pixelsWide)
            f.y = Double(f0.center.y) - f.h / 2
            Editor.setFrame(n, f)
        }
    }

    func originalSize() {
        commit()
        let s = deck.size
        guard let r = renderer else { return }
        var out: [Int: Frame] = [:]
        for i in selection {
            guard let n = spTree?.kids[i], n.local == "pic", var f = r.topFrame(i), let b = pictureFile(n)?.blob else { continue }
            var z = b.vector?.size ?? .zero
            if let m = b.image { z = CGSize(width: Double(m.width) * 0.75, height: Double(m.height) * 0.75) }
            guard z.width > 0, z.height > 0 else { continue }
            let q = n.at("blipFill/srcRect")
            let kw = 1 - ((q?.dbl("l") ?? 0) + (q?.dbl("r") ?? 0)) / 100000, kh = 1 - ((q?.dbl("t") ?? 0) + (q?.dbl("b") ?? 0)) / 100000
            let w = Double(z.width) * kw, h = Double(z.height) * kh
            let k = min(1, Double(s.width) / w, Double(s.height) / h), c = f.center
            f.w = w * k; f.h = h * k; f.x = Double(c.x) - f.w / 2; f.y = Double(c.y) - f.h / 2
            out[i] = f
        }
        setFrames("Исходный размер", out)
    }

    /// Обрезка до пропорций, по центру. nil — вернуть рисунок целиком
    func crop(_ aspect: Double?) {
        pictures("Обрезка") { n in
            guard let bf = n.first("blipFill"), var f = Frame(n.at("spPr/xfrm")), f.w > 0, f.h > 0 else { return }
            let old = bf.first("srcRect")
            var l = (old?.dbl("l") ?? 0) / 100000, t = (old?.dbl("t") ?? 0) / 100000, r = (old?.dbl("r") ?? 0) / 100000, b = (old?.dbl("b") ?? 0) / 100000
            let vw = max(0.001, 1 - l - r), vh = max(0.001, 1 - t - b)
            if let a = aspect {
                if f.w / f.h > a { let w = f.h * a, c = vw * (1 - w / f.w) / 2; l += c; r += c; f.x += (f.w - w) / 2; f.w = w }
                else { let h = f.w / a, c = vh * (1 - h / f.h) / 2; t += c; b += c; f.y += (f.h - h) / 2; f.h = h }
            } else {
                let w = f.w / vw, h = f.h / vh
                f.x -= w * l; f.y -= h * t; f.w = w; f.h = h
                l = 0; t = 0; r = 0; b = 0
            }
            Editor.writeCrop(bf, l, t, r, b)
            Editor.setFrame(n, f)
        }
    }

    /// Доли обрезки с каждой стороны, 0…1
    private static func writeCrop(_ bf: XNode, _ l: Double, _ t: Double, _ r: Double, _ b: Double) {
        bf.remove("srcRect")
        func v(_ x: Double) -> Int { Int((x * 100000).rounded()) }
        if v(l) == 0, v(t) == 0, v(r) == 0, v(b) == 0 { return }
        bf.insert(XNode("a:srcRect", [(k: "l", v: String(v(l))), (k: "t", v: String(v(t))), (k: "r", v: String(v(r))), (k: "b", v: String(v(b)))]), before: ["tile", "stretch"])
    }

    /// Итог обрезки мышью
    func applyCrop(_ i: Int, l: Double, t: Double, r: Double, b: Double, _ f: Frame) {
        guard let p = part else { return }
        edit("Обрезка") {
            guard let tr = deck.edit(p).at("cSld/spTree"), i < tr.kids.count, let bf = tr.kids[i].first("blipFill") else { return }
            Editor.writeCrop(bf, l, t, r, b)
            Editor.setFrame(tr.kids[i], f)
        }
    }

    func setPictureAlpha(_ percentOpaque: Int) {
        pictures("Прозрачность") { n in
            guard let b = n.at("blipFill/blip") else { return }
            b.kids.removeAll { $0.local == "alphaModFix" }
            if percentOpaque < 100 { b.insert(XNode("a:alphaModFix", [(k: "amt", v: String(percentOpaque * 1000))]), before: ["extLst"]) }
        }
    }

    /// Заливка фигуры или надписи рисунком: он заполняет её целиком, без искажения, лишнее по краям обрезается
    func fillWithPicture() {
        commit()
        guard let p = part, let r = renderer, !selection.isEmpty else { return }
        let o = NSOpenPanel()
        o.allowedContentTypes = [.image]
        guard o.runModal() == .OK, let u = o.url, let d = try? Data(contentsOf: u), let ready = Editor.prepare(d, u.pathExtension),
              let rep = NSBitmapImageRep(data: ready.0), rep.pixelsWide > 0, rep.pixelsHigh > 0 else { return }
        let aspect = Double(rep.pixelsWide) / Double(rep.pixelsHigh)
        var sizes: [Int: Frame] = [:]
        for i in selection { sizes[i] = r.topFrame(i) }
        edit("Заливка рисунком") {
            let rid = deck.addRel(p, kind: "image", target: deck.addImage(ready.0, ext: ready.1))
            guard let t = deck.edit(p).at("cSld/spTree") else { return }
            for (i, f) in sizes where i < t.kids.count && t.kids[i].local == "sp" && f.w > 0 && f.h > 0 {
                let pr = t.kids[i].ensure("p:spPr", before: ["style", "txBody", "extLst"])
                pr.kids.removeAll { Ctx.fillNames.contains($0.local) }
                let b = XNode("a:blipFill", [(k: "rotWithShape", v: "1")], [XNode("a:blip", [(k: "r:embed", v: rid)]), XNode("a:stretch", [], [XNode("a:fillRect")])])
                let own = f.w / f.h
                if own > aspect { let c = (1 - aspect / own) / 2; Editor.writeCrop(b, 0, c, 0, c) } else { let c = (1 - own / aspect) / 2; Editor.writeCrop(b, c, 0, c, 0) }
                pr.insert(b, before: ["ln", "effectLst", "effectDag", "scene3d", "sp3d", "extLst"])
            }
        }
    }

    func savePicture() {
        guard let i = selection.first, let n = spTree?.kids[i], let f = pictureFile(n) else { return }
        let p = NSSavePanel()
        p.nameFieldStringValue = (f.name as NSString).lastPathComponent
        guard p.runModal() == .OK, let u = p.url else { return }
        do { try f.blob.bytes().write(to: u, options: .atomic) } catch { NSAlert(error: error).runModal() }
    }

    func turn(_ how: String) {
        guard let r = renderer else { return }
        var out: [Int: Frame] = [:]
        for i in selection {
            guard var f = r.topFrame(i) else { continue }
            switch how {
            case "h": f.flipH.toggle(); f.rot = -f.rot
            case "v": f.flipV.toggle(); f.rot = -f.rot
            case "l": f.rot -= 90
            default: f.rot += 90
            }
            out[i] = f
        }
        setFrames("Поворот", out)
    }
}
