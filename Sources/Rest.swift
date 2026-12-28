// «Передохни»: тетрис, перенесённый с Python (PySide6) на Swift. Открывается из меню инструментов «Пуска».
// Стакан 10×21, фигуры и матрицы поворота — те же, что в исходной игре; рекорды хранятся в настройках приложения.
import AppKit

// MARK: - Рекорды

struct RestRecord: Codable {
    let name: String
    let score: Int
}

/// Таблица лучших результатов: 12 записей в настройках приложения (UserDefaults)
enum RestRecords {
    private static let key = "rest.records.guideline"   // очки по правилам Guideline; прежние таблицы не смешиваются
    static let limit = 12

    static func load(extended: Bool = false) -> [RestRecord] {
        guard let data = UserDefaults.standard.data(forKey: extended ? "rest.records.extended" : key),
              let list = try? JSONDecoder().decode([RestRecord].self, from: data) else { return [] }
        return list
    }

    /// Добавляет результат, оставляет лучшие и возвращает обновлённую таблицу
    @discardableResult
    static func add(name: String, score: Int, extended: Bool = false) -> [RestRecord] {
        var list = load(extended: extended)
        list.append(RestRecord(name: name, score: score))
        list.sort { $0.score > $1.score }
        list = Array(list.prefix(limit))
        if let data = try? JSONEncoder().encode(list) { UserDefaults.standard.set(data, forKey: extended ? "rest.records.extended" : key) }
        return list
    }
}

// MARK: - Фигуры

private struct RestShape {
    let start: [Int]          // x0,y0,x1,y1,… четырёх блоков
    let dx: [[Int]]           // смещения по x при поворотах (4 положения × 4 блока)
    let dy: [[Int]]
}

private let restShapes: [Int: RestShape] = [
    1: RestShape(start: [4,0,5,0,5,1,6,1],
                 dx: [[0,-1,0,-1],[0,1,0,1],[0,-1,0,-1],[0,1,0,1]],
                 dy: [[2,1,0,-1],[-2,-1,0,1],[2,1,0,-1],[-2,-1,0,1]]),
    2: RestShape(start: [4,1,5,1,5,0,6,0],
                 dx: [[1,0,1,0],[-1,0,-1,0],[1,0,1,0],[-1,0,-1,0]],
                 dy: [[-1,0,1,2],[1,0,-1,-2],[-1,0,1,2],[1,0,-1,-2]]),
    3: RestShape(start: [4,0,5,0,6,0,7,0],
                 dx: [[2,1,0,-1],[-2,-1,0,1],[2,1,0,-1],[-2,-1,0,1]],
                 dy: [[2,1,0,-1],[-2,-1,0,1],[2,1,0,-1],[-2,-1,0,1]]),
    4: RestShape(start: [4,0,4,1,5,1,6,1],
                 dx: [[0,1,0,-1],[2,1,0,-1],[0,-1,0,1],[-2,-1,0,1]],
                 dy: [[2,1,0,-1],[0,-1,0,1],[-2,-1,0,1],[0,1,0,-1]]),
    5: RestShape(start: [4,1,5,1,6,1,6,0],
                 dx: [[1,0,-1,-2],[1,0,-1,0],[-1,0,1,2],[-1,0,1,0]],
                 dy: [[1,0,-1,0],[-1,0,1,2],[-1,0,1,0],[1,0,-1,-2]]),
    6: RestShape(start: [4,1,5,1,5,0,6,1],
                 dx: [[1,0,-1,-1],[1,0,1,-1],[-1,0,1,1],[-1,0,-1,1]],
                 dy: [[1,0,1,-1],[-1,0,1,1],[-1,0,-1,1],[1,0,-1,-1]]),
    7: RestShape(start: [4,0,5,0,4,1,5,1],
                 dx: [[0,0,0,0],[0,0,0,0],[0,0,0,0],[0,0,0,0]],
                 dy: [[0,0,0,0],[0,0,0,0],[0,0,0,0],[0,0,0,0]]),
]

private struct RestPiece: Codable {
    let kind: Int
    var xs: [Int]
    var ys: [Int]
    var rot = 0

    init(_ type: Int = 1) {
        kind = type
        let s = restShapes[kind]!
        xs = (0..<4).map { s.start[$0 * 2] }
        ys = (0..<4).map { s.start[$0 * 2 + 1] }
    }
}

// MARK: - Игра

final class RestGameView: NSView, NSTextFieldDelegate {
    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }
    // MARK: Состояние партии и очередь фигур
    private struct Game: Codable {
        var grid = Array(repeating: Array(repeating: 0, count: 12), count: 21)
        var fig = RestPiece()
        var queue: [Int] = [], bag: [Int] = []
        var held: Int?
        var usedHold = false, extended = false
        var score = 0, lines = 0, combo = -1
        var backToBack = false
        var gravity = 0.0, grounded = 0.0
        var level: Int { 1 + lines / 10 }
        var interval: Double { max(0.0005, pow(max(0, 0.8 - Double(level - 1) * 0.007), Double(level - 1))) }

        mutating func randomKind() -> Int {
            if !extended { return Int.random(in: 1...7) }
            if bag.isEmpty { bag = Array(1...7).shuffled() }
            return bag.removeLast()
        }

        mutating func spawn(_ saved: Int? = nil) {
            if let saved {
                fig = RestPiece(saved)
            } else {
                fig = RestPiece(queue.removeFirst())
                let kind = randomKind()
                queue.append(kind)
            }
            gravity = 0
            grounded = 0
        }

        func fits(_ piece: RestPiece, dx: Int = 0, dy: Int = 0) -> Bool {
            for i in 0..<4 {
                let x = piece.xs[i] + dx
                let y = piece.ys[i] + dy
                if !(1...10).contains(x) || !(0...20).contains(y) || grid[y][x] != 0 { return false }
            }
            return true
        }

        var valid: Bool {
            guard grid.count == 21, grid.allSatisfy({ $0.count == 12 && $0.allSatisfy { (0...7).contains($0) } }),
                queue.count == (extended ? 3 : 1), bag.count <= 7,
                (queue + bag + [held ?? 1, fig.kind]).allSatisfy({ (1...7).contains($0) }),
                fig.xs.count == 4, fig.ys.count == 4, (0...3).contains(fig.rot),
                score >= 0, lines >= 0, gravity >= 0, grounded >= 0
            else { return false }
            return fits(fig)
        }
    }

    private var game = Game()
    private var paused = false, over = false
    private var records: [RestRecord] = []
    private let nameField = NSTextField(frame: NSRect(x: 409, y: 233, width: 160, height: 25))
    private let settingsRect = NSRect(x: 538, y: 22, width: 36, height: 32)
    private let well = NSRect(x: 50, y: 20, width: 300, height: 630)
    private let saveKey = "rest.game.v1"
    private var showLanding = !UserDefaults.standard.bool(forKey: "rest.hideLanding")
    private var muted = UserDefaults.standard.bool(forKey: "rest.muted")
    private var stopFrames: (() -> Void)?
    private var lastT: CFTimeInterval = 0
    private var rasterScale: CGFloat = 0
    private var background: NSImage?
    private var tiles: [Int: NSImage] = [:]
    private var elapsed = 0.0
    private struct Impact {
        let piece: RestPiece, distance: Int, lines: [Int], points: Int, combo: Int, levelUp: Bool
        var age: Double = 0
    }
    private var effects: [Impact] = []

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        nameField.font = .systemFont(ofSize: 14)
        nameField.delegate = self
        nameField.isHidden = true
        addSubview(nameField)
        if let data = UserDefaults.standard.data(forKey: saveKey),
            let saved = try? JSONDecoder().decode(Game.self, from: data), saved.valid
        {
            game = saved
            records = RestRecords.load(extended: game.extended)
            paused = true
        } else {
            newGame()
        }
        NotificationCenter.default.addObserver(
            self, selector: #selector(terminating(_:)), name: NSApplication.willTerminateNotification, object: nil)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    @objc private func terminating(_ notification: Notification) { saveGame() }
    private func saveGame() {
        if over {
            UserDefaults.standard.removeObject(forKey: saveKey)
        } else if let data = try? JSONEncoder().encode(game) {
            UserDefaults.standard.set(data, forKey: saveKey)
        }
    }

    func newGame() {
        stopTimer()
        let extended = UserDefaults.standard.bool(forKey: "rest.extended")
        game = Game()
        game.extended = extended
        for _ in 0..<(extended ? 3 : 1) {
            let kind = game.randomKind()
            game.queue.append(kind)
        }
        game.spawn()
        effects.removeAll()
        paused = false
        over = false
        nameField.isHidden = true
        nameField.stringValue = ""
        records = RestRecords.load(extended: extended)
        window?.makeFirstResponder(self)
        startTimer()
        saveGame()
        needsDisplay = true
    }

    func autoPause() {
        if !over { setPaused(true) }
    }

    private func setPaused(_ on: Bool) {
        guard !over else { return }
        paused = on
        if on {
            stopTimer()
            saveGame()
        } else {
            startTimer()
        }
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

    // MARK: Движение и фиксация
    private func tick(at now: CFTimeInterval) {
        guard !paused && !over && now > lastT else { return }
        let dt = min(0.1, now - lastT)
        lastT = now
        elapsed += dt
        for i in effects.indices { effects[i].age += dt }
        effects.removeAll { $0.age >= 0.85 }
        game.gravity += dt
        let interval = game.interval
        if game.extended && !game.fits(game.fig, dy: 1) {
            game.gravity = 0
            game.grounded += dt
            if game.grounded >= 0.4 {
                lock()
                return
            }
        } else {
            game.grounded = 0
            while game.gravity >= interval {
                game.gravity -= interval
                if game.fits(game.fig, dy: 1) {
                    move(0, 1)
                } else {
                    if !game.extended { lock() }
                    break
                }
            }
        }
        setNeedsDisplay(well)
    }

    private func move(_ dx: Int, _ dy: Int) {
        for i in 0..<4 {
            game.fig.xs[i] += dx
            game.fig.ys[i] += dy
        }
        setNeedsDisplay(well)
    }

    private func rotate(reverse: Bool) {
        let original = game.fig
        guard let shape = restShapes[original.kind] else { return }
        var candidate = original
        let index = reverse ? (original.rot + 3) % 4 : original.rot
        let sign = reverse ? -1 : 1
        for i in 0..<4 {
            candidate.xs[i] += sign * shape.dx[index][i]
            candidate.ys[i] += sign * shape.dy[index][i]
        }
        candidate.rot = (original.rot + (reverse ? 3 : 1)) % 4
        let left = candidate.xs.min()!
        let right = candidate.xs.max()!
        let shift = max(0, 1 - left) + min(0, 10 - right)
        candidate.xs = candidate.xs.map { $0 + shift }
        for dy in (game.extended ? [0, -1, -2] : [0]) where game.fits(candidate, dy: dy) {
            candidate.ys = candidate.ys.map { $0 + dy }
            game.fig = candidate
            setNeedsDisplay(well)
            return
        }
    }

    private var distance: Int {
        var d = 0
        while game.fits(game.fig, dy: d + 1) { d += 1 }
        return d
    }

    private func hold() {
        guard game.extended && !game.usedHold else { return }
        let previous = game.held
        game.held = game.fig.kind
        game.usedHold = true
        game.spawn(previous)
        if !game.fits(game.fig) { endGame() }
        saveGame()
        needsDisplay = true
    }

    private func lock(drop: Int = 0) {
        let piece = game.fig
        for i in 0..<4 { game.grid[piece.ys[i]][piece.xs[i]] = piece.kind }
        let full = (0..<21).filter { row in (1...10).allSatisfy { game.grid[row][$0] != 0 } }
        let n = full.count
        let level = game.level
        let before = game.score
        if n > 0 {
            let base = [100, 300, 500, 800][min(n, 4) - 1] * level
            game.score += (n == 4 && game.backToBack) ? base * 3 / 2 : base
            game.backToBack = n == 4
            game.combo += 1
            game.score += 50 * game.combo * level
            game.lines += n
            for y in full {
                game.grid.remove(at: y)
                game.grid.insert(Array(repeating: 0, count: 12), at: 0)
            }
        } else {
            game.combo = -1
        }
        effects.append(
            Impact(
                piece: piece, distance: drop, lines: full, points: game.score - before,
                combo: game.combo, levelUp: game.level != level))
        if !muted {
            let sound = game.level != level ? "Glass" : (n > 0 ? "Pop" : "Tink")
            NSSound(named: NSSound.Name(sound))?.play()
        }
        game.usedHold = false
        game.spawn()
        if !game.fits(game.fig) { endGame() }
        saveGame()
        needsDisplay = true
    }

    private func endGame() {
        stopTimer()
        over = true
        effects.removeAll()
        saveGame()
        if game.score > 0 {
            nameField.isHidden = false
            window?.makeFirstResponder(nameField)
        }
        needsDisplay = true
    }

    // MARK: Управление и настройки
    override func keyDown(with event: NSEvent) {
        switch event.keyCode {
        case 53: if !event.isARepeat { newGame() }
        case 35: if !event.isARepeat { setPaused(!paused) }
        case 46: if !event.isARepeat { toggleSound() }
        default:
            guard !paused && !over else { return }
            switch event.keyCode {
            case 123, 124:
                let dx = event.keyCode == 123 ? -1 : 1
                if game.fits(game.fig, dx: dx) { move(dx, 0) }
            case 125:
                if game.fits(game.fig, dy: 1) {
                    move(0, 1)
                    game.score += 1
                    setNeedsDisplay(NSRect(x: 398, y: 19, width: 182, height: 143))
                } else if !game.extended {
                    lock()
                }
            case 126: rotate(reverse: false)
            case 6 where game.extended: rotate(reverse: true)
            case 8 where !event.isARepeat: hold()
            case 49 where !event.isARepeat:
                let d = distance
                move(0, d)
                game.score += 2 * d
                lock(drop: d)
            default: break
            }
        }
    }

    @objc private func toggleLanding() {
        showLanding.toggle()
        UserDefaults.standard.set(!showLanding, forKey: "rest.hideLanding")
        setNeedsDisplay(well)
    }

    @objc private func toggleSound() {
        muted.toggle()
        UserDefaults.standard.set(muted, forKey: "rest.muted")
        needsDisplay = true
    }

    @objc private func chooseMode(_ sender: NSMenuItem) {
        UserDefaults.standard.set(sender.tag == 1, forKey: "rest.extended")
        newGame()
    }

    override func mouseDown(with event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil)
        if settingsRect.contains(p) {
            let menu = NSMenu()
            let audio = menu.addItem(withTitle: T("Звук") + "  (M)", action: #selector(toggleSound), keyEquivalent: "")
            audio.target = self
            audio.state = muted ? .off : .on
            let landing = menu.addItem(withTitle: T("Показывать место падения"), action: #selector(toggleLanding), keyEquivalent: "")
            landing.target = self
            landing.state = showLanding ? .on : .off
            menu.addItem(.separator())
            for (i, title) in [T("Новая игра — классическая"), T("Новая игра — расширенная")].enumerated() {
                let item = menu.addItem(withTitle: title, action: #selector(chooseMode(_:)), keyEquivalent: "")
                item.target = self
                item.tag = i
                item.state = (game.extended == (i == 1)) ? .on : .off
            }
            menu.addItem(.separator())
            menu.addItem(withTitle: T("Расширенная: C — резерв, Z — поворот"), action: nil, keyEquivalent: "")
            stopTimer()
            menu.popUp(positioning: nil, at: NSPoint(x: settingsRect.minX, y: settingsRect.maxY), in: self)
            if !paused && !over { startTimer() }
        } else if NSRect(x: 398, y: 618, width: 182, height: 31).contains(p) || (paused && well.contains(p)) {
            setPaused(!paused)
        } else if NSRect(x: 398, y: 649, width: 182, height: 31).contains(p) {
            newGame()
        } else if !nameField.isHidden {
            window?.makeFirstResponder(nameField)
        }
    }
    // MARK: ввод имени и рекорды

    func controlTextDidChange(_ obj: Notification) {
        if nameField.stringValue.count > 15 { nameField.stringValue = String(nameField.stringValue.prefix(15)) }
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
        if commandSelector == #selector(NSResponder.insertNewline(_:)) {
            saveScore()
            return true
        }
        if commandSelector == #selector(NSResponder.cancelOperation(_:)) {
            newGame()
            return true
        }
        return false
    }

    private func saveScore() {
        let raw = nameField.stringValue.replacingOccurrences(of: " ", with: "")
        let name = raw.prefix(1).uppercased() + raw.dropFirst().lowercased()
        RestRecords.add(name: name, score: game.score, extended: game.extended)
        newGame()
    }

    // MARK: Рисование
    private let cell: CGFloat = 30, originX: CGFloat = 20, originY: CGFloat = 20
    private func cellRect(_ x: Int, _ y: Int) -> NSRect {
        NSRect(x: originX + CGFloat(x) * cell, y: originY + CGFloat(y) * cell, width: cell, height: cell)
    }

    private func raster(_ size: NSSize, paint: (NSRect) -> Void) -> NSImage? {
        let w = Int(ceil(size.width * rasterScale))
        let h = Int(ceil(size.height * rasterScale))
        guard w > 0, h > 0,
            let rep = NSBitmapImageRep(
                bitmapDataPlanes: nil, pixelsWide: w, pixelsHigh: h,
                bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                bytesPerRow: 0, bitsPerPixel: 0), let graphics = NSGraphicsContext(bitmapImageRep: rep)
        else { return nil }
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

    private let colors = [0, 0xff496c, 0x21d7a2, 0x28c6fa, 0x4f80ff, 0xff9239, 0xb571ff, 0xffcc3d]
    private func ink(_ n: Int, _ a: CGFloat = 1) -> NSColor {
        NSColor(
            srgbRed: CGFloat(n >> 16) / 255, green: CGFloat((n >> 8) & 255) / 255, blue: CGFloat(n & 255) / 255, alpha: a)
    }
    private func box(_ r: NSRect, _ k: CGFloat) -> NSBezierPath { NSBezierPath(roundedRect: r, xRadius: k, yRadius: k) }
    private func light(_ x: CGFloat, _ y: CGFloat, _ radius: CGFloat, _ color: NSColor) {
        let c = CGPoint(x: x, y: y)
        NSGradient(colors: [color, color.withAlphaComponent(0)])?.draw(
            fromCenter: c, radius: 0, toCenter: c, radius: radius, options: [])
    }
    private func edge(_ p: NSBezierPath, _ c: NSColor, _ w: CGFloat = 0.7) {
        c.setStroke()
        p.lineWidth = w
        p.stroke()
    }
    private func label(
        _ str: String, _ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ n: CGFloat, _ color: Int = 0xeaf4ff,
        _ weight: NSFont.Weight = .medium, _ align: NSTextAlignment = .left
    ) {
        let p = NSMutableParagraphStyle()
        p.alignment = align
        p.lineBreakMode = .byTruncatingTail
        var size = n
        var font = NSFont.systemFont(ofSize: n, weight: weight)
        while size > 10 && (str as NSString).size(withAttributes: [.font: font]).width > w {
            size -= 0.5
            font = NSFont.systemFont(ofSize: size, weight: weight)
        }
        (str as NSString).draw(
            in: NSRect(x: x, y: y, width: w, height: n * 1.6),
            withAttributes: [.font: font, .foregroundColor: ink(color), .paragraphStyle: p])
    }
    private func panel(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat) {
        let p = box(NSRect(x: x, y: y, width: w, height: h), 12)
        ink(0x0b162e, 0.93).setFill()
        p.fill()
        edge(p, ink(0x638dca, 0.31))
    }
    private func tile(_ t: Int, _ x: CGFloat, _ y: CGFloat, _ d: CGFloat = 30, _ ghost: Bool = false) {
        let r = NSRect(x: x + 1, y: y + 1, width: d - 2, height: d - 2)
        let c = ink(colors[t])
        let p = box(r, 5)
        if ghost {
            c.withAlphaComponent(0.13).setFill()
            p.fill()
            edge(p, c.withAlphaComponent(0.9), 1.25)
            return
        }
        let hi = c.blended(withFraction: 0.45, of: .white)!
        let lo = c.blended(withFraction: 0.4, of: .black)!
        NSGradient(colors: [hi, c, lo])?.draw(in: p, angle: 90)
        let q = box(r.insetBy(dx: 2, dy: 2.5).offsetBy(dx: 0, dy: -0.8), 3.7)
        NSGradient(colors: [c.blended(withFraction: 0.19, of: .white)!, c, c.blended(withFraction: 0.16, of: .black)!])?
            .draw(in: q, angle: 90)
        edge(q, ink(0xffffff, 0.18))
        edge(p, hi, 0.6)
        ink(0xffffff, 0.58).setFill()
        box(NSRect(x: x + 6, y: y + 2, width: d - 12, height: 1), 0.5).fill()
    }
    private func drawBackground() {
        let b = bounds
        NSGradient(colors: [ink(0x172b4c), ink(0x0c142a), ink(0x181632)])?.draw(in: b, angle: 72)
        light(80, 40, 430, ink(0x0a8eab, 0.21))

        panel(20, 19, 360, 661)
        NSGradient(colors: [ink(0x0c1a34), ink(0x080f22)])?.draw(in: well, angle: 90)
        ink(0x91bde6, 0.083).setFill()
        for i in 1...9 { NSRect(x: 50 + i * 30, y: 20, width: 1, height: 630).fill() }
        for i in 1...20 { NSRect(x: 50, y: 20 + i * 30, width: 300, height: 1).fill() }
        for i in 0..<21 {
            for x in [35, 365] {
                let y = 35 + 30 * i
                ink(0x6799cc, i % 5 == 0 ? 0.6 : 0.2).setFill()
                box(NSRect(x: x - 3, y: y - 1, width: 6, height: 2), 1).fill()
            }
        }
        edge(NSBezierPath(rect: well), ink(0x63c7ff, 0.65), 1.3)
    }
    private func block(_ kind: Int, _ rect: NSRect, ghost: Bool = false) {
        let key = kind + (ghost ? 10 : 0)
        if tiles[key] == nil {
            tiles[key] = raster(NSSize(width: 30, height: 30)) { _ in tile(kind, 0, 0, 30, ghost) }
        }
        tiles[key]?.draw(in: rect, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
    }

    private func preview(_ kind: Int, _ cx: CGFloat, _ cy: CGFloat, _ d: CGFloat) {
        let piece = RestPiece(kind)
        let x = cx - CGFloat(piece.xs.min()! + piece.xs.max()! + 1) * d / 2
        let y = cy - CGFloat(piece.ys.min()! + piece.ys.max()! + 1) * d / 2
        for i in 0..<4 {
            block(kind, NSRect(x: x + CGFloat(piece.xs[i]) * d, y: y + CGFloat(piece.ys[i]) * d, width: d, height: d))
        }
    }

    private func drawSidebar() {
        panel(398, 19, 182, 143)
        label(T("Очки").uppercased(), 412, 31, 100, 10, 0x92accb, .bold)
        label(String(game.score), 411, 45, 158, 29, 0xf2f9ff, .bold)
        label("⚙", 538, 22, 36, 21, 0x9fcdec, .medium, .center)
        label(T("Уровень") + "  \(game.level)", 412, 91, 85, 13, 0x79deff, .semibold)
        label(T("Линии") + "  \(game.lines)", 493, 91, 73, 13, 0xe3edff, .medium, .right)
        for i in 0..<10 {
            ink(i < game.lines % 10 ? 0x42dbc9 : 0x253956).setFill()
            box(NSRect(x: 412 + CGFloat(i) * 15.5, y: 117, width: 13, height: 5), 2).fill()
        }
        label(T("Осталось линий") + "  \(10 - game.lines % 10)", 412, 132, 161, 11, 0x9fb7d2)
        panel(398, 174, 182, 127)
        if over && game.score > 0 {
            label(T("Запишем результат?"), 408, 190, 162, 13, 0xeaf4ff, .bold, .center)
            nameField.placeholderString = T("Ваше имя")
            label(T("Enter — сохранить"), 409, 269, 160, 11, 0x9cb5d3, .medium, .center)
        } else if game.extended {
            label(T("Очередь").uppercased(), 407, 185, 87, 10, 0x92accb, .bold, .center)
            label(T("Резерв").uppercased() + " · C", 492, 185, 83, 10, 0x92accb, .bold, .center)
            for (i, k) in game.queue.enumerated() { preview(k, 450, 215 + CGFloat(i) * 32, 14) }
            if let held = game.held {
                preview(held, 534, 230, 18)
            } else {
                label("—", 500, 215, 68, 18, 0x8199b7, .medium, .center)
            }
            label("Z  ↶", 495, 266, 77, 13, 0x83d7ea, .semibold, .center)
        } else {
            label(T("Следующая").uppercased(), 412, 187, 154, 10, 0x92accb, .bold)
            preview(game.queue[0], 489, 248, 30)
        }
        panel(398, 313, 182, 293)
        label(T("Рекорды"), 412, 327, 154, 15, 0xf3f6ff, .bold)
        for (i, record) in records.prefix(RestRecords.limit).enumerated() {
            let color = i < 3 ? [0xffcf63, 0xc0d9ef, 0xf29762][i] : 0x94a9c5
            let y = CGFloat(354 + i * 19)
            label(String(format: "%02d", i + 1), 412, y, 22, 12, color, .semibold)
            label(record.name, 437, y, 69, 12)
            label(String(record.score), 504, y, 62, 12, color, .semibold, .right)
        }
        label("by AnD", 493, 585, 72, 10, 0x829ab9, .medium, .right)
        panel(398, 618, 182, 62)
        label("P", 412, 628, 35, 12, 0x78e4ff, .bold)
        label(paused ? T("Продолжить") : T("Пауза"), 450, 628, 113, 12)
        label("Esc", 412, 650, 35, 12, 0x78e4ff, .bold)
        label(T("Новая игра"), 450, 650, 113, 12)
        label(T("← →  сдвиг     ↑  поворот     ↓  вниз     Пробел  сброс"), 22, 657, 356, 11, 0x9cb5d3, .medium, .center)
    }

    private func drawEffects() {
        for effect in effects {
            let t = CGFloat(effect.age)
            let color = ink(colors[effect.piece.kind])
            if t < 0.19 {
                let fade = 1 - t / 0.19
                for i in 0..<4 {
                    let r = cellRect(effect.piece.xs[i], effect.piece.ys[i])
                    if effect.distance > 0 {
                        let h = min(150, CGFloat(effect.distance) * cell)
                        NSGradient(colors: [color.withAlphaComponent(0), color.withAlphaComponent(0.44 * fade)])?.draw(
                            in: NSRect(x: r.minX + 2, y: r.minY - h, width: 26, height: h), angle: 90)
                    }
                    ink(0xffffff, 0.5 * fade).setFill()
                    box(r.insetBy(dx: 1, dy: 1), 5).fill()
                }
            }
            if t < 0.45 {
                let fade = 1 - t / 0.45
                for y in effect.lines {
                    let row = NSRect(x: well.minX, y: cellRect(1, y).minY, width: well.width, height: cell)
                    ink(0xa6f3ff, fade * 0.45).setFill()
                    row.fill()
                    let x = row.minX - 40 + (row.width + 80) * t / 0.45
                    light(x, row.midY, 42, ink(0xffffff, fade))
                    for j in 0..<22 {
                        let phase = CGFloat(j) * 2.4
                        ink(j % 2 == 0 ? 0xcfffff : 0x73caff, fade).setFill()
                        NSRect(
                            x: row.minX + CGFloat(j) * 14 + cos(phase) * t * 60, y: row.midY + sin(phase) * t * 100,
                            width: 4 * fade, height: 5 * fade
                        ).fill()
                    }
                }
            }
            if !effect.lines.isEmpty {
                NSGraphicsContext.saveGraphicsState()
                NSGraphicsContext.current?.cgContext.setAlpha(min(1, (0.85 - t) * 4))
                let y = min(560, max(90, cellRect(1, effect.lines[0]).minY - 54)) - t * 45
                var message = effect.lines.count == 4 ? T("Тетрис").uppercased() + "!  " : ""
                message += "+\(effect.points)"
                if effect.combo > 0 { message += "  ·  " + T("Комбо") + " ×\(effect.combo+1)" }
                ink(0x091328, 0.87).setFill()
                box(NSRect(x: 69, y: y, width: 262, height: 32), 9).fill()
                label(message, 71, y + 6, 258, 15, 0xffdb74, .bold, .center)
                if effect.levelUp {
                    edge(box(well.insetBy(dx: 2, dy: 2), 3), ink(0x69ffcf), 3)
                    label(T("Уровень") + " \(game.level)", 60, 73, 280, 23, 0x69ffcf, .bold, .center)
                }
                NSGraphicsContext.restoreGraphicsState()
            }
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        let scale = window?.backingScaleFactor ?? NSGraphicsContext.current?.cgContext.ctm.a ?? 1
        if scale != rasterScale {
            rasterScale = scale
            tiles.removeAll()
            background = nil
        }
        if background == nil { background = raster(bounds.size) { _ in drawBackground() } }
        if let background {
            background.draw(in: bounds, from: .zero, operation: .copy, fraction: 1, respectFlipped: true, hints: nil)
        } else {
            drawBackground()
        }
        if !well.contains(dirtyRect) { drawSidebar() }
        guard dirtyRect.intersects(well) else { return }
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        NSBezierPath(rect: well).addClip()
        for y in 0..<21 {
            for x in 1...10 where game.grid[y][x] != 0 {
                block(game.grid[y][x], cellRect(x, y))
            }
        }
        if !over {
            let fig = game.fig
            let d = distance
            if showLanding && d > 0 {
                for i in 0..<4 { block(fig.kind, cellRect(fig.xs[i], fig.ys[i] + d), ghost: true) }
            }
            let dy = d > 0 && game.interval > 0.05 ? CGFloat(min(0.999, game.gravity / game.interval)) * cell : 0
            let cx = CGFloat(fig.xs.reduce(0, +)) * cell / 4 + originX + cell / 2
            let cy = CGFloat(fig.ys.reduce(0, +)) * cell / 4 + originY + cell / 2 + dy
            light(cx, cy, 94, ink(colors[fig.kind], 0.19))
            for i in 0..<4 { block(fig.kind, cellRect(fig.xs[i], fig.ys[i]).offsetBy(dx: 0, dy: dy)) }
        }
        drawEffects()
        if game.grid.prefix(4).contains(where: { $0.contains(where: { $0 != 0 }) }) {
            NSGradient(colors: [ink(0xff3155, 0.35 + 0.15 * sin(elapsed * 5)), ink(0xff3155, 0)])?.draw(
                in: NSRect(x: 50, y: 20, width: 300, height: 68), angle: 90)
        }
        if paused || over {
            ink(0x04091a, 0.48).setFill()
            well.fill()
            panel(68, 280, 264, 95)
            label(over ? T("Игра окончена") : T("Пауза"), 70, 296, 260, 23, 0xffffff, .bold, .center)
            label(over ? T("Очки") + "  \(game.score)" : T("P — продолжить"), 70, 338, 260, 13, 0x97e2f5, .medium, .center)
        }
    }
}

// MARK: - Окно

final class RestWindowController: NSObject, NSWindowDelegate {
    static let shared = RestWindowController()
    private var window: NSWindow?
    private var game: RestGameView?

    private var title: String { T("Тетрис") + " — " + T("P — пауза, Esc — заново") }

    func show() {
        if window == nil {
            let g = RestGameView(frame: NSRect(x: 0, y: 0, width: 600, height: 700))
            let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 600, height: 700),
                             styleMask: [.titled, .closable, .miniaturizable],
                             backing: .buffered, defer: false)
            w.isReleasedWhenClosed = false
            GameHost.install(w, g)
            w.delegate = self
            if !w.setFrameUsingName("RestWindow") { w.center() }
            w.setFrameAutosaveName("RestWindow")
            window = w
            game = g
            NotificationCenter.default.addObserver(self, selector: #selector(languageChanged), name: .languageChanged, object: nil)
        }
        window?.title = title
        NSApp.windows.compactMap { $0 as? PopupWindow }.forEach { $0.orderOut(nil) }
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
        if let g = game { window?.makeFirstResponder(g) }
    }

    @objc private func languageChanged() { window?.title = title; game?.needsDisplay = true }

    func windowDidResignKey(_ notification: Notification) { game?.autoPause() }
}
