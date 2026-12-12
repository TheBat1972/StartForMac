// «Передохни»: Длинные нарды — игра с компьютером и вдвоём на одном компьютере.
// Правила: по 15 шашек, обе стороны идут по кругу против часовой стрелки, шашки не бьются; белые начинают с «головы» (справа сверху),
// чёрные — слева снизу. За ход с головы можно снять только одну шашку (в первый ход при дублях 3–3, 4–4 и 6–6 — две).
// Нельзя ставить шашку на пункт соперника, нельзя строить шесть пунктов подряд, если впереди них нет ни одной шашки соперника.
// Нужно сыграть оба кубика (если можно оба — обязаны оба; если можно один — больший). Выводить шашки можно, когда все 15 дома.
// Компьютер: «Лёгкий» ходит по оценке позиции (заслоны, пункты на пути соперника, подвижность), изредка ошибаясь наугад;
// «Средний» проверяет шесть лучших вариантов ответным броском соперника (все 21 исход кубиков); «Сильный» проверяет восемь,
// а четыре лучших ещё и проигрывает вперёд (по 24 прогона партии на вариант, на всех ядрах процессора).
import AppKit

// MARK: - Правила

/// Позиция: p[side*24 + pp] — шашки стороны side на пункте pp (0 — голова, 18…23 — дом); off — снятые
private struct NardySt {
    var p = [Int](repeating: 0, count: 48)
    var off = [0, 0]
    var headTaken = 0
    var headLimit = 1
    static func start() -> NardySt { var s = NardySt(); s.p[0] = 15; s.p[24] = 15; return s }
}

private typealias NdMove = (from: Int, die: Int)

@inline(__always) private func ndOpp(_ st: NardySt, _ s: Int, _ pp: Int) -> Int { st.p[(1 - s) * 24 + (pp + 12) % 24] }

private func ndCan(_ st: NardySt, _ s: Int, _ from: Int, _ d: Int) -> Bool {
    let base = s * 24
    guard st.p[base + from] > 0 else { return false }
    if from == 0 && st.headTaken >= st.headLimit { return false }
    let dest = from + d
    if dest >= 24 {
        for q in 0..<18 where st.p[base + q] > 0 { return false }
        if dest == 24 { return true }
        for q in 18..<from where st.p[base + q] > 0 { return false }
        return true
    }
    if ndOpp(st, s, dest) > 0 { return false }
    func occ(_ q: Int) -> Bool { (st.p[base + q] + (q == dest ? 1 : 0) - (q == from ? 1 : 0)) > 0 }
    var lo = dest, hi = dest
    while lo > 0 && occ(lo - 1) { lo -= 1 }
    while hi < 23 && occ(hi + 1) { hi += 1 }
    if hi - lo + 1 >= 6 {
        var ahead = false
        // «впереди заслона» — шашка соперника, уже прошедшая его по своему пути (путь соперника в моих координатах начинается с 12)
        let hiOpp = (hi + 12) % 24
        for o in 0..<24 where st.p[(1 - s) * 24 + o] > 0 && o > hiOpp { ahead = true; break }
        if !ahead { return false }
    }
    return true
}

private func ndApply(_ st: NardySt, _ s: Int, _ from: Int, _ d: Int) -> NardySt {
    var n = st
    n.p[s * 24 + from] -= 1
    let dest = from + d
    if dest >= 24 { n.off[s] += 1 } else { n.p[s * 24 + dest] += 1 }
    if from == 0 { n.headTaken += 1 }
    return n
}

/// Ходы человека: любой допустимый ход любой костью (обязательно сыграть обе кости и старшая кость — не требуются)
private func ndFreeMoves(_ st: NardySt, _ s: Int, _ rem: [Int]) -> [[NdMove]] {
    var out: [[NdMove]] = []
    for d in Set(rem).sorted() {
        for f in 0..<24 where ndCan(st, s, f, d) { out.append([(f, d)]) }
    }
    return out
}

/// Все варианты хода компьютера: играем, пока есть ходы (обязательности «обе кости» и «большая кость» нет)
private func ndPlans(_ st: NardySt, _ s: Int, _ rem: [Int]) -> [[NdMove]] {
    var out: [[NdMove]] = []
    var cur: [NdMove] = []
    func rec(_ st: NardySt, _ rem: [Int]) {
        var any = false
        var tried = Set<Int>()
        for (i, d) in rem.enumerated() where !tried.contains(d) {
            tried.insert(d)
            for f in 0..<24 where ndCan(st, s, f, d) {
                any = true
                var r = rem
                r.remove(at: i)
                cur.append((f, d))
                rec(ndApply(st, s, f, d), r)
                cur.removeLast()
            }
        }
        if !any { out.append(cur) }
    }
    rec(st, rem)
    if out.allSatisfy({ $0.isEmpty }) { return [] }
    return out
}

/// Оценка позиции для игрока s (чем больше, тем лучше ему). Уровень 0 — только продвижение и голова;
/// с уровня 1 — заслоны (цепочки подряд занятых пунктов перед шашками соперника), занятые пункты на его пути,
/// подвижность обеих сторон и лишние стопки.
private func ndEval(_ st: NardySt, _ s: Int, _ level: Int) -> Double {
    let o = 1 - s
    var mine = Double(st.off[s]) * 24, theirs = Double(st.off[o]) * 24
    for q in 0..<24 { mine += Double(st.p[s * 24 + q] * q); theirs += Double(st.p[o * 24 + q] * q) }
    var score = mine - theirs
    score -= 3.0 * Double(st.p[s * 24])              // голова: чем скорее освободится, тем лучше
    if level < 1 { return score }
    // шашки соперника в моих координатах: сколько их стоит «до» каждого пункта (им ещё предстоит его проходить)
    var pref = [Int](repeating: 0, count: 25)
    for x in 0..<24 { pref[x + 1] = pref[x] + st.p[o * 24 + x] }
    let runBonus: [Double] = [0, 0, 1.5, 6, 13, 24, 40]
    var q = 0
    while q < 24 {
        if st.p[s * 24 + q] > 0 {
            var e = q
            while e < 23 && st.p[s * 24 + e + 1] > 0 { e += 1 }
            let len = min(6, e - q + 1)
            let behind = pref[(q + 12) % 24]
            if behind > 0 {
                score += runBonus[len]
                score += 0.7 * Double(e - q + 1)           // каждый занятый пункт на пути соперника
            }
            q = e + 1
        } else { q += 1 }
    }
    func mobility(_ a: Int) -> Int {
        var n = 0
        for f in 0..<24 where st.p[a * 24 + f] > 0 {
            for d in 1...6 where f + d < 24 && st.p[(1 - a) * 24 + (f + d + 12) % 24] == 0 { n += 1 }
        }
        return n
    }
    // «запертые» шашки: все шесть клеток впереди заняты соперником
    func stuck(_ a: Int) -> Int {
        var n = 0
        for f in 0..<24 where st.p[a * 24 + f] > 0 {
            var free = false
            for d in 1...6 where f + d >= 24 || st.p[(1 - a) * 24 + (f + d + 12) % 24] == 0 { free = true; break }
            if !free { n += st.p[a * 24 + f] }
        }
        return n
    }
    score += 3.0 * Double(stuck(o) - stuck(s))
    score += 1.4 * Double(mobility(s) - mobility(o))
    for pp in 1..<24 where st.p[s * 24 + pp] > 3 { score -= 0.8 * Double(st.p[s * 24 + pp] - 3) }
    return score
}

/// Средняя оценка (для игрока s) после ответного броска соперника: перебираем 21 исход кубиков и лучший ответ
private func ndLookahead(_ n: NardySt, _ s: Int) -> Double {
    let o = 1 - s
    var total = 0.0
    for a in 1...6 {
        for b in a...6 {
            let prob = a == b ? 1.0 / 36 : 2.0 / 36
            var ns = n
            ns.headTaken = 0
            ns.headLimit = 1
            var plans = ndPlans(ns, o, a == b ? [a, a, a, a] : [a, b])
            if plans.isEmpty { total += prob * ndEval(n, s, 1); continue }
            if plans.count > 620 { plans = Array(plans.shuffled().prefix(620)) }
            var seen = Set<[Int]>()
            var best = -Double.infinity
            for pl in plans {
                var f = ns
                for m in pl { f = ndApply(f, o, m.from, m.die) }
                let key = f.p + f.off
                if seen.contains(key) { continue }
                seen.insert(key)
                best = max(best, ndEval(f, o, 1))
            }
            total += prob * (-best)
        }
    }
    return total
}

/// Один «прогон» партии вперёд: стороны по очереди бросают кубики и ходят по оценке; результат — оценка для игрока s
private func ndRollout(_ st0: NardySt, _ s: Int, plies: Int) -> Double {
    var st = st0
    var side = 1 - s
    for _ in 0..<plies {
        if st.off[0] == 15 || st.off[1] == 15 { break }
        let a = Int.random(in: 1...6), b = Int.random(in: 1...6)
        st.headTaken = 0
        st.headLimit = 1
        let mv = ndChoose(st, side, a == b ? [a, a, a, a] : [a, b], 0, sample: 150, noise: false)
        for m in mv { st = ndApply(st, side, m.from, m.die) }
        side ^= 1
    }
    if st.off[s] == 15 { return 1000 }
    if st.off[1 - s] == 15 { return -1000 }
    return ndEval(st, s, 1)
}

private func ndChoose(_ st: NardySt, _ s: Int, _ rem: [Int], _ level: Int, sample: Int? = nil, noise: Bool = true) -> [NdMove] {
    var plans = ndPlans(st, s, rem)
    if plans.isEmpty { return [] }
    if let k = sample, plans.count > k { plans = Array(plans.shuffled().prefix(k)) }
    if level == 0 && noise && Int.random(in: 0..<100) < 9 { return plans.randomElement() ?? plans[0] }
    var seen = Set<[Int]>()
    var cands: [(st: NardySt, plan: [NdMove], score: Double)] = []
    for pl in plans {
        var n = st
        for m in pl { n = ndApply(n, s, m.from, m.die) }
        let key = n.p + n.off
        if seen.contains(key) { continue }
        seen.insert(key)
        cands.append((n, pl, ndEval(n, s, 1) + Double.random(in: 0..<0.001)))
    }
    cands.sort { $0.score > $1.score }
    if level == 0 { return cands[0].plan }
    if level == 1 {
        // средний уровень: девять лучших по оценке проверяются ответным броском соперника (все 21 исход кубиков)
        let top6 = Array(cands.prefix(9))
        var lk = [Double](repeating: 0, count: top6.count)
        lk.withUnsafeMutableBufferPointer { buf in
            DispatchQueue.concurrentPerform(iterations: top6.count) { i in buf[i] = ndLookahead(top6[i].st, s) }
        }
        var bi = 0
        var bv = -Double.infinity
        for (i, c) in top6.enumerated() {
            let v = 0.3 * c.score + 0.7 * lk[i]
            if v > bv { bv = v; bi = i }
        }
        return top6[bi].plan
    }
    // сильный уровень: тринадцать лучших по оценке проверяются ответным броском соперника (все 21 исход),
    // семь лучших из них — ещё и прогонами партии вперёд (на всех ядрах процессора)
    let top = Array(cands.prefix(13))
    var look = [Double](repeating: 0, count: top.count)
    look.withUnsafeMutableBufferPointer { buf in
        DispatchQueue.concurrentPerform(iterations: top.count) { i in buf[i] = ndLookahead(top[i].st, s) }
    }
    let order = top.indices.sorted { look[$0] > look[$1] }.prefix(7)
    let finalists = Array(order)
    let runs = 38
    var res = [Double](repeating: 0, count: finalists.count * runs)
    res.withUnsafeMutableBufferPointer { buf in
        DispatchQueue.concurrentPerform(iterations: finalists.count * runs) { k in
            buf[k] = ndRollout(top[finalists[k / runs]].st, s, plies: 9)
        }
    }
    var best = top[finalists[0]].plan
    var bestScore = -Double.infinity
    for (fi, ci) in finalists.enumerated() {
        var sum = 0.0
        for r in 0..<runs { sum += res[fi * runs + r] }
        let v = 0.35 * look[ci] + 0.65 * (sum / Double(runs))
        if v > bestScore { bestScore = v; best = top[ci].plan }
    }
    return best
}

// MARK: - Звук (синтезируется кодом: глухой деревянный стук шашки и дробь кубиков)

private enum NdSound {
    private static func make(freq: Double, decay: Double, dur: Double, vol: Double) -> NSSound? {
        let rate = 22050.0
        let n = Int(rate * dur)
        var pcm = [Int16](repeating: 0, count: n)
        var seed: UInt32 = UInt32(freq) &* 2654435761
        var lp = 0.0
        for i in 0..<n {
            let t = Double(i) / rate
            seed = seed &* 1664525 &+ 1013904223
            let white = Double(seed >> 8) / Double(1 << 24) * 2 - 1
            lp += 0.08 * (white - lp)
            let v = (sin(2 * .pi * freq * t) * 0.8 * exp(-t * decay) + lp * 2.2 * exp(-t * 700)) * vol
            let edge = min(1, Double(i) / 30)
            pcm[i] = Int16(max(-1, min(1, v * edge)) * 30000)
        }
        var d = Data()
        func u32(_ x: UInt32) { var v = x.littleEndian; d.append(Data(bytes: &v, count: 4)) }
        func u16(_ x: UInt16) { var v = x.littleEndian; d.append(Data(bytes: &v, count: 2)) }
        d.append("RIFF".data(using: .ascii)!); u32(UInt32(36 + n * 2)); d.append("WAVEfmt ".data(using: .ascii)!)
        u32(16); u16(1); u16(1); u32(UInt32(rate)); u32(UInt32(rate) * 2); u16(2); u16(16)
        d.append("data".data(using: .ascii)!); u32(UInt32(n * 2))
        pcm.withUnsafeBufferPointer { d.append(Data(buffer: $0)) }
        return NSSound(data: d)
    }
    private static let place: [NSSound] = [300, 325, 285].compactMap { make(freq: $0, decay: 60, dur: 0.12, vol: 0.45) }
    private static let click: [NSSound] = [620, 680, 590, 650].compactMap { make(freq: $0, decay: 120, dur: 0.05, vol: 0.22) }
    private static let thud: [NSSound] = [260, 280].compactMap { make(freq: $0, decay: 45, dur: 0.14, vol: 0.5) }
    static var enabled = UserDefaults.standard.object(forKey: "nardy.sound") as? Bool ?? true

    private static func go(_ list: [NSSound]) {
        guard enabled, let s = list.randomElement()?.copy() as? NSSound else { return }
        s.play()
    }
    static func placed() { go(place) }
    static func clicked() { go(click) }
    static func landed() { go(thud) }
}

// MARK: - Игра и окно

private final class NardyView: NSView {
    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }

    private enum Phase { case idle, rolling, moving, passing, over }

    private var st = NardySt.start()
    private var turn = 0                       // 0 — белые, 1 — чёрные
    private var phase = Phase.idle
    private var dice: [Int] = []               // два кубика, при дубле — четыре
    private var used: [Bool] = []
    private var dicePos: [CGPoint] = [.zero, .zero]      // где кубики лежат
    private var diceGoal: [CGPoint] = [.zero, .zero]     // куда они переезжают, если шашка встала на их место
    private var diceStart: [CGPoint] = [.zero, .zero]
    private var diceSpin: [CGFloat] = [0, 0]
    private var diceTilt: [CGFloat] = [0, 0]
    private var rollStart: CFTimeInterval = 0
    private var plans: [[NdMove]] = []
    private var firstTurn = [true, true]
    private var sel: Int?
    private var undoStack: [(st: NardySt, used: [Bool], move: NdMove)] = []   // ходы текущего хода игрока: Esc возвращает последний
    private var message = ""
    private var gen = 0
    private var winner: Int?
    private var mars = false
    private var human = UserDefaults.standard.object(forKey: "nardy.human") as? Int ?? 0
    private var twoPlayers = UserDefaults.standard.bool(forKey: "nardy.two")
    private var level = max(0, min(2, UserDefaults.standard.object(forKey: "nardy.level") as? Int ?? 1))
    private var hoverButton: Int?
    private var hoverSound = false
    private var anim: (side: Int, from: CGPoint, to: CGPoint, ring: Int?, start: CFTimeInterval)?
    private var timer: Timer?

    // геометрия (окно 680 × 858): поле узкое и высокое, пункт лишь чуть шире шашки; все 15 шашек помещаются в один столбик
    private let sw: CGFloat = 46
    private let bar: CGFloat = 18
    private let bh: CGFloat = 638
    private let rad: CGFloat = 18
    private let y0: CGFloat = 112
    /// Поле нарисовано в фиксированном размере и стоит по центру окна, даже если окно больше (например, во весь экран)
    /// Доску можно поворачивать на 90° (0…3 четверти оборота по часовой): поле остаётся в своей «книжной» системе координат,
    /// а на экран переносится поворотом; плашки, кнопки и статус всегда стоят прямо
    private var rot = max(0, min(3, UserDefaults.standard.object(forKey: "nardy.rot") as? Int ?? 0))
    private var rotAngle: CGFloat = 0      // показываемый угол (плавно идёт к цели); в init берётся из сохранённого положения
    private var rotTarget: CGFloat = 0
    private var rotFrom: CGFloat = 0
    private var rotStart: CFTimeInterval = 0
    private var sideways: Bool { rot % 2 == 1 }
    /// 0 — книжное положение, 1 — боковое; во время поворота плавно меняется, и вместе с ним размеры раскладки
    private var sideWeight: CGFloat { sin(rotAngle) * sin(rotAngle) }
    private var designW: CGFloat { 680 }
    private var designH: CGFloat { 858 }
    /// Минимальный размер окна — как на образце пользователя: 726 × 858 (одинаков при любом повороте доски)
    private var restSize: NSSize { NSSize(width: 726, height: 858) }
    private let fieldW: CGFloat = 680
    private var fieldC: CGPoint { CGPoint(x: fieldW / 2, y: y0 + bh / 2) }
    private var scrC: CGPoint { CGPoint(x: designW / 2, y: y0 + bh / 2) }
    private func rv(_ v: CGPoint, _ k: Int) -> CGPoint {
        switch ((k % 4) + 4) % 4 {
        case 1: return CGPoint(x: -v.y, y: v.x)
        case 2: return CGPoint(x: -v.x, y: -v.y)
        case 3: return CGPoint(x: v.y, y: -v.x)
        default: return v
        }
    }
    private func toScreen(_ p: CGPoint) -> CGPoint {
        let v = rv(CGPoint(x: p.x - fieldC.x, y: p.y - fieldC.y), rot)
        return CGPoint(x: scrC.x + v.x, y: scrC.y + v.y)
    }
    private func toField(_ p: CGPoint) -> CGPoint {
        let v = rv(CGPoint(x: p.x - scrC.x, y: p.y - scrC.y), 4 - rot)
        return CGPoint(x: fieldC.x + v.x, y: fieldC.y + v.y)
    }
    private var hoverRot = false
    var designSize: NSSize { restSize }
    private var swipe: (pp: Int, start: NSPoint)?
    private var off: CGPoint { CGPoint(x: max(0, (bounds.width - designW) / 2), y: max(0, (bounds.height - designH) / 2)) }
    private func loc(_ e: NSEvent) -> NSPoint {
        let q = convert(e.locationInWindow, from: nil)
        return NSPoint(x: q.x - off.x, y: q.y - off.y)
    }

    private var x0: CGFloat { (fieldW - (sw * 12 + bar)) / 2 }
    private var midY: CGFloat { y0 + bh / 2 }
    private var diceCX: CGFloat { x0 + 6 * sw + bar + 3 * sw }
    private var soundRect: NSRect { NSRect(x: designW / 2 - 13, y: 8, width: 26, height: 26) }
    private var rotRect: NSRect { NSRect(x: designW / 2 - 13, y: 38, width: 26, height: 26) }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        rotAngle = CGFloat(rot) * .pi / 2
        rotTarget = rotAngle
        newGame()
    }
    required init?(coder: NSCoder) { fatalError() }

    /// Слева чёрные (их дом — вверху слева), справа белые (дом внизу справа): плашка над своим домом
    private var leftSide: Int { [1, 0, 0, 1][rot] }
    private var isComputer: Bool { !twoPlayers && turn != human }
    private var remaining: [Int] { dice.enumerated().filter { !used[$0.offset] }.map { $0.element } }

    private func ringOf(_ s: Int, _ pp: Int) -> Int { s == 0 ? pp : (pp + 12) % 24 }
    private func ppOf(_ s: Int, _ r: Int) -> Int { s == 0 ? r : (r + 12) % 24 }
    private func slotX(_ i: Int) -> CGFloat { x0 + CGFloat(i) * sw + (i >= 6 ? bar : 0) }
    private func slotInfo(_ r: Int) -> (top: Bool, i: Int) { r < 12 ? (true, 11 - r) : (false, r - 12) }

    private func stackPoint(ring r: Int, index k: Int, count n: Int) -> CGPoint {
        let (top, i) = slotInfo(r)
        // столбик может идти и через середину поля: напротив (тот же столбец, другой ряд) стоит свой столбик с другого края,
        // вместе они не пересекаются, пока их шашек не больше, чем помещается в столбец (15)
        let oppRing = 23 - r
        let m = st.p[ppOf(0, oppRing)] + st.p[24 + ppOf(1, oppRing)]
        var step = 2 * rad + 2
        if n + m > fullCap {                     // совсем редкий случай: вместе не помещаются — теснятся поровну
            step = (bh - 2 * rad - 10) / CGFloat(n + m - 1)
        }
        let off = rad + 5 + CGFloat(k) * step
        return CGPoint(x: slotX(i) + sw / 2, y: top ? y0 + off : y0 + bh - off)
    }

    /// Сколько шашек помещается в столбец на всю высоту поля (все 15 — в один столбик)
    private var fullCap: Int { Int((bh - 2 * rad - 10) / (2 * rad + 2)) + 1 }

    private func checkerCenters() -> [CGPoint] {
        var out: [CGPoint] = []
        for s in 0..<2 {
            for pp in 0..<24 {
                let n = st.p[s * 24 + pp]
                if n == 0 { continue }
                let ring = ringOf(s, pp)
                for k in 0..<n { out.append(stackPoint(ring: ring, index: k, count: n)) }
            }
        }
        return out
    }

    /// Случайная точка поля, где кубик (полдиагонали ≈ 33) не заденет ни одной шашки, ни другого кубика, ни средней планки
    private func pickFreePoint(centers cs: [CGPoint], avoid: [CGPoint]) -> CGPoint {
        let minX = x0 + 36, maxX = x0 + sw * 12 + bar - 36, minY = y0 + 48, maxY = y0 + bh - 48
        let barL = x0 + 6 * sw - 24, barR = x0 + 6 * sw + bar + 24
        var best = CGPoint(x: diceCX, y: midY)
        var bestD: CGFloat = -1e9
        for _ in 0..<120 {
            let p = CGPoint(x: CGFloat.random(in: minX...maxX), y: CGFloat.random(in: minY...maxY))
            if p.x > barL && p.x < barR { continue }
            var d: CGFloat = 1e9
            for c in cs { d = min(d, hypot(p.x - c.x, p.y - c.y) - rad) }
            for c in avoid { d = min(d, hypot(p.x - c.x, p.y - c.y) - 33) }
            if d > bestD { bestD = d; best = p; if d >= 41 { break } }
        }
        return best
    }

    /// После хода шашка могла встать на место кубика — тогда кубик переезжает на свободное место
    private func relocateDice() {
        guard !dice.isEmpty else { return }
        let cs = checkerCenters()
        for j in 0..<2 {
            var worst: CGFloat = 1e9
            for c in cs { worst = min(worst, hypot(diceGoal[j].x - c.x, diceGoal[j].y - c.y) - rad) }
            if worst < 36 { diceGoal[j] = pickFreePoint(centers: cs, avoid: [diceGoal[1 - j]]) }
        }
    }

    /// Щелчок пришёлся по самой шашке: по верхней (последней) в столбике, а на голове — по любой из них
    private func hitsOwnStack(_ p: NSPoint, side s: Int, pp: Int) -> Bool {
        let n = st.p[s * 24 + pp]
        if n == 0 { return false }
        let ring = ringOf(s, pp)
        let ks = pp == 0 ? Array(0..<n) : [n - 1]
        for k in ks {
            let c = stackPoint(ring: ring, index: k, count: n)
            if hypot(p.x - c.x, p.y - c.y) <= rad + 4 { return true }
        }
        return false
    }

    private func ringAt(_ p: NSPoint) -> Int? {
        guard p.y >= y0 && p.y <= y0 + bh else { return nil }
        for i in 0..<12 where p.x >= slotX(i) && p.x < slotX(i) + sw { return p.y < midY ? 11 - i : 12 + i }
        return nil
    }

    private func chipRect(_ left: Bool) -> NSRect {
        left ? NSRect(x: 24, y: 12, width: 240, height: 52) : NSRect(x: designW - 264, y: 12, width: 240, height: 52)
    }
    private func chipPoint(_ s: Int) -> CGPoint {
        let r = chipRect(s == leftSide)
        return toField(CGPoint(x: r.minX + 34, y: r.midY))
    }

    // MARK: ход партии

    func newGame() {
        gen += 1
        st = NardySt.start()
        turn = 0
        phase = .idle
        dice = []; used = []; plans = []
        sel = nil
        undoStack = []
        firstTurn = [true, true]
        winner = nil; mars = false
        message = ""
        anim = nil
        needsDisplay = true
        maybeAutoRoll()
    }

    private func maybeAutoRoll() {
        guard phase == .idle, isComputer, winner == nil else { return }
        let g = gen
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.7) { [weak self] in
            guard let self = self, self.gen == g, self.phase == .idle else { return }
            self.roll()
        }
    }

    private func roll() {
        guard phase == .idle, winner == nil else { return }
        let a = Int.random(in: 1...6), b = Int.random(in: 1...6)
        dice = a == b ? [a, a, a, a] : [a, b]
        used = Array(repeating: false, count: dice.count)
        st.headLimit = (firstTurn[turn] && a == b && (a == 3 || a == 4 || a == 6)) ? 2 : 1
        st.headTaken = 0
        firstTurn[turn] = false
        // кубики падают на свободное место поля: каждый раз в новое, не на шашки и не друг на друга
        let cs = checkerCenters()
        let p0 = pickFreePoint(centers: cs, avoid: [])
        let p1 = pickFreePoint(centers: cs, avoid: [p0])
        dicePos = [p0, p1]; diceGoal = [p0, p1]
        diceStart = [p0, p1].map { CGPoint(x: x0 + sw * 12 + bar + 70, y: $0.y + CGFloat.random(in: -90...90)) }
        diceSpin = [CGFloat.random(in: 9...14) * (Bool.random() ? 1 : -1), CGFloat.random(in: 9...14) * (Bool.random() ? 1 : -1)]
        diceTilt = [CGFloat.random(in: -0.5...0.5), CGFloat.random(in: -0.5...0.5)]
        rollStart = CACurrentMediaTime()
        phase = .rolling
        sel = nil
        message = ""
        // звуки: стук о борт, первое падение (самое громкое), второе и затухающие подскоки
        for dl in [0.12, 0.42, 0.72, 0.90] {
            DispatchQueue.main.asyncAfter(deadline: .now() + dl) { dl == 0.42 ? NdSound.landed() : NdSound.clicked() }
        }
        startTimer()
        let g = gen
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.15) { [weak self] in
            guard let self = self, self.gen == g else { return }
            self.afterRoll()
        }
        needsDisplay = true
    }

    private func afterRoll() {
        plans = ndFreeMoves(st, turn, remaining)
        if plans.isEmpty {
            phase = .passing
            message = T("Нет ходов — ход пропущен")
            needsDisplay = true
            endTurn(after: 1.5)
            return
        }
        phase = .moving
        needsDisplay = true
        if isComputer { computerTurn() }
    }

    /// Esc: отмена последнего хода, пока соперник не бросил кубики (последний ход хода отменить нельзя — ход тут же передаётся)
    private func undoMove() {
        guard phase == .moving, !isComputer, anim == nil, let snap = undoStack.popLast() else { sel = nil; needsDisplay = true; return }
        // шашка плавно возвращается: от места, куда ходила (или от счётчика снятых), на прежнее место
        let s = turn, m = snap.move, dest = m.from + m.die
        let fromPt: CGPoint
        if dest >= 24 {
            fromPt = chipPoint(s)
        } else {
            let n = st.p[s * 24 + dest]
            fromPt = stackPoint(ring: ringOf(s, dest), index: n - 1, count: n)
        }
        st = snap.st
        used = snap.used
        let cnt = st.p[s * 24 + m.from]
        anim = (s, fromPt, stackPoint(ring: ringOf(s, m.from), index: cnt - 1, count: cnt), ringOf(s, m.from), CACurrentMediaTime())
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.26) { NdSound.placed() }
        plans = ndFreeMoves(st, turn, remaining)
        sel = nil
        message = ""
        relocateDice()
        startTimer()
        needsDisplay = true
    }

    private func endTurn(after delay: Double) {
        let g = gen
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
            guard let self = self, self.gen == g, self.winner == nil else { return }
            self.turn ^= 1
            self.phase = .idle
            self.dice = []; self.used = []; self.plans = []
            self.undoStack = []
            self.sel = nil
            self.message = ""
            self.needsDisplay = true
            self.maybeAutoRoll()
        }
    }

    private func computerTurn() {
        let g = gen, s = turn, sn = st, rem = remaining, lvl = level
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let seq = ndChoose(sn, s, rem, lvl)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.55) {
                guard let self = self, self.gen == g else { return }
                self.playSeq(seq, 0, g)
            }
        }
    }

    private func playSeq(_ seq: [NdMove], _ i: Int, _ g: Int) {
        guard gen == g else { return }
        if i >= seq.count || phase == .over {
            if phase != .over { endTurn(after: 0.45) }
            return
        }
        doMove(seq[i].from, seq[i].die)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.62) { [weak self] in self?.playSeq(seq, i + 1, g) }
    }

    private func doMove(_ from: Int, _ die: Int) {
        let s = turn
        let cnt = st.p[s * 24 + from]
        let fromPt = stackPoint(ring: ringOf(s, from), index: cnt - 1, count: cnt)
        if let j = (0..<dice.count).first(where: { !used[$0] && dice[$0] == die }) { used[j] = true }
        let dest = from + die
        st = ndApply(st, s, from, die)
        let now = CACurrentMediaTime()
        if dest >= 24 {
            anim = (s, fromPt, chipPoint(s), nil, now)
        } else {
            let dr = ringOf(s, dest)
            let n = st.p[s * 24 + dest]
            anim = (s, fromPt, stackPoint(ring: dr, index: n - 1, count: n), dr, now)
        }
        sel = nil
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.26) { NdSound.placed() }
        relocateDice()
        startTimer()
        if st.off[s] == 15 {
            winner = s
            mars = st.off[1 - s] == 0
            phase = .over
            if !twoPlayers {
                var rec = UserDefaults.standard.array(forKey: "nardy.stats.\(level)") as? [Int] ?? [0, 0]
                if rec.count < 2 { rec = [0, 0] }
                if s == human { rec[0] += 1 } else { rec[1] += 1 }
                UserDefaults.standard.set(rec, forKey: "nardy.stats.\(level)")
            }
        }
        needsDisplay = true
    }

    private func humanMove(_ m: NdMove) {
        undoStack.append((st, used, m))
        doMove(m.from, m.die)
        if phase == .over { return }
        plans = ndFreeMoves(st, turn, remaining)
        if plans.isEmpty { endTurn(after: 0.5); return }
        // сходившая шашка остаётся выбранной, и сразу видно, куда ей можно пойти дальше; другую можно выбрать щелчком
        let dest = m.from + m.die
        if dest < 24 && plans.contains(where: { $0[0].from == dest }) { sel = dest }
    }

    // MARK: анимация

    private func startTimer() {
        if timer != nil { return }
        timer = Timer.scheduledTimer(withTimeInterval: 1.0 / 60.0, repeats: true) { [weak self] _ in self?.tick() }
    }

    private func tick() {
        let now = CACurrentMediaTime()
        if let a = anim, now > a.start + 0.34 { anim = nil }
        var sliding = false
        if phase != .rolling && !dice.isEmpty {           // кубик, на место которого встала шашка, плавно отъезжает
            for j in 0..<2 {
                let dx = diceGoal[j].x - dicePos[j].x, dy = diceGoal[j].y - dicePos[j].y
                if abs(dx) + abs(dy) > 0.4 { dicePos[j].x += dx * 0.16; dicePos[j].y += dy * 0.16; sliding = true } else { dicePos[j] = diceGoal[j] }
            }
        }
        var turning = false
        if rotAngle != rotTarget {
            // равномерный разворот с мягким стартом и остановкой (около полсекунды)
            let t = min(1, (now - rotStart) / 0.5)
            let e = CGFloat(0.5 - 0.5 * cos(Double.pi * t))
            rotAngle = t >= 1 ? rotTarget : rotFrom + (rotTarget - rotFrom) * e
            turning = t < 1
        } else {
            rotAngle = rotTarget
            if rotTarget < 0 { rotTarget += 2 * .pi; rotAngle = rotTarget }
        }
        needsDisplay = true
        if anim == nil && phase != .rolling && !sliding && !turning { timer?.invalidate(); timer = nil }
    }

    // MARK: кнопки, мышь, клавиши

    private func buttonRects() -> [NSRect] {
        let bw: CGFloat = 118, gap: CGFloat = 6
        let x0b = (designW - (bw * 5 + gap * 4)) / 2
        return (0..<5).map { NSRect(x: x0b + CGFloat($0) * (bw + gap), y: designH - 80, width: bw, height: 34) }
    }

    private func buttonTitles() -> [String] {
        let names = [T("Лёгкий"), T("Средний"), T("Сильный")]
        return [T("Бросить кубики"), T("Новая игра"), names[level], human == 0 ? T("Белые") : T("Чёрные"), twoPlayers ? T("Вдвоём") : T("С компьютером")]
    }

    private func press(_ k: Int) {
        if twoPlayers && (k == 2 || k == 3) { return }
        switch k {
        case 0: if canRoll { roll() }
        case 1: newGame()
        case 2: level = (level + 1) % 3; UserDefaults.standard.set(level, forKey: "nardy.level"); newGame()
        case 3: human ^= 1; UserDefaults.standard.set(human, forKey: "nardy.human"); newGame()
        default: twoPlayers.toggle(); UserDefaults.standard.set(twoPlayers, forKey: "nardy.two"); newGame()
        }
    }

    private func rotateBoard() {
        rot = (rot + 3) % 4                                  // против часовой стрелки
        UserDefaults.standard.set(rot, forKey: "nardy.rot")
        rotFrom = rotAngle
        rotStart = CACurrentMediaTime()
        rotTarget -= .pi / 2
        startTimer()
        swipe = nil
        if let w = window, !w.styleMask.contains(.fullScreen) {
            // окно не сжимается; растёт, только если доска не помещается
            let need = restSize
            w.contentMinSize = need
            let cur = w.contentRect(forFrameRect: w.frame).size
            let target = NSSize(width: max(cur.width, need.width), height: max(cur.height, need.height))
            if target != cur {
                var fr = w.frame
                let newFr = w.frameRect(forContentRect: NSRect(origin: .zero, size: target))
                fr.origin.y -= newFr.height - fr.height
                fr.size = newFr.size
                w.setFrame(fr, display: true, animate: false)
            }
        }
        needsDisplay = true
    }

    private func toggleSound() {
        NdSound.enabled.toggle()
        UserDefaults.standard.set(NdSound.enabled, forKey: "nardy.sound")
        needsDisplay = true
    }

    private var statusRect: NSRect { NSRect(x: designW / 2 - 180, y: 64, width: 360, height: 30) }
    private var canRoll: Bool { phase == .idle && !isComputer && winner == nil }

    override func mouseDown(with e: NSEvent) {
        let ps = loc(e)
        swipe = nil
        if soundRect.contains(ps) { toggleSound(); return }
        if rotRect.contains(ps) { rotateBoard(); return }
        for (k, r) in buttonRects().enumerated() where r.contains(ps) { press(k); return }
        let p = toField(ps)
        if canRoll { roll(); return }      // когда пора бросать кубики, бросает щелчок в любом месте поля
        guard phase == .moving, !isComputer, anim == nil, let ring = ringAt(p) else { sel = nil; needsDisplay = true; return }
        let s = turn
        let firsts = plans.map { $0[0] }
        // столбик из шашек может заходить в соседний ряд того же столбца, поэтому смотрим и пункт напротив
        let cands = [ring, 23 - ring]
        if let f = sel {
            // сходить — щелчком по прозрачной шашке (на пустом пункте достаточно щёлкнуть по нему)
            for m in firsts where m.from == f && m.from + m.die < 24 {
                let dest = m.from + m.die
                let dr = ringOf(s, dest)
                let n = st.p[s * 24 + dest]
                let g = stackPoint(ring: dr, index: n, count: n + 1)
                if hypot(p.x - g.x, p.y - g.y) <= rad + 8 || (n == 0 && ring == dr) { humanMove(m); return }
            }
            // щелчок по выбранной шашке: снять с поля (если можно), иначе снять выделение
            for c in cands where ppOf(s, c) == f && hitsOwnStack(p, side: s, pp: f) {
                if let m = firsts.filter({ $0.from == f && $0.from + $0.die >= 24 }).min(by: { $0.die < $1.die }) { humanMove(m); return }
                sel = nil; needsDisplay = true; return
            }
        }
        sel = nil
        message = ""
        for c in cands {
            let pp = ppOf(s, c)
            if firsts.contains(where: { $0.from == pp }) && hitsOwnStack(p, side: s, pp: pp) { sel = pp; swipe = (pp, ps); break }
        }
        if sel == nil {
            // щёлкнули по своей шашке, у которой нет хода: объясняем почему
            for c in cands {
                let pp = ppOf(s, c)
                if st.p[s * 24 + pp] > 0 && hitsOwnStack(p, side: s, pp: pp) {
                    message = T("У этой шашки нет хода")
                    break
                }
            }
        }
        needsDisplay = true
    }

    /// Смахнуть шашку с поля: нажать на неё и бросить в сторону «выхода» (у белых — вверх, у чёрных — вниз, с учётом поворота доски)
    override func mouseUp(with e: NSEvent) {
        guard let sp = swipe else { return }
        swipe = nil
        guard phase == .moving, !isComputer, anim == nil, sel == sp.pp else { return }
        let q = loc(e)
        let d = CGPoint(x: q.x - sp.start.x, y: q.y - sp.start.y)
        let len = hypot(d.x, d.y)
        guard len >= 36 else { return }
        let dir = rv(CGPoint(x: 0, y: turn == 0 ? -1 : 1), rot)
        guard (d.x * dir.x + d.y * dir.y) / len > 0.7 else { return }
        if let m = plans.map({ $0[0] }).filter({ $0.from == sp.pp && $0.from + $0.die >= 24 }).min(by: { $0.die < $1.die }) { humanMove(m) }
    }

    override func mouseMoved(with e: NSEvent) {
        let p = loc(e)
        let hb = buttonRects().firstIndex { $0.contains(p) }
        let hs = soundRect.contains(p), hr = rotRect.contains(p)
        if hb != hoverButton || hs != hoverSound || hr != hoverRot { hoverButton = hb; hoverSound = hs; hoverRot = hr; needsDisplay = true }
    }

    override func mouseExited(with e: NSEvent) { hoverButton = nil; hoverSound = false; hoverRot = false; needsDisplay = true }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach { removeTrackingArea($0) }
        addTrackingArea(NSTrackingArea(rect: bounds, options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self, userInfo: nil))
    }

    override func keyDown(with e: NSEvent) {
        if e.keyCode == 53 { undoMove(); return }      // Esc — отменить последний ход
        let k = (e.charactersIgnoringModifiers ?? "").lowercased()
        switch k {
        case " ", "r", "к": if canRoll { roll() }
        case "n", "т": newGame()
        case "s", "ы": toggleSound()
        case "o", "щ": rotateBoard()
        case "m", "ь": press(4)
        default: super.keyDown(with: e)
        }
    }

    // MARK: рисование

    private func rgb(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, _ a: CGFloat = 1) -> NSColor { NSColor(srgbRed: r, green: g, blue: b, alpha: a) }

    private func radial(_ ctx: CGContext, _ colors: [NSColor], _ locs: [CGFloat], from: CGPoint, to: CGPoint, radius: CGFloat) {
        let cg = colors.map { $0.cgColor } as CFArray
        guard let g = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: cg, locations: locs) else { return }
        ctx.drawRadialGradient(g, startCenter: from, startRadius: 0, endCenter: to, endRadius: radius, options: [.drawsAfterEndLocation])
    }

    private func linear(_ ctx: CGContext, _ colors: [NSColor], from: CGPoint, to: CGPoint) {
        let cg = colors.map { $0.cgColor } as CFArray
        guard let g = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: cg, locations: nil) else { return }
        ctx.drawLinearGradient(g, start: from, end: to, options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
    }

    private func text(_ s: String, _ rect: NSRect, size: CGFloat, weight: NSFont.Weight = .regular, color: NSColor = .white, align: NSTextAlignment = .center) {
        let st = NSMutableParagraphStyle()
        st.alignment = align
        st.lineBreakMode = .byTruncatingTail
        let attrs: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: size, weight: weight), .foregroundColor: color, .paragraphStyle: st]
        let h = (s as NSString).size(withAttributes: attrs).height
        (s as NSString).draw(in: NSRect(x: rect.minX, y: rect.minY + (rect.height - h) / 2, width: rect.width, height: h), withAttributes: attrs)
    }

    private func drawChecker(_ ctx: CGContext, at c: CGPoint, black: Bool, scale: CGFloat = 1, alpha: CGFloat = 1, lift: CGFloat = 0, glow: NSColor? = nil) {
        let r = rad * scale
        ctx.saveGState()
        ctx.setAlpha(alpha)
        ctx.setFillColor(NSColor.black.withAlphaComponent(0.35).cgColor)
        ctx.fillEllipse(in: CGRect(x: c.x - r + 2 + lift * 0.4, y: c.y - r + 4 + lift * 0.9, width: 2 * r, height: 2 * r))
        ctx.translateBy(x: c.x, y: c.y - lift)
        let rect = CGRect(x: -r, y: -r, width: 2 * r, height: 2 * r)
        ctx.saveGState()
        ctx.addEllipse(in: rect)
        ctx.clip()
        if black {
            radial(ctx, [rgb(0.40, 0.30, 0.26), rgb(0.14, 0.10, 0.09), rgb(0.03, 0.02, 0.02)], [0, 0.55, 1], from: CGPoint(x: -r * 0.35, y: -r * 0.4), to: .zero, radius: r * 1.1)
        } else {
            radial(ctx, [rgb(1, 0.99, 0.95), rgb(0.93, 0.88, 0.76), rgb(0.66, 0.58, 0.44)], [0, 0.55, 1], from: CGPoint(x: -r * 0.35, y: -r * 0.4), to: .zero, radius: r * 1.1)
        }
        ctx.restoreGState()
        // внутренний ободок
        ctx.setStrokeColor(NSColor(white: black ? 1 : 0, alpha: black ? 0.16 : 0.2).cgColor)
        ctx.setLineWidth(1.5)
        ctx.strokeEllipse(in: rect.insetBy(dx: r * 0.26, dy: r * 0.26))
        ctx.saveGState()
        ctx.addEllipse(in: rect)
        ctx.clip()
        radial(ctx, [NSColor.white.withAlphaComponent(black ? 0.30 : 0.6), NSColor.white.withAlphaComponent(0)], [0, 1],
               from: CGPoint(x: -r * 0.32, y: -r * 0.42), to: CGPoint(x: -r * 0.32, y: -r * 0.42), radius: r * 0.5)
        ctx.restoreGState()
        ctx.setStrokeColor(NSColor.black.withAlphaComponent(black ? 0.7 : 0.35).cgColor)
        ctx.setLineWidth(1)
        ctx.strokeEllipse(in: rect.insetBy(dx: 0.5, dy: 0.5))
        if let g = glow {
            ctx.setStrokeColor(g.cgColor)
            ctx.setLineWidth(3)
            ctx.strokeEllipse(in: rect.insetBy(dx: -2.5, dy: -2.5))
        }
        ctx.restoreGState()
    }

    /// ground — точка на поле под кубиком, h — высота над полем (в полёте кубик выше, крупнее, а тень бледнее и шире)
    private func drawDie(_ ctx: CGContext, ground: CGPoint, height h: CGFloat, value: Int, angle: CGFloat, alpha: CGFloat) {
        let s: CGFloat = 46
        ctx.saveGState()
        ctx.setAlpha(alpha)
        let r = CGRect(x: -s / 2, y: -s / 2, width: s, height: s)
        let path = CGPath(roundedRect: r, cornerWidth: 9, cornerHeight: 9, transform: nil)
        ctx.saveGState()
        ctx.translateBy(x: ground.x + 4 + h * 0.12, y: ground.y + 6)
        ctx.rotate(by: angle)
        let sc = 1 + h / 170
        ctx.scaleBy(x: sc, y: sc)
        ctx.addPath(path)
        ctx.setFillColor(NSColor.black.withAlphaComponent(0.32 * (1 - min(0.7, h / 110))).cgColor)
        ctx.fillPath()
        ctx.restoreGState()
        ctx.translateBy(x: ground.x, y: ground.y - h)
        let k = 1 + h / 300
        ctx.scaleBy(x: k, y: k)
        ctx.rotate(by: angle)
        ctx.saveGState()
        ctx.addPath(path)
        ctx.clip()
        linear(ctx, [rgb(1, 0.99, 0.95), rgb(0.86, 0.82, 0.72)], from: CGPoint(x: -s / 2, y: -s / 2), to: CGPoint(x: s / 2, y: s / 2))
        ctx.restoreGState()
        ctx.addPath(path)
        ctx.setStrokeColor(NSColor.black.withAlphaComponent(0.4).cgColor)
        ctx.setLineWidth(1)
        ctx.strokePath()
        let pips: [[(Int, Int)]] = [[(0, 0)], [(-1, -1), (1, 1)], [(-1, -1), (0, 0), (1, 1)], [(-1, -1), (1, -1), (-1, 1), (1, 1)],
                                    [(-1, -1), (1, -1), (0, 0), (-1, 1), (1, 1)], [(-1, -1), (1, -1), (-1, 0), (1, 0), (-1, 1), (1, 1)]]
        let pr = s * (value == 1 ? 0.12 : 0.085)
        ctx.setFillColor((value == 1 ? rgb(0.75, 0.12, 0.12) : rgb(0.1, 0.09, 0.09)).cgColor)
        for (cx, cy) in pips[max(1, min(6, value)) - 1] {
            ctx.fillEllipse(in: CGRect(x: CGFloat(cx) * s * 0.27 - pr, y: CGFloat(cy) * s * 0.27 - pr, width: 2 * pr, height: 2 * pr))
        }
        ctx.restoreGState()
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        let now = CACurrentMediaTime()
        linear(ctx, [rgb(0.20, 0.22, 0.26), rgb(0.07, 0.08, 0.10)], from: .zero, to: CGPoint(x: 0, y: bounds.height))
        ctx.saveGState()
        ctx.translateBy(x: off.x, y: off.y)
        defer { ctx.restoreGState() }
        drawHeader(ctx)
        drawSoundButton()
        drawStatus()
        drawRotButton()
        ctx.saveGState()
        ctx.translateBy(x: scrC.x, y: scrC.y)
        ctx.rotate(by: rotAngle)
        ctx.translateBy(x: -fieldC.x, y: -fieldC.y)
        drawBoard(ctx)
        drawCheckers(ctx, now)
        drawDice(ctx, now)
        ctx.restoreGState()

        let titles = buttonTitles()
        for (k, r) in buttonRects().enumerated() {
            let path = NSBezierPath(roundedRect: r, xRadius: 9, yRadius: 9)
            NSColor(white: 1, alpha: hoverButton == k ? 0.20 : 0.11).setFill()
            path.fill()
            NSColor(white: 1, alpha: 0.16).setStroke()
            path.lineWidth = 1
            path.stroke()
            let dim = (twoPlayers && (k == 2 || k == 3)) || (k == 0 && !canRoll)
            text(titles[k], r.insetBy(dx: 4, dy: 0), size: 13, weight: .medium, color: dim ? NSColor(white: 1, alpha: 0.3) : .white)
        }
        if !twoPlayers {
            let rec = UserDefaults.standard.array(forKey: "nardy.stats.\(level)") as? [Int] ?? [0, 0]
            let r2 = rec.count >= 2 ? rec : [0, 0]
            text(String(format: T("Побед: %d · Поражений: %d"), r2[0], r2[1]), NSRect(x: 30, y: designH - 38, width: designW - 60, height: 22), size: 12.5, color: NSColor(white: 1, alpha: 0.55))
        }
        if let w = winner { drawResult(w) }
    }

    private func drawStatus() {
        var s = message
        if s.isEmpty && winner == nil {
            if canRoll { s = T("Бросьте кубики — пробел") }
            else if twoPlayers { s = turn == 0 ? T("Ход белых") : T("Ход чёрных") }
            else if isComputer { s = T("Компьютер думает…") }
            else if phase == .moving {
                let bearOff = sel != nil && plans.contains { $0[0].from == sel! && $0[0].from + $0[0].die >= 24 }
                s = sel == nil ? T("Выберите фишку") : (bearOff ? T("Нажмите ещё раз — фишка уйдёт с поля") : T("Выберите, куда пойти"))
            }
        }
        text(s, NSRect(x: 30, y: 66, width: designW - 60, height: 26), size: 15, weight: .medium, color: NSColor(white: 1, alpha: 0.9))
    }

    private func drawRotButton() {
        let r = rotRect
        let path = NSBezierPath(ovalIn: r)
        NSColor(white: 1, alpha: hoverRot ? 0.20 : 0.10).setFill()
        path.fill()
        NSColor(white: 1, alpha: 0.16).setStroke()
        path.lineWidth = 1
        path.stroke()
        guard let sym = NSImage(systemSymbolName: "arrow.counterclockwise", accessibilityDescription: nil) else { return }
        let sz = NSSize(width: 13, height: 14)
        let tinted = NSImage(size: sz)
        tinted.lockFocus()
        sym.draw(in: NSRect(origin: .zero, size: sz))
        NSColor(white: 1, alpha: 0.9).set()
        NSRect(origin: .zero, size: sz).fill(using: .sourceAtop)
        tinted.unlockFocus()
        tinted.draw(in: NSRect(x: r.midX - sz.width / 2, y: r.midY - sz.height / 2, width: sz.width, height: sz.height),
                    from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
    }

    private func drawSoundButton() {
        let r = soundRect
        let path = NSBezierPath(ovalIn: r)
        NSColor(white: 1, alpha: hoverSound ? 0.20 : 0.10).setFill()
        path.fill()
        NSColor(white: 1, alpha: 0.16).setStroke()
        path.lineWidth = 1
        path.stroke()
        let name = NdSound.enabled ? "speaker.wave.2.fill" : "speaker.slash.fill"
        guard let sym = NSImage(systemSymbolName: name, accessibilityDescription: nil) else { return }
        let sz = NSSize(width: 15, height: 13)
        let tinted = NSImage(size: sz)
        tinted.lockFocus()
        sym.draw(in: NSRect(origin: .zero, size: sz))
        NSColor(white: 1, alpha: NdSound.enabled ? 0.9 : 0.5).set()
        NSRect(origin: .zero, size: sz).fill(using: .sourceAtop)
        tinted.unlockFocus()
        tinted.draw(in: NSRect(x: r.midX - sz.width / 2, y: r.midY - sz.height / 2, width: sz.width, height: sz.height),
                    from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
    }

    private func drawHeader(_ ctx: CGContext) {
                for k in 0..<2 {
            let s = k == 0 ? leftSide : leftSide ^ 1
            let r = chipRect(k == 0)
            let active = winner == nil && turn == s
            let path = NSBezierPath(roundedRect: r, xRadius: 14, yRadius: 14)
            NSColor(white: 1, alpha: active ? 0.13 : 0.06).setFill()
            path.fill()
            (active ? rgb(0.45, 0.85, 0.6, 0.9) : NSColor(white: 1, alpha: 0.12)).setStroke()
            path.lineWidth = active ? 2 : 1
            path.stroke()
            drawChecker(ctx, at: CGPoint(x: r.minX + 34, y: r.midY), black: s == 1, scale: 1.2)
            text(twoPlayers ? (s == 0 ? T("Белые") : T("Чёрные")) : (s == human ? T("Вы") : T("Компьютер")), NSRect(x: r.minX + 66, y: r.minY + 5, width: 165, height: 20), size: 13, weight: .semibold, color: NSColor(white: 1, alpha: 0.85), align: .left)
            text(String(format: T("Снято: %d"), st.off[s]), NSRect(x: r.minX + 66, y: r.minY + 26, width: 165, height: 22), size: 15, weight: .bold, color: .white, align: .left)
        }
    }

    private func drawBoard(_ ctx: CGContext) {
        let inner = NSRect(x: x0, y: y0, width: sw * 12 + bar, height: bh)
        let frameRect = inner.insetBy(dx: -16, dy: -16)
        ctx.saveGState()
        ctx.setShadow(offset: CGSize(width: 0, height: 8), blur: 18, color: NSColor.black.withAlphaComponent(0.55).cgColor)
        let fp = NSBezierPath(roundedRect: frameRect, xRadius: 16, yRadius: 16)
        NSGradient(colors: [rgb(0.30, 0.18, 0.09), rgb(0.17, 0.095, 0.045), rgb(0.24, 0.14, 0.07)])?.draw(in: fp, angle: 45)
        ctx.restoreGState()
        rgb(1, 1, 1, 0.14).setStroke()
        fp.lineWidth = 1.2
        fp.stroke()

        // поле
        ctx.saveGState()
        ctx.addRect(inner)
        ctx.clip()
        linear(ctx, [rgb(0.46, 0.31, 0.20), rgb(0.36, 0.23, 0.14)], from: CGPoint(x: 0, y: inner.minY), to: CGPoint(x: 0, y: inner.maxY))
        ctx.restoreGState()
        let triH = bh / 2 - 16
        for i in 0..<12 {
            for top in [true, false] {
                let dark = (i % 2 == 0) == top
                let col = dark ? rgb(0.60, 0.17, 0.14) : rgb(0.86, 0.74, 0.54)
                let x = slotX(i)
                let by = top ? y0 : y0 + bh
                let ty = top ? y0 + triH : y0 + bh - triH
                ctx.saveGState()
                ctx.move(to: CGPoint(x: x + 2, y: by))
                ctx.addLine(to: CGPoint(x: x + sw - 2, y: by))
                ctx.addLine(to: CGPoint(x: x + sw / 2, y: ty))
                ctx.closePath()
                ctx.clip()
                linear(ctx, [col, col.blended(withFraction: 0.5, of: .black) ?? col], from: CGPoint(x: x, y: by), to: CGPoint(x: x, y: ty))
                ctx.restoreGState()
            }
        }
        // средняя планка
        let barRect = CGRect(x: x0 + 6 * sw, y: y0, width: bar, height: bh)
        ctx.saveGState()
        ctx.addRect(barRect)
        ctx.clip()
        linear(ctx, [rgb(0.24, 0.14, 0.07), rgb(0.13, 0.07, 0.035), rgb(0.24, 0.14, 0.07)], from: CGPoint(x: barRect.minX, y: 0), to: CGPoint(x: barRect.maxX, y: 0))
        ctx.restoreGState()
        // метки голов: белые — справа сверху, чёрные — слева снизу
        ctx.setFillColor(rgb(0.95, 0.8, 0.4, 0.9).cgColor)
        for (x, y) in [(slotX(11) + sw / 2, y0 - 8), (slotX(0) + sw / 2, y0 + bh + 8)] {
            ctx.fillEllipse(in: CGRect(x: x - 4, y: y - 4, width: 8, height: 8))
        }
    }

    private func drawCheckers(_ ctx: CGContext, _ now: CFTimeInterval) {
        let firsts = (phase == .moving && !isComputer && anim == nil) ? plans.map { $0[0] } : []
        let movable = Set(firsts.map { $0.from })
        for s in 0..<2 {
            for pp in 0..<24 {
                var n = st.p[s * 24 + pp]
                guard n > 0 else { continue }
                let ring = ringOf(s, pp)
                if let a = anim, a.ring == ring, a.side == s { n -= 1 }
                let shown = max(0, n)
                for k in 0..<shown {
                    let isTop = k == shown - 1
                    var glow: NSColor? = nil
                    if isTop && s == turn && pp == sel && movable.contains(pp) { glow = rgb(0.45, 0.9, 0.6, 0.95) }
                    drawChecker(ctx, at: stackPoint(ring: ring, index: k, count: n), black: s == 1, glow: glow)
                }
            }
        }
        // подсказки: куда можно пойти выбранной шашкой
        if let f = sel, phase == .moving {
            for m in firsts where m.from == f && m.from + m.die < 24 {
                let dest = m.from + m.die
                let r = ringOf(turn, dest)
                let n = st.p[turn * 24 + dest]
                drawChecker(ctx, at: stackPoint(ring: r, index: n, count: n + 1), black: turn == 1, alpha: 0.18)
            }
        }
        // летящая шашка
        if let a = anim {
            let t = min(1, max(0, (now - a.start) / 0.34))
            let e = t < 0.5 ? 2 * t * t : 1 - pow(-2 * t + 2, 2) / 2
            let pt = CGPoint(x: a.from.x + (a.to.x - a.from.x) * CGFloat(e), y: a.from.y + (a.to.y - a.from.y) * CGFloat(e))
            let lift = CGFloat(sin(Double.pi * t)) * 34
            let alpha: CGFloat = a.ring == nil ? CGFloat(1 - max(0, (t - 0.6) / 0.4)) : 1
            drawChecker(ctx, at: pt, black: a.side == 1, scale: 1 + 0.15 * CGFloat(sin(Double.pi * t)), alpha: alpha, lift: lift)
        }
    }

    private func drawDice(_ ctx: CGContext, _ now: CFTimeInterval) {
        guard !dice.isEmpty else { return }
        let dbl = dice.count == 4
        let usedCount = used.filter { $0 }.count
        for j in 0..<2 {
            if phase == .rolling {
                // кубик влетает с края, замедляется и трижды подскакивает (всё ниже), вращаясь; грани мелькают всё реже
                let t = CGFloat(min(1, max(0, (now - rollStart - 0.06 * Double(j)) / 1.0)))
                let e = CGFloat(1 - pow(1 - Double(t), 2.4))
                let g = CGPoint(x: diceStart[j].x + (dicePos[j].x - diceStart[j].x) * e, y: diceStart[j].y + (dicePos[j].y - diceStart[j].y) * e)
                let arcs: [(CGFloat, CGFloat, CGFloat)] = [(0, 0.42, 70), (0.42, 0.72, 30), (0.72, 0.9, 10)]
                var h: CGFloat = 0
                for (a, b, hh) in arcs where t >= a && t < b { let u = (t - a) / (b - a); h = hh * 4 * u * (1 - u) }
                let angle = diceSpin[j] * (1 - e) + diceTilt[j]
                let fc = 22 * (Double(t) - Double(t * t) * 0.45)
                let face = t < 0.9 ? (Int(fc) + j * 3) % 6 + 1 : dice[j]
                drawDie(ctx, ground: g, height: h, value: face, angle: angle, alpha: 1)
            } else {
                // при дубле ходов четыре: первый кубик тускнеет после двух, второй — после четырёх
                let spent = dbl ? (j == 0 ? usedCount >= 2 : usedCount >= 4) : (used.count > j && used[j])
                drawDie(ctx, ground: dicePos[j], height: 0, value: dice[j], angle: diceTilt[j], alpha: spent ? 0.35 : 1)
            }
        }
        if dbl && phase != .rolling && !remaining.isEmpty {
            let mid = CGPoint(x: (dicePos[0].x + dicePos[1].x) / 2, y: max(dicePos[0].y, dicePos[1].y))
            text("×\(remaining.count)", NSRect(x: mid.x - 40, y: mid.y + 32, width: 80, height: 22), size: 15, weight: .bold, color: NSColor(white: 1, alpha: 0.85))
        }
    }

    private func drawResult(_ w: Int) {
        let r = NSRect(x: designW / 2 - 220, y: scrC.y - 95, width: 440, height: 190)
        let p = NSBezierPath(roundedRect: r, xRadius: 20, yRadius: 20)
        NSColor.black.withAlphaComponent(0.8).setFill()
        p.fill()
        NSColor(white: 1, alpha: 0.25).setStroke()
        p.lineWidth = 1.2
        p.stroke()
        let win = twoPlayers || w == human
        let title = twoPlayers ? (w == 0 ? T("Победили белые") : T("Победили чёрные")) : (w == human ? T("Вы победили!") : T("Вы проиграли"))
        text(title, NSRect(x: r.minX, y: r.minY + 22, width: r.width, height: 50), size: 34, weight: .bold, color: win ? rgb(0.55, 0.95, 0.65) : rgb(1, 0.6, 0.55))
        if mars { text(T("Марс — соперник ничего не снял!"), NSRect(x: r.minX, y: r.minY + 82, width: r.width, height: 30), size: 17, weight: .medium, color: .white) }
        text(T("Новая игра") + " — N", NSRect(x: r.minX, y: r.minY + 142, width: r.width, height: 26), size: 13, color: NSColor(white: 1, alpha: 0.6))
    }
}

final class NardyWindowController: NSObject, NSWindowDelegate {
    static let shared = NardyWindowController()
    private var window: NSWindow?
    private var game: NardyView?

    func show() {
        if window == nil {
            let v = NardyView(frame: NSRect(x: 0, y: 0, width: 680, height: 858))
            let size = v.designSize
            v.frame = NSRect(origin: .zero, size: size)
            let w = NSWindow(contentRect: NSRect(origin: .zero, size: size),
                             styleMask: [.titled, .closable, .miniaturizable, .resizable],
                             backing: .buffered, defer: false)
            w.isReleasedWhenClosed = false
            w.contentView = v
            w.contentMinSize = NSSize(width: v.designSize.width, height: v.designSize.height)
            w.collectionBehavior = [.fullScreenPrimary]
            w.delegate = self
            if !w.setFrameUsingName("NardyWindow7") { w.center() }
            w.setFrameAutosaveName("NardyWindow7")
            window = w
            game = v
            NotificationCenter.default.addObserver(self, selector: #selector(languageChanged), name: .languageChanged, object: nil)
        }
        window?.title = T("Нарды")
        NSApp.windows.compactMap { $0 as? PopupWindow }.forEach { $0.orderOut(nil) }
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
        if let g = game { window?.makeFirstResponder(g) }
    }

    @objc private func languageChanged() {
        game?.needsDisplay = true
        window?.title = T("Нарды")
    }
}
