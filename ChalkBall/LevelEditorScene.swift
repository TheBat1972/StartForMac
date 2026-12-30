import SpriteKit
#if canImport(UIKit)
import UIKit
#else
import AppKit
#endif

// ════════════════════════════════════════════════════════════════════════════════
//  РЕДАКТОР УРОВНЕЙ
// ════════════════════════════════════════════════════════════════════════════════
//
//  • Слева вверху — меню «＋ Добавить»: все виды препятствий, проверка уровня, копирование кода.
//  • Нажатие на препятствие выделяет его. Тащите — двигается. Круглые ручки:
//      концы палки/ленты/батута — длина и наклон, ручка «↻» — поворот, у вертушки — длина и угол,
//      у маятника — длина верёвки и длина бруска, у телепорта — каждый портал отдельно.
//  • Корзину тоже можно тащить: влево-вправо — место, вверх-вниз — высота стойки.
//  • «Удалить» вверху — удалить выделенное. «⇄ Направление» — у вертушки и транспортёра;
//    у лазера эта же кнопка включает и выключает мигание (3 с).
//  • Крестик справа вверху — выход: сохранить или сбросить изменения.
//  Сохранённый уровень хранится на устройстве (LevelOverrides) и сразу используется в игре.

/// Несохранённые правки — переживают «Проверить уровень» (игру и возврат в редактор).
enum EditorSession {
    static var draft: (level: Int, data: Level)?
}

private final class EObj {
    enum Kind { case bar, curve, crumble, trampoline, spinner, mover, pendulum, conveyor, gate, teleport, fan, ice, plasticine, blackHole, laser }
    let kind: Kind
    var p: [CGPoint]                 // точки (смысл зависит от вида, см. LevelEditorScene)
    var t: CGFloat = 10              // толщина: палка, крошащийся брусок, дверь
    var power: CGFloat = 1           // батут
    var length: CGFloat = 100        // вертушка, полка, брусок маятника
    var speed: CGFloat = 1.6         // вертушка (рад/с), лента (pt/с)
    var angle: CGFloat = 0           // вертушка — начальный угол; кнопка — куда смотрит (градусы)
    var period: CGFloat = 4          // полка, маятник; лазер — мигание (0 — горит всегда)
    var phase: CGFloat = 0
    var carries = false              // полка возит корзину
    var rope: CGFloat = 150          // маятник
    var amp: CGFloat = 22
    var twoWay = false               // телепорт
    var width: CGFloat = 70          // ширина струи вентилятора
    var radius: CGFloat = 26         // чёрная дыра
    let node = SKNode()
    init(_ kind: Kind, _ p: [CGPoint]) { self.kind = kind; self.p = p }
}

final class LevelEditorScene: SKScene {

    var levelNumber = 1

    // поле — как в GameScene
    private var floorY: CGFloat = 0
    private var drawTop: CGFloat = 0
    private var rowY: CGFloat = 0
    private let edgeInset: CGFloat = 3
    private let bw: CGFloat = 96, bh: CGFloat = 70, bb: CGFloat = 68
    private var ballStart = CGPoint.zero

    // уровень (в координатах сцены)
    private var basketX: CGFloat = 100
    private var stand: CGFloat = 45.5
    private var objects: [EObj] = []
    private var dirty = false

    // узлы
    private let world = SKNode()
    private let ui = SKNode()
    private let basketNode = SKNode()
    private var menuButton: SKNode!
    private var exitButton: SKSpriteNode!
    private var deleteButton: SKNode!
    private var directionButton: SKNode!
    private var titleLabel: SKSpriteNode!
    private var editorMenu: SKNode?
    private var menuRows: [(node: SKNode, action: () -> Void)] = []
    private var dialog: SKNode?
    private var dialogButtons: [(node: SKNode, action: () -> Void)] = []

    // выделение и перетаскивание
    private enum Sel: Equatable { case basket, object(Int) }
    private var selection: Sel?
    private enum Drag { case basket, body(Int, part: Int), handle(Int, id: Int) }
    private var drag: Drag?
    private var lastTouch = CGPoint.zero
    private var builtSize = CGSize.zero
    /// Картинки вентилятора по радиусу — чтобы не рисовать их заново на каждое движение пальца.
    private var fanCache: [Int: (housing: SKTexture, blades: SKTexture)] = [:]
    private var fanSpin: CGFloat = 0
    private var holeCache: [Int: SKTexture] = [:]
    private func fanTextures(_ R: CGFloat) -> (housing: SKTexture, blades: SKTexture) {
        let key = Int(R.rounded())
        if let t = fanCache[key] { return t }
        let t = (Chalk.fanTexture(radius: CGFloat(key), seed: 9801), Chalk.fanBladesTexture(radius: CGFloat(key) * 0.8, seed: 9802))
        fanCache[key] = t
        return t
    }

    // MARK: - Жизненный цикл

    override func didMove(to view: SKView) {
        backgroundColor = Chalk.board
        view.isMultipleTouchEnabled = false
        build()
    }

    override func didChangeSize(_ oldSize: CGSize) {
        super.didChangeSize(oldSize)
        if view != nil && size != builtSize { build() }
    }

    private func build() {
        guard size.width > 50, size.height > 50 else { return }
        builtSize = size
        removeAllChildren()
        world.removeAllChildren(); ui.removeAllChildren(); basketNode.removeAllChildren()
        addChild(world); addChild(ui)
        ui.zPosition = 50

        let W = size.width, H = size.height, ins = SafeArea.insets
        let top = H - ins.top
        floorY = max(ins.bottom, 16)
        rowY = top - 30
        drawTop = rowY - 28
        ballStart = CGPoint(x: W - edgeInset - 12 - 15 - ins.trailing, y: rowY)

        let board = SKSpriteNode(texture: Chalk.boardTexture(size: size), size: size)
        board.anchorPoint = .zero
        board.zPosition = -10
        world.addChild(board)
        let frame = SKSpriteNode(texture: Chalk.frameTexture(size: size, floorY: floorY, inset: edgeInset), size: size)
        frame.anchorPoint = .zero
        frame.zPosition = -5
        world.addChild(frame)

        // граница области рисования и старт мячика с линией падения
        let limit = SKShapeNode(path: dashed(line: CGPoint(x: edgeInset, y: drawTop), CGPoint(x: W - edgeInset, y: drawTop), [6, 6]))
        limit.strokeColor = UIColor.white.withAlphaComponent(0.18)
        world.addChild(limit)
        let ball = SKSpriteNode(texture: Chalk.ballTexture(radius: 15))
        ball.position = ballStart
        ball.alpha = 0.7
        world.addChild(ball)
        let fall = SKShapeNode(path: dashed(line: CGPoint(x: ballStart.x, y: ballStart.y - 18), CGPoint(x: ballStart.x, y: floorY), [3, 9]))
        fall.strokeColor = UIColor.white.withAlphaComponent(0.14)
        world.addChild(fall)

        world.addChild(basketNode)
        basketNode.zPosition = 4

        // верхняя панель
        menuButton = textButton("＋ Добавить", fontSize: 19, seed: 901)
        menuButton.position = CGPoint(x: ins.leading + 16 + menuButton.calculateAccumulatedFrame().width / 2, y: rowY)
        ui.addChild(menuButton)
        exitButton = SKSpriteNode(texture: Chalk.iconTexture(.cross))
        exitButton.position = CGPoint(x: ballStart.x - 52, y: rowY)
        ui.addChild(exitButton)
        deleteButton = textButton("Удалить", fontSize: 17, seed: 902)
        deleteButton.position = CGPoint(x: (menuButton.position.x + exitButton.position.x) / 2 + 20, y: rowY)
        deleteButton.isHidden = true
        ui.addChild(deleteButton)
        directionButton = textButton("⇄ Направление", fontSize: 17, seed: 908)
        directionButton.position = CGPoint(x: W / 2, y: rowY - 48)
        directionButton.isHidden = true
        ui.addChild(directionButton)
        titleLabel = SKSpriteNode(texture: Chalk.textTexture("Уровень \(levelNumber)", fontSize: 18))
        titleLabel.position = deleteButton.position
        titleLabel.alpha = 0.75
        ui.addChild(titleLabel)

        load()
    }

    // MARK: - Загрузка уровня (LP → точки сцены, как в GameScene)

    private var basketRef = CGPoint.zero      // basketStart для resolve

    private func resolve(_ p: LP) -> CGPoint {
        let rimX = basketRef.x, rimY = basketRef.y + bh
        let x = (p.fx.map { $0 * size.width } ?? (rimX + p.rx)) + p.dx
        let y = (p.fy.map { floorY + $0 * (drawTop - floorY) } ?? (rimY + p.ry)) + p.dy
        return CGPoint(x: x, y: y)
    }

    private func moverStart(_ a: CGPoint, _ b: CGPoint, phase: CGFloat) -> CGPoint {
        let k = 0.5 - 0.5 * cos(2 * .pi * phase)
        return CGPoint(x: a.x + (b.x - a.x) * k, y: a.y + (b.y - a.y) * k)
    }

    private func load() {
        let lv: Level
        if let d = EditorSession.draft, d.level == levelNumber { lv = d.data; dirty = true } else { lv = Levels.level(levelNumber); dirty = false }
        objects.forEach { $0.node.removeFromParent() }
        objects = []
        selection = nil

        basketRef = CGPoint(x: lv.basketX * size.width, y: floorY + lv.stand + 0.5)
        if let m = lv.movers.first(where: { $0.carriesBasket }) {
            let s = moverStart(resolve(m.a), resolve(m.b), phase: m.phase)
            basketRef = CGPoint(x: s.x, y: s.y + 5 + 0.5)
        }
        basketX = lv.basketX * size.width
        stand = lv.stand

        for b in lv.bars { let o = EObj(.bar, [resolve(b.a), resolve(b.b)]); o.t = b.t; add(o) }
        for c in lv.curves { let o = EObj(.curve, c.points.map(resolve)); o.t = c.t; add(o) }
        for tr in lv.trampolines { let o = EObj(.trampoline, [resolve(tr.a), resolve(tr.b)]); o.power = tr.power; add(o) }
        for sp in lv.spinners {
            let o = EObj(.spinner, [resolve(sp.center)]); o.length = sp.length; o.speed = sp.speed; o.angle = sp.angle; add(o)
        }
        for m in lv.movers {
            let o = EObj(.mover, [resolve(m.a), resolve(m.b)])
            o.length = m.length; o.period = m.period; o.phase = m.phase; o.carries = m.carriesBasket; add(o)
        }
        for pd in lv.pendulums {
            let o = EObj(.pendulum, [resolve(pd.pivot)])
            o.rope = pd.rope; o.length = pd.length; o.amp = pd.amplitude; o.period = pd.period; o.phase = pd.phase; add(o)
        }
        for cv in lv.conveyors { let o = EObj(.conveyor, [resolve(cv.a), resolve(cv.b)]); o.speed = cv.speed; add(o) }
        for g in lv.gates {
            let o = EObj(.gate, [resolve(g.button), resolve(g.door.a), resolve(g.door.b)]); o.angle = g.angle; o.t = g.door.t; add(o)
        }
        for c in lv.crumbles { let o = EObj(.crumble, [resolve(c.a), resolve(c.b)]); o.t = c.t; add(o) }
        for tp in lv.teleports { let o = EObj(.teleport, [resolve(tp.a), resolve(tp.b)]); o.twoWay = tp.twoWay; add(o) }
        for f in lv.fans { let o = EObj(.fan, [resolve(f.a), resolve(f.b)]); o.width = f.width; o.power = f.power; add(o) }
        for ic in lv.ices { let o = EObj(.ice, [resolve(ic.a), resolve(ic.b)]); o.t = ic.t; add(o) }
        for pl in lv.plasticines { let o = EObj(.plasticine, [resolve(pl.a), resolve(pl.b)]); o.t = pl.t; add(o) }
        for h in lv.blackHoles { let o = EObj(.blackHole, [resolve(h.center)]); o.radius = h.radius; add(o) }
        for lz in lv.lasers { let o = EObj(.laser, [resolve(lz.a), resolve(lz.b)]); o.period = lz.period; o.phase = lz.phase; add(o) }
        drawBasket()
        updateTopBar()
    }

    private func add(_ o: EObj) {
        objects.append(o)
        o.node.zPosition = 3
        world.addChild(o.node)
        draw(o)
    }

    // MARK: - Сохранение (точки сцены → LP в долях экрана)

    private func lp(_ q: CGPoint) -> LP {
        func r(_ v: CGFloat) -> CGFloat { (v * 10000).rounded() / 10000 }
        return LP(fx: r(q.x / size.width), fy: r((q.y - floorY) / max(drawTop - floorY, 1)))
    }

    private func makeLevel() -> Level {
        let carrier = objects.contains { $0.kind == .mover && $0.carries }
        func two(_ k: EObj.Kind) -> [EObj] { objects.filter { $0.kind == k } }
        return Level(basketX: (basketX / size.width * 10000).rounded() / 10000,
                     stand: carrier ? 0 : (stand * 10).rounded() / 10,
                     bars: two(.bar).map { Bar(a: lp($0.p[0]), b: lp($0.p[1]), t: $0.t) },
                     curves: two(.curve).map { Curve(points: $0.p.map(lp), t: $0.t) },
                     trampolines: two(.trampoline).map { Trampoline(a: lp($0.p[0]), b: lp($0.p[1]), power: $0.power) },
                     spinners: two(.spinner).map { Spinner(center: lp($0.p[0]), length: $0.length, speed: $0.speed, angle: $0.angle) },
                     movers: two(.mover).map { Mover(a: lp($0.p[0]), b: lp($0.p[1]), length: $0.length, period: $0.period,
                                                     phase: $0.phase, carriesBasket: $0.carries) },
                     pendulums: two(.pendulum).map { Pendulum(pivot: lp($0.p[0]), rope: $0.rope, length: $0.length,
                                                              amplitude: $0.amp, period: $0.period, phase: $0.phase) },
                     conveyors: two(.conveyor).map { Conveyor(a: lp($0.p[0]), b: lp($0.p[1]), speed: $0.speed) },
                     gates: two(.gate).map { Gate(button: lp($0.p[0]), angle: $0.angle, door: Bar(a: lp($0.p[1]), b: lp($0.p[2]), t: $0.t)) },
                     crumbles: two(.crumble).map { Crumble(a: lp($0.p[0]), b: lp($0.p[1]), t: $0.t) },
                     teleports: two(.teleport).map { Teleport(a: lp($0.p[0]), b: lp($0.p[1]), twoWay: $0.twoWay) },
                     fans: two(.fan).map { Fan(a: lp($0.p[0]), b: lp($0.p[1]), width: $0.width, power: $0.power) },
                     ices: two(.ice).map { Ice(a: lp($0.p[0]), b: lp($0.p[1]), t: $0.t) },
                     plasticines: two(.plasticine).map { Plasticine(a: lp($0.p[0]), b: lp($0.p[1]), t: $0.t) },
                     blackHoles: two(.blackHole).map { BlackHole(center: lp($0.p[0]), radius: $0.radius) },
                     lasers: two(.laser).map { Laser(a: lp($0.p[0]), b: lp($0.p[1]), period: $0.period, phase: $0.phase) })
    }

    /// Текст уровня для Levels.swift.
    private func swiftCode(_ lv: Level) -> String {
        func n(_ v: CGFloat) -> String {
            let s = String(format: "%.4f", Double(v))
            var t = s
            while t.contains(".") && (t.hasSuffix("0") || t.hasSuffix(".")) { t.removeLast() }
            return t.isEmpty || t == "-" ? "0" : t
        }
        func p(_ q: LP) -> String { "LP(fx: \(n(q.fx ?? 0)), fy: \(n(q.fy ?? 0)))" }
        var parts = ["basketX: \(n(lv.basketX))", "stand: \(n(lv.stand))",
                     "bars: [" + lv.bars.map { "Bar(a: \(p($0.a)), b: \(p($0.b)), t: \(n($0.t)))" }.joined(separator: ", ") + "]"]
        if !lv.curves.isEmpty { parts.append("curves: [" + lv.curves.map { "Curve(points: [" + $0.points.map(p).joined(separator: ", ") + "], t: \(n($0.t)))" }.joined(separator: ", ") + "]") }
        if !lv.trampolines.isEmpty { parts.append("trampolines: [" + lv.trampolines.map { "Trampoline(a: \(p($0.a)), b: \(p($0.b)), power: \(n($0.power)))" }.joined(separator: ", ") + "]") }
        if !lv.spinners.isEmpty { parts.append("spinners: [" + lv.spinners.map { "Spinner(center: \(p($0.center)), length: \(n($0.length)), speed: \(n($0.speed)), angle: \(n($0.angle)))" }.joined(separator: ", ") + "]") }
        if !lv.movers.isEmpty { parts.append("movers: [" + lv.movers.map { "Mover(a: \(p($0.a)), b: \(p($0.b)), length: \(n($0.length)), period: \(n($0.period)), phase: \(n($0.phase)), carriesBasket: \($0.carriesBasket))" }.joined(separator: ", ") + "]") }
        if !lv.pendulums.isEmpty { parts.append("pendulums: [" + lv.pendulums.map { "Pendulum(pivot: \(p($0.pivot)), rope: \(n($0.rope)), length: \(n($0.length)), amplitude: \(n($0.amplitude)), period: \(n($0.period)), phase: \(n($0.phase)))" }.joined(separator: ", ") + "]") }
        if !lv.conveyors.isEmpty { parts.append("conveyors: [" + lv.conveyors.map { "Conveyor(a: \(p($0.a)), b: \(p($0.b)), speed: \(n($0.speed)))" }.joined(separator: ", ") + "]") }
        if !lv.gates.isEmpty { parts.append("gates: [" + lv.gates.map { "Gate(button: \(p($0.button)), angle: \(n($0.angle)), door: Bar(a: \(p($0.door.a)), b: \(p($0.door.b)), t: \(n($0.door.t))))" }.joined(separator: ", ") + "]") }
        if !lv.crumbles.isEmpty { parts.append("crumbles: [" + lv.crumbles.map { "Crumble(a: \(p($0.a)), b: \(p($0.b)), t: \(n($0.t)))" }.joined(separator: ", ") + "]") }
        if !lv.teleports.isEmpty { parts.append("teleports: [" + lv.teleports.map { "Teleport(a: \(p($0.a)), b: \(p($0.b)), twoWay: \($0.twoWay))" }.joined(separator: ", ") + "]") }
        if !lv.fans.isEmpty { parts.append("fans: [" + lv.fans.map { "Fan(a: \(p($0.a)), b: \(p($0.b)), width: \(n($0.width)), power: \(n($0.power)))" }.joined(separator: ", ") + "]") }
        if !lv.ices.isEmpty { parts.append("ices: [" + lv.ices.map { "Ice(a: \(p($0.a)), b: \(p($0.b)), t: \(n($0.t)))" }.joined(separator: ", ") + "]") }
        if !lv.plasticines.isEmpty { parts.append("plasticines: [" + lv.plasticines.map { "Plasticine(a: \(p($0.a)), b: \(p($0.b)), t: \(n($0.t)))" }.joined(separator: ", ") + "]") }
        if !lv.blackHoles.isEmpty { parts.append("blackHoles: [" + lv.blackHoles.map { "BlackHole(center: \(p($0.center)), radius: \(n($0.radius)))" }.joined(separator: ", ") + "]") }
        if !lv.lasers.isEmpty { parts.append("lasers: [" + lv.lasers.map { "Laser(a: \(p($0.a)), b: \(p($0.b)), period: \(n($0.period)), phase: \(n($0.phase)))" }.joined(separator: ", ") + "]") }
        return "        // \(levelNumber). (из редактора)\n        Level(" + parts.joined(separator: ",\n              ") + "),"
    }

    // MARK: - Рисование препятствий

    private func dashed(line a: CGPoint, _ b: CGPoint, _ pattern: [CGFloat]) -> CGPath {
        let p = CGMutablePath(); p.move(to: a); p.addLine(to: b)
        return p.copy(dashingWithPhase: 0, lengths: pattern)
    }

    private func rect(_ a: CGPoint, _ b: CGPoint, _ t: CGFloat) -> [CGPoint] {
        let len = max(Geo.dist(a, b), 0.001)
        let nx = -(b.y - a.y) / len * t / 2, ny = (b.x - a.x) / len * t / 2
        return [CGPoint(x: a.x - nx, y: a.y - ny), CGPoint(x: b.x - nx, y: b.y - ny),
                CGPoint(x: b.x + nx, y: b.y + ny), CGPoint(x: a.x + nx, y: a.y + ny)]
    }

    private func poly(_ pts: [CGPoint], fill: CGFloat = 0.12, stroke: CGFloat = 0.9, width: CGFloat = 2.5, dash: [CGFloat]? = nil) -> SKShapeNode {
        let path = CGMutablePath(); path.addLines(between: pts); path.closeSubpath()
        let n = SKShapeNode(path: dash.map { path.copy(dashingWithPhase: 0, lengths: $0) } ?? path)
        if dash != nil {
            let f = SKShapeNode(path: path)
            f.fillColor = UIColor.white.withAlphaComponent(fill); f.strokeColor = .clear
            n.addChild(f)
        } else {
            n.fillColor = UIColor.white.withAlphaComponent(fill)
        }
        n.strokeColor = UIColor.white.withAlphaComponent(stroke)
        n.lineWidth = width
        n.lineJoin = .round
        return n
    }

    private func line(_ pts: [CGPoint], alpha: CGFloat, width: CGFloat, dash: [CGFloat]? = nil) -> SKShapeNode {
        let path = CGMutablePath(); path.addLines(between: pts)
        let n = SKShapeNode(path: dash.map { path.copy(dashingWithPhase: 0, lengths: $0) } ?? path)
        n.strokeColor = UIColor.white.withAlphaComponent(alpha)
        n.lineWidth = width
        n.lineCap = .round; n.lineJoin = .round
        return n
    }

    private func circle(_ c: CGPoint, _ r: CGFloat, alpha: CGFloat, width: CGFloat = 2, fill: CGFloat = 0, dash: [CGFloat]? = nil) -> SKShapeNode {
        let path = CGPath(ellipseIn: CGRect(x: c.x - r, y: c.y - r, width: 2 * r, height: 2 * r), transform: nil)
        let n = SKShapeNode(path: dash.map { path.copy(dashingWithPhase: 0, lengths: $0) } ?? path)
        n.strokeColor = UIColor.white.withAlphaComponent(alpha)
        n.fillColor = UIColor.white.withAlphaComponent(fill)
        n.lineWidth = width
        return n
    }

    private func dir(_ deg: CGFloat) -> CGVector { CGVector(dx: cos(deg * .pi / 180), dy: sin(deg * .pi / 180)) }

    /// Кнопка (36×10) в точке p, «смотрит» по углу angle (0 — вверх).
    private func buttonPoly(_ p: CGPoint, angle: CGFloat) -> [CGPoint] {
        let a = angle * .pi / 180, co = cos(a), si = sin(a)
        return [CGPoint(x: -18, y: 0), CGPoint(x: 18, y: 0), CGPoint(x: 18, y: 10), CGPoint(x: -18, y: 10)].map {
            CGPoint(x: p.x + $0.x * co - $0.y * si, y: p.y + $0.x * si + $0.y * co)
        }
    }

    private func draw(_ o: EObj) {
        o.node.removeAllChildren()
        let n = o.node
        switch o.kind {
        case .bar:
            n.addChild(poly(rect(o.p[0], o.p[1], o.t)))
        case .crumble:
            n.addChild(poly(rect(o.p[0], o.p[1], o.t), fill: 0.06, dash: [5, 4]))
        case .curve:
            n.addChild(line(Geo.chaikinOpen(o.p, iterations: 2), alpha: 0.85, width: o.t))
        case .trampoline:
            let a = o.p[0], b = o.p[1]
            n.addChild(poly(rect(a, b, 8), fill: 0.2))
            let len = max(Geo.dist(a, b), 1)
            let down = CGVector(dx: (b.y - a.y) / len, dy: -(b.x - a.x) / len)
            for k in [0.15, 0.5, 0.85] as [CGFloat] {
                let q = CGPoint(x: a.x + (b.x - a.x) * k, y: a.y + (b.y - a.y) * k)
                n.addChild(line([q, CGPoint(x: q.x + down.dx * 34, y: q.y + down.dy * 34)], alpha: 0.5, width: 2, dash: [4, 3]))
            }
        case .spinner:
            let c = o.p[0], d = dir(o.angle), h = o.length / 2
            n.addChild(circle(c, h, alpha: 0.22, width: 1.5, dash: [4, 6]))
            n.addChild(poly(rect(CGPoint(x: c.x - d.dx * h, y: c.y - d.dy * h), CGPoint(x: c.x + d.dx * h, y: c.y + d.dy * h), 10)))
            n.addChild(circle(c, 3.5, alpha: 0.9, fill: 0.9))
            n.addChild(arrowArc(c, r: h + 8, ccw: o.speed > 0))
        case .mover:
            let a = o.p[0], b = o.p[1], h = o.length / 2
            n.addChild(line([a, b], alpha: 0.35, width: 2, dash: [6, 6]))
            n.addChild(poly(rect(CGPoint(x: b.x - h, y: b.y), CGPoint(x: b.x + h, y: b.y), 10), fill: 0.04, stroke: 0.35))
            let s = moverStart(a, b, phase: o.phase)
            n.addChild(poly(rect(CGPoint(x: s.x - h, y: s.y), CGPoint(x: s.x + h, y: s.y), 10)))
        case .pendulum:
            let pv = o.p[0], h = o.length / 2, a = o.amp * .pi / 180
            for side in [-1.0, 1.0] as [CGFloat] {        // крайние положения — бледно
                let th = side * a
                let c = CGPoint(x: pv.x + o.rope * sin(th), y: pv.y - o.rope * cos(th))
                let d = CGVector(dx: cos(th), dy: sin(th))
                n.addChild(poly(rect(CGPoint(x: c.x - d.dx * h, y: c.y - d.dy * h), CGPoint(x: c.x + d.dx * h, y: c.y + d.dy * h), 10),
                                fill: 0.03, stroke: 0.25, width: 1.5))
            }
            let c = CGPoint(x: pv.x, y: pv.y - o.rope)
            n.addChild(line([pv, c], alpha: 0.6, width: 2))
            n.addChild(circle(pv, 4, alpha: 0.9))
            n.addChild(poly(rect(CGPoint(x: c.x - h, y: c.y), CGPoint(x: c.x + h, y: c.y), 10)))
        case .conveyor:
            let a = o.p[0], b = o.p[1]
            n.addChild(poly(rect(a, b, 12), fill: 0.1))
            let len = max(Geo.dist(a, b), 1), d = CGVector(dx: (b.x - a.x) / len, dy: (b.y - a.y) / len)
            let sg: CGFloat = o.speed >= 0 ? 1 : -1
            var s: CGFloat = 14
            while s < len - 8 {
                let q = CGPoint(x: a.x + d.dx * s, y: a.y + d.dy * s)
                let tip = CGPoint(x: q.x + d.dx * 4 * sg, y: q.y + d.dy * 4 * sg)
                n.addChild(line([CGPoint(x: q.x - d.dx * 3 * sg - d.dy * 4, y: q.y - d.dy * 3 * sg + d.dx * 4), tip,
                                 CGPoint(x: q.x - d.dx * 3 * sg + d.dy * 4, y: q.y - d.dy * 3 * sg - d.dx * 4)], alpha: 0.7, width: 1.5))
                s += 22
            }
        case .gate:
            n.addChild(poly(buttonPoly(o.p[0], angle: o.angle), fill: 0.5))
            n.addChild(poly(rect(o.p[1], o.p[2], o.t), fill: 0.25, dash: [3, 3]))
            let m = CGPoint(x: (o.p[1].x + o.p[2].x) / 2, y: (o.p[1].y + o.p[2].y) / 2)
            n.addChild(line([o.p[0], m], alpha: 0.18, width: 1.5, dash: [2, 6]))     // связь кнопки с дверью
        case .ice:
            n.addChild(poly(rect(o.p[0], o.p[1], o.t), fill: 0.08, stroke: 0.75, width: 2))
            let len = max(Geo.dist(o.p[0], o.p[1]), 1)
            var s: CGFloat = 10
            while s < len - 6 {       // блики
                let t = s / len
                let q = CGPoint(x: o.p[0].x + (o.p[1].x - o.p[0].x) * t, y: o.p[0].y + (o.p[1].y - o.p[0].y) * t)
                n.addChild(line([CGPoint(x: q.x - 3, y: q.y - 3), CGPoint(x: q.x + 3, y: q.y + 3)], alpha: 0.7, width: 1.5))
                s += 18
            }
        case .plasticine:
            n.addChild(poly(rect(o.p[0], o.p[1], o.t), fill: 0.38, stroke: 0.9, width: 3))
        case .fan:
            // как в игре: корпус «анфас» с решёткой и лопастями, раструб, еле видные струйки
            let a = o.p[0], b = o.p[1], len = max(Geo.dist(a, b), 1)
            let d = CGVector(dx: (b.x - a.x) / len, dy: (b.y - a.y) / len), nrm = CGVector(dx: -d.dy, dy: d.dx)
            let w = o.width / 2
            let zone = [CGPoint(x: a.x + nrm.dx * w, y: a.y + nrm.dy * w), CGPoint(x: b.x + nrm.dx * w, y: b.y + nrm.dy * w),
                        CGPoint(x: b.x - nrm.dx * w, y: b.y - nrm.dy * w), CGPoint(x: a.x - nrm.dx * w, y: a.y - nrm.dy * w)]
            n.addChild(poly(zone, fill: 0.02, stroke: 0.2, width: 1.2, dash: [5, 6]))     // граница зоны — только в редакторе
            let R = min(max(o.width * 0.38, 16), 30)
            func at(_ u: CGFloat, _ v: CGFloat) -> CGPoint { CGPoint(x: a.x + d.dx * u + nrm.dx * v, y: a.y + d.dy * u + nrm.dy * v) }
            n.addChild(line([at(-R * 0.9, R * 0.85), at(2, w)], alpha: 0.55, width: 2))      // раструб
            n.addChild(line([at(-R * 0.9, -R * 0.85), at(2, -w)], alpha: 0.55, width: 2))
            let count = max(4, Int(o.width / 14))
            for k in 0..<count {                                                         // струйки
                let v = (CGFloat(k) / CGFloat(count - 1) - 0.5) * o.width * 0.85
                var u: CGFloat = 8 + CGFloat(k % 2) * 18
                while u < len - 26 {
                    n.addChild(line([at(u, v), at(u + 13, v + (k % 2 == 0 ? 3 : -3)), at(u + 26, v)], alpha: 0.2, width: 1.2))
                    u += 52
                }
            }
            let face = at(-R, 0)
            let blades = SKSpriteNode(texture: fanTextures(R).blades)
            blades.position = face
            blades.zRotation = fanSpin
            blades.run(.repeatForever(.rotate(byAngle: -2 * .pi, duration: 0.5)))
            n.addChild(blades)
            let housing = SKSpriteNode(texture: fanTextures(R).housing)
            housing.position = face
            n.addChild(housing)
        case .blackHole:
            let key = Int(o.radius.rounded())
            let tex = holeCache[key] ?? Chalk.blackHoleTexture(radius: CGFloat(key), seed: 9901)
            holeCache[key] = tex
            let disk = SKSpriteNode(texture: tex)
            disk.position = o.p[0]
            disk.run(.repeatForever(.rotate(byAngle: -2 * .pi, duration: 5)))
            n.addChild(disk)
        case .laser:
            // корпус позади точки a, красный луч до b (пунктиром — если мигает), кружок-цель в b
            let a = o.p[0], b = o.p[1], len = max(Geo.dist(a, b), 1)
            let d = CGVector(dx: (b.x - a.x) / len, dy: (b.y - a.y) / len)
            n.addChild(poly(rect(CGPoint(x: a.x - d.dx * 24, y: a.y - d.dy * 24), a, 16), fill: 0.3))
            let bp = CGMutablePath(); bp.move(to: a); bp.addLine(to: b)
            let beam = SKShapeNode(path: o.period > 0 ? bp.copy(dashingWithPhase: 0, lengths: [10, 7]) : bp)
            beam.strokeColor = UIColor(red: 1, green: 0.25, blue: 0.2, alpha: 0.9)
            beam.lineWidth = 3
            beam.lineCap = .round
            n.addChild(beam)
            n.addChild(circle(a, 4.5, alpha: 0.95, fill: 0.9))
            n.addChild(circle(b, 6, alpha: 0.35, width: 1.5, dash: [2, 3]))
        case .teleport:
            n.addChild(line([o.p[0], o.p[1]], alpha: 0.2, width: 1.5, dash: [3, 7]))
            n.addChild(circle(o.p[0], 24, alpha: 0.85, width: 2.5, fill: 0.06))
            n.addChild(circle(o.p[0], 10, alpha: 0.6, width: 2))
            n.addChild(circle(o.p[1], 24, alpha: 0.85, width: 2.5, fill: 0.06))
            for k in 0..<8 {
                let d = dir(CGFloat(k) * 45 + 10)
                n.addChild(line([CGPoint(x: o.p[1].x + d.dx * 5, y: o.p[1].y + d.dy * 5),
                                 CGPoint(x: o.p[1].x + d.dx * 13, y: o.p[1].y + d.dy * 13)], alpha: 0.7, width: 2))
            }
        }
        // выделение: ручки
        if case .object(let i)? = selection, i < objects.count, objects[i] === o {
            for h in handles(o) {
                let isRot = h.id >= 100
                n.addChild(circle(h.pos, 10, alpha: 0.95, width: 2, fill: isRot ? 0.15 : 0.4))
                if isRot { n.addChild(arrowArc(h.pos, r: 5, ccw: true)) }
            }
        }
        if o.carries { drawBasket() }
    }

    private func arrowArc(_ c: CGPoint, r: CGFloat, ccw: Bool) -> SKShapeNode {
        let p = CGMutablePath()
        let a0: CGFloat = ccw ? 0.3 : 2.8, a1: CGFloat = ccw ? 2.6 : 0.5
        p.addArc(center: c, radius: r, startAngle: a0, endAngle: a1, clockwise: !ccw)
        let tip = CGPoint(x: c.x + r * cos(a1), y: c.y + r * sin(a1))
        let back = a1 + (ccw ? -0.45 : 0.45)
        p.move(to: tip); p.addLine(to: CGPoint(x: c.x + (r + 3) * cos(back), y: c.y + (r + 3) * sin(back)))
        p.move(to: tip); p.addLine(to: CGPoint(x: c.x + (r - 3) * cos(back), y: c.y + (r - 3) * sin(back)))
        let n = SKShapeNode(path: p)
        n.strokeColor = UIColor.white.withAlphaComponent(0.4)
        n.lineWidth = 1.5
        n.lineCap = .round
        return n
    }

    // MARK: - Корзина

    private var carrier: EObj? { objects.first { $0.kind == .mover && $0.carries } }

    /// Низ корзины: на ездящей полке (в начале пути) или на стойке.
    private var basketBase: CGPoint {
        if let m = carrier {
            let s = moverStart(m.p[0], m.p[1], phase: m.phase)
            return CGPoint(x: s.x, y: s.y + 5 + 0.5)
        }
        return CGPoint(x: basketX, y: floorY + stand + 0.5)
    }

    private func drawBasket() {
        basketNode.removeAllChildren()
        let base = basketBase
        let anchor = CGPoint(x: 0.5, y: Chalk.basketPad / (bh + 2 * Chalk.basketPad))
        for front in [false, true] {
            let s = SKSpriteNode(texture: Chalk.basketTexture(w: bw, h: bh, bottom: bb, front: front))
            s.anchorPoint = anchor
            s.position = base
            s.zPosition = front ? 1 : 0
            basketNode.addChild(s)
        }
        if carrier == nil && stand > 0 {
            let barW = (bb + 24) / 2
            let t = line([CGPoint(x: base.x, y: floorY), CGPoint(x: base.x, y: base.y - 7)], alpha: 0.8, width: 4)
            basketNode.addChild(t)
            basketNode.addChild(poly([CGPoint(x: base.x - barW / 2, y: base.y - 7.5), CGPoint(x: base.x + barW / 2, y: base.y - 7.5),
                                      CGPoint(x: base.x + barW / 2, y: base.y - 0.5), CGPoint(x: base.x - barW / 2, y: base.y - 0.5)], fill: 0.3))
        }
        if selection == .basket {
            let r = CGRect(x: base.x - bw / 2 - 6, y: base.y - 6, width: bw + 12, height: bh + 12)
            let sel = SKShapeNode(path: CGPath(rect: r, transform: nil).copy(dashingWithPhase: 0, lengths: [5, 5]))
            sel.strokeColor = UIColor.white.withAlphaComponent(0.8)
            sel.lineWidth = 1.5
            sel.zPosition = 2
            basketNode.addChild(sel)
        }
    }

    // MARK: - Ручки

    private struct Handle { let pos: CGPoint; let id: Int }   // id ≥ 100 — поворот

    private func center(_ a: CGPoint, _ b: CGPoint) -> CGPoint { CGPoint(x: (a.x + b.x) / 2, y: (a.y + b.y) / 2) }

    private func rotateHandlePos(_ a: CGPoint, _ b: CGPoint) -> CGPoint {
        let c = center(a, b), len = max(Geo.dist(a, b), 1)
        return CGPoint(x: c.x - (b.y - a.y) / len * 32, y: c.y + (b.x - a.x) / len * 32)
    }

    private func handles(_ o: EObj) -> [Handle] {
        switch o.kind {
        case .bar, .crumble, .trampoline, .conveyor, .mover, .ice, .plasticine, .fan, .laser:
            return [Handle(pos: o.p[0], id: 0), Handle(pos: o.p[1], id: 1), Handle(pos: rotateHandlePos(o.p[0], o.p[1]), id: 100)]
        case .curve:
            return o.p.indices.map { Handle(pos: o.p[$0], id: $0) }
        case .spinner:
            let d = dir(o.angle)
            return [Handle(pos: CGPoint(x: o.p[0].x + d.dx * o.length / 2, y: o.p[0].y + d.dy * o.length / 2), id: 0)]
        case .pendulum:
            let c = CGPoint(x: o.p[0].x, y: o.p[0].y - o.rope)
            return [Handle(pos: c, id: 0), Handle(pos: CGPoint(x: c.x + o.length / 2, y: c.y), id: 1)]
        case .gate:
            let up = dir(o.angle + 90)
            return [Handle(pos: o.p[1], id: 1), Handle(pos: o.p[2], id: 2), Handle(pos: rotateHandlePos(o.p[1], o.p[2]), id: 100),
                    Handle(pos: CGPoint(x: o.p[0].x + up.dx * 28, y: o.p[0].y + up.dy * 28), id: 101)]
        case .teleport:
            return [Handle(pos: o.p[0], id: 0), Handle(pos: o.p[1], id: 1)]
        case .blackHole:
            return [Handle(pos: CGPoint(x: o.p[0].x + o.radius, y: o.p[0].y), id: 0)]
        }
    }

    // MARK: - Попадание пальцем

    /// part: у кнопки с дверью 0 — кнопка, 1 — дверь; у остальных 0.
    private func hitObject(_ p: CGPoint) -> (Int, part: Int)? {
        for i in objects.indices.reversed() {
            let o = objects[i]
            switch o.kind {
            case .bar, .crumble, .trampoline, .conveyor, .ice, .plasticine:
                if Geo.segmentDistance(p, o.p[0], o.p[1]) < max(o.t, 12) / 2 + 10 { return (i, 0) }
            case .laser:
                if Geo.segmentDistance(p, o.p[0], o.p[1]) < 14 { return (i, 0) }
            case .fan:
                if Geo.segmentDistance(p, o.p[0], o.p[1]) < o.width / 2 { return (i, 0) }
            case .curve:
                for k in 1..<o.p.count where Geo.segmentDistance(p, o.p[k - 1], o.p[k]) < o.t / 2 + 10 { return (i, 0) }
            case .spinner:
                if Geo.dist(p, o.p[0]) < o.length / 2 + 6 { return (i, 0) }
            case .mover:
                let s = moverStart(o.p[0], o.p[1], phase: o.phase)
                if Geo.segmentDistance(p, o.p[0], o.p[1]) < 14 || abs(p.y - s.y) < 14 && abs(p.x - s.x) < o.length / 2 + 6 { return (i, 0) }
            case .pendulum:
                let c = CGPoint(x: o.p[0].x, y: o.p[0].y - o.rope)
                if Geo.segmentDistance(p, o.p[0], c) < 12 || (abs(p.y - c.y) < 14 && abs(p.x - c.x) < o.length / 2 + 6) { return (i, 0) }
            case .gate:
                if Geo.dist(p, o.p[0]) < 26 { return (i, 0) }
                if Geo.segmentDistance(p, o.p[1], o.p[2]) < o.t / 2 + 10 { return (i, 1) }
            case .teleport:
                if Geo.dist(p, o.p[0]) < 28 || Geo.dist(p, o.p[1]) < 28 { return (i, 0) }
            case .blackHole:
                if Geo.dist(p, o.p[0]) < o.radius + 6 { return (i, 0) }
            }
        }
        return nil
    }

    private func hitBasket(_ p: CGPoint) -> Bool {
        let b = basketBase
        return CGRect(x: b.x - bw / 2 - 6, y: b.y - 8, width: bw + 12, height: bh + 16).contains(p)
    }

    // MARK: - Касания

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard let p = touches.first?.location(in: self) else { return }
        lastTouch = p
        drag = nil
        if dialog != nil { tapDialog(p); return }
        if editorMenu != nil { tapMenu(p); return }
        if hit(menuButton, p) { openMenu(); return }
        if Geo.dist(p, exitButton.position) < 28 { askExit(); return }
        if !deleteButton.isHidden && hit(deleteButton, p) { deleteSelected(); return }
        if !directionButton.isHidden && hit(directionButton, p) { flipDirection(); return }

        // сначала — ручки выделенного
        if case .object(let i)? = selection, i < objects.count {
            if let h = handles(objects[i]).min(by: { Geo.dist($0.pos, p) < Geo.dist($1.pos, p) }), Geo.dist(h.pos, p) < 20 {
                drag = .handle(i, id: h.id)
                return
            }
        }
        if let h = hitObject(p) {
            let i = h.0, part = h.part
            select(.object(i))
            let o = objects[i]
            if o.kind == .teleport {      // у телепорта тащим тот портал, на который нажали
                drag = .handle(i, id: Geo.dist(p, o.p[0]) <= Geo.dist(p, o.p[1]) ? 0 : 1)
            } else {
                drag = .body(i, part: part)
            }
            return
        }
        if hitBasket(p) { select(.basket); drag = .basket; return }
        select(nil)
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard let p = touches.first?.location(in: self), let d = drag else { return }
        let dx = p.x - lastTouch.x, dy = p.y - lastTouch.y
        lastTouch = p
        switch d {
        case .basket:
            if let m = carrier {
                m.p = m.p.map { CGPoint(x: $0.x + dx, y: $0.y + dy) }
                draw(m)
            } else {
                basketX = min(max(basketX + dx, bw / 2 + edgeInset), size.width - bw / 2 - edgeInset)
                stand = min(max(stand + dy, 0), drawTop - floorY - bh - 40)
                if stand < 4 { stand = 0 }
            }
            drawBasket()
        case let .body(i, part):
            let o = objects[i]
            let idx: [Int] = o.kind == .gate ? (part == 0 ? [0] : [1, 2]) : Array(o.p.indices)
            for k in idx { o.p[k] = CGPoint(x: o.p[k].x + dx, y: o.p[k].y + dy) }
            draw(o)
        case let .handle(i, id):
            moveHandle(objects[i], id: id, to: p)
            draw(objects[i])
        }
        dirty = true
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) { drag = nil }
    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) { drag = nil }

    /// Прилипание к стенкам и полу.
    private func snap(_ p: CGPoint) -> CGPoint {
        var q = p
        if q.x < edgeInset + 8 { q.x = edgeInset } else if q.x > size.width - edgeInset - 8 { q.x = size.width - edgeInset }
        if abs(q.y - floorY) < 6 { q.y = floorY }
        return q
    }

    /// Угол, близкий к кратному 15°, — ровно (горизонталь, вертикаль, 45° …).
    private func snapAngle(_ deg: CGFloat, step: CGFloat = 15, tol: CGFloat = 3) -> CGFloat {
        let r = (deg / step).rounded() * step
        return abs(deg - r) < tol ? r : deg
    }

    /// Конец i двухточечного препятствия — к пальцу; наклон прилипает к 0°/45°/90°.
    private func moveEnd(_ o: EObj, _ i: Int, _ j: Int, to p: CGPoint) {
        var q = snap(p)
        let other = o.p[j]
        let len = Geo.dist(q, other)
        if len > 1 {
            let ang = snapAngle(atan2(q.y - other.y, q.x - other.x) * 180 / .pi, step: 45, tol: 4)
            let d = dir(ang)
            if q.x != edgeInset && q.x != size.width - edgeInset { q = CGPoint(x: other.x + d.dx * len, y: other.y + d.dy * len) }
        }
        o.p[i] = q
    }

    private func rotatePair(_ o: EObj, _ i: Int, _ j: Int, to p: CGPoint) {
        let c = center(o.p[i], o.p[j]), half = Geo.dist(o.p[i], o.p[j]) / 2
        let ang = snapAngle(atan2(p.y - c.y, p.x - c.x) * 180 / .pi - 90)
        let d = dir(ang)
        o.p[i] = CGPoint(x: c.x - d.dx * half, y: c.y - d.dy * half)
        o.p[j] = CGPoint(x: c.x + d.dx * half, y: c.y + d.dy * half)
    }

    private func moveHandle(_ o: EObj, id: Int, to p: CGPoint) {
        switch o.kind {
        case .bar, .crumble, .trampoline, .conveyor, .mover, .ice, .plasticine, .fan, .laser:
            if id == 100 { rotatePair(o, 0, 1, to: p) } else { moveEnd(o, id, 1 - id, to: p) }
        case .curve:
            o.p[id] = snap(p)
        case .spinner:
            let c = o.p[0]
            o.length = min(max(2 * Geo.dist(p, c), 40), 300)
            o.angle = snapAngle(atan2(p.y - c.y, p.x - c.x) * 180 / .pi)
        case .pendulum:
            let pv = o.p[0]
            if id == 0 { o.rope = max(30, pv.y - p.y) } else { o.length = min(max(2 * (p.x - pv.x), 30), 260) }
        case .gate:
            if id == 100 { rotatePair(o, 1, 2, to: p) }
            else if id == 101 { o.angle = snapAngle(atan2(p.y - o.p[0].y, p.x - o.p[0].x) * 180 / .pi - 90, step: 90, tol: 12) }
            else { moveEnd(o, id, id == 1 ? 2 : 1, to: p) }
        case .teleport:
            o.p[id] = p
        case .blackHole:
            o.radius = min(max(Geo.dist(p, o.p[0]), 14), 70)
        }
    }

    private func select(_ s: Sel?) {
        let old = selection
        selection = s
        if case .object(let i)? = old, i < objects.count { draw(objects[i]) }
        if case .object(let i)? = s, i < objects.count { draw(objects[i]) }
        if old == .basket || s == .basket { drawBasket() }
        updateTopBar()
    }

    /// Вертушка — по/против часовой, лента — в другую сторону.
    private func flipDirection() {
        guard case .object(let i)? = selection, i < objects.count else { return }
        let o = objects[i]
        if o.kind == .laser {                 // у лазера кнопка переключает мигание
            o.period = o.period > 0 ? 0 : 3
            draw(o)
            dirty = true
            toast(o.period > 0 ? "Лазер мигает (3 с)" : "Лазер горит постоянно")
            return
        }
        guard o.kind == .spinner || o.kind == .conveyor else { return }
        o.speed = -o.speed
        draw(o)
        dirty = true
        if o.kind == .spinner { toast(o.speed > 0 ? "Против часовой" : "По часовой") } else { toast("Лента — в другую сторону") }
    }

    private func updateTopBar() {
        let sel = selection != nil && selection != .basket
        deleteButton.isHidden = !sel
        if case .object(let i)? = selection, i < objects.count, [.spinner, .conveyor, .laser].contains(objects[i].kind) {
            directionButton.isHidden = false
        } else {
            directionButton.isHidden = true
        }
        titleLabel.isHidden = sel
        let name = "Уровень \(levelNumber)" + (LevelOverrides.has(levelNumber) ? " (изменён)" : "")
        titleLabel.texture = Chalk.textTexture(name, fontSize: 18)
        titleLabel.size = titleLabel.texture!.size()
    }

    private func deleteSelected() {
        guard case .object(let i)? = selection, i < objects.count else { return }
        let o = objects[i]
        if o.carries {          // удаляем полку с корзиной — корзина остаётся там, где стояла
            let b = basketBase
            basketX = b.x
            stand = max(0, b.y - floorY - 0.5)
        }
        objects.remove(at: i)
        o.node.removeFromParent()
        selection = nil
        dirty = true
        drawBasket()
        updateTopBar()
    }

    // MARK: - Меню «Добавить»

    private func openMenu() {
        let W = size.width
        let root = SKNode()
        root.zPosition = 80
        let dim = SKSpriteNode(color: UIColor.black.withAlphaComponent(0.35), size: size)
        dim.anchorPoint = .zero
        root.addChild(dim)

        let c = CGPoint(x: W / 2, y: floorY + (drawTop - floorY) * 0.55)
        let items: [(String, () -> Void)] = [
            ("Палка", { [unowned self] in self.addNew(.bar, [CGPoint(x: c.x - 60, y: c.y), CGPoint(x: c.x + 60, y: c.y)]) }),
            ("Изогнутая палка", { [unowned self] in
                let arc: [(CGFloat, CGFloat)] = [(-70, -20), (-35, 10), (0, 20), (35, 10), (70, -20)]
                self.addNew(.curve, arc.map { CGPoint(x: c.x + $0.0, y: c.y + $0.1) }) }),
            ("Крошащийся брусок", { [unowned self] in self.addNew(.crumble, [CGPoint(x: c.x - 55, y: c.y), CGPoint(x: c.x + 55, y: c.y)]) }),
            ("Батут", { [unowned self] in self.addNew(.trampoline, [CGPoint(x: c.x - 40, y: c.y), CGPoint(x: c.x + 40, y: c.y)]) }),
            ("Вертушка", { [unowned self] in self.addNew(.spinner, [c]) }),
            ("Ездящая полка", { [unowned self] in self.addNew(.mover, [CGPoint(x: c.x - 70, y: c.y), CGPoint(x: c.x + 70, y: c.y)]) }),
            ("Маятник", { [unowned self] in self.addNew(.pendulum, [CGPoint(x: c.x, y: c.y + 120)]) }),
            ("Транспортёр", { [unowned self] in self.addNew(.conveyor, [CGPoint(x: c.x - 70, y: c.y), CGPoint(x: c.x + 70, y: c.y)]) }),
            ("Кнопка и дверь", { [unowned self] in
                self.addNew(.gate, [CGPoint(x: c.x - 80, y: c.y - 5), CGPoint(x: c.x - 10, y: c.y + 40), CGPoint(x: c.x + 90, y: c.y + 40)]) }),
            ("Телепорт", { [unowned self] in self.addNew(.teleport, [CGPoint(x: c.x - 70, y: c.y), CGPoint(x: c.x + 70, y: c.y)]) }),
            ("Вентилятор", { [unowned self] in self.addNew(.fan, [CGPoint(x: c.x - 80, y: c.y), CGPoint(x: c.x + 80, y: c.y)]) }),
            ("Лёд", { [unowned self] in      // чуть под углом — чтобы было видно, что соскальзывает
                let d = self.dir(-8)
                self.addNew(.ice, [CGPoint(x: c.x - d.dx * 65, y: c.y - d.dy * 65), CGPoint(x: c.x + d.dx * 65, y: c.y + d.dy * 65)]) }),
            ("Пластилин", { [unowned self] in self.addNew(.plasticine, [CGPoint(x: c.x - 60, y: c.y), CGPoint(x: c.x + 60, y: c.y)]) }),
            ("Чёрная дыра", { [unowned self] in self.addNew(.blackHole, [c]) }),
            ("Лазер", { [unowned self] in self.addNew(.laser, [CGPoint(x: c.x - 90, y: c.y), CGPoint(x: c.x + 90, y: c.y)]) }),
            ("—", {}),
            ("▶ Проверить уровень", { [unowned self] in self.playTest() }),
            ("Скопировать код уровня", { [unowned self] in
                ChalkPlatform.copyToPasteboard(self.swiftCode(self.makeLevel()))
                self.toast("Код уровня скопирован") }),
            ("Вернуть исходный уровень", { [unowned self] in
                LevelOverrides.remove(self.levelNumber)
                EditorSession.draft = nil
                self.load()
                self.toast("Возвращён исходный уровень") }),
        ]
        let topY = menuButton.position.y - 24
        // строки ужимаются, чтобы меню влезло по высоте даже на маленьком экране
        let rowH: CGFloat = min(36, (topY - floorY - 20) / CGFloat(items.count)), pw: CGFloat = min(250, W - 32)
        let ph = CGFloat(items.count) * rowH + 16
        let panel = SKNode()
        panel.position = CGPoint(x: SafeArea.insets.leading + 16 + pw / 2, y: topY - ph / 2)
        panel.addChild(SKSpriteNode(color: Chalk.board, size: CGSize(width: pw - 6, height: ph - 6)))
        panel.addChild(SKSpriteNode(texture: Chalk.roundedRectTexture(size: CGSize(width: pw, height: ph), radius: 14, seed: 903)))
        root.addChild(panel)
        menuRows = []
        for (k, item) in items.enumerated() {
            let y = ph / 2 - 8 - rowH * (CGFloat(k) + 0.5)
            if item.0 == "—" {
                panel.addChild(line([CGPoint(x: -pw / 2 + 16, y: y), CGPoint(x: pw / 2 - 16, y: y)], alpha: 0.25, width: 1.5))
                continue
            }
            let row = SKNode()
            row.position = CGPoint(x: 0, y: y)
            let label = SKSpriteNode(texture: Chalk.textTexture(item.0, fontSize: min(18, rowH * 0.52)))
            label.anchorPoint = CGPoint(x: 0, y: 0.5)
            label.position = CGPoint(x: -pw / 2 + 18, y: 0)
            row.addChild(label)
            let hitArea = SKSpriteNode(color: .clear, size: CGSize(width: pw - 12, height: rowH - 2))
            row.addChild(hitArea)
            panel.addChild(row)
            menuRows.append((row, item.1))
        }
        root.alpha = 0
        root.run(.fadeIn(withDuration: 0.12))
        addChild(root)
        editorMenu = root
    }

    private func tapMenu(_ p: CGPoint) {
        guard let root = editorMenu else { return }
        let rows = menuRows
        closeMenu(root)
        for r in rows {
            guard let parent = r.node.parent else { continue }
            if r.node.calculateAccumulatedFrame().insetBy(dx: 0, dy: -1).contains(parent.convert(p, from: self)) {
                r.action()
                return
            }
        }
    }

    private func closeMenu(_ root: SKNode) {
        editorMenu = nil
        menuRows = []
        root.run(.sequence([.fadeOut(withDuration: 0.1), .removeFromParent()]))
    }

    private func addNew(_ kind: EObj.Kind, _ pts: [CGPoint]) {
        let o = EObj(kind, pts)
        switch kind {
        case .spinner: o.length = 100; o.speed = 1.6
        case .mover: o.length = 90; o.period = 4
        case .pendulum: o.rope = 150; o.length = 80; o.amp = 22; o.period = 3
        case .conveyor: o.speed = 120
        case .plasticine: o.t = 12
        case .fan: o.width = 70; o.power = 1
        case .laser: o.period = 0; o.phase = 0
        default: break
        }
        add(o)
        select(.object(objects.count - 1))
        dirty = true
    }

    // MARK: - Проверка уровня

    private func playTest() {
        EditorSession.draft = (levelNumber, makeLevel())
        guard let view = view else { return }
        let g = GameScene(size: ChalkPlatform.sceneSize(view))
        g.scaleMode = ChalkPlatform.scaleMode
        g.editorTest = (levelNumber, makeLevel())
        view.presentScene(g, transition: .fade(with: .black, duration: 0.35))
    }

    // MARK: - Выход

    private func askExit() {
        guard dirty else { EditorSession.draft = nil; Nav.showTitle(from: self); return }
        let W = size.width, H = size.height
        let root = SKNode()
        root.zPosition = 90
        let dim = SKSpriteNode(color: UIColor.black.withAlphaComponent(0.55), size: size)
        dim.anchorPoint = .zero
        root.addChild(dim)
        let pw = min(W - 40, 330), ph: CGFloat = 230
        let panel = SKNode()
        panel.position = CGPoint(x: W / 2, y: H / 2)
        panel.addChild(SKSpriteNode(color: Chalk.board, size: CGSize(width: pw - 8, height: ph - 8)))
        panel.addChild(SKSpriteNode(texture: Chalk.roundedRectTexture(size: CGSize(width: pw, height: ph), radius: 18, seed: 904)))
        let t = SKSpriteNode(texture: Chalk.textTexture("Сохранить уровень?", fontSize: 24))
        t.position = CGPoint(x: 0, y: 72)
        panel.addChild(t)
        let sub = SKSpriteNode(texture: Chalk.textTexture("«Сбросить» — забыть изменения", fontSize: 15))
        sub.position = CGPoint(x: 0, y: 40)
        sub.alpha = 0.7
        panel.addChild(sub)
        let bw2 = (pw - 60) / 2
        let save = textButton("Сохранить", fontSize: 19, seed: 905, width: bw2)
        save.position = CGPoint(x: bw2 / 2 + 10, y: -18)
        let discard = textButton("Сбросить", fontSize: 19, seed: 906, width: bw2)
        discard.position = CGPoint(x: -bw2 / 2 - 10, y: -18)
        let cancel = textButton("Отмена", fontSize: 17, seed: 907, width: pw - 40)
        cancel.position = CGPoint(x: 0, y: -78)
        cancel.alpha = 0.75
        [save, discard, cancel].forEach { panel.addChild($0) }
        root.addChild(panel)
        dialogButtons = [
            (save, { [unowned self] in
                if LevelOverrides.set(self.levelNumber, self.makeLevel()) {
                    LevelOverrides.pendingNotice = "Уровень \(self.levelNumber) сохранён"
                    EditorSession.draft = nil
                    Nav.showTitle(from: self)
                } else {
                    self.closeDialog()
                    self.toast("Не удалось сохранить уровень")
                } }),
            (discard, { [unowned self] in EditorSession.draft = nil; Nav.showTitle(from: self) }),
            (cancel, { [unowned self] in self.closeDialog() }),
        ]
        root.alpha = 0
        root.run(.fadeIn(withDuration: 0.15))
        addChild(root)
        dialog = root
    }

    private func tapDialog(_ p: CGPoint) {
        for b in dialogButtons where hit(b.node, p) { b.action(); return }
    }

    private func closeDialog() {
        dialog?.run(.sequence([.fadeOut(withDuration: 0.12), .removeFromParent()]))
        dialog = nil
        dialogButtons = []
    }

    // MARK: - Мелочи

    private func textButton(_ text: String, fontSize: CGFloat, seed: UInt64, width: CGFloat? = nil) -> SKNode {
        let label = SKSpriteNode(texture: Chalk.textTexture(text, fontSize: fontSize))
        let w = width ?? label.size.width + 24
        let n = SKNode()
        n.addChild(SKSpriteNode(texture: Chalk.buttonTexture(size: CGSize(width: w, height: 40), seed: seed)))
        n.addChild(label)
        return n
    }

    private func hit(_ n: SKNode, _ p: CGPoint) -> Bool {
        guard let parent = n.parent else { return false }
        return n.calculateAccumulatedFrame().insetBy(dx: -6, dy: -6).contains(parent.convert(p, from: self))
    }

    private func toast(_ text: String) {
        let t = SKSpriteNode(texture: Chalk.textTexture(text, fontSize: 18))
        t.position = CGPoint(x: size.width / 2, y: drawTop - 40)
        t.zPosition = 95
        addChild(t)
        t.run(.sequence([.wait(forDuration: 1.4), .fadeOut(withDuration: 0.3), .removeFromParent()]))
    }
}
