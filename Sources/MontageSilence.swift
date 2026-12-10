import Foundation
import AppKit

/// Удаление пауз: ищем тишину в звуке выбранного клипа (silencedetect) и вырезаем её, а оставшееся сдвигаем вплотную
enum MSilence {
    /// Тишина в файле на отрезке [from, to] (секунды файла). Блокирует поток — вызывать не из главного
    static func detect(path: String, from: Double, to: Double, db: Double, minLen: Double) -> [(Double, Double)]? {
        guard to - from > 0.1, let t = ToolsManager.shared.tools else { return nil }
        let p = Process()
        p.executableURL = t.ffmpeg
        p.arguments = ["-hide_banner", "-nostats", "-ss", String(format: "%.3f", from), "-t", String(format: "%.3f", to - from), "-i", path,
                       "-vn", "-af", String(format: "silencedetect=noise=%.1fdB:d=%.3f", db, minLen), "-f", "null", "-"]
        let err = Pipe()
        p.standardError = err
        p.standardOutput = FileHandle.nullDevice
        p.standardInput = FileHandle.nullDevice
        do { try p.run() } catch { return nil }
        let data = err.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        let text = String(decoding: data, as: UTF8.self)
        var out: [(Double, Double)] = []
        var open: Double?
        let len = to - from
        for line in text.split(whereSeparator: \.isNewline) {
            if let r = line.range(of: "silence_start: ") {
                open = Double(line[r.upperBound...].split(separator: " ").first ?? "")
            } else if let r = line.range(of: "silence_end: "), let s = open {
                if let e = Double(line[r.upperBound...].split(separator: " ").first ?? "") { out.append((max(0, s), min(len, e))) }
                open = nil
            }
        }
        if let s = open { out.append((max(0, s), len)) }      // тишина до самого конца
        return out
    }
}

extension MontageModel {
    /// Диалог настроек и запуск. Режет выбранный клип вместе со связанными (картинка + звук)
    func removeSilence() {
        // каждый выбранный клип со звуком — вместе со связанными с ним (картинка и её звук) — обрабатывается отдельно, по своей тишине
        var units: [(rep: MClip, members: [MClip])] = []
        var seen = Set<UUID>()
        for c in selectedClips.sorted(by: { $0.start < $1.start }) where !seen.contains(c.id) {
            let ids = linkedClosure([c.id], in: project)
            let mem = project.clips.filter { ids.contains($0.id) }
            seen.formUnion(ids)
            guard let r = mem.first(where: { $0.kind == .audio && $0.hasAudio }) ?? mem.first(where: { $0.kind == .video && $0.hasAudio }) else { continue }
            units.append((r, mem))
        }
        guard !units.isEmpty else { message = T("Выберите клип со звуком"); return }
        if units.contains(where: { $0.rep.isRev }) { message = T("В развёрнутом клипе паузы не убираются"); return }
        if selLocked() { return }
        let defs = UserDefaults.standard
        let thr = defs.object(forKey: "montageSilDB") as? Double ?? -35
        let minP = defs.object(forKey: "montageSilMin") as? Double ?? 0.5
        let pad = defs.object(forKey: "montageSilPad") as? Double ?? 0.1

        let alert = NSAlert()
        alert.messageText = T("Убрать паузы")
        alert.informativeText = snap ? T("Тишина в звуке выбранных клипов будет вырезана, а остальное сдвинется вплотную.")
                                     : T("Тишина в звуке выбранных клипов будет вырезана; прилипание выключено — на её месте останутся промежутки.")
        let box = NSView(frame: NSRect(x: 0, y: 0, width: 330, height: 92))
        func field(_ y: CGFloat, _ title: String, _ v: Double) -> NSTextField {
            let l = NSTextField(labelWithString: title)
            l.frame = NSRect(x: 0, y: y + 2, width: 220, height: 20)
            let f = NSTextField(string: String(v))
            f.frame = NSRect(x: 230, y: y, width: 90, height: 24)
            f.alignment = .right
            box.addSubview(l); box.addSubview(f)
            return f
        }
        let fDB = field(64, T("Тише, дБ (порог тишины)"), thr)
        let fMin = field(34, T("Пауза не короче, с"), minP)
        let fPad = field(4, T("Запас с каждой стороны, с"), pad)
        alert.accessoryView = box
        alert.addButton(withTitle: T("Убрать"))
        alert.addButton(withTitle: T("Отмена"))
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        func num(_ f: NSTextField, _ d: Double) -> Double { Double(f.stringValue.replacingOccurrences(of: ",", with: ".")) ?? d }
        let db = min(-5, max(-80, num(fDB, thr)))
        let minLen = min(5, max(0.1, num(fMin, minP)))
        let padding = min(1, max(0, num(fPad, pad)))
        defs.set(db, forKey: "montageSilDB"); defs.set(minLen, forKey: "montageSilMin"); defs.set(padding, forKey: "montageSilPad")

        let jobs = units.map { (id: $0.rep.id, members: Set($0.members.map { $0.id }), path: $0.rep.path, lo: $0.rep.inPoint, hi: $0.rep.outPoint) }
        busyText = T("Ищу паузы…")
        busyCancellable = true      // «Отмена»: найденное отбрасывается
        let tok = busyEpoch
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            var results: [(id: UUID, members: Set<UUID>, found: [(Double, Double)]?)] = []
            for (n, j) in jobs.enumerated() {
                DispatchQueue.main.async { if tok == self?.busyEpoch { self?.busyProgress = Double(n) / Double(jobs.count) } }
                results.append((j.id, j.members, MSilence.detect(path: j.path, from: j.lo, to: j.hi, db: db, minLen: minLen)))
            }
            DispatchQueue.main.async {
                guard let self = self, tok == self.busyEpoch else { return }
                self.busyText = nil
                self.busyProgress = nil
                if results.allSatisfy({ $0.found == nil }) { self.message = T("Не удалось найти паузы"); return }
                // справа налево: вырезание в правом клипе сдвигает только то, что правее него, — места левых клипов не меняются
                self.checkpoint()
                var cutsN = 0, removedT = 0.0, made: [UUID] = []
                for r in results.sorted(by: { (self.clip($0.id)?.start ?? 0) > (self.clip($1.id)?.start ?? 0) }) {
                    guard let f = r.found, let res = self.applySilence(r.id, members: r.members, f, padding: padding) else { continue }
                    cutsN += res.cuts; removedT += res.removed; made += res.made
                }
                guard cutsN > 0 else { self.dropCheckpoint(); self.message = T("Пауз для удаления не найдено"); return }
                self.selection = made.first
                self.extra = Set(made.dropFirst())
                self.message = String(format: T("Вырезано пауз: %d, убрано %.1f с"), cutsN, removedT)
            }
        }
    }

    /// Для помощника ИИ: тишина в одном клипе (со связанными), с точкой отмены и итогом
    func applySilence(_ id: UUID, _ found: [(Double, Double)], padding: Double) {
        guard clip(id) != nil else { return }
        checkpoint()
        guard let r = applySilence(id, members: linkedClosure([id], in: project), found, padding: padding) else {
            dropCheckpoint(); if message == nil { message = T("Пауз для удаления не найдено") }; return
        }
        selection = r.made.first
        extra = Set(r.made.dropFirst())
        message = String(format: T("Вырезано пауз: %d, убрано %.1f с"), r.cuts, r.removed)
    }

    /// Вырезать найденную тишину (секунды файла, от входа клипа) в одном клипе со связанными с ним (members режутся одинаково).
    /// С прилипанием куски собираются вплотную, а правее них на их дорожках всё сдвигается влево на вырезанное (вместе со своими
    /// связанными); без прилипания вырезанное остаётся пустым местом, остальное не двигается. nil — вырезать нечего или замок
    @discardableResult
    func applySilence(_ id: UUID, members ids0: Set<UUID>, _ found: [(Double, Double)], padding: Double) -> (cuts: Int, removed: Double, made: [UUID])? {
        guard let c = clip(id) else { return nil }
        // отрезки на столе, которые убираем
        var cuts: [(Double, Double)] = []
        for (s, e) in found {
            let a = c.start + s / c.speed + padding, b = c.start + e / c.speed - padding
            if b - a > 0.05 { cuts.append((max(a, c.start), min(b, c.end))) }
        }
        cuts = cuts.filter { $0.1 - $0.0 > 0.05 }.sorted { $0.0 < $1.0 }
        guard !cuts.isEmpty else { return nil }
        let members = project.clips.filter { ids0.contains($0.id) }
        if members.contains(where: { isLocked($0) }) { warnLocked(); return nil }
        let removed = cuts.reduce(0) { $0 + ($1.1 - $1.0) }
        let close = snap                                // с прилипанием всё собирается вплотную; без него вырезанное остаётся пустым местом
        func shift(_ t: Double) -> Double {             // новое время точки стола после вырезания
            guard close else { return t }
            var d = 0.0
            for (a, b) in cuts { if t >= b { d += b - a } else if t > a { d += t - a } }
            return t - d
        }
        let ids = Set(members.map { $0.id })
        var made: [MClip] = []
        var keepLinks: [Int: UUID] = [:]
        for m in members {
            // что остаётся от этого клипа: его отрезок стола без вырезанного
            var keeps: [(Double, Double)] = []
            var cur = m.start
            for (a, b) in cuts where b > m.start && a < m.end {
                if a - cur > 0.02 { keeps.append((cur, a)) }
                cur = max(cur, b)
            }
            if m.end - cur > 0.02 { keeps.append((cur, m.end)) }
            for k in keeps {
                var p = m
                p.id = UUID()
                let o0 = (k.0 - m.start) * m.speed, o1 = (k.1 - m.start) * m.speed
                if m.kind == .image || m.kind == .title {
                    p.inPoint = m.inPoint; p.outPoint = o1 - o0
                } else {
                    p.inPoint = m.inPoint + o0
                    p.outPoint = m.inPoint + o1
                }
                p.start = shift(k.0)
                // куски одного места связаны между собой (картинка и её звук), как был связан клип
                if members.count > 1 {
                    let key = Int((k.0 * 1000).rounded())
                    if keepLinks[key] == nil { keepLinks[key] = UUID() }
                    p.linkID = keepLinks[key]
                } else { p.linkID = nil }
                if k.0 > m.start + 0.001 { p.fadeIn = 0; p.transition = .none }
                if k.1 < m.end - 0.001 { p.fadeOut = 0 }
                made.append(p)
            }
        }
        guard !made.isEmpty else { message = T("Весь клип — тишина, ничего не сделано"); return nil }
        // правее клипа на его дорожках — влево на вырезанное, вместе со связанными (не дальше начала)
        let unitEnd = members.map { $0.end }.max() ?? c.end
        let tracks = Set(members.map { $0.track })
        let right = Set(project.clips.filter { !ids.contains($0.id) && tracks.contains($0.track) && $0.start >= unitEnd - 0.001 }.map { $0.id })
        let tail = close ? linkedClosure(right, in: project).subtracting(ids) : []
        if project.clips.contains(where: { tail.contains($0.id) && trackLocked($0.track) }) { warnLocked(); return nil }
        var p = project
        p.clips.removeAll { ids.contains($0.id) }
        for k in p.clips.indices where tail.contains(p.clips[k].id) { p.clips[k].start = max(0, p.clips[k].start - removed) }
        p.clips.append(contentsOf: made)
        project = p
        return (cuts.count, removed, made.map { $0.id })
    }
}
