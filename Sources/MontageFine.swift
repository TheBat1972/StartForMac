import Foundation

/// Точная подгонка кусков: сдвиг содержимого (slip), сдвиг клипа между соседями (slide), перемещение стыка (rolling).
/// Все три работают от снимка проекта на начало перетаскивания (dragBase), поэтому повторные шаги не накапливают ошибку.
extension MontageModel {
    private func fineMembers(_ id: UUID) -> [MClip] {
        expandedSelection().filter { ($0.kind == .video || $0.kind == .audio) && !isLocked($0) }
            .sorted { $0.id == id && $1.id != id }
    }

    /// Slip: клип стоит на месте и не меняет длину, меняется только то, какой кусок файла в нём виден. d — сдвиг в секундах стола
    func slip(_ id: UUID, by d: Double) {
        guard let base = dragBase else { return }
        project.clips = base.clips
        let members = fineMembers(id)
        guard !members.isEmpty else { return }
        // общий предел: ни у кого вход не уходит ниже нуля, а выход — за конец файла
        var lo = -Double.greatestFiniteMagnitude, hi = Double.greatestFiniteMagnitude
        for c in members {
            lo = max(lo, -c.inPoint / c.speed)
            if c.srcDuration > 0 { hi = min(hi, (c.srcDuration - c.outPoint) / c.speed) }
        }
        let dd = min(max(d, lo), hi)
        for c in members {
            guard let i = project.clips.firstIndex(where: { $0.id == c.id }) else { continue }
            project.clips[i].inPoint = c.inPoint + dd * c.speed
            project.clips[i].outPoint = c.outPoint + dd * c.speed
        }
    }

    /// Slide: клип со стыками сдвигается по дорожке, а соседи слева и справа подстраиваются (один короче, другой длиннее)
    /// так, что общая длина и всё остальное на дорожке не меняются. Без соседей с обеих сторон возвращает false
    @discardableResult
    func slide(_ id: UUID, by d: Double) -> Bool {
        guard let base = dragBase else { return false }
        project.clips = base.clips
        let members = fineMembers(id)
        guard !members.isEmpty else { return false }
        var plan: [(MClip, MClip, MClip, Double, Double)] = []     // клип, левый сосед, правый сосед, нахлёст слева и справа (переходы)
        var lo = -Double.greatestFiniteMagnitude, hi = Double.greatestFiniteMagnitude
        for c in members {
            guard let (p, ovL) = junction(c, left: true, in: base.clips), let (n, ovR) = junction(c, left: false, in: base.clips) else { return false }
            plan.append((c, p, n, ovL, ovR))
            lo = max(lo, (p.start + 0.1 - ovL) - c.start)
            hi = min(hi, n.end - 0.1 - c.end + ovR)
            if n.kind == .video || n.kind == .audio { lo = max(lo, -(n.inPoint / n.speed)) }
            if (p.kind == .video || p.kind == .audio), p.srcDuration > 0 { hi = min(hi, (p.srcDuration - p.outPoint) / p.speed) }
        }
        guard lo <= hi else { return false }
        let dd = min(max(d, lo), hi)
        for (c, p, n, ovL, ovR) in plan {
            if let i = project.clips.firstIndex(where: { $0.id == c.id }) { project.clips[i].start = c.start + dd }
            if ovL > 0 || ovR > 0 { trimIgnore = [c.id, p.id, n.id] }
            trimRight(p.id, to: c.start + dd + ovL)
            trimLeft(n.id, to: c.end + dd - ovR)
            trimIgnore = []
        }
        return true
    }

    /// Rolling: стык двух соседних клипов сдвигается — один становится короче, другой длиннее, место на дорожке остаётся тем же.
    /// left — тянут левый край клипа id (стык с его левым соседом), иначе правый
    func roll(_ id: UUID, left: Bool, to t: Double) {
        guard let base = dragBase else { return }
        project.clips = base.clips
        let members = fineMembers(id)
        for c in members {
            guard let (n, ov) = junction(c, left: left, in: base.clips) else { continue }
            let edge = left ? c.start : c.end
            let target = t + (edge - (members.first.map { left ? $0.start : $0.end } ?? edge))   // связанные идут на то же смещение
            if ov > 0 {
                // переход: стык двигается вместе с нахлёстом, нахлёст остаётся тем же
                trimIgnore = [n.id]
                if left {
                    trimLeft(c.id, to: target)
                    trimRight(n.id, to: (clip(c.id)?.start ?? target) + ov)
                    trimLeft(c.id, to: (clip(n.id)?.end ?? target + ov) - ov)
                } else {
                    trimRight(c.id, to: target)
                    trimLeft(n.id, to: (clip(c.id)?.end ?? target) - ov)
                    trimRight(c.id, to: (clip(n.id)?.start ?? target - ov) + ov)
                }
                trimIgnore = []
                continue
            }
            if left {
                if target < c.start {
                    trimRight(n.id, to: target)
                    trimLeft(c.id, to: clip(n.id)?.end ?? target)
                    trimRight(n.id, to: clip(c.id)?.start ?? target)
                } else {
                    trimLeft(c.id, to: target)
                    trimRight(n.id, to: clip(c.id)?.start ?? target)
                    trimLeft(c.id, to: clip(n.id)?.end ?? target)
                }
            } else {
                if target > c.end {
                    trimLeft(n.id, to: target)
                    trimRight(c.id, to: clip(n.id)?.start ?? target)
                    trimLeft(n.id, to: clip(c.id)?.end ?? target)
                } else {
                    trimRight(c.id, to: target)
                    trimLeft(n.id, to: clip(c.id)?.end ?? target)
                    trimRight(c.id, to: clip(n.id)?.start ?? target)
                }
            }
        }
    }

    /// Сосед у стыка: вплотную или с нахлёстом перехода (тогда ov — на сколько клипы заезжают друг на друга, и стык двигают вместе с нахлёстом)
    func junction(_ c: MClip, left: Bool, in clips: [MClip]) -> (MClip, Double)? {
        if let a = clips.first(where: { $0.track == c.track && $0.id != c.id && abs(left ? $0.end - c.start : $0.start - c.end) < 0.02 }) { return (a, 0) }
        guard c.isVisual else { return nil }
        if left {
            guard c.transition != .none else { return nil }
            if let p = clips.filter({ $0.track == c.track && $0.id != c.id && $0.isVisual && $0.start < c.start - 0.001 && $0.end > c.start + 0.02 && $0.end < c.end })
                .max(by: { $0.start < $1.start }) { return (p, p.end - c.start) }
        } else if let n = clips.filter({ $0.track == c.track && $0.id != c.id && $0.isVisual && $0.transition != .none && $0.start > c.start + 0.001 && $0.start < c.end - 0.02 && $0.end > c.end })
            .min(by: { $0.start < $1.start }) { return (n, c.end - n.start) }
        return nil
    }

    /// Есть ли у клипа сосед у стыка (чтобы знать, можно ли тянуть стык)
    func hasNeighbor(_ id: UUID, left: Bool) -> Bool {
        guard let c = clip(id) else { return false }
        return junction(c, left: left, in: project.clips) != nil
    }
}
