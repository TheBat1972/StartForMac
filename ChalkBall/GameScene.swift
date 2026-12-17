import SpriteKit
import SwiftUI
#if canImport(UIKit)
import UIKit
#else
import AppKit
#endif

private enum Cat {
    static let ball: UInt32   = 1 << 0
    static let shape: UInt32  = 1 << 1
    static let basket: UInt32 = 1 << 2
    static let border: UInt32 = 1 << 3
    static let stand: UInt32  = 1 << 4
    static let solid: UInt32  = ball | shape | basket | stand
    static let all: UInt32    = solid | border
}

private struct DrawnShape {
    let node: SKSpriteNode
    let outline: [CGPoint]   // контур в локальных координатах узла
}

final class GameScene: SKScene, SKPhysicsContactDelegate {

    /// Безопасные отступы экрана (вырез, «чёлка», полоска «домой»). Передаются из SwiftUI.
    var safeInsets = EdgeInsets() {
        didSet { if safeInsets != oldValue { rebuild() } }
    }

    /// С какого уровня начать (задаёт титульный экран).
    var startLevel: Int?
    /// Проверка уровня из редактора: играем этот уровень, без рекордов; выход — обратно в редактор.
    var editorTest: (level: Int, data: Level)?
    private var currentLevel: Level { editorTest?.data ?? Levels.level(level) }
    private var insetsObserver: NSObjectProtocol?

    // MARK: Узлы
    private let world = SKNode()
    private let fx = SKNode()
    private let hud = SKNode()

    private var ball: SKSpriteNode!
    private var ballGhost: SKSpriteNode!
    private var basket: SKNode!
    private var undoButton: SKSpriteNode!
    private var resetButton: SKSpriteNode!
    private var homeButton: SKSpriteNode!
    private var scoreLabel: SKLabelNode!
    private var dotTexture: SKTexture!

    private var shapes: [DrawnShape] = []
    /// Меловые контуры неподвижных частей уровня (стойка, бруски) — для осыпания при выходе.
    private var staticOutlines: [(node: SKNode, outline: [CGPoint])] = []
    private var frameNode: SKNode?

    /// Движущиеся части уровня: узел и его положение/угол в момент времени t (с начала уровня).
    private struct MovingPart {
        let node: SKNode
        let target: (CGFloat) -> (pos: CGPoint, angle: CGFloat)
    }
    private var moving: [MovingPart] = []
    private var conveyorParts: [(node: SKNode, dir: CGVector, speed: CGFloat)] = []
    private var levelTime: CGFloat = 0
    private var carrierMover: Mover?

    /// Батуты уровня: узел (с физикой), картинка (для «прогиба»), нормаль мата и сила.
    private var trampolines: [(node: SKNode, art: SKNode, normal: CGVector, power: CGFloat)] = []
    private var pendingBounces: [(body: SKPhysicsBody, index: Int)] = []
    private var lastBounce: [ObjectIdentifier: TimeInterval] = [:]
    private var exiting = false

    // Кнопки с дверями, крошащиеся бруски, телепорты (код — в расширении внизу файла)
    fileprivate struct GatePart { let button: SKNode; let cap: SKNode; let door: SKNode; let doorOutline: [CGPoint]; var pressed = false }
    fileprivate struct CrumblePart { let node: SKNode; let outline: [CGPoint]; var broken = false }
    fileprivate struct PortalPair { let a: CGPoint; let b: CGPoint; let twoWay: Bool }
    fileprivate var gateParts: [GatePart] = []
    fileprivate var crumbleParts: [CrumblePart] = []
    fileprivate var portals: [PortalPair] = []
    fileprivate var pendingPresses: Set<Int> = []
    fileprivate var pendingCrumbles: [Int: SKPhysicsBody] = [:]     // какой брусок и чем ударили
    /// Портал, из которого мячик только что вылетел: пока он не покинет его, телепорт не срабатывает.
    fileprivate var portalLock: CGPoint?
    fileprivate var prevBallPos: CGPoint?
    fileprivate let portalRadius: CGFloat = 24
    // Вентиляторы и пластилин
    fileprivate struct FanZone { let origin: CGPoint; let dir: CGVector; let length: CGFloat; let width: CGFloat; let power: CGFloat }
    fileprivate var fanZones: [FanZone] = []
    fileprivate var plasticineParts: [(node: SKNode, a: CGPoint, b: CGPoint)] = []
    fileprivate var blackHoles: [(center: CGPoint, radius: CGFloat)] = []
    // Лазеры (код — в расширении «Лазер» внизу файла)
    fileprivate struct LaserPart {
        let a: CGPoint; let dir: CGVector; let maxLen: CGFloat; let period: CGFloat; let phase: CGFloat
        let node: SKNode; let glow: SKShapeNode; let core: SKShapeNode; let spark: SKSpriteNode
        let pulses: [SKSpriteNode]              // светлые сгустки, бегущие по лучу
        var end: CGPoint; var on = true
    }
    fileprivate var lasers: [LaserPart] = []
    fileprivate var laserPrevBall: CGPoint?

    // MARK: Размеры
    private let ballRadius: CGFloat = 15
    private let bw: CGFloat = 96   // ширина корзины по верху
    private let bh: CGFloat = 70   // высота
    private let bb: CGFloat = 68   // ширина по дну
    private let bt: CGFloat = 6    // толщина стенок
    private let edgeInset: CGFloat = 3

    private var ballStart = CGPoint.zero
    private var basketStart = CGPoint.zero
    private var floorY: CGFloat = 0
    private var drawTop: CGFloat = 0

    // MARK: Состояние броска
    private enum Phase { case parked, flying, done }
    private var phase = Phase.parked
    private var stillTime: TimeInterval = 0
    private var stillAnchor = CGPoint.zero
    private var flightTime: TimeInterval = 0
    private var lastTime: TimeInterval = 0
    private var prevBallLocal: CGPoint?
    private var enteredFromTop = false
    /// Мячик после броска уже коснулся чего-нибудь — теперь нажатие на него возвращает его на старт.
    private var ballHitSomething = false
    private var ballInBasket = false
    private var insideTime: TimeInterval = 0
    private var frameDt: TimeInterval = 1.0 / 60

    // MARK: Рисование
    private var lineTouch: UITouch?
    private var linePoints: [CGPoint] = []
    private var lineNode: SKShapeNode?
    private var lineLength: CGFloat = 0
    private var startMark: SKShapeNode?
    /// Превью: во что превратится линия, если её замкнуть (пунктир поверх рисунка).
    private var previewNode: SKShapeNode?
    // Перетаскивание нарисованной фигуры
    private var dragTouch: UITouch?
    private var dragNode: SKSpriteNode?
    private var dragGrab = CGPoint.zero      // за какую точку взяли (в координатах фигуры)
    private var dragTarget = CGPoint.zero    // где сейчас палец
    private var previewTick = 0
    private var previewAt: CFTimeInterval = 0
    private var shapeSeed: UInt64 = 1

    private var lastFx: TimeInterval = 0
    private let lightHaptic = UIImpactFeedbackGenerator(style: .light)

    private var builtSize = CGSize.zero
    private var builtInsets = EdgeInsets()

    private var levelCount: Int { Levels.all.count }
    private var level: Int {
        get { min(max(ChalkPlatform.defaults.integer(forKey: "level"), 1), levelCount) }
        set {
            ChalkPlatform.defaults.set(newValue, forKey: "level")
            scoreLabel?.text = "Level: \(newValue)"
        }
    }

    // MARK: - Жизненный цикл

    override func didMove(to view: SKView) {
        if let l = startLevel { level = l }
        insetsObserver = NotificationCenter.default.addObserver(forName: SafeArea.changed, object: nil, queue: .main) { [weak self] _ in
            self?.safeInsets = SafeArea.insets
        }
        view.isMultipleTouchEnabled = false
        backgroundColor = Chalk.board
        physicsWorld.gravity = CGVector(dx: 0, dy: -9.8)
        physicsWorld.contactDelegate = self
        dotTexture = Chalk.dotTexture()
        safeInsets = SafeArea.insets
        rebuild()
    }

    override func willMove(from view: SKView) {
        if let o = insetsObserver { NotificationCenter.default.removeObserver(o) }
    }

    override func didChangeSize(_ oldSize: CGSize) {
        super.didChangeSize(oldSize)
        rebuild()
    }

    /// Полная пересборка сцены под текущий размер экрана.
    private func rebuild() {
        guard view != nil, size.width > 50, size.height > 50 else { return }
        if size == builtSize && safeInsets == builtInsets && world.parent != nil { return }
        builtSize = size
        builtInsets = safeInsets

        removeAllActions()
        removeAllChildren()
        world.removeAllChildren()
        fx.removeAllChildren()
        hud.removeAllChildren()
        shapes.removeAll()
        staticOutlines.removeAll()
        lineTouch = nil
        linePoints = []
        lineNode = nil
        startMark = nil

        addChild(world); addChild(fx); addChild(hud)
        world.zPosition = 0
        fx.zPosition = 20
        hud.zPosition = 30

        let W = size.width, H = size.height
        let top = H - safeInsets.top
        floorY = max(safeInsets.bottom, 16)

        // доска
        let board = SKSpriteNode(texture: Chalk.boardTexture(size: size), size: size)
        board.anchorPoint = .zero
        board.zPosition = -10
        world.addChild(board)

        let frame = SKSpriteNode(texture: Chalk.frameTexture(size: size, floorY: floorY, inset: edgeInset), size: size)
        frame.anchorPoint = .zero
        frame.zPosition = -5
        world.addChild(frame)
        frameNode = frame

        // границы: пол и боковые стенки (сверху открыто)
        addBorder(CGPoint(x: -20, y: floorY), CGPoint(x: W + 20, y: floorY))
        addBorder(CGPoint(x: edgeInset, y: floorY), CGPoint(x: edgeInset, y: H * 4))
        addBorder(CGPoint(x: W - edgeInset, y: floorY), CGPoint(x: W - edgeInset, y: H * 4))

        // верхняя панель
        let rowY = top - 30
        drawTop = rowY - 28
        homeButton = makeButton(.cross, x: safeInsets.leading + 30, y: rowY)    // на титульный экран
        resetButton = makeButton(.restart, x: safeInsets.leading + 96, y: rowY)   // уровень заново
        undoButton = makeButton(.eraser, x: safeInsets.leading + 156, y: rowY)    // стереть последнюю фигуру
        undoButton.alpha = 0          // «назад» виден, только когда на поле есть фигуры

        scoreLabel = SKLabelNode(fontNamed: "Chalkduster")
        scoreLabel.fontSize = 22
        scoreLabel.fontColor = UIColor.white.withAlphaComponent(0.85)
        scoreLabel.verticalAlignmentMode = .center
        scoreLabel.horizontalAlignmentMode = .left
        // рядом с мячиком; место оставлено под трёхзначный номер — надпись «Level:» не сдвигается
        scoreLabel.text = "Level: 888"
        let ballLeft = W - edgeInset - 12 - 2 * ballRadius - safeInsets.trailing
        scoreLabel.position = CGPoint(x: ballLeft - 16 - scoreLabel.frame.width, y: rowY)
        scoreLabel.text = editorTest != nil ? loc("Проверка") : "Level: \(level)"
        hud.addChild(scoreLabel)

        // мячик — справа сверху, корзина — слева на полу
        ballStart = CGPoint(x: W - edgeInset - 12 - ballRadius - safeInsets.trailing, y: rowY)
        buildLevel(animated: false)

        ballGhost = SKSpriteNode(texture: Chalk.ballOutlineTexture(radius: ballRadius))
        ballGhost.position = ballStart
        ballGhost.zPosition = 6
        ballGhost.alpha = 0
        world.addChild(ballGhost)

        ball = makeBall()
        world.addChild(ball)
        basket = makeBasket()
        world.addChild(basket)
        parkBall(animated: false)
        if level == 1 && editorTest == nil { startTutorial() }
    }

    // MARK: - Построение объектов

    private func addBorder(_ a: CGPoint, _ b: CGPoint) {
        let n = SKNode()
        n.name = "border"
        let body = SKPhysicsBody(edgeFrom: a, to: b)
        body.categoryBitMask = Cat.border
        body.collisionBitMask = 0
        body.contactTestBitMask = 0
        body.restitution = 0.35
        body.friction = 0.6
        n.physicsBody = body
        world.addChild(n)
    }

    /// Т-образная опора под корзиной: неподвижная, нарисована мелом.
    @discardableResult
    private func addStand(centerX x: CGFloat, height h: CGFloat) -> SKNode {
        let barW = (bb + 24) / 2, barT: CGFloat = 7, stemW: CGFloat = 5   // вдвое уже
        // контур буквы «Т» в локальных координатах (низ ножки — на полу)
        let outline: [CGPoint] = [
            CGPoint(x: -stemW / 2, y: 0), CGPoint(x: stemW / 2, y: 0),
            CGPoint(x: stemW / 2, y: h - barT), CGPoint(x: barW / 2, y: h - barT),
            CGPoint(x: barW / 2, y: h), CGPoint(x: -barW / 2, y: h),
            CGPoint(x: -barW / 2, y: h - barT), CGPoint(x: -stemW / 2, y: h - barT)
        ]
        let (tex, anchor) = Chalk.shapeTexture(outline: outline, seed: 999)
        let node = SKSpriteNode(texture: tex)
        staticOutlines.append((node, outline))
        node.anchorPoint = anchor
        node.position = CGPoint(x: x, y: floorY)
        node.zPosition = 3
        let stem = SKPhysicsBody(rectangleOf: CGSize(width: stemW, height: h - barT),
                                 center: CGPoint(x: 0, y: (h - barT) / 2))
        let bar = SKPhysicsBody(rectangleOf: CGSize(width: barW, height: barT),
                                center: CGPoint(x: 0, y: h - barT / 2))
        let body = SKPhysicsBody(bodies: [stem, bar])
        body.isDynamic = false
        body.categoryBitMask = Cat.stand
        body.collisionBitMask = Cat.all
        body.contactTestBitMask = 0
        body.friction = 0.7
        body.restitution = 0.2
        node.physicsBody = body
        world.addChild(node)
        return node
    }

    // MARK: - Уровни

    /// Ставит стойку, задаёт место корзины и рисует препятствия текущего уровня (данные — в Levels.swift).
    private func buildLevel(animated: Bool) {
        staticOutlines.removeAll()
        for name in ["levelObstacle", "levelInteractive"] {
            world.enumerateChildNodes(withName: name) { node, _ in
                node.name = nil
                node.physicsBody = nil
                if animated {
                    node.run(.sequence([.fadeOut(withDuration: 0.3), .removeFromParent()]))
                } else {
                    node.removeFromParent()
                }
            }
        }
        let lv = currentLevel
        portals.removeAll()
        portalLock = nil
        fanZones.removeAll()
        plasticineParts.removeAll()
        blackHoles.removeAll()
        lasers.removeAll()
        laserPrevBall = nil
        moving.removeAll()
        trampolines.removeAll()
        pendingBounces.removeAll()
        conveyorParts.removeAll()
        levelTime = 0
        basketStart = CGPoint(x: lv.basketX * size.width, y: floorY + lv.stand + 0.5)
        let carrier = lv.movers.first(where: { $0.carriesBasket })
        carrierMover = carrier
        if let m = carrier {   // корзина стоит на ездящей полке
            let p = moverPosition(m, t: 0)
            basketStart = CGPoint(x: p.x, y: p.y + moverThickness / 2 + 0.5)
        }

        var nodes: [SKNode] = []
        if lv.stand > 0 && carrier == nil { nodes.append(addStand(centerX: basketStart.x, height: lv.stand)) }
        for (i, bar) in lv.bars.enumerated() {
            let a = resolve(bar.a), b = resolve(bar.b)
            let len = max(Geo.dist(a, b), 1)
            let nx = -(b.y - a.y) / len * bar.t / 2, ny = (b.x - a.x) / len * bar.t / 2
            let poly = [CGPoint(x: a.x - nx, y: a.y - ny), CGPoint(x: b.x - nx, y: b.y - ny),
                        CGPoint(x: b.x + nx, y: b.y + ny), CGPoint(x: a.x + nx, y: a.y + ny)]
            nodes.append(addStaticPolygon(poly, seed: UInt64(1000 + level * 10 + i)))
        }
        for (i, c) in lv.curves.enumerated() {
            nodes.append(addStaticCurve(c.points.map { resolve($0) }, t: c.t, seed: UInt64(3000 + level * 10 + i)))
        }
        for (i, tr) in lv.trampolines.enumerated() {
            nodes.append(addTrampoline(resolve(tr.a), resolve(tr.b), power: tr.power, seed: UInt64(4000 + level * 10 + i)))
        }
        nodes += buildMovingParts(lv)
        nodes += buildTeleports(lv)
        nodes += buildSurfaces(lv)
        nodes += buildLasers(lv)
        for n in nodes {
            n.name = "levelObstacle"
            if animated { n.alpha = 0; n.run(.fadeIn(withDuration: 0.4)) }
        }
        buildInteractive(lv, animated: animated)
    }

    // MARK: - Движущиеся препятствия

    private let moverThickness: CGFloat = 10

    private func moverPosition(_ m: Mover, t: CGFloat) -> CGPoint {
        let a = resolve(m.a), b = resolve(m.b)
        let k = 0.5 - 0.5 * cos(2 * .pi * (t / m.period + m.phase))
        return CGPoint(x: a.x + (b.x - a.x) * k, y: a.y + (b.y - a.y) * k)
    }

    private func buildMovingParts(_ lv: Level) -> [SKNode] {
        var nodes: [SKNode] = []
        var seed = UInt64(5000 + level * 20)
        func nextSeed() -> UInt64 { seed += 1; return seed }

        for sp in lv.spinners {
            let c = resolve(sp.center), a0 = sp.angle * .pi / 180
            let node = makeMovingBar(length: sp.length, thickness: 10, seed: nextSeed(), pivotDot: true)
            node.physicsBody?.allowsRotation = true
            let speed = sp.speed
            addMoving(node) { t in (c, a0 + speed * t) }
            nodes.append(node)
        }
        for m in lv.movers {
            let node = makeMovingBar(length: m.length, thickness: moverThickness, seed: nextSeed(), pivotDot: false)
            addMoving(node) { [unowned self] t in (self.moverPosition(m, t: t), 0) }
            nodes.append(node)
        }
        for pd in lv.pendulums {
            let pv = resolve(pd.pivot)
            let node = makePendulum(rope: pd.rope, length: pd.length, seed: nextSeed())
            let amp = pd.amplitude * .pi / 180
            addMoving(node) { t in (pv, amp * sin(2 * .pi * (t / pd.period + pd.phase))) }
            nodes.append(node)
        }
        for cv in lv.conveyors {
            let a = resolve(cv.a), b = resolve(cv.b)
            nodes.append(makeConveyor(a, b, speed: cv.speed, seed: nextSeed()))
        }
        return nodes
    }

    private func addMoving(_ node: SKNode, target: @escaping (CGFloat) -> (pos: CGPoint, angle: CGFloat)) {
        let start = target(0)
        node.position = start.pos
        node.zRotation = start.angle
        moving.append(MovingPart(node: node, target: target))
    }

    /// Тело движущейся части: очень тяжёлое и без гравитации; скорость задаётся каждый кадр,
    /// так что от ударов мяча и фигур она почти не сбивается с пути.
    private func movingBody(_ body: SKPhysicsBody) -> SKPhysicsBody {
        body.isDynamic = true
        body.affectedByGravity = false
        body.allowsRotation = false
        body.density = 200
        body.linearDamping = 0
        body.angularDamping = 0
        body.friction = 0.8
        body.restitution = 0.3
        body.categoryBitMask = Cat.stand
        body.collisionBitMask = Cat.ball | Cat.shape | Cat.basket
        body.contactTestBitMask = 0
        return body
    }

    /// Брусок с центром в (0,0): для вертушки и ездящей полки.
    private func makeMovingBar(length: CGFloat, thickness t: CGFloat, seed: UInt64, pivotDot: Bool) -> SKSpriteNode {
        let poly = [CGPoint(x: -length / 2, y: -t / 2), CGPoint(x: length / 2, y: -t / 2),
                    CGPoint(x: length / 2, y: t / 2), CGPoint(x: -length / 2, y: t / 2)]
        let (tex, anchor) = Chalk.shapeTexture(outline: poly, seed: seed)
        let node = SKSpriteNode(texture: tex)
        node.anchorPoint = anchor
        node.zPosition = 3
        if pivotDot {
            let dot = SKShapeNode(circleOfRadius: 3.5)
            dot.fillColor = UIColor.white.withAlphaComponent(0.85)
            dot.strokeColor = .clear
            dot.zPosition = 1
            node.addChild(dot)
        }
        let body = movingBody(SKPhysicsBody(rectangleOf: CGSize(width: length, height: t)))
        node.physicsBody = body
        world.addChild(node)
        staticOutlines.append((node, poly))
        return node
    }

    /// Маятник: узел в точке подвеса, «верёвка» вниз и брусок на конце; качается поворотом узла.
    private func makePendulum(rope: CGFloat, length: CGFloat, seed: UInt64) -> SKSpriteNode {
        let t: CGFloat = 10
        let bar = [CGPoint(x: -length / 2, y: -rope - t / 2), CGPoint(x: length / 2, y: -rope - t / 2),
                   CGPoint(x: length / 2, y: -rope + t / 2), CGPoint(x: -length / 2, y: -rope + t / 2)]
        let (tex, anchor) = Chalk.pendulumTexture(rope: rope, bar: bar, seed: seed)
        let node = SKSpriteNode(texture: tex)
        node.anchorPoint = anchor
        node.zPosition = 3
        let body = movingBody(SKPhysicsBody(rectangleOf: CGSize(width: length, height: t), center: CGPoint(x: 0, y: -rope)))
        body.allowsRotation = true
        node.physicsBody = body
        world.addChild(node)
        staticOutlines.append((node, bar))
        staticOutlines.append((node, [CGPoint(x: 0, y: 0), CGPoint(x: 0, y: -rope + t / 2)]))
        return node
    }

    /// Транспортёр: неподвижная лента со «стрелками», которые бегут в сторону движения.
    private func makeConveyor(_ a: CGPoint, _ b: CGPoint, speed: CGFloat, seed: UInt64) -> SKNode {
        let t: CGFloat = 12
        let len = max(Geo.dist(a, b), 1)
        let dir = CGVector(dx: (b.x - a.x) / len, dy: (b.y - a.y) / len)
        let nx = -dir.dy * t / 2, ny = dir.dx * t / 2
        let poly = [CGPoint(x: a.x - nx, y: a.y - ny), CGPoint(x: b.x - nx, y: b.y - ny),
                    CGPoint(x: b.x + nx, y: b.y + ny), CGPoint(x: a.x + nx, y: a.y + ny)]
        let node = addStaticPolygon(poly, seed: seed)
        node.physicsBody?.friction = 0.9
        node.physicsBody?.contactTestBitMask = Cat.ball | Cat.shape | Cat.basket

        // бегущие стрелки
        let sgn: CGFloat = speed >= 0 ? 1 : -1
        let step: CGFloat = 22
        let crop = SKCropNode()
        let mask = SKShapeNode(path: { let p = CGMutablePath(); p.addLines(between: poly); p.closeSubpath(); return p }())
        mask.fillColor = .white
        crop.maskNode = mask
        let arrows = SKNode()
        let path = CGMutablePath()
        var d: CGFloat = -step
        while d < len + step {
            let cx = a.x + dir.dx * d, cy = a.y + dir.dy * d
            let tip = CGPoint(x: cx + dir.dx * 4 * sgn, y: cy + dir.dy * 4 * sgn)
            path.move(to: CGPoint(x: cx - dir.dx * 3 * sgn + nx * 0.6, y: cy - dir.dy * 3 * sgn + ny * 0.6))
            path.addLine(to: tip)
            path.addLine(to: CGPoint(x: cx - dir.dx * 3 * sgn - nx * 0.6, y: cy - dir.dy * 3 * sgn - ny * 0.6))
            d += step
        }
        let shape = SKShapeNode(path: path)
        shape.strokeColor = UIColor.white.withAlphaComponent(0.7)
        shape.lineWidth = 2
        shape.lineCap = .round
        arrows.addChild(shape)
        crop.addChild(arrows)
        crop.zPosition = 1
        node.addChild(crop)
        let shift = CGVector(dx: dir.dx * step * sgn, dy: dir.dy * step * sgn)
        let dur = TimeInterval(step / max(abs(speed), 1))
        arrows.run(.repeatForever(.sequence([.move(by: shift, duration: dur),
                                             .move(by: CGVector(dx: -shift.dx, dy: -shift.dy), duration: 0)])))
        conveyorParts.append((node, CGVector(dx: dir.dx * sgn, dy: dir.dy * sgn), abs(speed)))
        return node
    }

    /// Каждый кадр — подгоняем движущиеся части под их путь и даём транспортёрам тащить предметы.
    private func driveMovingParts(dt: CGFloat) {
        guard !exiting else { return }
        // Если кадр подтормозил (например, распознавание фигуры), время уровня идёт не дальше 1/30 с за кадр,
        // а догоняющая скорость ограничена обычной скоростью части: никаких рывков, корзину на полке не сбивает.
        let d = min(max(dt, 1.0 / 120), 1.0 / 30)
        let now = levelTime
        levelTime += d
        for m in moving {
            guard let body = m.node.physicsBody else { continue }
            let cur = m.target(now), next = m.target(levelTime + d)
            var v = CGVector(dx: (next.pos.x - m.node.position.x) / d, dy: (next.pos.y - m.node.position.y) / d)
            // Ограничение скорости — только для частей, которые едут, не поворачиваясь (полки, лифты).
            // Маятнику и вертушке нужна полная поправка: у маятника тело вращается вокруг центра бруска,
            // и без поправки подвес «уплывал» бы с места.
            if next.angle == cur.angle {
                let pathSpeed = hypot(next.pos.x - cur.pos.x, next.pos.y - cur.pos.y) / (2 * d)
                let sp = hypot(v.dx, v.dy), maxSp = pathSpeed * 1.5 + 40
                if sp > maxSp { v = CGVector(dx: v.dx / sp * maxSp, dy: v.dy / sp * maxSp) }
            }
            body.velocity = v
            var da = next.angle - m.node.zRotation
            while da > .pi { da -= 2 * .pi }
            while da < -.pi { da += 2 * .pi }
            let pathAng = abs(next.angle - cur.angle) / (2 * d)
            body.angularVelocity = max(min(da / d, pathAng * 1.5 + 1), -(pathAng * 1.5 + 1))
        }
    }

    private func applyConveyors() {
        for c in conveyorParts {
            guard let body = c.node.physicsBody else { continue }
            for other in body.allContactedBodies() where other.isDynamic && other.affectedByGravity {
                let vt = other.velocity.dx * c.dir.dx + other.velocity.dy * c.dir.dy
                let k = (c.speed - vt) * 0.3
                other.velocity = CGVector(dx: other.velocity.dx + c.dir.dx * k, dy: other.velocity.dy + c.dir.dy * k)
            }
        }
    }

    /// Точка уровня → координаты сцены.
    private func resolve(_ p: LP) -> CGPoint {
        let rimX = basketStart.x, rimY = basketStart.y + bh
        let x = (p.fx.map { $0 * size.width } ?? (rimX + p.rx)) + p.dx
        let y = (p.fy.map { floorY + $0 * (drawTop - floorY) } ?? (rimY + p.ry)) + p.dy
        return CGPoint(x: x, y: y)
    }

    // MARK: - Батут

    private func addTrampoline(_ a: CGPoint, _ b: CGPoint, power: CGFloat, seed: UInt64) -> SKNode {
        let len = max(Geo.dist(a, b), 20)
        let ang = atan2(b.y - a.y, b.x - a.x)
        let node = SKNode()
        node.name = "trampoline"
        node.position = CGPoint(x: (a.x + b.x) / 2, y: (a.y + b.y) / 2)
        node.zRotation = ang
        node.zPosition = 3
        let (tex, anchor) = Chalk.trampolineTexture(length: len, seed: seed)
        let art = SKSpriteNode(texture: tex)
        art.anchorPoint = anchor
        node.addChild(art)

        let body = SKPhysicsBody(rectangleOf: CGSize(width: len, height: 8))
        body.isDynamic = false
        body.categoryBitMask = Cat.stand
        body.collisionBitMask = Cat.all
        body.contactTestBitMask = Cat.ball | Cat.shape | Cat.basket
        body.friction = 0.3
        body.restitution = 0.9
        node.physicsBody = body
        world.addChild(node)

        node.userData = NSMutableDictionary(dictionary: ["trampoline": trampolines.count])
        trampolines.append((node, art, CGVector(dx: -sin(ang), dy: cos(ang)), power))
        staticOutlines.append((node, [CGPoint(x: -len / 2, y: -4), CGPoint(x: len / 2, y: -4),
                                      CGPoint(x: len / 2, y: 4), CGPoint(x: -len / 2, y: 4)]))
        return node
    }

    private func trampolineIndex(_ body: SKPhysicsBody) -> Int? {
        body.node?.userData?["trampoline"] as? Int
    }

    /// Подбрасываем всё, что коснулось батута (после шага физики, чтобы решатель не перезаписал скорость).
    private func applyBounces() {
        guard !pendingBounces.isEmpty else { return }
        for pb in pendingBounces {
            guard pb.index < trampolines.count, pb.body.isDynamic else { continue }
            let id = ObjectIdentifier(pb.body)
            if let last = lastBounce[id], lastTime - last < 0.15 { continue }
            lastBounce[id] = lastTime
            let tr = trampolines[pb.index]
            let n = tr.normal
            let v = pb.body.velocity
            let vn = v.dx * n.dx + v.dy * n.dy
            let boost = max(850 * tr.power, abs(vn) * 0.9)
            pb.body.velocity = CGVector(dx: v.dx - n.dx * vn + n.dx * boost, dy: v.dy - n.dy * vn + n.dy * boost)
            // мат прогибается и пружинит
            tr.art.removeAction(forKey: "boing")
            tr.art.run(.sequence([.scaleY(to: 0.8, duration: 0.05), .scaleY(to: 1.06, duration: 0.08), .scaleY(to: 1, duration: 0.07)]),
                       withKey: "boing")
        }
        pendingBounces.removeAll()
    }

    /// Неподвижная изогнутая палка: сглаженная линия толщиной t.
    private func addStaticCurve(_ raw: [CGPoint], t: CGFloat, seed: UInt64) -> SKSpriteNode {
        let pts = Geo.chaikinOpen(raw, iterations: 2)
        var left: [CGPoint] = [], right: [CGPoint] = []
        for i in pts.indices {
            let a = pts[max(i - 1, 0)], b = pts[min(i + 1, pts.count - 1)]
            let len = max(Geo.dist(a, b), 0.001)
            let nx = -(b.y - a.y) / len * t / 2, ny = (b.x - a.x) / len * t / 2
            left.append(CGPoint(x: pts[i].x + nx, y: pts[i].y + ny))
            right.append(CGPoint(x: pts[i].x - nx, y: pts[i].y - ny))
        }
        let outline = left + right.reversed()
        let (tex, anchor) = Chalk.shapeTexture(outline: outline, seed: seed)
        let node = SKSpriteNode(texture: tex)
        staticOutlines.append((node, outline))
        node.anchorPoint = anchor
        node.position = .zero
        node.zPosition = 3
        // физика: отрезок за отрезком + кружки в изломах, чтобы не было щелей
        var parts: [SKPhysicsBody] = []
        for i in 1..<pts.count {
            let a = pts[i - 1], b = pts[i]
            let len = Geo.dist(a, b)
            guard len > 0.5 else { continue }
            let nx = -(b.y - a.y) / len * t / 2, ny = (b.x - a.x) / len * t / 2
            let quad = [CGPoint(x: a.x - nx, y: a.y - ny), CGPoint(x: b.x - nx, y: b.y - ny),
                        CGPoint(x: b.x + nx, y: b.y + ny), CGPoint(x: a.x + nx, y: a.y + ny)]
            if let pb = polyBody(quad) { parts.append(pb) }
            parts.append(SKPhysicsBody(circleOfRadius: t / 2, center: b))
        }
        let body = SKPhysicsBody(bodies: parts)
        body.isDynamic = false
        body.categoryBitMask = Cat.stand
        body.collisionBitMask = Cat.all
        body.contactTestBitMask = 0
        body.friction = 0.5
        body.restitution = 0.3
        node.physicsBody = body
        world.addChild(node)
        return node
    }

    /// Неподвижный меловой многоугольник (выпуклый) — брусок уровня.
    private func addStaticPolygon(_ poly: [CGPoint], seed: UInt64) -> SKSpriteNode {
        let (tex, anchor) = Chalk.shapeTexture(outline: poly, seed: seed)
        let node = SKSpriteNode(texture: tex)
        staticOutlines.append((node, poly))
        node.anchorPoint = anchor
        node.position = .zero
        node.zPosition = 3
        let body = polyBody(poly) ?? SKPhysicsBody(edgeLoopFrom: { let p = CGMutablePath(); p.addLines(between: poly); p.closeSubpath(); return p }())
        body.isDynamic = false
        body.categoryBitMask = Cat.stand
        body.collisionBitMask = Cat.all
        body.contactTestBitMask = 0
        body.friction = 0.5
        body.restitution = 0.3
        node.physicsBody = body
        world.addChild(node)
        return node
    }

    /// Следующий уровень после попадания (после последнего — снова первый).
    private func nextLevel() {
        if level >= levelCount {          // последний уровень пройден — на титульный экран
            Nav.showTitle(from: self)
            return
        }
        level += 1
        Progress.maxLevel = max(Progress.maxLevel, level)
        scoreLabel.run(.sequence([.scale(to: 1.6, duration: 0.15), .scale(to: 1, duration: 0.3)]))
        buildLevel(animated: true)   // сначала новое место корзины и препятствия
        resetLevel()                 // затем корзина и мячик на места
    }

    /// Неподвижное меловое препятствие произвольной формы.
    /// outline — контур в координатах сцены, parts — прямоугольники для физики.
    @discardableResult
    private func addStatic(outline: [CGPoint], parts: [CGRect], seed: UInt64) -> SKSpriteNode {
        let (tex, anchor) = Chalk.shapeTexture(outline: outline, seed: seed)
        let node = SKSpriteNode(texture: tex)
        node.anchorPoint = anchor
        node.position = .zero
        node.zPosition = 3
        let bodies = parts.map { SKPhysicsBody(rectangleOf: $0.size, center: CGPoint(x: $0.midX, y: $0.midY)) }
        let body = SKPhysicsBody(bodies: bodies)
        body.isDynamic = false
        body.categoryBitMask = Cat.stand
        body.collisionBitMask = Cat.all
        body.contactTestBitMask = 0
        body.friction = 0.5
        body.restitution = 0.3
        node.physicsBody = body
        world.addChild(node)
        return node
    }

    /// Неподвижный меловой брусок (препятствие уровня).
    private func addBlock(_ r: CGRect, seed: UInt64) {
        let outline = [CGPoint(x: -r.width / 2, y: -r.height / 2), CGPoint(x: r.width / 2, y: -r.height / 2),
                       CGPoint(x: r.width / 2, y: r.height / 2), CGPoint(x: -r.width / 2, y: r.height / 2)]
        let (tex, anchor) = Chalk.shapeTexture(outline: outline, seed: seed)
        let node = SKSpriteNode(texture: tex)
        node.anchorPoint = anchor
        node.position = CGPoint(x: r.midX, y: r.midY)
        node.zPosition = 3
        let body = SKPhysicsBody(rectangleOf: r.size)
        body.isDynamic = false
        body.categoryBitMask = Cat.stand
        body.collisionBitMask = Cat.all
        body.contactTestBitMask = 0
        body.friction = 0.5
        body.restitution = 0.3
        node.physicsBody = body
        world.addChild(node)
    }

    private func makeButton(_ icon: Chalk.Icon, x: CGFloat, y: CGFloat) -> SKSpriteNode {
        let b = SKSpriteNode(texture: Chalk.iconTexture(icon))
        b.position = CGPoint(x: x, y: y)
        hud.addChild(b)
        return b
    }

    private func makeBall() -> SKSpriteNode {
        let n = SKSpriteNode(texture: Chalk.ballTexture(radius: ballRadius))
        n.zPosition = 6
        let body = SKPhysicsBody(circleOfRadius: ballRadius)
        body.categoryBitMask = Cat.ball
        body.collisionBitMask = Cat.all
        body.contactTestBitMask = Cat.all
        body.restitution = 0.6
        body.friction = 0.3
        body.density = 1
        body.linearDamping = 0.05
        body.angularDamping = 0.2
        body.usesPreciseCollisionDetection = true
        body.isDynamic = false
        n.physicsBody = body
        return n
    }

    private func makeBasket() -> SKNode {
        let node = SKNode()
        node.position = basketStart
        let anchor = CGPoint(x: 0.5, y: Chalk.basketPad / (bh + 2 * Chalk.basketPad))

        let back = SKSpriteNode(texture: Chalk.basketTexture(w: bw, h: bh, bottom: bb, front: false))
        back.anchorPoint = anchor
        back.zPosition = 4
        node.addChild(back)

        let front = SKSpriteNode(texture: Chalk.basketTexture(w: bw, h: bh, bottom: bb, front: true))
        front.anchorPoint = anchor
        front.zPosition = 8
        node.addChild(front)

        // тело — три сплошные стенки, чтобы мяч не проходил сквозь бок или дно
        let left = [CGPoint(x: -bw / 2, y: bh), CGPoint(x: -bb / 2, y: 0),
                    CGPoint(x: -bb / 2 + bt, y: 0), CGPoint(x: -bw / 2 + bt, y: bh)]
        let right = left.map { CGPoint(x: -$0.x, y: $0.y) }
        let bottom = [CGPoint(x: -bb / 2, y: 0), CGPoint(x: bb / 2, y: 0),
                      CGPoint(x: bb / 2, y: bt), CGPoint(x: -bb / 2, y: bt)]
        let body = SKPhysicsBody(bodies: [left, right, bottom].compactMap { polyBody($0) })
        body.categoryBitMask = Cat.basket
        body.collisionBitMask = Cat.all
        body.contactTestBitMask = Cat.border | Cat.shape | Cat.stand
        body.density = 1.25          // вдвое легче, чтобы мяч и фигуры сбивали проще
        body.usesPreciseCollisionDetection = true   // тонкие стенки не должны проскакивать сквозь фигуры
        body.friction = 0.6
        body.restitution = 0.15
        body.angularDamping = 0.2
        node.physicsBody = body
        return node
    }

    /// SpriteKit может отказаться строить тело из слишком узкого многоугольника и вернуть nil.
    private func polyBody(_ pts: [CGPoint]) -> SKPhysicsBody? {
        var p = pts
        if Geo.signedArea(p) < 0 { p.reverse() }
        let path = CGMutablePath()
        path.addLines(between: p)
        path.closeSubpath()
        let body: SKPhysicsBody? = SKPhysicsBody(polygonFrom: path)
        return body
    }

    // MARK: - Мячик

    private func parkBall(animated: Bool = true) {
        ball.removeAllActions()
        ball.colorBlendFactor = 0        // после сгорания в лазере мячик снова красный
        laserPrevBall = nil
        if let b = ball.physicsBody {
            b.isDynamic = false
            b.velocity = .zero
            b.angularVelocity = 0
        }
        ball.position = ballStart
        ball.zRotation = 0
        phase = .parked
        prevBallLocal = nil
        prevBallPos = nil
        portalLock = nil
        enteredFromTop = false
        ballInBasket = false
        ballHitSomething = false
        insideTime = 0
        stillTime = 0
        ballGhost.removeAllActions()
        ballGhost.run(.fadeOut(withDuration: 0.15))
        if animated {
            ball.alpha = 0
            ball.setScale(0.6)
            ball.run(.group([.fadeIn(withDuration: 0.3), .scale(to: 1, duration: 0.3)]))
        } else {
            ball.alpha = 1
            ball.setScale(1)
        }
    }

    private func dropBall() {
        guard phase == .parked, let body = ball.physicsBody else { return }
        endDrag()                         // мячик пошёл — фигуру отпускаем
        phase = .flying
        stillTime = 0
        stillAnchor = ballStart
        flightTime = 0
        enteredFromTop = false
        ballInBasket = false
        ballHitSomething = false
        insideTime = 0
        prevBallLocal = nil
        prevBallPos = nil
        portalLock = nil
        body.isDynamic = true
        body.velocity = .zero
        body.angularVelocity = CGFloat.random(in: -1...1)
        ballGhost.removeAllActions()
        ballGhost.run(.fadeAlpha(to: 0.55, duration: 0.4))
    }

    private func finish(goal: Bool) {
        guard phase == .flying, goal else { return }
        phase = .done
        UINotificationFeedbackGenerator().notificationOccurred(.success)
        let top = basket.convert(CGPoint(x: 0, y: bh + 34), to: self)
        celebrate(at: top)
        // звёзды за число фигур; результат — в рекорды и в Game Center
        // в рекорды попадает только лучшая попытка: худший результат не затирает прежний
        let used = shapes.count      // фигуры на поле в момент попадания; стёртые не считаются
        if let test = editorTest {   // проверка из редактора: звёзды показываем, но не записываем
            showStars(Scores.stars(forShapes: used), shapes: used, record: false, best: nil,
                      at: CGPoint(x: min(max(top.x, 80), size.width - 80), y: min(top.y + 62, drawTop - 20)))
            run(.sequence([.wait(forDuration: 1.8), .run { [weak self] in
                guard let self else { return }
                Nav.showEditor(level: test.level, from: self)
            }]), withKey: "next")
            return
        }
        let previousBest = Scores.bestShapes(level: level)
        let isRecord = Scores.record(level: level, shapes: used)
        if isRecord { GameCenter.shared.submit(level: level, shapes: used) }
        showStars(Scores.stars(forShapes: used), shapes: used, record: isRecord, best: isRecord ? nil : previousBest,
                  at: CGPoint(x: min(max(top.x, 80), size.width - 80), y: min(top.y + 62, drawTop - 20)))
        run(.sequence([.wait(forDuration: 1.6), .run { [weak self] in self?.nextLevel() }]), withKey: "next")
    }

    // MARK: - Обучение на 1-м уровне

    private var tutorial: SKNode?

    /// Призрачный палец обводит мелом треугольник, фигура замыкается и осыпается,
    /// затем палец «нажимает» на мячик. Повторяется, пока игрок не коснётся экрана.
    private func startTutorial() {
        stopTutorial(animated: false)
        let root = SKNode()
        root.zPosition = 25
        fx.addChild(root)
        tutorial = root

        let W = size.width
        // треугольник-горка справа на полу — так и решается первый уровень
        let base = floorY + 4
        let tri = [CGPoint(x: W * 0.60, y: base), CGPoint(x: W * 0.93, y: base),
                   CGPoint(x: W * 0.93, y: base + 190), CGPoint(x: W * 0.60, y: base)]
        // точки пути с шагом ~4 pt
        var path: [CGPoint] = []
        for i in 1..<tri.count {
            let a = tri[i - 1], b = tri[i]
            let n = max(1, Int(Geo.dist(a, b) / 4))
            for k in 0..<n { let t = CGFloat(k) / CGFloat(n); path.append(CGPoint(x: a.x + (b.x - a.x) * t, y: a.y + (b.y - a.y) * t)) }
        }
        path.append(tri.last!)

        // цель — крупно, в три строки; размер букв подбирается под ширину экрана
        let goal = SKNode()
        goal.position = CGPoint(x: W / 2, y: drawTop - 30)
        goal.alpha = 0
        root.addChild(goal)
        let goalLines = [loc("Цель — забросить мячик в корзину"), loc("Для 3 звёзд используй"), loc("не более 2 фигур")]
        var goalFont: CGFloat = 30
        while goalFont > 18 && goalLines.contains(where: { Chalk.textTexture($0, fontSize: goalFont).size().width > W - 32 }) {
            goalFont -= 1
        }
        for (i, t) in goalLines.enumerated() {
            let line = SKSpriteNode(texture: Chalk.textTexture(t, fontSize: goalFont))
            line.position = CGPoint(x: 0, y: -CGFloat(i) * goalFont * 1.35 - (i >= 1 ? goalFont * 0.35 : 0))
            goal.addChild(line)
        }
                let caption = SKSpriteNode(texture: Chalk.textTexture(loc("Нарисуй фигуру"), fontSize: 22))
        caption.position = goal.position
        caption.alpha = 0
        root.addChild(caption)
        let caption2 = SKSpriteNode(texture: Chalk.textTexture(loc("Нажми на мячик"), fontSize: 22))
        caption2.position = caption.position
        caption2.alpha = 0
        root.addChild(caption2)

        let finger = SKNode()
        let ring = SKShapeNode(circleOfRadius: 16)
        ring.strokeColor = UIColor.white.withAlphaComponent(0.7)
        ring.lineWidth = 2
        ring.fillColor = UIColor.white.withAlphaComponent(0.12)
        finger.addChild(ring)
        finger.alpha = 0
        root.addChild(finger)

        let line = SKShapeNode()
        line.strokeColor = UIColor.white.withAlphaComponent(0.75)
        line.lineWidth = 4
        line.lineCap = .round
        line.lineJoin = .round
        root.addChild(line)

        let drawTime: TimeInterval = 2.4
        let count = path.count
        let drawAction = SKAction.customAction(withDuration: drawTime) { _, t in
            let k = max(1, min(count, Int(CGFloat(count) * t / CGFloat(drawTime)) + 1))
            let p = CGMutablePath()
            p.addLines(between: Array(path.prefix(k)))
            line.path = p
            finger.position = path[k - 1]
        }
        let ballPos = ballStart
        let cycle = SKAction.sequence([
            .run { line.path = nil; finger.position = path[0]; finger.setScale(1) },
            .run { goal.run(.fadeIn(withDuration: 0.3)) },
            .wait(forDuration: 4.5),
            .run { goal.run(.fadeOut(withDuration: 0.25)) },
            .wait(forDuration: 0.3),
            .group([.run { caption.run(.fadeIn(withDuration: 0.3)) }, .run { finger.run(.fadeIn(withDuration: 0.3)) }]),
            .wait(forDuration: 0.4),
            drawAction,
            .wait(forDuration: 0.4),                       // фигура нарисована и остаётся на экране
            .run { caption.run(.fadeOut(withDuration: 0.2)); caption2.run(.fadeIn(withDuration: 0.3)) },
            .run { finger.run(.move(to: ballPos, duration: 0.8)) },
            .wait(forDuration: 0.9),
            .run { finger.run(.sequence([.scale(to: 0.7, duration: 0.12), .scale(to: 1, duration: 0.15)])) },
            .wait(forDuration: 0.15),
            .run { [weak self] in                          // мячик падает на треугольник и скатывается по нему
                guard let self else { return }
                finger.run(.fadeOut(withDuration: 0.2))
                // наклонная сторона треугольника: от A (низ слева) к B (верх справа)
                let A = tri[0], B = tri[2]
                let bx = min(ballPos.x, B.x - 1)
                let slope = (B.y - A.y) / (B.x - A.x)
                let lineY = A.y + slope * (bx - A.x)
                let hitY = lineY + self.ballRadius * sqrt(1 + slope * slope)       // мячик касается стороны
                let len = Geo.dist(A, B)
                let down = CGVector(dx: (A.x - B.x) / len, dy: (A.y - B.y) / len)  // вниз по склону
                let up = CGVector(dx: -(B.y - A.y) / len, dy: (B.x - A.x) / len)   // от склона наружу
                let fallTime = TimeInterval(sqrt(max(ballPos.y - hitY, 1) / 900))
                let fall = SKAction.moveTo(y: hitY, duration: fallTime)
                fall.timingMode = .easeIn
                let hop = SKAction.moveBy(x: up.dx * 16 + down.dx * 22, y: up.dy * 16 + down.dy * 22, duration: 0.17)
                hop.timingMode = .easeOut
                let land = SKAction.moveBy(x: down.dx * 55 - up.dx * 16, y: down.dy * 55 - up.dy * 16, duration: 0.28)
                land.timingMode = .easeIn
                let roll = SKAction.moveBy(x: down.dx * 80, y: down.dy * 80, duration: 0.45)
                let contact = CGPoint(x: bx, y: lineY)
                self.ball.run(.sequence([
                    fall,
                    .run { [weak self] in self?.puff(at: contact, count: 7) },
                    hop, land,
                    .run { [weak self] in
                        guard let self else { return }
                        self.puff(at: CGPoint(x: self.ball.position.x - up.dx * self.ballRadius,
                                              y: self.ball.position.y - up.dy * self.ballRadius), count: 5)
                    },
                    .group([roll, .rotate(byAngle: .pi * 1.5, duration: 0.45)])
                ]), withKey: "tutorialFall")
            },
            .wait(forDuration: 1.75),
            .run { [weak self] in                          // всё на исходную: фигура осыпается, мячик возвращается
                guard let self else { return }
                caption2.run(.fadeOut(withDuration: 0.3))
                line.path = nil
                self.dissolve(points: Array(tri.dropLast()), closed: true)
                self.ball.run(.fadeOut(withDuration: 0.2))
            },
            .wait(forDuration: 0.3),
            .run { [weak self] in
                guard let self else { return }
                self.ball.position = self.ballStart
                self.ball.zRotation = 0
                self.ball.run(.fadeIn(withDuration: 0.3))
            },
            .wait(forDuration: 1.0),
        ])
        root.run(.sequence([.wait(forDuration: 0.6), .repeatForever(cycle)]))
    }

    private func stopTutorial(animated: Bool = true) {
        guard let t = tutorial else { return }
        tutorial = nil
        t.removeAllActions()
        if animated { t.run(.sequence([.fadeOut(withDuration: 0.25), .removeFromParent()])) } else { t.removeFromParent() }
        // мячик — на место (мог быть в падении)
        if ball != nil, ball.action(forKey: "tutorialFall") != nil || ball.position != ballStart || ball.alpha < 1 {
            ball.removeAllActions()
            ball.position = ballStart
            ball.zRotation = 0
            ball.run(.fadeIn(withDuration: 0.2))
        }
    }

    /// Значок кнопки осыпается по своим линиям; redraw — затем появляется снова.
    private func dissolveButton(_ b: SKSpriteNode, icon: Chalk.Icon, redraw: Bool) {
        guard b.alpha > 0.05 else { return }
        for st in Chalk.iconStrokes(icon) {
            dissolve(points: st.pts.map { CGPoint(x: $0.x + b.position.x, y: $0.y + b.position.y) }, closed: st.closed)
        }
        b.removeAllActions()
        b.alpha = 0
        if redraw {
            b.run(.sequence([.wait(forDuration: 0.45), .fadeIn(withDuration: 0.35)]))
        }
    }

    /// Выход на титульный экран: сначала осыпаются все меловые линии.
    private func exitToTitle() {
        guard !exiting else { return }
        endDrag()
        exiting = true
        var wait: TimeInterval = 0
        removeAction(forKey: "next")
        if lineTouch != nil { dissolveLine() }
        // нарисованные фигуры
        for s in shapes {
            wait = max(wait, dissolve(points: s.outline.map { s.node.convert($0, to: self) }, closed: true))
            s.node.physicsBody = nil
            s.node.run(.fadeOut(withDuration: 0.2))
        }
        // стойка и бруски уровня
        for o in staticOutlines where o.node.parent != nil {
            wait = max(wait, dissolve(points: o.outline.map { o.node.convert($0, to: self) }, closed: true))
            o.node.physicsBody = nil          // опоры больше нет — корзина падает
            o.node.run(.fadeOut(withDuration: 0.2))
        }
        // пол и боковые стенки
        let W = size.width, H = size.height
        wait = max(wait, dissolve(points: [CGPoint(x: 0, y: floorY), CGPoint(x: W, y: floorY)], closed: false))
        wait = max(wait, dissolve(points: [CGPoint(x: edgeInset, y: floorY), CGPoint(x: edgeInset, y: H)], closed: false))
        wait = max(wait, dissolve(points: [CGPoint(x: W - edgeInset, y: floorY), CGPoint(x: W - edgeInset, y: H)], closed: false))
        frameNode?.run(.fadeOut(withDuration: 0.2))
        world.enumerateChildNodes(withName: "border") { n, _ in n.physicsBody = nil }   // пол и стенки рассыпались
        // мячик и корзина падают вниз, за экран; исчезнут со сменой экрана
        ball.removeAllActions()
        ball.alpha = 1
        ball.physicsBody?.isDynamic = true
        ball.physicsBody?.collisionBitMask = 0
        basket.physicsBody?.collisionBitMask = 0
        basket.physicsBody?.angularVelocity = CGFloat.random(in: -1.5...1.5)
        ballGhost.run(.fadeOut(withDuration: 0.2))
        hud.run(.fadeOut(withDuration: 0.3))
        // переходим, только когда вся пыль осыпалась и мячик с корзиной улетели вниз
        run(.sequence([.wait(forDuration: max(wait, 1.2) + 0.1), .run { [weak self] in
            guard let self else { return }
            if let test = self.editorTest { Nav.showEditor(level: test.level, from: self) } else { Nav.showTitle(from: self) }
        }]))
    }

    /// Вернуть мячик на старт (касание силуэта).
    private func respawnBall() {
        guard phase != .parked else { return }
        let c = ball.position
        let ring = (0..<24).map { i -> CGPoint in
            let a = CGFloat(i) / 24 * 2 * .pi
            return CGPoint(x: c.x + cos(a) * ballRadius, y: c.y + sin(a) * ballRadius)
        }
        dissolve(points: ring, closed: true)
        parkBall()
    }

    // MARK: - Кадр

    override func update(_ currentTime: TimeInterval) {
        let dt = lastTime == 0 ? 1.0 / 60 : min(currentTime - lastTime, 0.1)
        lastTime = currentTime
        frameDt = dt
        driveMovingParts(dt: CGFloat(dt))
        driveDrag()
        applyFans(dt: CGFloat(dt))
        guard phase == .flying, let body = ball.physicsBody else { return }
        flightTime += dt
        // Мячик остановился не в корзине → через 2 секунды возвращается на старт (как нажатие на кружок).
        // «Остановился» = за 2 секунды сместился меньше чем на 25 точек: так ловится и покачивание,
        // и медленное перекатывание (в Box2D мяч на ровном полу почти не теряет скорость качения).
        _ = body
        if ballInBasket {
            stillTime = 0
            stillAnchor = ball.position
        } else if Geo.dist(ball.position, stillAnchor) > 25 {
            stillAnchor = ball.position
            stillTime = 0
        } else {
            stillTime += dt
        }
        if stillTime > 2 || (flightTime > 20 && !ballInBasket) { respawnBall() }
    }

    override func didSimulatePhysics() {
        applyConveyors()
        applyBounces()
        applyInteractive()
        applyPlasticine()
        updateLasers()
        guard phase == .flying else { return }
        checkTeleport()
        if checkBlackHoles() { return }
        if checkLasers() { return }
        checkGoal()
    }

    /// Мяч должен войти через горловину сверху (в системе координат корзины — она может быть наклонена)
    /// и остаться внутри: попадание засчитывается, когда он пробыл в корзине 1 секунду и успокоился.
    /// Влетел и выскочил — не считается.
    private func checkGoal() {
        let p = basket.convert(ball.position, from: world)
        defer { prevBallLocal = p }

        if let prev = prevBallLocal, prev.y >= bh, p.y < bh {
            let t = (prev.y - bh) / max(prev.y - p.y, 0.0001)
            let xCross = prev.x + (p.x - prev.x) * t
            if abs(xCross) < bw / 2 - bt { enteredFromTop = true }
        }
        if p.y > bh + ballRadius * 3 || abs(p.x) > bw { enteredFromTop = false }

        let half = bb / 2 + (bw - bb) / 2 * max(0, min(1, p.y / bh))
        ballInBasket = enteredFromTop && p.y > 0 && p.y < bh - ballRadius * 0.5 && abs(p.x) < half - bt * 0.5
        if ballInBasket, let bv = ball.physicsBody?.velocity, let kv = basket.physicsBody?.velocity,
           hypot(bv.dx - kv.dx, bv.dy - kv.dy) < 40 {
            insideTime += frameDt
            if insideTime >= 1.0 { finish(goal: true) }
        } else if !ballInBasket {
            insideTime = 0
        }
    }

    // MARK: - Касания

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard !exiting, lineTouch == nil, dragTouch == nil, ball != nil, let t = touches.first else { return }
        let p = t.location(in: self)
        if tutorial != nil {           // любое касание завершает обучение; само касание ничего больше не делает
            stopTutorial()
            return
        }

        if phase == .parked && Geo.dist(p, ball.position) < ballRadius + 16 {
            dropBall(); return
        }
        if phase != .parked && Geo.dist(p, ballStart) < ballRadius + 16 {
            respawnBall(); return
        }
        if phase == .flying && ballHitSomething && Geo.dist(p, ball.position) < ballRadius + 18 {
            respawnBall(); return       // нажали на мячик, который уже упал и ударился, — назад на старт
        }
        if !shapes.isEmpty && near(p, undoButton) { undoShape(); return }
        if near(p, resetButton) {
            dissolveButton(resetButton, icon: .restart, redraw: true)
            resetLevel(); return
        }
        if near(p, homeButton) { exitToTitle(); return }

        // палец на нарисованной фигуре — тащим её, но только пока мячик стоит на старте
        if let node = shapeNode(at: p) {
            if phase == .parked {
                startDrag(node, touch: t, at: p)
            } else {
                // мячик в движении — двигать нельзя: облачко мела и короткий «стук»
                puff(at: p, count: 6)
                UIImpactFeedbackGenerator(style: .rigid).impactOccurred(intensity: 0.6)
            }
            return
        }

        guard p.y > floorY + 2, p.y < drawTop, isFree(p) else {
            puff(at: p, count: 6)
            return
        }

        lineTouch = t
        linePoints = [p]
        lineLength = 0
        let n = SKShapeNode()
        n.strokeColor = UIColor.white.withAlphaComponent(0.8)
        n.lineWidth = 4
        n.lineCap = .round
        n.lineJoin = .round
        n.isAntialiased = true
        fx.addChild(n)
        lineNode = n

        let mark = SKShapeNode(circleOfRadius: 6)
        mark.strokeColor = UIColor.white.withAlphaComponent(0.4)
        mark.lineWidth = 1.5
        mark.position = p
        fx.addChild(mark)
        startMark = mark
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
        if let d = dragTouch, touches.contains(d) { dragTarget = d.location(in: self); return }
        guard let t = lineTouch, touches.contains(t), let last = linePoints.last else { return }
        var p = t.location(in: self)
        p.x = min(max(p.x, edgeInset + 2), size.width - edgeInset - 2)
        p.y = min(max(p.y, floorY + 2), drawTop)
        guard Geo.dist(p, last) >= 3 else { return }

        // рисовать можно только по свободному месту
        if !isFree(from: last, to: p) {
            dissolveLine()
            return
        }
        linePoints.append(p)
        lineLength += Geo.dist(p, last)
        let path = CGMutablePath()
        path.addLines(between: linePoints)
        lineNode?.path = path

        // подсказка: линия почти замкнулась
        if let first = linePoints.first, let mark = startMark {
            let closing = lineLength > 90 && Geo.dist(first, p) < closeDistance
            mark.strokeColor = UIColor.white.withAlphaComponent(closing ? 0.95 : 0.4)
            mark.setScale(closing ? 1.6 : 1)
        }
        updatePreview(at: p)
    }

    /// Пока линия близка к замыканию — показываем пунктиром, какая ровная фигура получится.
    private func updatePreview(at p: CGPoint) {
        guard let first = linePoints.first, lineLength > 120,
              Geo.dist(first, p) < max(closeDistance * 2.5, 70) else { clearPreview(); return }
        previewTick += 1
        let now = CACurrentMediaTime()
        guard previewNode == nil || now - previewAt > 0.08 else { return }   // пересчёт не чаще ~12 раз в секунду
        previewAt = now
        guard let r = idealShape(linePoints) else { clearPreview(); return }
        let path = CGMutablePath()
        path.addLines(between: r.outline)
        path.closeSubpath()
        let node = previewNode ?? {
            let n = SKShapeNode()
            n.strokeColor = .white
            n.lineWidth = 3
            n.lineCap = .round
            n.lineJoin = .round
            n.zPosition = 1
            fx.addChild(n)
            previewNode = n
            return n
        }()
        node.path = path.copy(dashingWithPhase: 0, lengths: [9, 7])
        node.alpha = 0.8      // превью видно — при отпускании пальца получится именно эта фигура
    }

    private func clearPreview() {
        previewNode?.removeFromParent()
        previewNode = nil
        previewTick = 0
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        if let d = dragTouch, touches.contains(d) { endDrag(); return }
        guard let t = lineTouch, touches.contains(t) else { return }
        lineTouch = nil
        finishLine()
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
        if let d = dragTouch, touches.contains(d) { endDrag(); return }
        guard let t = lineTouch, touches.contains(t) else { return }
        dissolveLine()
    }

    // MARK: - Перетаскивание фигур

    /// Нарисованная фигура под пальцем (или вплотную к её краю — чтобы тонкую можно было взять).
    private func shapeNode(at p: CGPoint) -> SKSpriteNode? {
        for s in shapes.reversed() where s.node.parent != nil {
            let local = s.node.convert(p, from: self)
            if Geo.pointInPolygon(local, s.outline) { return s.node }
            // рядом с краем — только вплотную (иначе линия, начатая около фигуры, хватала бы её)
            for i in s.outline.indices where Geo.segmentDistance(local, s.outline[i], s.outline[(i + 1) % s.outline.count]) < 5 {
                return s.node
            }
        }
        return nil
    }

    private func startDrag(_ node: SKSpriteNode, touch: UITouch, at p: CGPoint) {
        dragTouch = touch
        dragNode = node
        dragGrab = node.convert(p, from: self)
        dragTarget = p
        node.physicsBody?.affectedByGravity = false
        node.physicsBody?.angularDamping = 8          // при перетаскивании фигура почти не крутится
        node.run(.scale(to: 1.04, duration: 0.08), withKey: "lift")
        lightHaptic.impactOccurred(intensity: 0.5)
    }

    private func endDrag() {
        if let node = dragNode, let body = node.physicsBody {
            body.affectedByGravity = true
            body.angularDamping = 0.3
            body.velocity = CGVector(dx: body.velocity.dx * 0.3, dy: body.velocity.dy * 0.3)   // не «швыряем»
            body.angularVelocity = 0
            node.run(.scale(to: 1, duration: 0.08), withKey: "lift")
        }
        dragTouch = nil
        dragNode = nil
    }

    /// Каждый кадр тянем фигуру к пальцу скоростью: бруски, стенки, пол и корзина её останавливают.
    private func driveDrag() {
        guard let node = dragNode else { return }
        // палец уже отпустили, а событие потерялось (бывает, например, в симуляторе) — отпускаем фигуру
        if let t = dragTouch, t.phase == .ended || t.phase == .cancelled { endDrag(); return }
        guard node.parent != nil, let body = node.physicsBody else { dragTouch = nil; dragNode = nil; return }
        var target = dragTarget
        target.x = min(max(target.x, edgeInset + 2), size.width - edgeInset - 2)
        target.y = min(max(target.y, floorY + 2), drawTop)
        let grab = node.convert(dragGrab, to: self)
        var v = CGVector(dx: (target.x - grab.x) * 20, dy: (target.y - grab.y) * 20)
        let speed = hypot(v.dx, v.dy), maxSpeed: CGFloat = 900
        if speed > maxSpeed { v = CGVector(dx: v.dx / speed * maxSpeed, dy: v.dy / speed * maxSpeed) }
        // путь за кадр: если краем фигуры упрёмся в корзину, брусок, стойку или стенку — останавливаемся вплотную
        let dt = CGFloat(frameDt)
        let k = sweepFraction(node, body: body, move: CGVector(dx: v.dx * dt, dy: v.dy * dt))
        var out = CGVector(dx: v.dx * k, dy: v.dy * k)
        if k < 0.999 {
            // упёрлись — пробуем скользить вдоль поверхности: только по горизонтали или только по вертикали
            let kx = sweepFraction(node, body: body, move: CGVector(dx: v.dx * dt, dy: 0))
            let ky = sweepFraction(node, body: body, move: CGVector(dx: 0, dy: v.dy * dt))
            let cands = [out, CGVector(dx: v.dx * kx, dy: 0), CGVector(dx: 0, dy: v.dy * ky)]
            out = cands.max(by: { hypot($0.dx, $0.dy) < hypot($1.dx, $1.dy) }) ?? out
        }
        body.velocity = out
        body.angularVelocity *= 0.5
    }

    /// Какую долю сдвига фигура может пройти, не вдавившись в твёрдое (0…1).
    /// Лучи пускаются из точек по всему контуру фигуры в сторону движения.
    private func sweepFraction(_ node: SKSpriteNode, body: SKPhysicsBody, move: CGVector) -> CGFloat {
        let len = hypot(move.dx, move.dy)
        guard len > 0.01, let outline = shapes.first(where: { $0.node === node })?.outline else { return 1 }
        let margin: CGFloat = 1.5
        let dir = CGVector(dx: move.dx / len, dy: move.dy / len)
        let solid = Cat.basket | Cat.stand | Cat.border
        var best: CGFloat = 1
        for i in outline.indices {
            let a = outline[i], b = outline[(i + 1) % outline.count]
            let steps = max(1, Int(Geo.dist(a, b) / 8))
            for s in 0..<steps {
                let t = CGFloat(s) / CGFloat(steps)
                let q = node.convert(CGPoint(x: a.x + (b.x - a.x) * t, y: a.y + (b.y - a.y) * t), to: self)
                let end = CGPoint(x: q.x + dir.dx * (len + margin), y: q.y + dir.dy * (len + margin))
                physicsWorld.enumerateBodies(alongRayStart: q, end: end) { other, hit, _, _ in
                    guard other !== body, other.categoryBitMask & solid != 0 else { return }
                    let d = max(0, Geo.dist(q, hit) - margin)
                    best = min(best, d / len)
                }
                if best <= 0 { return 0 }
            }
        }
        return best
    }

    private var closeDistance: CGFloat { max(28, lineLength * 0.1) }

    private func near(_ p: CGPoint, _ node: SKNode) -> Bool { Geo.dist(p, node.position) < 28 }

    // MARK: - Свободное место

    private func isFree(_ p: CGPoint) -> Bool {
        if nearPortal(p) { return false }
        var free = true
        physicsWorld.enumerateBodies(at: p) { body, stop in
            if body.categoryBitMask & Cat.solid != 0 { free = false; stop.pointee = true }
        }
        return free
    }

    private func isFree(from a: CGPoint, to b: CGPoint) -> Bool {
        guard isFree(b) else { return false }
        guard Geo.dist(a, b) > 0.5 else { return true }
        var free = true
        physicsWorld.enumerateBodies(alongRayStart: a, end: b) { body, _, _, stop in
            if body.categoryBitMask & Cat.solid != 0 { free = false; stop.pointee = true }
        }
        return free
    }

    // MARK: - Превращение линии в предмет

    private func finishLine() {
        let pts = linePoints
        // превью уже показано — фигура рисуется, даже если линия не замкнута до конца
        let hadPreview = previewNode != nil
        guard pts.count >= 8, lineLength > 90,
              let first = pts.first, let last = pts.last,
              hadPreview || Geo.dist(first, last) < closeDistance else {
            dissolveLine(); return
        }

        var eps: CGFloat = 2.5
        var poly = Geo.simplifyClosed(pts, eps: eps)
        while poly.count > 40 { eps *= 1.5; poly = Geo.simplifyClosed(pts, eps: eps) }
        if Geo.signedArea(poly) < 0 { poly.reverse() }
        guard poly.count >= 3, Geo.signedArea(poly) > 500 else { dissolveLine(); return }

        // рисунок всегда становится ровной фигурой того же размера: круг, прямоугольник, треугольник…
        // или многоугольник из прямых и дуг. Если ровная фигура заденет препятствие — не рисуем.
        clearPreview()
        guard let r = idealShape(pts) else { dissolveLine(); return }
        let snapped: ShapeRecognizer.Result? = r
        poly = r.outline

        // внутрь фигуры не должны попасть мяч, корзина или другие предметы
        var centers = shapes.map { $0.node.position }
        centers.append(ball.position)
        centers.append(basket.convert(CGPoint(x: 0, y: bh / 2), to: world))
        for pr in portals { centers.append(pr.a); centers.append(pr.b) }
        if centers.contains(where: { Geo.pointInPolygon($0, poly) }) { dissolveLine(); return }

        let c = Geo.centroid(poly)
        let local = poly.map { CGPoint(x: $0.x - c.x, y: $0.y - c.y) }
        guard let body = makeShapeBody(local, fanFromCenter: snapped?.isRound ?? false,
                                       capsule: snapped?.kind == .capsule) else { dissolveLine(); return }

        let drawn = snapped != nil ? local
            : Geo.chaikin(Geo.simplifyClosed(pts, eps: 1.0), iterations: 1).map { CGPoint(x: $0.x - c.x, y: $0.y - c.y) }
        if snapped != nil {          // набросок осыпается, на его месте — ровная фигура
            dissolve(points: Geo.simplifyClosed(pts, eps: 1.5), closed: true)
        }
        let (tex, anchor) = Chalk.shapeTexture(outline: drawn, seed: shapeSeed)
        shapeSeed += 1

        let node = SKSpriteNode(texture: tex)
        node.anchorPoint = anchor
        node.position = c
        node.zPosition = 5
        node.physicsBody = body
        world.addChild(node)
        shapes.append(DrawnShape(node: node, outline: drawn))

        lineNode?.run(.sequence([.fadeOut(withDuration: 0.15), .removeFromParent()]))
        lineNode = nil
        startMark?.removeFromParent()
        startMark = nil
        linePoints = []
        lightHaptic.impactOccurred(intensity: 0.6)
        if shapes.count == 1 {          // появилась первая фигура — рисуем «назад»
            undoButton.removeAllActions()
            undoButton.run(.fadeIn(withDuration: 0.3))
        }
    }

    /// Склейка соседних выпуклых кусков (общая сторона) в выпуклые куски до 8 вершин — так у тонких
    /// фигур не остаётся узких треугольников, с которыми физика ведёт себя непредсказуемо.
    private func mergeConvex(_ input: [[CGPoint]]) -> [[CGPoint]] {
        func ccw(_ p: [CGPoint]) -> [CGPoint] { Geo.signedArea(p) < 0 ? p.reversed() : p }
        func same(_ a: CGPoint, _ b: CGPoint) -> Bool { abs(a.x - b.x) < 0.01 && abs(a.y - b.y) < 0.01 }
        func convex(_ p: [CGPoint]) -> Bool {
            for i in p.indices {
                let a = p[i], b = p[(i + 1) % p.count], c = p[(i + 2) % p.count]
                if (b.x - a.x) * (c.y - b.y) - (b.y - a.y) * (c.x - b.x) < -1e-6 { return false }
            }
            return true
        }
        func merge(_ a: [CGPoint], _ b: [CGPoint]) -> [CGPoint]? {
            for i in a.indices {
                let a0 = a[i], a1 = a[(i + 1) % a.count]
                for j in b.indices where same(b[j], a1) && same(b[(j + 1) % b.count], a0) {
                    // a: от a1 по кругу до a0; затем b: вершины после a0 до перед a1
                    var out: [CGPoint] = []
                    var k = (i + 1) % a.count
                    for _ in 0..<a.count { out.append(a[k]); k = (k + 1) % a.count }      // a1 … a0
                    var m = (j + 2) % b.count
                    for _ in 0..<(b.count - 2) { out.append(b[m]); m = (m + 1) % b.count }
                    return out.count <= 8 && convex(out) ? out : nil
                }
            }
            return nil
        }
        var polys = input.map(ccw)
        var changed = true
        while changed {
            changed = false
            search: for i in polys.indices {
                for j in polys.indices where j > i {
                    if let m = merge(polys[i], polys[j]) {
                        polys[i] = m
                        polys.remove(at: j)
                        changed = true
                        break search
                    }
                }
            }
        }
        return polys
    }

    /// Тело капсулы: прямоугольник посередине и круги на концах (точная форма, катится ровно).
    private func capsuleBody(_ p: [CGPoint]) -> SKPhysicsBody? {
        guard p.count >= 4 else { return nil }
        // концы — самая дальняя пара точек
        var ia = 0, ib = 0, best: CGFloat = 0
        for i in p.indices { for j in (i + 1)..<p.count where Geo.dist(p[i], p[j]) > best { best = Geo.dist(p[i], p[j]); ia = i; ib = j } }
        let A = p[ia], B = p[ib], L = best
        guard L > 4 else { return nil }
        let d = CGVector(dx: (B.x - A.x) / L, dy: (B.y - A.y) / L)
        let w = p.map { Geo.segmentDistance($0, A, B) }.max() ?? 0      // полуширина
        guard w > 1.5, L > 2 * w + 1 else { return nil }
        let ca = CGPoint(x: A.x + d.dx * w, y: A.y + d.dy * w), cb = CGPoint(x: B.x - d.dx * w, y: B.y - d.dy * w)
        let nx = -d.dy * w, ny = d.dx * w
        let quad = [CGPoint(x: ca.x - nx, y: ca.y - ny), CGPoint(x: cb.x - nx, y: cb.y - ny),
                    CGPoint(x: cb.x + nx, y: cb.y + ny), CGPoint(x: ca.x + nx, y: ca.y + ny)]
        guard let mid = polyBody(quad) else { return nil }
        return SKPhysicsBody(bodies: [mid, SKPhysicsBody(circleOfRadius: w, center: ca), SKPhysicsBody(circleOfRadius: w, center: cb)])
    }

    /// Выпуклый многоугольник — на полосы поперёк самой длинной оси (каждая полоса — выпуклый четырёхугольник).
    private func convexStrips(_ p: [CGPoint]) -> [[CGPoint]] {
        let n = p.count
        guard n >= 4 else { return [p] }
        let c = Geo.centroid(p)
        let i0 = p.indices.max(by: { Geo.dist(p[$0], c) < Geo.dist(p[$1], c) }) ?? 0
        let i1 = p.indices.max(by: { Geo.dist(p[$0], p[i0]) < Geo.dist(p[$1], p[i0]) }) ?? 0
        guard i0 != i1 else { return [p] }
        var left: [CGPoint] = [], right: [CGPoint] = []
        var k = i0
        while true { left.append(p[k]); if k == i1 { break }; k = (k + 1) % n }
        k = i0
        while true { right.append(p[k]); if k == i1 { break }; k = (k - 1 + n) % n }
        let m = max(left.count, right.count, 2)
        func pick(_ a: [CGPoint], _ j: Int) -> CGPoint { a[Int((CGFloat(j) * CGFloat(a.count - 1) / CGFloat(m - 1)).rounded())] }
        var strips: [[CGPoint]] = []
        for j in 0..<(m - 1) {
            var q = [pick(left, j), pick(left, j + 1), pick(right, j + 1), pick(right, j)]
            var clean: [CGPoint] = []
            for pt in q where !clean.contains(where: { Geo.dist($0, pt) < 0.5 }) { clean.append(pt) }
            q = clean
            if q.count >= 3 { strips.append(q) }
        }
        return strips
    }

    /// Ровная фигура для линии — та же, что в превью: внутри линии, на свободном месте,
    /// не накрывает мячик, корзину, другие фигуры и порталы. nil — фигура не получится.
    private func idealShape(_ pts: [CGPoint]) -> ShapeRecognizer.Result? {
        guard let loop = closableLoop(pts), let r0 = ShapeRecognizer.recognize(loop) else { return nil }
        // у пола, стенок и верхней панели фигура могла выступить на пару точек — сдвигаем внутрь поля
        let xs = r0.outline.map(\.x), ys = r0.outline.map(\.y)
        guard let minX = xs.min(), let maxX = xs.max(), let minY = ys.min(), let maxY = ys.max() else { return nil }
        var dx: CGFloat = 0, dy: CGFloat = 0
        if minX < edgeInset + 2 { dx = edgeInset + 2 - minX } else if maxX > size.width - edgeInset - 2 { dx = size.width - edgeInset - 2 - maxX }
        if minY < floorY + 1 { dy = floorY + 1 - minY } else if maxY > drawTop + 6 { dy = drawTop + 6 - maxY }
        guard abs(dx) <= 6, abs(dy) <= 6 else { return nil }
        let moved = r0.outline.map { CGPoint(x: $0.x + dx, y: $0.y + dy) }
        // краем задевает препятствие — чуть уменьшаем вокруг центра (до 18 %), а не отказываемся
        let mc = Geo.centroid(moved)
        var fitted: [CGPoint]?
        for k in [1.0, 0.97, 0.94, 0.9, 0.86, 0.82] as [CGFloat] {
            let o = moved.map { CGPoint(x: mc.x + ($0.x - mc.x) * k, y: mc.y + ($0.y - mc.y) * k) }
            if fitsField(o) && isFree(mc) { fitted = o; break }
        }
        guard let outline = fitted else { return nil }
        let r = ShapeRecognizer.Result(kind: r0.kind, outline: outline)
        var centers = shapes.map { $0.node.position }
        centers.append(ball.position)
        centers.append(basket.convert(CGPoint(x: 0, y: bh / 2), to: world))
        for pr in portals { centers.append(pr.a); centers.append(pr.b) }
        for h in blackHoles { centers.append(h.center) }
        if centers.contains(where: { Geo.pointInPolygon($0, r.outline) }) { return nil }
        // фигура не должна перекрывать корзину и предметы даже краем (иначе физика её вытолкнет)
        let c = Geo.centroid(r.outline)
        for p in r.outline + [c] where !isFree(p) { return nil }
        return r
    }

    /// Линия замыкается прямой от конца к началу. Если эта прямая проходит через препятствие
    /// (обвели брусок вокруг), понемногу подрезаем начало и конец линии, пока замыкание не станет свободным.
    private func closableLoop(_ pts: [CGPoint]) -> [CGPoint]? {
        let n = pts.count
        guard n >= 8, let first = pts.first, let last = pts.last else { return nil }
        if isFree(from: last, to: first) { return pts }
        let maxTrim = n / 4
        var checks = 0
        for cost in 1...max(1, 2 * maxTrim) {
            for i in 0...min(cost, maxTrim) {
                let cut = cost - i
                guard cut <= maxTrim else { continue }
                let j = n - 1 - cut
                checks += 1
                if checks > 1500 { return nil }
                if j - i >= 8 && isFree(from: pts[j], to: pts[i]) { return Array(pts[i...j]) }
            }
        }
        return nil
    }

    /// Ровная фигура не должна залезать на препятствия, за стенки, под пол и в верхнюю панель.
    private func fitsField(_ outline: [CGPoint]) -> Bool {
        for p in outline where p.x < edgeInset + 2 || p.x > size.width - edgeInset - 2 || p.y < floorY + 1 || p.y > drawTop + 6 {
            return false
        }
        for i in outline.indices where !isFree(from: outline[i], to: outline[(i + 1) % outline.count]) {
            return false
        }
        return true
    }

    private func makeShapeBody(_ local: [CGPoint], fanFromCenter: Bool = false, capsule: Bool = false) -> SKPhysicsBody? {
        let ds = local.map { hypot($0.x, $0.y) }
        let mean = ds.reduce(0, +) / CGFloat(ds.count)
        let sd = sqrt(ds.map { ($0 - mean) * ($0 - mean) }.reduce(0, +) / CGFloat(ds.count))

        let body: SKPhysicsBody
        if local.count >= 7 && mean > 0 && sd / mean < 0.1 {
            body = SKPhysicsBody(circleOfRadius: mean)          // круг — катится
        } else if capsule, let cap = capsuleBody(local) {
            body = cap                                           // палка с круглыми концами: прямоугольник + 2 круга
        } else if fanFromCenter {
            // овал, полукруг: выпуклые — широкими полосами поперёк фигуры (узкие «щепки» от центра
            // у вытянутых фигур делают физику непредсказуемой)
            let parts = convexStrips(local).compactMap { q -> SKPhysicsBody? in
                abs(Geo.signedArea(q)) > 2 ? polyBody(q) : nil
            }
            guard !parts.isEmpty else { return nil }
            body = SKPhysicsBody(bodies: parts)
        } else {
            // треугольники → склеиваем соседние в выпуклые куски (до 8 вершин): без узких «щепок»
            var tris: [[CGPoint]]? = nil
            if Geo.isSimple(local) { tris = Geo.triangulate(local) }
            var pieces = mergeConvex(tris ?? [])
            let total = abs(Geo.signedArea(local))
            var parts = pieces.filter { abs(Geo.signedArea($0)) > 1 }.compactMap { polyBody($0) }
            let covered = pieces.filter { abs(Geo.signedArea($0)) > 1 }.reduce(CGFloat(0)) { $0 + abs(Geo.signedArea($1)) }
            if parts.isEmpty || covered < total * 0.8 {
                // запасной вариант — полосы по выпуклой оболочке фигуры (тело того же размера, что и рисунок)
                pieces = convexStrips(Geo.convexHull(local))
                parts = pieces.filter { abs(Geo.signedArea($0)) > 1 }.compactMap { polyBody($0) }
            }
            guard !parts.isEmpty else { return nil }
            body = parts.count == 1 ? parts[0] : SKPhysicsBody(bodies: parts)
        }
        body.categoryBitMask = Cat.shape
        body.usesPreciseCollisionDetection = true
        body.collisionBitMask = Cat.all
        body.contactTestBitMask = Cat.border | Cat.shape | Cat.stand | Cat.basket
        body.density = 1
        body.friction = 0.5
        body.restitution = 0.2
        body.angularDamping = 0.3
        return body
    }

    // MARK: - Отмена и сброс

    private func undoShape() {
        if dragNode === shapes.last?.node { endDrag() }
        guard let s = shapes.popLast() else { return }
        // значок рассыпается; если фигуры ещё остались — рисуется заново
        dissolveButton(undoButton, icon: .eraser, redraw: !shapes.isEmpty)
        dissolve(points: s.outline.map { s.node.convert($0, to: self) }, closed: true)
        s.node.run(.sequence([.fadeOut(withDuration: 0.2), .removeFromParent()]))
    }

    private func resetLevel() {
        endDrag()
        if !shapes.isEmpty { dissolveButton(undoButton, icon: .eraser, redraw: false) }   // фигур не будет — «назад» осыпается
        for s in shapes {
            dissolve(points: s.outline.map { s.node.convert($0, to: self) }, closed: true)
            s.node.physicsBody = nil
            s.node.run(.sequence([.fadeOut(withDuration: 0.2), .removeFromParent()]))
        }
        shapes.removeAll()
        restoreInteractiveIfNeeded()
        if let m = carrierMover {   // корзина ставится на полку там, где та сейчас
            let p = moverPosition(m, t: levelTime)
            basketStart = CGPoint(x: p.x, y: p.y + moverThickness / 2 + 0.5)
        }
        basket.removeFromParent()
        basket = makeBasket()
        basket.alpha = 0
        world.addChild(basket)
        basket.run(.fadeIn(withDuration: 0.3))
        parkBall()
    }

    // MARK: - Эффекты

    private func dissolveLine() {
        clearPreview()
        let pts = linePoints
        lineTouch = nil
        linePoints = []
        if let n = lineNode {
            n.run(.sequence([.fadeOut(withDuration: 0.25), .removeFromParent()]))
        }
        lineNode = nil
        startMark?.run(.sequence([.fadeOut(withDuration: 0.2), .removeFromParent()]))
        startMark = nil
        dissolve(points: pts, closed: false)
    }

    /// Линия осыпается меловой пылью.
    /// Возвращает время, за которое пыль полностью исчезнет.
    @discardableResult
    private func dissolve(points: [CGPoint], closed: Bool) -> TimeInterval {
        guard points.count >= 2 else { return 0 }
        let seq = closed ? points + [points[0]] : points
        var total: CGFloat = 0
        for i in 1..<seq.count { total += Geo.dist(seq[i - 1], seq[i]) }
        let step = max(4, total / 220)

        var samples: [CGPoint] = []
        var carry: CGFloat = 0
        for i in 1..<seq.count {
            let a = seq[i - 1], b = seq[i]
            let len = Geo.dist(a, b)
            var d = carry
            while d < len {
                let t = d / len
                samples.append(CGPoint(x: a.x + (b.x - a.x) * t, y: a.y + (b.y - a.y) * t))
                d += step
            }
            carry = d - len
        }

        var end: TimeInterval = 0
        for (i, p) in samples.enumerated() {
            let dot = SKSpriteNode(texture: dotTexture)
            dot.setScale(CGFloat.random(in: 0.45...1.0))
            dot.position = CGPoint(x: p.x + .random(in: -1.5...1.5), y: p.y + .random(in: -1.5...1.5))
            dot.alpha = .random(in: 0.5...0.9)
            fx.addChild(dot)
            let dur = Double.random(in: 0.7...1.4)
            let move = SKAction.moveBy(x: .random(in: -10...10), y: .random(in: -28 ... -6), duration: dur)
            move.timingMode = .easeOut
            let delay = Double(i) * 0.004
            end = max(end, delay + dur)
            dot.run(.sequence([
                .wait(forDuration: delay),
                .group([move, .fadeOut(withDuration: dur), .scale(to: 0.15, duration: dur)]),
                .removeFromParent()
            ]))
        }
        return end
    }

    private func puff(at p: CGPoint, count: Int) {
        for _ in 0..<count {
            let dot = SKSpriteNode(texture: dotTexture)
            dot.setScale(.random(in: 0.3...0.7))
            dot.position = p
            dot.alpha = 0.7
            fx.addChild(dot)
            let a = CGFloat.random(in: 0...(2 * .pi)), r = CGFloat.random(in: 6...16)
            let dur = Double.random(in: 0.35...0.6)
            let move = SKAction.moveBy(x: cos(a) * r, y: sin(a) * r, duration: dur)
            move.timingMode = .easeOut
            dot.run(.sequence([.group([move, .fadeOut(withDuration: dur)]), .removeFromParent()]))
        }
    }

    private func showMark(_ icon: Chalk.Icon, at p: CGPoint) {
        let m = SKSpriteNode(texture: Chalk.iconTexture(icon, size: 56))
        m.position = p
        m.setScale(0.5)
        m.alpha = 0
        fx.addChild(m)
        m.run(.sequence([
            .group([.fadeIn(withDuration: 0.15), .scale(to: 1, duration: 0.2)]),
            .wait(forDuration: 0.7),
            .group([.fadeOut(withDuration: 0.4), .moveBy(x: 0, y: 14, duration: 0.4)]),
            .removeFromParent()
        ]))
    }

    /// Звёзды над корзиной после попадания: появляются по одной.
    private func showStars(_ earned: Int, shapes: Int, record: Bool, best: Int?, at p: CGPoint) {
        let root = SKNode()
        root.position = p
        fx.addChild(root)
        let spacing: CGFloat = 40
        for i in 0..<Scores.maxStars {
            let st = SKSpriteNode(texture: Chalk.starTexture(radius: 16, filled: i < earned, seed: UInt64(900 + i)))
            st.position = CGPoint(x: (CGFloat(i) - 1) * spacing, y: i == 1 ? 8 : 0)
            st.setScale(0.2)
            st.alpha = 0
            root.addChild(st)
            st.run(.sequence([.wait(forDuration: 0.15 + Double(i) * 0.18),
                              .group([.fadeIn(withDuration: 0.12), .scale(to: 1.15, duration: 0.14)]),
                              .scale(to: 1, duration: 0.08)]))
        }
        let n10 = shapes % 10, n100 = shapes % 100
        let word: String
        if n10 == 1 && n100 != 11 {
            word = loc("фигура")
        } else if (2...4).contains(n10) && !(12...14).contains(n100) {
            word = loc("фигуры")
        } else {
            word = loc("фигур")
        }
        let caption = SKSpriteNode(texture: Chalk.textTexture(record ? "\(shapes) \(word) — " + loc("рекорд!") : "\(shapes) \(word)", fontSize: 17))
        caption.position = CGPoint(x: 0, y: -30)
        caption.alpha = 0
        root.addChild(caption)
        caption.run(.sequence([.wait(forDuration: 0.7), .fadeIn(withDuration: 0.2)]))
        if let best {      // попытка хуже рекорда — напоминаем, какой лучший
            let b = SKSpriteNode(texture: Chalk.textTexture(loc("лучший результат:") + " \(best)", fontSize: 14))
            b.position = CGPoint(x: 0, y: -52)
            b.alpha = 0
            root.addChild(b)
            b.run(.sequence([.wait(forDuration: 0.8), .fadeAlpha(to: 0.75, duration: 0.2)]))
        }
        root.run(.sequence([.wait(forDuration: 1.45), .fadeOut(withDuration: 0.2), .removeFromParent()]))
    }

    private func celebrate(at p: CGPoint) {
        showMark(.check, at: p)
        for i in 0..<12 {
            let a = CGFloat(i) / 12 * 2 * .pi
            let path = CGMutablePath()
            path.move(to: CGPoint(x: cos(a) * 30, y: sin(a) * 30))
            path.addLine(to: CGPoint(x: cos(a) * 44, y: sin(a) * 44))
            let ray = SKShapeNode(path: path)
            ray.strokeColor = UIColor.white.withAlphaComponent(0.8)
            ray.lineWidth = 3
            ray.lineCap = .round
            ray.position = p
            ray.setScale(0.6)
            fx.addChild(ray)
            ray.run(.sequence([
                .group([.scale(to: 1.4, duration: 0.5), .fadeOut(withDuration: 0.6)]),
                .removeFromParent()
            ]))
        }
    }

    // MARK: - Столкновения

    // MARK: - Вибрация при столкновениях

    /// Разная вибрация для разных столкновений.
    private enum Bump { case ballWall, ballChalk, ballShape, ballBasket, ballMoving, shape, basket }
    private let haptics: [Bump: UIImpactFeedbackGenerator] = [
        .ballWall:   UIImpactFeedbackGenerator(style: .rigid),   // мяч о пол и стенки — сухой стук
        .ballChalk:  UIImpactFeedbackGenerator(style: .rigid),   // о неподвижные бруски и стойку
        .ballShape:  UIImpactFeedbackGenerator(style: .soft),    // о нарисованную фигуру — мягко
        .ballBasket: UIImpactFeedbackGenerator(style: .medium),  // о корзину
        .ballMoving: UIImpactFeedbackGenerator(style: .heavy),   // о вертушку, полку, маятник — тяжёлый удар
        .shape:      UIImpactFeedbackGenerator(style: .soft),    // фигуры падают и бьются без мяча
        .basket:     UIImpactFeedbackGenerator(style: .light),   // корзина обо что-то без мяча
    ]
    /// Сила вибрации: (минимум, максимум) и импульс, при котором — максимум.
    private let hapticScale: [Bump: (lo: CGFloat, hi: CGFloat, full: CGFloat)] = [
        .ballWall: (0.35, 1, 40), .ballChalk: (0.4, 1, 40), .ballShape: (0.4, 1, 40), .ballBasket: (0.5, 1, 35),
        .ballMoving: (0.6, 1, 30), .shape: (0.2, 0.6, 120), .basket: (0.25, 0.7, 120),
    ]
    private var lastHaptic: [Bump: TimeInterval] = [:]

    private func bumpKind(_ a: SKPhysicsBody, _ b: SKPhysicsBody) -> Bump? {
        let ball = a.categoryBitMask == Cat.ball ? a : (b.categoryBitMask == Cat.ball ? b : nil)
        let other = ball === a ? b : a
        if ball != nil {
            switch other.categoryBitMask {
            case Cat.border: return .ballWall
            case Cat.shape: return .ballShape
            case Cat.basket: return .ballBasket
            case Cat.stand: return (other.isDynamic && !other.affectedByGravity) ? .ballMoving : .ballChalk
            default: return nil
            }
        }
        let mask = a.categoryBitMask | b.categoryBitMask
        if mask & Cat.basket != 0 { return .basket }
        if mask & Cat.shape != 0 { return .shape }
        return nil
    }

    private func vibrate(_ contact: SKPhysicsContact) {
        guard !exiting, let kind = bumpKind(contact.bodyA, contact.bodyB),
              let gen = haptics[kind], let sc = hapticScale[kind] else { return }
        let imp = contact.collisionImpulse.isFinite ? contact.collisionImpulse : sc.full
        guard imp > 2 else { return }
        if let last = lastHaptic[kind], lastTime - last < 0.06 { return }
        lastHaptic[kind] = lastTime
        let k = min(1, imp / sc.full)
        gen.impactOccurred(intensity: sc.lo + (sc.hi - sc.lo) * k)
    }

    func didBegin(_ contact: SKPhysicsContact) {
        if !exiting {
            noteInteractive(contact.bodyA, hitBy: contact.bodyB)
            noteInteractive(contact.bodyB, hitBy: contact.bodyA)
            if let i = trampolineIndex(contact.bodyA), contact.bodyB.isDynamic, contact.bodyB.affectedByGravity {
                pendingBounces.append((contact.bodyB, i))
            } else if let i = trampolineIndex(contact.bodyB), contact.bodyA.isDynamic, contact.bodyA.affectedByGravity {
                pendingBounces.append((contact.bodyA, i))
            }
        }
        if phase == .flying && (contact.bodyA.categoryBitMask == Cat.ball || contact.bodyB.categoryBitMask == Cat.ball) {
            ballHitSomething = true
        }
        vibrate(contact)
        guard contact.collisionImpulse > 3, lastTime - lastFx > 0.05 else { return }
        lastFx = lastTime
        // импульс бывает огромным (мяч зажат движущейся частью) — ограничиваем до перевода в Int
        let impulse = contact.collisionImpulse.isFinite ? min(contact.collisionImpulse, 100) : 100
        puff(at: contact.contactPoint, count: min(6, Int(impulse / 5) + 2))
    }
}

// MARK: - Кнопки и двери, крошащиеся бруски, телепорты

extension GameScene {

    /// Четырёхугольник бруска от a до b толщиной t: [a−n, b−n, b+n, a+n].
    fileprivate func barPoly(_ a: CGPoint, _ b: CGPoint, t: CGFloat) -> [CGPoint] {
        let len = max(Geo.dist(a, b), 1)
        let nx = -(b.y - a.y) / len * t / 2, ny = (b.x - a.x) / len * t / 2
        return [CGPoint(x: a.x - nx, y: a.y - ny), CGPoint(x: b.x - nx, y: b.y - ny),
                CGPoint(x: b.x + nx, y: b.y + ny), CGPoint(x: a.x + nx, y: a.y + ny)]
    }

    /// Неподвижный брусок с заданной картинкой (дверь, крошащийся брусок).
    fileprivate func makeStaticSprite(_ art: (SKTexture, CGPoint), poly: [CGPoint]) -> SKSpriteNode {
        let node = SKSpriteNode(texture: art.0)
        node.anchorPoint = art.1
        node.position = .zero
        node.zPosition = 3
        let body = polyBody(poly) ?? SKPhysicsBody(edgeLoopFrom: { let p = CGMutablePath(); p.addLines(between: poly); p.closeSubpath(); return p }())
        body.isDynamic = false
        body.categoryBitMask = Cat.stand
        body.collisionBitMask = Cat.all
        body.contactTestBitMask = Cat.ball | Cat.shape
        body.friction = 0.5
        body.restitution = 0.3
        node.physicsBody = body
        world.addChild(node)
        staticOutlines.append((node, poly))
        return node
    }

    /// Кнопка: основание и нажимная часть; узел стоит в точке крепления и повёрнут на angle.
    fileprivate func makeButtonNode(at p: CGPoint, angle: CGFloat, seed: UInt64) -> (node: SKNode, cap: SKNode) {
        let node = SKNode()
        node.position = p
        node.zRotation = angle * .pi / 180
        node.zPosition = 3
        let base = [CGPoint(x: -18, y: 0), CGPoint(x: 18, y: 0), CGPoint(x: 18, y: 4), CGPoint(x: -18, y: 4)]
        let (bt, ba) = Chalk.shapeTexture(outline: base, seed: seed)
        let baseSprite = SKSpriteNode(texture: bt)
        baseSprite.anchorPoint = ba
        baseSprite.zPosition = 1
        node.addChild(baseSprite)
        let capOutline = [CGPoint(x: -11, y: 4), CGPoint(x: 11, y: 4), CGPoint(x: 11, y: 10), CGPoint(x: -11, y: 10)]
        let (ct, ca) = Chalk.buttonCapTexture(outline: capOutline, seed: seed &+ 1)
        let cap = SKSpriteNode(texture: ct)
        cap.anchorPoint = ca
        node.addChild(cap)

        let body = SKPhysicsBody(rectangleOf: CGSize(width: 36, height: 10), center: CGPoint(x: 0, y: 5))
        body.isDynamic = false
        body.categoryBitMask = Cat.stand
        body.collisionBitMask = Cat.all
        body.contactTestBitMask = Cat.ball | Cat.shape
        body.friction = 0.5
        body.restitution = 0.3
        node.physicsBody = body
        world.addChild(node)
        staticOutlines.append((node, base))
        staticOutlines.append((cap, capOutline))
        return (node, cap)
    }

    /// Двери с кнопками и крошащиеся бруски — их можно вернуть на место, поэтому строятся отдельно.
    fileprivate func buildInteractive(_ lv: Level, animated: Bool) {
        gateParts.removeAll()
        crumbleParts.removeAll()
        pendingPresses.removeAll()
        pendingCrumbles.removeAll()
        var nodes: [SKNode] = []
        for (i, g) in lv.gates.enumerated() {
            let seed = UInt64(6000 + level * 20 + i * 2)
            let door = barPoly(resolve(g.door.a), resolve(g.door.b), t: g.door.t)
            let doorNode = makeStaticSprite(Chalk.doorTexture(outline: door, seed: seed), poly: door)
            let (button, cap) = makeButtonNode(at: resolve(g.button), angle: g.angle, seed: seed &+ 1)
            button.userData = NSMutableDictionary(dictionary: ["gate": i])
            gateParts.append(GatePart(button: button, cap: cap, door: doorNode, doorOutline: door))
            nodes += [doorNode, button]
        }
        for (i, c) in lv.crumbles.enumerated() {
            let poly = barPoly(resolve(c.a), resolve(c.b), t: c.t)
            let node = makeStaticSprite(Chalk.crumbleTexture(outline: poly, seed: UInt64(7000 + level * 20 + i)), poly: poly)
            node.userData = NSMutableDictionary(dictionary: ["crumble": i])
            crumbleParts.append(CrumblePart(node: node, outline: poly))
            nodes.append(node)
        }
        for n in nodes {
            n.name = "levelInteractive"
            if animated { n.alpha = 0; n.run(.fadeIn(withDuration: 0.4)) }
        }
    }

    /// «Уровень заново»: двери закрываются, раскрошенные бруски появляются снова.
    fileprivate func restoreInteractiveIfNeeded() {
        guard gateParts.contains(where: { $0.pressed }) || crumbleParts.contains(where: { $0.broken }) else { return }
        world.enumerateChildNodes(withName: "levelInteractive") { node, _ in
            node.name = nil
            node.physicsBody = nil
            node.run(.sequence([.fadeOut(withDuration: 0.2), .removeFromParent()]))
        }
        buildInteractive(currentLevel, animated: true)
    }

    /// Запоминаем удар мячика или фигуры по кнопке/крошащемуся бруску (обработка — после шага физики).
    fileprivate func noteInteractive(_ body: SKPhysicsBody, hitBy other: SKPhysicsBody) {
        guard other.categoryBitMask & (Cat.ball | Cat.shape) != 0, other.isDynamic,
              let ud = body.node?.userData else { return }
        if let g = ud["gate"] as? Int { pendingPresses.insert(g) }
        if let c = ud["crumble"] as? Int, pendingCrumbles[c] == nil { pendingCrumbles[c] = other }
    }

    fileprivate func applyInteractive() {
        guard !pendingPresses.isEmpty || !pendingCrumbles.isEmpty else { return }
        if !exiting {
            for i in pendingPresses { pressGate(i) }
            for (i, by) in pendingCrumbles { crumble(i, hitBy: by) }
        }
        pendingPresses.removeAll()
        pendingCrumbles.removeAll()
    }

    /// Кнопка нажата: она утапливается, дверь осыпается мелом.
    fileprivate func pressGate(_ i: Int) {
        guard i < gateParts.count, !gateParts[i].pressed else { return }
        gateParts[i].pressed = true
        let g = gateParts[i]
        g.cap.run(.moveBy(x: 0, y: -4, duration: 0.08))
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        puff(at: g.button.convert(CGPoint(x: 0, y: 8), to: self), count: 8)
        g.door.run(.sequence([.wait(forDuration: 0.12), .run { [weak self] in
            guard let self, g.door.parent != nil else { return }
            self.dissolve(points: g.doorOutline.map { g.door.convert($0, to: self) }, closed: true)
            self.dustAlong(g.doorOutline, node: g.door)
            g.door.physicsBody = nil
            g.door.run(.sequence([.fadeOut(withDuration: 0.2), .removeFromParent()]))
        }]))
    }

    /// Крошащийся брусок после удара осыпается мелом.
    /// Крошащийся брусок после удара разлетается меловыми обломками и подкидывает то, что его ударило.
    fileprivate func crumble(_ i: Int, hitBy hitter: SKPhysicsBody? = nil) {
        guard i < crumbleParts.count, !crumbleParts[i].broken else { return }
        crumbleParts[i].broken = true
        let c = crumbleParts[i]
        guard c.node.parent != nil, c.outline.count == 4 else { return }
        let o = c.outline.map { c.node.convert($0, to: world) }
        let a = CGPoint(x: (o[0].x + o[3].x) / 2, y: (o[0].y + o[3].y) / 2)
        let b = CGPoint(x: (o[1].x + o[2].x) / 2, y: (o[1].y + o[2].y) / 2)
        let len = max(Geo.dist(a, b), 1), t = max(Geo.dist(o[0], o[3]), 4)
        let d = CGVector(dx: (b.x - a.x) / len, dy: (b.y - a.y) / len)
        var n = CGVector(dx: -d.dy, dy: d.dx)            // нормаль — в сторону того, кто ударил
        let hitPos = hitter?.node?.position ?? CGPoint(x: (a.x + b.x) / 2, y: (a.y + b.y) / 2 + 1)
        if (hitPos.x - a.x) * n.dx + (hitPos.y - a.y) * n.dy < 0 { n = CGVector(dx: -n.dx, dy: -n.dy) }

        // толчок: мячик подлетает от бруска, фигура — слабее
        if let body = hitter, body.isDynamic {
            let boost: CGFloat = body.categoryBitMask == Cat.ball ? 1120 : 280
            let v = body.velocity
            let vn = v.dx * n.dx + v.dy * n.dy
            let out = max(boost, abs(vn) * 1.4)
            body.velocity = CGVector(dx: v.dx - n.dx * vn + n.dx * out, dy: v.dy - n.dy * vn + n.dy * out)
        }

        // обломки: брусок режется на куски, они разлетаются, крутятся, падают и тают
        let count = max(3, Int(len / 14))
        let seg = len / CGFloat(count)
        let ang = atan2(d.dy, d.dx)
        let hitAlong = (hitPos.x - a.x) * d.dx + (hitPos.y - a.y) * d.dy
        for k in 0..<count {
            let along = seg * (CGFloat(k) + 0.5)
            let center = CGPoint(x: a.x + d.dx * along, y: a.y + d.dy * along)
            let w = seg - 1.5
            let local = [CGPoint(x: -w / 2, y: -t / 2), CGPoint(x: w / 2, y: -t / 2),
                         CGPoint(x: w / 2, y: t / 2), CGPoint(x: -w / 2, y: t / 2)]
            let (tex, anchor) = Chalk.crumbleTexture(outline: local, seed: UInt64(7700 + i * 31 + k))
            let piece = SKSpriteNode(texture: tex)
            piece.anchorPoint = anchor
            piece.position = center
            piece.zRotation = ang
            piece.zPosition = 4
            let body = SKPhysicsBody(rectangleOf: CGSize(width: max(w, 2), height: t))
            body.categoryBitMask = 0                // ни с чем не сталкиваются — только летят и падают
            body.collisionBitMask = 0
            body.contactTestBitMask = 0
            body.affectedByGravity = true
            body.density = 0.5
            // от места удара — в стороны, и от бруска — прочь от того, кто ударил
            let side = (along - hitAlong) / max(len, 1)
            let away = CGFloat.random(in: 90...260)
            body.velocity = CGVector(dx: -n.dx * away + d.dx * side * CGFloat.random(in: 150...320) + CGFloat.random(in: -40...40),
                                     dy: -n.dy * away + d.dy * side * CGFloat.random(in: 150...320) + CGFloat.random(in: 40...160))
            body.angularVelocity = CGFloat.random(in: -9...9)
            piece.physicsBody = body
            world.addChild(piece)
            piece.run(.sequence([.wait(forDuration: Double.random(in: 0.35...0.6)),
                                 .group([.fadeOut(withDuration: 0.45), .scale(to: 0.5, duration: 0.45)]),
                                 .removeFromParent()]))
        }

        dustAlong(c.outline, node: c.node)
        puff(at: hitPos, count: 10)
        c.node.physicsBody = nil
        c.node.removeFromParent()
        UIImpactFeedbackGenerator(style: .rigid).impactOccurred(intensity: 1)
    }

    /// Облачка пыли вдоль средней линии бруска.
    fileprivate func dustAlong(_ poly: [CGPoint], node: SKNode) {
        guard poly.count == 4 else { return }
        let a = CGPoint(x: (poly[0].x + poly[3].x) / 2, y: (poly[0].y + poly[3].y) / 2)
        let b = CGPoint(x: (poly[1].x + poly[2].x) / 2, y: (poly[1].y + poly[2].y) / 2)
        let len = Geo.dist(a, b)
        let n = max(1, Int(len / 14))
        for k in 0...n {
            let t = CGFloat(k) / CGFloat(n)
            let p = CGPoint(x: a.x + (b.x - a.x) * t, y: a.y + (b.y - a.y) * t)
            puff(at: node.convert(p, to: self), count: 3)
        }
    }

    // MARK: Телепорты

    fileprivate func buildTeleports(_ lv: Level) -> [SKNode] {
        var nodes: [SKNode] = []
        for (i, tp) in lv.teleports.enumerated() {
            let a = resolve(tp.a), b = resolve(tp.b)
            portals.append(PortalPair(a: a, b: b, twoWay: tp.twoWay))
            let seed = UInt64(8000 + level * 20 + i * 2)
            nodes.append(makePortal(at: a, exit: false, seed: seed))
            nodes.append(makePortal(at: b, exit: !tp.twoWay, seed: seed &+ 1))
        }
        return nodes
    }

    fileprivate func makePortal(at p: CGPoint, exit: Bool, seed: UInt64) -> SKNode {
        let node = SKNode()
        node.position = p
        node.zPosition = 2
        let art = SKSpriteNode(texture: Chalk.portalTexture(radius: portalRadius, exit: exit, seed: seed))
        node.addChild(art)
        art.run(.repeatForever(.rotate(byAngle: exit ? .pi * 2 : -.pi * 2, duration: 6)))
        world.addChild(node)
        let ring = (0..<24).map { i -> CGPoint in
            let a = CGFloat(i) / 24 * 2 * .pi
            return CGPoint(x: cos(a) * portalRadius, y: sin(a) * portalRadius)
        }
        staticOutlines.append((node, ring))
        return node
    }

    fileprivate func nearPortal(_ p: CGPoint) -> Bool {
        portals.contains { Geo.dist(p, $0.a) < portalRadius + 4 || Geo.dist(p, $0.b) < portalRadius + 4 }
            || blackHoles.contains { Geo.dist(p, $0.center) < $0.radius + 4 }
    }

    /// Расстояние от точки c до отрезка a–b.
    fileprivate func segDist(_ c: CGPoint, _ a: CGPoint, _ b: CGPoint) -> CGFloat {
        let dx = b.x - a.x, dy = b.y - a.y
        let l2 = dx * dx + dy * dy
        guard l2 > 0.0001 else { return Geo.dist(c, a) }
        let t = max(0, min(1, ((c.x - a.x) * dx + (c.y - a.y) * dy) / l2))
        return Geo.dist(c, CGPoint(x: a.x + dx * t, y: a.y + dy * t))
    }

    /// Мячик пролетел через центр входа — переносим его в выход (по отрезку пути за кадр, чтобы не проскочил на скорости).
    fileprivate func checkTeleport() {
        guard !portals.isEmpty, !exiting else { return }
        let p = ball.position
        let prev = prevBallPos ?? p
        prevBallPos = p
        if let lock = portalLock {
            if Geo.dist(p, lock) > portalRadius + ballRadius { portalLock = nil } else { return }
        }
        for pr in portals {
            var routes = [(pr.a, pr.b)]
            if pr.twoWay { routes.append((pr.b, pr.a)) }
            for (from, to) in routes where segDist(from, prev, p) < portalRadius * 0.6 {
                teleportBall(from: from, to: to)
                return
            }
        }
    }

    fileprivate func teleportBall(from: CGPoint, to: CGPoint) {
        puff(at: from, count: 10)
        ball.position = to          // скорость сохраняется — мячик летит дальше из выхода
        portalLock = to
        prevBallPos = to
        prevBallLocal = nil
        enteredFromTop = false
        stillAnchor = to
        stillTime = 0
        ball.alpha = 0.3
        ball.run(.fadeIn(withDuration: 0.15))
        puff(at: to, count: 10)
        lightHaptic.impactOccurred(intensity: 0.7)
    }
}


// MARK: - Вентилятор, лёд, пластилин

extension GameScene {

    fileprivate func buildSurfaces(_ lv: Level) -> [SKNode] {
        var nodes: [SKNode] = []
        for (i, ic) in lv.ices.enumerated() {
            let poly = barPoly(resolve(ic.a), resolve(ic.b), t: ic.t)
            let node = makeStaticSprite(Chalk.iceTexture(outline: poly, seed: UInt64(9000 + level * 20 + i)), poly: poly)
            node.physicsBody?.friction = 0          // без трения — всё соскальзывает
            node.physicsBody?.restitution = 0.15
            node.physicsBody?.contactTestBitMask = 0
            nodes.append(node)
        }
        for (i, pl) in lv.plasticines.enumerated() {
            let a = resolve(pl.a), b = resolve(pl.b)
            let poly = barPoly(a, b, t: pl.t)
            let node = makeStaticSprite(Chalk.plasticineTexture(outline: poly, seed: UInt64(9500 + level * 20 + i)), poly: poly)
            node.physicsBody?.friction = 1           // цепкий — мячик катится, а не скользит
            node.physicsBody?.restitution = 0
            node.physicsBody?.contactTestBitMask = Cat.ball | Cat.shape
            plasticineParts.append((node, a, b))
            nodes.append(node)
        }
        for (i, h) in lv.blackHoles.enumerated() {
            let c = resolve(h.center)
            blackHoles.append((c, h.radius))
            let node = SKNode()
            node.position = c
            node.zPosition = 2
            let disk = SKSpriteNode(texture: Chalk.blackHoleTexture(radius: h.radius, seed: UInt64(9900 + level * 20 + i)))
            node.addChild(disk)
            disk.run(.repeatForever(.rotate(byAngle: -2 * .pi, duration: 5)))      // медленно закручивается
            world.addChild(node)
            let ring = (0..<20).map { k -> CGPoint in
                let a = CGFloat(k) / 20 * 2 * .pi
                return CGPoint(x: cos(a) * h.radius, y: sin(a) * h.radius)
            }
            staticOutlines.append((node, ring))
            nodes.append(node)
        }
        for (i, f) in lv.fans.enumerated() {
            let a = resolve(f.a), b = resolve(f.b)
            let len = max(Geo.dist(a, b), 1)
            let dir = CGVector(dx: (b.x - a.x) / len, dy: (b.y - a.y) / len)
            fanZones.append(FanZone(origin: a, dir: dir, length: len, width: f.width, power: f.power))
            nodes.append(makeFanNode(a, dir: dir, length: len, width: f.width, seed: UInt64(9800 + level * 20 + i)))
        }
        return nodes
    }

    /// Вентилятор: круглый корпус с решёткой и крутящимися лопастями, раструб в сторону струи
    /// и еле видные струйки воздуха (без физики — сквозь вентилятор можно пролететь).
    fileprivate func makeFanNode(_ a: CGPoint, dir: CGVector, length: CGFloat, width: CGFloat, seed: UInt64) -> SKNode {
        let node = SKNode()
        node.position = a
        node.zRotation = atan2(dir.dy, dir.dx)      // локальная ось x — по струе
        node.zPosition = 2
        let R = min(max(width * 0.38, 16), 30)

        // раструб: от обода к началу струи
        let cone = SKShapeNode()
        let cp = CGMutablePath()
        cp.move(to: CGPoint(x: -R * 0.9, y: R * 0.85)); cp.addLine(to: CGPoint(x: 2, y: width / 2))
        cp.move(to: CGPoint(x: -R * 0.9, y: -R * 0.85)); cp.addLine(to: CGPoint(x: 2, y: -width / 2))
        cone.path = cp
        cone.strokeColor = UIColor.white.withAlphaComponent(0.55)
        cone.lineWidth = 2
        cone.lineCap = .round
        node.addChild(cone)

        // корпус «анфас» (не поворачивается вместе со струёй) и лопасти, которые крутятся
        let face = SKNode()
        face.position = CGPoint(x: -R, y: 0)
        face.zRotation = -node.zRotation
        node.addChild(face)
        let blades = SKSpriteNode(texture: Chalk.fanBladesTexture(radius: R * 0.8, seed: seed &+ 1))
        face.addChild(blades)
        blades.run(.repeatForever(.rotate(byAngle: -2 * .pi, duration: 0.5)))
        let housing = SKSpriteNode(texture: Chalk.fanTexture(radius: R, seed: seed))
        housing.zPosition = 1
        face.addChild(housing)

        // струйки воздуха — тонкие, слегка волнистые, еле видные
        let count = max(4, Int(width / 14))
        let dur = TimeInterval(max(length, 40) / 220)
        for k in 0..<count {
            let y = (CGFloat(k) / CGFloat(count - 1) - 0.5) * width * 0.85
            let streak = SKShapeNode()
            let sp = CGMutablePath()
            sp.move(to: .zero)
            sp.addQuadCurve(to: CGPoint(x: 26, y: 0), control: CGPoint(x: 13, y: k % 2 == 0 ? 3 : -3))
            streak.path = sp
            streak.strokeColor = UIColor.white
            streak.lineWidth = 1.2
            streak.lineCap = .round
            streak.alpha = 0
            node.addChild(streak)
            let start = CGPoint(x: 4, y: y)
            streak.position = start
            let travel = max(length - 30, 12)
            streak.run(.sequence([
                .wait(forDuration: Double(k) * dur / Double(count) * 1.7),
                .repeatForever(.sequence([
                    .move(to: start, duration: 0),
                    .group([.moveBy(x: travel, y: 0, duration: dur),
                            .sequence([.fadeAlpha(to: 0.22, duration: dur * 0.25), .wait(forDuration: dur * 0.45),
                                       .fadeOut(withDuration: dur * 0.3)])])
                ]))
            ]))
        }
        let ring = (0..<16).map { i -> CGPoint in
            let t = CGFloat(i) / 16 * 2 * .pi
            return CGPoint(x: -R + cos(t) * R, y: sin(t) * R)
        }
        staticOutlines.append((node, ring))
        world.addChild(node)          // без этого вентилятор не попадал на экран
        return node
    }

    /// Мячик в зоне вентилятора — подталкиваем по направлению струи (у корпуса сильнее).
    fileprivate func applyFans(dt: CGFloat) {
        guard !fanZones.isEmpty, phase == .flying, !exiting, let body = ball.physicsBody, body.isDynamic else { return }
        let p = ball.position
        for f in fanZones {
            let rx = p.x - f.origin.x, ry = p.y - f.origin.y
            let u = rx * f.dir.dx + ry * f.dir.dy            // вдоль струи
            let v = -rx * f.dir.dy + ry * f.dir.dx           // поперёк
            guard u > -ballRadius, u < f.length, abs(v) < f.width / 2 + ballRadius * 0.5 else { continue }
            let k = 1 - 0.6 * max(0, u) / f.length
            let acc = 1800 * f.power * k * dt
            body.velocity = CGVector(dx: body.velocity.dx + f.dir.dx * acc, dy: body.velocity.dy + f.dir.dy * acc)
        }
    }

    /// Пластилин: мячик не отскакивает — гасим отскок, остаётся качение вдоль бруска.
    /// Фигуры не прилипают (для них это просто цепкий брусок), и мячик снизу бруска отваливается сам.
    fileprivate func applyPlasticine() {
        guard !plasticineParts.isEmpty, !exiting else { return }
        for part in plasticineParts {
            guard let body = part.node.physicsBody else { continue }
            let a = part.a, b = part.b
            let len = max(Geo.dist(a, b), 1)
            for other in body.allContactedBodies() where other.categoryBitMask == Cat.ball && other.isDynamic {
                guard let n = other.node else { continue }
                var nx = -(b.y - a.y) / len, ny = (b.x - a.x) / len      // нормаль бруска в сторону мячика
                if (n.position.x - a.x) * nx + (n.position.y - a.y) * ny < 0 { nx = -nx; ny = -ny }
                let v = other.velocity
                let vn = v.dx * nx + v.dy * ny
                if vn > 30 {                     // отскок — гасим; медленное «отваливание» под весом не трогаем
                    other.velocity = CGVector(dx: v.dx - nx * vn, dy: v.dy - ny * vn)
                }
            }
        }
    }
}

extension GameScene {
    /// Мячик коснулся чёрной дыры — его затягивает по спирали, он исчезает и появляется на старте.
    fileprivate func checkBlackHoles() -> Bool {
        guard !blackHoles.isEmpty, !exiting, let body = ball.physicsBody else { return false }
        let p = ball.position
        guard let h = blackHoles.first(where: { Geo.dist(p, $0.center) < $0.radius * 0.8 + ballRadius * 0.4 }) else { return false }
        phase = .done
        body.isDynamic = false
        body.velocity = .zero
        body.angularVelocity = 0
        UIImpactFeedbackGenerator(style: .heavy).impactOccurred()
        let c = h.center
        // спираль внутрь
        let r0 = Geo.dist(p, c), a0 = atan2(p.y - c.y, p.x - c.x)
        let dur: TimeInterval = 0.55
        let spiral = SKAction.customAction(withDuration: dur) { node, t in
            let k = t / CGFloat(dur)
            let r = r0 * (1 - k) * (1 - k)
            let a = a0 + k * 4.5
            node.position = CGPoint(x: c.x + cos(a) * r, y: c.y + sin(a) * r)
            node.setScale(max(0.05, 1 - k * 0.95))
            node.alpha = 1 - k * 0.6
        }
        ball.run(.sequence([
            .group([spiral, .rotate(byAngle: 6 * .pi, duration: dur)]),
            .run { [weak self] in self?.puff(at: c, count: 8) },
            .fadeOut(withDuration: 0.1),
            .wait(forDuration: 0.35),
            .run { [weak self] in self?.parkBall() }
        ]), withKey: "blackHole")
        return true
    }
}


// MARK: - Лазер

extension GameScene {

    fileprivate func buildLasers(_ lv: Level) -> [SKNode] {
        var nodes: [SKNode] = []
        for (i, lz) in lv.lasers.enumerated() {
            let a = resolve(lz.a), b = resolve(lz.b)
            let len = max(Geo.dist(a, b), 1)
            let dir = CGVector(dx: (b.x - a.x) / len, dy: (b.y - a.y) / len)
            // корпус — твёрдый брусочек позади точки a, линзой к b
            let back = CGPoint(x: a.x - dir.dx * 24, y: a.y - dir.dy * 24)
            let poly = barPoly(back, a, t: 16)
            let body = makeStaticSprite(Chalk.laserEmitterTexture(outline: poly, front: a, dir: dir,
                                                                  seed: UInt64(9700 + level * 20 + i)), poly: poly)
            body.physicsBody?.contactTestBitMask = 0
            nodes.append(body)

            // луч: широкое красное свечение и тонкая светлая сердцевина; искорка там, где луч упёрся
            let beam = SKNode()
            beam.zPosition = 4
            let glow = SKShapeNode()
            glow.strokeColor = UIColor(red: 1, green: 0.12, blue: 0.1, alpha: 0.45)
            glow.lineWidth = 6
            glow.lineCap = .round
            glow.glowWidth = 3
            let core = SKShapeNode()
            core.strokeColor = UIColor(red: 1, green: 0.8, blue: 0.78, alpha: 0.95)
            core.lineWidth = 1.8
            core.lineCap = .round
            let spark = SKSpriteNode(texture: dotTexture)
            spark.color = UIColor(red: 1, green: 0.35, blue: 0.2, alpha: 1)
            spark.colorBlendFactor = 0.8
            spark.setScale(1.5)
            spark.run(.repeatForever(.sequence([.scale(to: 1.1, duration: 0.08), .scale(to: 1.7, duration: 0.1)])))
            beam.addChild(glow)
            beam.addChild(core)
            beam.addChild(spark)
            var pulses: [SKSpriteNode] = []
            for _ in 0..<max(2, Int(len / 45)) {
                let d = SKSpriteNode(texture: dotTexture)
                d.color = UIColor(red: 1, green: 0.9, blue: 0.85, alpha: 1)
                d.colorBlendFactor = 1
                d.setScale(0.9)
                d.alpha = 0.9
                beam.addChild(d)
                pulses.append(d)
            }
            glow.run(.repeatForever(.sequence([.fadeAlpha(to: 0.65, duration: 0.07), .fadeAlpha(to: 1, duration: 0.09)])))
            world.addChild(beam)
            nodes.append(beam)
            lasers.append(LaserPart(a: a, dir: dir, maxLen: len, period: lz.period, phase: lz.phase,
                                    node: beam, glow: glow, core: core, spark: spark, pulses: pulses, end: b))
        }
        updateLasers()
        return nodes
    }

    /// Доля цикла мигания 0…1 (0…0.5 — горит).
    private func laserCycle(_ l: LaserPart) -> CGFloat {
        var f = (levelTime / l.period + l.phase).truncatingRemainder(dividingBy: 1)
        if f < 0 { f += 1 }
        return f
    }

    /// Каждый кадр: длина луча (до первого твёрдого препятствия, мячик не в счёт) и мигание.
    fileprivate func updateLasers() {
        guard !lasers.isEmpty else { return }
        for i in lasers.indices {
            var l = lasers[i]
            var on = true, warn = false
            if l.period > 0 {
                let f = laserCycle(l)
                on = f < 0.5
                warn = !on && (1 - f) * l.period < 0.4          // скоро включится — еле заметное мерцание
            }
            if exiting { on = false; warn = false }
            let start = CGPoint(x: l.a.x + l.dir.dx * 2, y: l.a.y + l.dir.dy * 2)
            let far = CGPoint(x: l.a.x + l.dir.dx * l.maxLen, y: l.a.y + l.dir.dy * l.maxLen)
            var best = l.maxLen
            let origin = l.a
            physicsWorld.enumerateBodies(alongRayStart: start, end: far) { body, point, _, _ in
                guard body.categoryBitMask & Cat.ball == 0 else { return }      // мячик луч не останавливает
                let d = Geo.dist(point, origin)
                if d < best { best = d }
            }
            l.end = CGPoint(x: l.a.x + l.dir.dx * best, y: l.a.y + l.dir.dy * best)
            let path = CGMutablePath()
            path.move(to: l.a)
            path.addLine(to: l.end)
            l.glow.path = path
            l.core.path = path
            l.spark.position = l.end
            // анимация луча: свечение «дышит», по лучу бегут светлые сгустки от излучателя
            l.glow.lineWidth = 5 + 2 * sin(levelTime * 31 + CGFloat(i))
            let beamLen = max(best, 1), spacing = beamLen / CGFloat(l.pulses.count)
            for (k, d) in l.pulses.enumerated() {
                let s = (levelTime * 420 + CGFloat(k) * spacing).truncatingRemainder(dividingBy: beamLen)
                d.position = CGPoint(x: l.a.x + l.dir.dx * s, y: l.a.y + l.dir.dy * s)
                d.isHidden = !on
            }
            l.node.isHidden = !(on || warn)
            l.glow.isHidden = !on
            l.spark.isHidden = !on
            l.core.alpha = on ? 1 : (Int(levelTime * 20) % 2 == 0 ? 0.35 : 0.1)
            l.on = on
            lasers[i] = l
        }
    }

    /// Мячик задел горящий луч (в том числе пролетел сквозь него за кадр) — сгорает.
    fileprivate func checkLasers() -> Bool {
        guard !lasers.isEmpty, !exiting, phase == .flying, ball.physicsBody != nil else { return false }
        let p = ball.position
        let prev = laserPrevBall ?? p
        laserPrevBall = p
        for l in lasers where l.on {
            if segDist(p, l.a, l.end) < ballRadius * 0.9 || Geo.segmentsCross(prev, p, l.a, l.end) {
                burnBall()
                return true
            }
        }
        return false
    }

    /// Мячик взрывается: вспышка, разлетающиеся осколки и искры, облако дыма уплывает вверх;
    /// телефон вибрирует. Затем мячик появляется на старте.
    private func burnBall() {
        guard let body = ball.physicsBody else { return }
        phase = .done
        body.isDynamic = false
        body.velocity = .zero
        body.angularVelocity = 0
        let c = ball.position

        // вибрация: резкий удар и следом «треск»
        UIImpactFeedbackGenerator(style: .heavy).impactOccurred(intensity: 1)
        UINotificationFeedbackGenerator().notificationOccurred(.error)
        run(.sequence([.wait(forDuration: 0.12), .run { UIImpactFeedbackGenerator(style: .rigid).impactOccurred(intensity: 0.8) }]))

        // вспышка
        let flash = SKSpriteNode(texture: dotTexture)
        flash.color = UIColor(red: 1, green: 0.85, blue: 0.5, alpha: 1)
        flash.colorBlendFactor = 1
        flash.position = c
        flash.zPosition = 23
        flash.setScale(2)
        fx.addChild(flash)
        flash.run(.sequence([.group([.scale(to: 9, duration: 0.18), .fadeOut(withDuration: 0.22)]), .removeFromParent()]))

        // осколки мячика — красные и жёлтые кусочки, летят во все стороны и падают
        for k in 0..<14 {
            let piece = SKShapeNode(rectOf: CGSize(width: .random(in: 4...8), height: .random(in: 3...6)), cornerRadius: 1.5)
            piece.fillColor = k % 3 == 0 ? UIColor(red: 1, green: 0.84, blue: 0.2, alpha: 1) : UIColor(red: 0.85, green: 0.12, blue: 0.12, alpha: 1)
            piece.strokeColor = .clear
            piece.position = c
            piece.zPosition = 22
            fx.addChild(piece)
            let a = CGFloat.random(in: 0...(2 * .pi)), r = CGFloat.random(in: 40...95)
            let dur = Double.random(in: 0.5...0.85)
            let path = CGMutablePath()
            path.move(to: c)
            path.addQuadCurve(to: CGPoint(x: c.x + cos(a) * r, y: c.y + sin(a) * r * 0.6 - 60),
                              control: CGPoint(x: c.x + cos(a) * r * 0.6, y: c.y + abs(sin(a)) * r * 0.9 + 25))
            piece.run(.sequence([.group([.follow(path, asOffset: false, orientToPath: false, duration: dur),
                                         .rotate(byAngle: .random(in: -9...9), duration: dur),
                                         .sequence([.wait(forDuration: dur * 0.6), .fadeOut(withDuration: dur * 0.4)])]),
                                 .removeFromParent()]))
        }
        // искры
        for _ in 0..<22 {
            let s = SKSpriteNode(texture: dotTexture)
            s.color = UIColor(red: 1, green: .random(in: 0.3...0.9), blue: 0.1, alpha: 1)
            s.colorBlendFactor = 1
            s.setScale(.random(in: 0.4...0.9))
            s.position = c
            s.zPosition = 22
            fx.addChild(s)
            let a = CGFloat.random(in: 0...(2 * .pi)), r = CGFloat.random(in: 25...70)
            let dur = Double.random(in: 0.25...0.5)
            let mv = SKAction.moveBy(x: cos(a) * r, y: sin(a) * r, duration: dur)
            mv.timingMode = .easeOut
            s.run(.sequence([.group([mv, .fadeOut(withDuration: dur)]), .removeFromParent()]))
        }
        // облако дыма: клубы растут, сливаются и уплывают вверх, слегка в сторону
        let drift = CGFloat.random(in: -30...30)
        for k in 0..<9 {
            let s = SKSpriteNode(texture: dotTexture)
            s.color = UIColor(white: CGFloat.random(in: 0.45...0.7), alpha: 1)
            s.colorBlendFactor = 1
            s.alpha = 0
            s.setScale(2)
            s.position = CGPoint(x: c.x + .random(in: -10...10), y: c.y + .random(in: -8...8))
            s.zPosition = 21
            fx.addChild(s)
            let dur = Double.random(in: 1.3...1.9)
            let up = SKAction.moveBy(x: drift + .random(in: -18...18), y: .random(in: 80...130), duration: dur)
            up.timingMode = .easeOut
            s.run(.sequence([.wait(forDuration: 0.05 + Double(k) * 0.03),
                             .fadeAlpha(to: 0.6, duration: 0.12),
                             .group([up, .scale(to: .random(in: 5...7.5), duration: dur),
                                     .sequence([.wait(forDuration: dur * 0.35), .fadeOut(withDuration: dur * 0.65)])]),
                             .removeFromParent()]))
        }

        // сам мячик: на миг раздувается и исчезает во вспышке
        ball.run(.sequence([
            .group([.scale(to: 1.35, duration: 0.07), .colorize(with: .white, colorBlendFactor: 0.6, duration: 0.07)]),
            .group([.scale(to: 0.2, duration: 0.08), .fadeOut(withDuration: 0.08)]),
            .run { [weak self] in self?.ball.colorBlendFactor = 0 },
            .wait(forDuration: 0.8),
            .run { [weak self] in self?.parkBall() }
        ]), withKey: "laserBurn")
    }
}
