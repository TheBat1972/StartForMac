import Foundation

// MARK: Единые законы перемещения клипов на столе «Монтажа»
//
// Свойства клипа, от которых зависит всё остальное:
//  • связь — связанные клипы неразрывны: едут вместе, преграда любого из них останавливает всех;
//  • прилипание — клип, стоящий справа вплотную к другому (или заехавший на него переходом), прилип к нему; при включённом прилипании
//    он едет за ним влево, а упёршись сам в преграду — отрывается (тот, к кому он прилип, едет дальше);
//  • замок — клип на закрытой дорожке не двигается; для остальных это преграда, а толкание в него отменяет действие;
//  • переход — клип с переходом может заехать на левого соседа на длину перехода; упираясь в соседа, он заезжает на него.
//
// Законы:
//  • влево — двигаемое (вместе со связанными) едет до первой преграды любого из них; с прилипанием за ним едет прилипшее справа,
//    каждая цепочка — до своей преграды;
//  • вправо — едет сколько нужно и толкает то, во что упирается (со связанными), порядок клипов на дорожке не меняется,
//    промежутки собираются;
//  • вставка — в начало или в конец клипа, к которому ближе указатель (мышь или маркер); дальше — «вправо»;
//  • удаление с прилипанием — прилипшее к удалённому едет «влево».

extension MontageModel {
    /// Зазор, при котором клип справа ещё считается прилипшим (вплотную)
    static let attachGap = 0.05

    /// Клипы вместе со всеми связанными с ними
    func linkedClosure(_ ids: Set<UUID>, in p: MProject) -> Set<UUID> {
        let links = Set(p.clips.filter { ids.contains($0.id) }.compactMap { $0.linkID })
        var out = ids
        if links.isEmpty { return out }
        for c in p.clips where c.linkID != nil && links.contains(c.linkID!) { out.insert(c.id) }
        return out
    }

    /// На сколько клип m может заехать на левого соседа l: на длину своего перехода; уже бывший больший нахлёст сохраняется
    func transitionRoom(_ m: MClip, over l: MClip, ov0: Double = 0, in p: MProject) -> Double {
        guard let td = transitionLength(of: m, in: p), m.isVisual == l.isVisual, l.kind != .title else { return max(0, ov0) }
        let d = min(3.0, td, l.duration - 0.1, m.duration / 2)
        return max(d >= 0.1 ? d : 0, ov0)
    }

    /// Длина перехода, с которой клип может заехать на левого соседа: у видео и картинки — свой переход;
    /// у звука, связанного с видео или картинкой с переходом, — тот же переход: звук не мешает переходу, а заходит на соседний звук
    /// и смешивается с ним; nil — заезжать нельзя
    func transitionLength(of m: MClip, in p: MProject) -> Double? {
        if m.isVisual { return m.kind != .title && m.transition != .none ? (m.transitionDur ?? 0.6) : nil }
        guard m.kind == .audio, let l = m.linkID else { return nil }
        let ds = p.clips.filter { $0.linkID == l && $0.id != m.id && $0.isVisual && $0.kind != .title && $0.transition != .none }.map { $0.transitionDur ?? 0.6 }
        return ds.max()
    }

    /// Самый большой сдвиг влево (≤ 0), на который клип m может уехать до преграды на своей дорожке.
    /// ex — не преграды (едут вместе с ним); pre — положения до действия: кто левее, решает порядок до действия, а не нынешний
    func leftRoom(_ m: MClip, in p: MProject, except ex: Set<UUID>, pre: [UUID: MClip] = [:]) -> Double {
        if trackLocked(m.track) { return 0 }
        var lim = -m.start
        for l in p.clips where l.id != m.id && !ex.contains(l.id) && l.track == m.track {
            let ls = pre[l.id]?.start ?? l.start
            guard ls < m.start - 0.001 else { continue }
            var ov0 = 0.0
            if let pl = pre[l.id], let pm = pre[m.id] { ov0 = max(0, pl.end - pm.start) }
            lim = max(lim, l.end - transitionRoom(m, over: l, ov0: ov0, in: p) - m.start)
        }
        return min(0, lim)
    }

    /// Прилипание влево. pullers — уже сдвинутые клипы (тянут за собой), gone — удалённые (прилипшее к ним едет до своей преграды),
    /// extra — прилипшие по ходу перетаскивания (клип → к кому и с каким нахлёстом), fixed — не двигаются.
    /// pre — положения до действия: по ним видно, кто к кому прилип. Каждая цепочка едет до своей преграды и там отрывается;
    /// связанные с ней едут вместе с ней (преграда любого из них останавливает всех); клип на закрытой дорожке не едет
    func pullLeft(_ p: inout MProject, pre: [UUID: MClip], pullers: Set<UUID>, gone: [MClip] = [],
                  extra: [UUID: (UUID, Double)] = [:], fixed: Set<UUID>) {
        let goneIDs = Set(gone.map { $0.id })
        var pulled = Set<UUID>()
        func cur(_ id: UUID) -> MClip? { p.clips.first { $0.id == id } }
        for _ in 0..<40 {
            var changed = false
            var want: [UUID: Double] = [:]          // клип → новое начало, которого требует прилипание (тянет тот, кто пускает меньше)
            func need(_ id: UUID, _ w: Double) {
                if fixed.contains(id) || pullers.contains(id) || goneIDs.contains(id) { return }
                want[id] = max(want[id] ?? -Double.infinity, w)
            }
            let src: [MClip] = pullers.union(pulled).compactMap { pre[$0] } + gone
            for m in src {
                let newEnd = goneIDs.contains(m.id) ? -Double.infinity : (cur(m.id)?.end ?? m.end)
                for q in pre.values where q.track == m.track && q.id != m.id && q.start > m.start + 0.001 && q.start <= m.end + Self.attachGap {
                    need(q.id, newEnd - (m.end - q.start))
                }
            }
            for (q, v) in extra {
                let (mid, ov) = v
                guard pullers.contains(mid) || pulled.contains(mid), let mc = cur(mid) else { continue }
                need(q, mc.end - ov)
            }
            var seen = Set<UUID>()
            for q in want.keys where !seen.contains(q) {
                let u = linkedClosure([q], in: p)
                seen.formUnion(u)
                if u.contains(where: { fixed.contains($0) || pullers.contains($0) }) { continue }
                let cs = p.clips.filter { u.contains($0.id) }
                if cs.contains(where: { trackLocked($0.track) }) { continue }
                var s = -Double.infinity
                for c in cs { if let w = want[c.id], let b = pre[c.id] { s = max(s, w - b.start) } }
                for c in cs {
                    guard let b = pre[c.id] else { s = max(s, 0); continue }
                    var bc = c; bc.start = b.start
                    s = max(s, leftRoom(bc, in: p, except: u, pre: pre))
                }
                s = min(0, s)
                for k in p.clips.indices where u.contains(p.clips[k].id) {
                    guard let b = pre[p.clips[k].id] else { continue }
                    let ns = max(0, b.start + s)
                    if abs(p.clips[k].start - ns) > 0.0005 { p.clips[k].start = ns; changed = true }
                }
                if s < -0.0005 { pulled.formUnion(u) } else { pulled.subtract(u) }
            }
            if !changed { break }
        }
    }

    /// Вставленные клипы уже лежат в проекте: всё, во что они упираются, раздвигается вправо (со связанными);
    /// с прилипанием клип с переходом заезжает на левого соседа, а прилипшее к вставке едет за ним.
    /// false — мешает замок: проект не меняется
    func settleInserted(_ made: Set<UUID>, before: MProject) -> Bool {
        var p = project
        var behind: [UUID: Double] = [:]
        // клип, начало которого левее места вставки, а конец правее (стык с переходом), — правее вставки: его раздвигают
        for x in p.clips where made.contains(x.id) {
            for q in p.clips where !made.contains(q.id) && q.track == x.track && q.start < x.start - 0.001 && q.end > x.start + 0.001 {
                behind[q.id] = max(behind[q.id] ?? -Double.infinity, x.start)
            }
        }
        guard resolvePush(&p, anchors: made, base: before, behind: behind) else { return false }
        if snap { retractTransitions(&p, made) }
        project = p
        return true
    }

    /// Вставка с переходом, стоящая вплотную к левому соседу, заезжает на него на длину перехода (вся вставка разом, не дальше преград);
    /// прилипшее к вставке справа едет за ней
    func retractTransitions(_ p: inout MProject, _ made: Set<UUID>) {
        let unit = linkedClosure(made, in: p)
        let cands = p.clips.filter { made.contains($0.id) && $0.isVisual && $0.kind != .title && $0.transition != .none }.sorted { $0.start < $1.start }
        for c in cands {
            guard let l = p.clips.filter({ !unit.contains($0.id) && $0.track == c.track && $0.isVisual && $0.start < c.start - 0.001 && abs($0.end - c.start) < Self.attachGap })
                .max(by: { $0.start < $1.start }) else { continue }
            var s = (l.end - transitionRoom(c, over: l, in: p)) - c.start
            guard s < -0.0005 else { continue }
            var pre: [UUID: MClip] = [:]
            for q in p.clips { pre[q.id] = q }
            for m in p.clips where unit.contains(m.id) { s = max(s, leftRoom(m, in: p, except: unit, pre: pre)) }
            guard s < -0.0005 else { return }
            for k in p.clips.indices where unit.contains(p.clips[k].id) { p.clips[k].start = max(0, p.clips[k].start + s) }
            pullLeft(&p, pre: pre, pullers: unit, fixed: unit)
            return
        }
    }

    /// Сдвиг клипа (со связанными) по общим законам: влево — до преграды любого из них, прилипшее едет следом;
    /// вправо — толкает то, во что упирается. false — мешает замок (ничего не меняется)
    @discardableResult
    func moveUnit(_ id: UUID, by d: Double) -> Bool {
        var p = project
        let before = project
        let unit = linkedClosure([id], in: p)
        if p.clips.contains(where: { unit.contains($0.id) && trackLocked($0.track) }) { return false }
        var pre: [UUID: MClip] = [:]
        for q in p.clips { pre[q.id] = q }
        var s = d
        if s < 0 {
            for m in p.clips where unit.contains(m.id) { s = max(s, leftRoom(m, in: p, except: unit, pre: pre)) }
            guard s < -0.0005 else { return true }
            for k in p.clips.indices where unit.contains(p.clips[k].id) { p.clips[k].start = max(0, p.clips[k].start + s) }
            if snap { pullLeft(&p, pre: pre, pullers: unit, fixed: unit) }
        } else {
            guard s > 0.0005 else { return true }
            for k in p.clips.indices where unit.contains(p.clips[k].id) { p.clips[k].start += s }
            guard resolvePush(&p, anchors: unit, base: before) else { return false }
        }
        project = p
        return true
    }

    /// Закрыть место ушедших клипов (удаление с прилипанием; уход группы на другую дорожку — всегда).
    /// На каждой дорожке, откуда ушли клипы, кусок — от начала первого ушедшего до конца последнего; всё, что правее начала куска,
    /// едет влево на его длину (промежутки справа остаются), не дальше первой преграды в пределах этого расстояния.
    /// Связанные с ними едут на столько же; всё сдвигаемое — одно целое: упёрлась одна дорожка — остановились все, сдвиг —
    /// по самому короткому куску. exclude — ушедшие клипы (уже удалены или стоят в другом месте). Возвращает первые сдвинутые
    /// клипы каждой дорожки (по ним с прилипанием втягиваются переходы)
    @discardableResult
    func rippleClose(_ p: inout MProject, gone: [MClip], base: MProject, exclude: Set<UUID>) -> [UUID] {
        var piece: [Int: (s: Double, e: Double)] = [:]
        for g in gone {
            let o = piece[g.track]
            piece[g.track] = (min(o?.s ?? g.start, g.start), max(o?.e ?? g.end, g.end))
        }
        guard !piece.isEmpty else { return [] }
        var pre: [UUID: MClip] = [:]
        for q in base.clips { pre[q.id] = q }
        var ids: [UUID] = []
        for q in p.clips where !exclude.contains(q.id) {
            guard let pc = piece[q.track], let b = pre[q.id], b.start >= pc.s - 0.001 else { continue }
            ids.append(q.id)
        }
        guard !ids.isEmpty else { return [] }
        let unit = linkedClosure(Set(ids), in: p).subtracting(exclude)
        var s = -(piece.values.map { $0.e - $0.s }.min() ?? 0)
        for m in p.clips where unit.contains(m.id) {
            if trackLocked(m.track) { return [] }
            s = max(s, leftRoom(m, in: p, except: unit, pre: pre))
        }
        guard s < -0.0005 else { return [] }
        for k in p.clips.indices where unit.contains(p.clips[k].id) { p.clips[k].start = max(0, p.clips[k].start + s) }
        var firsts: [Int: MClip] = [:]
        for m in p.clips where unit.contains(m.id) && piece[m.track] != nil {
            if firsts[m.track].map({ m.start < $0.start }) ?? true { firsts[m.track] = m }
        }
        return firsts.values.map { $0.id }
    }
}
