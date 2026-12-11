import Cocoa

/// Помощник: подобрать фото из библиотеки к выбранному ролику и положить их поверх него на свободную дорожку, поровну по времени ролика.
/// Фото выбираются по описаниям каталога материала (если разобраны) и по названиям, под тему из просьбы или под описание самого ролика.
extension MontageModel {
    /// Ролик, к которому подбираются фото: выбранный клип с видео (рабочий набор команды, а без выбора — единственный видеоклип стола)
    func aiPhotosTarget() -> MClip? {
        if let c = selected, c.kind == .video, AISel.ids.isEmpty || AISel.ids.contains(c.id) { return c }
        let ids = AISel.ids.isEmpty ? Array(selectedIDs) : AISel.ids
        return ids.compactMap { clip($0) }.filter { $0.kind == .video }.sorted { $0.start < $1.start }.first
    }

    func aiPhotosMenu() {
        if AIAssistant.needSetup() { return }
        AISel.ids = selectedIDs.isEmpty ? [] : Array(selectedIDs)
        guard let c = aiPhotosTarget() else { message = T("Выберите на столе ролик, к которому нужны фото"); return }
        guard !project.media.filter({ $0.isImage }).isEmpty else { message = T("В библиотеке нет фотографий"); return }
        syncCatalog()
        let al = NSAlert()
        al.messageText = T("Подобрать фото к ролику")
        al.informativeText = String(format: T("Помощник выберет фото из библиотеки и положит их поверх ролика «%@» на свободную дорожку, поровну по его времени."), c.name)
        let f = NSTextField(frame: NSRect(x: 0, y: 0, width: 360, height: 24))
        f.placeholderString = T("о чём фото; пусто — по описанию ролика")
        al.accessoryView = f
        al.addButton(withTitle: T("Подобрать"))
        al.addButton(withTitle: T("Отмена"))
        al.window.initialFirstResponder = f
        guard al.runModal() == .alertFirstButtonReturn else { return }
        aiPhotosForClip(topic: f.stringValue.trimmingCharacters(in: .whitespacesAndNewlines), each: nil, count: nil, kenburns: false, done: nil)
    }

    func aiPhotosForClip(topic: String?, each: Double?, count: Int?, kenburns: Bool, done: ((Bool) -> Void)?) {
        guard let c = aiPhotosTarget() else { message = T("Выберите на столе ролик, к которому нужны фото"); done?(false); return }
        syncCatalog()
        let known = Dictionary(VCModel.shared.entries.map { ($0.path, $0) }, uniquingKeysWith: { a, _ in a })
        let photos = project.media.filter { $0.isImage && !$0.path.isEmpty }.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        guard !photos.isEmpty else { message = T("В библиотеке нет фотографий"); done?(false); return }
        if isLocked(c) { warnLocked(); done?(false); return }
        // сколько фото: названное число; иначе по секундам на фото, если их назвали; иначе все фото библиотеки (не короче 1,5 с каждое и не больше 40)
        let minEach = 1.5
        let fit = max(1, Int(c.duration / minEach))
        var want: Int
        if let n = count, n >= 1 { want = min(n, photos.count) }
        else if let e = each { want = max(1, Int((c.duration / min(10, max(1, e))).rounded())) }
        else { want = photos.count }
        want = min(want, photos.count, 40, fit)
        var lines: [String] = []
        for (i, m) in photos.prefix(150).enumerated() {
            let e = known[m.path]
            lines.append(["p\(i + 1)", String(m.name.prefix(40)), String((e?.scene ?? "").prefix(100)), e?.mood ?? "", (e?.tags.prefix(5).joined(separator: ",") ?? "")].joined(separator: "|"))
        }
        let ce = known[c.path]
        var about = "Ролик: " + c.name + ", " + String(format: "%.0f", c.duration) + " с"
        if let ce = ce { about += "\nО ролике: " + ce.scene + "; настроение: " + ce.mood + "; теги: " + ce.tags.prefix(6).joined(separator: ",") }
        let t = (topic ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if !t.isEmpty { about += "\nЧто нужно по теме: " + t }
        let system = """
        Ты помощник монтажёра и подбираешь фотографии для перебивок поверх ролика. Тебе дают описание ролика и список фото в строках «id|файл|что на фото|настроение|теги». \
        Выбери \(want) фото из списка (меньше, только если подходящих правда нет; если их ровно столько же, сколько в списке, возьми все и расставь по смыслу), без повторов, в порядке показа: так, чтобы по смыслу они сменяли друг друга; опирайся на описания и названия, ничего не выдумывай. \
        Верни ТОЛЬКО JSON вида {"picks":["p3","p1","p7"]}.
        """
        aiAsk(system: system, user: about + "\n\nФото:\n" + lines.joined(separator: "\n"), busy: T("Подбираю фото к ролику…"), maxTokens: 4000, onFail: { done?(false) }) { [weak self] obj in
            guard let self = self else { done?(false); return }
            var picks: [MMedia] = []
            // список бывает под другим ключом или вложен: берём "picks", иначе первый массив в ответе
            var list = (obj["picks"] as? [Any]) ?? []
            if list.isEmpty { list = (obj.values.compactMap { $0 as? [Any] }.first) ?? [] }
            for v in list {
                // облачные модели иногда отвечают числом или объектом {"id":"p3"}: принимаем все три вида
                var raw = ""
                if let x = v as? String { raw = x } else if let x = v as? Int { raw = "p\(x)" } else if let d = v as? [String: Any], let x = d["id"] as? String { raw = x }
                let id = raw.lowercased().hasPrefix("p") ? raw.lowercased() : "p" + raw
                guard let n = Int(id.dropFirst()), n >= 1, n <= min(150, photos.count),
                      !picks.contains(where: { $0.id == photos[n - 1].id }) else { continue }
                picks.append(photos[n - 1])
            }
            guard !picks.isEmpty, let cur = self.clip(c.id) else {
                // сообщение окном напрямую: с ним видно, что именно ответила модель
                let raw = String("\(obj)".prefix(300))
                self.aiPhotoNote(T("Подходящих фото не найдено") + "\n\n" + T("Ответ модели:") + " " + raw)
                done?(false); return
            }
            let ok = self.aiPlacePhotos(Array(picks.prefix(want)), over: cur, kenburns: kenburns)
            if let m = self.message { self.message = nil; self.aiPhotoNote(m) }
            done?(ok)
        }
    }

    /// Итог подбора фото окном: виден всегда, даже если окно сообщений проекта не показалось
    func aiPhotoNote(_ text: String) {
        DispatchQueue.main.async {
            let al = NSAlert()
            al.messageText = text
            al.addButton(withTitle: "OK")
            al.runModal()
        }
    }

    /// Фото встают подряд поверх клипа на свободной дорожке выше него, каждое на равную долю его времени
    private func aiPlacePhotos(_ photos: [MMedia], over c: MClip, kenburns: Bool) -> Bool {
        let s = c.start, e = c.end, n = photos.count
        let len = (e - s) / Double(n)
        func free() -> Int? {
            MTracks.videoTracks.filter { $0 > c.track && !trackLocked($0) }.first { tr in
                !project.clips.contains { $0.track == tr && $0.start < e - 0.01 && $0.end > s + 0.01 }
            }
        }
        var tr = free()
        if tr == nil, MTracks.video < MTracks.maxVideo { insertVideoTrack(); tr = free() }
        guard let track = tr else { message = T("Нет свободной дорожки над роликом"); return false }
        checkpoint()
        var added: [UUID] = []
        for (i, m) in photos.enumerated() {
            let before = Set(project.clips.map { $0.id })
            add(m, track: track, at: s + Double(i) * len)
            guard let nc = project.clips.first(where: { !before.contains($0.id) }) else { continue }
            editClip(nc.id) { $0.outPoint = $0.inPoint + len }
            added.append(nc.id)
        }
        guard !added.isEmpty else { dropCheckpoint(); message = T("Не удалось положить фото"); return false }
        if kenburns { AISel.ids = added; _ = aiKenBurns(kind: nil, amount: nil) }
        message = String(format: T("Фото положено поверх ролика: %d"), added.count)
        return true
    }
}
