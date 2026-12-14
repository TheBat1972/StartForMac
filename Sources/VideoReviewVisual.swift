import SwiftUI
import AppKit

// MARK: - «Разборка медиафайлов (ИИ)»: визуальный анализ
// Программа находит смены плана, берёт кадры по сценам, помощник (модель, читающая картинки) описывает каждый кадр:
// что в кадре, кто и что делает, предметы, надписи, место. Из этого собираются сцены, люди, объекты, текст в кадре, действия, места
// и ключевые кадры — каждый результат привязан к тайм-коду.

struct VRVisFrame: Identifiable {
    let id = UUID()
    var at: Double
    var scene: Int
    var desc = ""
    var shot = ""
    var place = ""
    var people = 0
    var peopleNote = ""
    var objects: [String] = []
    var texts: [String] = []
    var action = ""
    var score = 0
    var thumb: Data?
}

struct VRVisScene: Identifiable {
    let id = UUID()
    var start: Double
    var end: Double
}

struct VRVisual {
    var frames: [VRVisFrame]
    var scenes: [VRVisScene]

    private func norm(_ s: String) -> String { s.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }

    /// Объекты: название и все моменты, где он встретился; самые частые первыми
    var objectRows: [(label: String, times: [Double])] {
        var d: [String: [Double]] = [:]
        var order: [String] = []
        for f in frames {
            for o in f.objects {
                let k = norm(o)
                if k.isEmpty { continue }
                if d[k] == nil { order.append(k) }
                d[k, default: []].append(f.at)
            }
        }
        return order.map { (label: $0, times: d[$0] ?? []) }.sorted { $0.times.count > $1.times.count }
    }

    var textRows: [(at: Double, text: String)] {
        var seen = Set<String>()
        var out: [(at: Double, text: String)] = []
        for f in frames {
            for t in f.texts {
                let k = norm(t)
                if k.isEmpty || !seen.insert(k).inserted { continue }
                out.append((at: f.at, text: t.trimmingCharacters(in: .whitespacesAndNewlines)))
            }
        }
        return out
    }

    var peopleRows: [(at: Double, count: Int, note: String)] {
        frames.filter { $0.people > 0 }.map { (at: $0.at, count: $0.people, note: $0.peopleNote) }
    }

    var maxPeople: Int { frames.map { $0.people }.max() ?? 0 }

    var actionRows: [(at: Double, text: String)] {
        var out: [(at: Double, text: String)] = []
        for f in frames where !f.action.isEmpty {
            if let l = out.last, norm(l.text) == norm(f.action) { continue }
            out.append((at: f.at, text: f.action))
        }
        return out
    }

    /// Места: подряд идущие кадры с одним и тем же местом сливаются в отрезок
    var placeRows: [(start: Double, end: Double, text: String)] {
        var out: [(start: Double, end: Double, text: String)] = []
        for (i, f) in frames.enumerated() where !f.place.isEmpty {
            let end = i + 1 < frames.count ? frames[i + 1].at : (scenes.last?.end ?? f.at)
            if let l = out.last, norm(l.text) == norm(f.place) { out[out.count - 1].end = end; continue }
            out.append((start: i == 0 ? 0 : f.at, end: end, text: f.place))
        }
        return out
    }

    /// Самые информативные кадры: по оценке помощника, не ближе трёх секунд друг к другу
    var keyFrames: [VRVisFrame] {
        let sorted = frames.filter { $0.thumb != nil }.sorted { $0.score != $1.score ? $0.score > $1.score : $0.at < $1.at }
        var out: [VRVisFrame] = []
        for f in sorted {
            if out.count >= 8 { break }
            if out.contains(where: { abs($0.at - f.at) < 3 }) { continue }
            out.append(f)
        }
        return out.sorted { $0.at < $1.at }
    }

    func firstFrame(inScene i: Int) -> VRVisFrame? { frames.first { $0.scene == i } }
}

/// Маленькая копия кадра для списка (в файле разбора хранятся только они)
func vrSmallJPEG(_ d: Data, width: CGFloat = 240) -> Data? {
    guard let img = NSImage(data: d), img.size.width > 0 else { return nil }
    let h = max(1, (img.size.height * width / img.size.width).rounded())
    guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(width), pixelsHigh: Int(h), bitsPerSample: 8, samplesPerPixel: 4,
                                     hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) else { return nil }
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    img.draw(in: NSRect(x: 0, y: 0, width: width, height: h))
    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .jpeg, properties: [.compressionFactor: 0.7])
}

private func vvNum(_ v: Any?) -> Double? {
    if let d = v as? Double { return d }
    if let i = v as? Int { return Double(i) }
    if let s = v as? String { return Double(s.trimmingCharacters(in: .whitespaces)) }
    return nil
}

private func vvStr(_ v: Any?) -> String { ((v as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines) }

private func vvList(_ v: Any?) -> [String] {
    ((v as? [Any]) ?? []).compactMap { $0 as? String }.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
}

extension VRModel {
    /// Запуск: смены плана → кадры по сценам → описание кадров помощником → сборка по разделам
    func makeVisual() {
        guard let u = url, !busy, aiBusy == nil else { return }
        if AIAssistant.needSetup() { return }
        if !AICfg.canSee { aiError = AICfg.cannotSeeHint; tab = 4; return }
        guard let t = ToolsManager.shared.tools else {
            ToolsManager.shared.prepare()
            aiError = T("Подождите: загружаются нужные программы (ffmpeg). Затем повторите.")
            tab = 4
            return
        }
        aiToken += 1
        let tok = aiToken
        aiBusy = T("Ищу смены плана…")
        aiProgress = 0
        aiError = nil
        tab = 4
        let local = AICfg.visionIsLocal
        let cap = [12, 24, 48][min(2, max(0, visDetail))] / (local ? 2 : 1)
        let batchSize = local ? 2 : 4
        let side = local ? 512 : 640
        let lang = outName
        let path = u.path

        func alive() -> Bool { tok == self.aiToken }
        func ui(_ block: @escaping () -> Void) { DispatchQueue.main.async { if alive() { block() } } }
        func fail(_ s: String) { DispatchQueue.main.async { if alive() { self.aiError = s; self.aiBusy = nil; self.aiProgress = nil } } }

        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            guard let self = self else { return }
            let vstream = capture(t.ffprobe, ["-v", "error", "-select_streams", "v:0", "-show_entries", "stream=codec_type", "-of", "default=nw=1:nk=1", path]).text
            guard vstream.contains("video") else { fail(T("В файле нет изображения")); return }
            let probe = capture(t.ffprobe, ["-v", "error", "-show_entries", "format=duration", "-of", "default=nw=1:nk=1", path]).text
            let dur = Double(probe.trimmingCharacters(in: .whitespacesAndNewlines)) ?? 0
            guard dur > 0.5 else { fail(T("Не удалось определить длительность файла")); return }

            // 1. смены плана
            let cuts = MScenes.detect(path: path, from: 0, to: dur, threshold: 0.28) ?? []
            var bounds: [Double] = [0]
            for c in cuts where c - bounds[bounds.count - 1] >= 1.0 && dur - c >= 0.8 { bounds.append(c) }
            let ends = Array(bounds.dropFirst()) + [dur]
            let scenes = zip(bounds, ends).map { VRVisScene(start: $0, end: $1) }
            if !alive() { return }

            // 2. моменты для кадров: по одному на сцену, в долгих сценах несколько; лишнее прореживается, при малом числе добавляются ровные
            var samples: [(t: Double, scene: Int)] = []
            for (i, s) in scenes.enumerated() {
                let len = s.end - s.start
                let n = len <= 20 ? 1 : min(4, Int(len / 15))
                for k in 0..<max(1, n) { samples.append((t: s.start + len * (Double(k) + 0.5) / Double(max(1, n)), scene: i)) }
            }
            if samples.count > cap {
                let step = Double(samples.count) / Double(cap)
                samples = (0..<cap).map { samples[min(samples.count - 1, Int(Double($0) * step))] }
            }
            let minFill = min(cap, 8)
            if samples.count < minFill && dur > 10 {
                for tt in AIFrames.evenTimes(from: 0, to: dur, count: minFill) where !samples.contains(where: { abs($0.t - tt) < 1.5 }) {
                    let si = scenes.firstIndex { tt >= $0.start && tt < $0.end } ?? max(0, scenes.count - 1)
                    samples.append((t: tt, scene: si))
                }
                samples.sort { $0.t < $1.t }
            }

            // 3. кадры
            ui { self.aiBusy = T("Беру кадры…") }
            var shots: [(t: Double, scene: Int, data: Data)] = []
            for (k, s) in samples.enumerated() {
                if !alive() { return }
                if let d = AIFrames.extract(path: path, times: [s.t], side: side).first { shots.append((t: s.t, scene: s.scene, data: d)) }
                let p = Double(k + 1) / Double(max(1, samples.count)) * 0.2
                ui { self.aiProgress = p }
            }
            guard !shots.isEmpty else { fail(T("Не удалось получить кадры")); return }

            // 4. описание кадров
            let system = """
            Ты помощник по анализу видео. Тебе дают несколько кадров ролика по порядку и моменты, в которые они сняты. \
            Верни ТОЛЬКО JSON вида {"frames":[{"i":номер кадра в этом запросе,"scene":"что в кадре, одно предложение","shot":"план: общий, средний или крупный","place":"место: интерьер, улица, помещение, транспорт, природа и т. п. с уточнением","people":число людей в кадре,"people_note":"что люди делают и где в кадре; пусто, если людей нет","objects":["автомобиль","здание"],"text":["надпись, табличка, титр или номер как в кадре"],"action":"что происходит в кадре","score":число от 1 до 10 — насколько кадр информативен}]}. \
            Объекты — заметные предметы, техника, транспорт, здания, названия существительными в единственном числе. Надписи переписывай точно, как видны; нет надписей — пустой список. \
            Ничего не выдумывай: только то, что видно. Пиши на языке: \(lang).
            """
            var frames: [VRVisFrame] = []
            var failures = 0
            let batches = stride(from: 0, to: shots.count, by: batchSize).map { Array(shots[$0..<min($0 + batchSize, shots.count)]) }
            for (bi, b) in batches.enumerated() {
                if !alive() { return }
                let p = 0.2 + Double(bi) / Double(max(1, batches.count)) * 0.8
                ui { self.aiBusy = String(format: T("Смотрю кадры: %d из %d…"), min(shots.count, bi * batchSize + 1), shots.count); self.aiProgress = p }
                let user = "Кадры по порядку: " + b.enumerated().map { "кадр \($0.offset + 1) — момент \(Int($0.element.t.rounded())) с" }.joined(separator: "; ") + "."
                let sem = DispatchSemaphore(value: 0)
                var reply: Result<String, AIClient.Failure>?
                DispatchQueue.main.async {
                    AIClient.chat(system: system, user: user, json: true, maxTokens: 3000, images: b.map { $0.data }) { r in reply = r; sem.signal() }
                }
                sem.wait()
                var got = 0
                if let r = reply, case .success(let s) = r, let o = AIClient.parseJSON(s), let arr = o["frames"] as? [[String: Any]] {
                    for it in arr {
                        guard let n = vvNum(it["i"]).map({ Int($0) }), n >= 1, n <= b.count else { continue }
                        let src = b[n - 1]
                        var f = VRVisFrame(at: src.t, scene: src.scene)
                        f.desc = vvStr(it["scene"])
                        f.shot = vvStr(it["shot"])
                        f.place = vvStr(it["place"])
                        f.people = max(0, Int(vvNum(it["people"]) ?? 0))
                        f.peopleNote = vvStr(it["people_note"])
                        f.objects = vvList(it["objects"])
                        f.texts = vvList(it["text"])
                        f.action = vvStr(it["action"])
                        f.score = min(10, max(0, Int(vvNum(it["score"]) ?? 0)))
                        f.thumb = vrSmallJPEG(src.data)
                        frames.append(f)
                        got += 1
                    }
                } else if let r = reply, case .failure(let e) = r, frames.isEmpty, bi == 0 {
                    fail(e.text)
                    return
                }
                if got == 0 { failures += 1 }
            }
            frames.sort { $0.at < $1.at }
            DispatchQueue.main.async {
                guard alive() else { return }
                self.aiBusy = nil
                self.aiProgress = nil
                if frames.isEmpty { self.aiError = T("Помощник не описал кадры"); return }
                self.visual = VRVisual(frames: frames, scenes: scenes)
                self.visTab = 0
                if failures > 0 { self.aiError = String(format: T("Кадров без описания: %d"), failures * batchSize) }
                self.persist()
            }
        }
    }

    /// Раздел «Визуальный анализ» для файла с результатом (сохранение и экспорт)
    func visualBlocks() -> [VRBlock] {
        guard let v = visual else { return [] }
        var b: [VRBlock] = [.h(T("Визуальный анализ"))]
        var sceneList: [(Double, String)] = []
        for (i, s) in v.scenes.enumerated() {
            let d = v.firstFrame(inScene: i)?.desc ?? ""
            if !d.isEmpty { sceneList.append((s.start, d)) }
        }
        b.append(.h2(T("Сцены"), nil))
        b.append(.toc(sceneList))
        var peopleList: [String] = []
        for r in v.peopleRows {
            var line = vrClock(r.at) + " — " + String(format: T("человек: %d"), r.count)
            if !r.note.isEmpty { line += ". " + r.note }
            peopleList.append(line)
        }
        if !peopleList.isEmpty { b.append(.h2(T("Люди"), nil)); b.append(.bullets(peopleList)) }
        var objList: [String] = []
        for r in v.objectRows {
            let times: [String] = r.times.prefix(12).map { vrClock($0) }
            objList.append(r.label + " — " + times.joined(separator: ", "))
        }
        if !objList.isEmpty { b.append(.h2(T("Объекты"), nil)); b.append(.bullets(objList)) }
        var textList: [(Double, String)] = []
        for r in v.textRows { textList.append((r.at, r.text)) }
        if !textList.isEmpty { b.append(.h2(T("Текст в кадре"), nil)); b.append(.toc(textList)) }
        var actList: [(Double, String)] = []
        for r in v.actionRows { actList.append((r.at, r.text)) }
        if !actList.isEmpty { b.append(.h2(T("Действия"), nil)); b.append(.toc(actList)) }
        var placeList: [(Double, String)] = []
        for r in v.placeRows { placeList.append((r.start, r.text)) }
        if !placeList.isEmpty { b.append(.h2(T("Места"), nil)); b.append(.toc(placeList)) }
        var keyList: [(Double, String)] = []
        for f in v.keyFrames { keyList.append((f.at, f.desc)) }
        if !keyList.isEmpty { b.append(.h2(T("Ключевые кадры"), nil)); b.append(.toc(keyList)) }
        return b
    }
}

// MARK: Экран

extension MontageModel {
    /// Кладёт на стол кусок файла библиотеки (from…to, секунды файла); остальное из файла в клип не попадает
    func addSegment(path: String, from: Double, to: Double) {
        guard let media = media(path: path) else { message = T("Файла нет в библиотеке проекта"); return }
        let before = Set(project.clips.map { $0.id })
        add(media, track: nil, at: nil)
        guard let i = project.clips.firstIndex(where: { !before.contains($0.id) && $0.path == path }) else { return }
        let a = max(0, from), b = min(project.clips[i].outPoint, to)
        guard project.clips[i].kind == .video || project.clips[i].kind == .audio, b - a >= 0.2 else { return }
        project.clips[i].inPoint = a
        project.clips[i].outPoint = b
    }
}

extension VRModel {
    /// Длительность открытого файла
    var mediaDuration: Double {
        let d = player.currentItem?.asset.duration.seconds ?? 0
        return d.isFinite && d > 0 ? d : 0
    }
    /// Конец фрагмента, который начинается в at: ближайшее следующее начало из starts, иначе конец файла
    func segEnd(_ at: Double, _ starts: [Double]) -> Double {
        if let n = starts.filter({ $0 > at + 0.05 }).min() { return n }
        let d = mediaDuration
        return d > at ? d : at + 10
    }
}

/// Правая кнопка: воспроизвести, положить фрагмент или весь файл на стол «Монтажа»
struct VRStageMenu: ViewModifier {
    @ObservedObject var m: VRModel
    var montage: MontageModel?
    var from: Double
    var to: Double
    var onlyMontage: Bool
    func body(content: Content) -> some View {
        if montage == nil { content }
        else {
            content.contextMenu {
                if !onlyMontage { Button(T("Воспроизвести")) { m.jump(from, stay: true) } }
                if let mt = montage, let p = m.url?.path {
                    Button(T("Положить фрагмент на стол")) { mt.addSegment(path: p, from: from, to: to) }
                    Button(T("Положить весь файл на стол")) { if let med = mt.media(path: p) { mt.add(med, track: nil, at: nil) } }
                }
            }
        }
    }
}

extension View {
    /// Контекстное меню только когда on (в «Инструментах» его нет)
    @ViewBuilder func vrContext<M: View>(_ on: Bool, @ViewBuilder _ menu: () -> M) -> some View {
        if on { self.contextMenu { menu() } } else { self }
    }
    func vrStage(_ m: VRModel, _ montage: MontageModel?, from: Double, to: Double, onlyMontage: Bool = false) -> some View {
        modifier(VRStageMenu(m: m, montage: montage, from: from, to: to, onlyMontage: onlyMontage))
    }
}

struct VRVisualView: View {
    @ObservedObject var m: VRModel
    /// Внутри «Монтажа»: правая кнопка по сцене или кадру — положить на стол
    var montage: MontageModel? = nil

    private func stageMenu(_ start: Double, _ end: Double, at: Double? = nil) -> some View {
        Group {
            Button(T("Воспроизвести")) { m.jump(at ?? start, stay: true) }
            if let mt = montage, let p = m.url?.path {
                Button(T("Положить фрагмент на стол")) { mt.addSegment(path: p, from: start, to: end) }
                Button(T("Положить весь файл на стол")) { if let med = mt.media(path: p) { mt.add(med, track: nil, at: nil) } }
            }
        }
    }

    /// Сцена, в которую попал момент t (для меню «положить на стол»)
    private func sceneRange(_ t: Double) -> (Double, Double) {
        if let v = m.visual, let sc = v.scenes.first(where: { t >= $0.start && t < $0.end }) ?? v.scenes.last { return (sc.start, sc.end) }
        return (t, t + 5)
    }

    private func timeButton(_ t: Double, width: CGFloat = 58) -> some View {
        Button { m.jump(t, stay: true) } label: {
            Text(vrClock(t)).font(.system(size: 12, design: .monospaced)).foregroundColor(.accentColor).frame(width: width, alignment: .leading)
        }.buttonStyle(.plain)
        .vrContext(montage != nil) { stageMenu(sceneRange(t).0, sceneRange(t).1, at: t) }
    }

    private func row<V: View>(_ at: Double, @ViewBuilder _ content: () -> V) -> some View {
        HStack(alignment: .top, spacing: 10) {
            timeButton(at)
            content()
            Spacer(minLength: 0)
        }
        .padding(.vertical, 3).padding(.horizontal, 6)
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
        .vrContext(montage != nil) { stageMenu(sceneRange(at).0, sceneRange(at).1, at: at) }
    }

    private func chip(_ s: String) -> some View {
        Text(s).font(.caption).padding(.horizontal, 6).padding(.vertical, 2)
            .background(RoundedRectangle(cornerRadius: 5).fill(Color.secondary.opacity(0.14)))
    }

    private func thumb(_ d: Data?, _ w: CGFloat = 96) -> some View {
        Group {
            if let d = d, let img = NSImage(data: d) { Image(nsImage: img).resizable().aspectRatio(contentMode: .fill) }
            else { Rectangle().fill(Color.secondary.opacity(0.15)) }
        }
        .frame(width: w, height: w * 9 / 16).clipped().cornerRadius(5)
    }

    private func list(_ v: VRVisual) -> some View {
        ScrollView {
            switch m.visTab {
            case 1:
                LazyVStack(alignment: .leading, spacing: 2) {
                    if v.maxPeople > 0 { Text(String(format: T("Больше всего людей в кадре: %d"), v.maxPeople)).font(.system(size: 13, weight: .semibold)).padding(6) }
                    ForEach(Array(v.peopleRows.enumerated()), id: \.offset) { _, r in
                        row(r.at) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(String(format: T("человек: %d"), r.count)).font(.system(size: 13, weight: .semibold))
                                if !r.note.isEmpty { Text(r.note).font(.system(size: 13)).foregroundColor(.secondary).fixedSize(horizontal: false, vertical: true) }
                            }
                        }
                    }
                    if v.peopleRows.isEmpty { Text(T("Людей в кадре не найдено")).foregroundColor(.secondary).padding(6) }
                }
            case 2:
                LazyVStack(alignment: .leading, spacing: 6) {
                    ForEach(Array(v.objectRows.enumerated()), id: \.offset) { _, r in
                        HStack(alignment: .top, spacing: 10) {
                            Text(r.label + (r.times.count > 1 ? " ×\(r.times.count)" : "")).font(.system(size: 13, weight: .semibold)).frame(width: 180, alignment: .leading)
                            LazyVGrid(columns: [GridItem(.adaptive(minimum: 52), spacing: 6, alignment: .leading)], alignment: .leading, spacing: 4) {
                                ForEach(Array(r.times.prefix(24).enumerated()), id: \.offset) { _, t in timeButton(t, width: 52) }
                            }
                        }
                        .padding(.horizontal, 6)
                        .contentShape(Rectangle())
                        .vrContext(montage != nil) { stageMenu(sceneRange(r.times.first ?? 0).0, sceneRange(r.times.first ?? 0).1, at: r.times.first) }
                    }
                    if v.objectRows.isEmpty { Text(T("Объектов не найдено")).foregroundColor(.secondary).padding(6) }
                }
            case 3:
                LazyVStack(alignment: .leading, spacing: 2) {
                    ForEach(Array(v.textRows.enumerated()), id: \.offset) { _, r in
                        row(r.at) { Text(r.text).font(.system(size: 13)).textSelection(.enabled).fixedSize(horizontal: false, vertical: true) }
                    }
                    if v.textRows.isEmpty { Text(T("Надписей в кадре не найдено")).foregroundColor(.secondary).padding(6) }
                }
            case 4:
                LazyVStack(alignment: .leading, spacing: 2) {
                    ForEach(Array(v.actionRows.enumerated()), id: \.offset) { _, r in
                        row(r.at) { Text(r.text).font(.system(size: 13)).textSelection(.enabled).fixedSize(horizontal: false, vertical: true) }
                    }
                }
            case 5:
                LazyVStack(alignment: .leading, spacing: 2) {
                    ForEach(Array(v.placeRows.enumerated()), id: \.offset) { _, r in
                        row(r.start) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(r.text).font(.system(size: 13)).fixedSize(horizontal: false, vertical: true)
                                Text(vrClock(r.start) + " – " + vrClock(r.end)).font(.caption).foregroundColor(.secondary)
                            }
                        }
                    }
                }
            case 6:
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 200), spacing: 10, alignment: .top)], alignment: .leading, spacing: 10) {
                    ForEach(v.keyFrames) { f in
                        Button { m.jump(f.at, stay: true) } label: {
                            VStack(alignment: .leading, spacing: 4) {
                                thumb(f.thumb, 200)
                                HStack { Text(vrClock(f.at)).font(.system(size: 12, design: .monospaced)).foregroundColor(.accentColor); Spacer(); chip("★ \(f.score)") }
                                Text(f.desc).font(.system(size: 12)).foregroundColor(.primary).lineLimit(3).multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                            }
                            .padding(8).frame(maxWidth: .infinity, alignment: .leading)
                            .background(RoundedRectangle(cornerRadius: 8).fill(Color.secondary.opacity(0.07)))
                            .contentShape(Rectangle())
                        }.buttonStyle(.plain)
                        .vrContext(montage != nil) {
                            let sc = f.scene < v.scenes.count ? v.scenes[f.scene] : VRVisScene(start: f.at, end: f.at + 5)
                            stageMenu(sc.start, sc.end)
                        }
                    }
                }
                .padding(6)
            default:
                LazyVStack(alignment: .leading, spacing: 6) {
                    ForEach(Array(v.scenes.enumerated()), id: \.offset) { i, s in
                        let f = v.firstFrame(inScene: i)
                        Button { m.jump(s.start, stay: true) } label: {
                            HStack(alignment: .top, spacing: 10) {
                                thumb(f?.thumb)
                                VStack(alignment: .leading, spacing: 3) {
                                    HStack(spacing: 6) {
                                        Text(String(format: T("Сцена %d"), i + 1)).font(.system(size: 13, weight: .semibold))
                                        Text(vrClock(s.start) + " – " + vrClock(s.end)).font(.system(size: 12, design: .monospaced)).foregroundColor(.accentColor)
                                        if let sh = f?.shot, !sh.isEmpty { chip(sh) }
                                    }
                                    if let d = f?.desc, !d.isEmpty { Text(d).font(.system(size: 13)).foregroundColor(.primary).multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true) }
                                    if let pl = f?.place, !pl.isEmpty { Text(pl).font(.caption).foregroundColor(.secondary) }
                                }
                                Spacer(minLength: 0)
                            }
                            .padding(6).frame(maxWidth: .infinity, alignment: .leading)
                            .contentShape(Rectangle())
                        }.buttonStyle(.plain)
                        .vrContext(montage != nil) { stageMenu(s.start, s.end) }
                    }
                }
            }
        }
        .padding(2)
        .frame(maxWidth: .infinity, maxHeight: .infinity).mZone()
    }

    var body: some View {
        VStack(spacing: 8) {
            VRPlayerView(player: m.player)
                .frame(height: m.hasVideo ? 190 : 52)
                .cornerRadius(8)
            if let v = m.visual {
                HStack {
                    Picker("", selection: $m.visTab) {
                        Text(T("Сцены")).tag(0)
                        Text(T("Люди")).tag(1)
                        Text(T("Объекты")).tag(2)
                        Text(T("Текст")).tag(3)
                        Text(T("Действия")).tag(4)
                        Text(T("Места")).tag(5)
                        Text(T("Кадры")).tag(6)
                    }.pickerStyle(.segmented).labelsHidden()
                    Button(T("Заново")) { m.makeVisual() }.buttonStyle(.link).disabled(m.aiBusy != nil)
                }
                list(v)
            } else {
                VStack(spacing: 10) {
                    Spacer()
                    Image(systemName: "eye").font(.system(size: 34)).foregroundColor(.secondary)
                    Text(T("Помощник посмотрит ролик по сценам и найдёт смены плана, людей, объекты, надписи в кадре, действия и места; каждый результат привязан к тайм-коду.")).foregroundColor(.secondary).multilineTextAlignment(.center)
                    HStack {
                        Text(T("Подробность")).foregroundColor(.secondary)
                        Picker("", selection: $m.visDetail) {
                            Text(T("Быстро")).tag(0)
                            Text(T("Обычно")).tag(1)
                            Text(T("Подробно")).tag(2)
                        }.pickerStyle(.segmented).labelsHidden().fixedSize()
                    }
                    mPanelButton(T("Начать визуальный анализ"), prominent: true) { m.makeVisual() }.frame(width: 280)
                        .disabled(m.aiBusy != nil || !AICfg.canSee || !m.hasVideo)
                    if !AICfg.canSee { Text(AICfg.cannotSeeHint).font(.caption).foregroundColor(.orange).multilineTextAlignment(.center) }
                    else if !m.hasVideo { Text(T("В файле нет изображения")).font(.caption).foregroundColor(.orange) }
                    Spacer()
                }
                .padding().frame(maxWidth: .infinity, maxHeight: .infinity).mZone()
            }
        }
    }
}

/// Вкладки, которым нужна речь, когда она ещё не распознана
struct VRNeedSpeech: View {
    @ObservedObject var m: VRModel
    var body: some View {
        VStack(spacing: 10) {
            Spacer()
            Image(systemName: "waveform").font(.system(size: 34)).foregroundColor(.secondary)
            Text(T("Сначала нужна расшифровка речи.")).foregroundColor(.secondary)
            mPanelButton(T("Только расшифровка"), prominent: true) { m.startTextOnly() }.frame(width: 240)
            Spacer()
        }
        .frame(maxWidth: .infinity).mZone()
    }
}


/// «Монтаж»: закладки файла («кто и где» и найденные объекты) — те же, что в меню закладок; клик проигрывает, правая кнопка кладёт на стол
struct VRMarksView: View {
    @ObservedObject var m: VRModel
    @ObservedObject var mt: MontageModel

    private var marks: [MMark] {
        guard let p = m.url?.path, let med = mt.media(path: p) else { return [] }
        return (med.marks ?? []).sorted { $0.time < $1.time }
    }

    var body: some View {
        let list = marks
        VStack(spacing: 8) {
            VRPlayerView(player: m.player)
                .frame(height: m.hasVideo ? 190 : 52)
                .cornerRadius(8)
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 4) {
                    ForEach(list) { k in
                        let end = m.segEnd(k.time, list.map { $0.time })
                        Button { m.jump(k.time, stay: true) } label: {
                            HStack(alignment: .top, spacing: 10) {
                                Image(systemName: "bookmark.fill").foregroundColor(k.obj != nil ? .purple : .orange).frame(width: 18)
                                Text(vrClock(k.time)).font(.system(size: 12, design: .monospaced)).foregroundColor(.accentColor).frame(width: 58, alignment: .leading)
                                Text(k.text).font(.system(size: 13)).foregroundColor(.primary).multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                                Spacer(minLength: 0)
                            }
                            .padding(.vertical, 3).padding(.horizontal, 6)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .vrStage(m, mt, from: k.time, to: end)
                    }
                    if list.isEmpty {
                        Text(T("У этого файла нет закладок. Они ставятся кнопками «Разобрать новое» и «Разобрать библиотеку» в каталоге.")).foregroundColor(.secondary).padding(8)
                    }
                }
                .padding(6)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity).mZone()
        }
    }
}
