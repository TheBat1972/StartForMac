// «Сжать презентацию»: рисунки уменьшаются до размера, в котором их реально видно на слайде, обрезанное удаляется.
import AppKit
import SwiftUI
import AVFoundation
import ImageIO

enum Quality: Int, CaseIterable {
    case uhd = 3840, hd = 1920, mail = 1280      // ширина слайда на экране, в точках
    var title: String { switch self { case .uhd: return "Большой экран 4K"; case .hd: return "Экран Full HD"; case .mail: return "Для почты" } }
    var note: String { switch self { case .uhd: return "Без видимых потерь, для выступления"; case .hd: return "Хорошо на ноутбуке и проекторе"; case .mail: return "Самый маленький файл" } }
    var icon: String { switch self { case .uhd: return "tv"; case .hd: return "laptopcomputer"; case .mail: return "envelope.fill" } }
    var tint: Color { switch self { case .uhd: return Tint.violet; case .hd: return Tint.blue; case .mail: return Tint.green } }
    var jpeg: Double { switch self { case .uhd: return 0.90; case .hd: return 0.86; case .mail: return 0.78 } }
    var video: String { switch self { case .uhd: return AVAssetExportPreset3840x2160; case .hd: return AVAssetExportPreset1920x1080; case .mail: return AVAssetExportPreset1280x720 } }
}

/// Один рисунок (или одна его обрезка) и самый крупный размер, в котором он показан; размеры — в долях ширины слайда
struct PictureJob {
    let key: String, target: String, blob: Blob
    var crop: [Double]?           // слева, сверху, справа, снизу
    var w = 0.0, h = 0.0
}

struct Packed { let data: Data; let ext: String }

enum Compressor {
    private static func cropOf(_ bf: XNode) -> [Double] {
        let s = bf.first("srcRect")
        return ["l", "t", "r", "b"].map { (s?.dbl($0) ?? 0) / 100000 }
    }
    static func key(_ target: String, _ bf: XNode, bake: Bool) -> (String, [Double]?) {
        let c = cropOf(bf)
        let real = bake && c.allSatisfy { $0 >= 0 } && c.contains { $0 > 0.0005 } && c[0] + c[2] < 0.99 && c[1] + c[3] < 0.99
        return real ? (target + "|" + c.map { String($0) }.joined(separator: ","), c) : (target, nil)
    }

    /// Заставки видео: их обрезка действует и на само видео, поэтому не «запекается»
    static func posters(_ t: XNode) -> Set<ObjectIdentifier> {
        var s = Set<ObjectIdentifier>()
        t.walk { n in if n.local == "pic", ObjectKind.of(n) == .video, let b = n.first("blipFill") { s.insert(ObjectIdentifier(b)) } }
        return s
    }

    static func parts(_ d: Deck) -> [String] { d.slides + d.masters.flatMap { d.layouts($0) } + d.masters }

    static func jobs(_ d: Deck, bake: Bool) -> [PictureJob] {
        var out: [String: PictureJob] = [:], banned = Set<String>()
        let list = parts(d), sw = Double(d.size.width), known = Set(list)
        for p in list {
            let r = Renderer(Ctx(d, p), number: 1)
            var frames: [ObjectIdentifier: (Double, Double)] = [:]
            for i in r.items() {
                if let b = i.node.first("blipFill") ?? i.node.at("spPr/blipFill") { frames[ObjectIdentifier(b)] = (i.frame.w / sw, i.frame.h / sw) }
            }
            if let b = r.ctx.slide.at("cSld/bg/bgPr/blipFill") { frames[ObjectIdentifier(b)] = (1, Double(d.size.height) / sw) }
            let films = posters(r.ctx.slide)
            r.ctx.slide.walk { bf in
                guard bf.local == "blipFill", let id = bf.first("blip")?.rAttr("embed"), let rel = d.rel(p, id: id), !rel.external, let blob = d.blob(rel.target) else { return }
                // Плитка, ячейка таблицы и прочее, где размер заранее не известен, остаётся как есть
                guard let f = frames[ObjectIdentifier(bf)], bf.first("tile") == nil else { banned.insert(rel.target); return }
                let k = key(rel.target, bf, bake: bake && !films.contains(ObjectIdentifier(bf))), c = cropOf(bf)
                var j = out[k.0] ?? PictureJob(key: k.0, target: rel.target, blob: blob, crop: k.1)
                var vw = 1.0, vh = 1.0
                if k.1 == nil { vw = max(0.05, 1.0 - c[0] - c[2]); vh = max(0.05, 1.0 - c[1] - c[3]) }
                j.w = max(j.w, f.0 / vw); j.h = max(j.h, f.1 / vh)
                out[k.0] = j
            }
        }
        for o in d.relOwners where !known.contains(o) { for r in d.rels(o) where r.kind == "image" { banned.insert(r.target) } }
        return out.values.filter { !banned.contains($0.target) }.sorted { $0.blob.raw.count > $1.blob.raw.count }
    }

    private static func opaque(_ i: CGImage) -> Bool {
        if !i.hasAlpha { return true }
        guard let r = Raster(i, maxSide: nil) else { return false }
        return r.px.withUnsafeBufferPointer { b in
            var k = 3
            while k < b.count { if b[k] < 250 { return false }; k += 4 }
            return true
        }
    }

    /// nil — выигрыша нет, рисунок остаётся прежним
    static func pack(_ j: PictureJob, _ q: Quality) -> Packed? {
        let ext = (j.target as NSString).pathExtension.lowercased()
        guard ["png", "jpg", "jpeg", "bmp", "tif", "tiff"].contains(ext), j.crop != nil || j.blob.raw.count > 40_000,
              let d = try? j.blob.bytes(), let s = CGImageSourceCreateWithData(d as CFData, nil), CGImageSourceGetCount(s) == 1, var img = CGImageSourceCreateImageAtIndex(s, 0, nil) else { return nil }
        if let c = j.crop {
            let w = Double(img.width), h = Double(img.height)
            let x: Double = (w * c[0]).rounded(), y: Double = (h * c[1]).rounded()
            let ww: Double = max(1, (w * (1 - c[0] - c[2])).rounded()), hh: Double = max(1, (h * (1 - c[1] - c[3])).rounded())
            guard let cut = img.cropping(to: CGRect(x: x, y: y, width: ww, height: hh)) else { return nil }
            img = cut
        }
        let nw: Double = j.w * Double(q.rawValue) / Double(img.width), nh: Double = j.h * Double(q.rawValue) / Double(img.height)
        let need = max(nw, nh)
        var smaller = false
        if need < 0.95 {
            let side = Int((Double(max(img.width, img.height)) * need).rounded())
            guard let r = Raster(img, maxSide: max(8, side)), let i = Raster.image(r.px, r.w, r.h) else { return nil }
            // У непрозрачного рисунка прозрачность не появляется
            img = i; smaller = true
        }
        let jpeg = ["jpg", "jpeg"].contains(ext)
        var best: Packed?
        if jpeg || opaque(img) {
            let m = NSMutableData()
            if let o = CGImageDestinationCreateWithData(m as CFMutableData, "public.jpeg" as CFString, 1, nil) {
                CGImageDestinationAddImage(o, img, [kCGImageDestinationLossyCompressionQuality: q.jpeg] as CFDictionary)
                if CGImageDestinationFinalize(o) { best = Packed(data: m as Data, ext: "jpg") }
            }
        }
        if !jpeg, smaller || j.crop != nil || best == nil, let p = img.png() {
            // Схемы и скриншоты с текстом лучше держать в PNG: JPEG берётся, только если он заметно меньше
            if let b = best, Double(b.data.count) < Double(p.count) * 0.6 { best = b } else { best = Packed(data: p, ext: "png") }
        } else if !jpeg, let b = best, Double(b.data.count) > Double(j.blob.raw.count) * 0.6 { best = nil }
        guard let r = best else { return nil }
        if j.crop != nil { return r }   // обрезанное удаляется в любом случае
        return Double(r.data.count) < Double(j.blob.raw.count) * 0.9 ? r : nil
    }

    static func videos(_ d: Deck) -> [String] {
        var s: [String] = []
        for o in d.relOwners { for r in d.rels(o) where ["video", "media"].contains(r.kind) && !r.external && VideoFile.types[(r.target as NSString).pathExtension.lowercased()] != nil && !s.contains(r.target) { s.append(r.target) } }
        return s
    }

    static func packVideo(_ b: Blob, _ ext: String, _ q: Quality) -> Data? {
        let tmp = FileManager.default.temporaryDirectory
        let a = tmp.appendingPathComponent(UUID().uuidString + "." + ext), z = tmp.appendingPathComponent(UUID().uuidString + ".mp4")
        defer { try? FileManager.default.removeItem(at: a); try? FileManager.default.removeItem(at: z) }
        guard let d = try? b.bytes(), (try? d.write(to: a)) != nil, let s = AVAssetExportSession(asset: AVURLAsset(url: a), presetName: q.video) else { return nil }
        s.outputURL = z; s.outputFileType = .mp4; s.shouldOptimizeForNetworkUse = true
        let wait = DispatchSemaphore(value: 0)
        s.exportAsynchronously { wait.signal() }
        wait.wait()
        guard s.status == .completed, let r = try? Data(contentsOf: z), Double(r.count) < Double(d.count) * 0.9 else { return nil }
        return r
    }
}

extension Deck {
    /// Все части, у которых есть связи
    var relOwners: [String] {
        state.order.filter { $0.hasSuffix(".rels") }.map { String($0.replacingOccurrences(of: "_rels/", with: "").dropLast(5)) }
    }
    var weight: Int { state.blobs.values.reduce(0) { $0 + $1.raw.count } }
    func retarget(_ from: String, to: String) {
        for o in relOwners where rels(o).contains(where: { $0.target == from && !$0.external }) {
            let ids = Set(rels(o).filter { $0.target == from && !$0.external }.map { $0.id })
            for k in edit(Deck.relsPart(o)).kids where ids.contains(k["Id"] ?? "") { k["Target"] = Deck.relative(o, to) }
        }
        if exists(from) { removePart(from) }
    }
}

extension Editor {
    func compress() {
        commit()
        guard let win = canvas?.window else { return }
        let m = CompressModel(self)
        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 760, height: 600), styleMask: [.titled], backing: .buffered, defer: false)
        w.isReleasedWhenClosed = false
        func close() { m.stop = true; win.endSheet(w); DispatchQueue.main.async { w.contentView = nil } }
        w.contentView = NSHostingView(rootView: CompressView(m: m, cancel: { close() }, done: { close(); self.apply(m) }))
        win.beginSheet(w)
        m.count()
    }

    private func apply(_ m: CompressModel) {
        let bake = m.bake
        guard !m.results.isEmpty || !m.videoResults.isEmpty else { return }
        edit("Сжатие презентации") {
            var made: [String: String] = [:]
            for (k, r) in m.results { made[k] = deck.addImage(r.data, ext: r.ext) }
            for p in Compressor.parts(deck) {
                guard let t = deck.tree(p) else { continue }
                var hit = false
                let seen = Compressor.posters(t)
                t.walk { bf in if bf.local == "blipFill", let r = deck.rel(p, id: bf.first("blip")?.rAttr("embed")), made[Compressor.key(r.target, bf, bake: bake && !seen.contains(ObjectIdentifier(bf))).0] != nil { hit = true } }
                guard hit else { continue }
                let root = deck.edit(p), films = Compressor.posters(root)
                root.walk { bf in
                    guard bf.local == "blipFill", let b = bf.first("blip"), let r = deck.rel(p, id: b.rAttr("embed")) else { return }
                    let k = Compressor.key(r.target, bf, bake: bake && !films.contains(ObjectIdentifier(bf)))
                    guard let new = made[k.0] else { return }
                    if let at = b.attrs.firstIndex(where: { $0.k.hasSuffix(":embed") }) { b.attrs[at].v = deck.addRel(p, kind: "image", target: new) }
                    if k.1 != nil {
                        bf.remove("srcRect")
                        // Копия исходника для эффектов PowerPoint тоже хранит обрезанное
                        b.first("extLst")?.kids.removeAll { $0.descend("imgProps") != nil }
                        if b.first("extLst")?.elements.isEmpty == true { b.remove("extLst") }
                    }
                }
                deck.pruneImages(p)
            }
            for (from, d) in m.videoResults {
                let new = deck.freeName(like: Deck.dir(from) + "media1.mp4")
                deck.ensureDefault(ext: "mp4", type: "video/mp4")
                deck.put(new, Blob(raw: d, method: 0, crc: Zip.crc32(d), size: d.count))
                deck.retarget(from, to: new)
            }
        }
    }

    // MARK: Удалить обрезанное у выбранных

    var hasCropped: Bool {
        guard let k = spTree?.kids else { return false }
        return selection.contains { i in
            guard i < k.count, ObjectKind.of(k[i]) == .picture, let s = k[i].at("blipFill/srcRect") else { return false }
            return ["l", "t", "r", "b"].contains { (s.dbl($0) ?? 0) > 50 }
        }
    }
    func dropCropped() {
        commit()
        guard let p = part, let k = spTree?.kids else { return }
        var out: [(Int, Data, String)] = []
        for i in selection.sorted() where i < k.count {
            guard ObjectKind.of(k[i]) == .picture, let bf = k[i].first("blipFill"), let f = pictureFile(k[i]), f.blob.image != nil else { continue }
            let c = Compressor.key(f.name, bf, bake: true)
            guard let crop = c.1, let img = f.blob.image else { continue }
            let w = Double(img.width), h = Double(img.height)
            let ww: Double = max(1, (w * (1 - crop[0] - crop[2])).rounded()), hh: Double = max(1, (h * (1 - crop[1] - crop[3])).rounded())
            guard let cut = img.cropping(to: CGRect(x: (w * crop[0]).rounded(), y: (h * crop[1]).rounded(), width: ww, height: hh)) else { continue }
            let jpeg = ["jpg", "jpeg"].contains((f.name as NSString).pathExtension.lowercased())
            if let r = cut.packed(alpha: !jpeg) { out.append((i, r.0, r.1)) }
        }
        guard !out.isEmpty else { NSSound.beep(); return }
        edit("Удалить обрезанное") {
            for o in out {
                setPictureData("Удалить обрезанное", p, o.0, o.1, o.2)
                deck.edit(p).at("cSld/spTree")?.kids[o.0].first("blipFill")?.remove("srcRect")
            }
        }
    }
}

// MARK: - Окно

final class CompressModel: ObservableObject {
    @Published var quality = Quality.hd { didSet { if oldValue != quality { count() } } }
    @Published var bake = true { didSet { if oldValue != bake { count() } } }
    @Published var video = false { didSet { if oldValue != video { count() } } }
    struct Row { let name: String, before: Int; var after: Int?; var done = false; var image: NSImage? }
    @Published var rows: [Row] = []
    @Published var ready = false
    private(set) var results: [String: Packed] = [:]
    private(set) var videoResults: [String: Data] = [:]
    let deck: Deck, before: Int, videoCount: Int, videoSize: Int
    var stop = false
    private var turn = 0
    private let queue = DispatchQueue(label: "compress", qos: .userInitiated)

    init(_ e: Editor) {
        deck = e.deck; before = e.deck.weight
        let v = Compressor.videos(e.deck)
        videoCount = v.count; videoSize = v.reduce(0) { $0 + (e.deck.blob($1)?.raw.count ?? 0) }
    }

    /// Сколько станет: новые картинки вместо старых
    var after: Int {
        var s = before
        for r in rows { if let a = r.after { s += a - r.before } }
        return max(0, s)
    }

    var percent: Int {
        let k: Double = Double(after) / Double(max(1, before))
        return max(0, Int((1 - k) * 100))
    }

    func count() {
        turn += 1
        let my = turn, q = quality, jobs = Compressor.jobs(deck, bake: bake)
        results = [:]; videoResults = [:]; ready = false
        let films = video ? Compressor.videos(deck) : []
        // Одна картинка с разными обрезками считается один раз
        var seen = Set<String>()
        var list: [Row] = []
        for j in jobs {
            let first = seen.insert(j.target).inserted
            list.append(Row(name: (j.target as NSString).lastPathComponent, before: first ? j.blob.raw.count : 0))
        }
        for f in films { list.append(Row(name: (f as NSString).lastPathComponent, before: deck.blob(f)?.raw.count ?? 0)) }
        rows = list
        let clips = films.compactMap { f in deck.blob(f).map { (f, $0) } }
        queue.async {
            func alive() -> Bool { var ok = false; DispatchQueue.main.sync { ok = my == self.turn && !self.stop }; return ok }
            for (n, j) in jobs.enumerated() {
                guard alive() else { return }
                let r = Compressor.pack(j, q)
                var icon: NSImage?
                if let d = r?.data ?? (try? j.blob.bytes()), let s = CGImageSourceCreateWithData(d as CFData, nil),
                   let t = CGImageSourceCreateThumbnailAtIndex(s, 0, [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceThumbnailMaxPixelSize: 96] as CFDictionary) { icon = NSImage(cgImage: t, size: .zero) }
                DispatchQueue.main.async {
                    guard my == self.turn, n < self.rows.count else { return }
                    if let r = r { self.results[j.key] = r; self.rows[n].after = r.data.count }
                    self.rows[n].done = true; self.rows[n].image = icon
                }
            }
            for (n, c) in clips.enumerated() {
                guard alive() else { return }
                let r = Compressor.packVideo(c.1, (c.0 as NSString).pathExtension, q)
                DispatchQueue.main.async {
                    let at = jobs.count + n
                    guard my == self.turn, at < self.rows.count else { return }
                    if let r = r { self.videoResults[c.0] = r; self.rows[at].after = r.count }
                    self.rows[at].done = true
                }
            }
            DispatchQueue.main.async { if my == self.turn { self.ready = true } }
        }
    }
}

struct CompressView: View {
    @ObservedObject var m: CompressModel
    let cancel: () -> Void, done: () -> Void

    private func size(_ b: Int) -> String {
        let v = Double(b)
        if b < 1_000_000 { return "\(max(1, b / 1000)) " + T("КБ") }
        let s = String(format: "%.1f", v / 1_000_000)
        return (Loc.english ? s : s.replacingOccurrences(of: ".", with: ",")) + " " + T("МБ")
    }

    private func tile(_ q: Quality) -> some View {
        let on = m.quality == q
        return Button { m.quality = q } label: {
            HStack(spacing: 9) {
                Sym(q.icon).font(.system(size: 17, weight: .medium)).foregroundColor(on ? .white : q.tint).frame(width: 38, height: 34)
                    .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(on ? q.tint : q.tint.opacity(0.16)))
                VStack(alignment: .leading, spacing: 1) {
                    Text(T(q.title)).font(.system(size: 12, weight: .semibold))
                    Text(T(q.note)).font(.system(size: 10)).foregroundColor(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
            }.padding(8).frame(maxWidth: .infinity, minHeight: 54)
        }.buttonStyle(RibbonButton(on: on, tint: q.tint))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(T("Сжать презентацию")).font(.system(size: 16, weight: .bold))
            HStack(spacing: 6) { ForEach(Quality.allCases, id: \.self) { tile($0) } }
            VStack(alignment: .leading, spacing: 6) {
                Toggle(T("Удалить обрезанные части рисунков"), isOn: $m.bake).help(T("То, что вы обрезали, исчезнет из файла: получатель не сможет это увидеть"))
                if m.videoCount > 0 { Toggle(Tf("Сжать и видео: %@, сейчас %@ (это дольше)", String(m.videoCount), size(m.videoSize)), isOn: $m.video) }
            }.font(.system(size: 12))
            HStack(spacing: 14) {
                VStack(alignment: .leading, spacing: 1) { Text(T("Сейчас")).font(.system(size: 11)).foregroundColor(.secondary); Text(size(m.before)).font(.system(size: 22, weight: .semibold)) }
                Image(systemName: "arrow.right").font(.system(size: 18, weight: .semibold)).foregroundColor(Tint.green)
                VStack(alignment: .leading, spacing: 1) { Text(T("Станет")).font(.system(size: 11)).foregroundColor(.secondary); Text(size(m.after)).font(.system(size: 22, weight: .bold)).foregroundColor(Tint.green) }
                Spacer()
                if !m.ready { ProgressView().controlSize(.small); Text(T("Считаю…")).font(.system(size: 11.5)).foregroundColor(.secondary) }
                else if m.before > 0 { Text("−\(m.percent)%").font(.system(size: 20, weight: .bold)).foregroundColor(Tint.green) }
            }.padding(12).background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Tint.green.opacity(0.09)))
            ScrollView {
                LazyVStack(spacing: 2) {
                    ForEach(m.rows.indices, id: \.self) { i in
                        let r = m.rows[i]
                        HStack(spacing: 10) {
                            Group { if let g = r.image { Image(nsImage: g).resizable().aspectRatio(contentMode: .fit) } else { Sym(r.name.hasSuffix("mp4") || r.name.hasSuffix("mov") ? "play.rectangle" : "photo").foregroundColor(Tint.gray) } }.frame(width: 46, height: 30)
                            Text(r.name).font(.system(size: 11.5))
                            Spacer()
                            if let a = r.after {
                                if r.before > 0 { Text(size(r.before)).strikethrough().foregroundColor(.secondary) }
                                Text(size(a)).fontWeight(.semibold).foregroundColor(a < r.before ? Tint.green : .primary)
                            } else { Text(r.done ? T("без изменений") : "…").foregroundColor(.secondary) }
                        }.font(.system(size: 11.5)).padding(.horizontal, 8).padding(.vertical, 3)
                    }
                }.padding(6)
            }.background(RoundedRectangle(cornerRadius: 9).fill(Theme.card)).overlay(RoundedRectangle(cornerRadius: 9).stroke(Theme.line))
            HStack {
                Text(T("Отменить можно по ⌘Z, пока файл открыт. Перед первым сохранением делается копия.")).font(.system(size: 11)).foregroundColor(.secondary)
                Spacer()
                Button(T("Отмена"), action: cancel).keyboardShortcut(.cancelAction)
                Button(T("Сжать"), action: done).keyboardShortcut(.defaultAction).disabled(!m.ready)
            }
        }.padding(18).frame(width: 760, height: 600).background(Theme.side).accentColor(Tint.green)
    }
}
