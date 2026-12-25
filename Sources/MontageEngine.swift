// MontageEngine.swift — просмотр «Монтажа» без ffmpeg: AVFoundation раскладывает клипы по времени (AVMutableComposition),
// а свой компоновщик кадров собирает картинку на видеокарте через Core Image в момент показа. Поэтому правка видна сразу:
// ничего не собирается в файлы, кадр просто считается заново по текущему монтажу. Звук — микс плеера (громкость, затухания, mute/solo).
// Вывод в файл по-прежнему делает ffmpeg. Если в проекте есть то, чего движок ещё не умеет, просмотр идёт старым путём (кусками ffmpeg),
// причина видна в «Журнале пересборок просмотра».
import Foundation
import AVFoundation
import CoreImage
import AppKit
import AVKit
import UniformTypeIdentifiers
import SwiftUI
import ImageIO

enum MEngine {
    /// true — просмотр по-старому, кусками ffmpeg (настройка в меню)
    static let settingKey = "montageOldPreview"
    /// Старый просмотр через ffmpeg убран: просмотр всегда идёт этим движком (ffmpeg — для вывода, запекания и подготовки)
    static let enabled = true
    /// Условный адрес «просмотра» нового движка: так прежние проверки «просмотр открыт и играет» работают и с ним
    static let liveURL = URL(string: "engine:live")!
    /// «До и после»: где шторка (доля ширины кадра). Слева — без цветокоррекции и эффектов, справа — как есть; nil — выключено
    static var split: CGFloat?

    // MARK: файлы

    private static var assets: [String: AVURLAsset] = [:]
    private static var playableCache: [String: Bool] = [:]

    static func asset(_ path: String) -> AVURLAsset {
        if let a = assets[path] { return a }
        let a = AVURLAsset(url: URL(fileURLWithPath: path), options: [AVURLAssetPreferPreciseDurationAndTimingKey: true])
        assets[path] = a
        return a
    }

    /// Читает ли система файл сама (видео — с дорожкой картинки, звук — с дорожкой звука)
    static func playable(_ path: String, video: Bool) -> Bool {
        let key = (video ? "v|" : "a|") + path
        if let v = playableCache[key] { return v }
        let a = asset(path)
        let ok = a.isPlayable && !a.tracks(withMediaType: video ? .video : .audio).isEmpty
        playableCache[key] = ok
        return ok
    }

    /// Откуда читать клип: готовая лёгкая копия, иначе сам файл, если система его читает; nil — читать нечем
    static func source(_ path: String, video: Bool) -> String? {
        if video, MProxy.enabled, let p = MProxy.lookup(path) { return p }
        if playable(path, video: video) { return path }
        // система файл не читает: копия делается, даже если лёгкие копии выключены (см. unsupported) — берём её
        if video, let p = MProxy.lookup(path) { return p }
        return nil
    }

    // MARK: что движок пока не умеет

    /// Почему проект нельзя показать новым движком (nil — можно). Попутно ставит в очередь лёгкие копии файлов, которые система не читает
    static func unsupported(_ p: MProject) -> String? {
        for c in p.clips where c.off != true {
            func r(_ s: String) -> String { Tf("%@: %@", c.kind == .title ? T("Титр") + " «" + String(c.text.prefix(30)) + "»" : c.name, T(s)) }
            switch c.kind {
            case .title:
                // титр, который ничего не рисует (пустой текст, выключенная дорожка видео), движку не мешает
                let tn = MTracks.name(c.track)
                let hiddenT = (p.soloVideoTracks ?? []).isEmpty ? (p.hideTracks ?? []).contains(tn) : !(p.soloVideoTracks ?? []).contains(tn)
                if hiddenT { continue }
                if c.adj != true, c.hide == nil, c.plate == nil, c.boxColor == nil, c.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { continue }
                continue          // все виды титров движок рисует сам
            case .video, .image:
                // эффекты (и маску по объекту вместе с ними) «запекает» в фоне сам вывод — MEnginePrep.baked
                // стоп-кадр, разворот и стабилизация — движок (MEnginePrep): готовить нечего или готовится в фоне
                break
            case .audio:
                break
            }
            // Новый движок ни от чего не отказывается (старый просмотр через ffmpeg для работы не годится): громкость выше 100 % и
            // любая обработка звука — в готовом звуке (MEnginePrep.audio), картинка, которую система не читает, — PNG через ffmpeg
            // (MEngineImages), видео, которое система не читает, — лёгкая копия (даже если копии выключены), звук из него — через ffmpeg.
            // Пока это готовится, клип не виден или не слышен; файла нет — клип пропускается
            guard c.kind == .video, FileManager.default.fileExists(atPath: c.path) else { continue }
            if !playable(c.path, video: true), MProxy.lookup(c.path) == nil {
                MProxy.ensure(c.path, duration: c.srcDuration > 0 ? c.srcDuration : nil, force: true)
            }
        }
        return nil
    }

    /// Одинаков ли звук двух сборок (громкость и затухания по дорожкам): если да, плеер не нужно сбивать
    static func sameMix(_ a: AVAudioMix?, _ b: AVAudioMix?) -> Bool {
        func sig(_ m: AVAudioMix?) -> String {
            (m?.inputParameters ?? []).map { p -> String in
                var out = "\(p.trackID):"
                var t = CMTime.zero
                var s: Float = 0, e: Float = 0
                var r = CMTimeRange()
                var n = 0
                while n < 4000, p.getVolumeRamp(for: t, startVolume: &s, endVolume: &e, timeRange: &r) {
                    out += "\(r.start.value)/\(s)/\(e);"
                    let next = CMTimeRangeGetEnd(r)
                    if next <= t { break }
                    t = next; n += 1
                }
                return out
            }.joined(separator: "|")
        }
        return sig(a) == sig(b)
    }

    /// Громкость клипа с нормализацией и усилением, как у ffmpeg
    static func gain(_ c: MClip) -> Double { c.volume * gainFactor(c) }
    /// Нормализация и усиление клипа (только вниз), множителем
    static func gainFactor(_ c: MClip) -> Double {
        let gdb = min(0, c.normalize == true ? (c.normGain ?? 0) : 0) + min(0, c.gainDB ?? 0)
        return pow(10, gdb / 20)
    }

    // MARK: сборка описания для плеера

    struct Build {
        let comp: AVMutableComposition
        let video: AVMutableVideoComposition
        let mix: AVMutableAudioMix
        let structure: String          // раскладка клипов по дорожкам: если она та же, плеер не меняет элемент, а только картинку и звук
        var mixSig = ""                // громкость, затухания, mute/solo и дакинг всех клипов: если поменялись — звук перенабирается
        var tapSig = ""                // эквалайзер и панорама на лету: если поменялись — звук перенабирается
    }

    private static let ts: CMTimeScale = 600
    private static func ct(_ s: Double) -> CMTime { CMTime(seconds: s, preferredTimescale: ts) }

    static func orientation(_ t: CGAffineTransform) -> CGImagePropertyOrientation {
        if abs(t.a) < 0.01 && t.b > 0.99 && t.c < -0.99 && abs(t.d) < 0.01 { return .right }
        if abs(t.a) < 0.01 && t.b < -0.99 && t.c > 0.99 && abs(t.d) < 0.01 { return .left }
        if t.a < -0.99 && t.d < -0.99 { return .down }
        return .up
    }

    private static func srcRange(_ c: MClip, _ t: AVAssetTrack) -> CMTimeRange {
        let tr = t.timeRange
        let s = CMTimeMaximum(ct(c.inPoint), tr.start)
        var e = CMTimeMinimum(ct(c.outPoint), tr.end)
        if e <= s { e = CMTimeAdd(s, CMTime(value: 1, timescale: ts)) }
        return CMTimeRange(start: s, end: e)
    }

    /// Клипы, которые рисуются (видео, картинки, титры на видимых дорожках), в порядке наложения:
    /// как у ffmpeg — по дорожкам снизу вверх; клип с переходом поверх клипа с дорожки выше рисуется сразу после того клипа
    static func visibleClips(_ p: MProject) -> [MClip] {
        let hidden = Set(p.hideTracks ?? []), soloV = Set(p.soloVideoTracks ?? [])
        func visible(_ c: MClip) -> Bool {
            let tn = MTracks.name(c.track)
            return soloV.isEmpty ? !hidden.contains(tn) : soloV.contains(tn)
        }
        func drawKey(_ c: MClip) -> (Int, Double, Int) {
            if c.transition != .none, let pr = MontageRender.transitionPrev(c, among: p.clips), pr.track > c.track { return (pr.track, pr.start, 1) }
            return (c.track, c.start, 0)
        }
        return p.clips.filter { ($0.kind == .video || $0.kind == .image || $0.kind == .title) && $0.off != true && visible($0) }
            .sorted { drawKey($0) < drawKey($1) }
    }

    /// Переход в начале клипа, переход следующего клипа поверх его конца и слои перехода поверх всего
    static func transInfo(_ c: MClip, _ p: MProject) -> (tin: (type: MTransition, d: Double)?, tout: (type: MTransition, next: Double, d: Double)?, extras: [MEngineExtra]) {
        var tin: (type: MTransition, d: Double)?
        var extras: [MEngineExtra] = []
        if let ti = MontageRender.transitionIn(c, among: p.clips) {
            let d = min(ti.d, c.duration)
            tin = (ti.type, d)
            switch ti.type {
            case .dip: extras.append(MEngineExtra(kind: .dip, s: c.start, d: d))
            case .flash: extras.append(MEngineExtra(kind: .flash, s: c.start, d: d))
            case .filmDissolve: extras.append(MEngineExtra(kind: .tint(CIColor(red: 1, green: 0xF1 / 255.0, blue: 0xD6 / 255.0), inFrac: 0.5, outFrac: 0.5, mul: 0.35), s: c.start, d: d))
            case .lightLeak: extras.append(MEngineExtra(kind: .tint(CIColor(red: 1, green: 0x8A / 255.0, blue: 0x2B / 255.0), inFrac: 0.4, outFrac: 0.6, mul: 0.8), s: c.start, d: d))
            case .pageTurn: extras.append(MEngineExtra(kind: .pageShadow, s: c.start, d: d))
            default: break
            }
        }
        var tout: (type: MTransition, next: Double, d: Double)?
        if let to = MontageRender.transitionOut(c, among: p.clips) { tout = (to.type, to.next.start, to.d) }
        return (tin, tout, extras)
    }

    /// Слой титра (текст, подложка или корректирующий слой); nil — титр ничего не рисует
    static func titleLayer(_ c: MClip, _ p: MProject) -> MEngineLayer? {
        var L = MEngineLayer(trackID: kCMPersistentTrackID_Invalid, clip: c, imagePath: nil, orient: .up)
        let tr = transInfo(c, p)
        L.tin = tr.tin; L.tout = tr.tout; L.extras = tr.extras
        if c.adj != true {
            if let ps = c.plate, let st = MPlateStyle(rawValue: ps) {
                let pw = max(32, Int((Double(p.width) * (c.plateW ?? 0.8)).rounded())), ph = max(32, Int((Double(p.height) * (c.plateH ?? 0.2)).rounded()))
                guard let f = mtPlateFile(st, w: pw, h: ph, look: c.plateLook) else { return nil }
                L.platePath = f.path
            } else {
                guard !c.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                      let fp = MFonts.file(family: c.fontName, bold: c.bold == true, italic: c.italic == true) ?? MontageRender.fontPath() else { return nil }
                L.fontPath = fp
            }
        }
        return L
    }

    static func sceneSize(_ p: MProject, maxSide: CGFloat) -> (CGFloat, CGFloat) {
        let k = min(1, maxSide / CGFloat(max(1, max(p.width, p.height))))
        return (CGFloat(max(2, Int((CGFloat(p.width) * k / 2).rounded()) * 2)), CGFloat(max(2, Int((CGFloat(p.height) * k / 2).rounded()) * 2)))
    }

    /// Отпечаток всего, от чего зависит сборка плеера (раскладка дорожек, звук, подготовленные файлы), без того, что только рисуется поверх:
    /// цвет, место, размер, поворот, отражение, обрезка, прозрачность, режим наложения, движение по ключам, оформление титров.
    /// Если отпечаток тот же — сборку не строим, меняем только описание кадра (sceneOnly)
    static func compSig(_ p0: MProject, split: Bool) -> String {
        var p = p0
        var extra = "s\(split ? 1 : 0)\(MEngine.split != nil ? 1 : 0)"        // шторка «до и после» добавляет в сборку дорожки исходников
        for i in p.clips.indices {
            let c = p0.clips[i]
            // готовность подготовленных файлов: появился файл — меняется сборка
            if c.kind == .video || c.kind == .image {
                if MEnginePrep.needsBake(c) { extra += "|b\(c.id):" + (MEnginePrep.baked(c, p0)?.path ?? "-") }
                else if c.kind == .video {
                    extra += "|v\(c.id):" + (source(c.path, video: true) ?? "-")
                    if MEnginePrep.needsVideo(c) { extra += ":" + (MEnginePrep.video(c, fps: p0.fps) ?? "-") }
                }
            }
            if c.hasOwnSound {
                let a = c.kind == .video ? (source(c.path, video: true) ?? source(c.path, video: false)) : source(c.path, video: false)
                extra += "|a\(c.id):" + (a ?? "-")
                if MEnginePrep.needsAudio(c) || a == nil { extra += ":" + (MEnginePrep.audio(c) ?? "-") }
            }
            var q = c
            q.color = nil; q.vignette = nil; q.box = nil; q.scale = 1; q.pos = 4; q.posX = nil; q.posY = nil; q.crop = nil
            q.angle = nil; q.rot = nil; q.flipH = nil; q.flipV = nil; q.opacity = nil; q.blendMode = nil; q.tx = nil; q.ty = nil
            q.keyEase = nil; q.pathSpline = nil; q.animKind = nil; q.linearKeys = nil
            if !(c.animVol || c.animEqL || c.animEqM || c.animEqH) { q.keys = nil }
            q.text = ""; q.textSize = 0; q.textColor = ""; q.textPos = 0; q.fontName = nil; q.bold = nil; q.italic = nil; q.shadow = nil
            q.textAlign = nil; q.outline = nil; q.outlineColor = nil; q.boxColor = nil
            q.plate = nil; q.plateW = nil; q.plateColor = nil; q.plateOpacity = nil; q.plateImage = nil; q.plateSolid = nil; q.plateFit = nil
            q.plateRough = nil; q.plateBorder = nil; q.plateBorderColor = nil; q.plateShadow = nil; q.plateFeather = nil; q.plateH = nil
            q.crawl = nil; q.animIn = nil; q.animOut = nil; q.animDur = nil; q.hide = nil; q.name = ""
            q.keying = nil                 // вырезание фона по цвету рисует сам движок (MEngineFx.key), в запекание не входит
            p.clips[i] = q
        }
        let total = p0.clips.map { $0.end }.max() ?? 0
        if let d = MEngineDuck.envelope(p0, total: total) { extra += "|d\(d.count)" }
        let enc = JSONEncoder()
        enc.outputFormatting = .sortedKeys
        let body = (try? enc.encode(MontageModel.previewProjection(p))).map { String(decoding: $0, as: UTF8.self) } ?? UUID().uuidString
        return body + extra
    }

    /// Новое описание кадра для той же сборки: дорожки видео берутся у прежних слоев тех же клипов, остальное считается заново.
    /// nil — так нельзя (новый клип с видео, которого в сборке нет): нужна полная сборка
    static func sceneOnly(_ p: MProject, prev: [MEngineLayer], maxSide: CGFloat = 1280, split: Bool = true) -> MEngineScene? {
        var byClip: [UUID: MEngineLayer] = [:]
        for L in prev where L.trackID != kCMPersistentTrackID_Invalid { byClip[L.clip.id] = L }
        var layers: [MEngineLayer] = []
        for c in visibleClips(p) {
            if c.kind == .title {
                if let L = titleLayer(c, p) { layers.append(L) }
                continue
            }
            let tr = transInfo(c, p)
            if var L = byClip[c.id] {
                L.clip = c; L.tin = tr.tin; L.tout = tr.tout; L.extras = tr.extras
                layers.append(L)
            } else if c.kind == .image, !MEnginePrep.needsBake(c) {
                layers.append(MEngineLayer(trackID: kCMPersistentTrackID_Invalid, clip: c, imagePath: c.path, orient: .up, origMax: MEngineImages.origMax(c.path),
                                           tin: tr.tin, tout: tr.tout, extras: tr.extras))
            } else if prev.contains(where: { $0.clip.id == c.id }) || source(c.path, video: true) != nil || MEnginePrep.needsBake(c) {
                return nil
            }
            // клип с видео, которого в сборке нет и не будет (файл не читается): пропускается, как в полной сборке
        }
        let (rw, rh) = sceneSize(p, maxSide: maxSide)
        let sc = MEngineScene(RW: rw, RH: rh, k: rw / CGFloat(max(1, p.width)), layers: layers)
        sc.split = split
        return sc
    }

    static func build(_ p: MProject, maxSide: CGFloat = 1280, split: Bool = true, meters: Bool = false) -> Build? {
        let total = p.clips.map { $0.end }.max() ?? 0
        guard total > 0.05, let baseURL = baseMovie(), let bt = asset(baseURL.path).tracks(withMediaType: .video).first else { return nil }
        let comp = AVMutableComposition()
        guard let base = comp.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid) else { return nil }
        // чёрная основа на всю длину монтажа: по ней идёт время, даже если в каком-то месте одни картинки или пусто
        try? base.insertTimeRange(bt.timeRange, of: bt, at: .zero)
        base.scaleTimeRange(CMTimeRange(start: .zero, duration: bt.timeRange.duration), toDuration: ct(total))
        var structure = "\(total)"

        let vis = visibleClips(p)
        func trans(_ c: MClip) -> (tin: (type: MTransition, d: Double)?, tout: (type: MTransition, next: Double, d: Double)?, extras: [MEngineExtra]) { transInfo(c, p) }
        var vTracks: [AVMutableCompositionTrack] = []
        var vEnds: [Double] = []
        var layers: [MEngineLayer] = []
        for c in vis {
            if c.kind == .title {
                if let L = titleLayer(c, p) { layers.append(L) }
                continue
            }
            // эффекты: кусок, «запечённый» самим выводом (цвет, эффекты, разворот, скорость, отражение, поворот, обрезка — уже внутри)
            var bake: (path: String, origMax: CGFloat, cropBaked: Bool)?
            if MEnginePrep.needsBake(c) { bake = MEnginePrep.baked(c, p) }
            if c.kind == .image, bake == nil {
                let tr = trans(c)
                layers.append(MEngineLayer(trackID: kCMPersistentTrackID_Invalid, clip: c, imagePath: c.path, orient: .up, origMax: MEngineImages.origMax(c.path),
                                           tin: tr.tin, tout: tr.tout, extras: tr.extras))
                continue
            }
            // разворот и стабилизация: готовый кусок (отрезок файла в обычную скорость); пока он готовится — клип как есть
            var vsrc = source(c.path, video: true)
            var prepped = false
            if let bk = bake { vsrc = bk.path }
            else if MEnginePrep.needsVideo(c), let pp = MEnginePrep.video(c, fps: p.fps) { vsrc = pp; prepped = true }
            guard let src = vsrc, let st = asset(src).tracks(withMediaType: .video).first else { continue }
            var slot = vEnds.firstIndex { $0 <= c.start + 0.0001 }
            if slot == nil, let nt = comp.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid) {
                vTracks.append(nt); vEnds.append(0); slot = vTracks.count - 1
            }
            guard let i = slot else { continue }
            let range: CMTimeRange
            if bake != nil {
                range = CMTimeRange(start: st.timeRange.start, duration: CMTimeMinimum(st.timeRange.duration, ct(c.duration)))
            } else if c.freeze == true {
                // стоп-кадр: один кадр файла, растянутый на весь клип
                let fr = Double(st.nominalFrameRate > 1 ? st.nominalFrameRate : 30)
                let one = CMTime(value: 1, timescale: CMTimeScale(max(1, Int32(fr.rounded()))))
                var s0 = CMTimeMaximum(ct(c.freezeAt ?? c.inPoint), st.timeRange.start)
                if CMTimeAdd(s0, one) > st.timeRange.end { s0 = CMTimeMaximum(st.timeRange.start, CMTimeSubtract(st.timeRange.end, one)) }
                range = CMTimeRange(start: s0, duration: one)
            } else if prepped {
                range = CMTimeRange(start: st.timeRange.start, duration: CMTimeMinimum(st.timeRange.duration, ct(max(0.05, c.outPoint - c.inPoint))))
            } else {
                range = srcRange(c, st)
            }
            let at = CMTimeMaximum(ct(c.start), vTracks[i].timeRange.end.isValid ? vTracks[i].timeRange.end : .zero)
            do { try vTracks[i].insertTimeRange(range, of: st, at: at) } catch { continue }
            if bake != nil {
                // запечённый кусок уже в скорости стола
            } else if c.freeze == true {
                vTracks[i].scaleTimeRange(CMTimeRange(start: at, duration: range.duration), toDuration: ct(c.duration))
            } else if abs(c.speed - 1) > 0.0001 {
                vTracks[i].scaleTimeRange(CMTimeRange(start: at, duration: range.duration), toDuration: CMTimeMultiplyByFloat64(range.duration, multiplier: 1 / c.speed))
            }
            vEnds[i] = c.end
            let md = p.media.first { $0.path == c.path }
            let tr = trans(c)
            var L = MEngineLayer(trackID: vTracks[i].trackID, clip: c, imagePath: nil, orient: orientation(st.preferredTransform),
                                 origMax: bake?.origMax ?? CGFloat(max(md?.pw ?? 0, md?.ph ?? 0)), tin: tr.tin, tout: tr.tout, extras: tr.extras)
            if let bk = bake {
                L.baked = true; L.cropBaked = bk.cropBaked
                // «до и после»: исходник того же клипа на своей дорожке, чтобы слева было видно его без эффектов
                if split, MEngine.split != nil, c.kind == .video, let rs = source(c.path, video: true), let rst = asset(rs).tracks(withMediaType: .video).first {
                    var rslot = vEnds.firstIndex { $0 <= c.start + 0.0001 }
                    if rslot == nil, let nt = comp.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid) {
                        vTracks.append(nt); vEnds.append(0); rslot = vTracks.count - 1
                    }
                    if let j = rslot {
                        let rr: CMTimeRange
                        if c.freeze == true {
                            let fr = Double(rst.nominalFrameRate > 1 ? rst.nominalFrameRate : 30)
                            let one = CMTime(value: 1, timescale: CMTimeScale(max(1, Int32(fr.rounded()))))
                            var s0 = CMTimeMaximum(ct(c.freezeAt ?? c.inPoint), rst.timeRange.start)
                            if CMTimeAdd(s0, one) > rst.timeRange.end { s0 = CMTimeMaximum(rst.timeRange.start, CMTimeSubtract(rst.timeRange.end, one)) }
                            rr = CMTimeRange(start: s0, duration: one)
                        } else { rr = srcRange(c, rst) }
                        let rat = CMTimeMaximum(ct(c.start), vTracks[j].timeRange.end.isValid ? vTracks[j].timeRange.end : .zero)
                        if (try? vTracks[j].insertTimeRange(rr, of: rst, at: rat)) != nil {
                            let target = c.freeze == true ? ct(c.duration) : CMTimeMultiplyByFloat64(rr.duration, multiplier: 1 / c.speed)
                            if c.freeze == true || abs(c.speed - 1) > 0.0001 { vTracks[j].scaleTimeRange(CMTimeRange(start: rat, duration: rr.duration), toDuration: target) }
                            vEnds[j] = c.end
                            L.rawTrackID = vTracks[j].trackID
                            L.rawOrient = orientation(rst.preferredTransform)
                            structure += "|r\(c.id):\(j)"
                        }
                    }
                }
            }
            layers.append(L)
            structure += "|v\(c.id):\(i):\(c.start):\(c.inPoint):\(c.outPoint):\(c.speed):\(c.freeze == true ? "f\(c.freezeAt ?? 0)" : ""):\(src)"
        }

        // звук: все клипы со своим звуком (выключенные дорожками — с нулевой громкостью, чтобы mute и solo не меняли раскладку)
        let muteSet = Set(p.muteTracks ?? []), soloSet = Set(p.soloTracks ?? [])
        var aTracks: [AVMutableCompositionTrack] = []
        var aEnds: [Double] = []
        var params: [AVMutableAudioMixInputParameters] = []
        let duck = MEngineDuck.envelope(p, total: total)
        var mixSig = "d\(duck?.count ?? -1):\(p.duckOn == true):\(p.duckDepth ?? 0):\(p.duckAttack ?? 0):\(p.duckRelease ?? 0):\(p.duckTracks ?? [])"
        var tapSegs: [[MTapSeg]] = []
        for c in p.clips.filter({ $0.hasOwnSound && $0.off != true }).sorted(by: { ($0.start, $0.track) < ($1.start, $1.track) }) {
            var src = c.kind == .video ? (source(c.path, video: true) ?? source(c.path, video: false)) : source(c.path, video: false)
            // обработанный звук (уже со скоростью и разворотом); пока готовится — звук клипа как есть
            var prepA = false
            if MEnginePrep.needsAudio(c) || src == nil, FileManager.default.fileExists(atPath: c.path), let pa = MEnginePrep.audio(c) { src = pa; prepA = true }
            guard let s = src, let st = asset(s).tracks(withMediaType: .audio).first else { continue }
            var slot = aEnds.firstIndex { $0 <= c.start + 0.0001 }
            if slot == nil, let nt = comp.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid) {
                aTracks.append(nt); aEnds.append(0); params.append(AVMutableAudioMixInputParameters(track: nt)); slot = aTracks.count - 1
            }
            guard let i = slot else { continue }
            let range = prepA ? CMTimeRange(start: st.timeRange.start, duration: CMTimeMinimum(st.timeRange.duration, ct(c.duration))) : srcRange(c, st)
            let at = CMTimeMaximum(ct(c.start), aTracks[i].timeRange.end.isValid ? aTracks[i].timeRange.end : .zero)
            do { try aTracks[i].insertTimeRange(range, of: st, at: at) } catch { continue }
            let scaled = !prepA && abs(c.speed - 1) > 0.0001
            let dur = scaled ? CMTimeMultiplyByFloat64(range.duration, multiplier: 1 / c.speed) : range.duration
            if scaled { aTracks[i].scaleTimeRange(CMTimeRange(start: at, duration: range.duration), toDuration: dur) }
            aEnds[i] = c.end
            structure += "|a\(c.id):\(i):\(c.start):\(c.inPoint):\(c.outPoint):\(c.speed):\(s)"
            // громкость и затухания
            let tn = MTracks.name(c.track)
            let silent = soloSet.isEmpty ? muteSet.contains(tn) : !soloSet.contains(tn)
            let fg = prepA ? MEnginePrep.fileGain(c) : 1          // часть громкости выше 100 % уже в готовом звуке
            let vol = Float(silent ? 0 : min(1, max(0, gain(c) / fg)))
            let d = CMTimeGetSeconds(dur)
            let fi = min(c.fadeIn, d), fo = min(c.fadeOut, max(0, d - fi))
            let pr = params[i]
            // эквалайзер и панорама на лету (если звук не обработан заранее) и уровни для индикаторов
            while tapSegs.count <= i { tapSegs.append([]) }
            tapSegs[i].append(MTapSeg(c, at: CMTimeGetSeconds(at), d: d, prepped: prepA))
            // звуковые затухания переходов (как afade у ffmpeg): проявление в начале клипа и затухание под следующий клип
            var tinD = 0.0, toutAt = -1.0, toutD = 0.0
            if c.kind == .video {
                if let ti = MontageRender.transitionIn(c, among: p.clips), ti.prev != nil { tinD = min(ti.d, d) }
                if let to = MontageRender.transitionOut(c, among: p.clips) { toutAt = to.next.start - c.start; toutD = to.d }
            } else if let ao = MontageRender.audioOverlap(c, among: p.clips) {
                // звук заехал на соседний звук той же дорожки (звук клипа с переходом): плавная смена по нахлёсту
                if ao.inD > 0.01 { tinD = min(ao.inD, d) }
                if ao.outD > 0.01 { toutAt = ao.outAt; toutD = ao.outD }
            }
            // дакинг: звук не с дорожки диктора притухает, пока диктор говорит
            let duckEnv = (duck != nil && !MEngineDuck.isVoice(c, p) && !silent) ? duck : nil
            mixSig += "|\(i):\(c.id):\(vol):\(fi):\(fo):\(tinD):\(toutAt):\(toutD):\(duckEnv != nil)"
            if c.animVol { mixSig += ":" + (c.keys ?? []).map { "\($0.t)/\($0.vol ?? -1)" }.joined(separator: ",") }
            if c.animVol || tinD > 0.01 || toutAt >= 0 || duckEnv != nil {
                // громкость по ключам вместе с затуханиями: ломаная с шагом 0,05 с
                let ks = c.keys ?? []
                let g = silent ? 0 : gainFactor(c) / fg
                func env(_ x: Double) -> Float {
                    var v = (c.animVol && !ks.isEmpty ? mkInterp(ks, x, ease: true) { $0.vol ?? c.volume } : c.volume) * g
                    if fi > 0.01, x < fi { v *= x / fi }
                    if fo > 0.01, x > d - fo { v *= max(0, (d - x) / fo) }
                    if tinD > 0.01, x < tinD { v *= x / tinD }
                    if toutAt >= 0, x > toutAt { v *= max(0, 1 - (x - toutAt) / max(0.001, toutD)) }
                    if let e = duckEnv {
                        let j = Int((c.start + x) / MEngineDuck.step)
                        if j >= 0 && j < e.count { v *= Double(e[j]) }
                    }
                    return Float(min(1, max(0, v)))
                }
                // только затухания переходов: плоская громкость и две короткие кривые у стыков (а не сотни кусочков на весь клип — миксер тормозил)
                if !c.animVol, duckEnv == nil, fi <= 0.01, fo <= 0.01, tinD <= 0.01 || toutAt < 0 || toutAt >= tinD {
                    let lvl = Float(min(1, max(0, c.volume * g)))
                    pr.setVolume(tinD > 0.01 ? 0 : lvl, at: at)
                    if tinD > 0.01 { pr.setVolumeRamp(fromStartVolume: 0, toEndVolume: lvl, timeRange: CMTimeRange(start: at, duration: ct(min(tinD, d)))) }
                    if toutAt >= 0 {
                        let e0 = min(d, toutAt + toutD)
                        if e0 > toutAt + 0.0001 {
                            let endV = Float(min(1, max(0, env(e0))))
                            pr.setVolumeRamp(fromStartVolume: lvl, toEndVolume: endV, timeRange: CMTimeRange(start: CMTimeAdd(at, ct(toutAt)), duration: ct(e0 - toutAt)))
                            if e0 < d { pr.setVolume(endV, at: CMTimeAdd(at, ct(e0))) }
                        }
                    }
                    continue
                }
                // громкость считается с шагом 0,05 с, но в миксер идут точки только там, где она меняет ход: ровный участок или прямая
                // часть затухания — один отрезок (у 10-минутного клипа с дакингом — десятки отрезков вместо 12 000)
                let step = 0.05
                var pts: [(x: Double, v: Float)] = []
                var x = 0.0
                while x < d - 0.0001 { pts.append((x, env(x))); x += step }
                pts.append((d, env(d)))
                // отрезок от последней оставленной точки тянется, пока все точки между ними лежат на прямой (±0,002); не длиннее 30 с
                var keep: [(x: Double, v: Float)] = [pts[0]]
                var ai = 0, bi = 1
                while bi < pts.count {
                    var ok = pts[bi].x - pts[ai].x <= 30
                    if ok, bi - ai > 1 {
                        let a0 = pts[ai], b0 = pts[bi]
                        for k in (ai + 1)..<bi {
                            let lin = a0.v + (b0.v - a0.v) * Float((pts[k].x - a0.x) / max(0.0001, b0.x - a0.x))
                            if abs(pts[k].v - lin) > 0.002 { ok = false; break }
                        }
                    }
                    if ok { bi += 1 } else { ai = bi - 1; keep.append(pts[ai]) }
                }
                if keep.last?.x != pts[pts.count - 1].x { keep.append(pts[pts.count - 1]) }
                for k in 0..<(keep.count - 1) {
                    let a0 = keep[k], b0 = keep[k + 1]
                    guard b0.x - a0.x > 0.0001 else { continue }
                    pr.setVolumeRamp(fromStartVolume: a0.v, toEndVolume: b0.v, timeRange: CMTimeRange(start: CMTimeAdd(at, ct(a0.x)), duration: ct(b0.x - a0.x)))
                }
                continue
            }
            if fi > 0.01 {
                pr.setVolumeRamp(fromStartVolume: 0, toEndVolume: vol, timeRange: CMTimeRange(start: at, duration: ct(fi)))
            } else {
                pr.setVolume(vol, at: at)
            }
            if fo > 0.01 {
                pr.setVolumeRamp(fromStartVolume: vol, toEndVolume: 0, timeRange: CMTimeRange(start: CMTimeSubtract(CMTimeAdd(at, dur), ct(fo)), duration: ct(fo)))
            }
        }
        var tapSig = ""
        var meterLayout: [[(s: Double, e: Double, track: Int)]] = []
        for i in 0..<params.count {
            let segs = i < tapSegs.count ? tapSegs[i] : []
            meterLayout.append(segs.map { ($0.s, $0.e, $0.track) })
            let dsp = segs.contains { $0.needsTap }
            if dsp { tapSig += "|\(i):" + segs.map { $0.sig }.joined(separator: ",") }
            // обработчик звука на лету — только для индикаторов (просмотр их не включает): с ним плеер мог не стартовать.
            // Эквалайзер, панорама и усиление — в готовом файле (MEnginePrep.audio); пока файл готовится, клип звучит без них
            _ = dsp
            if meters { params[i].audioTapProcessor = MEngineTap.make(slot: i, segs: segs, meter: meters) }
        }
        if meters { MEngineMeter.setLayout(meterLayout) }
        // сборка не длиннее монтажа: если какая-то дорожка (звук или картинка файла) ушла за конец последнего клипа, хвост отрезается —
        // иначе плеер мог встать за концом монтажа и «играть» оттуда, стоя на месте. Сколько отрезано — в журнал просмотра
        let endT = ct(total)
        if comp.duration > endT {
            let extra = (comp.duration - endT).seconds
            comp.removeTimeRange(CMTimeRange(start: endT, end: comp.duration))
            let df = DateFormatter(); df.dateFormat = "HH:mm:ss"
            let line = df.string(from: Date()) + " — " + String(format: "Сборка длиннее монтажа на %.2f с: хвост отрезан", extra)
            DispatchQueue.main.async { MontageModel.buildLog.append(line) }
        }
        let mix = AVMutableAudioMix()
        mix.inputParameters = params

        let (rw, rh) = sceneSize(p, maxSide: maxSide)
        let scene = MEngineScene(RW: rw, RH: rh, k: rw / CGFloat(max(1, p.width)), layers: layers)
        scene.split = split
        let vc = AVMutableVideoComposition()
        vc.customVideoCompositorClass = MEngineCompositor.self
        vc.frameDuration = CMTime(value: 1, timescale: CMTimeScale(max(1, p.fps)))
        vc.renderSize = CGSize(width: rw, height: rh)
        // цвет сборки не задаётся (как в сборке, где «до и после» не высветляло кадр, а монитор совпадал с выводом):
        // система не переводит HDR сама, кадры приходят как есть и переводятся таблицей MEngineHDR — той же формулой, что у вывода;
        // готовый кадр движок сам помечает как обычное видео BT.709 (render)
        vc.instructions = [MEngineInstruction(range: CMTimeRange(start: .zero, duration: comp.duration), scene: scene,
                                              tracks: vTracks.map { NSNumber(value: $0.trackID) })]
        return Build(comp: comp, video: vc, mix: mix, structure: structure, mixSig: mixSig, tapSig: tapSig)
    }

    /// Крошечный чёрный ролик-основа (делается один раз)
    private static var baseURL: URL?
    static func baseMovie() -> URL? {
        if let u = baseURL { return u }
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("StartForMac/MontageEngine", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let u = dir.appendingPathComponent("black.mov")
        if FileManager.default.fileExists(atPath: u.path) { baseURL = u; return u }
        let tmp = dir.appendingPathComponent("black-part.mov")
        try? FileManager.default.removeItem(at: tmp)
        guard let w = try? AVAssetWriter(outputURL: tmp, fileType: .mov) else { return nil }
        let inp = AVAssetWriterInput(mediaType: .video, outputSettings: [AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: 64, AVVideoHeightKey: 64])
        let ad = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: inp, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA, kCVPixelBufferWidthKey as String: 64, kCVPixelBufferHeightKey as String: 64])
        guard w.canAdd(inp) else { return nil }
        w.add(inp)
        guard w.startWriting() else { return nil }
        w.startSession(atSourceTime: .zero)
        for i in 0..<10 {
            var waited = 0
            while !inp.isReadyForMoreMediaData && waited < 2000 { usleep(1000); waited += 1 }
            var pb: CVPixelBuffer?
            if let pool = ad.pixelBufferPool { CVPixelBufferPoolCreatePixelBuffer(nil, pool, &pb) }
            if pb == nil { CVPixelBufferCreate(nil, 64, 64, kCVPixelFormatType_32BGRA, nil, &pb) }
            guard let b = pb else { return nil }
            CVPixelBufferLockBaseAddress(b, [])
            if let a = CVPixelBufferGetBaseAddress(b) { memset(a, 0, CVPixelBufferGetBytesPerRow(b) * CVPixelBufferGetHeight(b)) }
            CVPixelBufferUnlockBaseAddress(b, [])
            ad.append(b, withPresentationTime: CMTime(value: Int64(i), timescale: 10))
        }
        inp.markAsFinished()
        w.endSession(atSourceTime: CMTime(value: 10, timescale: 10))
        let sem = DispatchSemaphore(value: 0)
        w.finishWriting { sem.signal() }
        sem.wait()
        guard w.status == .completed else { return nil }
        try? FileManager.default.removeItem(at: u)
        try? FileManager.default.moveItem(at: tmp, to: u)
        baseURL = u
        return u
    }
}

// MARK: - сцена и компоновщик кадров

struct MEngineLayer {
    let trackID: CMPersistentTrackID
    var clip: MClip                   // меняется в sceneOnly: правка цвета, места, титра — без новой сборки
    let imagePath: String?
    let orient: CGImagePropertyOrientation
    var origMax: CGFloat = 0          // бо́льшая сторона исходного файла (0 — неизвестна): размытие и резкость ffmpeg считает в его точках
    var tin: (type: MTransition, d: Double)? = nil                       // переход в начале клипа
    var tout: (type: MTransition, next: Double, d: Double)? = nil        // переход следующего клипа поверх конца этого
    var extras: [MEngineExtra] = []                                      // слои перехода поверх всего (затемнение, вспышка…)
    var fontPath: String? = nil                                          // титр: файл шрифта
    var platePath: String? = nil                                         // титр-подложка: готовая картинка
    var baked = false                 // кусок «запечён» выводом: цвет, эффекты, отражение и поворот уже внутри
    var rawTrackID: CMPersistentTrackID = kCMPersistentTrackID_Invalid   // «до и после»: тот же клип без запекания (исходник)
    var rawOrient: CGImagePropertyOrientation = .up
    var cropBaked = false             // и обрезка тоже (кроме обрезки по ключам)
    var pip: Bool { clip.box != nil || clip.scale < 0.999 || !(clip.keys ?? []).isEmpty }
}

final class MEngineScene {
    let RW: CGFloat, RH: CGFloat, k: CGFloat
    let layers: [MEngineLayer]
    var split = true                  // шторка «до и после» действует (в окне просмотра); у снимка и полного экрана — нет
    /// Слои, разложенные по секундам: в каждой ячейке — номера слоев (по порядку наложения), которые в эту секунду что-то рисуют
    /// (сам клип или его слой перехода). Каждый кадр перебирает только свою ячейку, а не все слои проекта
    private let buckets: [[Int]]
    init(RW: CGFloat, RH: CGFloat, k: CGFloat, layers: [MEngineLayer]) {
        self.RW = RW; self.RH = RH; self.k = k; self.layers = layers
        var b: [[Int]] = []
        for (i, L) in layers.enumerated() {
            var lo = L.clip.start, hi = L.clip.end
            for x in L.extras { lo = min(lo, x.s - x.d); hi = max(hi, x.s + x.d) }
            let a = max(0, Int(floor(lo)) - 1), z = max(a, Int(floor(hi)) + 1)
            guard z < 200_000 else { continue }
            if b.count <= z { b.append(contentsOf: Array(repeating: [], count: z + 1 - b.count)) }
            for j in a...z { b[j].append(i) }
        }
        buckets = b
    }
    /// Номера слоев, которые могут рисовать в момент t (по порядку наложения)
    func layerIndices(at t: Double) -> [Int] {
        let j = Int(floor(max(0, t)))
        return j < buckets.count ? buckets[j] : []
    }
}

final class MEngineInstruction: NSObject, AVVideoCompositionInstructionProtocol, @unchecked Sendable {
    let timeRange: CMTimeRange
    let enablePostProcessing = false
    let containsTweening = true
    let requiredSourceTrackIDs: [NSValue]?
    let passthroughTrackID = kCMPersistentTrackID_Invalid
    var scene: MEngineScene           // меняется на месте, когда раскладка та же (правка цвета, шторка): см. reload
    init(range: CMTimeRange, scene: MEngineScene, tracks: [NSValue]) {
        timeRange = range; self.scene = scene; requiredSourceTrackIDs = tracks
    }
}

final class MEngineCompositor: NSObject, AVVideoCompositing {
    // кадры источников в их собственном виде (как в сборке, где «до и после» на HDR заработало без высветления)
    let sourcePixelBufferAttributes: [String: any Sendable]? = [
        kCVPixelBufferPixelFormatTypeKey as String: [kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange, kCVPixelFormatType_420YpCbCr10BiPlanarFullRange,
                                                     kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange, kCVPixelFormatType_420YpCbCr8BiPlanarFullRange,
                                                     kCVPixelFormatType_32BGRA] as [OSType],
        kCVPixelBufferMetalCompatibilityKey as String: true]
    let requiredPixelBufferAttributesForRenderContext: [String: any Sendable] = [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
                                                                         kCVPixelBufferMetalCompatibilityKey as String: true]
    // HDR кадры приходят «как есть», без системного перевода: их переводит MEngineHDR той же формулой, что и вывод
    let supportsWideColorSourceFrames = true
    let supportsHDRSourceFrames = true
    private static let ctx = CIContext(options: [.cacheIntermediates: false])
    private let queue = DispatchQueue(label: "montage.engine.render", qos: .userInteractive)
    /// Последний кадр клипа: если исходник кончился чуть раньше границы клипа, держим его (как tpad у ffmpeg) — стык не моргает
    private var last: [UUID: CIImage] = [:]

    func renderContextChanged(_ newRenderContext: AVVideoCompositionRenderContext) {}
    func cancelAllPendingVideoCompositionRequests() {}

    func startRequest(_ r: AVAsynchronousVideoCompositionRequest) {
        queue.async { self.render(r) }
    }

    private func render(_ r: AVAsynchronousVideoCompositionRequest) {
        guard let ins = r.videoCompositionInstruction as? MEngineInstruction, let out = r.renderContext.newPixelBuffer() else {
            r.finish(with: NSError(domain: "MEngine", code: 1)); return
        }
        let sc = ins.scene
        let t = r.compositionTime.seconds
        let full = CGRect(x: 0, y: 0, width: sc.RW, height: sc.RH)
        if last.count > 64 { last.removeAll() }
        if lastRaw.count > 64 { lastRaw.removeAll() }
        var img = compose(r, sc, t, full, before: false)
        if sc.split, let s = MEngine.split {
            // «до и после»: левая часть кадра — тот же монтаж без цветокоррекции и эффектов
            let cut = max(0, min(1, s)) * sc.RW
            let before = compose(r, sc, t, full, before: true)
            img = before.cropped(to: CGRect(x: 0, y: 0, width: cut, height: sc.RH)).composited(over: img)
            // линия и подписи рисуются в самом кадре, а не поверх плеера: слой интерфейса над видео менял то, как система
            // показывает кадр (всё высветлялось, пока шторка включена)
            img = Self.splitMarks(over: img, cut: cut, sc: sc)
        }
        // готовый кадр — всегда обычное видео BT.709: когда в сборке есть дорожка HDR (например, исходник для «до и после»),
        // буфер мог прийти с метками HDR, и тогда система показывала кадр высветленным и тусклым
        CVBufferSetAttachment(out, kCVImageBufferColorPrimariesKey, kCVImageBufferColorPrimaries_ITU_R_709_2, .shouldPropagate)
        CVBufferSetAttachment(out, kCVImageBufferTransferFunctionKey, kCVImageBufferTransferFunction_ITU_R_709_2, .shouldPropagate)
        CVBufferSetAttachment(out, kCVImageBufferYCbCrMatrixKey, kCVImageBufferYCbCrMatrix_ITU_R_709_2, .shouldPropagate)
        Self.ctx.render(img.cropped(to: full), to: out)
        r.finish(withComposedVideoFrame: out)
    }

    private var lastRaw: [UUID: CIImage] = [:]

    private static var labelCache: [String: CIImage] = [:]
    private static let labelLock = NSLock()
    /// Подпись «До» / «После»: белый текст на тёмной плашке
    private static func label(_ text: String, size: CGFloat) -> CIImage? {
        let key = "\(text)|\(Int(size))"
        labelLock.lock(); defer { labelLock.unlock() }
        if let c = labelCache[key] { return c }
        guard let f = CIFilter(name: "CITextImageGenerator") else { return nil }
        f.setValue(text, forKey: "inputText")
        f.setValue("HelveticaNeue-Bold", forKey: "inputFontName")
        f.setValue(size, forKey: "inputFontSize")
        f.setValue(1, forKey: "inputScaleFactor")
        guard let txt = f.outputImage else { return nil }
        // текст из генератора чёрный на прозрачном: делаем белым
        let white = txt.applyingFilter("CIColorMatrix", parameters: ["inputRVector": CIVector(x: 0, y: 0, z: 0, w: 0), "inputGVector": CIVector(x: 0, y: 0, z: 0, w: 0),
                                                                     "inputBVector": CIVector(x: 0, y: 0, z: 0, w: 0), "inputBiasVector": CIVector(x: 1, y: 1, z: 1, w: 0)])
        let pad = size * 0.45
        let box = CGRect(x: 0, y: 0, width: txt.extent.width + pad * 2, height: txt.extent.height + pad)
        let bg = CIImage(color: CIColor(red: 0, green: 0, blue: 0, alpha: 0.55)).cropped(to: box)
        let img = white.transformed(by: CGAffineTransform(translationX: pad - txt.extent.minX, y: pad / 2 - txt.extent.minY)).composited(over: bg)
        labelCache[key] = img
        return img
    }

    /// Линия шторки и подписи «До» и «После» прямо в кадре
    static func splitMarks(over img: CIImage, cut: CGFloat, sc: MEngineScene) -> CIImage {
        let w = max(2, (sc.RW / 360).rounded())
        var out = CIImage(color: CIColor(red: 0, green: 0, blue: 0, alpha: 0.45)).cropped(to: CGRect(x: cut - w / 2 - 1, y: 0, width: w + 2, height: sc.RH)).composited(over: img)
        out = CIImage(color: .white).cropped(to: CGRect(x: cut - w / 2, y: 0, width: w, height: sc.RH)).composited(over: out)
        let fs = max(12, sc.RH / 48), m = fs * 0.6
        if let a = label(T("До"), size: fs) {
            out = a.transformed(by: CGAffineTransform(translationX: max(m, cut - m - a.extent.width), y: sc.RH - m - a.extent.height)).composited(over: out)
        }
        if let b = label(T("После"), size: fs) {
            out = b.transformed(by: CGAffineTransform(translationX: min(sc.RW - m - b.extent.width, cut + m), y: sc.RH - m - b.extent.height)).composited(over: out)
        }
        return out
    }

    private func compose(_ r: AVAsynchronousVideoCompositionRequest, _ sc: MEngineScene, _ t: Double, _ full: CGRect, before: Bool) -> CIImage {
        var img = CIImage(color: .black).cropped(to: full)
        for li in sc.layerIndices(at: t) {
            let L = sc.layers[li]
            var vs = L.clip.start, ve = L.clip.end
            if let ti = L.tin, ti.type == .flash { vs = L.clip.start + ti.d / 2 }          // вспышка: новый клип появляется на её пике
            if let to = L.tout, to.type == .flash { ve = min(ve, to.next + to.d / 2) }     // а старый на пике уходит
            if t >= vs - 0.0005 && t < ve - 0.0005 {
                img = drawLayer(L, r, sc, t, full, under: img, before: before)
            }
            for x in L.extras {
                let xs = x.kind.isDip ? max(0, x.s - x.d / 2) : x.s
                let xe = x.kind.isDip ? x.s + x.d / 2 : x.s + x.d
                if t >= xs && t < xe { img = MEngineTrans.drawExtra(x, over: img, t: t, sc: sc) }
            }
        }
        return img
    }

    private func drawLayer(_ L: MEngineLayer, _ r: AVAsynchronousVideoCompositionRequest, _ sc: MEngineScene, _ t: Double, _ full: CGRect, under: CIImage, before: Bool = false) -> CIImage {
        var img = under
        if L.clip.kind == .title {
            let c = L.clip
            if c.adj == true {
                if let h = c.hide { return MEngineFx.hide(img, c, h, t: t, sc: sc) }
                if before { return img }                     // «до»: корректирующий слой цвета не действует
                let adjusted = MEngineFx.adjust(img, c, sc: sc)
                if c.fxStack == nil { return adjusted }
                return MFxStack.applyAdjCI(adjusted.cropped(to: full), c, local: t - c.start, sc: sc)
            }
            var ti: CIImage?
            if let pp = L.platePath { ti = MEngineTitles.plate(c, path: pp, t: t, sc: sc) }
            else if let fp = L.fontPath { ti = MEngineTitles.image(c, fontPath: fp, t: t, sc: sc, projH: sc.RH / max(0.0001, sc.k)) }
            guard var im = ti else { return img }
            let local = t - c.start
            if let tn = L.tin, local < tn.d {
                if tn.type.pushes { img = MEngineTrans.pushUnder(img, type: tn.type, d: tn.d, local: local, sc: sc) }
                im = MEngineTrans.incoming(im, c, type: tn.type, d: tn.d, local: local, canvas: full, sc: sc)
            }
            if let to = L.tout, t >= to.next { im = MEngineTrans.outgoing(im, type: to.type, nextStart: to.next, d: to.d, t: t, sc: sc) }
            return im.composited(over: img)
        }
        do {
            var src: CIImage?
            // «до»: у запечённого клипа берётся исходник (картинка или своя дорожка), и запекание не учитывается
            let useRaw = before && L.baked
            if useRaw {
                if L.clip.kind == .image {
                    src = MEngineImages.get(L.clip.path, side: max(sc.RW, sc.RH))
                } else if let pb = r.sourceFrame(byTrackID: L.rawTrackID) {
                    let im = MEngineHDR.image(pb).oriented(L.rawOrient)
                    lastRaw[L.clip.id] = im
                    src = im
                } else {
                    src = lastRaw[L.clip.id]
                }
            } else if let ip = L.imagePath {
                src = MEngineImages.get(ip, side: max(sc.RW, sc.RH))
            } else if let pb = r.sourceFrame(byTrackID: L.trackID) {
                let im = MEngineHDR.image(pb).oriented(L.orient)
                last[L.clip.id] = im
                src = im
            } else {
                src = last[L.clip.id]
            }
            guard let s0 = src else { return img }
            var im = MEngineGeometry.place(s0, L.clip, sc, t, origMax: useRaw ? 0 : L.origMax, baked: L.baked && !useRaw, cropBaked: L.cropBaked && !useRaw, noColor: before)
            let local = t - L.clip.start
            if let ti = L.tin, local < ti.d {
                let canvas = L.pip ? im.extent : full
                if ti.type.pushes { img = MEngineTrans.pushUnder(img, type: ti.type, d: ti.d, local: local, sc: sc) }
                im = MEngineTrans.incoming(im, L.clip, type: ti.type, d: ti.d, local: local, canvas: canvas, sc: sc)
            }
            if let to = L.tout, t >= to.next { im = MEngineTrans.outgoing(im, type: to.type, nextStart: to.next, d: to.d, t: t, sc: sc) }
            if let bm = L.clip.blendMode.flatMap({ MBlend(rawValue: $0) }) { img = MEngineFx.blend(im, under: img, mode: bm, sc: sc) }
            else { img = im.composited(over: img) }
        }
        return img
    }
}

/// Размер, место, обрезка, отражение, поворот на четверть оборота, прозрачность и затухание клипа — по тем же правилам, что у ffmpeg
enum MEngineGeometry {
    static func norm(_ i: CIImage) -> CIImage { i.transformed(by: CGAffineTransform(translationX: -i.extent.minX, y: -i.extent.minY)) }

    static func place(_ src: CIImage, _ c: MClip, _ sc: MEngineScene, _ t: Double, origMax: CGFloat, baked: Bool = false, cropBaked: Bool = false, noColor: Bool = false) -> CIImage {
        let ratio = origMax > 1 ? max(src.extent.width, src.extent.height) / origMax : 1
        let ks = (c.keys ?? []).sorted { $0.t < $1.t }
        let local = t - c.start
        var im = norm(src)
        if !baked {
            // маска «Человек и предмет» для «Панели эффектов»: проходит те же отражение, поворот и обрезку, что и кадр
            var fxm: [UUID: CIImage] = [:]
            if !noColor {
                for it in MFxStack.active(c) {
                    if let am = MFxStack.maskFor(it, c), let mi = MEngineFx.autoMaskRaw(im, c, local: local, mask: am) { fxm[it.id] = mi }
                }
            }
            if c.activeMask != nil { im = sameFrame(im) { MEngineFx.autoMask($0, c, local: local) } }        // маска по объекту — на «родном» кадре, до отражения и обрезки
            func both(_ f: (CIImage) -> CIImage) { im = f(im); fxm = fxm.mapValues(f) }
            if c.flipH == true { both { norm($0.transformed(by: CGAffineTransform(scaleX: -1, y: 1))) } }
            if c.flipV == true { both { norm($0.transformed(by: CGAffineTransform(scaleX: 1, y: -1))) } }
            switch (c.rot ?? 0) % 4 {          // по часовой стрелке (у Core Image положительный угол — против)
            case 1: both { norm($0.transformed(by: CGAffineTransform(rotationAngle: -.pi / 2))) }
            case 2: both { norm($0.transformed(by: CGAffineTransform(rotationAngle: .pi))) }
            case 3: both { norm($0.transformed(by: CGAffineTransform(rotationAngle: .pi / 2))) }
            default: break
            }
            if !c.animCrop, !cropBaked, let k = c.crop, k.isActive {
                let wf = CGFloat(max(0.1, 1 - k.l - k.r)), hf = CGFloat(max(0.1, 1 - k.t - k.b))
                both { x in
                    let w = x.extent.width, h = x.extent.height
                    return norm(x.cropped(to: CGRect(x: w * CGFloat(k.l), y: h * (1 - CGFloat(k.t) - hf), width: w * wf, height: h * hf)))
                }
            }
            if !noColor { im = MEngineColor.apply(im, c, local: local, ratio: ratio) }
            if !noColor, c.fxStack != nil { im = sameFrame(im) { MFxStack.applyClipCI($0, c, local: local, ratio: ratio, am: fxm) } }      // «Панель эффектов» — после цвета
        }
        if let kg = c.keying, kg.on { im = sameFrame(im) { MEngineFx.key($0, kg, ratio: ratio) } }      // вырезание фона — после цвета, до размера и места
        let w = max(1, im.extent.width), h = max(1, im.extent.height)
        let RW = sc.RW, RH = sc.RH
        var dw: CGFloat, dh: CGFloat, x: CGFloat, yTop: CGFloat
        if !ks.isEmpty {
            im = keyed(im, c, ks, local, sc)
            dw = 0; dh = 0; x = 0; yTop = 0
        } else if let b = c.box {
            dw = CGFloat(b.w) * RW; dh = CGFloat(b.h) * RH; x = CGFloat(b.x) * RW; yTop = CGFloat(b.y) * RH
        } else if c.scale < 0.999 {
            dw = RW * CGFloat(c.scale); dh = h * dw / w
            let col = c.pos % 3, row = c.pos / 3, m = 24 * sc.k
            x = col == 0 ? m : (col == 1 ? (RW - dw) / 2 : RW - dw - m)
            yTop = row == 0 ? m : (row == 1 ? (RH - dh) / 2 : RH - dh - m)
            if let fx = c.posX, let fy = c.posY { x = (RW - dw) * CGFloat(fx); yTop = (RH - dh) * CGFloat(fy) }
        } else {
            let s = min(RW / w, RH / h)
            dw = w * s; dh = h * s; x = (RW - dw) / 2; yTop = (RH - dh) / 2
        }
        if ks.isEmpty {
            im = im.transformed(by: CGAffineTransform(scaleX: dw / w, y: dh / h))
                .transformed(by: CGAffineTransform(translationX: x, y: RH - yTop - dh))
        }
        var a = max(0, min(1, c.opacity ?? 1))
        if c.animOpa { a = max(0, min(1, mkInterp(ks, local, ease: true) { $0.opa ?? (c.opacity ?? 1) })) }
        let fi = min(c.fadeIn, c.duration), fo = min(c.fadeOut, c.duration)
        if fi > 0.01, t - c.start < fi { a *= max(0, (t - c.start) / fi) }
        if fo > 0.01, t > c.end - fo { a *= max(0, (c.end - t) / fo) }
        if a < 0.999 {
            im = im.applyingFilter("CIColorMatrix", parameters: ["inputAVector": CIVector(x: 0, y: 0, z: 0, w: CGFloat(a))])
        }
        return im
    }
}

extension MEngineGeometry {
    /// Вырезание делает часть кадра прозрачной, и Core Image может урезать кадр до того, что осталось. Обрезка, размер и
    /// геометрия считаются по краям кадра — поэтому границы возвращаются прежними (прозрачное остаётся частью кадра)
    static func sameFrame(_ im: CIImage, _ cut: (CIImage) -> CIImage) -> CIImage {
        let frame = im.extent
        return cut(im).composited(over: CIImage(color: .clear).cropped(to: frame)).cropped(to: frame)
    }

    /// Клип с ключами: прямоугольник (доли кадра, от левого верхнего угла) и угол — по ключам в момент local, как у ffmpeg (perspective).
    /// При обрезке по ключам кладётся весь исходник в «полный» прямоугольник, а видна только его часть — «видимый» прямоугольник
    static func keyed(_ im0: CIImage, _ c: MClip, _ ks: [MKey], _ local: Double, _ sc: MEngineScene) -> CIImage {
        let RW = sc.RW, RH = sc.RH
        let sp = c.pathSpline == true
        func iv(_ spline: Bool = false, _ f: (MKey) -> Double) -> CGFloat { CGFloat(mkInterp(ks, local, ease: true, spline: spline, f)) }
        let vx = iv(sp) { $0.x }, vy = iv(sp) { $0.y }, vw = iv { $0.w }, vh = iv { $0.h }
        var rx = vx, ry = vy, rw = vw, rh = vh
        if c.animCrop {
            func cropOf(_ k: MKey) -> MCrop { k.crop ?? c.crop ?? MCrop() }
            let full: [MKey] = ks.map { k in
                let cr = cropOf(k)
                let fw = k.w / max(0.05, 1 - cr.l - cr.r), fh = k.h / max(0.05, 1 - cr.t - cr.b)
                return MKey(t: k.t, x: k.x - cr.l * fw, y: k.y - cr.t * fh, w: fw, h: fh)
            }
            rx = CGFloat(mkInterp(full, local, ease: true, spline: sp) { $0.x }); ry = CGFloat(mkInterp(full, local, ease: true, spline: sp) { $0.y })
            rw = CGFloat(mkInterp(full, local, ease: true) { $0.w }); rh = CGFloat(mkInterp(full, local, ease: true) { $0.h })
        }
        let w = max(1, im0.extent.width), h = max(1, im0.extent.height)
        let dw = max(1, rw * RW), dh = max(1, rh * RH)
        var im: CIImage
        if c.hasQuad {
            let q = c.quadAt(ks, local)
            let x0 = rx * RW, yTop = ry * RH
            // углы: левый верхний, правый верхний, левый нижний, правый нижний (у Core Image ось Y вверх)
            func pt(_ i: Int) -> CIVector {
                CIVector(x: x0 + (CGFloat(i % 2) + CGFloat(q[i * 2])) * dw, y: RH - (yTop + (CGFloat(i / 2) + CGFloat(q[i * 2 + 1])) * dh))
            }
            im = im0.applyingFilter("CIPerspectiveTransform", parameters: ["inputTopLeft": pt(0), "inputTopRight": pt(1), "inputBottomLeft": pt(2), "inputBottomRight": pt(3)])
        } else {
            im = im0.transformed(by: CGAffineTransform(scaleX: dw / w, y: dh / h))
                .transformed(by: CGAffineTransform(translationX: rx * RW, y: RH - ry * RH - dh))
        }
        if c.animCrop {
            im = im.cropped(to: CGRect(x: vx * RW, y: RH - (vy + vh) * RH, width: vw * RW, height: vh * RH))
        }
        if c.animAng {
            let ang = mkInterp(ks, local, ease: true) { $0.ang ?? 0 }
            if abs(ang) > 0.001 {
                // по часовой стрелке вокруг центра видимой части
                let cx = iv(sp) { $0.x + $0.w / 2 } * RW, cy = RH - iv(sp) { $0.y + $0.h / 2 } * RH
                let tr = CGAffineTransform(translationX: cx, y: cy).rotated(by: CGFloat(-ang * Double.pi / 180)).translatedBy(x: -cx, y: -cy)
                im = im.transformed(by: tr)
            }
        }
        return im
    }
}

extension MEngineExtra.Kind {
    var isDip: Bool { if case .dip = self { return true }; return false }
}

/// Картинки на столе: читаются один раз, сразу уменьшенными и с учётом поворота из EXIF
enum MEngineImages {
    private static var cache: [String: CIImage] = [:]
    private static var sizes: [String: CGFloat] = [:]
    private static let lock = NSLock()
    /// Бо́льшая сторона исходной картинки
    static func origMax(_ path: String) -> CGFloat {
        lock.lock(); defer { lock.unlock() }
        if let v = sizes[path] { return v }
        var v: CGFloat = 0
        if let src = CGImageSourceCreateWithURL(URL(fileURLWithPath: path) as CFURL, nil),
           let pr = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any] {
            let w = (pr[kCGImagePropertyPixelWidth] as? NSNumber)?.doubleValue ?? 0, h = (pr[kCGImagePropertyPixelHeight] as? NSNumber)?.doubleValue ?? 0
            v = CGFloat(max(w, h))
        }
        sizes[path] = v
        return v
    }
    static func get(_ path: String, side: CGFloat) -> CIImage? {
        let key = "\(path)|\(Int(side))"
        lock.lock(); defer { lock.unlock() }
        if let c = cache[key] { return c }
        let opts: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true,
                                     kCGImageSourceThumbnailMaxPixelSize: Int(side * 1.5),
                                     kCGImageSourceCreateThumbnailWithTransform: true]
        func thumb(_ p: String) -> CGImage? {
            guard let src = CGImageSourceCreateWithURL(URL(fileURLWithPath: p) as CFURL, nil) else { return nil }
            return CGImageSourceCreateThumbnailAtIndex(src, 0, opts as CFDictionary)
        }
        // система картинку не читает — та же картинка в PNG через ffmpeg (готовится в фоне; пока её нет, клип не виден)
        guard let cg = thumb(path) ?? (FileManager.default.fileExists(atPath: path) ? MEnginePrep.image(path).flatMap { thumb($0) } : nil) else { return nil }
        if cache.count > 60 { cache.removeAll() }
        let im = CIImage(cgImage: cg)
        cache[key] = im
        return im
    }
}

// MARK: - модель

extension MontageModel {
    /// Пересчитать, может ли новый движок показать монтаж, и попросить окно просмотра обновить картинку
    func updateEngine() {
        let was = engineActive
        let reason: String? = MEngine.unsupported(viewProject)
        if reason != engineReason { engineReason = reason }
        engineRev &+= 1
        let now = engineActive
        if was && !now {
            let playing = playerURL == MEngine.liveURL && isPlaying
            if playerURL == MEngine.liveURL { playerURL = nil }
            requestFrame(delay: 0)
            schedulePrep(delay: 2)
            if playing { DispatchQueue.main.async { [weak self] in self?.playFromMarker() } }
        } else if !was && now {
            if rendering != nil { cancelWork() }
            if playerURL != nil && playerURL != MEngine.liveURL { playerURL = nil }
        }
    }

    /// J (dir −1) и L (dir +1): пуск в эту сторону, повторное нажатие — вдвое быстрее (до 4×); K — стоп
    func shuttleKey(_ dir: Int) {
        let playingNow = isPlaying && playerURL == MEngine.liveURL
        let r = effectiveRate
        if dir > 0 {
            shuttle = playingNow && r > 0 ? min(4, (shuttle > 0 ? shuttle : 1) * 2) : 1
        } else {
            shuttle = playingNow && r < 0 ? max(-4, shuttle * 2) : -1
        }
        if !playingNow {
            skimToPlayhead()    // как в Final Cut: пуск с линии наведения, если мышь над дорожками
            if dir < 0 && playhead <= 0.02 { shuttle = 0; return }
            if playerURL != MEngine.liveURL {
                let keep = playhead
                startEngine(play: true)
                if dir < 0 { playhead = keep }          // назад — с того же места, даже из самого конца
            } else {
                if dir > 0 && playhead >= total - 0.05 { playhead = 0 }      // вперёд с самого конца — с начала
                isPlaying = true
            }
        }
    }
    func shuttleStop() { shuttle = 0; isPlaying = false }

    /// Быстрый черновой вывод: тем же движком, что и просмотр, системным кодировщиком H.264 — без ffmpeg.
    /// Для показа и согласования; чистовой файл — «Вывод в файл…»
    func draftExport() {
        let title = T("Черновой вывод")
        guard total > 0.1, !bgBusy(title: title) else { return }
        if engineReason != nil { message = T("Черновой вывод идёт через новый движок, а он сейчас выключен или не может показать монтаж"); return }
        if MEnginePrep.busy { message = T("Просмотр ещё готовится в фоне (эффекты, разворот, звук) — дождитесь окончания, иначе в черновике не будет части обработки"); return }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.mpeg4Movie]
        panel.nameFieldStringValue = ((projectURL?.deletingPathExtension().lastPathComponent) ?? T("Монтаж")) + " — " + T("черновик") + ".mp4"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let p = viewProjectFull
        guard let b = MEngine.build(p, maxSide: CGFloat(max(p.width, p.height)), split: false),
              let ex = AVAssetExportSession(asset: b.comp, presetName: AVAssetExportPresetHighestQuality) else {
            message = T("Черновой вывод не удался"); return
        }
        try? FileManager.default.removeItem(at: url)
        ex.outputURL = url
        ex.outputFileType = .mp4
        ex.videoComposition = b.video
        ex.audioMix = b.mix
        ex.shouldOptimizeForNetworkUse = true
        let a = max(0, project.markIn ?? 0), e = min(project.markOut ?? total, total)
        if e - a > 0.1 { ex.timeRange = CMTimeRange(start: CMTime(seconds: a, preferredTimescale: 600), end: CMTime(seconds: e, preferredTimescale: 600)) }
        let task = startBg(title)
        let t0 = Date()
        let timer = Timer.scheduledTimer(withTimeInterval: 0.3, repeats: true) { _ in
            if task.cancelled { ex.cancelExport() }
            let pr = Double(ex.progress)
            task.progress = pr
            task.detail = MontageModel.eta(since: t0, done: pr)
        }
        ex.exportAsynchronously { [weak self] in
            DispatchQueue.main.async {
                timer.invalidate()
                guard let self = self else { return }
                self.finishBg(task)
                switch ex.status {
                case .completed:
                    self.message = T("Черновой вывод готов")
                    if (UserDefaults.standard.object(forKey: "montageExportToLibrary") as? Bool ?? true) { self.addFiles([url]); self.libraryQuery = "" }
                    else { NSWorkspace.shared.activateFileViewerSelecting([url]) }
                case .cancelled:
                    try? FileManager.default.removeItem(at: url)
                    self.message = T("Черновой вывод остановлен")
                default:
                    try? FileManager.default.removeItem(at: url)
                    self.message = String(format: T("Черновой вывод не удался: %@"), ex.error?.localizedDescription ?? "")
                }
            }
        }
    }

    /// Запуск просмотра новым движком (плеер уже стоит в окне, на паузе)
    func startEngine(play: Bool) {
        if playhead >= total - 0.05 { playhead = 0 }
        previewBase = 0
        previewLen = total
        restarting = false
        isPlaying = play
        playerURL = MEngine.liveURL
    }
}

// MARK: - окно просмотра

struct MEngineView: NSViewRepresentable {
    let m: MontageModel
    let rev: Int
    let playhead: Double
    let playing: Bool

    final class Coordinator: NSObject {
        let player = AVPlayer()
        var rev = -1
        var structure = ""
        weak var m: MontageModel?
        var seeking = false
        var pendingSeek: Double?
        var lastTarget = -1.0
        var lastPublished: Double?
        var token: Any?
        var endObs: NSObjectProtocol?
        var tapSig = ""
        var mixSig = ""
        var compSig = ""
        var loopPrev: Double?             // время плеера на прошлом шаге: повтор отрезка — только при пересечении края по ходу проигрывания                  // отпечаток сборки (MEngine.compSig): тот же — меняется только описание кадра
        var statusObs: NSKeyValueObservation?

        /// Полная сборка, пока зажата кнопка мыши (любой ползунок, перетаскивание клипа или рамки), — не чаще 4 раз в секунду;
        /// последняя — сразу после отпускания (таймер). Правка только картинки кадра идёт без задержки (короткий путь)
        private var lastFull = Date.distantPast
        private var fullTimer = false
        /// Любая правка просмотра, пока зажата кнопка мыши (перетаскивание, ползунок), — не чаще 4 раз в секунду; последняя — по таймеру
        private var lastAny = Date.distantPast
        private var anyTimer = false
        func reload(force: Bool = false) {
            guard let m = m else { return }
            rev = m.engineRev
            if !force, player.currentItem != nil, NSEvent.pressedMouseButtons & 1 != 0, Date().timeIntervalSince(lastAny) < 0.25 {
                if !anyTimer {
                    anyTimer = true
                    let wait = max(0.02, 0.25 - Date().timeIntervalSince(lastAny))
                    DispatchQueue.main.asyncAfter(deadline: .now() + wait) { [weak self] in
                        guard let self = self else { return }
                        self.anyTimer = false
                        self.reload(force: true)
                    }
                }
                return
            }
            lastAny = Date()
            // без обработчиков звука ради индикаторов (как в полноэкранном просмотре): с ними звуковой поток при пуске часто не стартовал,
            // часы элемента стояли на нуле — плеер «играл» на месте. Индикаторы уровня берут уровень по форме волны клипов.
            // Обработчик остаётся только у клипов с эквалайзером, панорамой и усилением выше 100 %
            let vp = m.viewProject
            let side = m.engineSide
            let sig = MEngine.compSig(vp, split: true) + "|side\(side)"
            // правка только того, что рисуется поверх (цвет, место, размер, поворот, прозрачность, титры): сборку не строим —
            // в прежнюю инструкцию подставляется новое описание кадра (раньше каждое движение ползунка пересобирало и картинку, и звук)
            if sig == compSig, let it = player.currentItem, let old = it.videoComposition, old.instructions.count == 1,
               let oi = old.instructions.first as? MEngineInstruction, let sc = MEngine.sceneOnly(vp, prev: oi.scene.layers, maxSide: side) {
                oi.scene = sc
                // на паузе по самому плееру (m.isPlaying бывает «да» при стоящем плеере — тогда кадр не перерисовывался)
                if player.rate == 0 && !starting, let vc = old.mutableCopy() as? AVMutableVideoComposition {
                    it.videoComposition = vc
                    repaint()
                }
                return
            }
            if !force, player.currentItem != nil, NSEvent.pressedMouseButtons & 1 != 0, Date().timeIntervalSince(lastFull) < 0.25 {
                if !fullTimer {
                    fullTimer = true
                    let wait = max(0.02, 0.25 - Date().timeIntervalSince(lastFull))
                    DispatchQueue.main.asyncAfter(deadline: .now() + wait) { [weak self] in
                        guard let self = self else { return }
                        self.fullTimer = false
                        self.reload(force: true)
                    }
                }
                return
            }
            lastFull = Date()
            guard let b = MEngine.build(vp, maxSide: side, meters: false) else {
                player.replaceCurrentItem(with: nil); structure = ""; compSig = ""; return
            }
            compSig = sig
            if b.structure == structure, let it = player.currentItem {
                // раскладка та же: меняются только картинка и звук, без нового элемента и без паузы
                let mixChanged = b.mixSig != mixSig || b.tapSig != tapSig
                tapSig = b.tapSig
                mixSig = b.mixSig
                // раскладка та же — новое описание кадра подставляется в прежнюю инструкцию: новая сборка у плеера давала
                // светлый, бледный первый кадр HDR (шторка, правка цвета на паузе), а с прежней инструкцией кадр просто перерисовывается
                if let old = it.videoComposition, old.instructions.count == 1, b.video.instructions.count == 1,
                   let oi = old.instructions.first as? MEngineInstruction, let ni = b.video.instructions.first as? MEngineInstruction,
                   oi.timeRange == ni.timeRange, oi.requiredSourceTrackIDs == ni.requiredSourceTrackIDs,
                   old.renderSize == b.video.renderSize, old.frameDuration == b.video.frameDuration,
                   let vc = old.mutableCopy() as? AVMutableVideoComposition {
                    oi.scene = ni.scene
                    // во время проигрывания новое описание кадра подхватывается со следующего кадра само;
                    // новая сборка у идущего плеера сбрасывала его на шаг назад — маркер дёргался
                    if player.rate == 0 && !starting { it.videoComposition = vc }
                } else {
                    it.videoComposition = b.video
                }
                it.audioMix = b.mix
                if starting { return }                       // идёт пуск: кадр и место выставит он сам
                if player.rate == 0 { repaint() }
                else if mixChanged {
                    // звук плеер набирает впрок: без перехода на то же место новая громкость (mute, solo, ползунок) слышна только через секунду-две
                    let pos = player.currentTime()
                    player.seek(to: pos, toleranceBefore: .zero, toleranceAfter: .zero)
                }
                return
            }
            structure = b.structure
            tapSig = b.tapSig
            mixSig = b.mixSig
            let it = AVPlayerItem(asset: b.comp)
            liveOut = Self.makeOut()           // свой выход у каждого элемента: живые скопы берут кадр отсюда, без перемотки
            it.add(liveOut)
            it.videoComposition = b.video
            it.audioMix = b.mix
            it.audioTimePitchAlgorithm = .spectral          // скорость без смены высоты звука, как atempo у ffmpeg
            it.seekingWaitsForVideoCompositionRendering = true
            if let o = endObs { NotificationCenter.default.removeObserver(o) }
            endObs = NotificationCenter.default.addObserver(forName: .AVPlayerItemDidPlayToEndTime, object: it, queue: .main) { [weak self] _ in
                guard let m = self?.m else { return }
                Self.trace(String(format: "Элемент доигран до конца (плеер на %.2f, маркер %.2f)", self?.player.currentTime().seconds ?? -1, m.playhead))
                m.isPlaying = false
                m.shuttle = 0
            }
            let wasPlaying = player.rate != 0
            let cur = player.currentTime().seconds
            player.replaceCurrentItem(with: it)
            seek(wasPlaying ? (cur.isFinite ? cur : m.playhead) : m.frameTime, force: true)
            if wasPlaying { player.play() }
            // у нового элемента с роликом HDR первый кадр система иногда показывает высветленным (включили шторку, наложили эффект),
            // а после любого перехода кадр уже правильный — на паузе кадр перерисовывается ещё раз, когда элемент готов
            // переход на то же время плеер пропускает, поэтому — на кадр вперёд и обратно (как сдвиг кадра рукой);
            // первый раз — как только элемент готов к показу, и ещё дважды для надёжности
            statusObs = it.observe(\.status, options: [.new]) { [weak self] item, _ in
                guard item.status == .readyToPlay else { return }
                DispatchQueue.main.async {
                    guard let self = self, self.player.currentItem === item, self.player.rate == 0, let m = self.m else { return }
                    self.statusObs = nil
                    if self.seeking { DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { [weak self] in
                        guard let self = self, self.player.currentItem === item, self.player.rate == 0, !self.seeking, let m = self.m else { return }
                        self.nudge(m.frameTime, fps: Double(max(1, m.project.fps)))
                    }; return }
                    self.nudge(m.frameTime, fps: Double(max(1, m.project.fps)))
                }
            }
            for d in [0.35, 1.0] {
                DispatchQueue.main.asyncAfter(deadline: .now() + d) { [weak self, weak it] in
                    guard let self = self, let it = it, self.player.currentItem === it, self.player.rate == 0, !self.seeking, let m = self.m else { return }
                    self.nudge(m.frameTime, fps: Double(max(1, m.project.fps)))
                }
            }
        }

        static func trace(_ text: String) {
            let df = DateFormatter(); df.dateFormat = "HH:mm:ss.SSS"
            MontageModel.buildLog.append(df.string(from: Date()) + " — " + text)
            if MontageModel.buildLog.count > 200 { MontageModel.buildLog.removeFirst(MontageModel.buildLog.count - 200) }
        }

        /// Пуск с времени t: отменить начатые переходы, встать на t (внутри элемента), после этого поставить скорость.
        /// Пуск идёт один: пока переход к месту пуска не закончился, повторные вызовы (окно перерисовывается при любой смене модели —
        /// миниатюры и волна нового клипа, фоновая подготовка, индикаторы) ничего не делают. Раньше каждый вызов отменял начатый переход
        /// и начинал новый; переход в только что добавленный клип долгий (файл открывается и декодируется впервые), перерисовки шли чаще —
        /// и пуск не наступал никогда, пока клип не удаляли
        var starting = false
        func startAt(_ t0: Double, rate: Float) {
            if starting { return }
            starting = true
            loopPrev = nil
            let t = clampT(t0)
            player.currentItem?.cancelPendingSeeks()
            pendingSeek = nil
            seeking = true
            lastTarget = t
            lastPublished = t
            let dur = player.currentItem?.duration.seconds ?? -1
            Self.trace(String(format: "Пуск с %.2f (маркер %.2f, элемент %.2f с, статус %d)", t, t0, dur, player.currentItem?.status.rawValue ?? -1))
            player.seek(to: CMTime(seconds: t, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero) { [weak self] done in
                DispatchQueue.main.async {
                    guard let self = self else { return }
                    self.seeking = false
                    self.starting = false
                    self.lastPublished = t
                    Self.trace("Переход к месту пуска " + (done ? "завершён" : "прерван") + ", играть=\(self.m?.isPlaying == true), скорость плеера=\(self.player.rate)")
                    guard let m = self.m, m.playerURL == MEngine.liveURL, m.isPlaying else {
                        // за время перехода нажали паузу: кадр — туда, куда просили на паузе
                        if let p = self.pendingSeek { self.pendingSeek = nil; self.seek(p) }
                        return
                    }
                    self.pendingSeek = nil
                    let want = Float(m.effectiveRate) != 0 ? Float(m.effectiveRate) : rate
                    if !done {
                        // переход прервали (новый элемент, новая сборка кадра): место не гарантировано — ещё раз туда же, без ожидания
                        let cur = self.player.currentTime().seconds
                        if !cur.isFinite || abs(cur - t) > 0.1 {
                            self.player.seek(to: CMTime(seconds: self.clampT(t), preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero)
                        }
                    }
                    if self.player.rate == 0 { self.player.rate = want }
                }
            }
        }

        /// Повтор отрезка: плеер встаёт, переходит к краю отрезка и только потом снова идёт с той же скоростью —
        /// иначе он продолжал играть во время перехода, и начало повтора дёргалось, будто запускается несколько раз
        var jumping = false
        func loopJump(_ t: Double) {
            let rate = player.rate
            loopPrev = nil
            jumping = true
            player.pause()
            lastPublished = t
            lastTarget = t
            seeking = true
            pendingSeek = nil
            player.seek(to: CMTime(seconds: max(0, t), preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero) { [weak self] _ in
                DispatchQueue.main.async {
                    guard let self = self else { return }
                    self.seeking = false
                    self.jumping = false
                    self.lastPublished = t
                    if self.m?.isPlaying == true {
                        let want = Float(self.m?.effectiveRate ?? Double(rate))
                        self.player.rate = want != 0 ? want : rate
                    }
                }
            }
        }

        /// Перерисовать кадр на паузе по-настоящему: переход на соседний кадр и обратно
        func nudge(_ t: Double, fps: Double) {
            if player.rate != 0 || starting { return }        // только на паузе (по самому плееру): при проигрывании переходы дёргали маркер назад
            let other = t + 1 / fps < (player.currentItem?.duration.seconds ?? .infinity) - 0.01 ? t + 1 / fps : max(0, t - 1 / fps)
            seeking = true
            player.seek(to: CMTime(seconds: other, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero) { [weak self] _ in
                DispatchQueue.main.async {
                    guard let self = self else { return }
                    self.seeking = false
                    if self.player.rate != 0 || self.starting { return }     // за это время пустили проигрывание
                    self.seek(t, force: true)
                }
            }
        }

        /// Время внутри элемента: за его концом плеер стоит «в конце» и пуск со скоростью 1 ничего не играет
        func clampT(_ t: Double) -> Double {
            let d = player.currentItem?.duration.seconds ?? .nan
            let tot = m?.total ?? .infinity
            var lim = d.isFinite && d > 0 ? d : tot
            if tot.isFinite { lim = min(lim, tot) }
            return max(0, lim.isFinite ? min(t, lim - 0.05) : t)
        }

        func seek(_ t0: Double, force: Bool = false) {
            let t = clampT(t0)
            loopPrev = nil
            lastTarget = t
            if seeking { pendingSeek = t; return }
            seeking = true
            player.seek(to: CMTime(seconds: max(0, t), preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero) { [weak self] _ in
                DispatchQueue.main.async {
                    guard let self = self else { return }
                    self.seeking = false
                    self.lastPublished = t
                    if let p = self.pendingSeek { self.pendingSeek = nil; self.seek(p) }
                    else if self.pendingRedraw { self.pendingRedraw = false; self.redraw() }
                }
            }
        }

        /// Кадр окна просмотра на время t: тот же плеер и та же сборка, что на экране
        func grab(_ t: Double, done: @escaping (CGImage?) -> Void) {
            guard let it = player.currentItem, player.rate == 0 else { done(nil); return }
            let out = AVPlayerItemVideoOutput(pixelBufferAttributes: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA])
            it.add(out)
            let ct = CMTime(seconds: max(0, t), preferredTimescale: 600)
            func finish(_ img: CGImage?) { it.remove(out); done(img) }
            func attempt(_ n: Int) {
                if let pb = out.copyPixelBuffer(forItemTime: ct, itemTimeForDisplay: nil) {
                    let ci = CIImage(cvPixelBuffer: pb)
                    finish(CIContext().createCGImage(ci, from: ci.extent, format: .RGBA8, colorSpace: CGColorSpace(name: CGColorSpace.sRGB)))
                    return
                }
                if n >= 30 { finish(nil); return }
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { attempt(n + 1) }
            }
            seeking = true
            player.seek(to: ct, toleranceBefore: .zero, toleranceAfter: .zero) { [weak self] _ in
                DispatchQueue.main.async {
                    self?.seeking = false
                    self?.lastPublished = t
                    attempt(0)
                }
            }
        }

        /// Проигрывание назад, если плеер сам не умеет (элемент не разрешает обратную скорость): маркер сам шагает назад и кадр показывается
        private var revTimer: Timer?
        private var revSpeed = 1.0
        func startRevEmu(_ speed: Double) {
            revSpeed = speed
            guard revTimer == nil else { return }
            let dt = 1.0 / 24
            revTimer = Timer.scheduledTimer(withTimeInterval: dt, repeats: true) { [weak self] _ in
                guard let self = self, let m = self.m else { return }
                var t = m.playhead - self.revSpeed * dt
                if let (a, b) = m.loopRange, t < a, m.playhead >= a { t = b - 0.04 }
                if t <= 0 { t = 0; m.isPlaying = false; m.shuttle = 0 }
                m.setPlayheadQuietly(t)
                self.lastPublished = t
                self.seek(t)
            }
        }
        func stopRevEmu() { revTimer?.invalidate(); revTimer = nil }

        /// Кадр под маркером для скопов: последний показанный кадр плеера
        static func makeOut() -> AVPlayerItemVideoOutput { AVPlayerItemVideoOutput(pixelBufferAttributes: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA]) }
        var liveOut = Coordinator.makeOut()
        private static let frameCtx = CIContext()
        private var lastFrame: CGImage?
        func frameNow() -> CGImage? {
            guard let it = player.currentItem else { return nil }
            let t = it.currentTime()
            if let pb = liveOut.copyPixelBuffer(forItemTime: t, itemTimeForDisplay: nil) {
                let ci = CIImage(cvPixelBuffer: pb)
                lastFrame = Self.frameCtx.createCGImage(ci, from: ci.extent, format: .RGBA8, colorSpace: CGColorSpace(name: CGColorSpace.sRGB))
            }
            return lastFrame
        }

        func redraw() {
            guard player.rate == 0, !starting,
                  let it = player.currentItem, let vc = it.videoComposition?.mutableCopy() as? AVMutableVideoComposition else { return }
            it.videoComposition = vc
            repaint()
        }
        var pendingRedraw = false
        /// Перерисовать кадр под маркером на паузе после правки картинки (яркость, кеинг, шторка «до и после» и всё прочее):
        /// новая сборка кадра у элемента и переход на то же время
        func repaint() {
            guard player.rate == 0, let m = m else { return }
            seek(m.frameTime, force: true)
        }

        /// Время плеера → красный маркер (и повтор отрезка)
        func addTimeObserver() {
            token = player.addPeriodicTimeObserver(forInterval: CMTime(seconds: 0.1, preferredTimescale: 600), queue: .main) { [weak self] time in
                guard let co = self, let m = co.m, !co.seeking, co.player.rate != 0 else { return }
                let pos = time.seconds
                guard pos.isFinite else { return }
                // повтор отрезка между метками: проигрывание само дошло до края — обратно к другому краю, проигрывание не останавливается.
                // Только при пересечении края по ходу проигрывания: маркер, перенесённый за зону рукой, остаётся там, где его поставили
                let prev = co.loopPrev
                co.loopPrev = pos
                if let (a, b) = m.loopRange, let pv = prev {
                    if co.player.rate > 0, pv < b - 0.05, pos >= b - 0.05 { m.playhead = a; co.loopJump(a); return }
                    if co.player.rate < 0, pv > a + 0.05, pos <= a + 0.05 { m.playhead = b - 0.04; co.loopJump(b - 0.04); return }
                }
                if co.player.rate < 0, pos <= 0.02 { m.isPlaying = false; m.shuttle = 0 }       // назад до самого начала
                co.lastPublished = pos
                co.lastTarget = pos
                m.setPlayheadQuietly(pos)          // без пересчёта интерфейса: живое берёт время у плеера само (MLive)
            }
        }

        func stop() {
            starting = false
            stopRevEmu()
            if let t = token { player.removeTimeObserver(t) }
            token = nil
            if let o = endObs { NotificationCenter.default.removeObserver(o) }
            endObs = nil
            player.pause()
            player.replaceCurrentItem(with: nil)
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> AVPlayerView {
        let co = context.coordinator
        co.m = m
        let v = AVPlayerView()
        v.player = co.player
        v.controlsStyle = .none
        v.wantsLayer = true
        v.layer?.backgroundColor = NSColor.clear.cgColor
        m.userSeek = { [weak co] t in co?.seek(t) }
        m.engineRedraw = { [weak co] in co?.redraw() }
        m.engineTimeNow = { [weak co] in
            guard let co = co, co.player.rate != 0, !co.seeking, !co.jumping else { return nil }
            let t = co.player.currentTime().seconds
            return t.isFinite ? t : nil
        }
        m.engineFrameNow = { [weak co] in co?.frameNow() }
        m.engineGrab = { [weak co] t, done in
            guard let co = co else { done(nil); return }
            co.grab(t, done: done)
        }
        co.addTimeObserver()
        co.reload()
        return v
    }

    func updateNSView(_ v: AVPlayerView, context: Context) {
        let co = context.coordinator
        co.m = m
        if co.rev != m.engineRev { co.reload() }
        co.player.volume = Float(m.master)
        if playing {
            // скорость и направление: J / L и выбранная скорость просмотра
            let want = Float(m.effectiveRate)
            if want < 0 && co.player.currentItem?.canPlayReverse != true {
                if co.player.rate != 0 { co.player.pause() }
                co.startRevEmu(Double(-want))
            } else {
                co.stopRevEmu()
                if co.jumping {
                    // идёт переход повтора: скорость вернётся сама, когда плеер встанет на начало отрезка
                } else if co.player.rate == 0 {
                    // Пуск. Плеер мог стоять на кадре под мышью (просмотр наведением) — в том числе правее конца монтажа, если мышь была за
                    // последним клипом, — и как раз в этот момент выполнять переход за мышью. Раньше при идущем переходе переход на маркер
                    // пропускался, скорость ставилась сразу, и плеер «играл» с конца элемента — стоял намертво. Теперь начатые переходы
                    // отменяются, плеер встаёт на маркер (внутри элемента) и только после этого трогается
                    co.startAt(playhead, rate: want)
                } else if co.player.rate != want {
                    co.player.rate = want
                } else if let lp = co.lastPublished, abs(playhead - lp) > 0.35, !co.seeking {
                    co.seek(playhead)                // маркер передвинули рукой во время воспроизведения
                }
            }
        } else {
            co.stopRevEmu()
            co.jumping = false
            if co.player.rate != 0 {
                co.player.pause()
                // пауза двойным щелчком по столу: маркер и кадр — на место щелчка
                if let s = m.stopAt {
                    m.stopAt = nil
                    co.seek(s, force: true)
                    DispatchQueue.main.async { [weak m] in m?.playhead = s }
                    return
                }
                // маркер встаёт туда, где плеер остановился, а не на последнее отправленное положение (иначе кадр отскочит назад)
                let pos = co.player.currentTime().seconds
                if pos.isFinite {
                    co.lastTarget = pos
                    DispatchQueue.main.async { [weak m] in m?.playhead = pos }
                }
            } else if let s = m.stopAt {
                m.stopAt = nil              // плеер уже стоял — маркер всё равно на место щелчка
                co.seek(s, force: true)
                DispatchQueue.main.async { [weak m] in m?.playhead = s }
            } else if abs(co.clampT(m.frameTime) - co.lastTarget) > 0.0005 {
                co.seek(m.frameTime)             // пауза: кадр под маркером (или под мышью, или на краю обрезки) — сразу, без сборки
            }
        }
    }

    static func dismantleNSView(_ v: AVPlayerView, coordinator: Coordinator) { coordinator.stop() }
}
