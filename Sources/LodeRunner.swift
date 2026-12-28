import Cocoa

// MARK: - Lode Runner («Передохни»)
//
// Классика: собрать всё золото, убегая от охранников, потом подняться по появившейся лестнице на самый верх.
// Бегун умеет копать ямы в кирпичной кладке слева и справа от себя (пробел); охранник, упавший в яму, на время
// выбывает; яма через несколько секунд зарастает. Уровни составлены для этой игры.
//   '#' кирпич (копается)  '@' бетон  'X' ловушка (выглядит как кирпич, но проваливается)
// Бонусы и события уровня — LodeBonus.swift и расширение LodeView в конце файла; рисование — LodeArt.swift.
//   'H' лестница  'S' скрытая лестница  '-' канат  '$' золото  '&' бегун  '0' охранник

private let lodeLevels: [[String]] = [
    [
        "                S           ",
        "                S           ",
        "                S      $    ",
        "###H#####@#H#@##############",
        "   H       H                ",
        "   H       H                ",
        "   H       H$0              ",
        "#######H###########@H#####H#",
        "       H            H     H ",
        "       H            H     H ",
        "     0 H        $  $H     H0",
        "##H######@##H######@##H#@###",
        "  H         H         H     ",
        "  H         H         H     ",
        "  H $       H$      & H  $ $",
        "@@@@@@@@@@@@@@@@@@@@@@@@@@@@"
    ],
    [
        "         S                  ",
        "         S                  ",
        "         S                  ",
        "         S                  ",
        "##H############H############",
        "  H            H            ",
        "  H            H            ",
        "  H     0      H        0   ",
        "##H###########H#######@##@##",
        "  H           H             ",
        "  H           H             ",
        "0 H$  $       H$    $     $ ",
        "#######H########H#####H#@###",
        "       H        H     H     ",
        " $     H    & $ H     H     ",
        "@@@@@@@@@@@@@@@@@@@@@@@@@@@@"
    ],
    [
        "                  S         ",
        "                  S         ",
        "              $0  S         ",
        "##@H#####H#####X#H#####@####",
        "   H     H       H          ",
        " $ H   0 H $     H  $       ",
        "##@#X#H@####@####H####X###H#",
        "      H          H        H ",
        "      H      $   H        H ",
        "#########H########@H####@#@#",
        "         H         H        ",
        " $       H   $     H0 $    $",
        "#######H######X#########H###",
        "       H                H   ",
        "       H       &        H   ",
        "@@@@@@@@@@@@@@@@@@@@@@@@@@@@"
    ],
    [
        "        S                   ",
        "        S                   ",
        "        S $            0 $  ",
        "#H#########@#######@#H##@#@#",
        " H                   H      ",
        " H      0     $      H      ",
        "##@##H#######H##@######@#X##",
        "     H       H              ",
        "   $ H       H              ",
        "####H######@##@X@X####H#####",
        "    H                 H     ",
        "    H0             $  H     ",
        "#H##########@####H@#####@###",
        " H               H          ",
        " H$ $          $&H$         ",
        "@@@@@@@@@@@@@@@@@@@@@@@@@@@@"
    ],
    [
        "                         S  ",
        "                         S  ",
        "  $             $       $S  ",
        "###@##@######H##@###H#####@#",
        "             H      H       ",
        "          $  H      H       ",
        "##H#@#X#@@##H###@####H###@#@",
        "  H         H        H      ",
        "0$H$        H        H  0   ",
        "##########H#######H#########",
        "          H       H         ",
        "          H       H     0   ",
        "##@#######H######@#####H####",
        "          H            H    ",
        "  $ $  &  H$     $     H   $",
        "@@@@@@@@@@@@@@@@@@@@@@@@@@@@"
    ],
    [
        "   S                        ",
        "   S                        ",
        "   S                        ",
        "###@##@####H#X#########X#H##",
        "           H             H  ",
        "0    $     H $     $     H $",
        "###@######H#########@H##@##@",
        "          H          H      ",
        "      $$  H  0     $ H      ",
        "#####H##@##XH##@######H#@###",
        "     H      H         H     ",
        "     H      H  0$     H $   ",
        "#@###@####X###H##@###@H@@###",
        "              H       H     ",
        "  $    $      H$     &H $   ",
        "@@@@@@@@@@@@@@@@@@@@@@@@@@@@"
    ],
    [
        "       S                    ",
        "       S                    ",
        "    $  S      $         $   ",
        "###H#####HX##@###@#@####@H##",
        "   H     H               H  ",
        "   H   0 H   $           H  ",
        "##H@###@@#@@@#@#H#####@#@###",
        "  H             H           ",
        "0 H$    0    $  H           ",
        "##########H@##@#XH####H#####",
        "          H      H    H     ",
        "  $  $    H  $   H    H     ",
        "#H#########H@######@#H#@###@",
        " H         H         H      ",
        "$H    $ $ $H  &      H    $ ",
        "@@@@@@@@@@@@@@@@@@@@@@@@@@@@"
    ],
    [
        "           S                ",
        "           S                ",
        "  $        S  $    $        ",
        "##########H##X############H#",
        "       $ 0H  $       $    H ",
        "@##H####H############@#@####",
        "   H    H                   ",
        " $ H $  H                   ",
        "#######H######@X#####H######",
        "       H             H      ",
        "       H    $0       H$     ",
        "##H#######@@#####X#@#H######",
        "  H                  H      ",
        "  H                  H      ",
        "  H        $ $0   $  H   &  ",
        "@@@@@@@@@@@@@@@@@@@@@@@@@@@@"
    ],
    [
        "            S               ",
        "            S               ",
        "     $      S      $        ",
        "#@#####@H######H@###########",
        "        H      H            ",
        "   $    H      H  $         ",
        "##@#######H###@#@H####H#####",
        "          H      H    H     ",
        "    $$    H$ $   H    H   0$",
        "@H###@X#####@#######@@###H##",
        " H                       H  ",
        " H            $ $       0H0 ",
        "###@###H#@###H#######H@#####",
        "       H     H       H      ",
        "   &   H     H     $$H    $ ",
        "@@@@@@@@@@@@@@@@@@@@@@@@@@@@"
    ],
    [
        "                S           ",
        "                S           ",
        "       $  $     S   $$   $  ",
        "@###H###################HX##",
        " $0 H     0 $           H $ ",
        "##@#X##@#@@#@#H#@#@#####H###",
        "              H         H   ",
        "          $   H $       H$  ",
        "##@##@H###X##@H#@#####@@#@##",
        "      H       H             ",
        " $    H       H             ",
        "###H####@#########H####@##@#",
        "   H              H         ",
        "   H              H         ",
        "$ $H          & $ H    0 $  ",
        "@@@@@@@@@@@@@@@@@@@@@@@@@@@@"
    ],
    [
        "                S           ",
        "                S           ",
        "                S$  $  0   $",
        "#@####H#X##H####@####@#@#H##",
        "      H    H             H  ",
        "      H    H             H  ",
        " $ 0 $H    H      $    $ H$ ",
        "##H@#@########H###@##@##H###",
        "  H           H         H   ",
        "  H           H         H   ",
        "  H$   $    $ H  $   $$ H   ",
        "#@#######H##########@####H##",
        "         H               H  ",
        "         H               H  ",
        "    &    H$            0 H $",
        "@@@@@@@@@@@@@@@@@@@@@@@@@@@@"
    ],
    [
        "     S                      ",
        "     S                      ",
        " $   S$$    $  $   $   $  $ ",
        "##@H@#@#@H######H###########",
        "   H  $  H      H           ",
        "#####H######X####H@##@@#X@##",
        "     H           H          ",
        "    $H           H $        ",
        "########X####HX#####H#####@#",
        "             H      H       ",
        "    0 $$     H0     H     0$",
        "#####H###X########H#@#######",
        "     H            H         ",
        "     H            H         ",
        "$ &  H$       $   H     $   ",
        "@@@@@@@@@@@@@@@@@@@@@@@@@@@@"
    ],
    [
        "                 S          ",
        "                 S          ",
        "  $    0         S   $      ",
        "#@@#@#######HX##X#########H@",
        " $    $     H0 $   $      H ",
        "#@#####H#####@@##H####@##@##",
        "       H         H          ",
        "    $ $H$        H    $  $$ ",
        "###H####@X#########@H#@@###@",
        "   H                H       ",
        " $ H                H$$     ",
        "####H#####@H####X#######@@##",
        "    H      H                ",
        "    H      H                ",
        "  $ H $ 0$ H            &   ",
        "@@@@@@@@@@@@@@@@@@@@@@@@@@@@"
    ],
    [
        "           S                ",
        "           S                ",
        "$  $    0  S             $  ",
        "#H######@#@@H@############H#",
        " H          H             H ",
        " H  $   $   H     $ $  $ $H$",
        "##XH#@######H@######X####@##",
        "   H        H               ",
        "   H        H         $   0 ",
        "########@####@#H#######@#H##",
        "               H         H  ",
        "$ $$           H   $   $ H  ",
        "@#@####H#######@HX######H@@#",
        "       H        H       H   ",
        "       H   &$   H $   0$H  $",
        "@@@@@@@@@@@@@@@@@@@@@@@@@@@@"
    ],
    [
        "   S                        ",
        "   S                        ",
        " 0 S$   $ $       $      $  ",
        "###@###@@H###@H########@H###",
        "         H    H         H   ",
        "         H    H         H   ",
        "    $$$$ H$$ 0H  $$    $H$  ",
        "@H############@##@#@#H###@##",
        " H                   H      ",
        " H                   H      ",
        " H       $$          H 0    ",
        "##########@#H@@##H##@#@@###@",
        "            H    H          ",
        "            H    H          ",
        "   $ & $    H    H      $$  ",
        "@@@@@@@@@@@@@@@@@@@@@@@@@@@@"
    ]
]

/// Простые синтезированные звуки (без файлов): WAV собирается в памяти
private enum LodeSound {
    case dig, gold, ladder, done, dead
    private static var cache: [Int: NSSound] = [:]

    /// (частота Гц, длительность с, шум 0…1) — ноты подряд; частота может плавно меняться к `to`
    private static func notes(_ k: LodeSound) -> [(f: Double, to: Double, d: Double, noise: Double)] {
        switch k {
        case .dig:    return [(180, 90, 0.14, 0.6)]
        case .gold:   return [(988, 988, 0.05, 0), (1319, 1319, 0.09, 0)]
        case .ladder: return [(392, 392, 0.09, 0), (523, 523, 0.09, 0), (659, 659, 0.09, 0), (784, 784, 0.09, 0), (1047, 1047, 0.16, 0)]
        case .done:   return [(523, 523, 0.12, 0), (659, 659, 0.12, 0), (784, 784, 0.12, 0), (1047, 1047, 0.30, 0)]
        case .dead:   return [(440, 440, 0.12, 0), (370, 370, 0.12, 0), (294, 294, 0.12, 0), (220, 110, 0.45, 0.15)]
        }
    }

    private static func wav(_ k: LodeSound) -> Data {
        let rate = 22050.0
        var samples = [Int16]()
        var phase = 0.0
        for n in notes(k) {
            let count = Int(n.d * rate)
            for i in 0..<count {
                let u = Double(i) / Double(count)
                let f = n.f + (n.to - n.f) * u
                phase += 2 * Double.pi * f / rate
                let tone = sin(phase) > 0 ? 1.0 : -1.0                 // прямоугольная волна — как в старых играх
                let noise = Double.random(in: -1...1)
                let v = (tone * (1 - n.noise) + noise * n.noise) * 0.22 * min(1, (1 - u) * 6)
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
        let key = LodeSound.index(self)
        if LodeSound.cache[key] == nil { LodeSound.cache[key] = NSSound(data: LodeSound.wav(self)) }
        guard let s = LodeSound.cache[key] else { return }
        LodeSound.warming.remove(key)
        s.stop()
        s.volume = 1
        s.play()
    }

    private static var warming = Set<Int>()

    /// Заранее собирает все звуки и «прогревает» аудиосистему беззвучным запуском, чтобы первый настоящий звук не подвешивал игру
    static func warmUp() {
        for k in [LodeSound.dig, .gold, .ladder, .done, .dead] {
            let key = index(k)
            if cache[key] == nil { cache[key] = NSSound(data: wav(k)) }
            guard let s = cache[key] else { continue }
            warming.insert(key)
            s.volume = 0
            s.play()
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                if warming.contains(key) { warming.remove(key); s.stop(); s.volume = 1 }
            }
        }
    }

    private static func index(_ k: LodeSound) -> Int {
        switch k { case .dig: return 0; case .gold: return 1; case .ladder: return 2; case .done: return 3; case .dead: return 4 }
    }
}

final class LodeView: NSView {
    override var isFlipped: Bool { return true }
    override var acceptsFirstResponder: Bool { return true }

    // MARK: Параметры
    private let cols = 28, rows = 16
    private let ts: CGFloat = 28
    private let fx: CGFloat = 24, fy: CGFloat = 64
    private let baseTick = 0.30               // один шаг бегуна — одна клетка (≈ 3 клетки в секунду)
    private var tickDur = 0.30                // длина текущего шага: бонусы её меняют, но только с нового шага
    private let holeLife = 23
    private let escapeTicks = 9

    private enum State { case playing, paused, dying, levelDone, over }

    private struct Actor {
        var x = 0, y = 0
        var px: CGFloat = 0, py: CGFloat = 0     // клетка на прошлом шаге (для плавного движения)
        var face = 1
        var phase = 0
        var gold = false
        var carry = 0
        var trapped = 0
        var wait = 0
        var sx = 0, sy = 0
        var prog = 0.0                           // доля пройденного шага, 0…1 (у каждого охранника свой ход)
        var stuck = 0.0                          // в капкане, секунды
        var fast = 0.0                           // «Охота»: быстрый, секунды
        var extra = 0.0                          // лишний охранник, исчезнет через столько секунд
        var bonus: LodeBonus?                    // подобрал бонус; выпадет, когда охранник погибнет в яме
        var bonusLeft = 0.0
    }

    /// Состояние поля для машины времени
    private struct Snap {
        let tiles: [[Character]], runner: Actor, guards: [Actor], holes: [Int: Int], temps: [Int: LodeTemp]
        let revealed: Bool, exitCells: Set<Int>, score: Int, coins: [Int: Double], traps: Set<Int>
    }

    // MARK: Состояние
    private var tiles: [[Character]] = [] { didSet { sceneImage = nil } }     // поле изменилось — перерисовать готовую картинку
    private var backImage: CGImage?              // фон пещеры
    private var sceneImage: CGImage?             // фон вместе с плитками
    private var imageScale: CGFloat = 0
    private var lamps: [(x: Int, y: Int)] = []
    private var sparks: [LodeSpark] = []
    private var exitCells: Set<Int> = []         // лестница к выходу
    private var revealTime = 0.0
    private var artTime = 0.0
    private var theme: LodeTheme { return LodeTheme.all[levelIdx % LodeTheme.all.count] }
    private var runner = Actor()
    private var guards: [Actor] = []
    private var holes: [Int: Int] = [:]
    private var digTimer = 0, digX = 0, digY = 0
    private var digReq = 0
    private var turnKey: UInt16?                // нажата клавиша в обратную сторону: ждём, короткое это нажатие или удержание
    private var turnTime = 0.0
    private var digBonus = 0.0                  // копание на 50% быстрее: после раскопки следующий такт приходит раньше
    private var held: [UInt16] = []
    private var latched: UInt16?                 // быстрое нажатие: клавиша отпущена до такта, но направление не теряется
    private var revealed = false
    private var tickCount = 0
    private var acc = 0.0
    private var guardDur: Double { return levelIdx < 3 ? 0.55 : (levelIdx < 4 ? 0.45 : (levelIdx < 8 ? 0.40 : 0.34)) }
    private var dyingLeft = 0.0

    // бонусы
    private var effects: [LodeBonus: Double] = [:]
    private var stock: [LodeBonus: Int] = [:]        // запас и инструменты; остаются на следующий уровень, теряются с жизнью
    private var selected: LodeBonus?
    private var drop: LodeDrop?
    private var dropWait = 12.0
    private var temps: [Int: LodeTemp] = [:]
    private var traps: Set<Int> = []
    private var lure: (x: Int, y: Int, left: Double)?
    private var clone: Actor?
    private var cloneLeft = 0.0
    private var coins: [Int: Double] = [:]           // лишнее золото «Золотого дождя»: для выхода не нужно
    private var holeAcc = 0.0
    private var magnetWait = 0.0
    private var grace = 0.0                          // неуязвимость сразу после щита или возврата во времени
    private var history: [Snap] = []
    private var historyWait = 0.0
    private var rewindPending = false
    private var flash = 0.0
    private var beam: (x1: CGFloat, x2: CGFloat, y: CGFloat, left: Double)?
    private var hint = "", hintT = 0.0
    // события уровня
    private var eventWait = 30.0
    private var flightT = 0.0, unstableT = 0.0
    private var banner: LodeEvent?
    private var bannerT = 0.0
    private var levelIdx = 0
    private var lives = 5
    private var score = 0
    private var state: State = .playing
    private var autoPaused = false
    private var timer: Timer?
    private var lastT: CFTimeInterval = 0
    private var recs: GameRecordsPanel?
    private let recsRect = NSRect(x: 832, y: 66, width: 190, height: 442)

    private let newBtn = NSRect(x: 24, y: 14, width: 130, height: 34)
    private let pauseBtn = NSRect(x: 164, y: 14, width: 110, height: 34)

    override init(frame: NSRect) {
        super.init(frame: frame)
        recs = GameRecordsPanel(key: "lode.records", host: self)
        recs?.onFinish = { [weak self] in self?.newGame() }
        resumeOrNewGame()
        state = .paused                // при запуске игра стоит на паузе, пока не нажмут любую клавишу
        autoPaused = false
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    // MARK: Уровень

    private func makeActor(_ x: Int, _ y: Int) -> Actor {
        var a = Actor()
        a.x = x; a.y = y; a.px = CGFloat(x); a.py = CGFloat(y); a.sx = x; a.sy = y
        return a
    }

    private func loadLevel() {
        saveProgress()
        let lv = lodeLevels[levelIdx % lodeLevels.count]
        tiles = []
        guards = []
        holes = [:]
        defer { if levelIdx < 3 && guards.count >= 3 { guards.removeLast() } }     // первые уровни легче: на одного охранника меньше
        for (y, row) in lv.enumerated() {
            var line: [Character] = []
            for (x, ch) in row.enumerated() {
                switch ch {
                case "&":
                    runner = makeActor(x, y)
                    line.append(" ")
                case "0":
                    guards.append(makeActor(x, y))
                    line.append(" ")
                default:
                    line.append(ch)
                }
            }
            while line.count < cols { line.append(" ") }
            tiles.append(line)
        }
        revealed = false
        exitCells = []
        sparks = []
        backImage = nil
        placeLamps()
        digTimer = 0
        digReq = 0
        tickCount = 0
        acc = 0
        resetBonuses()
        state = .playing
        autoPaused = false
        needsDisplay = true
    }

    /// Фонари под потолком: только в пустых клетках под стеной и не слишком часто
    private func placeLamps() {
        lamps = []
        for x in 1..<(cols - 1) {
            for y in 1..<(rows - 1) where tiles[y][x] == " " && isWall(x, y - 1) && LodeArt.hash(x, y, seed + 40) > 0.9 {
                if lamps.count < 7 && !lamps.contains(where: { abs($0.x - x) + abs($0.y - y) < 7 }) { lamps.append((x: x, y: y)) }
            }
        }
    }

    private var seed: Int { return (levelIdx % lodeLevels.count) * 17 + 3 }
    /// Для рисунка: обманный кирпич неотличим от обычного
    private func isWall(_ x: Int, _ y: Int) -> Bool { let t = tile(x, y); return t == "#" || t == "@" || t == "X" }

    // MARK: Частицы

    private func burst(_ x: CGFloat, _ y: CGFloat, _ n: Int, _ color: LodeRGB, speed: CGFloat, size: CGFloat = 2, gravity: CGFloat = 260, up: CGFloat = 0, life: CGFloat = 0.6) {
        for _ in 0..<n {
            let a = CGFloat.random(in: 0...(2 * .pi)), v = speed * CGFloat.random(in: 0.3...1)
            let l = life * CGFloat.random(in: 0.6...1.1)
            sparks.append(LodeSpark(x: x + CGFloat.random(in: -5...5), y: y + CGFloat.random(in: -4...4), vx: cos(a) * v, vy: sin(a) * v - up,
                                    life: l, full: l, size: size * CGFloat.random(in: 0.6...1.3),
                                    color: color.mul(CGFloat.random(in: 0.8...1.2)), gravity: gravity, text: nil))
        }
    }

    private func floatText(_ s: String, _ x: Int, _ y: Int) {
        sparks.append(LodeSpark(x: CGFloat(x) * ts + ts / 2, y: CGFloat(max(1, y)) * ts, vx: 0, vy: -34, life: 0.9, full: 0.9, size: 14, color: .gold, gravity: 0, text: s))
    }

    private func moveSparks(_ dt: Double) {
        let d = CGFloat(dt)
        for i in sparks.indices {
            sparks[i].life -= d
            sparks[i].vy += sparks[i].gravity * d
            sparks[i].x += sparks[i].vx * d
            sparks[i].y += sparks[i].vy * d
        }
        sparks.removeAll { $0.life <= 0 }
    }

    // MARK: Сохранение прогресса (уровень, жизни, очки) — переживает закрытие окна и выход из программы

    private func saveProgress() {
        let d = UserDefaults.standard
        d.set(levelIdx, forKey: "lode.level")
        d.set(lives, forKey: "lode.lives")
        d.set(score, forKey: "lode.score")
    }

    private func clearProgress() {
        let d = UserDefaults.standard
        d.removeObject(forKey: "lode.level")
        d.removeObject(forKey: "lode.lives")
        d.removeObject(forKey: "lode.score")
    }

    private func resumeOrNewGame() {
        let d = UserDefaults.standard
        if d.object(forKey: "lode.lives") != nil, d.integer(forKey: "lode.lives") > 0 {
            levelIdx = max(0, d.integer(forKey: "lode.level"))
            lives = d.integer(forKey: "lode.lives")
            score = max(0, d.integer(forKey: "lode.score"))
            loadLevel()
            startTimer()
        } else {
            newGame()
        }
    }

    private func newGame() {
        recs?.cancel()
        levelIdx = 0
        lives = 5
        score = 0
        stock = [:]
        loadLevel()
        startTimer()
    }

    private func startTimer() {
        if timer != nil { return }
        lastT = CACurrentMediaTime()
        let t = Timer(timeInterval: 1.0 / 60.0, repeats: true) { [weak self] _ in self?.frame60() }
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    private func stopTimer() {
        timer?.invalidate()
        timer = nil
    }

    func autoPause() {
        turnKey = nil
        held.removeAll()
        digReq = 0
        if state == .playing {
            state = .paused
            autoPaused = true
            needsDisplay = true
        }
        stopTimer()
    }

    func resume() {
        startTimer()
        if state == .paused && autoPaused {
            state = .playing
            autoPaused = false
            needsDisplay = true
        }
    }

    private func togglePause() {
        if state == .playing {
            state = .paused
            autoPaused = false
        } else if state == .paused {
            state = .playing
            autoPaused = false
        }
        needsDisplay = true
    }

    private func frame60() {
        let now = CACurrentMediaTime()
        let dt = min(0.1, now - lastT)
        lastT = now
        if state != .paused {
            artTime += dt
            if revealed { revealTime += dt }
            moveSparks(dt)
        }
        switch state {
        case .playing:
            updateWorld(dt)
            acc += dt
            if let tk = turnKey {
                if !held.contains(tk) { turnKey = nil }                       // короткое нажатие: только разворот
                else if now - turnTime >= 0.11 {                              // удержание: бежим сразу, без паузы
                    turnKey = nil
                    latched = tk
                    acc = max(acc, tickDur)
                }
            }
            while acc >= tickDur && state == .playing && !rewindPending {
                acc -= tickDur
                tick()
                acc += digBonus; digBonus = 0
            }
            if !on(.freeze) {
                for i in guards.indices where state == .playing {
                    guards[i].prog += dt / guardStep(i)
                    if guards[i].prog >= 1 {
                        guards[i].prog = min(guards[i].prog - 1, 0.5)
                        guards[i].px = CGFloat(guards[i].x); guards[i].py = CGFloat(guards[i].y)
                        stepGuard(i)
                    }
                }
            }
            if state == .playing { checkTouch() }
            if rewindPending { rewind() }
        case .dying:
            dyingLeft -= dt
            if dyingLeft <= 0 {
                stock = [:]
                if lives <= 0 { gameOver() } else { loadLevel() }
            }
        default:
            break
        }
        needsDisplay = true
    }

    private func gameOver() {
        state = .over
        clearProgress()
        if score > 0 { recs?.beginEntry(score: score, in: recsRect) }
    }

    // MARK: Поле

    private func tile(_ x: Int, _ y: Int) -> Character {
        if x < 0 || x >= cols || y < 0 || y >= rows { return "@" }
        return tiles[y][x]
    }

    private func isSolid(_ c: Character) -> Bool { return c == "#" || c == "@" || c == "B" }

    private func idx(_ x: Int, _ y: Int) -> Int { return y * cols + x }

    private func guardAt(_ x: Int, _ y: Int, except: Int? = nil) -> Int? {
        for i in guards.indices where i != except && guards[i].wait == 0 && guards[i].x == x && guards[i].y == y {
            return i
        }
        return nil
    }

    /// Стоит ли на месте (не падает): лестница, канат, твёрдое снизу или голова охранника снизу
    private func supported(_ x: Int, _ y: Int, ignoring gi: Int? = nil) -> Bool {
        let t = tile(x, y)
        if t == "H" || t == "-" { return true }
        let b = tile(x, y + 1)
        if isSolid(b) || b == "H" { return true }
        if guardAt(x, y + 1, except: gi) != nil { return true }
        return false
    }

    private var goldOnField: Int {
        var n = 0
        for row in tiles { for c in row where c == "$" { n += 1 } }
        return n + guards.filter { $0.gold }.count
    }

    private func checkReveal() {
        if revealed || goldOnField > 0 { return }
        revealed = true
        revealTime = 0
        LodeSound.ladder.play()
        for y in 0..<rows { for x in 0..<cols where tiles[y][x] == "S" || temps[idx(x, y)]?.orig == "S" {
            if temps[idx(x, y)] != nil { temps[idx(x, y)]?.orig = "H" } else { tiles[y][x] = "H" }
            exitCells.insert(idx(x, y))
            burst((CGFloat(x) + 0.5) * ts, (CGFloat(y) + 0.5) * ts, 7, .gold, speed: 60, gravity: 30, life: 1.2)
        } }
    }

    // MARK: Шаг игры

    private func currentDir() -> (Int, Int) {
        if turnKey != nil { return (0, 0) }
        for k in (held.isEmpty ? (latched.map { [$0] } ?? []) : held).reversed() {
            switch k {
            case 123, 0: return (-1, 0)
            case 124, 2: return (1, 0)
            case 126, 13: return (0, -1)
            case 125, 1: return (0, 1)
            default: break
            }
        }
        return (0, 0)
    }

    private func tick() {
        defer { latched = nil }
        tickCount += 1
        tickDur = stepTime()
        runner.px = CGFloat(runner.x); runner.py = CGFloat(runner.y)
        stepRunner()
        stepClone()
    }

    private func die() {
        if state != .playing || rewindPending { return }
        if stock[.time] != nil && !history.isEmpty { rewindPending = true; return }      // машина времени спасает сама
        state = .dying
        LodeSound.dead.play()
        let cx = (CGFloat(runner.x) + 0.5) * ts, cy = (CGFloat(runner.y) + 0.5) * ts
        burst(cx, cy, 16, LodeLook.runner.suit, speed: 130, up: 60, life: 0.9)
        burst(cx, cy, 8, LodeLook.runner.hat, speed: 130, up: 60, life: 0.9)
        dyingLeft = 1.2
        lives -= 1
        saveProgress()
    }

    private func updateHoles() {
        for (k, left) in Array(holes) {
            if left <= 1 {
                let x = k % cols, y = k / cols
                holes[k] = nil
                tiles[y][x] = "#"
                if runner.x == x && runner.y == y && !on(.phantom) { die() }
                for i in guards.indices where guards[i].wait == 0 && guards[i].x == x && guards[i].y == y {
                    score += 75
                    floatText("+75", x, y)
                    burst((CGFloat(x) + 0.5) * ts, (CGFloat(y) + 0.3) * ts, 14, LodeLook.guardian.suit, speed: 110, up: 70)
                    if let b = guards[i].bonus, drop == nil, tile(x, y - 1) == " " { drop = LodeDrop(x: x, y: y - 1, bonus: b, life: 10) }
                    respawn(i)
                }
            } else {
                holes[k] = left - 1
            }
        }
    }

    private func respawn(_ i: Int) {
        var cand: [(Int, Int)] = []
        for y in 0..<min(rows, 9) {
            for x in 0..<cols where tiles[y][x] == " " && isSolid(tile(x, y + 1))
                && !(runner.x == x && runner.y == y) && guardAt(x, y, except: i) == nil {
                cand.append((x, y))
            }
        }
        let p = cand.randomElement() ?? (guards[i].sx, guards[i].sy)
        guards[i].x = p.0; guards[i].y = p.1
        guards[i].px = CGFloat(p.0); guards[i].py = CGFloat(p.1)
        guards[i].trapped = 0
        guards[i].gold = false
        guards[i].carry = 0
        guards[i].wait = 6
        guards[i].prog = 0
        guards[i].stuck = 0
        guards[i].bonus = nil
        checkReveal()
    }

    private func openHole(_ x: Int, _ y: Int) {
        if tile(x, y) != "#" { return }
        tiles[y][x] = " "
        burst((CGFloat(x) + 0.5) * ts, (CGFloat(y) + 0.4) * ts, 16, theme.brick, speed: 90, size: 2.6, gravity: 420, up: 90, life: 0.7)
        var life = Double(levelIdx < 3 ? holeLife + 6 : holeLife)
        if on(.acid) { life *= 3 }
        if unstableT > 0 { life *= Double.random(in: 0.5...1.7) }
        holes[idx(x, y)] = Int(life)
    }

    private func moveRunner(_ x: Int, _ y: Int) {
        runner.x = x; runner.y = y
        runner.phase += 1
        if tile(x, y) == "$" { collectGold(x, y) }
        if revealed && y == 0 {
            score += 1500
            LodeSound.done.play()
            state = .levelDone
            for k in 0..<5 { burst(CGFloat(cols) * ts * (CGFloat(k) + 0.5) / 5, 150, 26, k % 2 == 0 ? .gold : theme.lamp, speed: 220, size: 2.4, gravity: 150, up: 60, life: 2.2) }
            UserDefaults.standard.set(levelIdx + 1, forKey: "lode.level")      // при выходе на экране «Уровень пройден» продолжим со следующего
            UserDefaults.standard.set(score, forKey: "lode.score")
        }
    }

    private func stepRunner() {
        if digTimer > 0 {
            digTimer -= 1
            if digTimer == 0 { finishDig(); digBonus = tickDur * 2.0 / 3.0 }
            return
        }
        let x = runner.x, y = runner.y
        if !runnerSupported() {
            if y + 1 < rows && !isSolid(tile(x, y + 1)) { moveRunner(x, y + 1) }
            return
        }
        if digReq != 0 {
            let d = digReq
            digReq = 0
            let tx = x + d
            runner.face = d
            if on(.lock) {
                say(LodeBonus.lock)
            } else if canOpen(tx, y + 1) && tile(x, y) != "-" {
                digX = tx
                digY = y + 1
                LodeSound.dig.play()
                if stock[.pick] != nil && !on(.heavyDig) {        // золотая кирка: яма сразу
                    spend(.pick)
                    finishDig()
                    return
                }
                digTimer = on(.heavyDig) ? 4 : 1
                if digTimer == 1 { digBonus = tickDur * 0.5 }     // копать быстрее: начало раскопки занимает полтакта
                burst((CGFloat(tx) + 0.5) * ts, CGFloat(y + 1) * ts, 9, theme.brick, speed: 70, gravity: 420, up: 90, life: 0.5)
                return
            }
        }
        let (dx, dy) = currentDir()
        if dx != 0 {
            runner.face = dx
            let tx = x + dx
            if holes[idx(x, y)] != nil {
                // яма: можно выбраться на край
                if !isSolid(tile(tx, y - 1)) && isSolid(tile(tx, y)) && guardAt(tx, y - 1) == nil {
                    moveRunner(tx, y - 1)
                }
                return
            }
            if tx >= 0 && tx < cols && !runnerBlocked(tx, y) {
                if let gi = guardAt(tx, y), guards[gi].trapped > 0 { return }
                moveRunner(tx, y)
            }
        } else if dy < 0 {
            if (tile(x, y) == "H" || (tile(x, y) == "#" && on(.phantom))) && y > 0 && !runnerBlocked(x, y - 1) { moveRunner(x, y - 1) }
        } else if dy > 0 {
            if y + 1 < rows && !runnerBlocked(x, y + 1) {
                if let gi = guardAt(x, y + 1), guards[gi].trapped > 0 { return }
                moveRunner(x, y + 1)
            }
        }
    }

    // MARK: Охранники

    private func graphNeighbors(_ x: Int, _ y: Int) -> [(Int, Int)] {
        var r: [(Int, Int)] = []
        let t = tile(x, y)
        let b = tile(x, y + 1)
        let head = guardAt(x, y + 1) != nil                 // внизу стоит охранник (в яме): по его голове можно бежать
        let sup = t == "H" || t == "-" || b == "H" || isSolid(b) || head
        if !sup {
            if y + 1 < rows && !isSolid(b) { r.append((x, y + 1)) }
            return r
        }
        for dx in [-1, 1] {
            let nx = x + dx
            if nx >= 0 && nx < cols && !isSolid(tile(nx, y)) { r.append((nx, y)) }
        }
        if t == "H" && y > 0 && !isSolid(tile(x, y - 1)) { r.append((x, y - 1)) }
        if y + 1 < rows && !isSolid(b) && !head { r.append((x, y + 1)) }
        return r
    }

    /// Первая клетка кратчайшего пути охранника к бегуну (поиск в ширину по клеткам поля)
    private func nextStep(_ i: Int) -> (Int, Int)? {
        let sx = guards[i].x, sy = guards[i].y
        let (tx, ty) = goal(for: i)
        if sx == tx && sy == ty { return nil }
        let start = idx(sx, sy), finish = idx(tx, ty)
        var prev = [Int](repeating: -1, count: cols * rows)
        prev[start] = start
        var queue = [start]
        var head = 0
        var found = false
        while head < queue.count {
            let cur = queue[head]
            head += 1
            if cur == finish { found = true; break }
            for (nx, ny) in graphNeighbors(cur % cols, cur / cols) {
                let k = idx(nx, ny)
                if prev[k] == -1 {
                    prev[k] = cur
                    queue.append(k)
                }
            }
        }
        if !found { return nil }
        var k = finish
        while prev[k] != start { k = prev[k] }
        return (k % cols, k / cols)
    }

    private func moveGuard(_ i: Int, _ x: Int, _ y: Int) {
        if x != guards[i].x { guards[i].face = x > guards[i].x ? 1 : -1 }
        guards[i].x = x; guards[i].y = y
        guards[i].phase += 1
        if traps.contains(idx(x, y)) {
            traps.remove(idx(x, y))
            guards[i].stuck = 15
            LodeSound.dig.play()
        }
        if let d = drop, d.x == x, d.y == y, guards[i].bonus == nil, guards[i].extra == 0, Bool.random() {
            guards[i].bonus = d.bonus                       // опередил бегуна
            guards[i].bonusLeft = 25
            drop = nil
        }
        if !guards[i].gold && guards[i].extra == 0 && tile(x, y) == "$" {
            tiles[y][x] = " "
            guards[i].gold = true
            guards[i].carry = 0
        }
        // упал в яму: роняет золото на край и застревает
        if holes[idx(x, y)] != nil && tile(x, y) == " " {
            guards[i].trapped = 1
            if guards[i].gold {
                guards[i].gold = false
                if tile(x, y - 1) == " " { tiles[y - 1][x] = "$" }
                checkReveal()
            }
            return
        }
        if guards[i].gold {
            guards[i].carry += 1
            if guards[i].carry > 12 && tile(x, y) == " " && (tile(x, y + 1) == "#" || tile(x, y + 1) == "@") {
                tiles[y][x] = "$"
                guards[i].gold = false
                guards[i].carry = 0
            }
        }
    }

    private func climbOut(_ i: Int) {
        let g = guards[i]
        let dir = runner.x >= g.x ? 1 : -1
        for d in [dir, -dir] {
            let tx = g.x + d, ty = g.y - 1
            if tx >= 0 && tx < cols && !isSolid(tile(tx, ty)) && isSolid(tile(tx, g.y)) && guardAt(tx, ty, except: i) == nil {
                guards[i].trapped = 0
                guards[i].x = tx; guards[i].y = ty
                guards[i].face = d
                return
            }
        }
    }

    private func stepGuard(_ i: Int) {
        if guards[i].wait > 0 { guards[i].wait -= 1; return }
        if guards[i].stuck > 0 { return }
        if guards[i].trapped > 0 {
            guards[i].trapped += 1
            if guards[i].trapped > (levelIdx < 3 ? escapeTicks + 4 : escapeTicks) { climbOut(i) }
            return
        }
        let g = guards[i]
        if !supported(g.x, g.y, ignoring: i) {
            if g.y + 1 < rows && !isSolid(tile(g.x, g.y + 1)) { moveGuard(i, g.x, g.y + 1) }
            return
        }
        let aim = goal(for: i)
        var target = nextStep(i)
        if flightT > 0 {
            // «Побег»: туда, где от бегуна дальше
            target = graphNeighbors(g.x, g.y).max(by: { far($0, runner.x, runner.y) < far($1, runner.x, runner.y) })
        } else if target == nil {
            // пути нет: просто идём в сторону цели по горизонтали
            let d = aim.0 > g.x ? 1 : (aim.0 < g.x ? -1 : 0)
            if d != 0 && !isSolid(tile(g.x + d, g.y)) { target = (g.x + d, g.y) }
        } else if !on(.curse) && Int.random(in: 0..<10) == 0 {
            let opts = graphNeighbors(g.x, g.y).filter { $0.1 == g.y }
            if let o = opts.randomElement() { target = o }
        }
        if let t = target, guardAt(t.0, t.1, except: i) == nil || (t.0 == runner.x && t.1 == runner.y) {
            moveGuard(i, t.0, t.1)
        }
    }

    /// Касание считается по тому, что видно на экране: охранник должен реально дойти до бегуна
    private func checkTouch() {
        if on(.freeze) || grace > 0 { return }
        let t = CGFloat(min(1, acc / tickDur))
        let rx = runner.px + (CGFloat(runner.x) - runner.px) * t
        let ry = runner.py + (CGFloat(runner.y) - runner.py) * t
        for g in guards where g.wait == 0 && g.trapped == 0 && g.stuck <= 0 {
            let tg = CGFloat(min(1, g.prog))
            let gx = g.px + (CGFloat(g.x) - g.px) * tg
            let gy = g.py + (CGFloat(g.y) - g.py) * tg
            if abs(gx - rx) < 0.6 && abs(gy - ry) < 0.6 {
                if on(.shield) {
                    effects[.shield] = nil
                    grace = 2
                    LodeSound.dig.play()
                    burst((rx + 0.5) * ts, (ry + 0.5) * ts, 18, LodeBonus.shield.color, speed: 150, gravity: 0)
                    return
                }
                die()
                return
            }
        }
    }

    // MARK: Ввод

    override func keyDown(with e: NSEvent) {
        if e.isARepeat { return }
        let k = e.keyCode
        if state == .levelDone {
            levelIdx += 1
            loadLevel()
            return
        }
        if state == .paused {                           // любая клавиша снимает паузу (P — только снимает, а не ставит заново)
            togglePause()
            if k == 35 || k == 14 || k == 12 { return }
        }
        switch k {
        case 35:
            togglePause()
            return
        case 14:                      // E: применить выбранный бонус
            useTool()
            return
        case 12:                      // Q: следующий бонус
            nextTool()
            return
        case 49:                      // пробел: копать в ту сторону, куда смотрит бегун
            digReq = runner.face >= 0 ? 1 : -1
            turnKey = nil; latched = nil
            kick(0.25)
            return
        case 123, 124, 125, 126, 0, 1, 2, 13:
            if state == .playing, digTimer == 0, holes[idx(runner.x, runner.y)] == nil, runnerSupported() {
                let d = (k == 123 || k == 0) ? -1 : ((k == 124 || k == 2) ? 1 : 0)
                if d != 0 && d != runner.face {      // разворот: сначала только поворачиваемся, шаг будет со следующего такта
                    runner.face = d
                    turnKey = k
                    turnTime = CACurrentMediaTime()
                    held.removeAll { $0 == k }
                    held.append(k)
                    return
                }
            }
            held.removeAll { $0 == k }
            held.append(k)
            latched = k
            if state == .paused { togglePause() }
            kick()
            return
        default:
            super.keyDown(with: e)
        }
    }

    /// Отзывчивость: если текущий шаг уже почти завершён, не ждём конца такта, а сразу делаем следующий
    private func kick(_ part: Double = 0.45) {
        guard state == .playing, acc >= tickDur * part else { return }
        digBonus = 0
        tick()
        acc = digBonus; digBonus = 0
    }

    override func keyUp(with e: NSEvent) {
        held.removeAll { $0 == e.keyCode }
    }

    override func mouseDown(with e: NSEvent) {
        window?.makeFirstResponder(self)
        let p = convert(e.locationInWindow, from: nil)
        if newBtn.contains(p) { newGame(); return }
        if pauseBtn.contains(p) { togglePause(); return }
        for (k, b) in shownStock.enumerated() where slotRect(k).contains(p) {
            if LodeBonus.tools.contains(b) { selected = b }
            return
        }
        switch state {
        case .over:
            if recs?.entering != true { newGame() }
        case .levelDone:
            levelIdx += 1
            loadLevel()
        case .paused:
            togglePause()
        default:
            break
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

    private func drawButton(_ art: LodeArt, _ r: NSRect, _ title: String) {
        art.grad(r.minX, r.minY, r.width, r.height, 8, art.T.brick.mul(1.05), 1, art.T.brick.mul(0.62), 1)
        art.box(r.minX + 7, r.minY + 1, r.width - 14, 1, .white, 0.4)
        let ps = NSMutableParagraphStyle()
        ps.alignment = .center
        let shadow = NSShadow()
        shadow.shadowColor = NSColor(white: 0, alpha: 0.55)
        shadow.shadowOffset = NSSize(width: 0, height: -1)
        shadow.shadowBlurRadius = 2
        (title as NSString).draw(in: NSRect(x: r.minX, y: r.minY + 9, width: r.width, height: 18),
                                 withAttributes: [.font: NSFont.boldSystemFont(ofSize: 13), .foregroundColor: NSColor.white, .paragraphStyle: ps, .shadow: shadow])
    }

    private func plate(_ art: LodeArt, _ r: NSRect) {
        art.rbox(r.minX, r.minY, r.width, r.height, 10, .black, 0.38)
        art.frame(r.minX + 0.5, r.minY + 0.5, r.width - 1, r.height - 1, 9.5, 1, art.T.edge, 0.28)
    }

    /// Очки с пробелами между тысячами
    private func spaced(_ n: Int) -> String {
        var out = ""
        for (i, ch) in String(n).reversed().enumerated() {
            if i > 0 && i % 3 == 0 { out = "\u{202F}" + out }
            out = String(ch) + out
        }
        return out
    }

    private func drawHeader(_ art: LodeArt) {
        drawButton(art, newBtn, T("Новая игра"))
        drawButton(art, pauseBtn, state == .paused ? T("Продолжить") : T("Пауза"))
        plate(art, NSRect(x: 286, y: 12, width: 522, height: 38))
        let dim = NSColor(white: 1, alpha: 0.55)
        drawString(T("Уровень").uppercased(), NSRect(x: 300, y: 15, width: 80, height: 12), size: 9, color: dim, bold: true)
        drawString("\(levelIdx + 1)", NSRect(x: 300, y: 26, width: 80, height: 20), size: 15, color: .white, bold: true)
        drawString(T("Очки").uppercased(), NSRect(x: 382, y: 15, width: 90, height: 12), size: 9, color: dim, bold: true)
        drawString(spaced(score), NSRect(x: 382, y: 26, width: 110, height: 20), size: 15, color: col(1, 0.88, 0.4), bold: true)
        art.ingot(500, 30, 13, 9)
        art.ingot(513, 30, 13, 9)
        art.ingot(506.5, 21, 13, 9)
        drawString("\(goldOnField)", NSRect(x: 534, y: 21, width: 60, height: 20), size: 16, color: .white, bold: true)
        let n = min(8, max(5, lives))
        for i in 0..<n {
            let x = 790 - CGFloat(n - 1 - i) * 24
            if i < lives { art.heart(x, 30, LodeRGB(1, 0.27, 0.36), 1) } else { art.heart(x, 30, .white, 0.16) }
        }
    }

    /// Суставы человечка: бег — шаг ногами и маятник руками, лестница — поочерёдный хват,
    /// канат — перехват руками, падение — руки вверх, копание — руки вниз в сторону ямы
    private func drawActor(_ art: LodeArt, _ a: Actor, t: CGFloat, isRunner: Bool, look: LodeLook? = nil) {
        let tl = tile(a.x, a.y)
        let below = tile(a.x, a.y + 1)
        let onLadder = tl == "H", onRope = tl == "-"
        let ax = (a.px + (CGFloat(a.x) - a.px) * t) * ts
        let cell = (a.py + (CGFloat(a.y) - a.py) * t) * ts
        let ay = cell + (onRope ? 3.5 : 0)                 // на канате висит чуть ниже
        let f: CGFloat = a.face >= 0 ? 1 : -1
        let cx = ax + ts / 2
        let onGround = isSolid(below) || below == "H" || guardAt(a.x, a.y + 1) != nil
        let falling = !onLadder && !onRope && !onGround && a.trapped == 0
        let moved = state == .playing && (a.px != CGFloat(a.x) || a.py != CGFloat(a.y))
        let vertical = a.py != CGFloat(a.y)
        let ph = CGFloat(a.phase) + (moved ? t : 0)
        let sw: CGFloat = moved ? sin(ph * .pi) : 0         // качание шага: −1…1
        let lift: CGFloat = moved ? cos(ph * .pi) : 1

        let shoulder = CGPoint(x: cx, y: ay + 12)
        let hip = CGPoint(x: cx - f * 0.5, y: ay + 19)
        typealias Limb = (CGPoint, CGPoint)
        func leg(_ dx: CGFloat, _ up: CGFloat) -> Limb {
            let foot = CGPoint(x: hip.x + dx, y: ay + 26.6 - up)
            return (foot, CGPoint(x: hip.x + dx * 0.45 + f * 2.5, y: hip.y + (foot.y - hip.y) * 0.5))
        }
        func arm(_ dx: CGFloat, _ dy: CGFloat) -> Limb {
            return (CGPoint(x: shoulder.x + dx, y: shoulder.y + dy), CGPoint(x: shoulder.x + dx * 0.35 - f * 1.5, y: shoulder.y + 4))
        }
        var p = LodePose(head: CGPoint(x: cx + f * 1.2, y: ay + 6.2), shoulder: shoulder, hip: hip,
                         legA: leg(-3, 0), legB: leg(3, 0), handA: arm(-6, 6), handB: arm(6, 6))

        if a.trapped > 0 {
            p.handA = arm(-7, -8 + 2 * CGFloat(sin(artTime * 9))); p.handB = arm(7, -8 - 2 * CGFloat(sin(artTime * 9)))      // в яме машет руками
        } else if isRunner && digTimer > 0 {
            p.handA = arm(f * 9, 8); p.handB = arm(f * 6, 9)
            p.legA = leg(-4, 0); p.legB = leg(4, 0)
        } else if falling {
            p.handA = arm(-8, -6); p.handB = arm(8, -6)
            p.legA = leg(-5, 1); p.legB = leg(5, 2)
        } else if onLadder && (vertical || !onGround) {
            p.back = true
            p.head = CGPoint(x: cx, y: ay + 6.2)
            p.handA = (CGPoint(x: cx - 6, y: ay + 7 + 5 * sw), CGPoint(x: cx - 7.5, y: ay + 13))
            p.handB = (CGPoint(x: cx + 6, y: ay + 7 - 5 * sw), CGPoint(x: cx + 7.5, y: ay + 13))
            p.legA = (CGPoint(x: hip.x - 3, y: ay + 25 - 4 * sw), CGPoint(x: hip.x - 5, y: ay + 22 - 3 * sw))
            p.legB = (CGPoint(x: hip.x + 3, y: ay + 25 + 4 * sw), CGPoint(x: hip.x + 5, y: ay + 22 + 3 * sw))
        } else if onRope {
            p.handA = (CGPoint(x: cx - 5 + 2 * sw, y: cell + 6), CGPoint(x: cx - 7.5, y: ay + 9))
            p.handB = (CGPoint(x: cx + 5 + 2 * sw, y: cell + 6), CGPoint(x: cx + 7.5, y: ay + 9))
            p.legA = leg(-3 + 4 * sw, 1); p.legB = leg(3 - 4 * sw, 1)
        } else if moved {
            p.legA = leg(8 * sw, 4 * max(0, -lift)); p.legB = leg(-8 * sw, 4 * max(0, lift))
            p.handA = arm(-7 * sw, 7 - 1.5 * abs(sw)); p.handB = arm(7 * sw, 7 - 1.5 * abs(sw))
        }
        art.figure(p, look ?? (isRunner ? .runner : .guardian), face: f, isRunner: isRunner)
        if a.gold { art.ingot(cx - f * 7 - 5, ay + 11, 10, 6.5) }       // унёс слиток
    }

    /// Фон и плитки одной картинкой; строится заново, только когда поле изменилось
    private func field(_ scale: CGFloat) -> CGImage? {
        if imageScale != scale { imageScale = scale; backImage = nil; sceneImage = nil }
        if let s = sceneImage, backImage != nil { return s }
        let w = CGFloat(cols) * ts, h = CGFloat(rows) * ts
        let th = theme, sd = seed, cs = cols, rs = rows, kind = levelIdx % LodeTheme.all.count
        if backImage == nil {
            backImage = LodeArt.image(width: w, height: h, scale: scale) { c in
                LodeArt(c: c, T: th, seed: sd, cols: cs, rows: rs).background(kind: kind)
            }
        }
        sceneImage = LodeArt.image(width: w, height: h, scale: scale) { c in
            let art = LodeArt(c: c, T: th, seed: sd, cols: cs, rows: rs)
            if let b = backImage { art.put(b, width: w, height: h) }
            art.scene(tile: { self.tile($0, $1) }, skip: exitCells.union(temps.keys))
        }
        return sceneImage
    }

    private func drawExit(_ art: LodeArt) {
        guard revealed, let bottom = exitCells.map({ $0 / cols }).max() else { return }
        for k in exitCells {
            let x = k % cols, y = k / cols
            if revealTime < Double(bottom - y) * 0.09 { continue }        // вырастает снизу вверх
            let px = CGFloat(x) * ts, py = CGFloat(y) * ts
            art.glow(px + ts / 2, py + ts / 2, 32, .gold, 0.20 + 0.08 * CGFloat(sin(artTime * 4 - Double(y))))
            art.ladder(px, py, golden: true)
        }
    }

    private func drawSparks(_ art: LodeArt) {
        for s in sparks {
            let a = min(1, s.life / s.full * 1.8)
            if let t = s.text {
                let w: CGFloat = 80, x = min(max(0, s.x - w / 2), CGFloat(cols) * ts - w)
                drawString(t, NSRect(x: x + 1, y: s.y + 1, width: w, height: 20), size: s.size, color: NSColor(white: 0, alpha: a * 0.8), align: .center, bold: true)
                drawString(t, NSRect(x: x, y: s.y, width: w, height: 20), size: s.size, color: col(s.color.r, s.color.g, s.color.b, a), align: .center, bold: true)
            } else {
                art.box(s.x - s.size / 2, s.y - s.size / 2, s.size, s.size, s.color, a)
            }
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let cg = NSGraphicsContext.current?.cgContext else { return }
        let art = LodeArt(c: cg, T: theme, seed: seed, cols: cols, rows: rows)
        let fieldW = CGFloat(cols) * ts, fieldH = CGFloat(rows) * ts
        let fr = NSRect(x: fx, y: fy, width: fieldW, height: fieldH)
        art.grad(0, 0, bounds.width, bounds.height, 0, theme.top.mul(1.25), 1, theme.bot.mul(0.8), 1)
        drawHeader(art)

        cg.saveGState()
        cg.translateBy(x: fx, y: fy)
        cg.clip(to: CGRect(x: 0, y: 0, width: fieldW, height: fieldH))
        if let img = field(window?.backingScaleFactor ?? 2) { art.put(img, width: fieldW, height: fieldH) }

        let t: CGFloat = state == .playing ? CGFloat(min(1, acc / tickDur)) : 1

        drawExit(art)
        for l in lamps where isWall(l.x, l.y - 1) { art.lamp(l.x, l.y, time: artTime) }
        drawTemps(art)
        for y in 0..<rows { for x in 0..<cols where tiles[y][x] == "$" { art.gold(x, y, time: artTime) } }
        drawThings(art)
        // яма зарастает: кирпич растёт снизу
        for (k, left) in holes where left < 5 { art.growingBrick(k % cols, k / cols, part: CGFloat(5 - left) / 5) }
        // копание: трещины на кирпиче
        if digTimer > 0 {
            let x = CGFloat(digX) * ts, y = CGFloat(digY) * ts
            art.line([CGPoint(x: x + 14, y: y + 1), CGPoint(x: x + 11, y: y + 8), CGPoint(x: x + 16, y: y + 14), CGPoint(x: x + 13, y: y + 24)], 2, .black, 0.75)
            art.line([CGPoint(x: x + 11, y: y + 8), CGPoint(x: x + 4, y: y + 12)], 1.6, .black, 0.7)
            art.line([CGPoint(x: x + 16, y: y + 14), CGPoint(x: x + 24, y: y + 18)], 1.6, .black, 0.7)
        }

        for g in guards {
            let gx = (CGFloat(g.x) + 0.5) * ts, gy = (CGFloat(g.y) + 0.5) * ts
            if g.wait > 0 {
                // здесь вот-вот появится охранник
                art.glow(gx, gy, 13 + 4 * CGFloat(sin(artTime * 10)), LodeRGB(0.9, 0.25, 0.7), 0.6)
                continue
            }
            let tg: CGFloat = state == .playing || state == .paused ? CGFloat(min(1, g.prog)) : 1
            let px = (g.px + (CGFloat(g.x) - g.px) * tg + 0.5) * ts, py = (g.py + (CGFloat(g.y) - g.py) * tg) * ts
            if g.fast > 0 { art.glow(px, py + 14, 24, LodeRGB(1, 0.2, 0.1), 0.7) }
            // лишний охранник под конец мигает
            if g.extra > 0 && g.extra < 3 && Int(g.extra * 6) % 2 == 0 { continue }
            drawActor(art, g, t: tg, isRunner: false, look: g.extra > 0 ? .demon : nil)
            if g.stuck > 0 { emoji("🪤", NSRect(x: px - 9, y: py + 12, width: 18, height: 18)) }
            if on(.freeze) { art.rbox(px - 11, py, 22, 28, 6, LodeRGB(0.6, 0.88, 1), 0.5) }
            if let b = g.bonus { emoji(b.icon, NSRect(x: px - 8, y: py - 15, width: 16, height: 16)) }
        }
        if let c = clone {
            cg.saveGState()
            cg.setAlpha(0.6)
            cg.beginTransparencyLayer(auxiliaryInfo: nil)
            drawActor(art, c, t: t, isRunner: true)
            cg.endTransparencyLayer()
            cg.restoreGState()
        }
        if state != .dying || Int(dyingLeft * 10) % 2 == 0 {
            // свет фонарика на каске
            let lx = (runner.px + (CGFloat(runner.x) - runner.px) * t + 0.5) * ts + (runner.face >= 0 ? 20 : -20)
            let ly = (runner.py + (CGFloat(runner.y) - runner.py) * t) * ts + 12
            art.glow(lx, ly, 70, LodeRGB(1, 0.95, 0.7), 0.20)
            let rx = (runner.px + (CGFloat(runner.x) - runner.px) * t + 0.5) * ts
            if on(.shield) || grace > 0 {
                art.glow(rx, ly + 2, 24, LodeBonus.shield.color, 0.6)
                art.frame(rx - 15, ly - 13, 30, 30, 15, 1.6, LodeBonus.shield.color, 0.9)
            }
            cg.saveGState()
            if on(.phantom) { cg.setAlpha(0.5) }
            cg.beginTransparencyLayer(auxiliaryInfo: nil)
            drawActor(art, runner, t: t, isRunner: true)
            cg.endTransparencyLayer()
            cg.restoreGState()
        }
        if let b = beam {
            art.line([CGPoint(x: b.x1, y: b.y), CGPoint(x: b.x2, y: b.y)], 7, LodeRGB(1, 0.2, 0.2), CGFloat(b.left / 0.35) * 0.5)
            art.line([CGPoint(x: b.x1, y: b.y), CGPoint(x: b.x2, y: b.y)], 2.4, .white, CGFloat(b.left / 0.35))
        }
        drawSparks(art)
        if flash > 0 { art.box(0, 0, fieldW, fieldH, LodeRGB(0.5, 0.75, 1), CGFloat(flash)) }
        drawEffects(art)
        drawBanner(art)
        cg.restoreGState()

        art.frame(fx - 3.5, fy - 3.5, fieldW + 7, fieldH + 7, 6, 5, theme.stone.mul(0.45))
        art.frame(fx - 6, fy - 6, fieldW + 12, fieldH + 12, 8, 1, theme.edge, 0.55)

        plate(art, recsRect.insetBy(dx: -10, dy: -8))
        recs?.draw(in: recsRect)

        drawStock(art)
        drawString(hintT > 0 ? hint : T("← → ↑ ↓ — бег, пробел — копать, E — применить бонус, Q — выбрать другой, P — пауза"),
                   NSRect(x: fx, y: 568, width: 784, height: 18), size: 12, color: NSColor(white: 1, alpha: hintT > 0 ? 0.95 : 0.6))

        var title = "", sub = ""
        switch state {
        case .paused:
            title = T("Пауза"); sub = T("Нажмите, чтобы продолжить")
        case .levelDone:
            title = T("Уровень") + " \(levelIdx + 1) " + T("пройден!")
            sub = "+1500   ·   " + T("Нажмите, чтобы продолжить")
        case .over:
            title = T("Игра окончена")
            sub = T("Очки") + ": \(score)   ·   " + T("Нажмите, чтобы начать заново")
        default:
            break
        }
        if !title.isEmpty {
            art.box(fr.minX, fr.minY, fr.width, fr.height, .black, 0.45)
            let w: CGFloat = 460, h: CGFloat = 130
            art.grad(fr.midX - w / 2, fr.midY - h / 2, w, h, 16, theme.top.mul(1.5), 0.96, theme.bot, 0.96)
            art.frame(fr.midX - w / 2, fr.midY - h / 2, w, h, 16, 2, theme.edge, 0.8)
            drawString(title, NSRect(x: fr.minX, y: fr.midY - 36, width: fr.width, height: 40), size: 30,
                       color: .white, align: .center, bold: true)
            drawString(sub, NSRect(x: fr.minX, y: fr.midY + 10, width: fr.width, height: 22), size: 15,
                       color: NSColor(white: 1, alpha: 0.85), align: .center)
        }
    }
}

// MARK: - Бонусы и события

private extension LodeView {
    func on(_ b: LodeBonus) -> Bool { return effects[b] != nil }

    func far(_ a: (Int, Int), _ x: Int, _ y: Int) -> Int { return abs(a.0 - x) + abs(a.1 - y) }

    func say(_ b: LodeBonus) { hint = b.icon + " " + T(b.text); hintT = 4 }
    func say(_ s: String) { hint = s; hintT = 2.5 }

    func resetBonuses() {
        effects = [:]; temps = [:]; traps = []; coins = [:]; history = []
        drop = nil; lure = nil; clone = nil; beam = nil; banner = nil
        dropWait = Double.random(in: 10...15)
        eventWait = Double.random(in: 25...35)
        flightT = 0; unstableT = 0; grace = 0; flash = 0; hintT = 0; bannerT = 0
        holeAcc = 0; historyWait = 0; rewindPending = false
        tickDur = baseTick
        fixSelection()
    }

    /// Длина следующего шага бегуна
    func stepTime() -> Double {
        var d = baseTick
        if on(.bolt) { d /= 1.5 }
        if on(.skull) { d *= 1.4 }
        if on(.load) && tile(runner.x, runner.y) == "H" { d *= 1.8 }
        return d
    }

    func guardStep(_ i: Int) -> Double {
        var d = guardDur
        if on(.snail) { d *= 2 }
        if on(.curse) { d *= 0.8 }
        if guards[i].fast > 0 { d *= 0.6 }
        return d
    }

    /// За кем гонится охранник: ближайшая приманка или двойник, иначе бегун
    func goal(for i: Int) -> (Int, Int) {
        var list: [(Int, Int)] = []
        if let l = lure { list.append((l.x, l.y)) }
        if let c = clone { list.append((c.x, c.y)) }
        let g = guards[i]
        return list.min(by: { far($0, g.x, g.y) < far($1, g.x, g.y) }) ?? (runner.x, runner.y)
    }

    func runnerBlocked(_ x: Int, _ y: Int) -> Bool {
        let c = tile(x, y)
        return isSolid(c) && !(c == "#" && on(.phantom))
    }

    func runnerSupported() -> Bool {
        return (tile(runner.x, runner.y) == "#" && on(.phantom)) || supported(runner.x, runner.y)
    }

    // MARK: Каждый кадр

    func updateWorld(_ dt: Double) {
        for (b, t) in effects where t.isFinite {
            if t > dt { effects[b] = t - dt } else {
                effects[b] = nil
                if b == .phantom { pushRunnerOut() }
            }
        }
        grace = max(0, grace - dt)
        flash = max(0, flash - dt * 1.5)
        hintT = max(0, hintT - dt)
        bannerT = max(0, bannerT - dt)
        flightT = max(0, flightT - dt)
        unstableT = max(0, unstableT - dt)
        if var b = beam { b.left -= dt; beam = b.left > 0 ? b : nil }
        if var l = lure { l.left -= dt; lure = l.left > 0 ? l : nil }
        if clone != nil { cloneLeft -= dt; if cloneLeft <= 0 { loseClone() } }
        for (k, t) in coins { coins[k] = t > dt ? t - dt : nil }
        if coins[idx(runner.x, runner.y)] != nil { takeCoin(idx(runner.x, runner.y)) }

        for i in guards.indices {
            guards[i].stuck = max(0, guards[i].stuck - dt)
            guards[i].fast = max(0, guards[i].fast - dt)
            if guards[i].bonus != nil {
                guards[i].bonusLeft -= dt
                if guards[i].bonusLeft <= 0 { guards[i].bonus = nil }
            }
            if guards[i].extra > 0 { guards[i].extra = max(0.0001, guards[i].extra - dt) }
        }
        for g in guards where g.extra > 0 && g.extra <= 0.001 {
            burst((CGFloat(g.x) + 0.5) * ts, (CGFloat(g.y) + 0.5) * ts, 14, LodeLook.demon.suit, speed: 90, gravity: -40)
        }
        guards.removeAll { $0.extra > 0 && $0.extra <= 0.001 }

        for (k, t) in temps {
            if t.left > dt { temps[k]?.left = t.left - dt } else { removeTemp(k) }
        }
        // ямы зарастают по своим часам, чтобы скорость бегуна на них не влияла
        holeAcc += dt
        while holeAcc >= baseTick && state == .playing { holeAcc -= baseTick; updateHoles() }

        if on(.magnet) {
            magnetWait -= dt
            if magnetWait <= 0 { magnetWait = 0.12; pullGold() }
        }
        updateDrop(dt)
        if levelIdx > 0 {
            eventWait -= dt
            if eventWait <= 0 { eventWait = Double.random(in: 35...55); startEvent() }
        }
        historyWait -= dt
        if historyWait <= 0 && state == .playing && !rewindPending {
            historyWait = 0.25
            history.append(Snap(tiles: tiles, runner: runner, guards: guards, holes: holes, temps: temps, revealed: revealed,
                                exitCells: exitCells, score: score, coins: coins, traps: traps))
            if history.count > 20 { history.removeFirst() }
        }
    }

    func updateDrop(_ dt: Double) {
        if var d = drop {
            d.life -= dt
            drop = d.life > 0 ? d : nil
            if d.x == runner.x && d.y == runner.y { drop = nil; take(d.bonus) }
            if drop == nil { dropWait = Double.random(in: 15...25) }
        } else if !guards.contains(where: { $0.bonus != nil }) {      // унесённый охранником — тоже «на поле»
            dropWait -= dt
            if dropWait <= 0 { dropWait = 3; spawnDrop() }
        }
    }

    /// Клетки, где можно стоять и куда бегун дойдёт сам, не копая
    func standCells() -> [(Int, Int)] {
        var seen = Set([idx(runner.x, runner.y)]), queue = [idx(runner.x, runner.y)], out: [(Int, Int)] = []
        while let k = queue.popLast() {
            let x = k % cols, y = k / cols, b = tile(x, y + 1)
            if tile(x, y) == " " && (b == "#" || b == "@" || b == "H") && holes[k] == nil && temps[k] == nil && temps[idx(x, y + 1)] == nil { out.append((x, y)) }
            for n in graphNeighbors(x, y) where seen.insert(idx(n.0, n.1)).inserted { queue.append(idx(n.0, n.1)) }
        }
        return out
    }

    func spawnDrop() {
        let list = standCells().filter { far($0, runner.x, runner.y) >= 5 && coins[idx($0.0, $0.1)] == nil }
        guard let c = list.randomElement() else { return }
        drop = LodeDrop(x: c.0, y: c.1, bonus: LodeBonus.random(), life: Double.random(in: 12...15))
    }

    // MARK: Подбор

    func take(_ b0: LodeBonus) {
        var b = b0
        let cx = (CGFloat(runner.x) + 0.5) * ts, cy = (CGFloat(runner.y) + 0.5) * ts
        if b == .chest {
            let n = Int.random(in: 0..<100)
            if n < 20 {                                       // просто клад
                let prize = [500, 1000, 1500, 2000].randomElement() ?? 1000
                score += prize
                floatText("+\(prize)", runner.x, runner.y)
                burst(cx, cy, 24, .gold, speed: 140, up: 60, life: 1)
                LodeSound.gold.play()
                say(LodeBonus.chest)
                saveProgress()
                return
            }
            b = n < 60 ? LodeBonus.random(chest: false) : (LodeBonus.bad.randomElement() ?? .skull)
        }
        say(b)
        burst(cx, cy, 16, b.color, speed: 110, gravity: 60, life: 0.8)
        if b.isBad { LodeSound.dig.play() } else { LodeSound.gold.play() }
        if b.seconds > 0 {                                    // повторный подбор обновляет время, но не силу
            effects[b] = b.seconds
            if b == .bolt { effects[.skull] = nil }
            if b == .skull { effects[.bolt] = nil }
            return
        }
        if b.charges > 0 {
            stock[b] = b.charges
            if selected == nil && LodeBonus.tools.contains(b) { selected = b }
            return
        }
        switch b {
        case .heart:
            lives += 1
            saveProgress()
            floatText("❤️ +1", runner.x, runner.y)
        case .swap: sendHome()
        case .demon: addGuards(1)
        default: break
        }
    }

    func collectGold(_ x: Int, _ y: Int) {
        tiles[y][x] = " "
        let n = on(.mult) ? 500 : 250
        score += n
        floatText("+\(n)", x, y)
        burst((CGFloat(x) + 0.5) * ts, (CGFloat(y) + 0.7) * ts, 14, .gold, speed: 90, size: 1.7, gravity: 120, up: 40, life: 0.8)
        LodeSound.gold.play()
        saveProgress()
        checkReveal()
    }

    func takeCoin(_ k: Int) {
        coins[k] = nil
        let n = on(.mult) ? 200 : 100
        score += n
        floatText("+\(n)", k % cols, k / cols)
        LodeSound.gold.play()
    }

    /// Магнит: ближайшее золото в трёх клетках
    func pullGold() {
        func d(_ x: Int, _ y: Int) -> Double { return hypot(Double(x - runner.x), Double(y - runner.y)) }
        for k in Array(coins.keys) where d(k % cols, k / cols) <= 3.2 { takeCoin(k) }
        var best: (x: Int, y: Int)?
        for y in max(0, runner.y - 3)...min(rows - 1, runner.y + 3) {
            for x in max(0, runner.x - 3)...min(cols - 1, runner.x + 3) where tiles[y][x] == "$" && d(x, y) <= 3.2 {
                if let b = best, d(b.x, b.y) <= d(x, y) { continue }
                best = (x: x, y: y)
            }
        }
        if let b = best { collectGold(b.x, b.y) }
    }

    func sendHome() {
        for i in guards.indices {
            if isSolid(tile(guards[i].sx, guards[i].sy)) { respawn(i); continue }
            guards[i].x = guards[i].sx; guards[i].y = guards[i].sy
            guards[i].px = CGFloat(guards[i].x); guards[i].py = CGFloat(guards[i].y)
            guards[i].trapped = 0
            guards[i].stuck = 0
            guards[i].wait = 3
        }
    }

    /// Лишние охранники на 20 секунд; золото они не берут
    func addGuards(_ n: Int) {
        for _ in 0..<n {
            var a = Actor()
            a.extra = 20
            guards.append(a)
            let i = guards.count - 1
            respawn(i)
            guards[i].sx = guards[i].x; guards[i].sy = guards[i].y
        }
    }

    // MARK: Копание

    func canOpen(_ x: Int, _ y: Int) -> Bool {
        return tile(x, y) == "#" && holes[idx(x, y)] == nil && tile(x, y - 1) == " "
    }

    func finishDig() {
        let next = digX + (digX >= runner.x ? 1 : -1)
        let two = stock[.double] != nil && canOpen(next, digY)
        openHole(digX, digY)
        if two { openHole(next, digY); spend(.double) }
    }

    func spend(_ b: LodeBonus) {
        guard let n = stock[b] else { return }
        stock[b] = n > 1 ? n - 1 : nil
        fixSelection()
    }

    // MARK: Инструменты

    var shownStock: [LodeBonus] { return [LodeBonus.pick, .double].filter { stock[$0] != nil } + LodeBonus.tools.filter { stock[$0] != nil } }

    func fixSelection() {
        if let s = selected, stock[s] != nil { return }
        selected = LodeBonus.tools.first { stock[$0] != nil }
    }

    func nextTool() {
        let list = LodeBonus.tools.filter { stock[$0] != nil }
        guard !list.isEmpty else { return }
        let i = selected.flatMap { list.firstIndex(of: $0) } ?? -1
        let b = list[(i + 1) % list.count]
        selected = b
        say(b)
    }

    func useTool() {
        guard state == .playing, digTimer == 0, let b = selected, stock[b] != nil else { return }
        if on(.lock) && [LodeBonus.dynamite, .laser, .drill].contains(b) { say(LodeBonus.lock); return }
        let x = runner.x, y = runner.y, f = runner.face >= 0 ? 1 : -1
        var ok = false
        switch b {
        case .dynamite:
            let list = [-2, -1, 1, 2].map { x + $0 }.filter { canOpen($0, y + 1) }
            for q in list { openHole(q, y + 1) }
            ok = !list.isEmpty
            if ok { burst((CGFloat(x) + 0.5) * ts, CGFloat(y + 1) * ts, 40, LodeRGB(1, 0.6, 0.15), speed: 240, size: 3, gravity: 200, up: 60) }
        case .laser:
            var q = x + f, n = 0
            while q >= 0 && q < cols && n < 5 && tile(q, y + 1) != "@" && !isSolid(tile(q, y)) {
                if canOpen(q, y + 1) { openHole(q, y + 1); n += 1 }
                q += f
            }
            ok = n > 0
            if ok { beam = (x1: (CGFloat(x) + 0.5 + CGFloat(f) * 0.4) * ts, x2: (CGFloat(q) + 0.5 - CGFloat(f) * 0.5) * ts, y: CGFloat(y + 1) * ts - 2, left: 0.35) }
        case .drill:
            ok = canOpen(x, y + 1)
            if ok { openHole(x, y + 1) }
        case .trap:
            let floor = tile(x, y + 1)
            ok = tile(x, y) == " " && (floor == "#" || floor == "@") && !traps.contains(idx(x, y))
            if ok { traps.insert(idx(x, y)) }
        case .lure:
            lure = (x: x, y: y, left: 8)
            ok = true
        case .clone:
            var c = runner
            c.px = CGFloat(x); c.py = CGFloat(y)
            clone = c
            cloneLeft = 10
            ok = true
        case .builder: ok = build(x + f, y + 1) || build(x + f, y)
        case .ladder: ok = raiseLadder(x, y)
        case .rope: ok = stretchRope(x, y, f)
        case .time:
            ok = history.count > 4
            if ok { rewindPending = true }
        default: break
        }
        if !ok { say(T("Здесь не получится")); return }
        if b == .time { return }                              // спишется при самом возврате
        LodeSound.dig.play()
        spend(b)
    }

    func placeable(_ x: Int, _ y: Int) -> Bool {
        guard x >= 0, x < cols, y > 0, y < rows else { return false }
        let k = idx(x, y), c = tiles[y][x]
        return (c == " " || c == "S") && holes[k] == nil && temps[k] == nil
    }

    func setTemp(_ x: Int, _ y: Int, _ c: Character, _ time: Double) {
        temps[idx(x, y)] = LodeTemp(orig: tiles[y][x], left: time)
        tiles[y][x] = c
    }

    func build(_ x: Int, _ y: Int) -> Bool {
        guard placeable(x, y), guardAt(x, y) == nil, !(drop?.x == x && drop?.y == y), !(runner.x == x && runner.y == y) else { return false }
        setTemp(x, y, "B", 15)
        return true
    }

    /// Лестница от бегуна вверх сквозь потолок; через бетон и золото не проходит
    func raiseLadder(_ x: Int, _ y0: Int) -> Bool {
        var y = y0, list: [Int] = []
        while y > 0 && placeable(x, y) { list.append(y); y -= 1 }
        guard !list.isEmpty, y > 0, tile(x, y) == "#" || tile(x, y) == "X", temps[idx(x, y)] == nil, !isSolid(tile(x, y - 1)) else { return false }
        list.append(y)
        for q in list { setTemp(x, q, "H", 20) }
        return true
    }

    /// Канат над пустотой впереди: до стены или до твёрдого пола
    func stretchRope(_ x0: Int, _ y: Int, _ f: Int) -> Bool {
        var x = x0 + f, list: [Int] = []
        while placeable(x, y) && list.count < 12 {
            let b = tile(x, y + 1)
            if isSolid(b) || b == "H" {
                if !list.isEmpty { break }
            } else { list.append(x) }
            x += f
        }
        for q in list { setTemp(q, y, "-", 20) }
        return !list.isEmpty
    }

    /// Временная плитка исчезает; кто оказался в возвращённом кирпиче — выходит наверх
    func removeTemp(_ k: Int) {
        guard let t = temps[k] else { return }
        temps[k] = nil
        let x = k % cols, y = k / cols
        tiles[y][x] = t.orig
        guard isSolid(t.orig) else { return }
        for i in guards.indices where guards[i].x == x && guards[i].y == y { respawn(i) }
        pushRunnerOut()
    }

    func pushRunnerOut() {
        guard isSolid(tile(runner.x, runner.y)), !on(.phantom) else { return }
        for d in 1..<rows {
            for y in [runner.y - d, runner.y + d] where y > 0 && y < rows - 1 && !isSolid(tile(runner.x, y)) {
                runner.y = y
                runner.py = CGFloat(y); runner.px = CGFloat(runner.x)
                if tile(runner.x, y) == "$" { collectGold(runner.x, y) }
                grace = max(grace, 1)
                return
            }
        }
    }

    // MARK: Двойник

    func stepClone() {
        guard var c = clone else { return }
        c.px = CGFloat(c.x); c.py = CGFloat(c.y)
        if !supported(c.x, c.y) {
            if !isSolid(tile(c.x, c.y + 1)) { c.y += 1 }
        } else if !isSolid(tile(c.x + c.face, c.y)) {
            c.x += c.face
            c.phase += 1
        } else { c.face = -c.face }
        clone = c
        if !on(.freeze) && guards.contains(where: { $0.wait == 0 && $0.trapped == 0 && $0.stuck <= 0 && $0.x == c.x && $0.y == c.y }) { loseClone() }
    }

    func loseClone() {
        guard let c = clone else { return }
        burst((CGFloat(c.x) + 0.5) * ts, (CGFloat(c.y) + 0.5) * ts, 18, LodeLook.runner.suit, speed: 100, gravity: -30)
        clone = nil
    }

    // MARK: Машина времени

    func rewind() {
        rewindPending = false
        guard let s = history.first else { return }
        tiles = s.tiles; runner = s.runner; guards = s.guards; holes = s.holes; temps = s.temps
        revealed = s.revealed; exitCells = s.exitCells; score = s.score; coins = s.coins; traps = s.traps
        history = []
        digTimer = 0; digReq = 0; digBonus = 0; acc = 0
        runner.px = CGFloat(runner.x); runner.py = CGFloat(runner.y)
        pushRunnerOut()
        spend(.time)
        grace = 2.5
        flash = 0.8
        LodeSound.ladder.play()
        say(LodeBonus.time)
        saveProgress()
    }

    // MARK: События

    func startEvent() {
        let e = LodeEvent.allCases.randomElement() ?? .rain
        banner = e
        bannerT = 3.5
        LodeSound.ladder.play()
        switch e {
        case .rain:
            for c in standCells().shuffled().prefix(6) where !(drop?.x == c.0 && drop?.y == c.1) { coins[idx(c.0, c.1)] = 14 }
        case .riot: addGuards(levelIdx < 4 ? 1 : 2)
        case .collapse:
            // под бегуном и рядом с ним не проваливается; кирпичи потом зарастают, как обычные ямы
            var list: [(Int, Int)] = []
            for y in 1..<rows { for x in 0..<cols where canOpen(x, y) && !(abs(x - runner.x) < 3 && abs(y - runner.y) < 3) { list.append((x, y)) } }
            for c in list.shuffled().prefix(8) { openHole(c.0, c.1) }
        case .hunt:
            if let i = guards.indices.filter({ guards[$0].wait == 0 }).randomElement() { guards[i].fast = 12 }
        case .flight: flightT = 8
        case .unstable: unstableT = 15
        }
    }

    // MARK: Рисование бонусов

    func emoji(_ s: String, _ r: NSRect, alpha: CGFloat = 1) {
        let font = NSFont(name: "AppleColorEmoji", size: r.height * 0.76) ?? NSFont.systemFont(ofSize: r.height * 0.76)
        let a: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: NSColor(white: 1, alpha: alpha)]
        let z = (s as NSString).size(withAttributes: a)
        (s as NSString).draw(at: NSPoint(x: r.midX - z.width / 2, y: r.midY - z.height / 2), withAttributes: a)
    }

    /// Под конец мигает
    func blink(_ left: Double) -> Bool { return left > 3 || Int(left * 6) % 2 == 0 }

    func drawTemps(_ art: LodeArt) {
        for (k, t) in temps where blink(t.left) {
            let x = CGFloat(k % cols) * ts, y = CGFloat(k / cols) * ts
            switch tile(k % cols, k / cols) {
            case "H": art.ladder(x, y, golden: false)
            case "-": art.rope(x, y)
            case "B": art.crate(x, y)
            default: break
            }
        }
    }

    func drawThings(_ art: LodeArt) {
        for (k, left) in coins where blink(left) {
            let x = CGFloat(k % cols) * ts, y = CGFloat(k / cols) * ts
            let fall = CGFloat(max(0, left - 13.5) * 2)             // прилетает сверху
            art.glow(x + 14, y + 22 - fall * 60, 13, .gold, 0.35)
            art.ingot(x + 8, y + 20 - fall * 60, 12, 7.5)
        }
        for k in traps { emoji("🪤", NSRect(x: CGFloat(k % cols) * ts + 5, y: CGFloat(k / cols) * ts + 9, width: 19, height: 19)) }
        if let l = lure, blink(l.left) {
            let x = (CGFloat(l.x) + 0.5) * ts, y = (CGFloat(l.y) + 0.5) * ts
            art.glow(x, y, 30 + 5 * CGFloat(sin(artTime * 6)), LodeRGB(1, 0.5, 0.3), 0.5)
            emoji("🍖", NSRect(x: x - 11, y: y - 8, width: 22, height: 22))
        }
        if let d = drop, d.visible {
            let x = (CGFloat(d.x) + 0.5) * ts, y = (CGFloat(d.y) + 0.5) * ts + 1.5 * CGFloat(sin(artTime * 4))
            art.glow(x, y, 24, d.bonus.color, 0.7)
            art.frame(x - 13, y - 13, 26, 26, 13, 1.5, d.bonus.color, 0.8)
            emoji(d.bonus.icon, NSRect(x: x - 12, y: y - 12, width: 24, height: 24))
        }
    }

    /// Действующие эффекты с обратным отсчётом — сверху поля
    func drawEffects(_ art: LodeArt) {
        let list = LodeBonus.allCases.filter { on($0) }
        let w: CGFloat = 54, gap: CGFloat = 5
        var x = (CGFloat(cols) * ts - CGFloat(list.count) * (w + gap) + gap) / 2
        for b in list {
            let left = effects[b] ?? 0
            art.rbox(x, 3, w, 25, 7, .black, 0.72)
            art.frame(x, 3, w, 25, 7, 1.5, b.color, blink(left) ? 0.9 : 0.25)
            emoji(b.icon, NSRect(x: x + 4, y: 5, width: 20, height: 20))
            drawString(left.isFinite ? "\(Int(left.rounded(.up)))" : "1", NSRect(x: x + 25, y: 6, width: w - 28, height: 18), size: 14, color: .white, align: .center, bold: true)
            x += w + gap
        }
    }

    func drawBanner(_ art: LodeArt) {
        guard bannerT > 0, let e = banner else { return }
        let a = CGFloat(min(1, bannerT * 1.5)), W = CGFloat(cols) * ts
        art.grad(0, 34, W, 46, 0, .black, 0.7 * a, theme.bot, 0.7 * a)
        art.box(0, 34, W, 1, theme.edge, 0.8 * a)
        art.box(0, 80, W, 1, theme.edge, 0.8 * a)
        drawString(T(e.title), NSRect(x: 0, y: 36, width: W, height: 24), size: 18, color: NSColor(calibratedRed: 1, green: 0.88, blue: 0.4, alpha: a), align: .center, bold: true)
        drawString(T(e.text), NSRect(x: 0, y: 59, width: W, height: 18), size: 12, color: NSColor(white: 1, alpha: 0.85 * a), align: .center)
    }

    func slotRect(_ k: Int) -> NSRect { return NSRect(x: 24 + CGFloat(k) * 65, y: 523, width: 60, height: 40) }

    /// Запас под полем: выбранный инструмент обведён и подписан клавишей
    func drawStock(_ art: LodeArt) {
        let list = shownStock
        if list.isEmpty {
            drawString(T("Собранные бонусы появятся здесь"), NSRect(x: fx, y: 535, width: 500, height: 18), size: 12, color: NSColor(white: 1, alpha: 0.35))
        }
        for (k, b) in list.enumerated() {
            let r = slotRect(k), chosen = b == selected
            art.rbox(r.minX, r.minY, r.width, r.height, 8, chosen ? theme.edge : .black, chosen ? 0.28 : 0.4)
            art.frame(r.minX, r.minY, r.width, r.height, 8, chosen ? 2 : 1, chosen ? .gold : b.color, chosen ? 1 : 0.5)
            emoji(b.icon, NSRect(x: r.minX + 4, y: r.minY + 7, width: 27, height: 27))
            drawString("\(stock[b] ?? 0)", NSRect(x: r.minX + 33, y: r.minY + 4, width: 24, height: 18), size: 14, color: .white, align: .center, bold: true)
            let key = LodeBonus.tools.contains(b) ? (chosen ? "E" : "") : "␣"
            drawString(key, NSRect(x: r.minX + 33, y: r.minY + 22, width: 24, height: 14), size: 11, color: NSColor(white: 1, alpha: 0.7), align: .center, bold: true)
        }
    }
}

final class LodeWindowController: NSObject, NSWindowDelegate {
    static let shared = LodeWindowController()
    private var window: NSWindow?
    private var game: LodeView?

    private var title: String { return "Lode Runner" }

    func show() {
        if window == nil {
            let size = NSSize(width: 1044, height: 590)
            LodeSound.warmUp()
            let v = LodeView(frame: NSRect(origin: .zero, size: size))
            let w = NSWindow(contentRect: NSRect(origin: .zero, size: size),
                             styleMask: [.titled, .closable, .miniaturizable],
                             backing: .buffered, defer: false)
            w.isReleasedWhenClosed = false
            GameHost.install(w, v)
            w.delegate = self
            if !w.setFrameUsingName("LodeRunnerWindow") { w.center() }
            w.setFrameAutosaveName("LodeRunnerWindow")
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
