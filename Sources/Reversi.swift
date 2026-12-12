// «Передохни»: Реверси — игра с компьютером на поле 8×8.
// Компьютер: три уровня. «Лёгкий» чаще берёт побольше фишек и иногда ходит наугад; «Средний» считает на три хода вперёд;
// «Сильный» считает на шесть ходов (альфа-бета) и в конце партии (≤ 10 пустых клеток) перебирает всё до конца.
// Оценка позиции: углы, опасные клетки рядом с углами, края, подвижность (сколько ходов у каждого), разница фишек ближе к концу.
// Поле хранится двумя 64-битными числами (чёрные и белые), ходы и переворот считаются сдвигами — это быстро.
import AppKit

// MARK: - Правила и поиск хода

private let rNotA: UInt64 = 0xfefefefefefefefe
private let rNotH: UInt64 = 0x7f7f7f7f7f7f7f7f
private let rCorner: UInt64 = 0x8100000000000081
private let rCSq: UInt64 = 0x4281000000008142
private let rEdge: UInt64 = (0xff000000000000ff | 0x8181818181818181) & ~(0x8100000000000081 | 0x4281000000008142)
private let rXPairs: [(corner: UInt64, x: UInt64)] = [(1 << 0, 1 << 9), (1 << 7, 1 << 14), (1 << 56, 1 << 49), (1 << 63, 1 << 54)]

/// Сдвиг всех фишек на одну клетку в направлении d (0 вверх, 1 вниз, 2 вправо, 3 влево, 4–7 по диагоналям) без «заворачивания» через край
@inline(__always) private func rShift(_ x: UInt64, _ d: Int) -> UInt64 {
    switch d {
    case 0: return x >> 8
    case 1: return x << 8
    case 2: return (x << 1) & rNotA
    case 3: return (x >> 1) & rNotH
    case 4: return (x >> 7) & rNotA
    case 5: return (x >> 9) & rNotH
    case 6: return (x << 9) & rNotA
    default: return (x << 7) & rNotH
    }
}

/// Куда может пойти игрок с фишками p против фишек o
private func rMoves(_ p: UInt64, _ o: UInt64) -> UInt64 {
    let empty = ~(p | o)
    var moves: UInt64 = 0
    for d in 0..<8 {
        var x = rShift(p, d) & o
        x |= rShift(x, d) & o
        x |= rShift(x, d) & o
        x |= rShift(x, d) & o
        x |= rShift(x, d) & o
        x |= rShift(x, d) & o
        moves |= rShift(x, d) & empty
    }
    return moves
}

/// Какие фишки соперника переворачиваются ходом m (одна клетка)
private func rFlips(_ p: UInt64, _ o: UInt64, _ m: UInt64) -> UInt64 {
    var flips: UInt64 = 0
    for d in 0..<8 {
        var line: UInt64 = 0
        var x = rShift(m, d)
        while x & o != 0 { line |= x; x = rShift(x, d) }
        if x & p != 0 { flips |= line }
    }
    return flips
}

/// Оценка позиции для игрока p (чем больше, тем лучше ему)
private func rEval(_ p: UInt64, _ o: UInt64) -> Int {
    var s = 25 * ((p & rCorner).nonzeroBitCount - (o & rCorner).nonzeroBitCount)
    let taken = p | o
    for pr in rXPairs where taken & pr.corner == 0 {
        s -= 8 * ((p & pr.x != 0 ? 1 : 0) - (o & pr.x != 0 ? 1 : 0))
    }
    s -= 3 * ((p & rCSq).nonzeroBitCount - (o & rCSq).nonzeroBitCount)
    s += 2 * ((p & rEdge).nonzeroBitCount - (o & rEdge).nonzeroBitCount)
    s += 5 * (rMoves(p, o).nonzeroBitCount - rMoves(o, p).nonzeroBitCount)
    let empties = 64 - taken.nonzeroBitCount
    if empties < 16 { s += (p.nonzeroBitCount - o.nonzeroBitCount) * (16 - empties) / 8 }
    return s
}

/// Порядок перебора: сначала углы, потом обычные клетки, в конце опасные (ближе к углу)
private let rOrder: [Int] = {
    var w = [Int](repeating: 0, count: 64)
    for i in 0..<64 {
        let b = UInt64(1) << UInt64(i)
        if b & rCorner != 0 { w[i] = 100 }
        else if b & rCSq != 0 { w[i] = -10 }
        else if rXPairs.contains(where: { $0.x & b != 0 }) { w[i] = -30 }
        else if b & rEdge != 0 { w[i] = 10 }
    }
    return w
}()

private func rList(_ mv: UInt64) -> [Int] {
    var list: [Int] = []
    var m = mv
    while m != 0 { list.append(m.trailingZeroBitCount); m &= m - 1 }
    return list.sorted { rOrder[$0] > rOrder[$1] }
}

/// Поиск с отсечением (negamax, альфа-бета); при depth ≥ числа пустых клеток доходит до конца партии
private func rSearch(_ p: UInt64, _ o: UInt64, _ depth: Int, _ alpha0: Int, _ beta: Int, _ passed: Bool) -> Int {
    let mv = rMoves(p, o)
    if mv == 0 {
        if passed || rMoves(o, p) == 0 { return (p.nonzeroBitCount - o.nonzeroBitCount) * 1000 }
        return -rSearch(o, p, depth, -beta, -alpha0, true)
    }
    if depth <= 0 { return rEval(p, o) }
    var alpha = alpha0
    for i in rList(mv) {
        let bit = UInt64(1) << UInt64(i)
        let f = rFlips(p, o, bit)
        let s = -rSearch(o & ~f, p | bit | f, depth - 1, -beta, -alpha, false)
        if s > alpha { alpha = s }
        if alpha >= beta { break }
    }
    return alpha
}

/// Ход компьютера: level 0 лёгкий, 1 средний, 2 сильный
private func rChoose(_ p: UInt64, _ o: UInt64, level: Int) -> Int? {
    let mv = rMoves(p, o)
    if mv == 0 { return nil }
    let list = rList(mv)
    if level == 0 {
        if Int.random(in: 0..<10) < 3 { return list.randomElement() }
        return list.max { rFlips(p, o, UInt64(1) << UInt64($0)).nonzeroBitCount < rFlips(p, o, UInt64(1) << UInt64($1)).nonzeroBitCount }
    }
    let empties = 64 - (p | o).nonzeroBitCount
    let exact = level == 2 ? empties <= 10 : empties <= 6
    let depth = exact ? 64 : (level == 1 ? 3 : 6)
    var best = list[0]
    var bestScore = Int.min
    var alpha = -1_000_000
    for i in list {
        let bit = UInt64(1) << UInt64(i)
        let f = rFlips(p, o, bit)
        let s = -rSearch(o & ~f, p | bit | f, depth - 1, -1_000_000, -alpha, false)
        if s > bestScore { bestScore = s; best = i }
        if s > alpha { alpha = s }
    }
    return best
}

// MARK: - Звук (синтезируется кодом: тихий деревянный «цок», как от шашки)

private enum RSound {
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
            lp += 0.08 * (white - lp)          // срезаем верх: остаётся только глухой щелчок
            let tone = sin(2 * .pi * freq * t)
            let v = (tone * 0.8 * exp(-t * decay) + lp * 2.2 * exp(-t * 700)) * vol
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
    private static let place: [NSSound] = [330, 355, 310].compactMap { make(freq: $0, decay: 62, dur: 0.12, vol: 0.38) }
    private static let flip: [NSSound] = [440, 470, 420, 455].compactMap { make(freq: $0, decay: 90, dur: 0.08, vol: 0.16) }
    static var enabled = UserDefaults.standard.object(forKey: "reversi.sound") as? Bool ?? true

    private static func go(_ list: [NSSound]) {
        guard enabled, let s = list.randomElement()?.copy() as? NSSound else { return }
        s.play()
    }
    static func placed() { go(place) }
    static func flipped() { go(flip) }
}

// MARK: - Игра и окно

private struct RSnap { var b: UInt64; var w: UInt64; var turn: Int; var last: Int? }

private final class ReversiView: NSView {
    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }

    // состояние партии: чёрные ходят первыми (turn 0 — чёрные, 1 — белые)
    private var b: UInt64 = 0, w: UInt64 = 0
    private var turn = 0
    private var human = 0
    private var lastMove: Int?
    private var history: [RSnap] = []
    private var over = false
    private var message = ""
    private var thinking = false
    private var gen = 0
    private var hover: Int?
    private var hoverButton: Int?
    private var level = max(0, min(2, UserDefaults.standard.object(forKey: "reversi.level") as? Int ?? 1))
    private var hints = UserDefaults.standard.object(forKey: "reversi.hints") as? Bool ?? true
    private var hoverSound = false
    private let soundRect = NSRect(x: 285, y: 41, width: 30, height: 30)
    private var twoPlayers = UserDefaults.standard.bool(forKey: "reversi.two")
    private var leftSide: Int { twoPlayers ? 0 : human }

    // анимация
    private var flipAnim: [Int: (start: CFTimeInterval, fromBlack: Bool)] = [:]
    private var placeAnim: (idx: Int, start: CFTimeInterval)?
    private var timer: Timer?

    // размеры (окно 600 × 780)
    private let cell: CGFloat = 63
    private let frameW: CGFloat = 18
    /// Поле нарисовано в фиксированном размере и стоит по центру окна, даже если окно больше (например, во весь экран)
    private var designW: CGFloat { 600 }
    private var designH: CGFloat { 830 }
    var designSize: NSSize { NSSize(width: designW, height: designH) }
    private var off: CGPoint { CGPoint(x: max(0, (bounds.width - designW) / 2), y: max(0, (bounds.height - designH) / 2)) }
    private func loc(_ e: NSEvent) -> NSPoint {
        let q = convert(e.locationInWindow, from: nil)
        return NSPoint(x: q.x - off.x, y: q.y - off.y)
    }
    private var ox: CGFloat { (designW - cell * 8) / 2 }
    private let oy: CGFloat = 142
    private let flipDur = 0.45

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        newGame()
    }
    required init?(coder: NSCoder) { fatalError() }

    // MARK: ход партии

    func newGame() {
        gen += 1
        thinking = false
        b = (1 << 28) | (1 << 35)       // d5, e4
        w = (1 << 27) | (1 << 36)       // d4, e5
        turn = 0
        lastMove = nil
        history = []
        over = false
        message = ""
        flipAnim = [:]
        placeAnim = nil
        needsDisplay = true
        if human != turn { scheduleComputer() }
    }

    private func mine(_ side: Int) -> (UInt64, UInt64) { side == 0 ? (b, w) : (w, b) }
    private var legal: UInt64 { let (p, o) = mine(turn); return rMoves(p, o) }
    private var canClick: Bool { !over && !thinking && (twoPlayers || turn == human) }

    private func play(_ idx: Int) {
        let (p, o) = mine(turn)
        let bit = UInt64(1) << UInt64(idx)
        guard rMoves(p, o) & bit != 0 else { return }
        history.append(RSnap(b: b, w: w, turn: turn, last: lastMove))
        let f = rFlips(p, o, bit)
        let np = p | bit | f, no = o & ~f
        let blackMoved = turn == 0
        if blackMoved { b = np; w = no } else { w = np; b = no }
        lastMove = idx
        let now = CACurrentMediaTime()
        placeAnim = (idx, now)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.14) { RSound.placed() }
        var m = f
        while m != 0 {
            let i = m.trailingZeroBitCount
            m &= m - 1
            let dist = max(abs(i / 8 - idx / 8), abs(i % 8 - idx % 8))
            let st = 0.07 * Double(max(0, dist - 1))
            flipAnim[i] = (now + st, !blackMoved)
            DispatchQueue.main.asyncAfter(deadline: .now() + st + flipDur * 0.9) { RSound.flipped() }
        }
        startTimer()
        turn ^= 1
        advance()
    }

    /// После хода: у следующего есть ход — он ходит; нет — пропуск; ни у кого — конец партии
    private func advance() {
        if legal != 0 {
            message = ""
            if turn != human { scheduleComputer() }
            needsDisplay = true
            return
        }
        let (p, o) = mine(turn)
        if rMoves(o, p) == 0 { finish(); return }
        message = twoPlayers ? T("Нет ходов — ход пропущен") : turn == human ? T("У вас нет ходов — ход пропущен") : T("У компьютера нет ходов — ходите ещё раз")
        turn ^= 1
        if turn != human { scheduleComputer() }
        needsDisplay = true
    }

    private func finish() {
        over = true
        let mineCount = (human == 0 ? b : w).nonzeroBitCount
        let theirs = (human == 0 ? w : b).nonzeroBitCount
        if twoPlayers { message = ""; needsDisplay = true; return }
        var st = UserDefaults.standard.array(forKey: "reversi.stats.\(level)") as? [Int] ?? [0, 0, 0]
        if st.count < 3 { st = [0, 0, 0] }
        if mineCount > theirs { st[0] += 1 } else if mineCount < theirs { st[1] += 1 } else { st[2] += 1 }
        UserDefaults.standard.set(st, forKey: "reversi.stats.\(level)")
        message = ""
        needsDisplay = true
    }

    private func scheduleComputer() {
        guard !over, !twoPlayers, turn != human else { return }
        thinking = true
        gen += 1
        let g = gen
        let (p, o) = mine(turn)
        let lvl = level
        let started = CACurrentMediaTime()
        startTimer()
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let mv = rChoose(p, o, level: lvl)
            let wait = max(0, 0.9 - (CACurrentMediaTime() - started))
            DispatchQueue.main.asyncAfter(deadline: .now() + wait) {
                guard let self = self, self.gen == g, self.thinking else { return }
                self.thinking = false
                if let m = mv { self.play(m) } else { self.advance() }
            }
        }
    }

    func undo() {
        gen += 1
        thinking = false
        guard let i = twoPlayers ? history.indices.last : history.lastIndex(where: { $0.turn == human }) else { needsDisplay = true; return }
        let s = history[i]
        history.removeSubrange(i...)
        b = s.b; w = s.w; turn = s.turn; lastMove = s.last
        over = false
        message = ""
        flipAnim = [:]
        placeAnim = nil
        needsDisplay = true
    }

    // MARK: анимация

    private func startTimer() {
        if timer != nil { return }
        timer = Timer.scheduledTimer(withTimeInterval: 1.0 / 60.0, repeats: true) { [weak self] _ in self?.tick() }
    }

    private func tick() {
        let now = CACurrentMediaTime()
        flipAnim = flipAnim.filter { now < $0.value.start + flipDur }
        if let p = placeAnim, now > p.start + 0.3 { placeAnim = nil }
        needsDisplay = true
        if flipAnim.isEmpty && placeAnim == nil && !thinking { timer?.invalidate(); timer = nil }
    }

    // MARK: мышь и клавиши

    private func cellAt(_ p: NSPoint) -> Int? {
        let c = Int(floor((p.x - ox) / cell)), r = Int(floor((p.y - oy) / cell))
        return (0..<8).contains(c) && (0..<8).contains(r) ? r * 8 + c : nil
    }

    private func buttonRects() -> [NSRect] {
        let bw: CGFloat = 108, gap: CGFloat = 8
        let total = bw * 5 + gap * 4
        let x0 = (designW - total) / 2
        var rects = (0..<5).map { NSRect(x: x0 + CGFloat($0) * (bw + gap), y: 690, width: bw, height: 34) }
        rects.append(NSRect(x: (designW - 240) / 2, y: 736, width: 240, height: 34))
        return rects
    }

    private func buttonTitles() -> [String] {
        let names = [T("Лёгкий"), T("Средний"), T("Сильный")]
        return [T("Новая игра"), T("Ход назад"), T("Подсказки"), names[level],
                human == 0 ? T("Чёрные") : T("Белые"),
                twoPlayers ? T("Вдвоём") : T("С компьютером")]
    }

    private func press(_ k: Int) {
        if twoPlayers && (k == 3 || k == 4) { return }
        switch k {
        case 0: newGame()
        case 1: undo()
        case 2: hints.toggle(); UserDefaults.standard.set(hints, forKey: "reversi.hints"); needsDisplay = true
        case 3: level = (level + 1) % 3; UserDefaults.standard.set(level, forKey: "reversi.level"); newGame()
        case 4: human ^= 1; newGame()
        default: twoPlayers.toggle(); UserDefaults.standard.set(twoPlayers, forKey: "reversi.two"); newGame()
        }
    }

    private func toggleSound() {
        RSound.enabled.toggle()
        UserDefaults.standard.set(RSound.enabled, forKey: "reversi.sound")
        needsDisplay = true
    }

    override func mouseDown(with e: NSEvent) {
        let p = loc(e)
        if soundRect.contains(p) { toggleSound(); return }
        for (k, r) in buttonRects().enumerated() where r.contains(p) { press(k); return }
        if canClick, let i = cellAt(p), legal & (UInt64(1) << UInt64(i)) != 0 { hover = nil; play(i) }
    }

    override func mouseMoved(with e: NSEvent) {
        let p = loc(e)
        let h = cellAt(p)
        let hb = buttonRects().firstIndex { $0.contains(p) }
        let hs = soundRect.contains(p)
        if h != hover || hb != hoverButton || hs != hoverSound { hover = h; hoverButton = hb; hoverSound = hs; needsDisplay = true }
    }

    override func mouseExited(with e: NSEvent) { hover = nil; hoverButton = nil; needsDisplay = true }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach { removeTrackingArea($0) }
        addTrackingArea(NSTrackingArea(rect: bounds, options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self, userInfo: nil))
    }

    override func keyDown(with e: NSEvent) {
        let k = (e.charactersIgnoringModifiers ?? "").lowercased()
        if k == "z" && e.modifierFlags.contains(.command) || k == "u" || k == "я" && e.modifierFlags.contains(.command) { undo(); return }
        switch k {
        case "n", "т": newGame()
        case "h", "р": press(2)
        case "m", "ь": press(5)
        case "s", "ы": toggleSound()
        case "1": level = 0; UserDefaults.standard.set(level, forKey: "reversi.level"); newGame()
        case "2": level = 1; UserDefaults.standard.set(level, forKey: "reversi.level"); newGame()
        case "3": level = 2; UserDefaults.standard.set(level, forKey: "reversi.level"); newGame()
        default: super.keyDown(with: e)
        }
    }

    // MARK: рисование

    private func rgb(_ r: CGFloat, _ g: CGFloat, _ bl: CGFloat, _ a: CGFloat = 1) -> NSColor { NSColor(srgbRed: r, green: g, blue: bl, alpha: a) }

    private func center(_ idx: Int) -> CGPoint { CGPoint(x: ox + (CGFloat(idx % 8) + 0.5) * cell, y: oy + (CGFloat(idx / 8) + 0.5) * cell) }

    private func radial(_ ctx: CGContext, _ colors: [NSColor], _ locs: [CGFloat], from: CGPoint, to: CGPoint, radius: CGFloat) {
        let cg = colors.map { $0.cgColor } as CFArray
        guard let g = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: cg, locations: locs) else { return }
        ctx.drawRadialGradient(g, startCenter: from, startRadius: 0, endCenter: to, endRadius: radius, options: [.drawsAfterEndLocation])
    }

    /// Фишка: sx — сжатие по ширине при перевороте, lift — подъём, scale — общий размер, alpha — прозрачность
    private func drawDisc(_ ctx: CGContext, at c: CGPoint, black: Bool, sx: CGFloat = 1, lift: CGFloat = 0, scale: CGFloat = 1, alpha: CGFloat = 1) {
        let r = cell * 0.40 * scale
        ctx.saveGState()
        ctx.setAlpha(alpha)
        // тень на поле
        ctx.saveGState()
        ctx.translateBy(x: c.x + 2.5 + lift * 8, y: c.y + 4 + lift * 12)
        ctx.scaleBy(x: max(0.08, sx), y: 0.92)
        ctx.setFillColor(NSColor.black.withAlphaComponent(0.34 - lift * 0.5).cgColor)
        ctx.fillEllipse(in: CGRect(x: -r, y: -r, width: 2 * r, height: 2 * r))
        ctx.restoreGState()
        // сама фишка
        ctx.translateBy(x: c.x, y: c.y - lift * 10)
        ctx.scaleBy(x: max(0.04, sx), y: 1 + lift * 0.25)
        let rect = CGRect(x: -r, y: -r, width: 2 * r, height: 2 * r)
        ctx.saveGState()
        ctx.addEllipse(in: rect)
        ctx.clip()
        if black {
            radial(ctx, [rgb(0.42, 0.43, 0.47), rgb(0.14, 0.14, 0.17), rgb(0.03, 0.03, 0.05)], [0, 0.55, 1],
                   from: CGPoint(x: -r * 0.35, y: -r * 0.4), to: .zero, radius: r * 1.1)
        } else {
            radial(ctx, [rgb(1, 1, 0.99), rgb(0.93, 0.92, 0.88), rgb(0.66, 0.65, 0.61)], [0, 0.55, 1],
                   from: CGPoint(x: -r * 0.35, y: -r * 0.4), to: .zero, radius: r * 1.1)
        }
        // блик
        radial(ctx, [NSColor.white.withAlphaComponent(black ? 0.38 : 0.7), NSColor.white.withAlphaComponent(0)], [0, 1],
               from: CGPoint(x: -r * 0.32, y: -r * 0.42), to: CGPoint(x: -r * 0.32, y: -r * 0.42), radius: r * 0.55)
        ctx.restoreGState()
        ctx.setStrokeColor(NSColor.black.withAlphaComponent(black ? 0.6 : 0.3).cgColor)
        ctx.setLineWidth(1)
        ctx.strokeEllipse(in: rect.insetBy(dx: 0.5, dy: 0.5))
        ctx.restoreGState()
    }

    private func text(_ s: String, _ rect: NSRect, size: CGFloat, weight: NSFont.Weight = .regular, color: NSColor = .white, align: NSTextAlignment = .center) {
        let st = NSMutableParagraphStyle()
        st.alignment = align
        st.lineBreakMode = .byTruncatingTail
        let attrs: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: size, weight: weight), .foregroundColor: color, .paragraphStyle: st]
        let h = (s as NSString).size(withAttributes: attrs).height
        (s as NSString).draw(in: NSRect(x: rect.minX, y: rect.minY + (rect.height - h) / 2, width: rect.width, height: h), withAttributes: attrs)
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        let now = CACurrentMediaTime()

        // фон
        NSGradient(colors: [rgb(0.20, 0.22, 0.26), rgb(0.07, 0.08, 0.10)])?.draw(in: bounds, angle: 90)
        ctx.saveGState()
        ctx.translateBy(x: off.x, y: off.y)
        defer { ctx.restoreGState() }

        drawHeader(ctx)
        drawSoundButton()

        // статус
        var status = message
        if status.isEmpty {
            if over { status = " " }
            else if twoPlayers { status = turn == 0 ? T("Ход чёрных") : T("Ход белых") }
            else if thinking { status = T("Компьютер думает…") }
            else if turn == human { status = T("Ваш ход") }
        }
        text(status, NSRect(x: 30, y: 98, width: designW - 60, height: 26), size: 16, weight: .medium, color: NSColor(white: 1, alpha: 0.9))

        drawBoard(ctx, now)

        // кнопки
        let titles = buttonTitles()
        for (k, r) in buttonRects().enumerated() {
            let path = NSBezierPath(roundedRect: r, xRadius: 9, yRadius: 9)
            NSColor(white: 1, alpha: hoverButton == k ? 0.20 : 0.11).setFill()
            path.fill()
            NSColor(white: 1, alpha: 0.16).setStroke()
            path.lineWidth = 1
            path.stroke()
            text(titles[k], r.insetBy(dx: 4, dy: 0), size: 12.5, weight: .medium, color: ((twoPlayers && (k == 3 || k == 4)) || (k == 2 && !hints)) ? NSColor(white: 1, alpha: 0.32) : .white)
        }

        // итоги по уровню
        let st = UserDefaults.standard.array(forKey: "reversi.stats.\(level)") as? [Int] ?? [0, 0, 0]
        let s3 = st.count >= 3 ? st : [0, 0, 0]
        if !twoPlayers { text(String(format: T("Побед: %d · Поражений: %d · Ничьих: %d"), s3[0], s3[1], s3[2]),
             NSRect(x: 30, y: 782, width: designW - 60, height: 22), size: 12.5, color: NSColor(white: 1, alpha: 0.55)) }
    }

    private func drawSoundButton() {
        let path = NSBezierPath(ovalIn: soundRect)
        NSColor(white: 1, alpha: hoverSound ? 0.20 : 0.10).setFill()
        path.fill()
        NSColor(white: 1, alpha: 0.16).setStroke()
        path.lineWidth = 1
        path.stroke()
        let name = RSound.enabled ? "speaker.wave.2.fill" : "speaker.slash.fill"
        guard let sym = NSImage(systemSymbolName: name, accessibilityDescription: nil) else { return }
        let sz = NSSize(width: 16, height: 14)
        let tinted = NSImage(size: sz)
        tinted.lockFocus()
        sym.draw(in: NSRect(origin: .zero, size: sz))
        NSColor(white: 1, alpha: RSound.enabled ? 0.9 : 0.5).set()
        NSRect(origin: .zero, size: sz).fill(using: .sourceAtop)
        tinted.unlockFocus()
        tinted.draw(in: NSRect(x: soundRect.midX - sz.width / 2, y: soundRect.midY - sz.height / 2, width: sz.width, height: sz.height),
                    from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
    }

    private func drawHeader(_ ctx: CGContext) {
        let mineCount = (leftSide == 0 ? b : w).nonzeroBitCount
        let theirs = (leftSide == 0 ? w : b).nonzeroBitCount
        let names = twoPlayers ? (T("Чёрные"), T("Белые")) : (T("Вы"), T("Компьютер"))
        let sides: [(String, Int, Bool, NSRect)] = [
            (names.0, mineCount, leftSide == 0, NSRect(x: 30, y: 24, width: 250, height: 64)),
            (names.1, theirs, leftSide != 0, NSRect(x: designW - 280, y: 24, width: 250, height: 64))
        ]
        for (k, s) in sides.enumerated() {
            let sideNum = k == 0 ? leftSide : leftSide ^ 1
            let active = !over && turn == sideNum
            let path = NSBezierPath(roundedRect: s.3, xRadius: 14, yRadius: 14)
            NSColor(white: 1, alpha: active ? 0.13 : 0.06).setFill()
            path.fill()
            (active ? rgb(0.45, 0.85, 0.6, 0.9) : NSColor(white: 1, alpha: 0.12)).setStroke()
            path.lineWidth = active ? 2 : 1
            path.stroke()
            let c = CGPoint(x: s.3.minX + 38, y: s.3.midY)
            let discBlack = sideNum == 0
            drawDisc(ctx, at: c, black: discBlack, scale: 0.78)
            text(s.0, NSRect(x: s.3.minX + 74, y: s.3.minY + 8, width: 100, height: 22), size: 14, weight: .semibold, color: NSColor(white: 1, alpha: 0.85), align: .left)
            text("\(s.1)", NSRect(x: s.3.minX + 74, y: s.3.minY + 28, width: 100, height: 30), size: 28, weight: .bold, color: .white, align: .left)
        }
    }

    private func drawBoard(_ ctx: CGContext, _ now: CFTimeInterval) {
        let inner = NSRect(x: ox, y: oy, width: cell * 8, height: cell * 8)
        let frameRect = inner.insetBy(dx: -frameW, dy: -frameW)

        // деревянная рама
        ctx.saveGState()
        ctx.setShadow(offset: CGSize(width: 0, height: 8), blur: 18, color: NSColor.black.withAlphaComponent(0.55).cgColor)
        let fp = NSBezierPath(roundedRect: frameRect, xRadius: 18, yRadius: 18)
        NSGradient(colors: [rgb(0.55, 0.34, 0.18), rgb(0.36, 0.21, 0.10), rgb(0.47, 0.29, 0.15)])?.draw(in: fp, angle: 45)
        ctx.restoreGState()
        rgb(1, 1, 1, 0.14).setStroke()
        fp.lineWidth = 1.2
        fp.stroke()

        // сукно
        let felt = NSBezierPath(roundedRect: inner.insetBy(dx: -3, dy: -3), xRadius: 5, yRadius: 5)
        ctx.saveGState()
        felt.addClip()
        NSGradient(colors: [rgb(0.10, 0.50, 0.34), rgb(0.05, 0.36, 0.24)])?.draw(in: inner, angle: 80)
        ctx.restoreGState()
        rgb(0, 0, 0, 0.5).setStroke()
        felt.lineWidth = 2
        felt.stroke()

        // сетка и точки
        ctx.setStrokeColor(NSColor.black.withAlphaComponent(0.5).cgColor)
        ctx.setLineWidth(1)
        for i in 0...8 {
            let x = inner.minX + CGFloat(i) * cell, y = inner.minY + CGFloat(i) * cell
            ctx.move(to: CGPoint(x: x, y: inner.minY)); ctx.addLine(to: CGPoint(x: x, y: inner.maxY))
            ctx.move(to: CGPoint(x: inner.minX, y: y)); ctx.addLine(to: CGPoint(x: inner.maxX, y: y))
        }
        ctx.strokePath()
        ctx.setFillColor(NSColor.black.withAlphaComponent(0.55).cgColor)
        for (cx, cy) in [(2, 2), (6, 2), (2, 6), (6, 6)] {
            ctx.fillEllipse(in: CGRect(x: inner.minX + CGFloat(cx) * cell - 3.5, y: inner.minY + CGFloat(cy) * cell - 3.5, width: 7, height: 7))
        }

        // буквы и цифры на раме
        let lab = NSColor(red: 0.95, green: 0.88, blue: 0.72, alpha: 0.8)
        for i in 0..<8 {
            let letter = String(UnicodeScalar(UInt8(65 + i)))
            let x = inner.minX + CGFloat(i) * cell
            text(letter, NSRect(x: x, y: inner.minY - frameW, width: cell, height: frameW), size: 11, weight: .bold, color: lab)
            text(letter, NSRect(x: x, y: inner.maxY, width: cell, height: frameW), size: 11, weight: .bold, color: lab)
            let y = inner.minY + CGFloat(i) * cell
            text("\(i + 1)", NSRect(x: inner.minX - frameW, y: y, width: frameW, height: cell), size: 11, weight: .bold, color: lab)
            text("\(i + 1)", NSRect(x: inner.maxX, y: y, width: frameW, height: cell), size: 11, weight: .bold, color: lab)
        }

        // подсказки и тень будущей фишки под мышью
        if canClick {
            let lg = legal
            if hints {
                for i in 0..<64 where lg & (UInt64(1) << UInt64(i)) != 0 {
                    let c = center(i)
                    ctx.setFillColor(NSColor.white.withAlphaComponent(0.30).cgColor)
                    ctx.fillEllipse(in: CGRect(x: c.x - 6, y: c.y - 6, width: 12, height: 12))
                }
            }
            if let h = hover, lg & (UInt64(1) << UInt64(h)) != 0 {
                ctx.setFillColor(NSColor.white.withAlphaComponent(0.10).cgColor)
                ctx.fill(CGRect(x: ox + CGFloat(h % 8) * cell + 1, y: oy + CGFloat(h / 8) * cell + 1, width: cell - 2, height: cell - 2))
                drawDisc(ctx, at: center(h), black: turn == 0, alpha: 0.45)
            }
        }

        // фишки
        for i in 0..<64 {
            let bit = UInt64(1) << UInt64(i)
            let isBlack = b & bit != 0
            guard isBlack || w & bit != 0 else { continue }
            let c = center(i)
            if let a = flipAnim[i] {
                let t = (now - a.start) / flipDur
                if t <= 0 { drawDisc(ctx, at: c, black: a.fromBlack); continue }
                let tt = min(1, t)
                let showBlack = tt < 0.5 ? a.fromBlack : !a.fromBlack
                drawDisc(ctx, at: c, black: showBlack, sx: CGFloat(abs(cos(Double.pi * tt))), lift: CGFloat(sin(Double.pi * tt)) * 0.55)
            } else if let p = placeAnim, p.idx == i {
                let e = min(1, (now - p.start) / 0.22)
                drawDisc(ctx, at: c, black: isBlack, scale: CGFloat(1.5 - 0.5 * e), alpha: CGFloat(e))
            } else {
                drawDisc(ctx, at: c, black: isBlack)
            }
        }

        // последний ход — красная точка
        if let l = lastMove, placeAnim == nil || placeAnim!.idx != l {
            let c = center(l)
            ctx.setFillColor(rgb(0.95, 0.25, 0.25, 0.95).cgColor)
            ctx.fillEllipse(in: CGRect(x: c.x - 4, y: c.y - 4, width: 8, height: 8))
        }

        if over { drawResult(ctx, inner) }
    }

    private func drawResult(_ ctx: CGContext, _ inner: NSRect) {
        let mineCount = (leftSide == 0 ? b : w).nonzeroBitCount
        let theirs = (leftSide == 0 ? w : b).nonzeroBitCount
        let title = twoPlayers ? (mineCount > theirs ? T("Победили чёрные") : (mineCount < theirs ? T("Победили белые") : T("Ничья")))
            : (mineCount > theirs ? T("Вы победили!") : (mineCount < theirs ? T("Вы проиграли") : T("Ничья")))
        let r = NSRect(x: inner.midX - 180, y: inner.midY - 80, width: 360, height: 160)
        let p = NSBezierPath(roundedRect: r, xRadius: 20, yRadius: 20)
        NSColor.black.withAlphaComponent(0.78).setFill()
        p.fill()
        NSColor(white: 1, alpha: 0.25).setStroke()
        p.lineWidth = 1.2
        p.stroke()
        text(title, NSRect(x: r.minX, y: r.minY + 22, width: r.width, height: 46), size: 34, weight: .bold, color: (twoPlayers || mineCount >= theirs) ? rgb(0.55, 0.95, 0.65) : rgb(1, 0.6, 0.55))
        text(String(format: T("Счёт %d : %d"), mineCount, theirs), NSRect(x: r.minX, y: r.minY + 76, width: r.width, height: 30), size: 22, weight: .medium, color: .white)
        text(T("Новая игра") + " — N", NSRect(x: r.minX, y: r.minY + 114, width: r.width, height: 24), size: 13, color: NSColor(white: 1, alpha: 0.6))
    }
}

final class ReversiWindowController: NSObject, NSWindowDelegate {
    static let shared = ReversiWindowController()
    private var window: NSWindow?
    private var game: ReversiView?

    func show() {
        if window == nil {
            let v = ReversiView(frame: NSRect(x: 0, y: 0, width: 600, height: 830))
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
            if !w.setFrameUsingName("ReversiWindow3") { w.center() }
            w.setFrameAutosaveName("ReversiWindow3")
            window = w
            game = v
            NotificationCenter.default.addObserver(self, selector: #selector(languageChanged), name: .languageChanged, object: nil)
        }
        window?.title = T("Реверси")
        NSApp.windows.compactMap { $0 as? PopupWindow }.forEach { $0.orderOut(nil) }
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
        if let g = game { window?.makeFirstResponder(g) }
    }

    @objc private func languageChanged() {
        game?.needsDisplay = true
        window?.title = T("Реверси")
    }
}
