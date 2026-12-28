import Cocoa

// MARK: - JezzBall («Передохни»)
//
// Классика: по полю летают шарики. Щелчок строит стену — она растёт одновременно в обе стороны. Если шарик
// заденет растущую половину стены, половина разрушается и теряется жизнь. Когда стена дошла до краёв,
// участки поля без шариков закрашиваются. Нужно закрыть 75% поля.

/// Простые синтезированные звуки (без файлов): WAV собирается в памяти
private enum JezzSound: Int, CaseIterable {
    case start, close, hit, done, over
    private static var cache: [Int: NSSound] = [:]

    /// ноты подряд: частота Гц (плавно меняется к `to`), длительность с, доля шума 0…1
    private var notes: [(f: Double, to: Double, d: Double, noise: Double)] {
        switch self {
        case .start: return [(500, 900, 0.10, 0)]
        case .close: return [(330, 330, 0.07, 0), (440, 440, 0.07, 0), (660, 660, 0.12, 0)]
        case .hit:   return [(220, 70, 0.28, 0.5)]
        case .done:  return [(523, 523, 0.12, 0), (659, 659, 0.12, 0), (784, 784, 0.12, 0), (1047, 1047, 0.30, 0)]
        case .over:  return [(392, 392, 0.18, 0), (330, 330, 0.18, 0), (262, 262, 0.18, 0), (196, 196, 0.40, 0)]
        }
    }

    private func wav() -> Data {
        let rate = 22050.0
        var samples = [Int16]()
        var phase = 0.0
        for n in notes {
            let count = Int(n.d * rate)
            for i in 0..<count {
                let u = Double(i) / Double(count)
                phase += 2 * Double.pi * (n.f + (n.to - n.f) * u) / rate
                let tone = sin(phase) > 0 ? 1.0 : -1.0
                let v = (tone * (1 - n.noise) + Double.random(in: -1...1) * n.noise) * 0.22 * min(1, (1 - u) * 6)
                samples.append(Int16(max(-1, min(1, v)) * 32767))
            }
        }
        var d = Data()
        func u32(_ v: UInt32) { var x = v.littleEndian; d.append(Data(bytes: &x, count: 4)) }
        func u16(_ v: UInt16) { var x = v.littleEndian; d.append(Data(bytes: &x, count: 2)) }
        d.append("RIFF".data(using: .ascii)!); u32(UInt32(36 + samples.count * 2))
        d.append("WAVEfmt ".data(using: .ascii)!); u32(16); u16(1); u16(1)
        u32(UInt32(rate)); u32(UInt32(rate) * 2); u16(2); u16(16)
        d.append("data".data(using: .ascii)!); u32(UInt32(samples.count * 2))
        for v in samples { u16(UInt16(bitPattern: v)) }
        return d
    }

    func play() {
        if JezzSound.cache[rawValue] == nil { JezzSound.cache[rawValue] = NSSound(data: wav()) }
        guard let snd = JezzSound.cache[rawValue] else { return }
        JezzSound.warming.remove(rawValue)
        snd.stop()
        snd.volume = 1
        snd.play()
    }

    private static var warming = Set<Int>()

    /// Заранее собирает все звуки и «прогревает» аудиосистему беззвучным запуском, чтобы первый настоящий звук не подвешивал игру
    static func warmUp() {
        for k in JezzSound.allCases {
            if cache[k.rawValue] == nil { cache[k.rawValue] = NSSound(data: k.wav()) }
            guard let snd = cache[k.rawValue] else { continue }
            warming.insert(k.rawValue)
            snd.volume = 0
            snd.play()
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                if warming.contains(k.rawValue) { warming.remove(k.rawValue); snd.stop(); snd.volume = 1 }
            }
        }
    }
}


final class JezzView: NSView {
    override var isFlipped: Bool { return true }
    override var acceptsFirstResponder: Bool { return true }

    // MARK: Параметры
    private let cell: CGFloat = 16
    private let cols = 50, rows = 30
    private let fx: CGFloat = 30, fy: CGFloat = 64
    private let ballR: CGFloat = 7
    private let goal = 75
    private let armSpeed: CGFloat = 15      // клеток в секунду

    private enum State { case playing, paused, levelDone, over }
    private struct Ball: Codable { var x: CGFloat; var y: CGFloat; var vx: CGFloat; var vy: CGFloat }
    private struct Cell: Codable { let x, y: Int }
    private struct Arm: Codable {
        var cells: [Cell] = []
        var dx = 0, dy = 0
        var startX = 0, startY = 0
        var seed = false                // первая половина несёт ещё и стартовую клетку
        var len: CGFloat = 0
        var done = false
    }

    // MARK: Состояние
    private var filled: [Bool] = []
    private var balls: [Ball] = []
    private var arms: [Arm] = []
    private var horizontal = true
    private var level = 1
    private var score = 0
    private var lives = 2
    private var lifeBonus = 0
    private var state: State = .playing
    private var autoPaused = false
    private var hover: (Int, Int)? = nil
    // MARK: Сохранение партии

    private struct SavedGame: Codable {
        let level, score, lives, lifeBonus: Int
        let horizontal, completed: Bool
        let filled: [Bool]
        let balls: [Ball]
        let arms: [Arm]
    }

    private let saveKey = "jezz.save.v1"
    private var stopFrames: (() -> Void)?
    private var rasterScale: CGFloat = 0
    private var boardImage, ballImage: NSImage?
    private var flash: CGFloat = 0
    private struct Spark {
        var p: CGPoint
        let velocity: CGVector
        var life: CGFloat
    }
    private struct Wave {
        let path: NSBezierPath
        let center: CGPoint
        let points: Int
        var age: CGFloat = 0
    }
    private var sparks: [Spark] = []
    private var waves: [Wave] = []

    @objc private func terminating(_ notification: Notification) { saveGame() }

    private func saveGame() {
        let defaults = UserDefaults.standard
        guard state != .over else { defaults.removeObject(forKey: saveKey); return }
        let game = SavedGame(level: level, score: score, lives: lives, lifeBonus: lifeBonus,
                             horizontal: horizontal, completed: state == .levelDone,
                             filled: filled, balls: balls, arms: arms)
        if let data = try? JSONEncoder().encode(game) { defaults.set(data, forKey: saveKey) }
    }

    private func restoreGame() -> Bool {
        guard let data = UserDefaults.standard.data(forKey: saveKey),
              let game = try? JSONDecoder().decode(SavedGame.self, from: data),
              game.filled.count == cols * rows, game.level > 0, game.level == game.balls.count - 1,
              game.lives > 0, game.lives <= game.balls.count, game.arms.count <= 2,
              game.balls.allSatisfy({ $0.x >= 0 && $0.x < fieldRect.width && $0.y >= 0 && $0.y < fieldRect.height }),
              game.arms.allSatisfy({ arm in
                  arm.len >= 0 && arm.len <= CGFloat(max(cols, rows) + 2)
                    && (0..<cols).contains(arm.startX) && (0..<rows).contains(arm.startY)
                    && [-1,0,1].contains(arm.dx) && [-1,0,1].contains(arm.dy)
                    && abs(arm.dx) + abs(arm.dy) == 1
                    && arm.cells.allSatisfy { (0..<cols).contains($0.x) && (0..<rows).contains($0.y) }
              }) else { return false }
        level = game.level; score = game.score; lives = game.lives; lifeBonus = game.lifeBonus
        horizontal = game.horizontal; filled = game.filled; balls = game.balls; arms = game.arms
        state = game.completed ? .levelDone : .paused
        return true
    }

    private var lastT: CFTimeInterval = 0

    private var recs: GameRecordsPanel?
    private let recsRect = NSRect(x: 860, y: 64, width: 190, height: 480)

    // MARK: Кнопки
    private let newBtn = NSRect(x: 30, y: 14, width: 130, height: 34)
    private let pauseBtn = NSRect(x: 170, y: 14, width: 110, height: 34)
    private let wallBtn = NSRect(x: 290, y: 14, width: 130, height: 34)

    override init(frame: NSRect) {
        super.init(frame: frame)
        recs = GameRecordsPanel(key: "jezz.records", host: self)
        recs?.onFinish = { [weak self] in self?.newGame() }
        if !restoreGame() { newGame() }
        NotificationCenter.default.addObserver(self, selector: #selector(terminating(_:)), name: NSApplication.willTerminateNotification, object: nil)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    // MARK: Игра

    private func idx(_ x: Int, _ y: Int) -> Int { return y * cols + x }

    private var fieldRect: NSRect {
        return NSRect(x: fx, y: fy, width: CGFloat(cols) * cell, height: CGFloat(rows) * cell)
    }

    private func newGame() {
        recs?.cancel()
        level = 1
        score = 0
        setupLevel()
    }

    private func setupLevel() {
        filled = Array(repeating: false, count: cols * rows)
        arms = []
        lives = level + 1
        lifeBonus = 0
        boardImage = nil
        sparks = []; waves = []; flash = 0
        let speed = min(300, 170 + 12 * CGFloat(level - 1))
        let angles: [CGFloat] = [35, 55, 125, 145, 215, 235, 305, 325]
        balls = []
        for _ in 0..<(level + 1) {
            let a = angles.randomElement()! * .pi / 180
            balls.append(Ball(x: CGFloat.random(in: 3...(CGFloat(cols) - 3)) * cell,
                              y: CGFloat.random(in: 3...(CGFloat(rows) - 3)) * cell,
                              vx: speed * cos(a), vy: speed * sin(a)))
        }
        state = .playing
        autoPaused = false
        startTimer()
        saveGame()
        needsDisplay = true
    }

    private func startTimer() {
        guard stopFrames == nil else { return }
        lastT = CACurrentMediaTime()
        if #available(macOS 14.0, *) {
            let link = displayLink(target: self, selector: #selector(frameReady(_:)))
            link.add(to: .main, forMode: .common)
            stopFrames = { link.invalidate() }
        } else {
            let fps = max(60, window?.screen?.maximumFramesPerSecond ?? NSScreen.main?.maximumFramesPerSecond ?? 60)
            let timer = Timer(timeInterval: 1 / Double(fps), repeats: true) { [weak self] _ in
                self?.tick(at: CACurrentMediaTime())
            }
            RunLoop.main.add(timer, forMode: .common)
            stopFrames = { timer.invalidate() }
        }
    }

    @available(macOS 14.0, *)
    @objc private func frameReady(_ link: CADisplayLink) {
        // Время показа кадра не зависит от того, когда освободился главный поток.
        tick(at: link.targetTimestamp)
    }

    private func stopTimer() {
        stopFrames?()
        stopFrames = nil
    }


    /// Окно потеряло фокус или закрыто: игра встаёт на паузу сама
    func autoPause() {
        saveGame()
        if state == .playing {
            state = .paused
            autoPaused = true
            stopTimer()
            needsDisplay = true
        }
    }

    /// Окно снова показано: продолжаем, если пауза была автоматической
    func resume() {
        if state == .paused && autoPaused {
            state = .playing
            autoPaused = false
            startTimer()
            needsDisplay = true
        }
    }

    private func togglePause() {
        defer { saveGame() }
        if state == .playing {
            state = .paused
            autoPaused = false
            stopTimer()
        } else if state == .paused {
            state = .playing
            autoPaused = false
            startTimer()
        }
        needsDisplay = true
    }

    private func tick(at now: CFTimeInterval) {
        guard state == .playing, now > lastT else { return }
        let dt = CGFloat(min(0.05, now - lastT))
        lastT = now
        let oldLives = lives, oldScore = score
        invalidateMotion()
        flash = max(0, flash - dt)
        for i in sparks.indices {
            sparks[i].p.x += sparks[i].velocity.dx * dt
            sparks[i].p.y += sparks[i].velocity.dy * dt
            sparks[i].life -= dt
        }
        sparks.removeAll { $0.life <= 0 }
        for i in waves.indices { waves[i].age += dt }
        waves.removeAll { $0.age >= 0.7 }
        let steps = max(1, Int(ceil(dt * 120 - 1e-5)))
        for _ in 0..<steps where state == .playing { update(dt / CGFloat(steps)) }
        if score != oldScore || lives != oldLives || state != .playing {
            needsDisplay = true
            saveGame()
        } else {
            invalidateMotion()
        }
    }

    private func invalidateMotion() {
        if flash > 0 || !waves.isEmpty || !sparks.isEmpty || !arms.isEmpty {
            setNeedsDisplay(fieldRect)
        } else {
            for b in balls {
                setNeedsDisplay(NSRect(x: fx + b.x - 32, y: fy + b.y - 32, width: 64, height: 64).integral.intersection(fieldRect))
            }
        }
    }

    private func breakWall(_ arm: Arm) {
        flash = 0.28
        for c in arm.cells {
            for _ in 0..<3 {
                let p = CGPoint(x: (CGFloat(c.x) + 0.5) * cell, y: (CGFloat(c.y) + 0.5) * cell)
                let v = CGVector(dx: CGFloat.random(in: -115...115), dy: CGFloat.random(in: -115...115))
                sparks.append(Spark(p: p, velocity: v, life: CGFloat.random(in: 0.15...0.4)))
            }
        }
    }


    // MARK: Физика

    private func isSolid(_ px: CGFloat, _ py: CGFloat) -> Bool {
        let cx = Int(floor(px / cell)), cy = Int(floor(py / cell))
        if cx < 0 || cy < 0 || cx >= cols || cy >= rows { return true }
        return filled[idx(cx, cy)]
    }

    private func moveBalls(_ dt: CGFloat) {
        let r = ballR
        for i in balls.indices {
            var b = balls[i]
            let ox = b.x, oy = b.y
            let nx = b.x + b.vx * dt
            let sx: CGFloat = b.vx > 0 ? 1 : -1
            if isSolid(nx + sx * r, b.y) || isSolid(nx + sx * r, b.y - r * 0.6) || isSolid(nx + sx * r, b.y + r * 0.6) {
                b.vx = -b.vx
            } else {
                b.x = nx
            }
            let ny = b.y + b.vy * dt
            let sy: CGFloat = b.vy > 0 ? 1 : -1
            if isSolid(b.x, ny + sy * r) || isSolid(b.x - r * 0.6, ny + sy * r) || isSolid(b.x + r * 0.6, ny + sy * r) {
                b.vy = -b.vy
            } else {
                b.y = ny
            }
            // угол: шарик попал точно в выступ стены по диагонали
            let dx: CGFloat = b.vx > 0 ? 1 : -1
            let dy: CGFloat = b.vy > 0 ? 1 : -1
            if isSolid(b.x + dx * r * 0.72, b.y + dy * r * 0.72) {
                b.x = ox; b.y = oy
                b.vx = -b.vx; b.vy = -b.vy
            }
            balls[i] = b
        }
    }

    private func ballTouches(_ b: Ball, cellX: Int, cellY: Int) -> Bool {
        let minX = CGFloat(cellX) * cell, minY = CGFloat(cellY) * cell
        let dx = max(minX - b.x, 0, b.x - (minX + cell))
        let dy = max(minY - b.y, 0, b.y - (minY + cell))
        let r = ballR * 0.92
        return dx * dx + dy * dy < r * r
    }

    private func growArms(_ dt: CGFloat) {
        for i in arms.indices where !arms[i].done {
            arms[i].len += armSpeed * dt
            let target = Int(arms[i].len) + (arms[i].seed ? 1 : 0)
            while arms[i].cells.count < target {
                let k = arms[i].cells.count + (arms[i].seed ? 0 : 1)
                let x = arms[i].startX + arms[i].dx * k
                let y = arms[i].startY + arms[i].dy * k
                if x < 0 || y < 0 || x >= cols || y >= rows || filled[idx(x, y)] {
                    arms[i].done = true
                    break
                }
                arms[i].cells.append(Cell(x: x, y: y))
            }
        }
    }

    private func update(_ dt: CGFloat) {
        moveBalls(dt)
        growArms(dt)

        // шарик задел растущую стену: половина разрушена, минус жизнь
        var i = 0
        while i < arms.count {
            var hit = false
            if !arms[i].done {
                outer: for c in arms[i].cells {
                    for b in balls where ballTouches(b, cellX: c.x, cellY: c.y) { hit = true; break outer }
                }
            }
            if hit {
                breakWall(arms[i])
                arms.remove(at: i)
                lives -= 1
                JezzSound.hit.play()
                if lives <= 0 {
                    lives = 0
                    JezzSound.over.play()
                    state = .over
                    stopTimer()
                    if score > 0 { recs?.beginEntry(score: score, in: recsRect) }
                    return
                }
            } else {
                i += 1
            }
        }

        // дошедшие до края половины становятся твёрдыми
        let previous = filled
        var added = 0
        var j = 0
        var changed = false
        while j < arms.count {
            if arms[j].done {
                for c in arms[j].cells where !filled[idx(c.x, c.y)] {
                    filled[idx(c.x, c.y)] = true
                    added += 1
                }
                arms.remove(at: j)
                changed = true
            } else {
                j += 1
            }
        }
        if changed {
            JezzSound.close.play()
            added += capture()
            score += added * level
            boardImage = nil
            let region = NSBezierPath()
            for k in filled.indices where filled[k] && !previous[k] {
                region.appendRect(NSRect(x: CGFloat(k % cols) * cell, y: CGFloat(k / cols) * cell, width: cell, height: cell))
            }
            let center = CGPoint(x: region.bounds.midX, y: region.bounds.midY)
            waves.append(Wave(path: region, center: center, points: added * level))
            if filledPercent >= goal {
                lifeBonus = lives * 50 * level
                score += lifeBonus
                JezzSound.done.play()
                state = .levelDone
                stopTimer()
            }
        }
    }

    /// Закрашивает участки поля, в которых нет шариков; возвращает число закрашенных клеток
    private func capture() -> Int {
        var seen = Array(repeating: false, count: cols * rows)
        var stack: [(Int, Int)] = []
        for b in balls {
            let cx = min(cols - 1, max(0, Int(b.x / cell)))
            let cy = min(rows - 1, max(0, Int(b.y / cell)))
            if !filled[idx(cx, cy)] && !seen[idx(cx, cy)] {
                seen[idx(cx, cy)] = true
                stack.append((cx, cy))
            }
        }
        while let (x, y) = stack.popLast() {
            for (dx, dy) in [(1, 0), (-1, 0), (0, 1), (0, -1)] {
                let nx = x + dx, ny = y + dy
                if nx < 0 || ny < 0 || nx >= cols || ny >= rows { continue }
                let k = idx(nx, ny)
                if !filled[k] && !seen[k] {
                    seen[k] = true
                    stack.append((nx, ny))
                }
            }
        }
        var n = 0
        for k in 0..<(cols * rows) where !filled[k] && !seen[k] {
            filled[k] = true
            n += 1
        }
        return n
    }

    private var filledPercent: Int {
        let n = filled.reduce(0) { $0 + ($1 ? 1 : 0) }
        return n * 100 / (cols * rows)
    }

    private func startWall(_ cx: Int, _ cy: Int) {
        guard state == .playing, arms.isEmpty, !filled[idx(cx, cy)] else { return }
        var a = Arm(), b = Arm()
        if horizontal { a.dx = -1; b.dx = 1 } else { a.dy = -1; b.dy = 1 }
        a.startX = cx; a.startY = cy; a.seed = true
        b.startX = cx; b.startY = cy
        arms = [a, b]
        JezzSound.start.play()
        growArms(0)
        needsDisplay = true
    }

    // MARK: Мышь и клавиатура

    private func cellAt(_ e: NSEvent) -> (Int, Int)? {
        let p = convert(e.locationInWindow, from: nil)
        let fr = fieldRect
        if !fr.contains(p) { return nil }
        let cx = min(cols - 1, Int((p.x - fx) / cell))
        let cy = min(rows - 1, Int((p.y - fy) / cell))
        return (cx, cy)
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        for t in trackingAreas { removeTrackingArea(t) }
        addTrackingArea(NSTrackingArea(rect: bounds,
                                       options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
                                       owner: self, userInfo: nil))
    }

    override func resetCursorRects() {
        addCursorRect(fieldRect, cursor: .crosshair)
    }

    override func mouseMoved(with e: NSEvent) {
        let next = cellAt(e)
        if hover?.0 == next?.0 && hover?.1 == next?.1 { return }
        hover = next
        if state == .playing && arms.isEmpty { setNeedsDisplay(fieldRect) }
    }

    override func mouseExited(with e: NSEvent) {
        hover = nil
        needsDisplay = true
    }

    override func mouseDown(with e: NSEvent) {
        window?.makeFirstResponder(self)
        let p = convert(e.locationInWindow, from: nil)
        if newBtn.contains(p) { newGame(); return }
        if pauseBtn.contains(p) { togglePause(); return }
        if wallBtn.contains(p) { horizontal.toggle(); needsDisplay = true; return }
        switch state {
        case .over:
            if recs?.entering != true { newGame() }
        case .levelDone:
            level += 1
            setupLevel()
        case .paused:
            togglePause()
        case .playing:
            if let c = cellAt(e) { startWall(c.0, c.1) }
        }
    }

    override func rightMouseDown(with e: NSEvent) {
        horizontal.toggle()
        needsDisplay = true
    }

    override func keyDown(with e: NSEvent) {
        // по кодам клавиш, чтобы работало и в русской раскладке
        switch e.keyCode {
        case 49:            // пробел
            horizontal.toggle()
            needsDisplay = true
        case 35:            // P
            togglePause()
        default:
            super.keyDown(with: e)
        }
    }

    // MARK: Рисование

    private func col(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, _ a: CGFloat = 1) -> NSColor {
        return NSColor(calibratedRed: r, green: g, blue: b, alpha: a)
    }

    private func drawString(_ s: String, _ rect: NSRect, size: CGFloat, color: NSColor,
                            align: NSTextAlignment = .left, bold: Bool = false) {
        let ps = NSMutableParagraphStyle()
        ps.alignment = align
        let font = bold ? NSFont.boldSystemFont(ofSize: size) : NSFont.systemFont(ofSize: size)
        (s as NSString).draw(in: rect, withAttributes: [.font: font, .foregroundColor: color, .paragraphStyle: ps])
    }

    private func drawButton(_ r: NSRect, _ title: String) {
        let path = NSBezierPath(roundedRect: r, xRadius: 8, yRadius: 8)
        (r == newBtn ? ink(0x147bf0) : ink(0x284465)).setFill()
        path.fill()
        NSColor(white: 1, alpha: 0.35).setStroke()
        path.lineWidth = 1
        path.stroke()
        drawString(title, NSRect(x: r.minX, y: r.minY + 8, width: r.width, height: 18), size: 13,
                   color: .white, align: .center)
    }

    /// Контуры твёрдых клеток (в координатах поля): заливка, светлые и тёмные грани
    private func buildSolidPaths() -> (NSBezierPath, NSBezierPath, NSBezierPath) {
        let base = NSBezierPath(), light = NSBezierPath(), dark = NSBezierPath()
        func solid(_ x: Int, _ y: Int) -> Bool {
            if x < 0 || y < 0 || x >= cols || y >= rows { return false }
            return filled[idx(x, y)]
        }
        for y in 0..<rows {
            for x in 0..<cols where filled[idx(x, y)] {
                let px = CGFloat(x) * cell, py = CGFloat(y) * cell
                base.appendRect(NSRect(x: px, y: py, width: cell, height: cell))
                if !solid(x, y - 1) { light.appendRect(NSRect(x: px, y: py, width: cell, height: 2)) }
                if !solid(x - 1, y) { light.appendRect(NSRect(x: px, y: py, width: 2, height: cell)) }
                if !solid(x, y + 1) { dark.appendRect(NSRect(x: px, y: py + cell - 2, width: cell, height: 2)) }
                if !solid(x + 1, y) { dark.appendRect(NSRect(x: px + cell - 2, y: py, width: 2, height: cell)) }
            }
        }
        return (base, light, dark)
    }

    private func ink(_ rgb: Int, _ alpha: CGFloat = 1) -> NSColor {
        NSColor(srgbRed: CGFloat(rgb >> 16) / 255, green: CGFloat((rgb >> 8) & 255) / 255,
                blue: CGFloat(rgb & 255) / 255, alpha: alpha)
    }

    private func glow(_ p: CGPoint, _ radius: CGFloat, _ color: NSColor) {
        NSGradient(colors: [color, color.withAlphaComponent(0)])?.draw(
            fromCenter: p, radius: 0, toCenter: p, radius: radius, options: [])
    }

    private func raster(_ size: NSSize, paint: (NSRect) -> Void) -> NSImage? {
        let w = Int(ceil(size.width * rasterScale)), h = Int(ceil(size.height * rasterScale))
        guard w > 0, h > 0, let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: w, pixelsHigh: h,
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
            bytesPerRow: 0, bitsPerPixel: 0), let graphics = NSGraphicsContext(bitmapImageRep: rep) else { return nil }
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        let context = graphics.cgContext
        context.translateBy(x: 0, y: CGFloat(h))
        context.scaleBy(x: rasterScale, y: -rasterScale)
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: true)
        paint(NSRect(origin: .zero, size: size))
        rep.size = size
        let image = NSImage(size: size)
        image.addRepresentation(rep)
        return image
    }

    private func drawBoard() {
        let area = NSRect(origin: .zero, size: fieldRect.size)
        NSGradient(colors: [ink(0x091429), ink(0x0c1a34)])?.draw(in: area, angle: 90)
        ink(0x70bfff, 0.10).setFill()
        for x in 1..<cols {
            for y in 1..<rows {
                NSRect(x: CGFloat(x) * cell, y: CGFloat(y) * cell, width: 1.5, height: 1.5).fill()
            }
        }
        let (base, light, dark) = buildSolidPaths()
        guard !base.isEmpty else { return }
        NSGradient(colors: [ink(0x3869a8), ink(0x1e4478)])?.draw(in: base, angle: 75)
        NSGraphicsContext.saveGraphicsState()
        base.addClip()
        ink(0x7bbaff, 0.11).setFill()
        for x in 1..<cols { NSRect(x: CGFloat(x) * cell, y: 0, width: 1, height: area.height).fill() }
        for y in 1..<rows { NSRect(x: 0, y: CGFloat(y) * cell, width: area.width, height: 1).fill() }
        NSGraphicsContext.restoreGraphicsState()
        ink(0x80caff).setFill()
        light.fill()
        ink(0x122f59).setFill()
        dark.fill()
    }

    private func drawBall(_ b: Ball) {
        let speed = max(1, hypot(b.vx, b.vy))
        for j in (1...6).reversed() {
            let distance = CGFloat(j) * 4
            let x = b.x - b.vx * distance / speed, y = b.y - b.vy * distance / speed
            if isSolid(x, y) { continue }
            let r = 6 - CGFloat(j) * 0.7
            ink(0xff5442, CGFloat(7 - j) * 0.05).setFill()
            NSBezierPath(ovalIn: NSRect(x: x - r, y: y - r, width: r * 2, height: r * 2)).fill()
        }
        if ballImage == nil {
            ballImage = raster(NSSize(width: 44, height: 44)) { rect in
                glow(CGPoint(x: rect.midX, y: rect.midY), 22, ink(0xff483a, 0.55))
                let orb = NSBezierPath(ovalIn: rect.insetBy(dx: 22 - ballR, dy: 22 - ballR))
                NSGradient(colors: [ink(0xffeded), ink(0xff563e), ink(0xd91548)])?.draw(
                    in: orb, relativeCenterPosition: NSPoint(x: -0.35, y: -0.35))
            }
        }
        ballImage?.draw(in: NSRect(x: b.x - 22, y: b.y - 22, width: 44, height: 44), from: .zero,
                        operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
    }

    private func drawArm(_ arm: Arm) {
        guard let first = arm.cells.first, let last = arm.cells.last else { return }
        let rect = NSRect(x: CGFloat(min(first.x, last.x)) * cell, y: CGFloat(min(first.y, last.y)) * cell,
                          width: CGFloat(abs(last.x - first.x) + 1) * cell, height: CGFloat(abs(last.y - first.y) + 1) * cell)
        let across = arm.dx != 0
        NSGradient(colors: [ink(0x83fffb), ink(0x02c4cf), ink(0x0477ac)])?.draw(in: rect, angle: across ? 90 : 0)
        ink(0xf2ffff, 0.8).setFill()
        rect.insetBy(dx: across ? 0 : cell / 2 - 1, dy: across ? cell / 2 - 1 : 0).fill()
        let tip = NSRect(x: CGFloat(last.x) * cell, y: CGFloat(last.y) * cell, width: cell, height: cell)
        glow(CGPoint(x: tip.midX, y: tip.midY), 27, ink(0x32faff, 0.85))
        ink(0xe6ffff).setFill()
        NSBezierPath(roundedRect: tip.insetBy(dx: 2, dy: 2), xRadius: 3, yRadius: 3).fill()
    }

    private func drawGuide() {
        guard state == .playing, arms.isEmpty, let (x, y) = hover, !filled[idx(x, y)] else { return }
        let cx = (CGFloat(x) + 0.5) * cell, cy = (CGFloat(y) + 0.5) * cell
        let dx = horizontal ? 1 : 0, dy = horizontal ? 0 : 1
        for sign in [-1, 1] {
            var a = x, b = y
            while (0..<cols).contains(a), (0..<rows).contains(b), !filled[idx(a, b)] {
                a += sign * dx; b += sign * dy
            }
            let vx = CGFloat(sign * dx), vy = CGFloat(sign * dy)
            let end = CGPoint(x: (CGFloat(a) + 0.5 - vx / 2) * cell, y: (CGFloat(b) + 0.5 - vy / 2) * cell)
            let path = NSBezierPath()
            path.move(to: CGPoint(x: cx, y: cy)); path.line(to: end)
            path.setLineDash([5, 5], count: 2, phase: 0)
            ink(0x8aefff, 0.65).setStroke(); path.stroke()
            let arrow = NSBezierPath()
            let d = min(13, hypot(end.x - cx, end.y - cy) - 1)
            arrow.move(to: CGPoint(x: cx + vx * (d - 5) - vy * 4, y: cy + vy * (d - 5) + vx * 4))
            arrow.line(to: CGPoint(x: cx + vx * d, y: cy + vy * d))
            arrow.line(to: CGPoint(x: cx + vx * (d - 5) + vy * 4, y: cy + vy * (d - 5) - vx * 4))
            arrow.lineWidth = 2
            ink(0xbaffff).setStroke(); arrow.stroke()
        }
    }

    private func drawEffects() {
        for wave in waves {
            let opacity = max(0, 1 - wave.age / 0.7)
            NSGraphicsContext.saveGraphicsState()
            wave.path.addClip()
            ink(0x65fff8, 0.25 * opacity).setFill()
            wave.path.bounds.fill()
            let radius = max(1, wave.age * 1.6 * hypot(wave.path.bounds.width, wave.path.bounds.height))
            let ring = NSBezierPath(ovalIn: NSRect(x: wave.center.x - radius, y: wave.center.y - radius,
                                                   width: radius * 2, height: radius * 2))
            ring.lineWidth = 9
            ink(0xa6ffff, opacity * 0.5).setStroke(); ring.stroke()
            NSGraphicsContext.restoreGraphicsState()
            let x = max(0, min(fieldRect.width - 90, wave.center.x - 45))
            let y = max(0, min(fieldRect.height - 24, wave.center.y - wave.age * 45))
            drawString("+\(wave.points)", NSRect(x: x, y: y, width: 90, height: 24), size: 17,
                       color: ink(0xffffff, opacity), align: .center, bold: true)
        }
        for spark in sparks {
            let r = max(1, spark.life * 11)
            ink(0x9fffff, min(1, spark.life * 5)).setFill()
            NSRect(x: spark.p.x, y: spark.p.y, width: r, height: r * 0.65).fill()
        }
    }

    private func drawChrome() {
        NSGradient(colors: [ink(0x142945), ink(0x0b1329), ink(0x171831)])?.draw(in: bounds, angle: 72)
        drawButton(newBtn, T("Новая игра"))
        drawButton(pauseBtn, state == .paused ? T("Продолжить") : T("Пауза"))
        drawButton(wallBtn, horizontal ? T("Стена") + " ↔" : T("Стена") + " ↕")
        let hearts = lives > 5 ? "♥ × \(lives)" : String(repeating: "♥", count: max(0, lives))
        drawString(hearts, NSRect(x: 440, y: 17, width: 110, height: 28), size: 20, color: col(1, 0.35, 0.40))
        drawString(T("Уровень") + ": \(level)   " + T("Очки") + ": \(score)",
                   NSRect(x: 560, y: 22, width: 270, height: 20), size: 13, color: .white, align: .right)
        drawString("JEZZBALL", NSRect(x: 854, y: 17, width: 200, height: 28), size: 20,
                   color: ink(0x78e4ff), align: .center, bold: true)
        let panel = NSBezierPath(roundedRect: recsRect.insetBy(dx: -10, dy: 0), xRadius: 10, yRadius: 10)
        ink(0x091329, 0.84).setFill(); panel.fill()
        ink(0x8dbaff, 0.23).setStroke(); panel.stroke()
        recs?.draw(in: recsRect, rankColors: [ink(0xffcf63), ink(0xc0d9ef), ink(0xf29762), ink(0x8499bb)])
        let percent = filledPercent
        drawString(T("Захвачено").uppercased(), NSRect(x: 864, y: 422, width: 170, height: 16),
                   size: 10, color: ink(0x9caec9), bold: true)
        drawString("\(percent)%", NSRect(x: 862, y: 440, width: 112, height: 48), size: 36, color: .white, bold: true)
        drawString(T("Цель") + " \(goal)%", NSRect(x: 959, y: 459, width: 84, height: 20),
                   size: 13, color: ink(0x9ab4d6), align: .right)
        var bar = NSRect(x: 864, y: 494, width: 182, height: 8)
        ink(0x273b58).setFill()
        NSBezierPath(roundedRect: bar, xRadius: 4, yRadius: 4).fill()
        bar.size.width *= min(1, CGFloat(percent) / CGFloat(goal))
        ink(0x4fe9dc).setFill()
        if percent > 0 { NSBezierPath(roundedRect: bar, xRadius: 4, yRadius: 4).fill() }
        let caption = percent >= goal ? T("Цель достигнута") : String(format: T("Осталось %d п. п."), goal - percent)
        drawString(caption, NSRect(x: 864, y: 511, width: 185, height: 20), size: 12, color: ink(0x99b0cc))
        drawString(T("Клик — построить стену · правый клик или пробел — повернуть стену"),
                   NSRect(x: 30, y: fieldRect.maxY + 12, width: 560, height: 18), size: 12, color: ink(0xa6b8cf))
        drawString(T("P — пауза"), NSRect(x: 690, y: fieldRect.maxY + 12, width: 140, height: 18),
                   size: 12, color: ink(0x99b0cc), align: .right)
    }

    override func draw(_ dirtyRect: NSRect) {
        let scale = window?.backingScaleFactor ?? NSGraphicsContext.current?.cgContext.ctm.a ?? 1
        if scale != rasterScale {
            rasterScale = scale
            boardImage = nil; ballImage = nil
        }
        let fr = fieldRect
        if !fr.contains(dirtyRect) { drawChrome() }
        if boardImage == nil { boardImage = raster(fr.size) { _ in drawBoard() } }
        NSGraphicsContext.saveGraphicsState()
        NSBezierPath(rect: fr).addClip()
        let tr = NSAffineTransform()
        tr.translateX(by: fx, yBy: fy)
        tr.concat()
        let area = NSRect(origin: .zero, size: fr.size)
        if let boardImage {
            boardImage.draw(in: area, from: .zero, operation: .copy, fraction: 1, respectFlipped: true, hints: nil)
        } else { drawBoard() }
        drawGuide()
        for arm in arms { drawArm(arm) }
        if state == .playing || state == .paused { drawEffects() }
        for b in balls { drawBall(b) }
        NSGraphicsContext.restoreGraphicsState()
        let border = NSBezierPath(rect: fr.insetBy(dx: -1, dy: -1))
        border.lineWidth = 2
        ink(0x8cb3f2, 0.5).setStroke(); border.stroke()
        if flash > 0 {
            let alert = NSBezierPath(rect: fr.insetBy(dx: 2, dy: 2))
            alert.lineWidth = 4
            ink(0xff4260, min(1, flash / 0.28)).setStroke(); alert.stroke()
        }
        // завеса и надписи
        var title = "", sub = ""
        switch state {
        case .paused:
            title = T("Пауза"); sub = T("Нажмите, чтобы продолжить")
        case .levelDone:
            title = T("Уровень") + " \(level) " + T("пройден!")
            sub = T("Бонус за жизни") + ": +\(lifeBonus)   ·   " + T("Нажмите, чтобы продолжить")
        case .over:
            title = T("Игра окончена")
            sub = T("Очки") + ": \(score)   ·   " + T("Нажмите, чтобы начать заново")
        case .playing:
            break
        }
        if !title.isEmpty {
            NSColor(white: 0, alpha: 0.58).setFill()
            fr.fill()
            drawString(title, NSRect(x: fr.minX, y: fr.midY - 36, width: fr.width, height: 40), size: 30,
                       color: .white, align: .center, bold: true)
            drawString(sub, NSRect(x: fr.minX, y: fr.midY + 10, width: fr.width, height: 22), size: 15,
                       color: NSColor(white: 1, alpha: 0.85), align: .center)
        }
    }

}

final class JezzWindowController: NSObject, NSWindowDelegate {
    static let shared = JezzWindowController()
    private var window: NSWindow?
    private var game: JezzView?

    private var title: String { return "JezzBall" }

    func show() {
        if window == nil {
            let size = NSSize(width: 1070, height: 600)
            JezzSound.warmUp()
            let v = JezzView(frame: NSRect(origin: .zero, size: size))
            let w = NSWindow(contentRect: NSRect(origin: .zero, size: size),
                             styleMask: [.titled, .closable, .miniaturizable],
                             backing: .buffered, defer: false)
            w.isReleasedWhenClosed = false
            GameHost.install(w, v)
            w.delegate = self
            if !w.setFrameUsingName("JezzBallWindow") { w.center() }
            w.setFrameAutosaveName("JezzBallWindow")
            window = w
            game = v
            NotificationCenter.default.addObserver(self, selector: #selector(languageChanged), name: .languageChanged, object: nil)
        }
        window?.title = title
        NSApp.windows.compactMap { $0 as? PopupWindow }.forEach { $0.orderOut(nil) }
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
        if let g = game {
            window?.makeFirstResponder(g)
            g.resume()
        }
    }

    @objc private func languageChanged() {
        game?.needsDisplay = true
    }

    func windowDidResignKey(_ notification: Notification) { game?.autoPause() }
    func windowWillClose(_ notification: Notification) { game?.autoPause() }
}
