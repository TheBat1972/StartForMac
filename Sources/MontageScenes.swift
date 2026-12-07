import Foundation
import AppKit

/// Нарезка по сменам плана: ищем резкие смены кадра (select=scene) и режем клип в этих местах
enum MScenes {
    /// Время смен плана в файле на отрезке [from, to] (секунды файла). Блокирует поток — вызывать не из главного
    static func detect(path: String, from: Double, to: Double, threshold: Double) -> [Double]? {
        guard to - from > 0.2, let t = ToolsManager.shared.tools else { return nil }
        let p = Process()
        p.executableURL = t.ffmpeg
        p.arguments = ["-hide_banner", "-nostats", "-ss", String(format: "%.3f", from), "-t", String(format: "%.3f", to - from), "-i", path,
                       "-an", "-sn", "-vf", String(format: "scale=320:-2:flags=fast_bilinear,select='gt(scene,%.3f)',showinfo", threshold), "-f", "null", "-"]
        let err = Pipe()
        p.standardError = err
        p.standardOutput = FileHandle.nullDevice
        p.standardInput = FileHandle.nullDevice
        do { try p.run() } catch { return nil }
        let data = err.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        guard p.terminationStatus == 0 else { return nil }
        var out: [Double] = []
        for line in String(decoding: data, as: UTF8.self).split(whereSeparator: \.isNewline) where line.contains("showinfo") {
            guard let r = line.range(of: "pts_time:") else { continue }
            if let v = Double(line[r.upperBound...].split(separator: " ").first ?? "") { out.append(from + v) }
        }
        return out.sorted()
    }
}

extension MontageModel {
    /// Диалог (чувствительность и самый короткий план) и запуск. Режет выбранные видеоклипы вместе со связанным звуком
    func splitByScenes() {
        let vids = selectedClips.filter { $0.kind == .video && $0.freeze != true }
        guard !vids.isEmpty else { message = T("Выберите видеоклип"); return }
        if selLocked() { return }
        let defs = UserDefaults.standard
        let lvl = defs.object(forKey: "montageSceneLevel") as? Int ?? 1
        let minP = defs.object(forKey: "montageSceneMin") as? Double ?? 0.5

        let alert = NSAlert()
        alert.messageText = T("Нарезка по сменам плана")
        alert.informativeText = T("Программа найдёт места, где кадр резко меняется, и разрежет клип там.")
        let box = NSView(frame: NSRect(x: 0, y: 0, width: 330, height: 62))
        let l1 = NSTextField(labelWithString: T("Чувствительность"))
        l1.frame = NSRect(x: 0, y: 36, width: 160, height: 20)
        let pop = NSPopUpButton(frame: NSRect(x: 170, y: 32, width: 160, height: 26), pullsDown: false)
        pop.addItems(withTitles: [T("Высокая (находит больше)"), T("Средняя"), T("Низкая (только явные)")])
        pop.selectItem(at: min(2, max(0, lvl)))
        let l2 = NSTextField(labelWithString: T("План не короче, с"))
        l2.frame = NSRect(x: 0, y: 6, width: 220, height: 20)
        let f2 = NSTextField(string: String(minP))
        f2.frame = NSRect(x: 240, y: 3, width: 90, height: 24)
        f2.alignment = .right
        [l1, pop, l2, f2].forEach { box.addSubview($0) }
        alert.accessoryView = box
        alert.addButton(withTitle: T("Разрезать"))
        alert.addButton(withTitle: T("Отмена"))
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        let level = pop.indexOfSelectedItem
        let minLen = min(30, max(0.1, Double(f2.stringValue.replacingOccurrences(of: ",", with: ".")) ?? minP))
        defs.set(level, forKey: "montageSceneLevel"); defs.set(minLen, forKey: "montageSceneMin")
        let threshold = [0.15, 0.3, 0.45][level]

        let jobs = vids.map { (id: $0.id, path: $0.path, lo: $0.inPoint, hi: $0.outPoint) }
        busyText = T("Ищу смены плана…")
        busyProgress = 0
        busyCancellable = true      // «Отмена»: найденное отбрасывается
        let tok = busyEpoch
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            var found: [UUID: [Double]] = [:]
            var failed = false
            for (n, j) in jobs.enumerated() {
                if DispatchQueue.main.sync(execute: { self?.busyEpoch != tok }) { return }
                if let f = MScenes.detect(path: j.path, from: j.lo, to: j.hi, threshold: threshold) { found[j.id] = f } else { failed = true }
                let done = Double(n + 1) / Double(jobs.count)
                DispatchQueue.main.async { self?.busyProgress = done }
            }
            DispatchQueue.main.async {
                guard let self = self, tok == self.busyEpoch else { return }
                self.busyText = nil
                self.busyProgress = nil
                if found.isEmpty && failed { self.message = T("Не удалось найти смены плана"); return }
                self.applyScenes(found, minLen: minLen)
            }
        }
    }

    /// Разрезать клипы в найденных местах (секунды файла). Связанные клипы режутся так же; на отмену — один шаг
    func applyScenes(_ found: [UUID: [Double]], minLen: Double) {
        let oldSel = selectedIDs
        let oldHead = playhead
        let base = undoStack.count
        var cutsTotal = 0
        var plan: [(UUID, [Double])] = []
        for (id, srcTimes) in found {
            guard let c = clip(id) else { continue }
            var ts = srcTimes.map { c.isRev ? c.start + (c.outPoint - $0) / c.speed : c.start + ($0 - c.inPoint) / c.speed }
                .filter { $0 > c.start + 0.05 && $0 < c.end - 0.05 }.sorted()
            var kept: [Double] = []
            var last = c.start
            for t in ts where t - last >= minLen { kept.append(t); last = t }
            if let l = kept.last, c.end - l < minLen { kept.removeLast() }
            ts = kept
            if !ts.isEmpty { plan.append((id, ts)) }
        }
        guard !plan.isEmpty else { message = T("Смен плана не найдено"); return }
        if expandedSelection().contains(where: { isLocked($0) }) { warnLocked(); return }
        checkpoint()
        var pieces: [UUID] = []
        for (id, ts) in plan {
            selection = id; extra = []
            pieces.append(id)
            for t in ts {
                playhead = t
                split()
                cutsTotal += 1
                if let s = selection { pieces.append(s) }
            }
        }
        if undoStack.count > base + 1 { undoStack.removeLast(undoStack.count - base - 1) }
        playhead = oldHead
        selection = pieces.first
        extra = Set(pieces.dropFirst())
        _ = oldSel
        message = String(format: T("Разрезано в %d местах"), cutsTotal)
    }
}
