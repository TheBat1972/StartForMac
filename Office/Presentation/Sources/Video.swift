// Вставка видео: файл кладётся внутрь презентации, первый кадр становится заставкой.
import AppKit
import AVFoundation
import UniformTypeIdentifiers

enum VideoFile {
    static let types = ["mp4": "video/mp4", "m4v": "video/mp4", "mov": "video/quicktime"]
    static func fits(_ u: URL) -> Bool { types[u.pathExtension.lowercased()] != nil }

    /// Кадр для заставки: не самый первый — он часто чёрный
    static func poster(_ u: URL) -> CGImage? {
        let a = AVURLAsset(url: u)
        let g = AVAssetImageGenerator(asset: a)
        g.appliesPreferredTrackTransform = true
        for t in [1.0, 0.0] {
            if let i = try? g.copyCGImage(at: CMTime(seconds: t, preferredTimescale: 600), actualTime: nil) { return i }
        }
        return nil
    }
}

extension Editor {
    func chooseVideo() {
        let o = NSOpenPanel()
        o.allowedContentTypes = [.mpeg4Movie, .quickTimeMovie, UTType(filenameExtension: "m4v") ?? .movie]
        o.message = T("Выберите видео: MP4, M4V или MOV")
        guard o.runModal() == .OK, let u = o.url else { return }
        addVideo(u)
    }

    func addVideo(_ u: URL, at pt: CGPoint? = nil) {
        guard let p = part else { return }
        commit()
        let ext = u.pathExtension.lowercased()
        guard let type = VideoFile.types[ext], let data = try? Data(contentsOf: u), let img = VideoFile.poster(u), let png = img.png() else {
            let a = NSAlert()
            a.messageText = T("Это видео не удалось добавить")
            a.informativeText = T("Подходят файлы MP4, M4V и MOV. Другие форматы сначала нужно преобразовать в MP4.")
            if let w = canvas?.window { a.beginSheetModal(for: w) } else { a.runModal() }
            return
        }
        let s = deck.size
        var w = Double(img.width) * 0.75, h = Double(img.height) * 0.75
        let k = min(1, Double(s.width) * 0.6 / w, Double(s.height) * 0.7 / h)
        w *= k; h *= k
        let c = pt ?? CGPoint(x: s.width / 2, y: s.height / 2)
        let f = Frame(x: Double(c.x) - w / 2, y: Double(c.y) - h / 2, w: w, h: h)
        let name = Snip.esc(u.lastPathComponent)
        edit("Вставка видео") {
            let media = deck.freeName(like: Deck.dir(deck.presPart) + "media/media1." + ext)
            deck.ensureDefault(ext: ext, type: type)
            deck.put(media, Blob(raw: data, method: 0, crc: Zip.crc32(data), size: data.count))   // видео уже сжато
            let vid = deck.addRel(p, kind: "video", target: media)
            let mid = deck.addRel(p, kind: "media", target: media, fullType: "http://schemas.microsoft.com/office/2007/relationships/media")
            let pic = deck.addRel(p, kind: "image", target: deck.addImage(png, ext: "png"))
            var id = 0
            insert("Вставка видео") { n in id = n; return Snip.video(id: n, name: name, video: vid, media: mid, poster: pic, f) }
            let slide = deck.edit(p)
            Editor.addVideoTiming(slide, id)
            if let i = selection.first, let n = slide.at("cSld/spTree")?.kids[i] { VideoFile.write(FilmPlan(), slide, n, playing: 1) }
        }
    }

    /// Запись в анимации слайда: без неё PowerPoint не управляет видео в показе
    static func addVideoTiming(_ slide: XNode, _ shape: Int) {
        if slide.first("timing") == nil { slide.insert(XNode.make(Snip.timing), before: ["extLst"]) }
        guard let root = slide.at("timing/tnLst/par/cTn") else { return }
        var id = 0
        slide.first("timing")?.walk { if $0.local == "cTn" { id = max(id, $0.int("id") ?? 0) } }
        root.ensure("p:childTnLst", before: ["subTnLst"]).kids.append(XNode.make(Snip.videoNode(id: id + 1, shape: shape)))
    }
}
