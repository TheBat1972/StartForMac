import Foundation
import CoreGraphics

/// Выбранные клипы на момент команды помощнику: операции «наезд/отъезд» и «коллаж» работают с ними, даже если выбор
/// по ходу выполнения других операций менялся
enum AISel { static var ids: [UUID] = []; static var reason: String? = nil; static var scenario: String? = nil; static var stepPrefix: String? = nil; static var summaryNote: String? = nil }

extension MontageModel {
    /// Клипы, к которым относятся операции помощника с картинкой: видео и картинки из выбора на момент команды
    var aiVisualSelection: [MClip] {
        let ids = AISel.ids.isEmpty ? selectedIDs : AISel.ids
        return ids.compactMap { clip($0) }.filter { $0.kind == .image || $0.kind == .video }
    }

    private static let kenNames: [String: Int] = ["in": 0, "out": 1, "right": 2, "left": 3, "up": 4, "down": 5]

    func aiKenBurnsCount() -> Int { aiVisualSelection.count }

    /// «Наезд / отъезд / панорама» (эффект Кена Бёрнса) на выбранные видео и картинки. kind: in, out, right, left, up, down или random
    /// (у каждого клипа свой, подряд не повторяются); amount — на сколько приближается кадр (0,05…0,5), без него — случайно 0,08–0,2
    func aiKenBurns(kind: String?, amount: Double?) -> Bool {
        let list = aiVisualSelection
        guard !list.isEmpty else { return false }
        if list.contains(where: { isLocked($0) }) { warnLocked(); return false }
        checkpoint()
        let fixed = kind.flatMap { Self.kenNames[$0.lowercased()] }
        let pool = [0, 0, 1, 1, 2, 3, 4, 5]          // наезд и отъезд чаще, как привычнее глазу
        var prev = -1
        for c in list {
            var k = fixed ?? pool.randomElement() ?? 0
            if fixed == nil { var guardN = 0; while k == prev && guardN < 12 { k = pool.randomElement() ?? 0; guardN += 1 } }
            let amt = amount.map { min(0.5, max(0.05, $0)) } ?? Double.random(in: 0.08...0.2)
            selection = c.id
            extra.removeAll()
            kenBurns(k, amount: amt)
            prev = k
        }
        selection = list.first?.id
        extra = Set(list.dropFirst().map { $0.id })
        return true
    }

    /// Коллаж «на столе»: выбранные клипы начинаются одновременно, каждый на своей дорожке видео, лежат внахлёст, чуть сдвинуты и повёрнуты;
    /// клетка сетки задаёт лишь примерное место, а повторный вызов раскладывает по-новому. Звук оставлен у первого
    func aiCollage() -> Bool {
        var list = aiVisualSelection.sorted { ($0.start, $0.track) < ($1.start, $1.track) }
        guard list.count >= 2 else { message = T("Для коллажа выберите два клипа или больше"); return false }
        if list.contains(where: { isLocked($0) }) { warnLocked(); return false }
        list = Array(list.prefix(MTracks.maxVideo))
        checkpoint()
        let t0 = list.map { $0.start }.min() ?? 0
        let moving = Set(list.flatMap { group(of: $0.id).map { $0.id } })
        // свободные дорожки на время коллажа (чужие клипы не трогаем); не хватило — добавляется дорожка, пока клипы не кончатся
        // или дорожек больше не добавить; тогда в коллаж идут те, кому нашлось место
        var assign: [UUID: Int] = [:]
        var skipped = 0
        while true {
            assign = [:]
            var used = Set<Int>()
            var missing = false
            for c in list {
                let len = c.duration
                guard let tr = MTracks.videoTracks.first(where: { tr in
                    !used.contains(tr) && !trackLocked(tr) &&
                    !project.clips.contains { !moving.contains($0.id) && $0.track == tr && $0.start < t0 + len - 0.01 && $0.end > t0 + 0.01 }
                }) else { missing = true; break }
                used.insert(tr)
                assign[c.id] = tr
            }
            if !missing { break }
            let before = MTracks.video
            addTrack(video: true)
            if MTracks.video == before { break }      // больше дорожек не добавить
        }
        if assign.count < list.count {
            // дорожек не хватило даже после добавления: в коллаж идут первые, кому нашлось место
            skipped = list.count - assign.count
            list = list.filter { assign[$0.id] != nil }
        }
        guard list.count >= 2 else { message = T("Не хватает свободных дорожек для коллажа"); return false }
        // кто окажется сверху — случайно: дорожки между клипами перемешиваются
        let shuffledTracks = list.compactMap { assign[$0.id] }.shuffled()
        for (i, c) in list.enumerated() where i < shuffledTracks.count { assign[c.id] = shuffledTracks[i] }
        let n = list.count
        let cols = Int(ceil(sqrt(Double(n)))), rows = Int(ceil(Double(n) / Double(cols)))
        let W = Double(project.width), H = Double(project.height)
        let gap = 0.02
        let cw = (1 - gap * Double(cols + 1)) / Double(cols), ch = (1 - gap * Double(rows + 1)) / Double(rows)
        let cellAspect = (cw * W) / (ch * H)
        for (i, c) in list.enumerated() {
            let row = i / cols, col = i % cols
            let inRow = min(cols, n - row * cols)
            // неполная нижняя строка стоит по центру
            let rowLeft = (1 - (Double(inRow) * cw + Double(inRow + 1) * gap)) / 2
            let cx = rowLeft + gap + Double(col) * (cw + gap) + cw / 2
            let cy = gap + Double(row) * (ch + gap) + ch / 2
            var plain = c
            plain.box = nil; plain.angle = nil; plain.keys = nil; plain.scale = 1; plain.posX = nil; plain.posY = nil
            var aspect = cellAspect
            if let r = frameRect(plain), r.height > 0, r.width > 0 { aspect = Double(r.width / r.height) }
            // коллаж «на столе»: клип крупнее своей клетки, лежит внахлёст с соседями, чуть сдвинут и повёрнут
            let grow = Double.random(in: 1.2...1.55)
            var bw = cw * grow, bh = ch * grow
            if aspect >= cellAspect { bh = bw * W / aspect / H } else { bw = bh * H * aspect / W }
            let over = max(bw / 0.85, bh / 0.85, 1)
            bw /= over; bh /= over
            let mx = min(0.9, max(0.1, cx + Double.random(in: -0.22...0.22) * cw))
            let my = min(0.9, max(0.1, cy + Double.random(in: -0.22...0.22) * ch))
            let tilt = Double.random(in: 3...11) * (Bool.random() ? 1 : -1)
            let box = MBox(x: mx - bw / 2, y: my - bh / 2, w: bw, h: bh)
            let shift = t0 - c.start
            let members = group(of: c.id).map { $0.id }
            for i2 in project.clips.indices where members.contains(project.clips[i2].id) { project.clips[i2].start = max(0, project.clips[i2].start + shift) }
            editClip(c.id) { m in
                m.track = assign[c.id] ?? m.track
                m.keys = nil; m.animKind = nil; m.linearKeys = nil; m.scale = 1; m.posX = nil; m.posY = nil
                m.box = box
                m.angle = tilt
            }
            // звук у всех, кроме первого, выключен: иначе голоса и музыка накладываются
            if i > 0 {
                for gid in members { editClip(gid) { $0.muted = true } }
            }
        }
        selection = list.first?.id
        extra = Set(list.dropFirst().map { $0.id })
        if skipped > 0 { message = String(format: T("В коллаж не вошло клипов: %d — не хватило дорожек"), skipped) }
        return true
    }
}
