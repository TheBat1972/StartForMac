import Cocoa

/// Подбор звуковых файлов библиотеки по настроению: по записям каталога материала (резюме, настроение, теги звука).
/// Нужен каталог: музыку помощник не слышит, он читает то, что о ней записано при разборе.
extension MontageModel {
    /// Звуковые файлы библиотеки (без картинки) и какие из них уже разобраны в каталоге
    func aiMusicState() -> (total: Int, done: [VCEntry], missing: Int) {
        let lib = project.media.filter { !$0.path.isEmpty && !$0.isImage && (!$0.hasVideo || VCModel.audioExt.contains(($0.path as NSString).pathExtension.lowercased())) }
        let paths = Set(lib.map { $0.path })
        let done = VCModel.shared.entries.filter { $0.isAudio && paths.contains($0.path) }
        return (lib.count, done, lib.count - done.count)
    }

    func aiMusicAvailable() -> Bool { !aiMusicState().done.isEmpty }

    /// Рабочий набор: настроение и длина, нужная на столе (по выбранным клипам, а без выбора — по всему столу)
    private func aiMusicContext() -> (mood: String, start: Double, length: Double, pace: Double, about: String) {
        // рабочий набор: у команды он записан в начале (и после сборки — это собранные клипы), у пункта меню — выделенное или весь стол;
        // выделение по ходу плана меняется (переходы и Кен Бёрнс оставляют выбранным один клип), поэтому от него не зависим
        let ids = Set(AISel.ids.isEmpty ? (selectedIDs.isEmpty ? project.clips.map { $0.id } : Array(selectedIDs)) : AISel.ids)
        let list = project.clips.filter { ids.contains($0.id) && ($0.kind == .video || $0.kind == .image) }
        let start = list.map { $0.start }.min() ?? playhead
        let end = list.map { $0.end }.max() ?? start
        var moods: [String] = []
        for c in list {
            if let e = VCModel.shared.entries.first(where: { $0.path == c.path }), !e.mood.isEmpty, !moods.contains(e.mood) { moods.append(e.mood) }
        }
        // темп смены планов — только по видео: у фото длина одинаковая, и о ритме она ничего не говорит
        let vids = list.filter { $0.kind == .video }
        let pace = vids.isEmpty ? 0 : vids.map { $0.duration }.reduce(0, +) / Double(vids.count)
        // о чём ролик: описания, настроение и теги из каталога материала по клипам рабочего набора
        var seen = Set<String>(), scenes: [String] = [], tagCount: [String: Int] = [:]
        for c in list.sorted(by: { $0.start < $1.start }) where !seen.contains(c.path) {
            seen.insert(c.path)
            guard let e = VCModel.shared.entries.first(where: { $0.path == c.path }) else { continue }
            if !e.scene.isEmpty, scenes.count < 14 { scenes.append(String(e.scene.prefix(90))) }
            for t in e.tags { tagCount[t, default: 0] += 1 }
        }
        let tops = tagCount.sorted { $0.value != $1.value ? $0.value > $1.value : $0.key < $1.key }.prefix(10).map { $0.key }
        var about = ""
        if !scenes.isEmpty { about += "Что в кадре (по порядку): " + scenes.joined(separator: "; ") + "\n" }
        if !moods.isEmpty { about += "Настроение кадров: " + moods.prefix(6).joined(separator: ", ") + "\n" }
        if !tops.isEmpty { about += "Частые теги: " + tops.joined(separator: ", ") + "\n" }
        return (moods.prefix(4).joined(separator: ", "), start, max(0, end - start), pace, about)
    }

    /// Проверка каталога; true — можно подбирать. Если разобрано не всё, предлагает выбор
    private func aiMusicCheck(auto: Bool = false) -> Bool {
        let st = aiMusicState()
        if st.total == 0 { if auto { AISel.reason = T("в библиотеке нет звуковых файлов") } else { message = T("В библиотеке нет звуковых файлов") }; return false }
        if auto {
            // сценарий без вопросов: нет разобранных звуковых файлов — музыка пропускается, об этом скажет итог
            if st.done.isEmpty { AISel.reason = T("звуковые файлы не разобраны в каталоге материала"); return false }
            return true
        }
        if st.done.isEmpty {
            let al = NSAlert()
            al.messageText = T("Звуковые файлы не разобраны")
            al.informativeText = T("Помощник не слышит музыку: он выбирает по записям каталога материала (о чём, настроение, теги). Откройте каталог и нажмите «Разобрать новое», затем повторите.")
            al.addButton(withTitle: T("Открыть каталог"))
            al.addButton(withTitle: T("Отмена"))
            if al.runModal() == .alertFirstButtonReturn { MontageCatalogController.shared.show() }
            return false
        }
        if st.missing > 0 {
            let al = NSAlert()
            al.messageText = String(format: T("Разобрано звуковых файлов: %d из %d"), st.done.count, st.total)
            al.informativeText = T("Остальные в подбор не попадут. Разберите их в каталоге материала или продолжите с разобранными.")
            al.addButton(withTitle: T("Продолжить с разобранными"))
            al.addButton(withTitle: T("Открыть каталог"))
            al.addButton(withTitle: T("Отмена"))
            let r = al.runModal()
            if r == .alertSecondButtonReturn { MontageCatalogController.shared.show(); return false }
            if r != .alertFirstButtonReturn { return false }
        }
        return true
    }

    /// Окно с вопросом о настроении; поле сразу заполнено настроением выбранных клипов из каталога
    private func aiMusicAsk(prefill: String) -> String? {
        let al = NSAlert()
        al.messageText = T("Подобрать музыку по настроению")
        al.informativeText = T("Опишите, какая музыка или звук нужны. Помощник выберет из разобранных звуковых файлов библиотеки.")
        let f = NSTextField(frame: NSRect(x: 0, y: 0, width: 360, height: 24))
        f.placeholderString = T("например: спокойная, тёплая, для титров")
        f.stringValue = prefill
        al.accessoryView = f
        al.addButton(withTitle: T("Подобрать"))
        al.addButton(withTitle: T("Отмена"))
        al.window.initialFirstResponder = f
        guard al.runModal() == .alertFirstButtonReturn else { return nil }
        let s = f.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        return s.isEmpty ? nil : s
    }

    /// Пункт меню и команда помощника. mood — готовое описание (из команды); done(true), если что-то положено на стол
    func aiPickMusic(mood: String? = nil, fromCommand: Bool = false, auto: Bool = false, done: ((Bool) -> Void)? = nil) {
        if AIAssistant.needSetup() { done?(false); return }
        syncCatalog()
        // из меню рабочий набор — выделенное или весь стол; у команды он уже записан (AISel.ids)
        if !fromCommand { AISel.ids = selectedIDs.isEmpty ? project.clips.map { $0.id } : Array(selectedIDs) }
        guard aiMusicCheck(auto: auto) else { done?(false); return }
        let ctx = aiMusicContext()
        // без разобранных кадров музыку по смыслу не подобрать: скажем об этом, а не выберем наугад
        if ctx.about.isEmpty {
            if auto {
                AISel.reason = T("кадры ролика не разобраны в каталоге материала: разберите их, и музыка подберётся по смыслу")
                done?(false); return
            }
            let al = NSAlert()
            al.messageText = T("Кадры ролика не разобраны")
            al.informativeText = T("Музыка подбирается по смыслу: помощнику нужны описания кадров из каталога материала. Разберите фото и видео ролика в каталоге и повторите подбор.")
            al.addButton(withTitle: T("Открыть каталог"))
            al.addButton(withTitle: T("Подобрать без описаний"))
            al.addButton(withTitle: T("Отмена"))
            let r = al.runModal()
            if r == .alertFirstButtonReturn { MontageCatalogController.shared.show(); done?(false); return }
            if r != .alertSecondButtonReturn { done?(false); return }
        }
        let q: String
        if let m = mood, !m.trimmingCharacters(in: .whitespaces).isEmpty { q = m }
        else if auto { q = T("по смыслу и настроению кадров ролика") }      // слайд-шоу: настроение берётся из описаний фото
        else if let a = aiMusicAsk(prefill: ctx.mood) { q = a }
        else { done?(false); return }
        let all = Array(aiMusicState().done.prefix(150))
        let generic = auto && (mood ?? "").isEmpty
        let scoreText = (generic ? "" : q) + " " + ctx.mood + " " + ctx.about.replacingOccurrences(of: "Что в кадре (по порядку):", with: "")
        let want = Self.aiWantedTempo(pace: ctx.pace, request: scoreText)
        busyText = T("Слушаю темп звуковых файлов…"); busyCancellable = true
        let tok = busyEpoch
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            // темп и громкость берутся из самого звука; файлы, которые не читаются, остаются без них
            let tempos = all.map { AIMusicTempo.analyse(path: $0.path) }
            DispatchQueue.main.async {
                guard let self = self, tok == self.busyEpoch else { done?(false); return }
                self.busyText = nil
                let ranked = zip(all, tempos).map { ($0.0, $0.1, Self.aiMusicScore($0.0, tempo: $0.1, request: scoreText, want: want)) }
                    .sorted { $0.2 > $1.2 }.prefix(12)
                self.aiMusicChoose(Array(ranked), q: q, ctx: ctx, want: want, auto: auto, done: done)
            }
        }
    }

    private func aiMusicChoose(_ ranked: [(VCEntry, AITempo?, Double)], q: String, ctx: (mood: String, start: Double, length: Double, pace: Double, about: String),
                               want: (lo: Int, hi: Int, energy: Double, text: String), auto: Bool, done: ((Bool) -> Void)?) {
        let cands = ranked.map { $0.0 }
        let info: [String: AITempo] = Dictionary(ranked.compactMap { r in r.1.map { (r.0.path, $0) } }, uniquingKeysWith: { a, _ in a })
        var lines: [String] = []
        for (i, e) in cands.enumerated() {
            let t = info[e.path]
            let tempoText = t.map { "\($0.bpm) уд/мин, \($0.energy < 0.4 ? "тихая" : ($0.energy > 0.55 ? "громкая" : "средняя"))" } ?? "темп неизвестен"
            lines.append(["a\(i + 1)", String(e.name.prefix(40)), String(format: "%.0f", e.duration) + " с", tempoText, e.shot, String(e.scene.prefix(140)), e.mood,
                          e.tags.prefix(6).joined(separator: ",")].joined(separator: "|"))
        }
        let system = """
        Ты помощник монтажёра и подбираешь музыку и звуки для ролика. Тебе дают описание нужного настроения и список звуковых файлов в строках «id|файл|секунд|вид|о чём|настроение|теги». \
        Музыку ты не слышишь: опирайся только на эти записи, ничего не выдумывай. Выбери до 5 самых подходящих файлов, лучший первым. \
        Темп (уд/мин) и громкость измерены по самому звуку, им можно верить: подбирай, чтобы они совпадали с нужными. Нужно: \(want.text); \(ctx.pace > 0 ? "средняя длина видеоплана \(Int(ctx.pace)) с — чем короче планы, тем бодрее музыка. " : "в ролике фото одинаковой длины, ритм по ним не определить: ориентируйся на смысл и настроение кадров. ")Главное — смысл: музыка должна подходить к тому, что показано (место, события, настроение), а не быть первой попавшейся. Первым в списке идёт самый вероятный вариант, но решай по смыслу и ритму. Если нужна длина около \(Int(ctx.length)) с, предпочитай файлы не короче неё. Если ничего не подходит, верни пустой список. \
        Верни ТОЛЬКО JSON вида {"picks":[{"id":"a3","why":"почему подходит, до 12 слов, по-русски"}]}.
        """
        let user = "Нужное настроение: \(q)\n" + (ctx.about.isEmpty ? "" : "\nО ролике (по каталогу материала):\n" + ctx.about) + "\nФайлы:\n" + lines.joined(separator: "\n")
        aiAsk(system: system, user: user, busy: T("Подбираю звук по настроению…"), maxTokens: 4000, onFail: { [weak self] in
            guard let self = self else { done?(false); return }
            guard auto, !cands.isEmpty else { done?(false); return }
            // сценарий без вопросов: модель не ответила (ошибка сети, ключа, лимит) — берём подходящий по длине файл, ошибка попадёт в итог
            let why = self.message ?? T("модель не ответила")
            let best = cands[0]
            self.aiMusicShow([(best, "")], mood: q, start: ctx.start, length: ctx.length, auto: true) { ok in
                if ok { AISel.reason = why + " — " + T("музыка взята по длине") }
                done?(ok)
            }
        }) { [weak self] obj in
            guard let self = self else { done?(false); return }
            var picks: [(VCEntry, String)] = []
            for p in (obj["picks"] as? [[String: Any]]) ?? [] {
                guard let id = p["id"] as? String, id.hasPrefix("a"), let n = Int(id.dropFirst()), n >= 1, n <= cands.count,
                      !picks.contains(where: { $0.0.path == cands[n - 1].path }) else { continue }
                let why = (p["why"] as? String) ?? ""
                picks.append((cands[n - 1], info[cands[n - 1].path].map { "\($0.bpm) уд/мин" + (why.isEmpty ? "" : ", " + why) } ?? why))
            }
            if picks.isEmpty && auto, !cands.isEmpty {
                // сценарий без вопросов: модель ничего не выбрала — берём разобранный файл, ближе всего подходящий по длине
                let best = cands[0]
                picks.append((best, ""))
            }
            guard !picks.isEmpty else { if auto { AISel.reason = T("ничего подходящего не найдено среди разобранных звуковых файлов") } else { self.message = T("Ничего подходящего не найдено") }; done?(false); return }
            self.aiMusicShow(picks, mood: q, start: ctx.start, length: ctx.length, auto: auto, done: done)
        }
    }

    private func aiMusicShow(_ picks: [(VCEntry, String)], mood: String, start: Double, length: Double, auto: Bool = false, done: ((Bool) -> Void)?) {
        let al = NSAlert()
        al.messageText = String(format: T("Подходит по настроению «%@»"), mood)
        al.informativeText = picks.map { p in
            let m = Int(p.0.duration) / 60, s = Int(p.0.duration) % 60
            return "• \(p.0.name) · \(m):" + String(format: "%02d", s) + (p.1.isEmpty ? "" : " — " + p.1)
        }.joined(separator: "\n")
        al.addButton(withTitle: T("Положить лучший на стол"))
        al.addButton(withTitle: T("Положить все"))
        al.addButton(withTitle: T("Закрыть"))
        let r = auto ? NSApplication.ModalResponse.alertFirstButtonReturn : al.runModal()      // сценарий кладёт лучший без вопросов
        guard r == .alertFirstButtonReturn || r == .alertSecondButtonReturn else { done?(false); return }
        let chosen = r == .alertFirstButtonReturn ? [picks[0]] : picks
        checkpoint()
        var placed = 0
        for p in chosen {
            guard let media = media(path: p.0.path) else { continue }
            let before = Set(project.clips.map { $0.id })
            add(media, track: nil, at: start)
            guard let c = project.clips.first(where: { !before.contains($0.id) }) else { continue }
            // музыка длиннее нужного куска — обрезается по длине с плавным затуханием
            if length > 1, c.duration > length + 0.5 {
                editClip(c.id) { $0.outPoint = $0.inPoint + length * $0.speed; $0.fadeOut = min(3, max(1, length * 0.05)) }
            }
            placed += 1
        }
        if placed == 0 { dropCheckpoint(); if auto { AISel.reason = T("нет свободной звуковой дорожки") } else { message = T("Не удалось положить на стол: нет свободной дорожки") }; done?(false); return }
        if !auto { message = String(format: T("Положено звуковых файлов: %d"), placed) }
        done?(true)
    }
}
