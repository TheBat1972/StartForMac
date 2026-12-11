import AppKit

/// Составной клип: несколько клипов, свёрнутых в один. Внутри сохраняется всё, что было (для «Развернуть»),
/// а сам клип — готовый файл, собранный сразу при создании: просмотр и вывод читают его, а не пересобирают слои заново.
struct MCompound: Codable, Equatable {
    var clips: [MClip]        // что внутри: время отсчитывается от начала составного клипа
    var media: [MMedia]
    var length: Double
    var alpha: Bool           // есть прозрачные места: файл с альфа-каналом (ProRes 4444)
    var vTracks: Int? = nil   // сколько было видеодорожек при сборке (номера звуковых дорожек внутри считаются от него)
    /// Число видеодорожек, от которого считаются звуковые внутри; у старых составных (без vTracks) — догадка по самим клипам
    var videoCount: Int {
        if let v = vTracks { return v }
        let maxV = clips.filter { $0.isVisual }.map { $0.track }.max() ?? 0
        let minA = clips.filter { !$0.isVisual }.map { $0.track }.min()
        return min(minA ?? Int.max, max(maxV + 1, 3))
    }
}

extension MontageModel {
    static var compoundDir: URL {
        let d = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("StartForMac/MontageCompound", isDirectory: true)
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d
    }

    var canMakeCompound: Bool { selection != nil && !compoundBusy }
    var canMakeCompoundAll: Bool { !project.clips.isEmpty && !compoundBusy }
    var canExpandCompound: Bool { selected?.compound != nil }

    /// Закрывает ли один из клипов весь кадр на всё время (тогда прозрачности внутри нет и хватает обычного файла)
    private func coversFrame(_ clips: [MClip], length: Double) -> Bool {
        let fa = Double(project.width) / Double(max(1, project.height))
        return clips.contains { c in
            (c.kind == .video || c.kind == .image) && c.compound?.alpha != true && c.box == nil && c.scale >= 0.999
                && (c.opacity ?? 1) >= 0.999 && c.keying?.on != true && (c.keys ?? []).isEmpty && c.blendMode == nil
                && c.crop?.isActive != true && c.angle == nil && (c.rot ?? 0) % 2 == 0
                && c.start <= 0.02 && c.end >= length - 0.02 && abs(aspect(of: c) - fa) < 0.01
        }
    }

    // MARK: сборка

    /// Собирает проект sub в файл out (от начала на length секунд); done вызывается на главном потоке: успех, есть ли звук, текст ошибки
    private func renderCompound(_ sub: MProject, length: Double, alpha: Bool, to out: URL, done: @escaping (Bool, Bool, String?) -> Void) {
        guard let t = ToolsManager.shared.tools else { done(false, false, T("Не найден ffmpeg")); return }
        let proj = materialized(sub)
        let dir = Self.projectDir
        compoundBusy = true
        stopRequested = false
        busyProgress = 0
        if busyText == nil { busyText = T("Составной клип собирается…") }
        busyCancellable = true      // «Отмена» останавливает сборку
        DispatchQueue.global(qos: .userInitiated).async {
            var ok = false, hasAudio = false
            var failure: String?
            let tmp = out.deletingLastPathComponent().appendingPathComponent(out.deletingPathExtension().lastPathComponent + ".partial.mov")
            try? FileManager.default.removeItem(at: tmp)
            do {
                let s = MontageExportSettings()
                s.useRange = false
                s.size = .original
                s.sound = .both
                s.compoundOut = alpha ? 2 : 1
                var plan = try MontageRender.plan(proj, tools: t, from: 0, to: length, mode: .export(s), tempDir: dir)
                plan.args = plan.args.map { $0 == "__OUTPUT__" ? tmp.path : $0 }
                hasAudio = plan.args.contains("[aout]")
                // для разбора: какой граф ffmpeg собрался для последнего составного клипа
                try? plan.args.joined(separator: "\n").write(to: MontageModel.compoundDir.appendingPathComponent("last-graph.txt"), atomically: true, encoding: .utf8)
                let r = FFmpegRunner.run(t.ffmpeg, args: plan.args, duration: plan.duration, register: { self.setProcess($0) }, progress: { p in DispatchQueue.main.async { if self.compoundBusy, !self.stopRequested { self.busyProgress = p } } })
                plan.cleanup()
                if r.status == 0 && !self.stopRequested {
                    try? FileManager.default.removeItem(at: out)
                    try FileManager.default.moveItem(at: tmp, to: out)
                    ok = true
                } else if !self.stopRequested {
                    failure = r.error ?? LF("vid.ffmpegError", String(r.status))
                }
            } catch { failure = error.localizedDescription }
            try? FileManager.default.removeItem(at: tmp)
            DispatchQueue.main.async {
                self.compoundBusy = false
                self.busyCancellable = false
                self.busyText = nil
                self.busyProgress = nil
                done(ok, hasAudio, failure)
            }
        }
    }

    /// Свернуть выбранные клипы (вместе со связанными) в один составной клип
    /// all — свернуть весь монтаж: все клипы на всех дорожках, а не только выбранные
    func makeCompound(all: Bool = false) {
        guard !compoundBusy, all ? !project.clips.isEmpty : selection != nil else { return }
        if all { if project.clips.contains(where: { isLocked($0) }) { warnLocked(); return } }
        else if selLocked() { return }
        let members = all ? project.clips : expandedSelection()
        guard members.contains(where: { $0.isVisual }) else {
            message = T("В составном клипе должно быть видео, картинка или титр")
            return
        }
        refreshMissing()
        if members.contains(where: { missingPaths.contains($0.path) }) { message = T("Не найдены файлы клипов: сначала найдите их"); return }
        let t0 = members.map { $0.start }.min() ?? 0
        let t1 = members.map { $0.end }.max() ?? 0
        let length = t1 - t0
        guard length > 0.1 else { return }
        var sub = MProject()
        sub.width = project.width; sub.height = project.height; sub.fps = project.fps
        sub.vTracks = project.vTracks; sub.aTracks = project.aTracks
        sub.muteTracks = project.muteTracks; sub.soloTracks = project.soloTracks; sub.hideTracks = project.hideTracks; sub.soloVideoTracks = project.soloVideoTracks
        sub.duckOn = project.duckOn; sub.duckTracks = project.duckTracks
        sub.duckDepth = project.duckDepth; sub.duckAttack = project.duckAttack; sub.duckRelease = project.duckRelease
        // клип, заезжающий переходом на клип снаружи, теряет переход (переход потом ставится на сам составной клип)
        let memberIDs = Set(members.map { $0.id })
        let edge = Set(members.filter { m in m.isVisual && m.transition != .none && project.clips.contains { o in
            !memberIDs.contains(o.id) && o.track == m.track && o.start < m.start - 0.001 && o.end > m.start + 0.001 } }.map { $0.id })
        sub.clips = members.map { var c = $0; c.start -= t0; if edge.contains(c.id) { c.transition = .none; c.transitionDur = nil }; return c }
        sub.media = project.media.filter { m in members.contains { $0.path == m.path } }
        let alpha = !coversFrame(sub.clips, length: length)
        let newID = UUID()
        let out = Self.compoundDir.appendingPathComponent(newID.uuidString + ".mov")
        let ids = Set(members.map { $0.id })
        busyText = T("Составной клип собирается…")
        renderCompound(sub, length: length, alpha: alpha, to: out) { ok, hasAudio, err in
            guard ok else { self.message = self.stopRequested ? T("Сборка составного клипа отменена") : T("Составной клип не собран") + (err.map { ": " + $0 } ?? ""); return }
            guard ids.allSatisfy({ id in self.project.clips.contains { $0.id == id } }) else {
                self.message = T("Клипы изменились, пока шла сборка: составной клип не создан")
                try? FileManager.default.removeItem(at: out)
                return
            }
            self.checkpoint()
            self.project.clips.removeAll { ids.contains($0.id) }
            // дорожка: самая нижняя из тех, где были видимые клипы, если на ней в этом месте свободно
            let rest = self.project.clips
            let wanted = members.filter { $0.isVisual }.map { $0.track }.sorted()
            let free = wanted.first { tr in !rest.contains { $0.track == tr && $0.start < t1 - 0.01 && $0.end > t0 + 0.01 } }
            var c = MClip(kind: .video, track: free ?? self.freeTrack(true, at: t0, length: length))
            c.id = newID
            c.path = out.path
            c.name = T("Составной клип")
            c.start = t0
            c.srcDuration = length
            c.inPoint = 0
            c.outPoint = length
            c.hasAudio = hasAudio
            c.compound = MCompound(clips: sub.clips, media: sub.media, length: length, alpha: alpha, vTracks: MTracks.video)
            self.project.clips.append(c)
            // составной клип без перехода не наезжает на соседа слева: он и всё правее на его дорожке выталкиваются вправо
            if let l = self.project.clips.filter({ $0.id != c.id && $0.track == c.track && $0.start < c.start - 0.001 && $0.end > c.start + 0.001 }).max(by: { $0.end < $1.end }) {
                let d = l.end - c.start
                for i in self.project.clips.indices where self.project.clips[i].track == c.track && self.project.clips[i].start >= c.start - 0.001 {
                    self.project.clips[i].start += d
                }
            }
            self.selection = c.id
            self.extra = []
        }
    }

    /// Развернуть составной клип обратно в отдельные клипы
    func expandCompound() {
        guard let s = selection, let c = clip(s), let comp = c.compound else { return }
        if isLocked(c) { warnLocked(); return }
        if abs(c.inPoint) > 0.02 || abs(c.outPoint - comp.length) > 0.02 || abs(c.speed - 1) > 0.001 {
            message = T("Составной клип обрезан или ускорен: верните длину и скорость, чтобы развернуть")
            return
        }
        // раскрывается на своём месте: нижний видеоклип — на дорожку составного, остальные выше в том же порядке (если занято — на ближайшие
        // свободные выше); звук — на свои дорожки A1, A2 … или следующие свободные. Недостающие дорожки добавляются, остальной монтаж не двигается
        let cv = comp.videoCount
        // клипы изнутри получают новые номера и новые связки: копии одного составного клипа разворачиваются в независимые клипы
        var newLinks: [UUID: UUID] = [:]
        let inner = comp.clips.map { x -> MClip in
            var y = x
            y.id = UUID()
            if let l = x.linkID { if newLinks[l] == nil { newLinks[l] = UUID() }; y.linkID = newLinks[l] }
            y.start += c.start
            return y
        }
        let others = project.clips.filter { $0.id != c.id }
        func vOrd(_ x: MClip) -> Int? { x.isVisual ? min(x.track, MTracks.maxVideo - 1) : nil }
        func aOrd(_ x: MClip) -> Int? { x.isVisual ? nil : max(0, x.track - cv) }
        func busy(video: Bool, ord: Int, _ x: MClip) -> Bool {
            let count = video ? MTracks.video : MTracks.audio
            guard ord < count else { return false }                     // такой дорожки ещё нет — будет добавлена пустой
            let t = video ? ord : MTracks.video + ord
            if trackLocked(t) { return true }
            return others.contains { $0.track == t && $0.start < x.end - 0.01 && $0.end > x.start + 0.01 }
        }
        func place(video: Bool, from: Int) -> Int? {
            let mine = inner.filter { (video ? vOrd($0) : aOrd($0)) != nil }
            guard !mine.isEmpty else { return 0 }
            let lo = mine.compactMap { video ? vOrd($0) : aOrd($0) }.min() ?? 0
            let hi = mine.compactMap { video ? vOrd($0) : aOrd($0) }.max() ?? 0
            var b = from
            while b + (hi - lo) < (video ? MTracks.maxVideo : MTracks.maxAudio) {
                if !mine.contains(where: { busy(video: video, ord: b + ((video ? vOrd($0) : aOrd($0)) ?? 0) - lo, $0) }) { return b - lo }
                b += 1
            }
            return nil
        }
        guard let dv = place(video: true, from: MTracks.isVideo(c.track) ? c.track : 0),
              let da = place(video: false, from: inner.compactMap(aOrd).min() ?? 0) else {
            message = T("На дорожках не хватает места, чтобы развернуть составной клип")
            return
        }
        let needV = max(MTracks.video, (inner.compactMap(vOrd).map { $0 + dv }.max() ?? -1) + 1)
        let needA = max(MTracks.audio, (inner.compactMap(aOrd).map { $0 + da }.max() ?? -1) + 1)
        checkpoint()
        var p = project
        let addV = needV - MTracks.video
        if addV > 0 { for i in p.clips.indices where p.clips[i].track >= MTracks.video { p.clips[i].track += addV } }
        p.vTracks = needV; p.aTracks = needA
        p.clips.removeAll { $0.id == c.id }
        let placed = inner.map { x -> MClip in
            var y = x
            if let o = vOrd(x) { y.track = o + dv } else if let o = aOrd(x) { y.track = needV + o + da }
            return y
        }
        p.clips.append(contentsOf: placed)
        if addV > 0, let t = activeTrack, t >= MTracks.video { activeTrack = t + addV }
        project = p
        selection = placed.first?.id
        extra = Set(placed.dropFirst().map { $0.id })
        for m in comp.media where !project.media.contains(where: { $0.path == m.path }) { project.media.append(m) }
    }

    /// Файл составного клипа пропал (проект открыт на другом Маке или папку очистили): собирает его заново из того, что внутри
    func ensureCompounds() {
        guard !compoundBusy else { return }
        guard let c = project.clips.first(where: { $0.compound != nil && !FileManager.default.fileExists(atPath: $0.path) }),
              let comp = c.compound else { return }
        // внутри лежит составной клип, чей файл тоже пропал: собирать нечем
        if comp.clips.contains(where: { $0.compound != nil && !FileManager.default.fileExists(atPath: $0.path) }) {
            message = T("Не собрать составной клип: внутри него есть другой составной клип, чей файл тоже пропал. Разверните внешний составной клип, затем разверните вложенный и при необходимости сверните заново.")
            return
        }
        var sub = MProject()
        sub.width = project.width; sub.height = project.height; sub.fps = project.fps
        sub.vTracks = comp.videoCount; sub.aTracks = max(project.aTracks ?? 3, MTracks.audio)
        sub.clips = comp.clips; sub.media = comp.media
        let out = Self.compoundDir.appendingPathComponent(URL(fileURLWithPath: c.path).lastPathComponent)
        let id = c.id
        busyText = T("Составной клип собирается…")
        renderCompound(sub, length: comp.length, alpha: comp.alpha, to: out) { ok, hasAudio, err in
            if ok, let i = self.project.clips.firstIndex(where: { $0.id == id }) {
                self.project.clips[i].path = out.path
                self.project.clips[i].hasAudio = hasAudio
                self.ensureCompounds()
            } else {
                self.message = self.stopRequested ? T("Сборка составного клипа отменена") : T("Составной клип не собран") + (err.map { ": " + $0 } ?? "")
            }
        }
    }
}
