import Foundation
import AppKit

/// Дополнительные операции помощника монтажёра: выровнять картинку клипов, запуск готовых функций («субтитры», «главы», «разметка»,
/// «лучший дубль»), перекадрирование (вертикальное, квадрат), музыка тише под голосом и черновик из каталога материала
extension AISel {
    /// Короткие номера клипов и файлов каталога текущей команды
    static var tags: [String: UUID] = [:]
    static var files: [String: String] = [:]
}

extension MontageModel {
    private var aiScopeClips: [MClip] {
        let ids = AISel.ids.isEmpty ? selectedIDs : AISel.ids
        return ids.compactMap { clip($0) }
    }

    // MARK: выровнять картинку

    /// Средние яркость, цветность и теплота кадра (0…1) по маленькой копии картинки
    private static func lookStats(_ jpeg: Data) -> (l: Double, s: Double, w: Double)? {
        guard let img = NSImage(data: jpeg), let cg = img.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return nil }
        let n = 24
        var buf = [UInt8](repeating: 0, count: n * n * 4)
        guard let ctx = CGContext(data: &buf, width: n, height: n, bitsPerComponent: 8, bytesPerRow: n * 4,
                                  space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        ctx.interpolationQuality = .medium
        ctx.draw(cg, in: CGRect(x: 0, y: 0, width: n, height: n))
        var l = 0.0, s = 0.0, w = 0.0
        for i in 0..<(n * n) {
            let r = Double(buf[i * 4]) / 255, g = Double(buf[i * 4 + 1]) / 255, b = Double(buf[i * 4 + 2]) / 255
            l += 0.2126 * r + 0.7152 * g + 0.0722 * b
            let mx = max(r, g, b), mn = min(r, g, b)
            s += mx > 0.001 ? (mx - mn) / mx : 0
            w += r - b
        }
        let k = Double(n * n)
        return (l / k, s / k, w / k)
    }

    /// Подгоняет яркость, цветность и теплоту клипов под среднее по набору, чтобы они не отличались друг от друга
    func aiMatchLook(done: @escaping (Bool) -> Void) {
        let list = aiScopeClips.filter { ($0.kind == .video || $0.kind == .image) && !$0.path.isEmpty && !isLocked($0) }
        guard list.count >= 2 else { message = T("Для выравнивания картинки нужно два клипа или больше"); done(false); return }
        busyText = T("Измеряю картинку клипов…")
        busyCancellable = true
        let tok = busyEpoch
        let jobs = list.map { (id: $0.id, path: $0.path, t: $0.kind == .image ? 0 : $0.inPoint + ($0.outPoint - $0.inPoint) / 2) }
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            var stats: [UUID: (l: Double, s: Double, w: Double)] = [:]
            for j in jobs {
                if let d = AIFrames.extract(path: j.path, times: [j.t], side: 160).first, let st = MontageModel.lookStats(d) { stats[j.id] = st }
            }
            DispatchQueue.main.async {
                guard let self = self, tok == self.busyEpoch else { done(false); return }
                self.busyText = nil
                guard stats.count >= 2 else { self.message = T("Не удалось измерить картинку клипов"); done(false); return }
                func median(_ a: [Double]) -> Double { let s = a.sorted(); return s[s.count / 2] }
                let tl = median(stats.values.map { $0.l }), ts = median(stats.values.map { $0.s }), tw = median(stats.values.map { $0.w })
                self.checkpoint()
                var changed = 0
                for (id, st) in stats {
                    let dl = max(-0.25, min(0.25, (tl - st.l) * 0.8))
                    let ds = max(0.65, min(1.5, 1 + ((ts / max(st.s, 0.05)) - 1) * 0.7))
                    let dw = max(-0.3, min(0.3, (tw - st.w) * 1.5))
                    guard abs(dl) > 0.02 || abs(ds - 1) > 0.05 || abs(dw) > 0.03 else { continue }
                    self.editClip(id) { c in
                        var col = c.color ?? MColorAdj()
                        col.brightness = max(-1, min(1, col.brightness + dl))
                        col.saturation = max(0, min(3, col.saturation * ds))
                        col.warmth = max(-1, min(1, col.warmth + dw))
                        c.color = col
                    }
                    changed += 1
                }
                self.message = String(format: T("Картинка выровнена у клипов: %d из %d"), changed, stats.count)
                done(changed > 0)
            }
        }
    }

    // MARK: готовые функции по команде

    /// Запускает готовую функцию помощника на первом клипе рабочего набора (у «разметки» — на первых четырёх)
    func aiRunTool(_ name: String?) {
        let list = aiScopeClips.filter { $0.kind == .video || $0.kind == .audio }.sorted { $0.start < $1.start }
        guard let first = list.first else { message = T("Нужен клип с речью"); return }
        selection = first.id
        extra = Set(list.dropFirst().prefix(3).map { $0.id })
        switch name ?? "" {
        case "subtitles": aiSubtitlesFromSpeech()
        case "chapters": aiChapters()
        case "label": aiLabelFile()
        case "take": aiPickTake()
        case "review": aiReview()
        default: message = T("Помощник не знает такой функции")
        }
    }

    // MARK: перекадрирование

    /// Кадр проекта: vertical 1080×1920, square 1080×1080, horizontal 1920×1080; клипы заполняют кадр, часть кадра задаёт focus (left, center, right)
    func aiReframe(format: String, focus: String?) -> Bool {
        let sizes: [String: (Int, Int)] = ["vertical": (1080, 1920), "square": (1080, 1080), "horizontal": (1920, 1080)]
        guard let sz = sizes[format.lowercased()] else { return false }
        let list = aiScopeClips.filter { $0.kind == .video || $0.kind == .image }
        guard !list.isEmpty else { return false }
        if list.contains(where: { isLocked($0) }) { warnLocked(); return false }
        checkpoint()
        project.width = sz.0; project.height = sz.1
        let W = Double(sz.0), H = Double(sz.1)
        let u = focus == "left" ? 0.0 : (focus == "right" ? 1.0 : 0.5)
        for c in list {
            var plain = c
            plain.box = nil; plain.keys = nil; plain.scale = 1; plain.posX = nil; plain.posY = nil; plain.crop = nil
            guard let r = frameRect(plain), r.height > 0, r.width > 0 else { continue }
            let aspect = Double(r.width / r.height)
            var bw = 1.0, bh = 1.0
            if aspect > W / H { bw = aspect * H / W } else { bh = W / (aspect * H) }
            let box = MBox(x: (1 - bw) * u, y: (1 - bh) / 2, w: bw, h: bh)
            editClip(c.id) { m in m.keys = nil; m.animKind = nil; m.linearKeys = nil; m.scale = 1; m.posX = nil; m.posY = nil; m.crop = nil; m.box = box }
        }
        return true
    }

    // MARK: музыка тише под голосом

    /// Музыкальный клип (op.clip) становится тише там, где говорит голосовой клип (data["voice"]): ключи громкости с плавными переходами
    func aiDuck(_ op: AIOp, done: @escaping (Bool) -> Void) {
        guard let mid = op.clip, let music = clip(mid), music.kind == .audio,
              let vtag = op.data["voice"] as? String, let vid = AISel.tags[vtag], let voice = clip(vid), !voice.path.isEmpty,
              voice.kind == .video || voice.kind == .audio else { done(false); return }
        if isLocked(music) { warnLocked(); done(false); return }
        let level = min(0.9, max(0.05, aiNum(op.data["level"]) ?? 0.25))
        busyText = T("Ищу, где звучит речь…")
        busyCancellable = true
        let tok = busyEpoch
        let path = voice.path, lo = voice.inPoint, hi = voice.outPoint
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let sil = MSilence.detect(path: path, from: lo, to: hi, db: -35, minLen: 0.5)
            DispatchQueue.main.async {
                guard let self = self, tok == self.busyEpoch else { done(false); return }
                self.busyText = nil
                guard let sil = sil, let music = self.clip(mid), let voice = self.clip(vid) else { done(false); return }
                // речь = всё, кроме тишины; время файла → время стола
                let len = hi - lo
                var speech: [(Double, Double)] = []
                var cur = 0.0
                for (a, b) in sil.sorted(by: { $0.0 < $1.0 }) { if a - cur > 0.3 { speech.append((cur, a)) }; cur = max(cur, b) }
                if len - cur > 0.3 { speech.append((cur, len)) }
                let toTL = { (x: Double) -> Double in voice.start + x / max(0.01, voice.speed) }
                let base = music.volume, low = base * level
                var keys: [MKey] = []
                func key(_ t: Double, _ v: Double) { var k = MKey(t: max(0, min(music.duration, t - music.start)), x: 0, y: 0); k.vol = v; keys.append(k) }
                key(music.start, base)
                for (a, b) in speech {
                    let s = toTL(a), e = toTL(b)
                    guard e > music.start, s < music.end else { continue }
                    key(s - 0.35, base); key(s, low); key(e, low); key(e + 0.5, base)
                }
                key(music.end, base)
                keys.sort { $0.t < $1.t }
                // одинаковое время у соседних ключей не нужно
                var uniq: [MKey] = []
                for k in keys { if let l = uniq.last, abs(l.t - k.t) < 0.01 { uniq[uniq.count - 1] = k } else { uniq.append(k) } }
                self.checkpoint()
                self.editClip(mid) { c in c.keys = uniq; c.keyEase = true }
                self.message = String(format: T("Музыка тише под голосом: участков речи %d"), speech.count)
                done(!speech.isEmpty)
            }
        }
    }

    // MARK: черновик из каталога

    /// Файлы библиотеки для просьбы «собери ролик из…»: «f1|файл|длительность|план|что в кадре|теги». Описания берутся из каталога материала, если
    /// файл там разобран; не разобранный файл тоже в списке (по имени и длительности), так что собрать ролик можно и без каталога
    func aiCatalogForPrompt() -> String {
        syncCatalog()
        let known = Dictionary(VCModel.shared.entries.map { ($0.path, $0) }, uniquingKeysWith: { a, _ in a })
        var lines: [String] = []
        AISel.files = [:]
        let lib = project.media.filter { m in
            !m.path.isEmpty && (m.isImage || m.hasVideo) && !VCModel.audioExt.contains((m.path as NSString).pathExtension.lowercased())
        }.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        for (i, m) in lib.prefix(150).enumerated() {
            let id = "f\(i + 1)"
            AISel.files[id] = m.path
            let e = known[m.path]
            let kind = m.isImage ? "фото" : "видео"
            lines.append([id, String(m.name.prefix(40)), m.isImage ? "-" : String(format: "%.0f", m.duration), e?.shot ?? kind,
                          String((e?.scene ?? "").prefix(90)), (e?.tags.prefix(4).joined(separator: ",") ?? "")].joined(separator: "|"))
        }
        return lines.joined(separator: "\n")
    }

    /// Файлы для сборки: если в просьбе не названо число или выбор («несколько», «пять», «лучшие», «только»…), берутся все подходящие файлы списка;
    /// те, что выбрала модель, идут первыми в её порядке, остальные дописываются по порядку списка. Фото или видео — по словам просьбы
    func aiAssembleFiles(_ chosen: [String], request: String) -> [String] {
        let low = request.lowercased()
        func has(_ k: [String]) -> Bool { k.contains { low.contains($0) } }
        let limited = low.range(of: "[0-9]", options: .regularExpression) != nil
            || has(["несколько", "пару", "пара ", "два ", "три ", "четыре", "пять", "шесть", "семь", "восемь", "девять", "десять", "лучш", "только", "самые", "первые", "последние", "по смыслу", "про "])
        guard !limited else { return chosen }
        let wantPhoto = has(["фото", "картин", "photo", "picture"]), wantVideo = has(["из видео", "из ролик", "видеоролики", "video clips", "videos"])
        let all = AISel.files.keys.sorted { (Int($0.dropFirst()) ?? 0) < (Int($1.dropFirst()) ?? 0) }.filter { id in
            guard let path = AISel.files[id], let m = media(path: path) else { return false }
            if wantPhoto && !wantVideo { return m.isImage }
            if wantVideo && !wantPhoto { return !m.isImage }
            return true
        }
        let first = chosen.filter { all.contains($0) }
        return first + all.filter { !first.contains($0) }
    }

    /// Если просьба — собрать ролик из файлов библиотеки, а на столе ещё нет картинки: id файлов для сборки (фото, видео или всё — по словам просьбы)
    func aiAssembleIntent(_ request: String) -> [String]? {
        let low = request.lowercased()
        func has(_ k: [String]) -> Bool { k.contains { low.contains($0) } }
        guard has(["сдела", "собер", "собра", "созда", "постро", "смонтир", "make", "build", "create"]),
              has(["ролик", "видео", "фильм", "слайд", "video", "slideshow"]),
              has(["фото", "картин", "библиотек", "материал", "photo", "picture", "library"]) else { return nil }
        guard !project.clips.contains(where: { $0.kind == .image || $0.kind == .video }) else { return nil }
        _ = aiCatalogForPrompt()                       // заполняет AISel.files: id → путь
        let wantPhoto = has(["фото", "картин", "photo", "picture"]), wantVideo = has(["из видео", "из ролик", "видеоролик", "video clips", "videos"])
        let ids = AISel.files.keys.sorted { (Int($0.dropFirst()) ?? 0) < (Int($1.dropFirst()) ?? 0) }.filter { id in
            guard let path = AISel.files[id], let m = media(path: path) else { return false }
            if wantPhoto && !wantVideo { return m.isImage }
            if wantVideo && !wantPhoto { return !m.isImage }
            return true
        }
        return ids.isEmpty ? nil : ids
    }

    /// Кладёт файлы подряд на первую дорожку видео, в порядке списка
    func aiAssemble(_ op: AIOp) -> Bool {
        guard let ids = op.data["files"] as? [String], !ids.isEmpty else { return false }
        let track = MTracks.videoTracks[0]
        if trackLocked(track) { warnLocked(); return false }
        var placed = 0
        var added: [UUID] = []
        checkpoint()
        for id in ids.prefix(60) {
            guard let path = AISel.files[id], let media = media(path: path), media.hasVideo || media.isImage else { continue }
            let t = project.clips.filter { $0.track == track }.map { $0.end }.max() ?? 0
            let before = Set(project.clips.map { $0.id })
            add(media, track: track, at: t)
            added += project.clips.filter { !before.contains($0.id) && ($0.kind == .video || $0.kind == .image) }.sorted { $0.start < $1.start }.map { $0.id }
            placed += 1
        }
        if !added.isEmpty { AISel.ids = added }      // дальнейшие операции плана (переходы, Кен Бёрнс, коллаж…) относятся к собранным клипам
        return placed > 0
    }

    /// Тип перехода из ответа модели: точное имя, название из меню, привычные синонимы; «random» — у каждого клипа свой. nil — не поняли
    static func aiTransitionKind(_ raw: Any?) -> MTransition? {
        guard let r = (raw as? String)?.lowercased().trimmingCharacters(in: .whitespaces), !r.isEmpty else { return .dissolve }
        if let t = MTransition.allCases.first(where: { $0.rawValue.lowercased() == r || $0.title.lowercased() == r }) { return t }
        let syn: [(String, MTransition)] = [("fade", .dissolve), ("cross", .dissolve), ("dissolve", .dissolve), ("раство", .dissolve), ("плавн", .dissolve),
                                            ("black", .dip), ("чёрн", .dip), ("черн", .dip), ("flash", .flash), ("вспыш", .flash),
                                            ("slide", .slide), ("сдвиг", .slide), ("push", .push), ("wipe", .wipeRight), ("шторк", .wipeRight),
                                            ("zoom", .zoom), ("приближ", .zoom), ("blur", .blur), ("размыт", .blur), ("iris", .iris), ("диафраг", .iris)]
        if let m = syn.first(where: { r.contains($0.0) }) { return m.1 }
        return ["random", "mix", "разн", "случайн", "any", "разнообраз"].contains(where: { r.contains($0) }) ? nil : .dissolve
    }

    /// Разные переходы для «разных/случайных»
    private static let transitionPool: [MTransition] = [.dissolve, .slide, .push, .wipeRight, .zoom, .blur, .dip, .iris, .diagonal, .flash]
    /// Для сценария «Случайные переходы»: все переходы из меню, кроме «по своей маске» (ему нужна картинка маски)
    private static let transitionPoolAll: [MTransition] = MTransition.groups.flatMap { $0.items }.filter { $0 != .mask && $0 != .none }

    /// Переход без id клипа: любая ссылка, которой нет на столе (модель клипов ещё не видела), значит «на рабочий набор»
    func aiTransitionForSet(_ op: AIOp) -> Bool { op.clip == nil }

    /// Переход на все клипы рабочего набора (кроме первого по времени); одна отмена
    func aiTransitionSet(_ op: AIOp) -> Bool {
        guard op.clip == nil else { return false }
        let fixed = Self.aiTransitionKind(op.data["type"])
        let ids = AISel.ids.isEmpty ? selectedIDs : AISel.ids
        let list = ids.compactMap { clip($0) }.filter { $0.kind == .image || $0.kind == .video }.sorted { $0.start < $1.start }
        guard !list.isEmpty else { return false }
        let targets = list.count > 1 ? Array(list.dropFirst()) : list
        if targets.contains(where: { isLocked($0) }) { warnLocked(); return false }
        var prev: MTransition?
        for c in targets {
            var tr = fixed ?? .dissolve
            if fixed == nil {
                var n = 0
                let pool = op.data["wide"] as? Bool == true ? Self.transitionPoolAll : Self.transitionPool
                repeat { tr = pool.randomElement() ?? .dissolve; n += 1 } while tr == prev && n < 10
            }
            prev = tr
            selection = c.id; extra.removeAll()
            setTransition(tr)
            if tr != .none, let d = aiNum(op.data["dur"]) { setTransitionDur(min(3, max(0.1, d))) }
        }
        return true
    }
}
