// «Передохни»: Уголки — перевести все свои шашки из своего угла в противоположный (поле 8×8, по 9 шашек, квадрат 3×3 в углу).
// Ход: на соседнюю свободную клетку по прямой (в режиме «и по диагонали» — ещё и по диагонали) или прыжок через соседнюю шашку (любую, чужую или свою)
// на свободную клетку за ней; прыжки можно продолжать цепочкой, останавливаться можно после любого прыжка. Шашки не бьют.
// Выигрывает тот, кто первым заполнил своими шашками весь противоположный угол (если соперник оставил в нём до трёх своих шашек —
// достаточно занять остальные клетки не менее чем шестью шашками). Ничья: три одинаковых положения или 150 ходов каждого.
// Компьютер: три уровня (перебор с альфа-бета отсечением, оценка — продвижение шашек и отстающие).
// Доску можно поворачивать на 90°, как в нардах и шашках; ходы анимированы, озвучены (звук общий с шашками).
import AppKit

// MARK: - Правила

private struct CnMove {
    var path: [Int]
    var from: Int { return path[0] }
    var to: Int { return path[path.count - 1] }
}

private let cnOrth: [(Int, Int)] = [(-1, 0), (1, 0), (0, -1), (0, 1)]
private let cnDiag: [(Int, Int)] = [(-1, -1), (-1, 1), (1, -1), (1, 1)]

private func cnStart() -> [Int8] {
    var b = [Int8](repeating: 0, count: 64)
    for r in 0..<8 {
        for c in 0..<8 {
            if r >= 5 && c <= 2 { b[r * 8 + c] = 1 }          // белые — внизу слева
            if r <= 2 && c >= 5 { b[r * 8 + c] = 2 }          // чёрные — вверху справа
        }
    }
    return b
}

/// Клетка принадлежит углу: белому (внизу слева) или чёрному (вверху справа)
@inline(__always) private func cnHouse(_ sq: Int, whiteHome: Bool) -> Bool {
    let r = sq / 8, c = sq % 8
    return whiteHome ? (r >= 5 && c <= 2) : (r <= 2 && c >= 5)
}

/// Все ходы стороны side: шаги и (цепочки) прыжков; для каждой клетки назначения — один, самый короткий путь
private func cnGen(_ b: [Int8], _ side: Int, _ diag: Bool) -> [CnMove] {
    let me: Int8 = side == 0 ? 1 : 2
    let dirs = diag ? cnOrth + cnDiag : cnOrth
    var out: [CnMove] = []
    var bb = b
    for sq in 0..<64 where b[sq] == me {
        let r = sq / 8, c = sq % 8
        bb[sq] = 0
        var seenTo = Set<Int>()
        for d in dirs {
            let nr = r + d.0, nc = c + d.1
            if nr >= 0 && nr < 8 && nc >= 0 && nc < 8 && bb[nr * 8 + nc] == 0 {
                out.append(CnMove(path: [sq, nr * 8 + nc]))
                seenTo.insert(nr * 8 + nc)
            }
        }
        var visited = Set<Int>([sq])
        var queue: [[Int]] = [[sq]]
        var qi = 0
        while qi < queue.count {
            let path = queue[qi]
            qi += 1
            let cur = path[path.count - 1]
            let cr = cur / 8, cc = cur % 8
            for d in dirs {
                let mr = cr + d.0, mc = cc + d.1, nr = cr + 2 * d.0, nc = cc + 2 * d.1
                if nr < 0 || nr > 7 || nc < 0 || nc > 7 { continue }
                if bb[mr * 8 + mc] == 0 || bb[nr * 8 + nc] != 0 { continue }
                let n = nr * 8 + nc
                if visited.contains(n) { continue }
                visited.insert(n)
                let np = path + [n]
                queue.append(np)
                if !seenTo.contains(n) { seenTo.insert(n); out.append(CnMove(path: np)) }
            }
        }
        bb[sq] = me
    }
    return out
}

private func cnApply(_ b: [Int8], _ m: CnMove) -> [Int8] {
    var nb = b
    nb[m.to] = nb[m.from]
    nb[m.from] = 0
    return nb
}

private func cnWon(_ b: [Int8], _ side: Int) -> Bool {
    let me: Int8 = side == 0 ? 1 : 2
    var t = 0, o = 0
    for sq in 0..<64 where cnHouse(sq, whiteHome: side == 1) {
        if b[sq] == me { t += 1 } else if b[sq] != 0 { o += 1 }
    }
    return t == 9 || (t + o == 9 && t >= 6)
}

/// Продвижение шашки к чужому углу: 0 — в своём углу, до 14 — в самой дальней клетке
@inline(__always) private func cnAdv(_ sq: Int, _ side: Int) -> Int {
    let r = sq / 8, c = sq % 8
    return side == 0 ? (7 - r) + c : r + (7 - c)
}

private func cnEval(_ b: [Int8], _ side: Int) -> Int {
    var s = [0, 0]
    for sq in 0..<64 {
        let p = b[sq]
        if p == 0 { continue }
        let sd = p == 1 ? 0 : 1
        let adv = cnAdv(sq, sd)
        var v = 10 * adv
        let lag = max(0, 6 - adv)
        v -= lag * lag                                   // отстающие шашки штрафуются
        if cnHouse(sq, whiteHome: sd == 1) { v += 25 }   // шашка уже в цели
        s[sd] += v
    }
    let d = s[0] - s[1]
    return side == 0 ? d : -d
}

private final class CnSearcher {
    var deadline: CFAbsoluteTime = 0
    var aborted = false
    var nodes = 0
    let diag: Bool
    init(diag: Bool) { self.diag = diag }

    private func ordered(_ moves: [CnMove], _ side: Int) -> [CnMove] {
        return moves.sorted { (a: CnMove, b: CnMove) -> Bool in
            return cnAdv(a.to, side) - cnAdv(a.from, side) > cnAdv(b.to, side) - cnAdv(b.from, side)
        }
    }

    func search(_ b: [Int8], _ side: Int, _ depth: Int, _ alpha: Int, _ beta: Int, _ ply: Int) -> Int {
        nodes += 1
        if nodes & 511 == 0 && CFAbsoluteTimeGetCurrent() > deadline { aborted = true }
        if aborted { return 0 }
        if cnWon(b, 1 - side) { return -(100000 - ply) }
        if depth <= 0 { return cnEval(b, side) }
        let moves = cnGen(b, side, diag)
        if moves.isEmpty { return cnEval(b, side) }
        var a = alpha
        var best = -1_000_000
        for m in ordered(moves, side) {
            let sc = -search(cnApply(b, m), 1 - side, depth - 1, -beta, -a, ply + 1)
            if aborted { return 0 }
            if sc > best { best = sc }
            if sc > a { a = sc }
            if a >= beta { break }
        }
        return best
    }

    func best(_ b: [Int8], _ side: Int, level: Int) -> CnMove? {
        let moves = cnGen(b, side, diag)
        if moves.isEmpty { return nil }
        let maxDepth: Int, limit: Double, noise: Int
        switch level {
        case 0:
            if Int.random(in: 0..<100) < 15 { return moves.randomElement() }
            maxDepth = 2; limit = 0.3; noise = 25
        case 1: maxDepth = 5; limit = 1.2; noise = 3
        default: maxDepth = 12; limit = 3.5; noise = 0
        }
        deadline = CFAbsoluteTimeGetCurrent() + limit
        aborted = false
        var order = ordered(moves, side)
        var bestMove = order[0]
        for depth in 1...maxDepth {
            var alpha = -1_000_000
            var cur = order[0]
            var scores: [(CnMove, Int)] = []
            for m in order {
                var sc = -search(cnApply(b, m), 1 - side, depth - 1, -1_000_000, -alpha, 1)
                if aborted { break }
                if noise > 0 { sc += Int.random(in: -noise...noise) }
                scores.append((m, sc))
                if sc > alpha { alpha = sc; cur = m }
            }
            if aborted { break }
            bestMove = cur
            scores.sort { $0.1 > $1.1 }
            order = scores.map { $0.0 }
            if alpha > 90000 { break }
        }
        return bestMove
    }
}

// MARK: - Игра и окно

private struct CnAnim {
    var move: CnMove
    var piece: Int8
    var start: CFTimeInterval
    var segDur: Double
    var landed: Int
    var startPt: CGPoint?
}

private struct CnSnap {
    var b: [Int8]
    var turn: Int
    var ply: Int
    var lastFrom: Int?
    var lastTo: Int?
    var rep: [String: Int]
}

private final class CornersView: NSView {
    override var isFlipped: Bool { return true }
    override var acceptsFirstResponder: Bool { return true }

    private var b: [Int8] = cnStart()
    private var turn = 0                                  // 0 — белые, 1 — чёрные
    private var legal: [CnMove] = []
    private var sel: Int?
    private var winner: Int?                              // 0/1 — победитель, -1 — ничья
    private var gen = 0
    private var ply = 0
    private var lastFrom: Int?
    private var lastTo: Int?
    private var rep: [String: Int] = [:]
    private var undoStack: [CnSnap] = []
    private var anim: CnAnim?
    private var human = UserDefaults.standard.object(forKey: "corners.human") as? Int ?? 0
    private var twoPlayers = UserDefaults.standard.bool(forKey: "corners.two")
    private var diag = UserDefaults.standard.object(forKey: "corners.diag") as? Bool ?? false
    private var level = max(0, min(2, UserDefaults.standard.object(forKey: "corners.level") as? Int ?? 1))
    private var hoverButton: Int?
    private var hoverSound = false
    private var hoverRot = false
    private var timer: Timer?
    private var dragSq: Int?
    private var dragging = false
    private var dragPt = CGPoint.zero
    private var downPt = CGPoint.zero

    private let sq: CGFloat = 74
    private let rad: CGFloat = 30
    private let y0: CGFloat = 118
    private var designW: CGFloat { return 680 }
    private var designH: CGFloat { return 820 }
    private var x0: CGFloat { return (designW - sq * 8) / 2 }
    private var fieldC: CGPoint { return CGPoint(x: designW / 2, y: y0 + sq * 4) }
    var designSize: NSSize { return NSSize(width: designW, height: designH) }
    private var off: CGPoint { return CGPoint(x: max(0, (bounds.width - designW) / 2), y: max(0, (bounds.height - designH) / 2)) }

    private var rot = max(0, min(3, UserDefaults.standard.object(forKey: "corners.rot") as? Int ?? 0))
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
        let bw: CGFloat = 108, gap: CGFloat = 4
        let xs = (designW - (bw * 6 + gap * 5)) / 2
        return (0..<6).map { NSRect(x: xs + CGFloat($0) * (bw + gap), y: designH - 80, width: bw, height: 34) }
    }
    private func buttonTitles() -> [String] {
        let names = [T("Лёгкий"), T("Средний"), T("Сильный")]
        return [T("Новая игра"), T("Отменить ход"), names[level], human == 0 ? T("Белые") : T("Чёрные"),
                twoPlayers ? T("Вдвоём") : T("С компьютером"), diag ? T("И по диагонали") : T("По прямой")]
    }

    private var isComputer: Bool { return !twoPlayers && turn != human }
    private var canMove: Bool { return anim == nil && winner == nil && !isComputer }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        rotAngle = CGFloat(rot) * .pi / 2
        rotTarget = rotAngle
        newGame()
    }
    required init?(coder: NSCoder) { fatalError() }

    // MARK: игра

    private func repKey() -> String { return b.map { String($0) }.joined() + "\(turn)" }

    func newGame() {
        gen += 1
        b = cnStart()
        turn = 0
        winner = nil
        ply = 0
        lastFrom = nil; lastTo = nil
        sel = nil; dragSq = nil; dragging = false
        anim = nil
        undoStack = []
        rep = [repKey(): 1]
        legal = cnGen(b, turn, diag)
        needsDisplay = true
        scheduleComputer()
    }

    private func snapshot() -> CnSnap {
        return CnSnap(b: b, turn: turn, ply: ply, lastFrom: lastFrom, lastTo: lastTo, rep: rep)
    }

    private func undoMove() {
        if anim != nil || undoStack.isEmpty { return }
        gen += 1
        var snap: CnSnap?
        if twoPlayers {
            snap = undoStack.popLast()
        } else {
            while let s = undoStack.popLast() {
                snap = s
                if s.turn == human { break }
            }
        }
        guard let s = snap else { return }
        b = s.b; turn = s.turn; ply = s.ply; lastFrom = s.lastFrom; lastTo = s.lastTo; rep = s.rep
        winner = nil; sel = nil
        legal = cnGen(b, turn, diag)
        needsDisplay = true
        scheduleComputer()
    }

    private func scheduleComputer() {
        if winner != nil || !isComputer || anim != nil { return }
        let g = gen
        let board = b, side = turn, lv = level, dg = diag
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { [weak self] in
            guard let self = self, g == self.gen else { return }
            DispatchQueue.global(qos: .userInitiated).async { [weak self] in
                let mv = CnSearcher(diag: dg).best(board, side, level: lv)
                DispatchQueue.main.async {
                    guard let self = self, g == self.gen, self.anim == nil, self.winner == nil, let m = mv else { return }
                    self.start(m)
                }
            }
        }
    }

    private func start(_ m: CnMove, dropAt: CGPoint? = nil) {
        undoStack.append(snapshot())
        if undoStack.count > 600 { undoStack.removeFirst() }
        sel = nil; dragSq = nil; dragging = false
        anim = CnAnim(move: m, piece: b[m.from], start: CACurrentMediaTime(), segDur: 0.24, landed: 0, startPt: dropAt)
        startTimer()
        needsDisplay = true
    }

    private func finishMove(_ m: CnMove) {
        let mover = turn
        b = cnApply(b, m)
        lastFrom = m.from; lastTo = m.to
        anim = nil
        ply += 1
        turn = 1 - turn
        let key = repKey()
        rep[key, default: 0] += 1
        legal = cnGen(b, turn, diag)
        if cnWon(b, mover) {
            winner = mover
            recordResult()
        } else if rep[key, default: 0] >= 3 || ply >= 300 || legal.isEmpty {
            winner = -1
        }
        needsDisplay = true
        scheduleComputer()
    }

    private func recordResult() {
        guard let w = winner, w >= 0 else { return }
        if twoPlayers { CkSound.won(); return }
        let win = w == human
        let key = "corners.stats.\(level)"
        var rec = UserDefaults.standard.array(forKey: key) as? [Int] ?? [0, 0]
        if rec.count < 2 { rec = [0, 0] }
        rec[win ? 0 : 1] += 1
        UserDefaults.standard.set(rec, forKey: key)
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
                let p = a.move.path[a.landed], q = a.move.path[a.landed + 1]
                let far = abs(p / 8 - q / 8) > 1 || abs(p % 8 - q % 8) > 1
                if far { CkSound.captured() } else { CkSound.placed() }
                a.landed += 1
            }
            anim = a
            if a.landed >= n { finishMove(a.move) }
        }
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
        if anim == nil && !turning { timer?.invalidate(); timer = nil }
    }

    private func rotateBy(_ k: Int) {
        if k % 4 == 0 { return }
        rot = (rot - k + 400) % 4
        UserDefaults.standard.set(rot, forKey: "corners.rot")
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
            UserDefaults.standard.set(level, forKey: "corners.level")
            newGame()
        case 3:
            if twoPlayers { return }
            human ^= 1
            UserDefaults.standard.set(human, forKey: "corners.human")
            rotateBy((rot - (human == 1 ? 2 : 0) + 4) % 4)      // свои шашки внизу
            newGame()
        case 4:
            twoPlayers.toggle()
            UserDefaults.standard.set(twoPlayers, forKey: "corners.two")
            newGame()
        default:
            diag.toggle()
            UserDefaults.standard.set(diag, forKey: "corners.diag")
            newGame()
        }
    }

    private func tryMove(from f: Int, to t: Int, dropAt: CGPoint? = nil) -> Bool {
        guard let m = legal.first(where: { $0.from == f && $0.to == t }) else { return false }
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
        case "d", "в": press(5)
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

    private func drawChecker(_ ctx: CGContext, at c: CGPoint, black: Bool, scale: CGFloat = 1, lift: CGFloat = 0, glow: NSColor? = nil) {
        let r = rad * scale
        ctx.saveGState()
        ctx.setFillColor(NSColor.black.withAlphaComponent(0.38).cgColor)
        ctx.fillEllipse(in: CGRect(x: c.x - r + 2 + lift * 0.4, y: c.y - r + 4 + lift * 0.9, width: 2 * r, height: 2 * r))
        ctx.translateBy(x: c.x, y: c.y - lift)
        let rect = CGRect(x: -r, y: -r, width: 2 * r, height: 2 * r)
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
            text(titles[k], r.insetBy(dx: 3, dy: 0), size: 12, weight: .medium, color: dim ? NSColor(white: 1, alpha: 0.3) : .white)
        }
        if !twoPlayers {
            var rec = UserDefaults.standard.array(forKey: "corners.stats.\(level)") as? [Int] ?? [0, 0]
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
        var s = ""
        if winner == nil && anim == nil {
            if twoPlayers { s = turn == 0 ? T("Ход белых") : T("Ход чёрных") }
            else if isComputer { s = T("Компьютер думает…") }
            else { s = sel != nil ? T("Выберите, куда пойти") : T("Выберите шашку") }
        }
        text(s, NSRect(x: 30, y: 68, width: designW - 60, height: 26), size: 15, weight: .medium, color: NSColor(white: 1, alpha: 0.9))
    }

    /// Сколько шашек стороны уже в чужом углу
    private func inTarget(_ side: Int) -> Int {
        let me: Int8 = side == 0 ? 1 : 2
        var n = 0
        for s in 0..<64 where b[s] == me && cnHouse(s, whiteHome: side == 1) { n += 1 }
        return n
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
            drawChecker(ctx, at: CGPoint(x: r.minX + 30, y: r.midY - 2), black: side == 1, scale: 0.72)
            let who = twoPlayers ? (side == 0 ? T("Белые") : T("Чёрные")) : (side == human ? T("Вы") : T("Компьютер"))
            text(who, NSRect(x: r.minX + 60, y: r.minY + 5, width: 150, height: 20), size: 13, weight: .semibold, color: NSColor(white: 1, alpha: 0.85), align: .left)
            text(String(format: T("В доме: %d"), inTarget(side)), NSRect(x: r.minX + 60, y: r.minY + 25, width: 150, height: 20), size: 14, weight: .bold, color: .white, align: .left)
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
                ctx.saveGState(); ctx.clip(to: rect)
                if (r + c) % 2 == 0 {
                    linear(ctx, [rgb(0.96, 0.89, 0.72), rgb(0.88, 0.78, 0.58)], from: CGPoint(x: rect.minX, y: rect.minY), to: CGPoint(x: rect.maxX, y: rect.maxY))
                } else {
                    linear(ctx, [rgb(0.50, 0.30, 0.17), rgb(0.36, 0.20, 0.10)], from: CGPoint(x: rect.minX, y: rect.minY), to: CGPoint(x: rect.maxX, y: rect.maxY))
                }
                ctx.restoreGState()
            }
        }
        // «дома»: углы по 3×3, светлый — белых, тёмный — чёрных
        let whiteHouse = CGRect(x: x0, y: y0 + sq * 5, width: sq * 3, height: sq * 3)
        let blackHouse = CGRect(x: x0 + sq * 5, y: y0, width: sq * 3, height: sq * 3)
        ctx.setFillColor(rgb(1, 1, 1, 0.20).cgColor)
        ctx.fill(whiteHouse)
        ctx.setFillColor(rgb(0, 0, 0, 0.26).cgColor)
        ctx.fill(blackHouse)
        ctx.setStrokeColor(rgb(1, 0.9, 0.5, 0.75).cgColor)
        ctx.setLineWidth(2)
        ctx.stroke(whiteHouse.insetBy(dx: 1, dy: 1))
        ctx.stroke(blackHouse.insetBy(dx: 1, dy: 1))
        ctx.setStrokeColor(NSColor.black.withAlphaComponent(0.5).cgColor)
        ctx.setLineWidth(2)
        ctx.stroke(inner.insetBy(dx: -1, dy: -1))
        for s in [lastFrom, lastTo].compactMap({ $0 }) {
            let rc = CGRect(x: x0 + CGFloat(s % 8) * sq, y: y0 + CGFloat(s / 8) * sq, width: sq, height: sq)
            ctx.setFillColor(rgb(1, 0.85, 0.3, 0.28).cgColor)
            ctx.fill(rc)
        }
        if let f = sel, anim == nil, winner == nil {
            let rc = CGRect(x: x0 + CGFloat(f % 8) * sq, y: y0 + CGFloat(f / 8) * sq, width: sq, height: sq)
            ctx.setFillColor(rgb(0.4, 0.9, 0.55, 0.35).cgColor)
            ctx.fill(rc)
            for m in legal where m.from == f {
                let c = center(m.to)
                if m.path.count == 2 && abs(m.from / 8 - m.to / 8) <= 1 && abs(m.from % 8 - m.to % 8) <= 1 {
                    ctx.setFillColor(rgb(0.45, 0.95, 0.6, 0.85).cgColor)
                    ctx.fillEllipse(in: CGRect(x: c.x - 9, y: c.y - 9, width: 18, height: 18))
                } else {
                    ctx.setStrokeColor(rgb(0.55, 0.95, 1, 0.9).cgColor)
                    ctx.setLineWidth(3.5)
                    ctx.strokeEllipse(in: CGRect(x: c.x - 17, y: c.y - 17, width: 34, height: 34))
                    ctx.setFillColor(rgb(0.55, 0.95, 1, 0.55).cgColor)
                    ctx.fillEllipse(in: CGRect(x: c.x - 6, y: c.y - 6, width: 12, height: 12))
                }
            }
        }
    }

    private func drawPieces(_ ctx: CGContext, _ now: CFTimeInterval) {
        for s in 0..<64 where b[s] != 0 {
            if let a = anim, a.move.from == s { continue }
            if dragging && dragSq == s { continue }
            var glow: NSColor?
            if sel == s && anim == nil { glow = rgb(1, 0.9, 0.35, 0.95) }
            drawChecker(ctx, at: center(s), black: b[s] == 2, glow: glow)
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
            if s == 0, let sp = a.startPt { A = sp; extra = 7 * (1 - t) }
            let far = abs(a.move.path[s] / 8 - a.move.path[s + 1] / 8) > 1 || abs(a.move.path[s] % 8 - a.move.path[s + 1] % 8) > 1
            let pos = CGPoint(x: A.x + (B.x - A.x) * t, y: A.y + (B.y - A.y) * t)
            let lift = sin(t * .pi) * (far ? 18 : 8) + 5 + extra
            drawChecker(ctx, at: pos, black: a.piece == 2, lift: lift)
        } else if dragging, let f = dragSq, b[f] != 0 {
            drawChecker(ctx, at: dragPt, black: b[f] == 2, lift: 12, glow: rgb(1, 0.9, 0.35, 0.95))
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
        let title: String
        var win = true
        if w < 0 { title = T("Ничья") }
        else if twoPlayers { title = w == 0 ? T("Победили белые") : T("Победили чёрные") }
        else { win = w == human; title = win ? T("Вы победили!") : T("Вы проиграли") }
        text(title, NSRect(x: r.minX, y: r.minY + 30, width: r.width, height: 50), size: 34, weight: .bold, color: w < 0 ? NSColor.white : (win ? rgb(0.55, 0.95, 0.65) : rgb(1, 0.6, 0.55)))
        text(T("Новая игра") + " — N", NSRect(x: r.minX, y: r.minY + 118, width: r.width, height: 26), size: 13, color: NSColor(white: 1, alpha: 0.6))
    }
}

final class CornersWindowController: NSObject, NSWindowDelegate {
    static let shared = CornersWindowController()
    private var window: NSWindow?
    private var game: CornersView?

    func show() {
        if window == nil {
            let v = CornersView(frame: NSRect(x: 0, y: 0, width: 680, height: 820))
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
            if !w.setFrameUsingName("CornersWindow1") { w.center() }
            w.setFrameAutosaveName("CornersWindow1")
            window = w
            game = v
            NotificationCenter.default.addObserver(self, selector: #selector(languageChanged), name: .languageChanged, object: nil)
        }
        window?.title = T("Уголки")
        NSApp.windows.compactMap { $0 as? PopupWindow }.forEach { $0.orderOut(nil) }
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
        if let g = game { window?.makeFirstResponder(g) }
    }

    @objc private func languageChanged() {
        game?.needsDisplay = true
        window?.title = T("Уголки")
    }
}
