// «Выровнять»: почти ровное становится ровным. Дизайн не меняется, предметы сдвигаются на несколько пунктов.
// Карточка едет вместе со всем, что на ней лежит; значок встаёт в середину своего кружка; у одинаковых карточек содержимое стоит одинаково.
import AppKit

struct Tidy {
    /// solid — фигура, на которой могут лежать другие предметы; fixed — размер не менять (рисунок, таблица, группа)
    struct Box { var n = 0, kind = "", x = 0.0, y = 0.0, w = 0.0, h = 0.0, solid = false, fixed = false }

    private static func near(_ a: Double, _ b: Double, _ d: Double) -> Bool { abs(a - b) <= d }
    /// Одинаковые по виду и почти одинаковые по размеру
    private static func peers(_ a: Box, _ b: Box, _ u: Double) -> Bool {
        a.kind == b.kind && a.solid == b.solid && near(a.w, b.w, min(9 * u, max(1.5 * u, a.w * 0.08))) && near(a.h, b.h, min(9 * u, max(1.5 * u, a.h * 0.08)))
    }
    /// Группы соседних значений: внутри группы разброс не больше d
    private static func clusters(_ l: [Int], _ v: [Double], _ d: Double) -> [[Int]] {
        var out: [[Int]] = [], g: [Int] = []
        for i in l.sorted(by: { a, b in v[a] < v[b] }) {
            if let q = g.first { if v[i] - v[q] > d { out.append(g); g = [] } }
            g.append(i)
        }
        if !g.isEmpty { out.append(g) }
        return out
    }
    private static func mean(_ l: [Double]) -> Double { l.reduce(0, +) / Double(l.count) }

    static func run(_ was: [Box], _ u: Double) -> [Box] {
        var b = was
        let n = b.count
        // Кто на чём лежит: самая тесная фигура, в которой предмет находится
        var home = [Int](repeating: -1, count: n)
        for i in 0..<n {
            var size = 1e12
            for j in 0..<n {
                let a = was[i], c = was[j]
                if i == j || !c.solid || c.w * c.h <= a.w * a.h * 1.15 || c.w * c.h >= size { continue }
                let cx = a.x + a.w / 2, cy = a.y + a.h / 2
                if cx > c.x && cx < c.x + c.w && cy > c.y && cy < c.y + c.h { home[i] = j; size = c.w * c.h }
            }
        }
        func depth(_ i: Int) -> Int { var k = 0, j = home[i]; while j >= 0 && k < 9 { k += 1; j = home[j] }; return k }
        let level = (0..<n).map { depth($0) }

        for d in 0...(level.max() ?? 0) {
            let l = (0..<n).filter { level[$0] == d }
            // Подложка сдвинулась — её содержимое едет следом
            if d > 0 { for i in l { let j = home[i]; b[i].x += b[j].x + b[j].w / 2 - was[j].x - was[j].w / 2; b[i].y += b[j].y + b[j].h / 2 - was[j].y - was[j].h / 2 } }

            // Одинаковые предметы получают один размер, середина остаётся на месте
            var seen: [Int] = []
            for i in l {
                if seen.contains(i) { continue }
                let g = l.filter { j in !seen.contains(j) && peers(was[i], was[j], u) }
                seen.append(contentsOf: g)
                if g.count < 2 || was[i].fixed { continue }
                let w = mean(g.map { was[$0].w }), h = mean(g.map { was[$0].h })
                for j in g { b[j].x += (b[j].w - w) / 2; b[j].y += (b[j].h - h) / 2; b[j].w = w; b[j].h = h }
            }
            // Общие края: у соседей по подложке. Мелочь подтягивается только на долю своего размера
            var homes: [Int] = []
            for i in l { if !homes.contains(home[i]) { homes.append(home[i]) } }
            for k in homes {
                let g = l.filter { home[$0] == k }
                if g.count < 2 { continue }
                let big = g.filter { b[$0].w > 60 * u && b[$0].h > 24 * u }, small = g.filter { !big.contains($0) }
                for (set, limit) in [(big, 7.0), (small, 4.0)] {
                    for c in clusters(set, b.map { $0.x }, limit * u) { if c.count > 1 { let v = mean(c.map { b[$0].x }); for i in c { b[i].x = v } } }
                    for c in clusters(set, b.map { $0.y + $0.h / 2 }, limit * u) { if c.count > 1 { let v = mean(c.map { b[$0].y + b[$0].h / 2 }); for i in c { b[i].y = v - b[i].h / 2 } } }
                    for c in clusters(set, b.map { $0.x + $0.w }, limit * 0.6 * u) {
                        // Правый край — только у разных по ширине: у одинаковых он уже совпал
                        if c.count < 2 { continue }
                        let v = mean(c.map { b[$0].x + b[$0].w })
                        for i in c { if !was[i].fixed && !near(b[i].x + b[i].w, v, 0.05) { b[i].w = v - b[i].x } }
                    }
                }
                // Одинаковые промежутки в ряду и в столбце
                var done: [Int] = []
                for i in g {
                    if done.contains(i) { continue }
                    let same = g.filter { j in !done.contains(j) && peers(was[i], was[j], u) }
                    done.append(contentsOf: same)
                    if same.count < 3 { continue }
                    for row in clusters(same, b.map { $0.y }, 2 * u) { if row.count > 2 { spread(&b, row, true, u) } }
                    for col in clusters(same, b.map { $0.x }, 2 * u) { if col.count > 2 { spread(&b, col, false, u) } }
                }
            }
            if d == 0 { continue }
            // Значок — в середину кружка
            for i in l {
                let j = home[i], a = b[i], c = b[j]
                if a.kind == "text" || c.w * c.h > a.w * a.h * 7 { continue }
                let dx = c.x + c.w / 2 - a.x - a.w / 2, dy = c.y + c.h / 2 - a.y - a.h / 2, t = min(5 * u, min(c.w, c.h) * 0.14)
                if abs(dx) <= t && abs(dy) <= t { b[i].x += dx; b[i].y += dy }
            }
            // У одинаковых карточек содержимое на одних и тех же местах
            var ready: [Int] = []
            for i in l {
                if ready.contains(i) { continue }
                let p = home[i], rx = b[i].x - b[p].x, ry = b[i].y - b[p].y
                let g = l.filter { j in !ready.contains(j) && (j == i || (home[j] != p && peers(was[p], was[home[j]], u) && peers(was[i], was[j], u) && near(b[j].x - b[home[j]].x, rx, 6 * u) && near(b[j].y - b[home[j]].y, ry, 6 * u))) }
                ready.append(contentsOf: g)
                if g.count < 2 { continue }
                let x = mean(g.map { b[$0].x - b[home[$0]].x }), y = mean(g.map { b[$0].y - b[home[$0]].y })
                for j in g { b[j].x = b[home[j]].x + x; b[j].y = b[home[j]].y + y }
            }
        }
        return b
    }
    /// Почти равные промежутки становятся равными. Крайние предметы стоят на месте
    private static func spread(_ b: inout [Box], _ l: [Int], _ across: Bool, _ u: Double) {
        let o = l.sorted { p, q in across ? b[p].x < b[q].x : b[p].y < b[q].y }
        var gaps: [Double] = []
        for k in 1..<o.count { let p = b[o[k - 1]], q = b[o[k]]; gaps.append(across ? q.x - p.x - p.w : q.y - p.y - p.h) }
        let g = mean(gaps)
        guard let low = gaps.min(), let top = gaps.max(), top - low < max(10 * u, abs(g) * 0.35) else { return }
        for k in 1..<o.count { let p = b[o[k - 1]]; if across { b[o[k]].x = p.x + p.w + g } else { b[o[k]].y = p.y + p.h + g } }
    }
}

extension Editor {
    /// Выровнять слайд или то, что на нём выделено. false — всё и так ровно
    func tidyUp() -> Bool {
        commit()
        guard let p = part, let t = deck.tree(p)?.at("cSld/spTree") else { return false }
        let r = Renderer(Ctx(deck, p), number: index + 1), some = selection.count > 1 ? selection : nil
        var l: [Tidy.Box] = []
        for (i, n) in t.kids.enumerated() where ["sp", "pic", "graphicFrame", "grpSp"].contains(n.local) {
            if let s = some, !s.contains(i) { continue }
            let ph = Ctx.ph(n)?["type"] ?? ""
            if ["title", "ctrTitle", "dt", "ftr", "sldNum"].contains(ph) { continue }
            guard let f = r.topFrame(i), abs(f.rot) < 0.5, f.w > 0.5, f.h > 0.5 else { continue }
            if f.w * f.h > Double(deck.size.width) * Double(deck.size.height) * 0.8 { continue }        // подложка во весь слайд
            let sp = n.first("spPr"), words = n.local == "sp" ? Compare.text(n) : ""
            let filled = (sp?.elements.contains { ["solidFill", "gradFill", "blipFill", "pattFill"].contains($0.local) } ?? false) || sp?.at("ln/solidFill") != nil || (n.first("style") != nil && sp?.first("noFill") == nil)
            if n.local == "sp", words.isEmpty, !ph.isEmpty { continue }
            l.append(Tidy.Box(n: i, kind: n.local == "sp" ? (filled ? "shape" : "text") : n.local, x: f.x, y: f.y, w: f.w, h: f.h, solid: n.local == "sp" && filled, fixed: n.local != "sp"))
        }
        guard l.count > 1 else { return false }
        let now = Tidy.run(l, Double(deck.size.height) / 540)
        var fs: [Int: Frame] = [:]
        for (a, b) in zip(l, now) where abs(a.x - b.x) + abs(a.y - b.y) + abs(a.w - b.w) + abs(a.h - b.h) > 0.25 {
            guard var f = r.topFrame(a.n) else { continue }
            f.x = b.x; f.y = b.y
            if !a.fixed { f.w = b.w; f.h = b.h }
            fs[a.n] = f
        }
        guard !fs.isEmpty else { return false }
        setFrames("Выровнять", fs)
        return true
    }
}
