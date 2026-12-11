import Cocoa

/// Сценарии одной кнопкой: готовый список действий без обращения к модели (модель нужна только для музыки) и общий ход выполнения:
/// «шаг N из M», полоса хода и «Отмена» в любой момент.
extension MontageModel {
    static let aiStepNames: [String: String] = [
        "assemble": "Собираю ролик", "transition": "Расставляю переходы", "kenburns": "Применяю наезды и панорамы",
        "fadelast": "Затемнение в конце", "music": "Подбираю музыку", "matchlook": "Выравниваю цвет клипов",
        "smartfit": "Вписываю по главному объекту", "cutmarks": "Режу по закладкам", "beatcut": "Подгоняю склейки под ритм", "run": "Запускаю субтитры", "pauses": "Убираю паузы", "collage": "Собираю коллаж"]

    /// Запуск готового сценария с общим ходом выполнения
    func aiRunScenario(_ title: String, ops: [AIOp]) {
        AISel.scenario = title
        aiRun(ops)
    }

    // MARK: слайд-шоу уже в MontageAISlideshow.swift (вызывает aiRunScenario)

    /// Расставить переходы: на стыки выбранных клипов (а без выбора — всех клипов стола) ставится выбранный переход или случайные
    /// (разные из всего списка, соседние не повторяются) заданной длины; при включённом прилипании клипы втягиваются друг на друга.
    /// Нейросеть не нужна; одна отмена
    func aiRandomTransitionsScenario() {
        guard busyText == nil else { return }
        let sel = selectedClips.filter { $0.kind == .video || $0.kind == .image }
        let list = (sel.count >= 2 ? sel : project.clips.filter { $0.kind == .video || $0.kind == .image }).sorted { ($0.track, $0.start) < ($1.track, $1.start) }
        guard list.count >= 2 else { message = T("Для переходов нужно хотя бы два клипа"); return }
        let defs = UserDefaults.standard
        let kinds = MTransition.groups.flatMap { $0.items }.filter { $0 != .mask && $0 != .none }
        let savedKind = defs.string(forKey: "montagePlaceTransKind") ?? "random"
        let savedDur = defs.object(forKey: "montagePlaceTransDur") as? Double ?? 0.6

        let alert = NSAlert()
        alert.messageText = T("Расставить переходы")
        alert.informativeText = sel.count >= 2 ? T("Переходы встанут на стыки выбранных клипов.") : T("Переходы встанут на стыки всех клипов стола.")
        let box = NSView(frame: NSRect(x: 0, y: 0, width: 330, height: 62))
        let l1 = NSTextField(labelWithString: T("Переход"))
        l1.frame = NSRect(x: 0, y: 36, width: 120, height: 20)
        let pop = NSPopUpButton(frame: NSRect(x: 130, y: 32, width: 200, height: 26), pullsDown: false)
        pop.addItem(withTitle: T("Случайный"))
        pop.menu?.addItem(.separator())
        for k in kinds { pop.addItem(withTitle: k.title); pop.lastItem?.representedObject = k.rawValue }
        if let i = pop.itemArray.firstIndex(where: { ($0.representedObject as? String) == savedKind }) { pop.selectItem(at: i) } else { pop.selectItem(at: 0) }
        let l2 = NSTextField(labelWithString: T("Длина перехода, с"))
        l2.frame = NSRect(x: 0, y: 6, width: 220, height: 20)
        let f2 = NSTextField(string: String(savedDur))
        f2.frame = NSRect(x: 240, y: 3, width: 90, height: 24)
        f2.alignment = .right
        [l1, pop, l2, f2].forEach { box.addSubview($0) }
        alert.accessoryView = box
        alert.addButton(withTitle: T("Расставить"))
        alert.addButton(withTitle: T("Отмена"))
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        let kind = (pop.selectedItem?.representedObject as? String) ?? "random"
        let dur = min(3, max(0.1, Double(f2.stringValue.replacingOccurrences(of: ",", with: ".")) ?? savedDur))
        defs.set(kind, forKey: "montagePlaceTransKind"); defs.set(dur, forKey: "montagePlaceTransDur")

        AISel.ids = list.map { $0.id }
        aiRunScenario(T("Расставить переходы"), ops: [AIOp(kind: "transition", clip: nil, data: ["op": "transition", "type": kind, "wide": true, "dur": dur, "clip": "all"])])
    }

    // MARK: вертикальное видео

    /// Для соцсетей: кадр 9:16 с «камерой» по центру, переходы между клипами и субтитры из речи. Клипы — выбранные, а без выбора все видео стола
    func aiVerticalScenario() {
        guard busyText == nil else { return }
        let sel = selectedClips.filter { $0.kind == .video }
        let list = (sel.isEmpty ? project.clips.filter { $0.kind == .video } : sel).sorted { $0.start < $1.start }
        guard !list.isEmpty else { message = T("Положите на стол видео или выберите клипы"); return }
        AISel.ids = list.map { $0.id }
        var ops: [AIOp] = [AIOp(kind: "smartfit", clip: nil, data: ["op": "smartfit"])]
        if list.count >= 2 { ops.append(AIOp(kind: "transition", clip: nil, data: ["op": "transition", "type": "random", "clip": "all"])) }
        ops.append(AIOp(kind: "run", clip: nil, data: ["op": "run", "tool": "subtitles"]))      // последним: дальше ход ведёт сама функция
        aiRunScenario(T("Вертикальное видео"), ops: ops)
    }
}

extension MontageModel {
    /// Вертикальный кадр 1080×1920 и умное вписывание: «камера» следит за главным объектом (как в «Размер кадра»)
    func aiSmartFit(_ op: AIOp, done: @escaping (Bool) -> Void) {
        let ids = Set(AISel.ids)
        let before = project.clips.filter { ids.contains($0.id) && conformable($0) }.count
        guard before > 0 else { AISel.reason = T("нет клипов на весь кадр, которые можно вписать"); done(false); return }
        smartConform(size: (1080, 1920), only: ids) { ok in done(ok) }
    }
}

extension MontageModel {
    /// Сценарий «Разрезать по закладкам»: у выбранных видеоклипов берутся закладки файла «кто и где» (их ставит помощник),
    /// рядом с каждой закладкой находится настоящая смена плана и клип режется точно по кадру; закладки файла заменяются
    /// закладками стола с теми же названиями (на месте разреза, а если смены плана рядом нет — на месте закладки)
    func aiCutByMarksScenario() {
        guard busyText == nil else { return }
        let list = selectedClips.filter { $0.kind == .video && $0.freeze != true }.sorted { $0.start < $1.start }
        guard !list.isEmpty else { message = T("Выберите на столе видеоклипы с закладками «кто и где»"); return }
        AISel.ids = list.map { $0.id }
        aiRunScenario(T("Разрезать по закладкам"), ops: [AIOp(kind: "cutmarks", clip: nil, data: ["op": "cutmarks"])])
    }

    func aiCutByMarks(done: @escaping (Bool) -> Void) {
        let clips = AISel.ids.compactMap { clip($0) }.filter { $0.kind == .video && $0.freeze != true }
        if clips.contains(where: { isLocked($0) }) { warnLocked(); AISel.reason = T("дорожка закрыта замком"); done(false); return }
        struct Job { let id: UUID; let path: String; let lo: Double; let hi: Double; let marks: [MMark] }
        var jobs: [Job] = []
        var noMarks = 0
        for c in clips {
            let ms = (media(path: c.path)?.marks ?? []).filter { $0.time >= c.inPoint - 0.01 && $0.time <= c.outPoint + 0.01 }.sorted { $0.time < $1.time }
            if ms.isEmpty { noMarks += 1; continue }
            jobs.append(Job(id: c.id, path: c.path, lo: c.inPoint, hi: c.outPoint, marks: ms))
        }
        guard !jobs.isEmpty else {
            AISel.reason = T("у выбранных видео нет закладок «кто и где»: сначала «Разобрать библиотеку»")
            done(false); return
        }
        let tok = busyEpoch
        busyText = (AISel.stepPrefix ?? "") + T("Ищу смены плана…")
        busyProgress = nil
        busyCancellable = true
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            var cuts: [UUID: [Double]] = [:]
            for j in jobs { cuts[j.id] = MScenes.detect(path: j.path, from: j.lo, to: j.hi, threshold: 0.15) ?? [] }
            DispatchQueue.main.async {
                guard let self = self, tok == self.busyEpoch else { return }
                self.applyMarkCuts(jobs.map { ($0.id, $0.lo, $0.marks) }, cuts: cuts, noMarks: noMarks, done: done)
            }
        }
    }

    private func applyMarkCuts(_ jobs: [(UUID, Double, [MMark])], cuts: [UUID: [Double]], noMarks: Int, done: (Bool) -> Void) {
        var found: [UUID: [Double]] = [:]
        var tableMarks: [(Double, String)] = []
        var converted: [String: Set<UUID>] = [:]
        var noChange = 0
        for (id, lo, marks) in jobs {
            guard let c = clip(id) else { continue }
            func table(_ s: Double) -> Double { c.isRev ? c.start + (c.outPoint - s) / c.speed : c.start + (s - c.inPoint) / c.speed }
            let all = cuts[id] ?? []
            var prev = lo
            var chosen: [Double] = []
            for m in marks {
                // новый план виден в кадре закладки: его начало — последняя смена плана между прошлой закладкой и этой
                let cand = all.filter { $0 > prev + 0.25 && $0 <= m.time + 0.25 && $0 > lo + 0.05 && $0 < c.outPoint - 0.05 }.last
                if let cut = cand, chosen.last.map({ cut - $0 > 0.3 }) ?? true {
                    chosen.append(cut)
                    tableMarks.append((table(cut), m.text))
                } else if m.time - lo < 0.5 {
                    tableMarks.append((c.start, m.text))      // закладка в самом начале: план начинается с клипа
                } else {
                    noChange += 1
                    tableMarks.append((table(m.time), m.text))
                }
                prev = m.time
                converted[c.path, default: []].insert(m.id)
            }
            if !chosen.isEmpty { found[id] = chosen }
        }
        let base = undoStack.count
        checkpoint()
        let cutCount = found.values.reduce(0) { $0 + $1.count }
        if cutCount > 0 { applyScenes(found, minLen: 0.3) }
        // закладки файла заменяются закладками стола с теми же названиями
        for (path, ids) in converted {
            if let i = project.media.firstIndex(where: { $0.path == path }) {
                let arr = (project.media[i].marks ?? []).filter { !ids.contains($0.id) }
                project.media[i].marks = arr.isEmpty ? nil : arr
            }
        }
        var bm = project.bookmarks ?? []
        for (t, text) in tableMarks.sorted(by: { $0.0 < $1.0 }) where !bm.contains(where: { abs($0.time - t) < 0.02 && $0.text == text }) {
            bm.append(MMark(time: max(0, t), text: text, color: MMarkPalette.base))
        }
        bm.sort { $0.time < $1.time }
        project.bookmarks = bm
        if undoStack.count > base + 1 { undoStack.removeLast(undoStack.count - base - 1) }
        var parts = [String(format: T("разрезано в %d местах"), cutCount), String(format: T("закладок стола: %d"), tableMarks.count)]
        if noChange > 0 { parts.append(String(format: T("без смены плана рядом (не режутся): %d"), noChange)) }
        if noMarks > 0 { parts.append(String(format: T("клипов без закладок: %d"), noMarks)) }
        AISel.reason = parts.joined(separator: ", ")
        done(true)
    }

    /// Сценарий «Закладки стола из закладок файла»: закладки файлов (жёлтые на клипах) повторяются закладками на линии времени с теми же
    /// названиями. Жёлтые остаются на месте. Клипы — выбранные или все со звуком и картинкой; закладки вне видимой части клипа пропускаются
    func marksToTimelineScenario() {
        let sel = selectedClips.filter { $0.kind == .video || $0.kind == .audio }
        let clips = (sel.isEmpty ? project.clips.filter { $0.kind == .video || $0.kind == .audio } : sel).filter { $0.off != true && $0.outPoint > $0.inPoint }
        var bm = project.bookmarks ?? []
        var added = 0, same = 0
        for c in clips.sorted(by: { $0.start < $1.start }) {
            for mk in media(path: c.path)?.marks ?? [] where mk.time >= c.inPoint - 0.001 && mk.time <= c.outPoint + 0.001 {
                let t = max(0, c.start + (c.isRev ? (c.outPoint - mk.time) : (mk.time - c.inPoint)) / c.speed)
                if bm.contains(where: { abs($0.time - t) < 0.02 && $0.text == mk.text }) { same += 1; continue }
                bm.append(MMark(time: t, text: mk.text, color: mk.tableColor))
                added += 1
            }
        }
        guard added > 0 else {
            message = same > 0 ? T("Все закладки файлов уже есть на линии времени") : T("У клипов нет закладок файла в видимой части")
            return
        }
        checkpoint()
        bm.sort { $0.time < $1.time }
        project.bookmarks = bm
        message = String(format: T("Закладок на линии времени добавлено: %d"), added) + (same > 0 ? " · " + String(format: T("уже были: %d"), same) : "")
    }

    /// Сценарий «Добавить панорамы к выбранным фото»: каждому выбранному фото на столе — случайное движение камеры (наезд, отъезд или
    /// панорама в одну из четырёх сторон, подряд не повторяются). Длительность и место фото на столе не меняются
    func aiPanoramaScenario() {
        let photos = selectedClips.filter { $0.kind == .image }
        guard !photos.isEmpty else { message = T("Выберите на столе хотя бы одно фото"); return }
        let sel = selection, ex = extra
        AISel.ids = photos.map { $0.id }
        let ok = aiKenBurns(kind: nil, amount: nil)
        AISel.ids = []
        selection = sel; extra = ex
        if ok { message = String(format: T("Панорамы добавлены: %d"), photos.count) }
    }
}
