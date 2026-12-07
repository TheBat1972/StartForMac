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
        guard let sel = selection, let c = clip(sel), c.kind == .video || c.kind == .audio, c.hasAudio else {
            message = T("Выберите клип со звуком"); return
        }
        if c.isRev { message = T("В развёрнутом клипе паузы не убираются"); return }
        if selLocked() { return }
        let defs = UserDefaults.standard
        let thr = defs.object(forKey: "montageSilDB") as? Double ?? -35
        let minP = defs.object(forKey: "montageSilMin") as? Double ?? 0.5
        let pad = defs.object(forKey: "montageSilPad") as? Double ?? 0.1

        let alert = NSAlert()
        alert.messageText = T("Убрать паузы")
        alert.informativeText = T("Тишина в звуке клипа будет вырезана, а остальное сдвинется вплотную.")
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

        let path = c.path, lo = c.inPoint, hi = c.outPoint, id = c.id
        busyText = T("Ищу паузы…")
        busyCancellable = true      // «Отмена»: найденное отбрасывается
        let tok = busyEpoch
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let found = MSilence.detect(path: path, from: lo, to: hi, db: db, minLen: minLen)
            DispatchQueue.main.async {
                guard let self = self, tok == self.busyEpoch else { return }
                self.busyText = nil
                self.busyProgress = nil
                guard let found = found else { self.message = T("Не удалось найти паузы"); return }
                self.applySilence(id, found, padding: padding)
            }
        }
    }

    /// Вырезать найденную тишину (секунды файла, от входа клипа). Все клипы связки режутся одинаково
    func applySilence(_ id: UUID, _ found: [(Double, Double)], padding: Double) {
        guard let c = clip(id) else { return }
        // отрезки на столе, которые убираем
        var cuts: [(Double, Double)] = []
        for (s, e) in found {
            let a = c.start + s / c.speed + padding, b = c.start + e / c.speed - padding
            if b - a > 0.05 { cuts.append((max(a, c.start), min(b, c.end))) }
        }
        cuts = cuts.filter { $0.1 - $0.0 > 0.05 }.sorted { $0.0 < $1.0 }
        guard !cuts.isEmpty else { message = T("Пауз для удаления не найдено"); return }
        // оставляем: дополнение к вырезанному
        var keeps: [(Double, Double)] = []
        var cur = c.start
        for (a, b) in cuts { if a - cur > 0.02 { keeps.append((cur, a)) }; cur = b }
        if c.end - cur > 0.02 { keeps.append((cur, c.end)) }
        guard !keeps.isEmpty else { message = T("Весь клип — тишина, ничего не сделано"); return }
        let removed = cuts.reduce(0) { $0 + ($1.1 - $1.0) }
        func shift(_ t: Double) -> Double {             // новое время точки стола после вырезания
            var d = 0.0
            for (a, b) in cuts { if t >= b { d += b - a } else if t > a { d += t - a } }
            return t - d
        }
        let members = expandedSelection()
        if members.contains(where: { isLocked($0) }) { warnLocked(); return }
        checkpoint()
        let ids = Set(members.map { $0.id })
        let linkIDs = keeps.map { _ in UUID() }
        var made: [MClip] = []
        for m in members {
            for (n, k) in keeps.enumerated() {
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
                if keeps.count > 1 { p.linkID = members.count > 1 ? linkIDs[n] : nil }
                if n > 0 { p.fadeIn = 0; p.transition = .none }
                if n < keeps.count - 1 { p.fadeOut = 0 }
                made.append(p)
            }
        }
        let tracksEnd = Dictionary(members.map { ($0.track, $0.end) }, uniquingKeysWith: max)
        project.clips.removeAll { ids.contains($0.id) }
        for i in project.clips.indices {
            if let e = tracksEnd[project.clips[i].track], project.clips[i].start >= e - 0.001 {
                project.clips[i].start = max(0, project.clips[i].start - removed)
            }
        }
        project.clips.append(contentsOf: made)
        selection = made.first?.id
        extra.removeAll()
        message = String(format: T("Вырезано пауз: %d, убрано %.1f с"), cuts.count, removed)
    }
}
