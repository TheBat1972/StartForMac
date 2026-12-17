// «Передохни»: Шашки — русские шашки 8×8 с компьютером или вдвоём.
// Правила: ходят по тёмным клеткам; простая шашка ходит вперёд на клетку, а бьёт и вперёд, и назад; бить обязательно, серию ударов
// нужно довести до конца; дойдя до последней горизонтали (в том числе в серии ударов), шашка становится дамкой и продолжает бить уже как дамка;
// дамка ходит и бьёт по диагонали на любое расстояние; побитые шашки снимаются после окончания хода, через одну шашку дважды не прыгают.
// Проигрывает тот, у кого нет ходов. Ничья: три одинаковых положения или 40 ходов подряд без взятий и без хода простой шашкой.
// Компьютер: три уровня (глубина перебора с альфа-бета отсечением, продление при обязательном взятии, ограничение по времени).
// Доску можно поворачивать на 90° (как в нардах), шашки ходят и бьют с анимацией, ходы озвучены (звук синтезируется кодом).
import AppKit

// MARK: - Правила

private struct CkMove {
    var path: [Int]
    var caps: [Int]
    var from: Int { return path[0] }
    var to: Int { return path[path.count - 1] }
}

private let ckDirs: [(Int, Int)] = [(-1, -1), (-1, 1), (1, -1), (1, 1)]
private let ckRays: [[[Int]]] = (0..<64).map { (sq: Int) -> [[Int]] in
    return ckDirs.map { (d: (Int, Int)) -> [Int] in
        var a: [Int] = []
        var r = sq / 8 + d.0
        var c = sq % 8 + d.1
        while r >= 0 && r < 8 && c >= 0 && c < 8 { a.append(r * 8 + c); r += d.0; c += d.1 }
        return a
    }
}

/// Шашка стороны side (0 — белые, 1 — чёрные)
@inline(__always) private func ckMine(_ p: Int8, _ side: Int) -> Bool { return p != 0 && (p > 0) == (side == 0) }
@inline(__always) private func ckEnemy(_ p: Int8, _ side: Int) -> Bool { return p != 0 && (p > 0) != (side == 0) }

/// Серии ударов из клетки sq (шашка с неё уже снята с поля); побитые шашки лежат на поле до конца хода и мешают, но второй раз их бить нельзя
private func ckCapRec(_ b: inout [Int8], _ sq: Int, _ king: Bool, _ side: Int, _ caps: [Int], _ path: [Int]) -> [CkMove] {
    var out: [CkMove] = []
    for d in 0..<4 {
        let ray = ckRays[sq][d]
        if !king {
            if ray.count < 2 { continue }
            let m = ray[0], n = ray[1]
            if ckEnemy(b[m], side) && !caps.contains(m) && b[n] == 0 {
                let promo = side == 0 ? (n / 8 == 0) : (n / 8 == 7)
                let sub = ckCapRec(&b, n, promo, side, caps + [m], path + [n])
                if sub.isEmpty { out.append(CkMove(path: path + [n], caps: caps + [m])) } else { out += sub }
            }
        } else {
            var i = 0
            while i < ray.count && b[ray[i]] == 0 { i += 1 }
            if i >= ray.count { continue }
            let m = ray[i]
            if !ckEnemy(b[m], side) || caps.contains(m) { continue }
            var terms: [CkMove] = []
            var anyCont = false
            var j = i + 1
            while j < ray.count && b[ray[j]] == 0 {
                let n = ray[j]
                let sub = ckCapRec(&b, n, true, side, caps + [m], path + [n])
                if sub.isEmpty { terms.append(CkMove(path: path + [n], caps: caps + [m])) } else { out += sub; anyCont = true }
                j += 1
            }
            if !anyCont { out += terms }
        }
    }
    return out
}

/// Все допустимые ходы стороны: если есть удар — только удары
private func ckGen(_ b: [Int8], _ side: Int) -> [CkMove] {
    var caps: [CkMove] = []
    var bb = b
    for sq in 0..<64 where ckMine(b[sq], side) {
        let p = b[sq]
        bb[sq] = 0
        caps += ckCapRec(&bb, sq, abs(p) == 2, side, [], [sq])
        bb[sq] = p
    }
    if !caps.isEmpty { return caps }
    var out: [CkMove] = []
    for sq in 0..<64 where ckMine(b[sq], side) {
        if abs(b[sq]) == 2 {
            for d in 0..<4 {
                for n in ckRays[sq][d] {
                    if b[n] != 0 { break }
                    out.append(CkMove(path: [sq, n], caps: []))
                }
            }
        } else {
            let dirs: [Int] = side == 0 ? [0, 1] : [2, 3]
            for d in dirs {
                if let n = ckRays[sq][d].first, b[n] == 0 { out.append(CkMove(path: [sq, n], caps: [])) }
            }
        }
    }
    return out
}

private func ckApply(_ b: [Int8], _ m: CkMove) -> [Int8] {
    var nb = b
    let p = nb[m.from]
    nb[m.from] = 0
    for c in m.caps { nb[c] = 0 }
    var np = p
    if abs(p) == 1 {
        let promoRow = p > 0 ? 0 : 7
        if m.path.contains(where: { $0 / 8 == promoRow }) { np = p * 2 }
    }
    nb[m.to] = np
    return nb
}

private func ckStart() -> [Int8] {
    var b = [Int8](repeating: 0, count: 64)
    for r in 0..<8 {
        for c in 0..<8 where (r + c) % 2 == 1 {
            if r < 3 { b[r * 8 + c] = -1 } else if r > 4 { b[r * 8 + c] = 1 }
        }
    }
    return b
}

// MARK: - Оценка и поиск

/// Оценка позиции для стороны side (чем больше, тем лучше ей)
private func ckEval(_ b: [Int8], _ side: Int) -> Int {
    var s = 0
    var wn = 0, bn = 0
    for sq in 0..<64 {
        let p = b[sq]
        if p == 0 { continue }
        let r = sq / 8, c = sq % 8
        let center = (c >= 2 && c <= 5 ? 3 : 0) + (r >= 2 && r <= 5 ? 3 : 0)
        var v: Int
        if abs(p) == 1 {
            let adv = p > 0 ? 7 - r : r
            v = 100 + adv * 5 + center
            if (p > 0 && r == 7) || (p < 0 && r == 0) { v += 7 }       // задняя горизонталь держит дамок соперника
            if c == 0 || c == 7 { v -= 2 }
        } else {
            v = 320 + center * 2
            if r + c == 7 { v += 10 }                                  // большак
        }
        if p > 0 { wn += 1; s += v } else { bn += 1; s -= v }
    }
    // у кого больше — тот стремится к размену, у кого меньше — к ничьей
    let diff = s
    if wn + bn <= 8 && diff != 0 { s += diff > 0 ? (12 - wn - bn) * 2 : -(12 - wn - bn) * 2 }
    return side == 0 ? s : -s
}

private final class CkSearcher {
    var deadline: CFAbsoluteTime = 0
    var aborted = false
    var nodes = 0

    func search(_ b: [Int8], _ side: Int, _ depth: Int, _ alpha: Int, _ beta: Int, _ ply: Int) -> Int {
        nodes += 1
        if nodes & 1023 == 0 && CFAbsoluteTimeGetCurrent() > deadline { aborted = true }
        if aborted { return 0 }
        let moves = ckGen(b, side)
        if moves.isEmpty { return -(100000 - ply) }
        var d = depth
        if d <= 0 {
            // при обязательном взятии позицию «в воздухе» не оцениваем
            if moves[0].caps.isEmpty || ply > 28 { return ckEval(b, side) }
            d = 1
        }
        var a = alpha
        var best = -1_000_000
        var ordered = moves
        if !moves[0].caps.isEmpty { ordered.sort { $0.caps.count > $1.caps.count } }
        for m in ordered {
            let sc = -search(ckApply(b, m), 1 - side, d - 1, -beta, -a, ply + 1)
            if aborted { return 0 }
            if sc > best { best = sc }
            if sc > a { a = sc }
            if a >= beta { break }
        }
        return best
    }

    func best(_ b: [Int8], _ side: Int, level: Int) -> CkMove? {
        let moves = ckGen(b, side)
        if moves.isEmpty { return nil }
        if moves.count == 1 { return moves[0] }
        let maxDepth: Int, limit: Double, noise: Int
        switch level {
        case 0:
            if Int.random(in: 0..<100) < 15 { return moves.randomElement() }
            maxDepth = 3; limit = 0.4; noise = 20
        case 1: maxDepth = 8; limit = 1.1; noise = 2
        default: maxDepth = 20; limit = 3.2; noise = 0
        }
        deadline = CFAbsoluteTimeGetCurrent() + limit
        aborted = false
        var ordered = moves
        var bestMove = moves[0]
        for depth in 1...maxDepth {
            var alpha = -1_000_000
            var cur = ordered[0]
            var scores: [(CkMove, Int)] = []
            for m in ordered {
                var sc = -search(ckApply(b, m), 1 - side, depth - 1, -1_000_000, -alpha, 1)
                if aborted { break }
                if noise > 0 { sc += Int.random(in: -noise...noise) }
                scores.append((m, sc))
                if sc > alpha { alpha = sc; cur = m }
            }
            if aborted { break }
            bestMove = cur
            scores.sort { $0.1 > $1.1 }
            ordered = scores.map { $0.0 }
            if alpha > 90000 || alpha < -90000 { break }
        }
        return bestMove
    }
}

// MARK: - Звук (синтезируется кодом: стук шашки по доске)

enum CkSound {
    private static func make(freq: Double, decay: Double, dur: Double, vol: Double, click: Double = 700) -> NSSound? {
        let rate = 22050.0
        let n = Int(rate * dur)
        var pcm = [Int16](repeating: 0, count: n)
        var seed: UInt32 = UInt32(freq) &* 2654435761
        var lp = 0.0
        for i in 0..<n {
            let t = Double(i) / rate
            seed = seed &* 1664525 &+ 1013904223
            let white = Double(seed >> 8) / Double(1 << 24) * 2 - 1
            lp += 0.12 * (white - lp)
            let v = (sin(2 * .pi * freq * t) * 0.8 * exp(-t * decay) + lp * 2.4 * exp(-t * click)) * vol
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
    private static let place: [NSSound] = [410, 435, 390].compactMap { make(freq: $0, decay: 70, dur: 0.11, vol: 0.5) }
    private static let capture: [NSSound] = [330, 350].compactMap { make(freq: $0, decay: 55, dur: 0.15, vol: 0.62, click: 420) }
    private static let crown: [NSSound] = [988].compactMap { make(freq: $0, decay: 7, dur: 0.42, vol: 0.22, click: 1500) }
    private static let win: [NSSound] = [660].compactMap { make(freq: $0, decay: 5, dur: 0.5, vol: 0.2, click: 1500) }
    private static let lose: [NSSound] = [196].compactMap { make(freq: $0, decay: 6, dur: 0.5, vol: 0.35, click: 900) }
    static var enabled = UserDefaults.standard.object(forKey: "checkers.sound") as? Bool ?? true

    private static func go(_ list: [NSSound]) {
        guard enabled, let s = list.randomElement()?.copy() as? NSSound else { return }
        s.play()
    }
    static func placed() { go(place) }
    static func captured() { go(capture) }
    static func crowned() { go(crown) }
    static func won() { go(win) }
    static func lost() { go(lose) }
}

// MARK: - Игра и окно

private struct CkAnim {
    var move: CkMove
    var piece: Int8
    var start: CFTimeInterval
    var segDur: Double
    var landed: Int
    var startPt: CGPoint?          // откуда шашка начинает движение, если её перетащили мышью (с места, где отпустили)
}

private struct CkSnap {
    var b: [Int8]
    var turn: Int
    var noProg: Int
    var cap: [Int]
    var lastFrom: Int?
    var lastTo: Int?
    var rep: [String: Int]
}

private final class CheckersView: NSView {
    override var isFlipped: Bool { return true }
    override var acceptsFirstResponder: Bool { return true }

    private var b: [Int8] = ckStart()
    private var turn = 0                                  // 0 — белые, 1 — чёрные
    private var legal: [CkMove] = []
    private var sel: Int?
    private var winner: Int?                              // 0/1 — победитель, -1 — ничья
    private var message = ""
    private var gen = 0
    private var noProg = 0
    private var cap = [0, 0]                              // сколько шашек взяла каждая сторона
    private var lastFrom: Int?
    private var lastTo: Int?
    private var rep: [String: Int] = [:]
    private var undoStack: [CkSnap] = []
    private var anim: CkAnim?
    private var promo: (sq: Int, start: CFTimeInterval)?
    private var human = UserDefaults.standard.object(forKey: "checkers.human") as? Int ?? 0
    private var twoPlayers = UserDefaults.standard.bool(forKey: "checkers.two")
    private var level = max(0, min(2, UserDefaults.standard.object(forKey: "checkers.level") as? Int ?? 1))
    private var hoverButton: Int?
    private var hoverSound = false
    private var hoverRot = false
    private var timer: Timer?
    private var dragSq: Int?
    private var dragging = false
    private var dragPt = CGPoint.zero
    private var downPt = CGPoint.zero

    // геометрия: поле нарисовано в фиксированном размере и стоит по центру окна (даже если окно больше, например во весь экран)
    private let sq: CGFloat = 74
    private let rad: CGFloat = 30
    private let y0: CGFloat = 118
    private var designW: CGFloat { return 680 }
    private var designH: CGFloat { return 820 }
    private var x0: CGFloat { return (designW - sq * 8) / 2 }
    private var fieldC: CGPoint { return CGPoint(x: designW / 2, y: y0 + sq * 4) }
    var designSize: NSSize { return NSSize(width: designW, height: designH) }
    private var off: CGPoint { return CGPoint(x: max(0, (bounds.width - designW) / 2), y: max(0, (bounds.height - designH) / 2)) }

    // поворот доски на 90° (против часовой стрелки), плавный
    private var rot = max(0, min(3, UserDefaults.standard.object(forKey: "checkers.rot") as? Int ?? 0))
    private var rotAngle: CGFloat = 0
    private var rotTarget: CGFloat = 0
    private var rotFrom: CGFloat = 0
    private var rotStart: CFTimeInterval = 0

    private func rv(_ v: CGPoint, _ k: Int) -> CGPoint {
        switch ((k % 4) + 4) % 4 {
        case 1: return CGPoint(x: -v.y, y: v.x)
        case 2: return CGPoint(x: -v.x, y: -v.y)
        case 3: return CGPoint(x: v.y, y: -v.x)
        default: return v
        }
    }
    private func toField(_ p: CGPoint) -> CGPoint {
        let v = rv(CGPoint(x: p.x - fieldC.x, y: p.y - fieldC.y), 4 - rot)
        return CGPoint(x: fieldC.x + v.x, y: fieldC.y + v.y)
    }
    private func loc(_ e: NSEvent) -> NSPoint {
        let q = convert(e.locationInWindow, from: nil)
        return NSPoint(x: q.x - off.x, y: q.y - off.y)
    }
    private func center(_ s: Int) -> CGPoint {
        return CGPoint(x: x0 + CGFloat(s % 8) * sq + sq / 2, y: y0 + CGFloat(s / 8) * sq + sq / 2)
    }
    private func squareAt(field p: CGPoint) -> Int? {
        let c = Int(floor((p.x - x0) / sq)), r = Int(floor((p.y - y0) / sq))
        if c < 0 || c > 7 || r < 0 || r > 7 { return nil }
        return r * 8 + c
    }

    private var soundRect: NSRect { return NSRect(x: designW / 2 - 13, y: 8, width: 26, height: 26) }
    private var rotRect: NSRect { return NSRect(x: designW / 2 - 13, y: 38, width: 26, height: 26) }
    private func chipRect(_ left: Bool) -> NSRect { return NSRect(x: left ? 30 : designW - 30 - 220, y: 10, width: 220, height: 50) }
    private func buttonRects() -> [NSRect] {
        let bw: CGFloat = 118, gap: CGFloat = 6
        let xs = (designW - (bw * 5 + gap * 4)) / 2
        return (0..<5).map { NSRect(x: xs + CGFloat($0) * (bw + gap), y: designH - 80, width: bw, height: 34) }
    }
    private func buttonTitles() -> [String] {
        let names = [T("Лёгкий"), T("Средний"), T("Сильный")]
        return [T("Новая игра"), T("Отменить ход"), names[level], human == 0 ? T("Белые") : T("Чёрные"), twoPlayers ? T("Вдвоём") : T("С компьютером")]
    }

    private var isComputer: Bool { return !twoPlayers && turn != human }
    private var mustCapture: Bool { return legal.first.map { !$0.caps.isEmpty } ?? false }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        rotAngle = CGFloat(rot) * .pi / 2
        rotTarget = rotAngle
        newGame()
    }
    required init?(coder: NSCoder) { fatalError() }

    // MARK: игра

    private func repKey() -> String { return b.map { String($0 + 2) }.joined() + "\(turn)" }

    func newGame() {
        gen += 1
        b = ckStart()
        turn = 0
        winner = nil
        message = ""
        noProg = 0
        cap = [0, 0]
        lastFrom = nil; lastTo = nil
        sel = nil; dragSq = nil; dragging = false
        anim = nil; promo = nil
        undoStack = []
        rep = [repKey(): 1]
        legal = ckGen(b, turn)
        needsDisplay = true
        scheduleComputer()
    }

    private func snapshot() -> CkSnap {
        return CkSnap(b: b, turn: turn, noProg: noProg, cap: cap, lastFrom: lastFrom, lastTo: lastTo, rep: rep)
    }

    private func undoMove() {
        if anim != nil || undoStack.isEmpty { return }
        gen += 1
        var snap: CkSnap?
        if twoPlayers {
            snap = undoStack.popLast()
        } else {
            while let s = undoStack.popLast() {
                snap = s
                if s.turn == human { break }
            }
        }
        guard let s = snap else { return }
        b = s.b; turn = s.turn; noProg = s.noProg; cap = s.cap; lastFrom = s.lastFrom; lastTo = s.lastTo; rep = s.rep
        winner = nil; message = ""; sel = nil; promo = nil
        legal = ckGen(b, turn)
        needsDisplay = true
        scheduleComputer()
    }

    private func scheduleComputer() {
        if winner != nil || !isComputer || anim != nil { return }
        let g = gen
        let board = b, side = turn, lv = level
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) { [weak self] in
            guard let self = self, g == self.gen else { return }
            DispatchQueue.global(qos: .userInitiated).async { [weak self] in
                let mv = CkSearcher().best(board, side, level: lv)
                DispatchQueue.main.async {
                    guard let self = self, g == self.gen, self.anim == nil, self.winner == nil, let m = mv else { return }
                    self.start(m)
                }
            }
        }
    }

    private func start(_ m: CkMove, dropAt: CGPoint? = nil) {
        undoStack.append(snapshot())
        if undoStack.count > 400 { undoStack.removeFirst() }
        sel = nil; dragSq = nil; dragging = false; message = ""
        let seg = m.caps.isEmpty ? 0.28 : 0.24
        anim = CkAnim(move: m, piece: b[m.from], start: CACurrentMediaTime(), segDur: seg, landed: 0, startPt: dropAt)
        startTimer()
        needsDisplay = true
    }

    private func finishMove(_ m: CkMove) {
        let mover = turn
        let before = b[m.from]
        b = ckApply(b, m)
        let crowned = abs(before) == 1 && abs(b[m.to]) == 2
        cap[mover] += m.caps.count
        noProg = (!m.caps.isEmpty || abs(before) == 1) ? 0 : noProg + 1
        lastFrom = m.from; lastTo = m.to
        anim = nil
        if crowned { promo = (m.to, CACurrentMediaTime()); CkSound.crowned() }
        turn = 1 - turn
        let key = repKey()
        rep[key, default: 0] += 1
        legal = ckGen(b, turn)
        if legal.isEmpty {
            winner = mover
            recordResult()
        } else if rep[key, default: 0] >= 3 || noProg >= 40 {
            winner = -1
        }
        needsDisplay = true
        scheduleComputer()
    }

    private func recordResult() {
        guard let w = winner, w >= 0 else { return }
        if twoPlayers { CkSound.won(); return }
        let win = w == human
        var rec = UserDefaults.standard.array(forKey: "checkers.stats.\(level)") as? [Int] ?? [0, 0]
        if rec.count < 2 { rec = [0, 0] }
        rec[win ? 0 : 1] += 1
        UserDefaults.standard.set(rec, forKey: "checkers.stats.\(level)")
        if win { CkSound.won() } else { CkSound.lost() }
    }

    // MARK: анимация

    private func startTimer() {
        if timer != nil { return }
        timer = Timer.scheduledTimer(withTimeInterval: 1.0 / 60.0, repeats: true) { [weak self] _ in self?.tick() }
    }

    private func tick() {
        let now = CACurrentMediaTime()
        if var a = anim {
            let e = now - a.start
            let n = a.move.path.count - 1
            while a.landed < n && e >= Double(a.landed + 1) * a.segDur {
                if a.move.caps.isEmpty { CkSound.placed() } else { CkSound.captured() }
                a.landed += 1
            }
            anim = a
            if a.landed >= n { finishMove(a.move) }
        }
        if let p = promo, now - p.start > 0.8 { promo = nil }
        var turning = false
        if rotAngle != rotTarget {
            let t = min(1, (now - rotStart) / 0.5)
            let e = CGFloat(0.5 - 0.5 * cos(Double.pi * t))
            rotAngle = t >= 1 ? rotTarget : rotFrom + (rotTarget - rotFrom) * e
            turning = t < 1
        } else if rotTarget < 0 {
            rotTarget += 2 * .pi
            rotAngle = rotTarget
        }
        needsDisplay = true
        if anim == nil && promo == nil && !turning { timer?.invalidate(); timer = nil }
    }

    private func rotateBy(_ k: Int) {
        if k % 4 == 0 { return }
        rot = (rot - k + 400) % 4
        UserDefaults.standard.set(rot, forKey: "checkers.rot")
        rotFrom = rotAngle
        rotStart = CACurrentMediaTime()
        rotTarget -= CGFloat(k) * .pi / 2
        startTimer()
        needsDisplay = true
    }

    private func rotateBoard() { rotateBy(1) }

    private func toggleSound() {
        CkSound.enabled.toggle()
        UserDefaults.standard.set(CkSound.enabled, forKey: "checkers.sound")
        needsDisplay = true
    }

    // MARK: кнопки, мышь, клавиши

    private func press(_ k: Int) {
        switch k {
        case 0: newGame()
        case 1: undoMove()
        case 2:
            if twoPlayers { return }
            level = (level + 1) % 3
            UserDefaults.standard.set(level, forKey: "checkers.level")
            newGame()
        case 3:
            if twoPlayers { return }
            human ^= 1
            UserDefaults.standard.set(human, forKey: "checkers.human")
            rotateBy((rot - (human == 1 ? 2 : 0) + 4) % 4)      // свои шашки внизу
            newGame()
        default:
            twoPlayers.toggle()
            UserDefaults.standard.set(twoPlayers, forKey: "checkers.two")
            newGame()
        }
    }

    private var canMove: Bool { return anim == nil && winner == nil && !isComputer }

    private func tryMove(from f: Int, to t: Int, dropAt: CGPoint? = nil) -> Bool {
        let cands = legal.filter { $0.from == f && $0.to == t }
        guard let m = cands.max(by: { $0.caps.count < $1.caps.count }) else { return false }
        start(m, dropAt: dropAt)
        return true
    }

    override func mouseDown(with e: NSEvent) {
        let ps = loc(e)
        if soundRect.contains(ps) { toggleSound(); return }
        if rotRect.contains(ps) { rotateBoard(); return }
        for (k, r) in buttonRects().enumerated() where r.contains(ps) { press(k); return }
        if winner != nil { newGame(); return }
        guard canMove else { return }
        message = ""
        let fp = toField(ps)
        guard let s = squareAt(field: fp) else { sel = nil; needsDisplay = true; return }
        if let f = sel, tryMove(from: f, to: s) { return }
        if legal.contains(where: { $0.from == s }) {
            sel = s
            dragSq = s
            downPt = fp
            dragPt = fp
            dragging = false
        } else {
            sel = nil
            if ckMine(b[s], turn) && mustCapture { message = T("Нужно бить") }
        }
        needsDisplay = true
    }

    override func mouseDragged(with e: NSEvent) {
        guard dragSq != nil else { return }
        let fp = toField(loc(e))
        if !dragging && hypot(fp.x - downPt.x, fp.y - downPt.y) > 7 { dragging = true }
        if dragging { dragPt = fp; needsDisplay = true }
    }

    override func mouseUp(with e: NSEvent) {
        defer { dragging = false; dragSq = nil; needsDisplay = true }
        guard dragging, let f = dragSq, canMove else { return }
        let fp = toField(loc(e))
        if let s = squareAt(field: fp), s != f { _ = tryMove(from: f, to: s, dropAt: fp) }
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
        if e.keyCode == 53 { undoMove(); return }
        let k = (e.charactersIgnoringModifiers ?? "").lowercased()
        switch k {
        case "n", "т": newGame()
        case "s", "ы": toggleSound()
        case "o", "щ": rotateBoard()
        case "u", "г", "z", "я": undoMove()
        case "m", "ь": press(4)
        default: super.keyDown(with: e)
        }
    }

    // MARK: рисование

    private func rgb(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, _ a: CGFloat = 1) -> NSColor { return NSColor(srgbRed: r, green: g, blue: b, alpha: a) }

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

    private func drawChecker(_ ctx: CGContext, at c: CGPoint, black: Bool, king: Bool, scale: CGFloat = 1, alpha: CGFloat = 1, lift: CGFloat = 0, glow: NSColor? = nil, upright: Bool = true) {
        let r = rad * scale
        ctx.saveGState()
        ctx.setAlpha(alpha)
        ctx.setFillColor(NSColor.black.withAlphaComponent(0.38).cgColor)
        ctx.fillEllipse(in: CGRect(x: c.x - r + 2 + lift * 0.4, y: c.y - r + 4 + lift * 0.9, width: 2 * r, height: 2 * r))
        ctx.translateBy(x: c.x, y: c.y - lift)
        let rect = CGRect(x: -r, y: -r, width: 2 * r, height: 2 * r)
        // «борт» шашки: чуть темнее и ниже основной грани — получается объём
        ctx.setFillColor((black ? rgb(0.02, 0.01, 0.01) : rgb(0.55, 0.47, 0.34)).cgColor)
        ctx.fillEllipse(in: rect.offsetBy(dx: 0, dy: 3))
        ctx.saveGState()
        ctx.addEllipse(in: rect)
        ctx.clip()
        if black {
            radial(ctx, [rgb(0.42, 0.31, 0.27), rgb(0.15, 0.10, 0.09), rgb(0.04, 0.03, 0.03)], [0, 0.55, 1], from: CGPoint(x: -r * 0.35, y: -r * 0.4), to: .zero, radius: r * 1.1)
        } else {
            radial(ctx, [rgb(1, 0.99, 0.95), rgb(0.94, 0.89, 0.77), rgb(0.68, 0.60, 0.46)], [0, 0.55, 1], from: CGPoint(x: -r * 0.35, y: -r * 0.4), to: .zero, radius: r * 1.1)
        }
        ctx.restoreGState()
        ctx.setStrokeColor(NSColor(white: black ? 1 : 0, alpha: black ? 0.18 : 0.22).cgColor)
        ctx.setLineWidth(1.5)
        ctx.strokeEllipse(in: rect.insetBy(dx: r * 0.2, dy: r * 0.2))
        ctx.strokeEllipse(in: rect.insetBy(dx: r * 0.42, dy: r * 0.42))
        ctx.saveGState()
        ctx.addEllipse(in: rect)
        ctx.clip()
        radial(ctx, [NSColor.white.withAlphaComponent(black ? 0.30 : 0.6), NSColor.white.withAlphaComponent(0)], [0, 1],
               from: CGPoint(x: -r * 0.32, y: -r * 0.42), to: CGPoint(x: -r * 0.32, y: -r * 0.42), radius: r * 0.55)
        ctx.restoreGState()
        ctx.setStrokeColor(NSColor.black.withAlphaComponent(black ? 0.75 : 0.4).cgColor)
        ctx.setLineWidth(1)
        ctx.strokeEllipse(in: rect.insetBy(dx: 0.5, dy: 0.5))
        if king {
            // золотая корона — всегда прямо, как бы ни была повёрнута доска
            ctx.saveGState()
            if upright { ctx.rotate(by: -rotAngle) }
            let s = r * 0.62
            let pts: [CGPoint] = [CGPoint(x: -1, y: 0.62), CGPoint(x: -1, y: -0.35), CGPoint(x: -0.5, y: 0.05), CGPoint(x: 0, y: -0.72),
                                  CGPoint(x: 0.5, y: 0.05), CGPoint(x: 1, y: -0.35), CGPoint(x: 1, y: 0.62)]
            let path = CGMutablePath()
            for (i, p) in pts.enumerated() {
                let q = CGPoint(x: p.x * s, y: p.y * s * 0.9)
                if i == 0 { path.move(to: q) } else { path.addLine(to: q) }
            }
            path.closeSubpath()
            ctx.addPath(path)
            ctx.setFillColor(rgb(0.98, 0.78, 0.22).cgColor)
            ctx.fillPath()
            ctx.addPath(path)
            ctx.setStrokeColor(rgb(0.45, 0.28, 0.02, 0.9).cgColor)
            ctx.setLineWidth(1.2)
            ctx.strokePath()
            ctx.restoreGState()
        }
        if let g = glow {
            ctx.setStrokeColor(g.cgColor)
            ctx.setLineWidth(3)
            ctx.strokeEllipse(in: rect.insetBy(dx: -2.5, dy: -2.5))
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
        drawRoundButton(soundRect, hoverSound, name: CkSound.enabled ? "speaker.wave.2.fill" : "speaker.slash.fill", size: NSSize(width: 15, height: 13), alpha: CkSound.enabled ? 0.9 : 0.5)
        drawRoundButton(rotRect, hoverRot, name: "arrow.counterclockwise", size: NSSize(width: 13, height: 14), alpha: 0.9)
        drawStatus()
        ctx.saveGState()
        ctx.translateBy(x: fieldC.x, y: fieldC.y)
        ctx.rotate(by: rotAngle)
        ctx.translateBy(x: -fieldC.x, y: -fieldC.y)
        drawBoard(ctx)
        drawPieces(ctx, now)
        ctx.restoreGState()

        let titles = buttonTitles()
        for (k, r) in buttonRects().enumerated() {
            let path = NSBezierPath(roundedRect: r, xRadius: 9, yRadius: 9)
            NSColor(white: 1, alpha: hoverButton == k ? 0.20 : 0.11).setFill()
            path.fill()
            NSColor(white: 1, alpha: 0.16).setStroke()
            path.lineWidth = 1
            path.stroke()
            let dim = (twoPlayers && (k == 2 || k == 3)) || (k == 1 && (undoStack.isEmpty || anim != nil))
            text(titles[k], r.insetBy(dx: 4, dy: 0), size: 13, weight: .medium, color: dim ? NSColor(white: 1, alpha: 0.3) : .white)
        }
        if !twoPlayers {
            var rec = UserDefaults.standard.array(forKey: "checkers.stats.\(level)") as? [Int] ?? [0, 0]
            if rec.count < 2 { rec = [0, 0] }
            text(String(format: T("Побед: %d · Поражений: %d"), rec[0], rec[1]), NSRect(x: 30, y: designH - 38, width: designW - 60, height: 22), size: 12.5, color: NSColor(white: 1, alpha: 0.55))
        }
        if let w = winner { drawResult(w) }
    }

    private func drawRoundButton(_ r: NSRect, _ hover: Bool, name: String, size sz: NSSize, alpha: CGFloat) {
        let path = NSBezierPath(ovalIn: r)
        NSColor(white: 1, alpha: hover ? 0.20 : 0.10).setFill()
        path.fill()
        NSColor(white: 1, alpha: 0.16).setStroke()
        path.lineWidth = 1
        path.stroke()
        guard let sym = NSImage(systemSymbolName: name, accessibilityDescription: nil) else { return }
        let tinted = NSImage(size: sz)
        tinted.lockFocus()
        sym.draw(in: NSRect(origin: .zero, size: sz))
        NSColor(white: 1, alpha: alpha).set()
        NSRect(origin: .zero, size: sz).fill(using: .sourceAtop)
        tinted.unlockFocus()
        tinted.draw(in: NSRect(x: r.midX - sz.width / 2, y: r.midY - sz.height / 2, width: sz.width, height: sz.height),
                    from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
    }

    private func drawStatus() {
        var s = message
        if s.isEmpty && winner == nil && anim == nil {
            if twoPlayers { s = turn == 0 ? T("Ход белых") : T("Ход чёрных") }
            else if isComputer { s = T("Компьютер думает…") }
            else if sel != nil { s = T("Выберите, куда пойти") }
            else { s = mustCapture ? T("Нужно бить") : T("Выберите шашку") }
            if twoPlayers && mustCapture { s += " · " + T("Нужно бить") }
        }
        text(s, NSRect(x: 30, y: 68, width: designW - 60, height: 26), size: 15, weight: .medium, color: NSColor(white: 1, alpha: 0.9))
    }

    private func drawHeader(_ ctx: CGContext) {
        for side in 0..<2 {
            let r = chipRect(side == 0)
            let active = winner == nil && turn == side
            let path = NSBezierPath(roundedRect: r, xRadius: 14, yRadius: 14)
            NSColor(white: 1, alpha: active ? 0.13 : 0.06).setFill()
            path.fill()
            (active ? rgb(0.45, 0.85, 0.6, 0.9) : NSColor(white: 1, alpha: 0.12)).setStroke()
            path.lineWidth = active ? 2 : 1
            path.stroke()
            drawChecker(ctx, at: CGPoint(x: r.minX + 30, y: r.midY - 2), black: side == 1, king: false, scale: 0.72, upright: false)
            let who = twoPlayers ? (side == 0 ? T("Белые") : T("Чёрные")) : (side == human ? T("Вы") : T("Компьютер"))
            text(who, NSRect(x: r.minX + 60, y: r.minY + 5, width: 150, height: 20), size: 13, weight: .semibold, color: NSColor(white: 1, alpha: 0.85), align: .left)
            text(String(format: T("Взято: %d"), cap[side]), NSRect(x: r.minX + 60, y: r.minY + 25, width: 150, height: 20), size: 14, weight: .bold, color: .white, align: .left)
        }
    }

    private func drawBoard(_ ctx: CGContext) {
        let inner = NSRect(x: x0, y: y0, width: sq * 8, height: sq * 8)
        let frame = inner.insetBy(dx: -15, dy: -15)
        ctx.saveGState()
        ctx.setShadow(offset: CGSize(width: 0, height: 8), blur: 18, color: NSColor.black.withAlphaComponent(0.55).cgColor)
        let fp = CGPath(roundedRect: frame, cornerWidth: 12, cornerHeight: 12, transform: nil)
        ctx.addPath(fp)
        ctx.setFillColor(rgb(0.30, 0.17, 0.09).cgColor)
        ctx.fillPath()
        ctx.restoreGState()
        ctx.saveGState()
        ctx.addPath(fp)
        ctx.clip()
        linear(ctx, [rgb(0.55, 0.36, 0.20), rgb(0.33, 0.19, 0.10), rgb(0.42, 0.26, 0.14)], from: CGPoint(x: frame.minX, y: frame.minY), to: CGPoint(x: frame.maxX, y: frame.maxY))
        ctx.restoreGState()
        ctx.setStrokeColor(NSColor(white: 1, alpha: 0.18).cgColor)
        ctx.setLineWidth(1)
        ctx.addPath(CGPath(roundedRect: frame.insetBy(dx: 0.5, dy: 0.5), cornerWidth: 12, cornerHeight: 12, transform: nil))
        ctx.strokePath()
        for r in 0..<8 {
            for c in 0..<8 {
                let rect = CGRect(x: x0 + CGFloat(c) * sq, y: y0 + CGFloat(r) * sq, width: sq, height: sq)
                if (r + c) % 2 == 0 {
                    ctx.saveGState(); ctx.clip(to: rect)
                    linear(ctx, [rgb(0.96, 0.89, 0.72), rgb(0.88, 0.78, 0.58)], from: CGPoint(x: rect.minX, y: rect.minY), to: CGPoint(x: rect.maxX, y: rect.maxY))
                    ctx.restoreGState()
                } else {
                    ctx.saveGState(); ctx.clip(to: rect)
                    linear(ctx, [rgb(0.50, 0.30, 0.17), rgb(0.36, 0.20, 0.10)], from: CGPoint(x: rect.minX, y: rect.minY), to: CGPoint(x: rect.maxX, y: rect.maxY))
                    ctx.restoreGState()
                }
            }
        }
        // тонкая внутренняя тень по краю поля
        ctx.setStrokeColor(NSColor.black.withAlphaComponent(0.5).cgColor)
        ctx.setLineWidth(2)
        ctx.stroke(inner.insetBy(dx: -1, dy: -1))
        // след последнего хода
        for s in [lastFrom, lastTo].compactMap({ $0 }) {
            let rc = CGRect(x: x0 + CGFloat(s % 8) * sq, y: y0 + CGFloat(s / 8) * sq, width: sq, height: sq)
            ctx.setFillColor(rgb(1, 0.85, 0.3, 0.28).cgColor)
            ctx.fill(rc)
        }
        // выбранная шашка и куда она может пойти
        if let f = sel, anim == nil, winner == nil {
            let rc = CGRect(x: x0 + CGFloat(f % 8) * sq, y: y0 + CGFloat(f / 8) * sq, width: sq, height: sq)
            ctx.setFillColor(rgb(0.4, 0.9, 0.55, 0.35).cgColor)
            ctx.fill(rc)
            var seen = Set<Int>()
            for m in legal where m.from == f && !seen.contains(m.to) {
                seen.insert(m.to)
                let c = center(m.to)
                if m.caps.isEmpty {
                    ctx.setFillColor(rgb(0.45, 0.95, 0.6, 0.85).cgColor)
                    ctx.fillEllipse(in: CGRect(x: c.x - 9, y: c.y - 9, width: 18, height: 18))
                } else {
                    ctx.setStrokeColor(rgb(1, 0.5, 0.35, 0.9).cgColor)
                    ctx.setLineWidth(3.5)
                    ctx.strokeEllipse(in: CGRect(x: c.x - 19, y: c.y - 19, width: 38, height: 38))
                    ctx.setFillColor(rgb(1, 0.5, 0.35, 0.55).cgColor)
                    ctx.fillEllipse(in: CGRect(x: c.x - 7, y: c.y - 7, width: 14, height: 14))
                }
            }
        }
    }

    private func drawPieces(_ ctx: CGContext, _ now: CFTimeInterval) {
        let movers: Set<Int> = (anim == nil && winner == nil && canMove && sel == nil && mustCapture) ? Set(legal.map { $0.from }) : []
        for s in 0..<64 where b[s] != 0 {
            if let a = anim, a.move.from == s { continue }
            if dragging && dragSq == s { continue }
            let p = b[s]
            var alpha: CGFloat = 1
            var scale: CGFloat = 1
            if let a = anim, let i = a.move.caps.firstIndex(of: s) {
                let e = now - a.start
                let t0 = (Double(i) + 0.55) * a.segDur
                if e >= t0 {
                    alpha = CGFloat(max(0, 1 - (e - t0) / 0.25))
                    scale = 1 - 0.25 * (1 - alpha)
                    if alpha <= 0 { continue }
                }
            }
            var glow: NSColor?
            if movers.contains(s) { glow = rgb(1, 0.6, 0.3, 0.8) }
            if sel == s && anim == nil { glow = rgb(1, 0.9, 0.35, 0.95) }
            drawChecker(ctx, at: center(s), black: p < 0, king: abs(p) == 2, scale: scale, alpha: alpha, glow: glow)
        }
        if let pr = promo {
            let t = CGFloat(min(1, (now - pr.start) / 0.8))
            let c = center(pr.sq)
            ctx.setStrokeColor(rgb(1, 0.85, 0.3, 0.9 * (1 - t)).cgColor)
            ctx.setLineWidth(4 * (1 - t) + 1)
            let rr = rad + 4 + 26 * t
            ctx.strokeEllipse(in: CGRect(x: c.x - rr, y: c.y - rr, width: 2 * rr, height: 2 * rr))
        }
        if let a = anim {
            let e = now - a.start
            let n = a.move.path.count - 1
            let s = min(n - 1, Int(e / a.segDur))
            var t = CGFloat(min(1, max(0, (e - Double(s) * a.segDur) / a.segDur)))
            t = t * t * (3 - 2 * t)
            var A = center(a.move.path[s])
            let B = center(a.move.path[s + 1])
            var extra: CGFloat = 0
            if s == 0, let sp = a.startPt { A = sp; extra = 7 * (1 - t) }     // начинаем с того места, где отпустили шашку
            let pos = CGPoint(x: A.x + (B.x - A.x) * t, y: A.y + (B.y - A.y) * t)
            let lift = sin(t * .pi) * (a.move.caps.isEmpty ? 8 : 16) + 5 + extra
            drawChecker(ctx, at: pos, black: a.piece < 0, king: abs(a.piece) == 2, lift: lift)
        } else if dragging, let f = dragSq, b[f] != 0 {
            drawChecker(ctx, at: dragPt, black: b[f] < 0, king: abs(b[f]) == 2, lift: 12, glow: rgb(1, 0.9, 0.35, 0.95))
        }
    }

    private func drawResult(_ w: Int) {
        let r = NSRect(x: designW / 2 - 220, y: fieldC.y - 85, width: 440, height: 170)
        let p = NSBezierPath(roundedRect: r, xRadius: 20, yRadius: 20)
        NSColor.black.withAlphaComponent(0.8).setFill()
        p.fill()
        NSColor(white: 1, alpha: 0.25).setStroke()
        p.lineWidth = 1.2
        p.stroke()
        var title: String
        var win = true
        if w < 0 { title = T("Ничья") }
        else if twoPlayers { title = w == 0 ? T("Победили белые") : T("Победили чёрные") }
        else { win = w == human; title = win ? T("Вы победили!") : T("Вы проиграли") }
        text(title, NSRect(x: r.minX, y: r.minY + 30, width: r.width, height: 50), size: 34, weight: .bold, color: w < 0 ? NSColor.white : (win ? rgb(0.55, 0.95, 0.65) : rgb(1, 0.6, 0.55)))
        text(T("Новая игра") + " — N", NSRect(x: r.minX, y: r.minY + 118, width: r.width, height: 26), size: 13, color: NSColor(white: 1, alpha: 0.6))
    }
}

final class CheckersWindowController: NSObject, NSWindowDelegate {
    static let shared = CheckersWindowController()
    private var window: NSWindow?
    private var game: CheckersView?

    func show() {
        if window == nil {
            let v = CheckersView(frame: NSRect(x: 0, y: 0, width: 680, height: 820))
            let size = v.designSize
            v.frame = NSRect(origin: .zero, size: size)
            let w = NSWindow(contentRect: NSRect(origin: .zero, size: size),
                             styleMask: [.titled, .closable, .miniaturizable, .resizable],
                             backing: .buffered, defer: false)
            w.isReleasedWhenClosed = false
            w.contentView = v
            w.contentMinSize = size
            w.collectionBehavior = [.fullScreenPrimary]
            w.delegate = self
            if !w.setFrameUsingName("CheckersWindow1") { w.center() }
            w.setFrameAutosaveName("CheckersWindow1")
            window = w
            game = v
            NotificationCenter.default.addObserver(self, selector: #selector(languageChanged), name: .languageChanged, object: nil)
        }
        window?.title = T("Шашки")
        NSApp.windows.compactMap { $0 as? PopupWindow }.forEach { $0.orderOut(nil) }
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
        if let g = game { window?.makeFirstResponder(g) }
    }

    @objc private func languageChanged() {
        game?.needsDisplay = true
        window?.title = T("Шашки")
    }
}
