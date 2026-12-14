import Cocoa

/// «Разобрать библиотеку»: шаг 1 — каталог материала (фото, видео, звук, которых там нет); шаг 2 — закладки «кто и где» у видео без них;
/// шаг 3 — отчёт о сделанном (каталог по файлам и закладки с текстами). Ход виден («файл N из M, осталось…»), «Отмена» в любой момент; разобранное пропускается.
extension MontageModel {
    /// onlyNew: «Разобрать новое» в каталоге — те же шаги (каталог, закладки «кто и где», отчёт), но только по файлам, которых в каталоге ещё нет
    func aiAnalyseLibrary(onlyNew: Bool = false) {
        guard busyText == nil else { return }
        if bgBusy(title: T("Разбор библиотеки")) { message = T("Разбор библиотеки уже идёт — ход слева внизу"); return }
        if AIAssistant.needSetup() { return }
        guard AICfg.canSee else { message = AICfg.cannotSeeHint; return }
        let vc = VCModel.shared
        guard !vc.busy else { message = T("Каталог материала сейчас разбирает файлы: дождитесь конца"); return }
        let fm = FileManager.default
        var files = project.media.filter { !$0.path.isEmpty && fm.fileExists(atPath: $0.path) }.map { URL(fileURLWithPath: $0.path) }
        if onlyNew {
            files = files.filter { vc.todoCount([$0]) > 0 }
            guard !files.isEmpty else { message = T("Новых файлов нет: всё уже разобрано"); return }
        }
        guard !files.isEmpty || !project.clips.isEmpty else { message = T("В библиотеке нет файлов"); return }
        let newPaths = Set(files.map { $0.path })
        let vids = project.media.filter { m in
            !m.path.isEmpty && m.hasVideo && !m.isImage && fm.fileExists(atPath: m.path)
                && !VCModel.audioExt.contains((m.path as NSString).pathExtension.lowercased())
                && (!onlyNew || newPaths.contains(m.path))
        }
        let catTodo = vc.todoCount(files)
        let hadMarks = vids.filter { !($0.marks ?? []).isEmpty }.count
        let marksTodo = vids.filter { ($0.marks ?? []).isEmpty }
        let total = (catTodo > 0 ? 1 : 0) + (marksTodo.isEmpty ? 0 : 1) + 1
        var langs: (src: (name: String, locale: String), dst: (name: String, locale: String))? = nil
        if !marksTodo.isEmpty {
            guard let l = aiLibraryLanguages(count: marksTodo.count, ready: hadMarks) else { return }
            langs = l
        }
        LocalAIWarmUp.run(vision: true)
        // в фоне: окно не закрывается, монтировать можно дальше; ход и отмена — слева внизу
        let task = startBg(T("Разбор библиотеки"))
        task.progress = 0
        bgMetaWriters += 1          // пока идёт разметка, ⌘Z по монтажу не стирает закладки и каталог файлов
        var stage = 0
        var notes: [String] = []
        func overall(_ frac: Double) -> Double { (Double(stage - 1) + min(1, max(0, frac))) / Double(total) }
        var ended = false
        func end() { guard !ended else { return }; ended = true; finishBg(task); bgMetaWriters = max(0, bgMetaWriters - 1) }

        // шаг «Сводка»
        func summary() {
            end()
            if onlyNew { syncCatalog(); return }      // «Разобрать новое»: отчёт не нужен, результат виден в каталоге и в закладках файлов
            if catTodo == 0 { notes.insert(T("Каталог материала уже был разобран."), at: 0) }
            if marksTodo.isEmpty && !vids.isEmpty { notes.append(String(format: T("Закладки «кто и где» уже есть у видео: %d."), hadMarks)) }
            aiLibrarySummary(note: notes.isEmpty ? nil : notes.joined(separator: "\n"), steps: total)
        }

        // шаг «Закладки кто и где» по видео без них
        func marks() {
            guard let lg = langs, !marksTodo.isEmpty else { summary(); return }
            stage += 1
            let n = stage
            let t0 = Date()
            var marksTotal = 0, filesDone = 0
            func next(_ i: Int) {
                if task.cancelled { end(); message = T("Разбор библиотеки остановлен"); return }
                guard i < marksTodo.count else {
                    notes.append(String(format: T("Размечено видео: %d (закладок: %d)"), filesDone, marksTotal)
                        + (hadMarks > 0 ? " · " + String(format: T("уже было размечено: %d"), hadMarks) : ""))
                    summary()
                    return
                }
                let m = marksTodo[i]
                let eta = MontageModel.eta(since: t0, done: Double(filesDone) / Double(marksTodo.count))
                task.detail = String(format: T("шаг %d из %d · закладки: файл %d из %d"), n, total, i + 1, marksTodo.count) + (eta.isEmpty ? "" : " · " + eta) + " · " + String(m.name.prefix(30))
                task.progress = overall(Double(i) / Double(marksTodo.count))
                aiLabelMedia(m, src: lg.src, dst: lg.dst, task: task, progress: { f in
                    task.progress = overall((Double(i) + f) / Double(marksTodo.count))
                }) { added in
                    filesDone += 1
                    marksTotal += added
                    next(i + 1)
                } fail: {
                    end()
                }
            }
            next(0)
        }

        // шаг «Каталог материала»: фото, видео и звук, которых в каталоге ещё нет
        guard catTodo > 0 else { marks(); return }
        stage += 1
        let n1 = stage
        let t0 = Date()
        vc.startLibrary(files)
        func poll() {
            if task.cancelled { vc.stop(); end(); message = T("Разбор библиотеки остановлен"); return }
            if vc.busy || !vc.pending.isEmpty {
                let d = vc.doneCount, t = max(1, vc.totalCount)
                let eta = MontageModel.eta(since: t0, done: Double(d) / Double(t))
                task.detail = String(format: T("шаг %d из %d · каталог: файл %d из %d"), n1, total, min(d + 1, t), t) + (eta.isEmpty ? "" : " · " + eta) + " · " + String(vc.current.prefix(30))
                task.progress = overall(Double(d) / Double(t))
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { poll() }
                return
            }
            let bad = vc.failed.count
            notes.append(String(format: T("В каталог добавлено файлов: %d"), max(0, vc.totalCount - bad)) + (bad > 0 ? " · " + String(format: T("не разобрано: %d"), bad) : ""))
            marks()
        }
        DispatchQueue.main.async { poll() }
    }

    /// Шаг 3: отчёт о сделанном — без обращения к модели: что есть в каталоге и какие закладки стоят у видео
    private func aiLibrarySummary(note: String?, steps: Int) {
        syncCatalog()
        var out: [String] = []
        if let n = note, !n.isEmpty { out.append(n) }
        let vc = VCModel.shared
        if !vc.failed.isEmpty {
            out.append(T("Не разобраны") + "\n" + vc.failed.map { "• " + $0 + ((vc.failReasons[$0]).map { ": " + $0 } ?? "") }.joined(separator: "\n"))
        }
        let list = project.media.filter { !$0.path.isEmpty }
        let nv = list.filter { $0.hasVideo && !$0.isImage && !VCModel.audioExt.contains(($0.path as NSString).pathExtension.lowercased()) }.count
        let np = list.filter { $0.isImage }.count
        let na = list.count - nv - np
        // файлы: превью и данные каталога, под ними закладки «кто и где»
        let thumbs = Dictionary(vc.entries.compactMap { e in e.thumb.map { (e.path, $0) } }, uniquingKeysWith: { a, _ in a })
        var files: [MReportFile] = []
        var plain: [String] = out
        var marksAll = 0
        for m in list {
            let isAudio = VCModel.audioExt.contains((m.path as NSString).pathExtension.lowercased())
            let kind = m.isImage ? 1 : ((isAudio || !m.hasVideo) ? 2 : 0)
            var lines: [String] = []
            if let c = m.catalog {
                if !c.scene.isEmpty { lines.append(c.scene) }
                var more: [String] = []
                if !c.people.isEmpty { more.append(T("люди") + ": " + c.people) }
                if !c.shot.isEmpty { more.append(c.shot) }
                if !c.mood.isEmpty { more.append(c.mood) }
                if !more.isEmpty { lines.append(more.joined(separator: " · ")) }
                if !c.quality.isEmpty { lines.append(c.quality) }
                if !c.tags.isEmpty { lines.append("#" + c.tags.joined(separator: " #")) }
            }
            let ms = (m.marks ?? []).map { (time: aiClock($0.time), text: $0.text) }
            marksAll += ms.count
            var info: [String] = []
            if m.duration > 0, kind != 1 { info.append(aiClock(m.duration)) }
            if let c = m.catalog, !c.resolution.isEmpty { info.append(c.resolution) }
            files.append(MReportFile(kind: kind, name: m.name, info: info.joined(separator: " · "), thumb: thumbs[m.path].flatMap { NSImage(data: $0) }, lines: lines, marks: ms))
            plain.append(m.name + (lines.isEmpty ? "" : "\n   " + lines.joined(separator: "\n   ")) + (ms.isEmpty ? "" : "\n" + ms.map { "   " + $0.time + " — " + $0.text }.joined(separator: "\n")))
        }
        files.sort { $0.kind != $1.kind ? $0.kind < $1.kind : $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        let counts = String(format: T("В библиотеке: видео %d, фото %d, звук %d"), nv, np, na) + " · " + String(format: T("закладок: %d"), marksAll)
        MReportController.shared.show(MReportData(title: T("Отчёт: разбор библиотеки"), notes: out, counts: counts, files: files, plain: plain.joined(separator: "\n\n")))
        // без таблички «разбор завершён»: она выводила вперёд главное окно и закрывала отчёт — отчёт и есть итог
    }

    /// Язык ролика и язык закладок; выбор запоминается так же, как в «Разметить кадры»
    private func aiLibraryLanguages(count: Int, ready: Int) -> (src: (name: String, locale: String), dst: (name: String, locale: String))? {
        let langs = VRModel.langs
        let ud = UserDefaults.standard
        let al = NSAlert()
        al.messageText = T("Разобрать библиотеку")
        al.informativeText = String(format: T("Видео без закладок «кто и где»: %d (уже размечено: %d). Помощник посмотрит их кадры и поставит закладки, потом составит сводку по проекту."), count, ready)
        let box = NSView(frame: NSRect(x: 0, y: 0, width: 300, height: 62))
        let l1 = NSTextField(labelWithString: T("Язык ролика"))
        l1.frame = NSRect(x: 0, y: 38, width: 130, height: 20)
        let from = NSPopUpButton(frame: NSRect(x: 135, y: 34, width: 160, height: 26), pullsDown: false)
        let l2 = NSTextField(labelWithString: T("Язык закладок"))
        l2.frame = NSRect(x: 0, y: 6, width: 130, height: 20)
        let to = NSPopUpButton(frame: NSRect(x: 135, y: 2, width: 160, height: 26), pullsDown: false)
        for l in langs { from.addItem(withTitle: l.name); to.addItem(withTitle: l.name) }
        let savedFrom = ud.string(forKey: "mt.label.from") ?? AICfg.speechLocale
        from.selectItem(at: langs.firstIndex { $0.locale == savedFrom } ?? langs.firstIndex { savedFrom.hasPrefix(String($0.locale.prefix(2))) } ?? 0)
        let savedTo = ud.string(forKey: "mt.label.to") ?? (Locale.preferredLanguages.first?.hasPrefix("ru") == true ? "ru-RU" : "en-US")
        to.selectItem(at: langs.firstIndex { $0.locale == savedTo } ?? 0)
        for v in [l1, from, l2, to] as [NSView] { box.addSubview(v) }
        al.accessoryView = box
        al.addButton(withTitle: T("Разобрать"))
        al.addButton(withTitle: T("Отмена"))
        guard al.runModal() == .alertFirstButtonReturn else { return nil }
        let a = langs[max(0, from.indexOfSelectedItem)], b = langs[max(0, to.indexOfSelectedItem)]
        ud.set(a.locale, forKey: "mt.label.from")
        ud.set(b.locale, forKey: "mt.label.to")
        return (a, b)
    }

    /// Закладки одного файла по кадрам (как «Разметить кадры»); done(сколько закладок поставлено)
    private func aiLabelMedia(_ m: MMedia, src: (name: String, locale: String), dst: (name: String, locale: String),
                              task: MBgTask, progress: @escaping (Double) -> Void, done: @escaping (Int) -> Void, fail: @escaping () -> Void) {
        let mid = m.id, path = m.path
        let dur = max(1, m.duration)
        let n = AICfg.visionIsLocal ? min(8, max(3, Int(dur / 6))) : min(12, max(4, Int(dur / 4)))
        let times = AIFrames.evenTimes(from: 0, to: dur, count: n)
        let label = String(m.name.prefix(36))
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            var frames: [Data] = []
            var used: [Double] = []
            for t in times {
                if let d = AIFrames.extract(path: path, times: [t], side: AICfg.visionIsLocal ? 512 : 768).first { frames.append(d); used.append(t) }
            }
            DispatchQueue.main.async {
                guard let self = self else { return }
                if task.cancelled { fail(); return }
                guard !frames.isEmpty else { done(0); return }      // кадры не читаются: файл пропускаем, остальные идут дальше
                let system = """
                Ты размечаешь видео для монтажёра. К запросу приложены кадры одного ролика по порядку. Для каждого кадра коротко (до 12 слов) опиши, кто или что и где находится: люди (по внешнему виду и действию, имена только если они видны на экране или названы), предметы, место, что происходит. \
                Если кадр по смыслу не отличается от предыдущего, пропусти его. Язык ролика: \(src.name) (надписи на экране читай на нём). Описания закладок пиши на языке: \(dst.name). Ничего не выдумывай, описывай только то, что видно. \
                Верни ТОЛЬКО JSON вида {"marks":[{"n":номер кадра с единицы,"text":"описание"}]}.
                """
                let per = AICfg.visionIsLocal ? 3 : max(1, frames.count)
                var added = 0
                func step(_ st: Int) {
                    if st >= frames.count { done(added); return }
                    if task.cancelled { fail(); return }
                    let en = min(st + per, frames.count)
                    let part = Array(frames[st..<en]), partTimes = Array(used[st..<en])
                    let user = "Файл: \(URL(fileURLWithPath: path).lastPathComponent)\nМоменты кадров (секунды от начала файла): " +
                        partTimes.map { String(format: "%.1f", $0) }.joined(separator: ", ")
                    progress(Double(st) / Double(max(1, frames.count)))
                    self.aiAsk(system: system, user: user, busy: label, maxTokens: AICfg.visionIsLocal ? 700 : 3000, images: part, onFail: { fail() }, bg: task) { [weak self] obj in
                        guard let self = self else { return }
                        if let idx = self.project.media.firstIndex(where: { $0.id == mid }) {
                            var add: [MMark] = []
                            for mk in (obj["marks"] as? [[String: Any]]) ?? [] {
                                guard let k = aiNum(mk["n"]).map({ Int($0) }), k >= 1, k <= partTimes.count,
                                      let text = mk["text"] as? String, !text.trimmingCharacters(in: .whitespaces).isEmpty else { continue }
                                add.append(MMark(time: max(0, partTimes[k - 1]), text: text.trimmingCharacters(in: .whitespacesAndNewlines)))
                            }
                            if !add.isEmpty {
                                var arr = self.project.media[idx].marks ?? []
                                arr += add
                                arr.sort { $0.time < $1.time }
                                self.project.media[idx].marks = arr
                                added += add.count
                            }
                        }
                        step(en)
                    }
                }
                step(0)
            }
        }
    }
}
