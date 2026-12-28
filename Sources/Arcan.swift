// «Передохни»: Arcan — классический арканоид, перенесённый с Qt/C++ («SnakeLive/Arkan») на Swift.
// Кирпичи с бонусами оригинала: неубиваемая стенка снизу, пробивной шар с широкой битой, ускорение, замедление,
// ещё один шар и сброс эффектов. Уровни, три жизни, рекорды. Звуки — в папке ArcanRes внутри приложения.
import AppKit

// MARK: - Ресурсы и звуки

private enum ArcanRes {
    private static let dir: URL? = Bundle.main.resourceURL?.appendingPathComponent("ArcanRes")

    static func url(_ name: String) -> URL? { return dir?.appendingPathComponent(name) }
}

private enum ArcanSound: Int {
    case ping, bat, life, win, over
    private static var cache: [Int: NSSound] = [:]

    /// (частота Гц, длительность с) — ноты подряд, прямоугольная волна как в старых играх
    private func notes() -> [(Double, Double)] {
        switch self {
        case .ping: return []
        case .bat:  return [(330, 0.05)]
        case .life: return [(440, 0.12), (330, 0.12), (220, 0.25)]
        case .win:  return [(523, 0.1), (659, 0.1), (784, 0.1), (1047, 0.25)]
        case .over: return [(392, 0.15), (330, 0.15), (262, 0.15), (196, 0.4)]
        }
    }

    private func wav() -> Data {
        let rate = 22050.0
        var samples = [Int16]()
        var phase = 0.0
        for (f, d) in notes() {
            let count = Int(d * rate)
            for i in 0..<count {
                let u = Double(i) / Double(count)
                phase += 2 * Double.pi * f / rate
                let v = (sin(phase) > 0 ? 1.0 : -1.0) * 0.2 * min(1, (1 - u) * 5)
                samples.append(Int16(max(-1, min(1, v)) * 32767))
            }
        }
        var data = Data()
        func u32(_ v: UInt32) { var x = v.littleEndian; data.append(Data(bytes: &x, count: 4)) }
        func u16(_ v: UInt16) { var x = v.littleEndian; data.append(Data(bytes: &x, count: 2)) }
        data.append("RIFF".data(using: .ascii)!); u32(UInt32(36 + samples.count * 2))
        data.append("WAVEfmt ".data(using: .ascii)!); u32(16); u16(1); u16(1)
        u32(UInt32(rate)); u32(UInt32(rate) * 2); u16(2); u16(16)
        data.append("data".data(using: .ascii)!); u32(UInt32(samples.count * 2))
        for v in samples { u16(UInt16(bitPattern: v)) }
        return data
    }

    private func sound() -> NSSound? {
        if let s = ArcanSound.cache[rawValue] { return s }
        let s: NSSound?
        if self == .ping {
            s = ArcanRes.url("ping.wav").flatMap { NSSound(contentsOf: $0, byReference: false) }
        } else {
            s = NSSound(data: wav())
        }
        if let s = s { ArcanSound.cache[rawValue] = s }
        return s
    }

    func play() {
        guard let s = sound() else { return }
        s.stop()
        s.volume = 1
        s.play()
    }

    /// Собирает звуки заранее и беззвучно запускает — первый настоящий звук не подвешивает игру
    static func warmUp() {
        for k in [ArcanSound.ping, .bat, .life, .win, .over] {
            guard let s = k.sound() else { continue }
            s.volume = 0
            s.play()
            s.stop()
        }
    }
}

// MARK: - Игра

/// Какие бонусные кирпичи попадаются на уровнях (чем чаще номер в списке, тем чаще кирпич); 11 — жизнь, самый редкий
private let arcanBonusPool: [Int] = [5, 6, 7, 8, 9, 10, 10, 12, 12, 13, 13, 14, 14, 15, 15, 16, 16, 17, 18, 18, 11]

private struct ArcanBrick {
    var rect: CGRect
    var tip: Int            // 1, 2 — обычные; 3 — два удара; 4 — три удара; 5…18 — бонусы
    var hits: Int           // сколько ударов ещё нужно
    var bump = 0.0          // «подпрыгивание» после удара
    var delay = 0.0         // когда кирпич «влетает» в начале уровня
    var points: Int { return tip <= 2 ? 10 : (tip == 3 ? 20 : (tip == 4 ? 30 : 15)) }
}

private struct ArcanBall {
    var p: CGPoint          // центр
    var d: CGVector         // единичное направление
    var stuck: CGFloat? = nil   // липкая бита: смещение шара от левого края биты, пока он приклеен
    var stuckT = 0.0
}

private struct ArcanPart {
    var p: CGPoint
    var v: CGVector
    var life: Double
    var color: NSColor
    var size: CGFloat
}

private struct ArcanFloat {
    var text: String
    var p: CGPoint
    var life: Double
}

final class ArcanView: NSView {
    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }

    private enum State { case ready, playing, paused, levelDone, over }

    // поле 400×600, как в оригинале
    private let W: CGFloat = 400, H: CGFloat = 600
    private let origin = CGPoint(x: 20, y: 56)
    private let batY: CGFloat = 548
    private let wallY: CGFloat = 585

    private var bricks: [ArcanBrick] = []
    private var balls: [ArcanBall] = []
    private var batX: CGFloat = 170
    private var level = 1, score = 0, lives = 3
    private var state: State = .ready
    private var autoPaused = false
    private var floats: [ArcanFloat] = []
    private var parts: [ArcanPart] = []
    private var trail: [(p: CGPoint, life: Double, r: CGFloat)] = []
    private var levelT = 0.0
    private var brickImages: [Int: NSImage] = [:]

    // эффекты бонусов: оставшееся время, секунды
    private var wallT = 0.0, bigT = 0.0, speedT = 0.0
    private var wideT = 0.0, narrowT = 0.0, stickyT = 0.0, doubleT = 0.0
    private var laserT = 0.0, laserCD = 0.0
    private var shots: [CGPoint] = []
    private var speedMul = 1.0
    private var restoring = true
    private var leftDown = false, rightDown = false

    private var backdrop: NSImage?
    private var rasterScale: CGFloat = 0
    private var hearts: [Bool: NSImage] = [:]
    private var stopFrames: (() -> Void)?
    private var lastT: CFTimeInterval = 0

    private var recs: GameRecordsPanel?
    private let recsRect = NSRect(x: 470, y: 56, width: 190, height: 480)
    /// Игра нарисована в фиксированном размере и стоит по центру окна, даже если окно больше (например, во весь экран)
    private let designW: CGFloat = 690, designH: CGFloat = 700
    var designSize: NSSize { return NSSize(width: designW, height: designH) }
    private var off: CGPoint { return CGPoint(x: max(0, (bounds.width - designW) / 2), y: max(0, (bounds.height - designH) / 2)) }
    private func loc(_ e: NSEvent) -> CGPoint {
        let q = convert(e.locationInWindow, from: nil)
        return CGPoint(x: q.x - off.x, y: q.y - off.y)
    }
    private let newBtn = NSRect(x: 150, y: 12, width: 120, height: 30)
    private let pauseBtn = NSRect(x: 280, y: 12, width: 110, height: 30)

    private var big: Bool { return bigT > 0 }
    private var ballR: CGFloat { return big ? 15 : 10 }
    private var batW: CGFloat {
        var w: CGFloat = big ? 100 : 70
        if wideT > 0 { w *= 1.45 }
        if narrowT > 0 { w *= 0.65 }
        return w
    }
    private var baseSpeed: Double { return 260 * min(1.6, 1 + 0.06 * Double(level - 1)) }

    override init(frame: NSRect) {
        super.init(frame: frame)
        recs = GameRecordsPanel(key: "arcan.records", host: self)
        recs?.onFinish = { [weak self] in self?.newGame() }
        newGame()
        restoreGame()
        restoring = false
        NotificationCenter.default.addObserver(forName: NSApplication.willTerminateNotification, object: nil, queue: .main) { [weak self] _ in self?.saveGame() }
    }

    // MARK: Сохранение партии

    private func saveGame() {
        if restoring { return }
        let d = UserDefaults.standard
        if state == .over || (bricks.isEmpty && state != .levelDone) { d.removeObject(forKey: "arcan.save"); return }
        var m: [String: Any] = ["level": state == .levelDone ? level + 1 : level, "score": score, "lives": lives]
        if state == .levelDone {
            m["fresh"] = true
        } else {
            m["bat"] = Double(batX)
            m["bricks"] = bricks.map { [Double($0.rect.minX), Double($0.rect.minY), Double($0.tip), Double($0.hits)] }
            m["balls"] = balls.map { [Double($0.p.x), Double($0.p.y), Double($0.d.dx), Double($0.d.dy), Double($0.stuck ?? -999)] }
            m["fx"] = [wallT, bigT, speedT, speedMul, wideT, narrowT, stickyT, doubleT, laserT]
            m["playing"] = (state == .playing || state == .paused)
        }
        d.set(m, forKey: "arcan.save")
    }

    private func restoreGame() {
        guard let m = UserDefaults.standard.dictionary(forKey: "arcan.save"),
              let lv = m["level"] as? Int, let sc = m["score"] as? Int, let lf = m["lives"] as? Int else { return }
        level = max(1, lv); score = sc; lives = max(1, lf)
        if m["fresh"] as? Bool == true { setupLevel(); return }
        guard let bs = m["bricks"] as? [[Double]], let bl = m["balls"] as? [[Double]] else { return }
        let br = bs.filter { $0.count == 4 }.map {
            ArcanBrick(rect: CGRect(x: $0[0], y: $0[1], width: 40, height: 30), tip: Int($0[2]), hits: max(1, Int($0[3])))
        }
        if br.isEmpty { setupLevel(); return }
        bricks = br
        if let fx = m["fx"] as? [Double], fx.count == 9 {
            wallT = fx[0]; bigT = fx[1]; speedT = fx[2]; speedMul = max(1, fx[3])
            wideT = fx[4]; narrowT = fx[5]; stickyT = fx[6]; doubleT = fx[7]; laserT = fx[8]
        }
        batX = CGFloat(m["bat"] as? Double ?? 170); clampBat()
        balls = bl.filter { $0.count == 5 }.map {
            var b = ArcanBall(p: CGPoint(x: $0[0], y: $0[1]), d: CGVector(dx: $0[2], dy: $0[3]))
            if $0[4] > -900 { b.stuck = CGFloat($0[4]) }
            return b
        }
        floats = []; parts = []; trail = []; shots = []
        levelT = 10
        if balls.isEmpty { resetBall() } else { state = (m["playing"] as? Bool ?? false) ? .paused : .ready }
        autoPaused = false
        needsDisplay = true
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    deinit { stopFrames?() }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach { removeTrackingArea($0) }
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .activeInKeyWindow, .inVisibleRect], owner: self, userInfo: nil))
    }

    // MARK: Уровни

    private func newGame() {
        recs?.cancel()
        level = 1; score = 0; lives = 3
        setupLevel()
    }

    private func setupLevel() {
        buildBricks()
        resetBall()

        floats = []; parts = []; trail = []; levelT = 0
        autoPaused = false
        startTimer()
        saveGame()
        needsDisplay = true
    }

    /// Сетка 10 столбцов, левая половина случайная, правая — зеркальная (как в оригинале); с уровнем строк больше
    private func buildBricks() {
        bricks = []
        let rows = min(9, 3 + level)
        for r in 0..<rows {
            for c in 0..<5 {
                if Double.random(in: 0...1) > 0.78 { continue }
                let roll = Double.random(in: 0...1)
                let heavy = min(0.35, 0.05 * Double(level))
                var tip: Int
                if roll < 0.18 { tip = arcanBonusPool.randomElement() ?? 5 }
                else if roll < 0.18 + heavy / 2 { tip = 4 }
                else if roll < 0.18 + heavy { tip = 3 }
                else { tip = Int.random(in: 1...2) }
                let y = 44 + CGFloat(r) * 32
                for x in [CGFloat(c) * 40, W - 40 - CGFloat(c) * 40] {
                    bricks.append(ArcanBrick(rect: CGRect(x: x, y: y, width: 40, height: 30), tip: tip,
                                             hits: tip == 3 ? 2 : (tip == 4 ? 3 : 1), delay: Double(r) * 0.07 + Double(c) * 0.025))
                }
            }
        }
        if bricks.isEmpty { bricks.append(ArcanBrick(rect: CGRect(x: 180, y: 44, width: 40, height: 30), tip: 1, hits: 1)) }
        // гарантия: на каждом уровне есть хотя бы 3 пары бонусных кирпичей
        let have = bricks.filter { $0.tip >= 5 }.count / 2
        if have < 3 && bricks.count >= 12 {
            var pairs = Array(0..<(bricks.count / 2)).filter { bricks[$0 * 2].tip < 5 }
            pairs.shuffle()
            for k in pairs.prefix(3 - have) {
                let t = arcanBonusPool.randomElement() ?? 5
                for i in [k * 2, k * 2 + 1] where i < bricks.count { bricks[i].tip = t; bricks[i].hits = 1 }
            }
        }
    }

    /// Шар на бите, эффекты сброшены; ждёт запуска
    private func resetBall() {
        wallT = 0; bigT = 0; speedT = 0; speedMul = 1
        wideT = 0; narrowT = 0; stickyT = 0; doubleT = 0; laserT = 0; shots = []
        balls = [ArcanBall(p: CGPoint(x: batX + batW / 2, y: batY - ballR - 1), d: CGVector(dx: 0, dy: -1))]
        state = .ready
    }

    private func launch() {
        guard state == .ready, !balls.isEmpty else { return }
        let a = Double.random(in: -0.45...0.45)
        balls[0].d = CGVector(dx: CGFloat(sin(a)), dy: -CGFloat(cos(a)))
        state = .playing
        ArcanSound.ping.play()
        needsDisplay = true
    }

    // MARK: Таймер и физика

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

    fileprivate func closeGame() {
        autoPause()
        stopTimer()
        backdrop = nil
    }

    private func clampBat() { batX = max(0, min(W - batW, batX)) }

    private func tick(at now: CFTimeInterval) {
        guard now > lastT else { return }
        let dt = min(0.05, now - lastT)
        lastT = now
        if state == .paused || state == .over || (state == .levelDone && floats.isEmpty && parts.isEmpty && trail.isEmpty) {
            stopTimer()
            return
        }
        if state == .ready && levelT > 1.1 && !leftDown && !rightDown && parts.isEmpty && floats.isEmpty && trail.isEmpty
            && balls.first?.p == CGPoint(x: batX + batW / 2, y: batY - ballR - 1)
            && !bricks.contains(where: { $0.bump > 0 }) { return }

        let previousState = state, previousScore = score, previousLives = lives
        let hadBonus = hasActiveBonus
        let oldArea = movingArea
        if state == .playing || state == .ready {
            // бита с клавиатуры
            if leftDown { batX -= CGFloat(420 * dt) }
            if rightDown { batX += CGFloat(420 * dt) }
            clampBat()
        }
        if state == .ready, !balls.isEmpty { balls[0].p = CGPoint(x: batX + batW / 2, y: batY - ballR - 1) }

        if state == .playing {
            wallT = max(0, wallT - dt)
            if bigT > 0 { bigT -= dt; if bigT <= 0 { bigT = 0; clampBat() } }
            if speedT > 0 { speedT -= dt; if speedT <= 0 { speedT = 0; speedMul = 1 } }
            if wideT > 0 { wideT -= dt; if wideT <= 0 { wideT = 0; clampBat() } }
            if narrowT > 0 { narrowT -= dt; if narrowT <= 0 { narrowT = 0; clampBat() } }
            if doubleT > 0 { doubleT = max(0, doubleT - dt) }
            if laserT > 0 {
                laserT = max(0, laserT - dt)
                laserCD -= dt
                if laserCD <= 0 { laserCD = 0.4; shots.append(CGPoint(x: batX + 6, y: batY - 4)); shots.append(CGPoint(x: batX + batW - 6, y: batY - 4)) }
            }
            updateShots(dt)
            if stickyT > 0 { stickyT -= dt; if stickyT <= 0 { stickyT = 0; releaseStuck() } }
            // При пропуске кадра сохраняем короткий шаг проверки столкновений.
            let steps = max(1, Int(ceil(dt * 120 - 1e-5)))
            for _ in 0..<steps {
                guard state == .playing else { break }
                moveBalls(dt / Double(steps))
            }
        }
        levelT += dt
        for i in bricks.indices where bricks[i].bump > 0 { bricks[i].bump = max(0, bricks[i].bump - dt * 5) }
        if state == .playing && (speedMul > 1 || big) { for b in balls where b.stuck == nil { trail.append((b.p, 1, ballR)) } }
        for i in trail.indices { trail[i].life -= dt * 4 }
        trail.removeAll { $0.life <= 0 }
        if trail.count > 160 { trail.removeFirst(trail.count - 160) }
        for i in parts.indices {
            parts[i].p.x += parts[i].v.dx * CGFloat(dt)
            parts[i].p.y += parts[i].v.dy * CGFloat(dt)
            parts[i].v.dy += CGFloat(520 * dt)
            parts[i].life -= dt * 1.6
        }
        parts.removeAll { $0.life <= 0 }
        for i in floats.indices { floats[i].life -= dt; floats[i].p.y -= CGFloat(30 * dt) }
        floats.removeAll { $0.life <= 0 }
        if state != previousState || score != previousScore || lives != previousLives {
            needsDisplay = true
        } else {
            let area = oldArea.union(movingArea).intersection(CGRect(x: 0, y: 0, width: W, height: H))
            setNeedsDisplay(R(area).offsetBy(dx: off.x, dy: off.y).integral)
            if hadBonus || hasActiveBonus {
                setNeedsDisplay(NSRect(x: recsRect.minX - 10 + off.x, y: 550 + off.y, width: recsRect.width + 20, height: 108))
            }
        }
    }

    private var hasActiveBonus: Bool {
        wallT > 0 || bigT > 0 || speedT > 0 || wideT > 0 || narrowT > 0 || stickyT > 0 || laserT > 0 || doubleT > 0
    }

    // При эффектах обновляем всё поле. В обычном полёте достаточно области
    // между прежним и новым положением шара и полосы движения биты.
    private var movingArea: CGRect {
        if levelT < 1.1 || !parts.isEmpty || !floats.isEmpty || !trail.isEmpty || !shots.isEmpty || wallT > 0
            || bricks.contains(where: { $0.bump > 0 }) {
            return CGRect(x: 0, y: 0, width: W, height: H)
        }
        var area = CGRect(x: 0, y: batY - 26, width: W, height: 62)
        for ball in balls {
            let radius = ballR * 3 + 2
            area = area.union(CGRect(x: ball.p.x - radius, y: ball.p.y - radius, width: 2 * radius, height: 2 * radius))
        }
        return area
    }

    private func moveBalls(_ dt: Double) {
        let speed = CGFloat(baseSpeed * speedMul * dt)
        var lost: [Int] = []
        var newBalls: [ArcanBall] = []
        for i in balls.indices {
            var b = balls[i]
            if let off = b.stuck {
                // шар приклеен к бите: едет вместе с ней, отпустить — клик или пробел (или само через пару секунд)
                b.stuckT += dt
                b.p = CGPoint(x: batX + min(max(off, 0), batW), y: batY - ballR - 1)
                if b.stuckT > 2.5 { b = releasedBall(b) }
                balls[i] = b
                continue
            }
            b.p.x += b.d.dx * speed
            b.p.y += b.d.dy * speed
            let r = ballR

            // стены
            if b.p.x - r < 0 { b.p.x = r; b.d.dx = abs(b.d.dx) }
            if b.p.x + r > W { b.p.x = W - r; b.d.dx = -abs(b.d.dx) }
            if b.p.y - r < 0 { b.p.y = r; b.d.dy = abs(b.d.dy) }

            // временная стенка снизу
            if wallT > 0 && b.p.y + r >= wallY && b.d.dy > 0 {
                b.p.y = wallY - r
                b.d.dy = -abs(b.d.dy)
                ArcanSound.ping.play()
            }

            // бита
            if b.d.dy > 0 && b.p.y + r >= batY && b.p.y - r <= batY + 14
                && b.p.x + r > batX && b.p.x - r < batX + batW {
                if stickyT > 0 {
                    b.stuck = max(0, min(batW, b.p.x - batX)); b.stuckT = 0
                    b.p.y = batY - r
                } else {
                    b = releasedBall(b)
                    b.p.y = batY - r
                }
                ArcanSound.ping.play()
            }

            // кирпичи
            var hitOne = false
            var k = 0
            while k < bricks.count {
                let br = bricks[k].rect
                let cx = max(br.minX, min(b.p.x, br.maxX)), cy = max(br.minY, min(b.p.y, br.maxY))
                let dx = b.p.x - cx, dy = b.p.y - cy
                if dx * dx + dy * dy < r * r {
                    ArcanSound.ping.play()
                    let tip = bricks[k].tip
                    if !big && !hitOne {
                        // отскок по оси с меньшим проникновением
                        let ox = (r + br.width / 2) - abs(b.p.x - br.midX)
                        let oy = (r + br.height / 2) - abs(b.p.y - br.midY)
                        if ox < oy { b.d.dx = b.p.x < br.midX ? -abs(b.d.dx) : abs(b.d.dx); b.p.x += b.p.x < br.midX ? -ox : ox }
                        else { b.d.dy = b.p.y < br.midY ? -abs(b.d.dy) : abs(b.d.dy); b.p.y += b.p.y < br.midY ? -oy : oy }
                        hitOne = true
                    }
                    bricks[k].hits -= 1
                    bricks[k].bump = 1
                    if bricks[k].hits <= 0 || big {
                        score += bricks[k].points * (doubleT > 0 ? 2 : 1)
                        floats.append(ArcanFloat(text: "+\(bricks[k].points)", p: CGPoint(x: br.midX, y: br.midY), life: 0.9))
                        spawnParts(at: CGPoint(x: br.midX, y: br.midY), tip: tip)
                        bricks.remove(at: k)
                        applyBonus(tip, at: CGPoint(x: br.midX, y: br.midY), newBalls: &newBalls)
                    } else {
                        k += 1
                    }
                    if !big { break }
                } else {
                    k += 1
                }
            }

            // шар ушёл вниз
            if b.p.y - r > H - 10 { lost.append(i) }
            balls[i] = b
        }
        for i in lost.reversed() { balls.remove(at: i) }
        balls.append(contentsOf: newBalls)

        if bricks.isEmpty {
            state = .levelDone
            ArcanSound.win.play()
            needsDisplay = true
            return
        }
        if balls.isEmpty { loseLife() }
    }

    /// Лазерные выстрелы летят вверх и бьют кирпичи, как шар
    private func updateShots(_ dt: Double) {
        if shots.isEmpty { return }
        var extra: [ArcanBall] = []
        var alive: [CGPoint] = []
        for var sp in shots {
            sp.y -= CGFloat(560 * dt)
            if sp.y < 0 { continue }
            if let k = bricks.firstIndex(where: { $0.rect.insetBy(dx: -2, dy: -2).contains(sp) }) {
                bricks[k].hits -= 1
                bricks[k].bump = 1
                ArcanSound.ping.play()
                if bricks[k].hits <= 0 {
                    let br = bricks[k].rect, tip = bricks[k].tip
                    let pts = bricks[k].points * (doubleT > 0 ? 2 : 1)
                    score += pts
                    floats.append(ArcanFloat(text: "+\(pts)", p: CGPoint(x: br.midX, y: br.midY), life: 0.9))
                    spawnParts(at: CGPoint(x: br.midX, y: br.midY), tip: tip)
                    bricks.remove(at: k)
                    applyBonus(tip, at: CGPoint(x: br.midX, y: br.midY), newBalls: &extra)
                }
                continue
            }
            alive.append(sp)
        }
        shots = alive
        balls.append(contentsOf: extra)
        if bricks.isEmpty && state == .playing {
            state = .levelDone
            shots = []
            ArcanSound.win.play()
        }
    }

    /// Шар отскакивает от биты: угол зависит от того, в какое место биты он попал
    private func releasedBall(_ ball: ArcanBall) -> ArcanBall {
        var b = ball
        let rel = max(-1, min(1, (b.p.x - (batX + batW / 2)) / (batW / 2 + ballR)))
        let a = Double(rel) * 1.05            // до ≈60° от вертикали
        b.d = CGVector(dx: CGFloat(sin(a)), dy: -CGFloat(cos(a)))
        b.stuck = nil
        return b
    }

    private func releaseStuck() {
        var any = false
        for i in balls.indices where balls[i].stuck != nil { balls[i] = releasedBall(balls[i]); any = true }
        if any { ArcanSound.ping.play() }
    }

    private func spawnParts(at p: CGPoint, tip: Int) {
        for _ in 0..<10 {
            let a = Double.random(in: 0..<(2 * Double.pi)), sp = Double.random(in: 50...190)
            parts.append(ArcanPart(p: p, v: CGVector(dx: CGFloat(cos(a) * sp), dy: CGFloat(sin(a) * sp) - 60), life: 1,
                                   color: brickColor(tip), size: CGFloat.random(in: 3...6)))
        }
    }

    private func applyBonus(_ tip: Int, at p: CGPoint, newBalls: inout [ArcanBall]) {
        switch tip {
        case 5: wallT = 20
        case 6: wallT = 0; bigT = 0; speedT = 0; speedMul = 1; wideT = 0; narrowT = 0; stickyT = 0; doubleT = 0; laserT = 0; clampBat()
        case 7: bigT = 20
        case 8: speedMul = 1.6; speedT = 12
        case 9: speedMul = 0.55; speedT = 20
        case 10:
            if let b = balls.first {
                let a = Double.random(in: 0..<(2 * Double.pi))
                newBalls.append(ArcanBall(p: b.p, d: CGVector(dx: CGFloat(cos(a)), dy: -abs(CGFloat(sin(a))) - 0.3)))
            }
        case 11:                                    // жизнь
            if lives < 5 { lives += 1 }
            ArcanSound.life.play()
            floats.append(ArcanFloat(text: "+1 ♥", p: p, life: 1.2))
        case 12: wideT = 20; narrowT = 0; clampBat()      // широкая бита
        case 13:                                    // тройной шар
            if let b = balls.first(where: { $0.stuck == nil }) {
                for da in [-0.5, 0.5] {
                    let a = atan2(Double(b.d.dy), Double(b.d.dx)) + da
                    newBalls.append(ArcanBall(p: b.p, d: CGVector(dx: CGFloat(cos(a)), dy: CGFloat(sin(a)))))
                }
            }
        case 14: stickyT = 20                       // липкая бита
        case 15: doubleT = 20                       // двойные очки
        case 16:                                    // бомба: сносит кирпичи вокруг
            var gained = 0
            var j = 0
            while j < bricks.count {
                let c = CGPoint(x: bricks[j].rect.midX, y: bricks[j].rect.midY)
                if hypot(c.x - p.x, c.y - p.y) < 70 {
                    gained += bricks[j].points * (doubleT > 0 ? 2 : 1)
                    spawnParts(at: c, tip: bricks[j].tip)
                    bricks.remove(at: j)
                } else { j += 1 }
            }
            for _ in 0..<26 {
                let a = Double.random(in: 0..<(2 * Double.pi)), sp = Double.random(in: 120...320)
                parts.append(ArcanPart(p: p, v: CGVector(dx: CGFloat(cos(a) * sp), dy: CGFloat(sin(a) * sp)), life: 1, color: ink(0xff902e), size: CGFloat.random(in: 4...8)))
            }
            score += gained
            if gained > 0 { floats.append(ArcanFloat(text: "+\(gained)", p: p, life: 1.2)) }
        case 18: laserT = 5                        // лазер: бита сама стреляет вверх
        case 17: narrowT = 15; wideT = 0; clampBat()      // узкая бита (вредный бонус)
        default: break
        }
    }

    private func loseLife() {
        lives -= 1
        if lives <= 0 {
            state = .over
            saveGame()
            stopTimer()
            ArcanSound.over.play()
            needsDisplay = true
            if score > 0 { recs?.beginEntry(score: score, in: recsRect.offsetBy(dx: off.x, dy: off.y)) }
        } else {
            ArcanSound.life.play()
            resetBall()
        }
    }

    private func setPaused(_ on: Bool) {
        if on {
            guard state == .playing else { return }
            state = .paused
            stopTimer()
            saveGame()
            leftDown = false; rightDown = false
        } else {
            guard state == .paused else { return }
            state = .playing
            startTimer()
        }
        autoPaused = false
        needsDisplay = true
    }

    /// Окно потеряло фокус или закрыто: игра встаёт на паузу сама
    func autoPause() {
        if state == .playing { setPaused(true); autoPaused = true }
        leftDown = false; rightDown = false
        saveGame()
    }

    /// Окно снова показано: продолжаем, если пауза была автоматической
    func resume() {
        if state == .ready || state == .playing || state == .levelDone { startTimer() }
        if state == .paused && autoPaused { setPaused(false) }
    }

    // MARK: Управление

    private func action() {
        switch state {
        case .ready: launch()
        case .playing:
            if balls.contains(where: { $0.stuck != nil }) { releaseStuck() }
        case .paused: setPaused(false)
        case .levelDone: level += 1; setupLevel()
        case .over: if recs?.entering != true { newGame() }
        }
    }

    override func keyDown(with e: NSEvent) {
        // по кодам клавиш, чтобы работало и в русской раскладке
        switch e.keyCode {
        case 123, 0: leftDown = true
        case 124, 2: rightDown = true
        case 49: if !e.isARepeat { action() }
        case 35: if !e.isARepeat { if state == .playing { setPaused(true) } else if state == .paused { setPaused(false) } }
        default: super.keyDown(with: e)
        }
    }

    override func keyUp(with e: NSEvent) {
        switch e.keyCode {
        case 123, 0: leftDown = false
        case 124, 2: rightDown = false
        default: super.keyUp(with: e)
        }
    }

    private func moveBat(_ e: NSEvent) {
        guard state == .playing || state == .ready else { return }
        let p = loc(e)
        batX = p.x - origin.x - batW / 2
        clampBat()
    }

    override func mouseMoved(with e: NSEvent) { moveBat(e) }
    override func mouseDragged(with e: NSEvent) { moveBat(e) }

    override func mouseDown(with e: NSEvent) {
        window?.makeFirstResponder(self)
        let p = loc(e)
        if newBtn.contains(p) { newGame(); return }
        if pauseBtn.contains(p) {
            if state == .playing { setPaused(true) } else if state == .paused { setPaused(false) }
            return
        }
        moveBat(e)
        action()
    }

    // MARK: Рисование

    /// Тень под текстом — читается на любом из фонов
    private let textShadow: NSShadow = {
        let s = NSShadow()
        s.shadowColor = NSColor(white: 0, alpha: 0.9)
        s.shadowOffset = NSSize(width: 0, height: -1)
        s.shadowBlurRadius = 3
        return s
    }()

    private func plate(_ r: NSRect) {
        let path = box(r, 8)
        ink(0x0c162e, 0.88).setFill()
        path.fill()
        edge(path, ink(0xffffff, 0.16))
     }

    private func drawString(_ s: String, _ r: NSRect, size: CGFloat, color: NSColor = .white,
                            align: NSTextAlignment = .left, bold: Bool = false) {
        let p = NSMutableParagraphStyle()
        p.alignment = align
        let attrs: [NSAttributedString.Key: Any] = [
            .font: bold ? NSFont.boldSystemFont(ofSize: size) : NSFont.systemFont(ofSize: size),
            .foregroundColor: color, .paragraphStyle: p, .shadow: textShadow]
        (s as NSString).draw(in: r, withAttributes: attrs)
    }


    private func tinted(_ name: String, _ sz: NSSize, _ color: NSColor) -> NSImage? {
        guard let sym = NSImage(systemSymbolName: name, accessibilityDescription: nil) else { return nil }
        let img = NSImage(size: sz)
        img.lockFocus()
        sym.draw(in: NSRect(origin: .zero, size: sz))
        color.set()
        NSRect(origin: .zero, size: sz).fill(using: .sourceAtop)
        img.unlockFocus()
        return img
    }

    private func R(_ r: CGRect) -> NSRect { return NSRect(x: origin.x + r.minX, y: origin.y + r.minY, width: r.width, height: r.height) }

    private func button(_ r: NSRect, _ title: String, enabled: Bool = true) {
        GameUI.button(r, enabled: enabled, prominent: title == T("Новая игра"))     // оформление как в «Монтаже»
        drawString(title, NSRect(x: r.minX, y: r.minY + 7, width: r.width, height: 18), size: 13,
                   color: NSColor(white: 1, alpha: enabled ? 1 : 0.5), align: .center)
    }

    // Растеризуем один раз в масштабе экрана. NSImage с drawingHandler может
    // повторно выполнять код градиентов при каждом вызове draw.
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

    private func drawBackdrop() {
        // фон
        NSGradient(colors: [ink(0x182b4b), ink(0x0c142b), ink(0x161530)])?.draw(in: bounds, angle: 75)
        light(10, 130, 480, ink(0x136b97, 0.34))
        light(670, 570, 460, ink(0x6034a8, 0.28))
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        ctx.saveGState()
        ctx.translateBy(x: off.x, y: off.y)
        defer { ctx.restoreGState() }
        // поле
        let field = NSRect(x: origin.x, y: origin.y, width: W, height: H)
        let fieldPath = NSBezierPath(roundedRect: field, xRadius: 12, yRadius: 12)
        NSGradient(colors: [ink(0x0e213e), ink(0x080f26), ink(0x101d37)])?.draw(in: fieldPath, angle: 90)
        ctx.saveGState()
        fieldPath.addClip()
        NSColor(white: 1, alpha: 0.028).setFill()
        for c in 1..<10 { NSRect(x: field.minX + CGFloat(c) * 40, y: field.minY, width: 1, height: field.height).fill() }
        for r in 0..<18 { NSRect(x: field.minX, y: field.minY + 44 + CGFloat(r) * 32, width: field.width, height: 1).fill() }
        ctx.restoreGState()
        ctx.saveGState()
        let glow = NSShadow()
        glow.shadowColor = NSColor(calibratedRed: 0.3, green: 0.8, blue: 1, alpha: 0.7)
        glow.shadowBlurRadius = 9
        glow.shadowOffset = .zero
        glow.set()
        NSColor(calibratedRed: 0.6, green: 0.9, blue: 1, alpha: 0.55).setStroke()
        fieldPath.lineWidth = 1.3
        fieldPath.stroke()
        ctx.restoreGState()
    }

    private func drawHeader() {
        // тёмные подложки под надписями: фоны разные, белый текст должен читаться на всех
        plate(NSRect(x: 10, y: 6, width: designW - 20, height: 42))
        plate(NSRect(x: 10, y: origin.y + H + 6, width: 530, height: 30))

        // шапка
        drawString(T("Очки").uppercased(), NSRect(x: 20, y: 8, width: 125, height: 14), size: 10, color: NSColor(white: 1, alpha: 0.65), bold: true)
        drawString("\(score)", NSRect(x: 20, y: 19, width: 125, height: 26), size: 21, bold: true)
        button(newBtn, T("Новая игра"))
        button(pauseBtn, state == .paused ? T("Продолжить") : T("Пауза"), enabled: state == .playing || state == .paused)
        let chip = NSRect(x: 425, y: 14, width: 100, height: 26)
        let chipPath = NSBezierPath(roundedRect: chip, xRadius: 13, yRadius: 13)
        NSColor(white: 1, alpha: 0.14).setFill()
        chipPath.fill()
        NSColor(white: 1, alpha: 0.28).setStroke()
        chipPath.lineWidth = 1
        chipPath.stroke()
        drawString(T("Уровень") + " \(level)", NSRect(x: chip.minX, y: chip.minY + 5, width: chip.width, height: 18), size: 13, align: .center, bold: true)
        let slots = max(3, lives)
        for i in 0..<slots {
            let on = i < lives
            let hr = NSRect(x: 653 - CGFloat(slots) * 25 + CGFloat(i) * 25, y: 15, width: 22, height: 22)
            if hearts[on] == nil {
                hearts[on] = tinted("heart.fill", NSSize(width: 20, height: 18), on ? NSColor(calibratedRed: 1, green: 0.28, blue: 0.36, alpha: 1) : NSColor(white: 1, alpha: 0.22))
            }
            if let h = hearts[on] {
                h.draw(in: NSRect(x: hr.minX + 1, y: hr.minY + 2, width: 20, height: 18), from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
            }
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        let scale = window?.backingScaleFactor ?? NSGraphicsContext.current?.cgContext.ctm.a ?? 1
        if scale != rasterScale {
            rasterScale = scale
            brickImages.removeAll()
            hearts.removeAll()
            backdrop = nil
        }
        if backdrop?.size != bounds.size && !inLiveResize {
            backdrop = raster(bounds.size) { _ in drawBackdrop() }
        }
        if let backdrop, backdrop.size == bounds.size {
            backdrop.draw(in: bounds, from: .zero, operation: .copy, fraction: 1, respectFlipped: true, hints: nil)
        } else {
            drawBackdrop()
        }
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        ctx.saveGState()
        ctx.translateBy(x: off.x, y: off.y)
        defer { ctx.restoreGState() }

        let dirty = dirtyRect.offsetBy(dx: -off.x, dy: -off.y)
        if dirty.minY < 49 || dirty.maxY > origin.y + H + 5 { drawHeader() }

        // поле
        let field = NSRect(x: origin.x, y: origin.y, width: W, height: H)
        let fieldPath = NSBezierPath(roundedRect: field, xRadius: 12, yRadius: 12)
        ctx.saveGState()
        fieldPath.addClip()

        // кирпичи
        for b in bricks {
            if !dirty.intersects(R(b.rect).insetBy(dx: 1, dy: -7)) && levelT > 1.1 { continue }
            let appear = CGFloat(max(0, min(1, (levelT - b.delay) / 0.35)))
            if appear <= 0 { continue }
            let drop = (1 - appear) * (1 - appear) * 90
            let lift = CGFloat(sin(b.bump * Double.pi)) * 6
            let r = R(b.rect).insetBy(dx: 1, dy: 3).offsetBy(dx: 0, dy: -lift - drop)
            let key = b.tip * 10 + b.hits
            let tile = NSRect(x: r.minX - 1, y: r.minY - 1, width: r.width + 2, height: r.height + 5)
            if brickImages[key] == nil {
                brickImages[key] = raster(tile.size) { _ in
                    let face = NSRect(x: 1, y: 1, width: r.width, height: r.height)
                    NSColor(white: 0, alpha: 0.35).setFill()
                    box(face.offsetBy(dx: 0, dy: 3), 4).fill()
                    drawBrick(b.tip, face, b.hits)
                }
            }
            brickImages[key]?.draw(in: tile, from: .zero, operation: .sourceOver, fraction: appear, respectFlipped: true, hints: nil)
        }

        // осколки разбитых кирпичей
        for p in parts {
            let a = CGFloat(max(0, min(1, p.life)))
            p.color.withAlphaComponent(a).setFill()
            let sz = p.size * (0.4 + 0.6 * a)
            NSRect(x: origin.x + p.p.x - sz / 2, y: origin.y + p.p.y - sz / 2, width: sz, height: sz).fill()
        }

        // стенка
        if wallT > 0 {
            let blink = wallT < 3 && Int(wallT * 4) % 2 == 0
            if !blink {
                let wall = R(CGRect(x: 0, y: wallY, width: W, height: 10))
                NSGradient(colors: [ink(0x1bcaff), ink(0xc5ffff), ink(0x0076df)])?.draw(in: wall, angle: 90)
            }
        }

        // бита
        paddle(origin.x + batX, origin.y + batY + 1, batW)

        // лазерные выстрелы
        for sp in shots {
            let c = CGPoint(x: origin.x + sp.x, y: origin.y + sp.y)
            NSGradient(colors: [NSColor(calibratedRed: 1, green: 0.3, blue: 0.3, alpha: 0.6), NSColor(calibratedRed: 1, green: 0.3, blue: 0.3, alpha: 0)])?
                .draw(fromCenter: c, radius: 0, toCenter: c, radius: 9, options: [])
            NSColor(calibratedRed: 1, green: 0.85, blue: 0.8, alpha: 1).setFill()
            NSBezierPath(roundedRect: NSRect(x: c.x - 1.5, y: c.y - 7, width: 3, height: 14), xRadius: 1.5, yRadius: 1.5).fill()
        }

        // шары

        let fiery = speedMul > 1 || big
        let tint = big ? NSColor(calibratedRed: 1, green: 0.8, blue: 0.25, alpha: 1) : NSColor(calibratedRed: 1, green: 0.42, blue: 0.15, alpha: 1)
        if fiery {
            // огненный след: молодой — жёлтый, старый — красный и гаснет
            for t in trail {
                let rr = t.r * CGFloat(0.3 + 0.7 * t.life)
                NSColor(calibratedHue: 0.015 + 0.11 * CGFloat(t.life), saturation: 1, brightness: 1, alpha: CGFloat(t.life) * 0.5).setFill()
                NSBezierPath(ovalIn: NSRect(x: origin.x + t.p.x - rr, y: origin.y + t.p.y - rr, width: rr * 2, height: rr * 2)).fill()
            }
        }
        for b in balls {
            let c = CGPoint(x: origin.x + b.p.x, y: origin.y + b.p.y)
            if fiery {
                NSGradient(colors: [tint.withAlphaComponent(0.65), tint.withAlphaComponent(0)])?
                    .draw(fromCenter: c, radius: 0, toCenter: c, radius: ballR * 2.8, options: [])
            }
            let r = NSRect(x: c.x - ballR, y: c.y - ballR, width: ballR * 2, height: ballR * 2)
            let slow = speedMul < 1 && !big
            let fast = speedMul > 1 && !big
            let core = slow ? 0x67deff : (fast ? 0xff7946 : 0xffc42c)
            let rim = slow ? 0x2466ee : (fast ? 0xe81b32 : 0xff6a00)
            light(c.x, c.y, ballR * 2.4, ink(core, 0.48))
            let orb = NSBezierPath(ovalIn: r)
            let shine = ink(core).blended(withFraction: 0.68, of: .white) ?? .white
            NSGradient(colors: [.white, shine, ink(core), ink(rim)])?.draw(in: orb, relativeCenterPosition: NSPoint(x: -0.32, y: -0.38))
            edge(orb, shine, 1.1)
        }

        // всплывающие очки
        for f in floats {
            drawString(f.text, NSRect(x: origin.x + f.p.x - 25, y: origin.y + f.p.y - 8, width: 50, height: 16), size: 13,
                       color: NSColor(calibratedRed: 1, green: 0.9, blue: 0.4, alpha: CGFloat(min(1, f.life * 2))),
                       align: .center, bold: true)
        }

        ctx.restoreGState()     // конец обрезки по полю

        if state == .playing && dirty.maxX < recsRect.minX - 10 && dirty.maxY < origin.y + H + 5 { return }
        // действующие бонусы
        let bp = NSRect(x: recsRect.minX, y: 556, width: recsRect.width, height: 96)
        plate(bp.insetBy(dx: -10, dy: -6))
        drawString(T("Бонусы").uppercased(), NSRect(x: bp.minX, y: bp.minY - 2, width: bp.width, height: 14), size: 10,
                   color: NSColor(white: 1, alpha: 0.65), bold: true)
        var rows: [(String, Double, Double, NSColor)] = []
        if wallT > 0 { rows.append((T("Стенка"), wallT, 20, NSColor(calibratedRed: 0.4, green: 0.9, blue: 1, alpha: 1))) }
        if bigT > 0 { rows.append((T("Большой шар"), bigT, 20, NSColor(calibratedRed: 1, green: 0.8, blue: 0.3, alpha: 1))) }
        if speedT > 0 {
            rows.append((speedMul > 1 ? T("Быстрый шар") : T("Медленный шар"), speedT, speedMul > 1 ? 12 : 20,
                         speedMul > 1 ? NSColor(calibratedRed: 1, green: 0.5, blue: 0.3, alpha: 1) : NSColor(calibratedRed: 0.5, green: 0.65, blue: 1, alpha: 1)))
        }
        if wideT > 0 { rows.append((T("Широкая бита"), wideT, 20, NSColor(calibratedRed: 0.35, green: 0.85, blue: 0.5, alpha: 1))) }
        if narrowT > 0 { rows.append((T("Узкая бита"), narrowT, 15, NSColor(calibratedRed: 0.9, green: 0.35, blue: 0.45, alpha: 1))) }
        if stickyT > 0 { rows.append((T("Липкая бита"), stickyT, 20, NSColor(calibratedRed: 0.75, green: 0.55, blue: 1, alpha: 1))) }
        if laserT > 0 { rows.append((T("Лазер"), laserT, 5, NSColor(calibratedRed: 1, green: 0.35, blue: 0.35, alpha: 1))) }
        if doubleT > 0 { rows.append((T("Двойные очки"), doubleT, 20, NSColor(calibratedRed: 1, green: 0.85, blue: 0.3, alpha: 1))) }
        if rows.isEmpty {
            drawString("—", NSRect(x: bp.minX, y: bp.minY + 30, width: bp.width, height: 20), size: 16, color: NSColor(white: 1, alpha: 0.3), align: .center)
        }
        for (i, row) in rows.prefix(4).enumerated() {
            let y = bp.minY + 16 + CGFloat(i) * 20
            drawString(row.0, NSRect(x: bp.minX, y: y, width: bp.width, height: 14), size: 11, color: NSColor(white: 1, alpha: 0.95))
            let bar = NSRect(x: bp.minX, y: y + 14, width: bp.width, height: 3)
            NSColor(white: 1, alpha: 0.12).setFill()
            NSBezierPath(roundedRect: bar, xRadius: 1.5, yRadius: 1.5).fill()
            row.3.setFill()
            NSBezierPath(roundedRect: NSRect(x: bar.minX, y: bar.minY, width: bar.width * CGFloat(min(1, row.1 / row.2)), height: 3), xRadius: 1.5, yRadius: 1.5).fill()
        }

        // подвал
        drawString(T("Мышь или стрелки/A·D — бита · пробел или клик — запуск · P — пауза"),
                   NSRect(x: 20, y: origin.y + H + 13, width: 520, height: 18), size: 12,
                   color: NSColor(white: 1, alpha: 0.9))

        // рекорды
        plate(recsRect.insetBy(dx: -10, dy: -8))
        recs?.draw(in: recsRect, rankColors: [ink(0xffcf63), ink(0xc0d9ef), ink(0xf29762), ink(0x8499bb)])

        // завеса и надписи
        var title = "", sub = ""
        switch state {
        case .ready:
            if level == 1 && score == 0 { title = "Arcan" }
            sub = T("Нажмите пробел или клик, чтобы запустить шар")
        case .paused:
            title = T("Пауза"); sub = T("Нажмите, чтобы продолжить")
        case .levelDone:
            title = T("Уровень") + " \(level) " + T("пройден!"); sub = T("Нажмите, чтобы продолжить")
        case .over:
            title = T("Игра окончена")
            sub = T("Очки") + ": \(score)   ·   " + T("Нажмите, чтобы начать заново")
        case .playing:
            break
        }
        if !sub.isEmpty {
            if state != .ready {
                NSColor(white: 0, alpha: 0.58).setFill()
                field.fill()
            }
            let y = state == .ready ? field.midY + 60 : field.midY
            GameUI.plate(NSRect(x: field.minX + 30, y: y - (title.isEmpty ? 12 : 46), width: field.width - 60, height: title.isEmpty ? 50 : 84),
                         alpha: state == .ready ? 0.45 : 0.62)
            if !title.isEmpty {
                drawString(title, NSRect(x: field.minX, y: y - 36, width: field.width, height: 40), size: 30, align: .center, bold: true)
            }
            drawString(sub, NSRect(x: field.minX, y: y + 10, width: field.width, height: 22), size: state == .ready ? 13 : 15,
                       color: NSColor(white: 1, alpha: 0.85), align: .center)
        }
    }
}

extension ArcanView {
    fileprivate func ink(_ n: Int, _ a: CGFloat = 1) -> NSColor {
        NSColor(
            srgbRed: CGFloat(n >> 16) / 255, green: CGFloat((n >> 8) & 255) / 255, blue: CGFloat(n & 255) / 255,
            alpha: a)
    }
    fileprivate func box(_ r: NSRect, _ k: CGFloat) -> NSBezierPath {
        NSBezierPath(roundedRect: r, xRadius: k, yRadius: k)
    }
    fileprivate func light(_ x: CGFloat, _ y: CGFloat, _ radius: CGFloat, _ color: NSColor) {
        let c = CGPoint(x: x, y: y)
        NSGradient(colors: [color, color.withAlphaComponent(0)])?.draw(
            fromCenter: c, radius: 0, toCenter: c, radius: radius, options: [])
    }
    fileprivate func edge(_ p: NSBezierPath, _ c: NSColor, _ w: CGFloat = 0.7) {
        c.setStroke()
        p.lineWidth = w
        p.stroke()
    }

    fileprivate func brickColor(_ t: Int) -> NSColor {
        let colors = [
            0, 0x1bcfbc, 0xffac2a, 0xff5564, 0x849cbd, 0x229aff, 0x916eff, 0xff8622, 0xec446b, 0x648aff, 0x2176ff,
            0xff3867, 0x26c889, 0x4583ff, 0x9958ff, 0xffaa18, 0xff6327, 0x793850, 0xe93145,
        ]
        return ink(colors.indices.contains(t) ? colors[t] : colors[1])
    }
    fileprivate func drawBrick(_ t: Int, _ r: NSRect, _ hits: Int) {
        let c = brickColor(t)
        let p = box(r, 5)
        let hi = c.blended(withFraction: 0.42, of: .white)!
        let lo = c.blended(withFraction: 0.38, of: .black)!
        NSGradient(colors: [hi, c, lo])?.draw(in: p, angle: 90)
        let q = box(r.insetBy(dx: 1.6, dy: 1.6).offsetBy(dx: 0, dy: -0.6), 3.7)
        NSGradient(colors: [hi, c, c.blended(withFraction: 0.16, of: .black) ?? c, c])?.draw(in: q, angle: 90)
        edge(p, hi)
        edge(q, ink(0xffffff, 0.28))
        ink(0xffffff, 0.55).setFill()
        box(NSRect(x: r.minX + 5, y: r.minY + 1, width: r.width - 10, height: 1), 0.5).fill()
        if t == 3 || t == 4 {
            for j in 0..<hits {
                ink(0x101833, 0.58).setFill()
                box(
                    NSRect(
                        x: r.midX - CGFloat(hits - 1) * 3 + CGFloat(j) * 6 - 1.6, y: r.midY - 3, width: 3.2, height: 6),
                    1.6
                ).fill()
            }
        }
        if let sym = [
            5: "shield.fill", 6: "arrow.counterclockwise", 9: "tortoise.fill", 12: "arrow.left.and.right", 17: "minus",
            18: "bolt.fill", 10: "circle.grid.2x2.fill", 13: "3.circle.fill", 14: "hand.point.up.left.fill",
            11: "heart.fill", 8: "forward.fill", 16: "burst.fill", 15: "star.fill", 7: "largecircle.fill.circle",
        ][t], let icon = tinted(sym, NSSize(width: 16, height: 16), .white) {
            let w: CGFloat = t == 8 ? 18 : 15
            icon.draw(
                in: NSRect(x: r.midX - w / 2, y: r.midY - 7, width: w, height: 14), from: .zero, operation: .sourceOver,
                fraction: 1, respectFlipped: true, hints: nil)
        }
    }
    fileprivate func paddle(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat) {
        let r = NSRect(x: x, y: y, width: w, height: 14)
        let p = box(r, 7)
        NSGradient(colors: [ink(0xffffff), ink(0x93d7ff), ink(0x324a80), ink(0x0c1838), ink(0x6686bc)])?.draw(
            in: p, angle: 90)
        edge(p, ink(0xb4eaff))
        for xx in [x + 2, x + w - 19] {
            light(xx + 8, y + 7, 25, ink(0x04eaff, 0.48))
            NSGradient(colors: [ink(0xd0ffff), ink(0x19efff), ink(0x0076df)])?.draw(
                in: box(NSRect(x: xx, y: y + 1, width: 17, height: 12), 5), angle: 90)
        }
        ink(0x071933).setFill()
        box(r.insetBy(dx: 22, dy: 3), 4).fill()
        ink(0x61faff).setFill()
        box(r.insetBy(dx: 26, dy: 6), 1).fill()
    }
}

final class ArcanWindowController: NSObject, NSWindowDelegate {
    static let shared = ArcanWindowController()
    private var window: NSWindow?
    private var game: ArcanView?

    func show() {
        if window == nil {
            ArcanSound.warmUp()
            let v = ArcanView(frame: NSRect(x: 0, y: 0, width: 690, height: 700))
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
            w.acceptsMouseMovedEvents = true
            if !w.setFrameUsingName("ArcanWindow2") { w.center() }
            w.setFrameAutosaveName("ArcanWindow2")
            window = w
            game = v
            NotificationCenter.default.addObserver(self, selector: #selector(languageChanged), name: .languageChanged, object: nil)
        }
        window?.title = "Arcan"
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
    func windowWillClose(_ notification: Notification) { game?.closeGame() }
}
