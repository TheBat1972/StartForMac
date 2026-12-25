// MontageEnginePrep.swift — то, что движок просмотра не может посчитать на лету, ffmpeg готовит один раз в фоне:
// разворот и стабилизация картинки клипа, обработка его звука (эквалайзер, голос, эхо, реверберация, шумоподавление, панорама).
// Готовый кусок лежит на диске под отпечатком настроек: та же правка второй раз не готовится. Пока кусок готовится,
// движок показывает клип без обработки, а по готовности сам перерисовывает просмотр. Ход и отмена — слева внизу.
// Стоп-кадр и дакинг готовить не нужно: стоп-кадр — растянутый один кадр, дакинг движок считает по уровню голоса сам (MEngineDuck).
import Foundation
import AVFoundation
import CryptoKit

enum MEnginePrep {
    /// Монтаж, в котором показываются фоновые работы (ставит модель при запуске)
    static weak var model: MontageModel?
    private static let version = "v3"           // v3: HDR переводится по таблице, снятой с системы (MEngineHDR)

    private struct Job {
        let key: String
        let title: String
        let clip: UUID
        let args: [String]
        let fallbackArgs: [String]?
        let out: URL
        let duration: Double
        var plan: (() -> MontageRender.Plan?)? = nil       // запекание эффектов: команда — сам вывод «Монтажа», строится уже в фоне
        var at = Date()                                     // когда пришёл запрос: готовится только то, что не менялось полсекунды
        var kind = ""                                       // что готовится (звук, картинка, эффекты, файл картинки): новая правка отменяет только подготовку того же вида
    }

    private static let lock = NSLock()
    private static var queue: [Job] = []
    private static var queuedKeys: Set<String> = []
    private static var failed: Set<String> = []
    private static var working = false
    private static var doneCount: [String: Int] = [:]    // сколько раз за запуск готовились одни и те же настройки: защита от подготовки по кругу
    private static var running: (key: String, clip: UUID, kind: String, proc: ProcBox)?
    private static var superseded: Set<String> = []     // подготовка, которую сменила новая правка того же клипа
    private static let worker = DispatchQueue(label: "montage.engine.prep", qos: .utility)
    /// Что-то ещё готовится или ждёт подготовки
    static var busy: Bool { lock.lock(); defer { lock.unlock() }; return working || !queue.isEmpty }

    static var dir: URL {
        let d = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("StartForMac/MontageEngine/prep", isDirectory: true)
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d
    }

    private static func hash(_ s: String) -> String {
        SHA256.hash(data: Data(s.utf8)).prefix(12).map { String(format: "%02x", $0) }.joined()
    }
    private static func n(_ v: Double) -> String { String(format: "%.4f", v) }
    private static func js<T: Encodable>(_ v: T?) -> String {
        guard let v = v else { return "-" }
        let e = JSONEncoder(); e.outputFormatting = [.sortedKeys]
        return (try? e.encode(v)).flatMap { String(data: $0, encoding: .utf8) } ?? "?"
    }

    // MARK: что готовить

    /// Картинке клипа нужна подготовка: разворот или стабилизация
    static func needsVideo(_ c: MClip) -> Bool { c.kind == .video && c.freeze != true && (c.isRev || (c.stab ?? 0) > 0) }

    /// Звуку клипа нужна подготовка: разворот, эквалайзер, голос, эффекты, панорама
    static func needsAudio(_ c: MClip) -> Bool {
        guard c.hasOwnSound else { return false }
        // всё, что меняет звук, готовится в файл: обработчик звука на лету (MTAudioProcessingTap) мешал плееру стартовать —
        // часы элемента стояли, просмотр «играл» на месте; громкость до нуля при нём тоже не убиралась
        return c.isRev || c.voice?.isActive == true || c.fx?.isActive == true || hasDSP(c) || fileGain(c) > 1
    }

    /// Громкость выше 100 % (ползунок или ключи): часть выше 100 % — в готовом файле, остальное — громкостью плеера (она не бывает больше 1)
    static func fileGain(_ c: MClip) -> Double {
        let mx = max(c.volume, (c.keys ?? []).compactMap { $0.vol }.max() ?? 0)
        return mx > 1.001 ? min(8, mx) : 1
    }

    /// Эквалайзер (в том числе по ключам), панорама, усиление выше 100 %
    static func hasDSP(_ c: MClip) -> Bool {
        c.animEqL || c.animEqM || c.animEqH || abs(c.eqLow ?? 0) > 0.05 || abs(c.eqMid ?? 0) > 0.05 || abs(c.eqHigh ?? 0) > 0.05
            || abs(c.pan ?? 0) > 0.01 || c.animPan || (c.gainDB ?? 0) > 0.05
    }

    // MARK: картинка

    /// HDR → обычный цвет — та же цепочка, что у вывода (MontageRender, toneMap)
    private static func toneMap(_ c: MClip) -> String { "scale=trunc(iw/2)*2:trunc(ih/2)*2," + MEngineHDR.ffmpegToSDR(pq: c.hdrPQ == true) }

    /// Готовый кусок картинки (отрезок файла от входа до выхода, в обычную скорость, уже развёрнутый и стабилизированный) или nil
    static func video(_ c: MClip, fps: Int) -> String? {
        let st = c.stab ?? 0
        let key = hash(["video", version, c.path, n(c.inPoint), n(c.outPoint), c.isRev ? "rev" : "", "\(st)", c.hdr ? "hdr" + MEngineHDR.tuneKey : "", "\(fps)"].joined(separator: "|"))
        let out = dir.appendingPathComponent(key + ".mp4")
        if FileManager.default.fileExists(atPath: out.path) { return touch(out) }
        let span = max(0.05, c.outPoint - c.inPoint)
        var vf: [String] = []
        if c.hdr { vf.append(toneMap(c)) }
        vf.append("fps=\(max(1, fps))")
        // не больше кадра движка (1280): разворот держит все кадры в памяти, а крупнее движок всё равно не показывает
        vf.append("scale=w=min(iw\\,1280):h=min(ih\\,1280):force_original_aspect_ratio=decrease:force_divisible_by=2")
        if c.isRev { vf.append("reverse") }
        if st > 0 {
            let r = [8, 16, 32][min(2, st - 1)]
            vf.append("deshake=rx=\(r):ry=\(r):edge=mirror")
        }
        vf.append("format=yuv420p")
        let base = ["-hide_banner", "-nostdin", "-y", "-loglevel", "error", "-ss", n(c.inPoint), "-t", n(span), "-i", c.path,
                    "-an", "-vf", vf.joined(separator: ",")]
        let tmp = dir.appendingPathComponent(key + ".part.mp4")
        let hw = base + ["-c:v", "h264_videotoolbox", "-b:v", "10M", "-g", "12", "-allow_sw", "1", "-movflags", "+faststart", tmp.path]
        let sw = base + ["-c:v", "libx264", "-preset", "veryfast", "-crf", "18", "-g", "12", "-movflags", "+faststart", tmp.path]
        var what: [String] = []
        if c.isRev { what.append(T("разворот")) }
        if st > 0 { what.append(T("стабилизация")) }
        var vj = Job(key: key, title: Tf("Готовлю %@: %@", what.joined(separator: ", "), c.name), clip: c.id, args: hw, fallbackArgs: sw, out: out, duration: span)
        vj.kind = "video"
        enqueue(vj)
        return nil
    }

    // MARK: звук

    /// Готовый звук клипа (как он звучит на столе: со скоростью, разворотом и обработкой, но без громкости и затуханий) или nil
    static func audio(_ c: MClip) -> String? {
        // в файл входит вся обработка звука клипа, кроме громкости, нормализации и затуханий (их движок делает сам на лету)
        let eqKeys = (c.animEqL || c.animEqM || c.animEqH) ? (c.keys ?? []).sorted { $0.t < $1.t }.map { "\(n($0.t))/\($0.eqL ?? -99)/\($0.eqM ?? -99)/\($0.eqH ?? -99)" }.joined(separator: ";") : ""
        let panKeys = c.animPan ? (c.keys ?? []).sorted { $0.t < $1.t }.map { "\(n($0.t))/\($0.pan ?? -99)" }.joined(separator: ";") : ""
        let key = hash(["audio3", version, c.path, n(c.inPoint), n(c.outPoint), n(c.speed), c.isRev ? "rev" : "",
                        js(c.voice), c.fx?.isActive == true ? js(c.fx) : "",
                        n(c.eqLow ?? 0), n(c.eqMid ?? 0), n(c.eqHigh ?? 0), eqKeys, n(c.pan ?? 0), panKeys, n(max(0, c.gainDB ?? 0)), n(fileGain(c))].joined(separator: "|"))
        let out = dir.appendingPathComponent(key + ".wav")
        if FileManager.default.fileExists(atPath: out.path) { return touch(out) }
        let span = max(0.05, c.outPoint - c.inPoint)
        // та же обработка, что у вывода (MontageRender), кроме громкости, нормализации и затуханий: их движок делает сам на лету
        var af: [String] = c.isRev ? ["asetpts=PTS-STARTPTS", "areverse", "asetpts=PTS-STARTPTS"] : ["asetpts=PTS-STARTPTS"]
        af += MontageRender.tempoChain(c.speed)
        if let vx = c.voice, vx.isActive {
            if vx.lowCut { af.append("highpass=f=80") }
            if vx.iso == true { af += MVoice.isolation }
            if vx.noise > 0 { af.append("afftdn=nr=\([10, 16, 24][min(2, vx.noise - 1)]):nf=-35:tn=1") }
            if vx.comp > 0 {
                let i = min(2, vx.comp - 1)
                af.append("acompressor=threshold=\(n(pow(10, [-18.0, -22.0, -26.0][i] / 20))):ratio=\([2.0, 3.0, 4.0][i]):attack=10:release=120:makeup=\([1.6, 2.2, 3.2][i])")
            }
        }
        // та же цепочка, что у вывода (MontageRender): эффекты, эквалайзер (по ключам — командами по времени клипа), ограничитель, панорама, усиление
        if let fx = c.fx, fx.isActive { af += fx.pre }
        do {
            let ks = c.keys ?? []
            var cmds: [String] = []
            let cmdAt = af.count
            if c.animEqL {
                af.append("bass@el=g=0:f=120")
                cmds.append(MontageRender.cmdScript(ks, off: 0, target: "bass@el", params: [("g", 1)], base: c.eqLow ?? 0) { $0.eqL })
            } else if let g = c.eqLow, abs(g) > 0.05 { af.append("bass=g=\(n(g)):f=120") }
            if c.animEqM {
                af.append("equalizer@em=f=1200:t=q:w=0.7:g=0")
                cmds.append(MontageRender.cmdScript(ks, off: 0, target: "equalizer@em", params: [("g", 1)], base: c.eqMid ?? 0) { $0.eqM })
            } else if let g = c.eqMid, abs(g) > 0.05 { af.append("equalizer=f=1200:t=q:w=0.7:g=\(n(g))") }
            if c.animEqH {
                af.append("treble@eh=g=0:f=6000")
                cmds.append(MontageRender.cmdScript(ks, off: 0, target: "treble@eh", params: [("g", 1)], base: c.eqHigh ?? 0) { $0.eqH })
            } else if let g = c.eqHigh, abs(g) > 0.05 { af.append("treble=g=\(n(g)):f=6000") }
            let script = cmds.filter { !$0.isEmpty }.joined(separator: ";")
            if !script.isEmpty { af.insert("asendcmd=c='\(script)'", at: cmdAt) }
        }
        if fileGain(c) > 1 { af.append("volume=\(n(fileGain(c)))") }
        if let fx = c.fx, fx.isActive { af += fx.post }
        af.append("aformat=sample_rates=48000:channel_layouts=stereo")
        if c.animPan, let ks = c.keys {
            let pe = MontageRender.keyExpr(ks, local: "(t)", ease: true) { min(1, max(-1, $0.pan ?? (c.pan ?? 0))) }
            af.append("aeval=exprs='val(0)*min(1,1-(\(pe)))|val(1)*min(1,1+(\(pe)))':c=same")
        } else if let pn = c.pan, abs(pn) > 0.01 {
            let p = min(1, max(-1, pn))
            af.append("pan=stereo|c0=\(n(min(1, 1 - p)))*c0|c1=\(n(min(1, 1 + p)))*c1")
        }
        if let gb = c.gainDB, gb > 0.05 {
            af.append("volume=\(n(min(12, gb)))dB")
            af.append("alimiter=limit=0.891:attack=1:release=80:level=0")
        }
        let tmp = dir.appendingPathComponent(key + ".part.wav")
        let args = ["-hide_banner", "-nostdin", "-y", "-loglevel", "error", "-ss", n(c.inPoint), "-t", n(span), "-i", c.path,
                    "-vn", "-af", af.joined(separator: ","), "-c:a", "pcm_s16le", "-ar", "48000", "-ac", "2", tmp.path]
        var aj = Job(key: key, title: Tf("Готовлю звук: %@", c.name), clip: c.id, args: args, fallbackArgs: nil, out: out, duration: span / max(0.01, c.speed))
        aj.kind = "audio"
        enqueue(aj)
        return nil
    }

    // MARK: картинка, которую система не читает

    /// Та же картинка в PNG (ffmpeg читает больше форматов, чем система) или nil, пока готовится
    static func image(_ path: String) -> String? {
        let a = try? FileManager.default.attributesOfItem(atPath: path)
        let mt = (a?[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0
        let size = (a?[.size] as? NSNumber)?.int64Value ?? 0
        let key = hash(["image", version, path, "\(Int(mt))", "\(size)"].joined(separator: "|"))
        let out = dir.appendingPathComponent(key + ".png")
        if FileManager.default.fileExists(atPath: out.path) { return touch(out) }
        guard a != nil else { return nil }
        let tmp = dir.appendingPathComponent(key + ".part.png")
        let args = ["-hide_banner", "-nostdin", "-y", "-loglevel", "error", "-i", path, "-frames:v", "1", "-update", "1", tmp.path]
        var j = Job(key: key, title: Tf("Готовлю картинку: %@", (path as NSString).lastPathComponent), clip: UUID(), args: args, fallbackArgs: nil, out: out, duration: 1)
        j.kind = "image"
        enqueue(j)
        return nil
    }

    // MARK: эффекты

    /// Эффекты, которые движок не рисует сам (свечение, зерно, деформация, стиль, свет, вспышки, шумоподавление, вторичная коррекция)
    static func needsBake(_ c: MClip) -> Bool {
        guard c.kind == .video || c.kind == .image else { return false }
        if MFxStack.needsBake(c) { return true }
        guard let k = c.color else { return false }
        return k.hasFx || (k.secondary ?? []).contains { $0.isActive }
    }

    /// Клип «запекается» самим выводом «Монтажа»: отдельный маленький проект из одного этого клипа на весь кадр его же размера —
    /// с разворотом, скоростью, стабилизацией, HDR, отражением, поворотом, обрезкой, цветом и всеми эффектами ровно как в выводе.
    /// Место, размер, движение, прозрачность, затухания, переходы и вырезание фона остаются движку (они живые).
    /// Готовый кусок (путь и бо́льшая сторона кадра до уменьшения) или nil
    static func baked(_ c: MClip, _ p: MProject) -> (path: String, origMax: CGFloat, cropBaked: Bool)? {
        let md = p.media.first { $0.path == c.path }
        var w = Double(md?.pw ?? 0), h = Double(md?.ph ?? 0)
        if w < 2 || h < 2 { w = 1920; h = 1080 }
        if (c.rot ?? 0) % 2 == 1 { swap(&w, &h) }
        var sc = c
        let cropBaked = !c.animCrop
        if cropBaked, let k = c.crop, k.isActive { w *= max(0.1, 1 - k.l - k.r); h *= max(0.1, 1 - k.t - k.b) }
        if !cropBaked { sc.crop = nil }
        let origMax = max(w, h)
        let f = min(1, 1280 / origMax)
        let W = max(2, Int((w * f / 2).rounded()) * 2), H = max(2, Int((h * f / 2).rounded()) * 2)
        sc.id = UUID(uuidString: "00000000-0000-0000-0000-000000000000")!
        sc.name = ""; sc.start = 0; sc.angle = nil; sc.quad = nil; sc.box = nil; sc.scale = 1; sc.pos = 4; sc.posX = nil; sc.posY = nil
        sc.opacity = nil; sc.fadeIn = 0; sc.fadeOut = 0; sc.transition = .none; sc.transitionDur = nil; sc.transitionMask = nil
        sc.blendMode = nil; sc.keying = nil; sc.muted = true; sc.linkID = nil
        // маска по объекту запекается вместе с эффектами (она считается на «родном» кадре, до эффектов); без эффектов её рисует сам движок
        let mask = c.activeMask
        if mask == nil { sc.amask = nil }
        // ключи остаются только ради цвета: место, размер, угол, обрезка, прозрачность и звук — у движка
        sc.keys = c.keys.map { ks in ks.map { k in
            var k = k
            k.x = 0; k.y = 0; k.w = 1; k.h = 1; k.quad = nil; k.crop = nil; k.ang = nil; k.opa = nil; k.vol = nil; k.eqL = nil; k.eqM = nil; k.eqH = nil; k.pan = nil
            return k
        } }
        // в ключах не осталось ничего, кроме места (его ведёт движок), — готовить заново при их правке незачем
        if let ks = sc.keys, ks.allSatisfy({ k in
            var blank = MKey(t: k.t, x: 0, y: 0)
            blank.id = k.id; blank.w = 1; blank.h = 1; blank.ease = k.ease; blank.bz = k.bz
            return k == blank
        }) { sc.keys = nil }
        var sub = p
        sub.clips = [sc]
        sub.media = p.media.filter { $0.path == c.path }
        sub.width = W; sub.height = H
        sub.duckOn = nil; sub.hideTracks = nil; sub.soloVideoTracks = nil; sub.muteTracks = nil; sub.soloTracks = nil; sub.masterVolume = nil
        let key = hash(["bake", version, js(sc), "\(W)x\(H)", "\(p.fps)"].joined(separator: "|"))
        let out = dir.appendingPathComponent(key + ".mov")
        if FileManager.default.fileExists(atPath: out.path) { return (touch(out), CGFloat(origMax), cropBaked) }
        let len = sc.duration
        var j = Job(key: key, title: Tf("Готовлю эффекты: %@", c.name), clip: c.id, args: [], fallbackArgs: nil, out: out, duration: len)
        j.kind = "bake"
        j.plan = {
            guard let t = ToolsManager.shared.tools else { return nil }
            let seeThrough = MFxStack.active(sc).contains { $0.kind == MFxKind.seeThrough }
            if mask != nil || seeThrough {
                // с маской — как составной клип: фон убран → кусок с прозрачностью (ProRes 4444), иначе обычный
                let s = MontageExportSettings()
                s.useRange = false
                s.size = .original
                s.sound = .both
                s.compoundOut = mask?.mode == 0 || seeThrough ? 2 : 1
                return try? MontageRender.plan(sub, tools: t, from: 0, to: len, mode: .export(s), tempDir: MontageModel.projectDir)
            }
            guard var pl = try? MontageRender.plan(sub, tools: t, from: 0, to: len, mode: .preview(width: W), tempDir: MontageModel.projectDir) else { return nil }
            // качество выше, чем у кусков просмотра: этот кусок смотрят долго и крупно
            for i in pl.args.indices {
                if pl.args[i] == "ultrafast" { pl.args[i] = "veryfast" }
                if pl.args[i] == "-crf", i + 1 < pl.args.count { pl.args[i + 1] = "18" }
            }
            return pl
        }
        enqueue(j)
        return nil
    }

    // MARK: очередь

    /// Запись в «Журнал просмотра»
    private static func log(_ s: String) {
        DispatchQueue.main.async {
            let df = DateFormatter(); df.dateFormat = "HH:mm:ss"
            MontageModel.buildLog.append(df.string(from: Date()) + " — " + s)
            if MontageModel.buildLog.count > 200 { MontageModel.buildLog.removeFirst(MontageModel.buildLog.count - 200) }
        }
    }

    private static func enqueue(_ j: Job) {
        lock.lock()
        if failed.contains(j.key) || queuedKeys.contains(j.key) || running?.key == j.key { lock.unlock(); return }
        // одни и те же настройки готовятся снова и снова (готовое не находится) — больше не пробуем
        if (doneCount[j.key] ?? 0) >= 2 {
            failed.insert(j.key)
            lock.unlock()
            log(Tf("Подготовка остановлена — шла по кругу: %@ (отпечаток %@)", j.title, String(j.key.prefix(8))))
            return
        }
        // новая правка того же клипа (ползунок ещё двигают): прежние запросы этого клипа больше не нужны, начатая подготовка останавливается
        for o in queue where o.clip == j.clip && o.kind == j.kind { queuedKeys.remove(o.key) }
        queue.removeAll { $0.clip == j.clip && $0.kind == j.kind }
        if let r = running, r.clip == j.clip, r.kind == j.kind, r.key != j.key { superseded.insert(r.key); r.proc.p?.terminate() }
        queuedKeys.insert(j.key)
        queue.append(j)
        let start = !working
        if start { working = true }
        lock.unlock()
        if start { worker.async { work() } }
    }

    private static func work() {
        while true {
            lock.lock()
            guard !queue.isEmpty else { working = false; lock.unlock(); return }
            // берётся запрос, который не менялся полсекунды: пока тянут ползунок, ничего не готовится
            guard let i = queue.firstIndex(where: { Date().timeIntervalSince($0.at) > 0.5 }) else {
                lock.unlock(); Thread.sleep(forTimeInterval: 0.1); continue
            }
            let j = queue.remove(at: i)
            lock.unlock()
            run(j)
        }
    }

    private static func run(_ j: Job) {
        guard let t = ToolsManager.shared.tools else { finish(j, ok: false); return }
        let task: MBgTask? = DispatchQueue.main.sync { model?.startBg(j.title, clip: j.clip) }
        let proc = ProcBox()
        lock.lock(); running = (j.key, j.clip, j.kind, proc); lock.unlock()
        log(Tf("Подготовка в фоне: %@ (отпечаток %@)", j.title, String(j.key.prefix(8))))
        var job = j
        var planned: MontageRender.Plan?
        if let mk = j.plan {
            planned = mk()
            guard let pl = planned else {
                DispatchQueue.main.async { if let t = task { model?.finishBg(t) } }
                finish(j, ok: false); return
            }
            let tmp = dir.appendingPathComponent(j.key + ".part.mov")
            job = Job(key: j.key, title: j.title, clip: j.clip, args: pl.args.map { $0 == "__OUTPUT__" ? tmp.path : $0 }, fallbackArgs: nil, out: j.out, duration: j.duration)
            job.kind = j.kind
        }
        defer { planned?.cleanup() }
        var lastErr: String?
        func attempt(_ args: [String]) -> Bool {
            let tmp = URL(fileURLWithPath: args.last ?? "")
            try? FileManager.default.removeItem(at: tmp)
            let r = FFmpegRunner.run(t.ffmpeg, args: args, duration: j.duration, register: { proc.p = $0 }, lowPriority: true, progress: { f in
                if task?.cancelled == true { proc.p?.terminate() }
                DispatchQueue.main.async { task?.progress = f }
            })
            let replaced = { lock.lock(); defer { lock.unlock() }; return superseded.contains(j.key) }()
            guard r.status == 0, task?.cancelled != true, !replaced else {
                try? FileManager.default.removeItem(at: tmp)
                lastErr = replaced ? T("заменено новой правкой") : task?.cancelled == true ? T("отменено") : (r.error ?? "status \(r.status)")
                return false
            }
            try? FileManager.default.removeItem(at: j.out)
            return (try? FileManager.default.moveItem(at: tmp, to: j.out)) != nil
        }
        var ok = attempt(job.args)
        if !ok, task?.cancelled != true, let fb = job.fallbackArgs { ok = attempt(fb) }
        let exists = FileManager.default.fileExists(atPath: j.out.path)
        log(ok ? Tf("Подготовка готова: %@ (отпечаток %@)%@", j.title, String(j.key.prefix(8)), exists ? "" : " — " + T("но файла нет!"))
               : Tf("Подготовка не удалась: %@ (отпечаток %@)%@", j.title, String(j.key.prefix(8)), lastErr.map { " — " + $0 } ?? ""))
        DispatchQueue.main.async { if let t = task { model?.finishBg(t) } }
        finish(j, ok: ok)
    }

    private final class ProcBox: @unchecked Sendable { var p: Process? }

    private static func finish(_ j: Job, ok: Bool) {
        lock.lock()
        queuedKeys.remove(j.key)
        if running?.key == j.key { running = nil }
        // сменённую новой правкой не считаем неудачей: если к этим настройкам вернутся, подготовка пойдёт снова
        if superseded.remove(j.key) != nil {} else if !ok { failed.insert(j.key) } else { doneCount[j.key, default: 0] += 1 }            // не вышло или отменили — в этот запуск больше не пробуем, клип идёт без обработки
        lock.unlock()
        if ok {
            trim()
            DispatchQueue.main.async { NotificationCenter.default.post(name: .montageEngineCube, object: nil) }
        }
    }

    /// Лимита по размеру нет (проект бывает большим): удаляются только куски, которые не нужны больше 30 дней
    private static func trim() {
        let fm = FileManager.default
        guard let items = try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.contentModificationDateKey]) else { return }
        let old = Date().addingTimeInterval(-30 * 24 * 3600)
        for u in items {
            if let d = (try? u.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate, d < old { try? fm.removeItem(at: u) }
        }
    }

    /// «Очистить кеш просмотра»: все готовые куски удаляются (то, что готовится сейчас, доделается)
    static func clear() {
        let fm = FileManager.default
        for u in (try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? [] where !u.lastPathComponent.contains(".part.") {
            try? fm.removeItem(at: u)
        }
        lock.lock(); failed.removeAll(); lock.unlock()
    }

    /// Кусок снова понадобился: отметка времени обновляется, чтобы его не сочли ненужным
    private static func touch(_ u: URL) -> String {
        let now = Date()
        if let d = (try? u.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate, now.timeIntervalSince(d) > 24 * 3600 {
            try? FileManager.default.setAttributes([.modificationDate: now], ofItemAtPath: u.path)
        }
        return u.path
    }
}

// MARK: - дакинг

/// Где говорит диктор: уровень звука клипа по отрезкам 0,02 с стола (как гейт у вывода: тише порога — тишина).
/// Считается один раз на клип системой (без ffmpeg), в фоне; по готовности просмотр перерисовывается
enum MEngineDuck {
    static let step = 0.02
    private static let lock = NSLock()
    private static var cache: [String: [Float]] = [:]
    private static var working: Set<String> = []
    private static let queue = DispatchQueue(label: "montage.engine.duck", qos: .utility)

    private static func key(_ c: MClip) -> String { "\(c.path)|\(c.inPoint)|\(c.outPoint)|\(c.speed)|\(c.isRev)" }

    /// Пики клипа по отрезкам стола (0…1) или nil, если ещё считаются
    static func levels(_ c: MClip) -> [Float]? {
        let k = key(c)
        lock.lock()
        if let v = cache[k] { lock.unlock(); return v }
        let start = !working.contains(k)
        if start { working.insert(k) }
        lock.unlock()
        guard start else { return nil }
        let path = c.path, a = c.inPoint, b = c.outPoint, speed = c.speed, rev = c.isRev
        queue.async {
            let v = read(path, from: a, to: b, speed: speed, rev: rev) ?? []
            lock.lock()
            cache[k] = v
            working.remove(k)
            lock.unlock()
            DispatchQueue.main.async { NotificationCenter.default.post(name: .montageEngineCube, object: nil) }
        }
        return nil
    }

    private static func read(_ path: String, from a: Double, to b: Double, speed: Double, rev: Bool) -> [Float]? {
        let asset = AVURLAsset(url: URL(fileURLWithPath: path))
        guard let tr = asset.tracks(withMediaType: .audio).first, let r = try? AVAssetReader(asset: asset) else { return nil }
        let rate = 16000.0
        let o = AVAssetReaderTrackOutput(track: tr, outputSettings: [
            AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: rate, AVNumberOfChannelsKey: 1,
            AVLinearPCMBitDepthKey: 32, AVLinearPCMIsFloatKey: true, AVLinearPCMIsBigEndianKey: false, AVLinearPCMIsNonInterleaved: false])
        r.timeRange = CMTimeRange(start: CMTime(seconds: a, preferredTimescale: 600), end: CMTime(seconds: b, preferredTimescale: 600))
        r.add(o)
        guard r.startReading() else { return nil }
        let win = max(1, Int(rate * step * speed))          // отрезок стола 0,02 с — это 0,02 × скорость секунд файла
        var out: [Float] = []
        var peak: Float = 0, cnt = 0
        while let sb = o.copyNextSampleBuffer() {
            guard let bb = CMSampleBufferGetDataBuffer(sb) else { continue }
            var len = 0
            var ptr: UnsafeMutablePointer<Int8>?
            guard CMBlockBufferGetDataPointer(bb, atOffset: 0, lengthAtOffsetOut: nil, totalLengthOut: &len, dataPointerOut: &ptr) == kCMBlockBufferNoErr, let p = ptr else { continue }
            let nS = len / 4
            p.withMemoryRebound(to: Float.self, capacity: nS) { f in
                for i in 0..<nS {
                    peak = max(peak, abs(f[i]))
                    cnt += 1
                    if cnt >= win { out.append(peak); peak = 0; cnt = 0 }
                }
            }
        }
        if cnt > 0 { out.append(peak) }
        return rev ? out.reversed() : out
    }

    /// Множитель громкости остального звука по столу (шаг step), как у вывода: голос громче порога → притухание на depth дБ
    /// с атакой и восстановлением. nil — дакинг выключен или не на что влиять
    static func envelope(_ p: MProject, total: Double) -> [Float]? {
        guard p.duckOn == true else { return nil }
        let voiceOrd = Set(p.duckTracks ?? [])
        let muteSet = Set(p.muteTracks ?? []), soloSet = Set(p.soloTracks ?? [])
        func silent(_ c: MClip) -> Bool { let tn = MTracks.name(c.track); return soloSet.isEmpty ? muteSet.contains(tn) : !soloSet.contains(tn) }
        let snd = p.clips.filter { $0.hasOwnSound && $0.off != true && !silent($0) }
        let voices = snd.filter { voiceOrd.contains($0.track - MTracks.video) }
        guard !voices.isEmpty, snd.count > voices.count else { return nil }
        let n = Int(total / step) + 2
        var active = [Bool](repeating: false, count: n)
        for c in voices {
            guard let lv = levels(c) else { continue }
            let g = Float(MEngine.gain(c))
            let i0 = Int(c.start / step)
            for (k, v) in lv.enumerated() where v * g > 0.015 {
                let i = i0 + k
                if i >= 0 && i < n && Double(k) * step < c.duration { active[i] = true }
            }
        }
        // гейт у вывода отпускает за 80 мс: короткие паузы между словами притухание не снимают
        let hold = Int(0.08 / step)
        var last = -1_000_000
        for i in 0..<n { if active[i] { last = i } else if i - last <= hold { active[i] = true } }
        let depth = min(40, max(1, p.duckDepth ?? 12))
        let low = Float(pow(10, -depth / 20))
        let att = min(2000, max(1, p.duckAttack ?? 120)) / 1000, rel = min(9000, max(10, p.duckRelease ?? 700)) / 1000
        let ka = Float(1 - exp(-step / att)), kr = Float(1 - exp(-step / rel))
        var env = [Float](repeating: 1, count: n)
        var cur: Float = 1
        for i in 0..<n {
            let target: Float = active[i] ? low : 1
            cur += (target - cur) * (target < cur ? ka : kr)
            env[i] = cur
        }
        return env
    }

    /// Дорожка клипа — дорожка диктора (его звук не притухает)
    static func isVoice(_ c: MClip, _ p: MProject) -> Bool { Set(p.duckTracks ?? []).contains(c.track - MTracks.video) }
}
