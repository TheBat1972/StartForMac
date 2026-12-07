import Cocoa

/// Разметка файла по кадрам: помощник, который видит картинки, отмечает закладками файла, кто и что где находится
extension MontageModel {
    func aiLabelFile() {
        if AIAssistant.needSetup() { return }
        guard AICfg.canSee else { message = AICfg.cannotSeeHint; return }
        var seen = Set<String>()
        let list = Array(selectedClips.filter { $0.kind == .video && !$0.path.isEmpty && seen.insert($0.path).inserted }
            .sorted { $0.start < $1.start }.prefix(4))
        guard !list.isEmpty else { message = T("Выберите видеоклип"); return }
        var total = 0, skipped = 0
        LocalAIWarmUp.run(vision: true)      // пока выбираются языки, локальная модель уже грузится в память

        // язык ролика (надписи на экране, речь) и язык закладок; выбор запоминается
        let langs = VRModel.langs
        let ud = UserDefaults.standard
        let al = NSAlert()
        al.messageText = T("Разметить кадры")
        al.informativeText = T("Помощник посмотрит кадры и поставит закладки файла: кто или что и где находится.")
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
        al.addButton(withTitle: T("Разметить"))
        al.addButton(withTitle: T("Отмена"))
        guard al.runModal() == .alertFirstButtonReturn else { return }
        let srcLang = langs[max(0, from.indexOfSelectedItem)], dstLang = langs[max(0, to.indexOfSelectedItem)]
        ud.set(srcLang.locale, forKey: "mt.label.from")
        ud.set(dstLang.locale, forKey: "mt.label.to")

        func next(_ i: Int) {
            if i >= list.count {
                var msg = total > 0 ? String(format: T("Закладок файла поставлено: %d"), total) : (skipped > 0 ? "" : T("Помощник не нашёл, что отметить"))
                if skipped > 0 { msg += (msg.isEmpty ? "" : " · ") + String(format: T("Уже размечено, пропущено: %d. Чтобы разметить заново, удалите закладки файла."), skipped) }
                message = msg
                return
            }
            let c = list[i]
            guard let mid = media(path: c.path)?.id else { next(i + 1); return }
            if !(media(path: c.path)?.marks ?? []).isEmpty { skipped += 1; next(i + 1); return }      // уже размечен: готовое не трогаем
            let lo = c.inPoint, hi = c.outPoint, path = c.path
            let n = AICfg.visionIsLocal ? min(8, max(3, Int((hi - lo) / 6))) : min(12, max(4, Int((hi - lo) / 4)))      // локальной модели кадров меньше
            let times = AIFrames.evenTimes(from: lo, to: hi, count: n)
            busyText = String(format: T("Смотрю кадры: %@…"), c.name.isEmpty ? URL(fileURLWithPath: path).lastPathComponent : c.name)
            busyCancellable = true
            busyProgress = Double(i) / Double(list.count)
            let tok = busyEpoch
            DispatchQueue.global(qos: .userInitiated).async { [weak self] in
                var frames: [Data] = []
                var used: [Double] = []
                for t in times {
                    if let d = AIFrames.extract(path: path, times: [t], side: AICfg.visionIsLocal ? 512 : 768).first { frames.append(d); used.append(t) }
                }
                DispatchQueue.main.async {
                    guard let self = self, tok == self.busyEpoch else { return }
                    self.busyText = nil
                    guard !frames.isEmpty else { self.message = T("Не удалось получить кадры клипов"); return }
                    let system = """
                    Ты размечаешь видео для монтажёра. К запросу приложены кадры одного ролика по порядку. Для каждого кадра коротко (до 12 слов) опиши, кто или что и где находится: люди (по внешнему виду и действию, имена только если они видны на экране или названы), предметы, место, что происходит. \
                    Если кадр по смыслу не отличается от предыдущего, пропусти его. Язык ролика: \(srcLang.name) (надписи на экране читай на нём). Описания закладок пиши на языке: \(dstLang.name). Ничего не выдумывай, описывай только то, что видно. \
                    Верни ТОЛЬКО JSON вида {"marks":[{"n":номер кадра с единицы,"text":"описание"}]}.
                    """
                    let fname = c.name.isEmpty ? URL(fileURLWithPath: path).lastPathComponent : c.name
                    // локальной модели много картинок в одном запросе не по силам (виснет): отправляем по 3 кадра, облачной — всё сразу
                    let per = AICfg.visionIsLocal ? 3 : max(1, frames.count)
                    var checkpointed = false
                    func step(_ st: Int) {
                        if st >= frames.count { next(i + 1); return }
                        let en = min(st + per, frames.count)
                        let part = Array(frames[st..<en]), partTimes = Array(used[st..<en])
                        let user = "Файл: \(URL(fileURLWithPath: path).lastPathComponent)\nМоменты кадров (секунды от начала файла): " +
                            partTimes.map { String(format: "%.1f", $0) }.joined(separator: ", ")
                        let label = frames.count > per ? "\(fname) (\(en)/\(frames.count))" : fname
                        self.busyProgress = (Double(i) + Double(st) / Double(max(1, frames.count))) / Double(list.count)      // ход по порциям кадров
                        self.aiAsk(system: system, user: user, busy: String(format: T("Размечаю кадры: %@…"), label),
                                   maxTokens: AICfg.visionIsLocal ? 700 : 3000, images: part) { [weak self] obj in
                            guard let self = self, let idx = self.project.media.firstIndex(where: { $0.id == mid }) else { return }
                            var add: [MMark] = []
                            for m in (obj["marks"] as? [[String: Any]]) ?? [] {
                                guard let k = aiNum(m["n"]).map({ Int($0) }), k >= 1, k <= partTimes.count,
                                      let text = m["text"] as? String, !text.trimmingCharacters(in: .whitespaces).isEmpty else { continue }
                                add.append(MMark(time: max(0, partTimes[k - 1]), text: text.trimmingCharacters(in: .whitespacesAndNewlines)))
                            }
                            if !add.isEmpty {
                                if !checkpointed { self.checkpoint(); checkpointed = true }
                                var arr = self.project.media[idx].marks ?? []
                                arr += add
                                arr.sort { $0.time < $1.time }
                                self.project.media[idx].marks = arr
                                total += add.count
                            }
                            step(en)
                        }
                    }
                    step(0)
                }
            }
        }
        next(0)
    }
}
