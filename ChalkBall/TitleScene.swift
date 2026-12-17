import SpriteKit
import SwiftUI
#if canImport(UIKit)
import UIKit
#else
import AppKit
#endif

/// Титульный экран: надпись «Мелок» и плитки уровней.
/// Открытые уровни — в полную яркость, закрытые — полупрозрачные. Нажатие на открытый — старт с него.
final class TitleScene: SKScene {

    private var tiles: [(node: SKNode, level: Int)] = []
    // листающиеся страницы уровней
    private let perPage = 36
    private let pageCount = 2
    private var pagesNode = SKNode()
    private var page = 0
    /// Последняя открытая страница уровней. Живёт, пока запущено приложение:
    /// при новом запуске — снова первая страница.
    private static var lastPage = 0
    private var dots: [SKShapeNode] = []
    private var arrowPrev: SKNode?
    private var arrowNext: SKNode?
    private var dragStart: CGPoint?
    private var dragOrigin: CGFloat = 0
    private var dragMoved = false
    private var lastDragX: CGFloat = 0
    private var lastDragTime: TimeInterval = 0
    private var dragVelocity: CGFloat = 0
    private var hintShown = false
    private var restartButton: SKNode?
    private var recordsButton: SKNode?
    /// Шестерёнка в правом верхнем углу — окно выбора иконки приложения.
    private var gearButton: SKNode?
    /// Режим выбора уровня для редактора (нажали «Редактор уровней»).
    private var editMode = false
    private var scoresObserver: NSObjectProtocol?
    private var tileSize: CGFloat = 60
    private var builtSize = CGSize.zero
    private var builtInsets = EdgeInsets()
    private var observer: NSObjectProtocol?

    override func didMove(to view: SKView) {
        backgroundColor = Chalk.board
        observer = NotificationCenter.default.addObserver(forName: SafeArea.changed, object: nil, queue: .main) { [weak self] _ in
            self?.rebuild()
        }
        // результаты пришли из Game Center — перерисовать звёзды на плитках
        scoresObserver = NotificationCenter.default.addObserver(forName: Scores.changed, object: nil, queue: .main) { [weak self] _ in
            guard let self, self.dialog == nil, !self.launching else { return }
            self.rebuild(force: true)
        }
        rebuild()
    }

    override func willMove(from view: SKView) {
        if let o = observer { NotificationCenter.default.removeObserver(o) }
        if let o = scoresObserver { NotificationCenter.default.removeObserver(o) }
    }

    override func didChangeSize(_ oldSize: CGSize) {
        super.didChangeSize(oldSize)
        rebuild()
    }

    private func rebuild(force: Bool = false) {
        guard view != nil, size.width > 50, size.height > 50 else { return }
        let insets = SafeArea.insets
        if size == builtSize && insets == builtInsets && !children.isEmpty && !force { return }
        builtSize = size
        builtInsets = insets
        removeAllChildren()
        tiles.removeAll()

        let W = size.width, H = size.height
        let board = SKSpriteNode(texture: Chalk.boardTexture(size: size), size: size)
        board.anchorPoint = .zero
        board.zPosition = -10
        addChild(board)

        // надпись «Мелок», нарисованная мелом
        let titleH: CGFloat = 76
        let title = SKSpriteNode(texture: Chalk.titleTexture(height: titleH))
        title.position = CGPoint(x: W / 2, y: H - insets.top - 40 - title.size.height / 2)
        addChild(title)
        if let notice = LevelOverrides.pendingNotice {        // «Уровень N сохранён» после редактора
            LevelOverrides.pendingNotice = nil
            let t = SKSpriteNode(texture: Chalk.textTexture(notice, fontSize: 20))
            t.position = CGPoint(x: W / 2, y: title.position.y - title.size.height / 2 - 18)
            t.zPosition = 5
            addChild(t)
            t.run(.sequence([.wait(forDuration: 2.2), .fadeOut(withDuration: 0.4), .removeFromParent()]))
        }
        // шестерёнка — выбор иконки (если система позволяет менять иконку)
        if Self.canChangeIcon && !editMode {
            let gear = SKSpriteNode(texture: Chalk.iconTexture(.gear))
            gear.position = CGPoint(x: W - insets.trailing - 30, y: H - insets.top - 24)
            gear.alpha = 0.85
            gear.zPosition = 5
            addChild(gear)
            gearButton = gear
        } else {
            gearButton = nil
        }
        if editMode {
            title.alpha = 0.25
            let hint = SKSpriteNode(texture: Chalk.textTexture(loc("Выберите уровень для редактирования"), fontSize: 19))
            hint.position = title.position
            hint.zPosition = 1
            addChild(hint)
        }

        // кнопка «Рекорды» — в самом низу
        let btnW = min(W - 64, 320), btnH: CGFloat = 54
        let rec = SKNode()
        rec.addChild(SKSpriteNode(texture: Chalk.buttonTexture(size: CGSize(width: btnW, height: btnH), seed: 78)))
        let recText = SKSpriteNode(texture: Chalk.textTexture(loc("Рекорды") + "  \(Scores.totalStars) " + loc("из") + " \(Scores.maxTotalStars)", fontSize: 22))
        recText.position.x = 12
        rec.addChild(recText)
        let recStar = SKSpriteNode(texture: Chalk.starTexture(radius: 10, filled: true, seed: 79))
        recStar.position = CGPoint(x: -recText.size.width / 2 - 2, y: 0)
        rec.addChild(recStar)
        rec.position = CGPoint(x: W / 2, y: max(insets.bottom, 16) + 24 + btnH / 2)
        addChild(rec)
        recordsButton = rec

        // кнопка «Редактор уровней» — над «Рекордами». В режиме редактора — «Готово».
        // (видна, только если в Debug.swift showLevelEditor = true)
        let btn = SKNode()
        btn.addChild(SKSpriteNode(texture: Chalk.buttonTexture(size: CGSize(width: btnW, height: btnH), seed: 77)))
        btn.addChild(SKSpriteNode(texture: Chalk.textTexture(loc(editMode ? "Готово" : "Редактор уровней"), fontSize: 24)))
        btn.position = CGPoint(x: W / 2, y: rec.position.y + btnH + 12)
        if Debug.showLevelEditor {
            addChild(btn)
            restartButton = btn
        } else {
            restartButton = nil
            editMode = false
        }
        let lowest = Debug.showLevelEditor ? btn : rec      // верхняя из нижних кнопок — от неё считается сетка

        // блок уровней 6×6 на странице; страницы листаются влево-вправо
        let cols = 6, rows = 6
        let count = cols * rows
        let gridTop = title.position.y - title.size.height / 2 - 40
        let gridBottom = lowest.position.y + btnH / 2 + 50
        pagesNode = SKNode()
        addChild(pagesNode)
        let gap: CGFloat = 10
        let fitW = (W - 52 - gap * CGFloat(cols - 1)) / CGFloat(cols)   // по краям место под стрелки
        let fitH = (gridTop - gridBottom - gap * CGFloat(rows - 1)) / CGFloat(rows)
        let tile = min(82, fitW, fitH)
        tileSize = tile
        let maxLevel = Progress.maxLevel
        for pg in 0..<pageCount {
            let pageNode = SKNode()
            pageNode.position = CGPoint(x: CGFloat(pg) * W, y: 0)
            pagesNode.addChild(pageNode)
            for i in 0..<count {
                let level = pg * perPage + i + 1
                let r = i / cols, c = i % cols
                let rowW = CGFloat(cols) * tile + CGFloat(cols - 1) * gap
                let x = W / 2 - rowW / 2 + tile / 2 + CGFloat(c) * (tile + gap)
                let y = gridTop - tile / 2 - CGFloat(r) * (tile + gap)
                let n = makeTile(level: level, size: tile)
                n.name = "tile\(level)"
                n.position = CGPoint(x: x, y: y)
                n.alpha = (level <= Levels.all.count && (editMode || level <= maxLevel)) ? 1 : 0.3
                pageNode.addChild(n)
                tiles.append((n, level))
            }
        }

        // точки страниц
        dots.removeAll()
        let gridLow = gridTop - CGFloat(rows) * tile - CGFloat(rows - 1) * gap
        let dotsY = (gridLow + lowest.position.y + btnH / 2) / 2
        for pg in 0..<pageCount {
            let d = SKShapeNode(circleOfRadius: 5)
            d.lineWidth = 2
            d.strokeColor = UIColor.white.withAlphaComponent(0.8)
            d.position = CGPoint(x: W / 2 + (CGFloat(pg) - CGFloat(pageCount - 1) / 2) * 24, y: dotsY)
            addChild(d)
            dots.append(d)
        }
        // меловые стрелки по бокам блока
        let midY = (gridTop + gridLow) / 2
        let prev = SKSpriteNode(texture: Chalk.chevronTexture(left: true))
        prev.position = CGPoint(x: 12, y: midY)
        addChild(prev)
        arrowPrev = prev
        let next = SKSpriteNode(texture: Chalk.chevronTexture(left: false))
        next.position = CGPoint(x: W - 12, y: midY)
        addChild(next)
        arrowNext = next

        // открываем страницу, которая была открыта в прошлый раз (при запуске приложения — первую)
        page = min(pageCount - 1, max(0, Self.lastPage))
        pagesNode.position.x = -CGFloat(page) * W
        updatePageUI(animated: false)
        if !hintShown && page == 0 {      // лёгкий «толчок» — подсказка, что блок листается
            hintShown = true
            pagesNode.run(.sequence([.wait(forDuration: 0.8),
                                     .moveBy(x: -70, y: 0, duration: 0.3), .moveBy(x: 70, y: 0, duration: 0.35),
                                     .wait(forDuration: 0.15),
                                     .moveBy(x: -30, y: 0, duration: 0.2), .moveBy(x: 30, y: 0, duration: 0.25)]))
        }
    }

    // MARK: - Страницы

    private func updatePageUI(animated: Bool) {
        for (i, d) in dots.enumerated() {
            d.fillColor = i == page ? UIColor.white.withAlphaComponent(0.85) : .clear
        }
        let a = { (n: SKNode?, visible: Bool) in
            guard let n else { return }
            n.removeAction(forKey: "pulse")
            n.run(.fadeAlpha(to: visible ? 0.8 : 0, duration: animated ? 0.2 : 0))
            if visible {
                n.run(.repeatForever(.sequence([.fadeAlpha(to: 0.35, duration: 0.9), .fadeAlpha(to: 0.8, duration: 0.9)])), withKey: "pulse")
            }
        }
        a(arrowPrev, page > 0)
        a(arrowNext, page < pageCount - 1)
    }

    private func goTo(page p: Int) {
        page = max(0, min(pageCount - 1, p))
        Self.lastPage = page
        pagesNode.removeAllActions()
        let move = SKAction.moveTo(x: -CGFloat(page) * size.width, duration: 0.3)
        move.timingMode = .easeOut
        pagesNode.run(move)
        updatePageUI(animated: true)
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard dialog == nil, !launching, let p = touches.first?.location(in: self) else { return }
        // идёт «подсказка» (уровни покачиваются) или страница ещё доезжает — сразу ставим на место,
        // чтобы палец попал именно в ту плитку, которую видит игрок
        if pagesNode.hasActions() {
            pagesNode.removeAllActions()
            pagesNode.position.x = -CGFloat(page) * size.width
        }
        dragStart = p
        dragOrigin = pagesNode.position.x
        dragMoved = false
        lastDragX = p.x
        lastDragTime = touches.first?.timestamp ?? 0
        dragVelocity = 0
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard let start = dragStart, let t = touches.first else { return }
        let p = t.location(in: self)
        if abs(p.x - start.x) > 10 { dragMoved = true }
        guard dragMoved else { return }
        pagesNode.removeAllActions()
        var x = dragOrigin + (p.x - start.x)
        let minX = -CGFloat(pageCount - 1) * size.width
        if x > 0 { x *= 0.35 }                         // упругость на краях
        if x < minX { x = minX + (x - minX) * 0.35 }
        pagesNode.position.x = x
        let dt = max(t.timestamp - lastDragTime, 0.001)
        dragVelocity = (p.x - lastDragX) / CGFloat(dt)
        lastDragX = p.x
        lastDragTime = t.timestamp
    }

    // MARK: - Запуск уровня

    private var launching = false

    /// Выбранная плитка рассыпается мелом, затем с небольшой задержкой запускается уровень.
    private func launch(tile: SKNode, level: Int) {
        launching = true
        let s = tileSize
        let outline = Chalk.roundedRectOutline(size: CGSize(width: s, height: s), radius: min(14, s * 0.22))
            .map { convert($0, from: tile) }
        var wait = dustAlong(outline, closed: true)
        let digitsDY: CGFloat = Scores.isPassed(level: level) ? s * 0.1 : 0
        let digits = Chalk.textDustPoints("\(level)", fontSize: s * 0.4, fontName: "Chalkduster", step: 2)
            .map { convert(CGPoint(x: $0.x, y: $0.y + digitsDY), from: tile) }
        wait = max(wait, dust(points: digits))
        tile.run(.fadeOut(withDuration: 0.15))
        // уровень запускается, когда пыль от плитки полностью осыпалась
        run(.sequence([.wait(forDuration: wait + 0.05), .run { [weak self] in
            guard let self else { return }
            Nav.showGame(level: level, from: self)
        }]))
    }

    // MARK: - Меловое окно «Начать сначала?»

    private var dialog: SKNode?
    private var dialogYes: SKNode?
    private var dialogNo: SKNode?
    /// Линии окна (контуры рамки и кнопок) и точки букв — в координатах панели.
    private var dialogLines: [[CGPoint]] = []
    private var dialogTextDots: [[CGPoint]] = []
    private var dialogPanel: SKNode?
    private enum DialogKind { case restart, records, icons }
    private var dialogKind = DialogKind.restart
    private var dialogGC: SKNode?
    private var dialogReset: SKNode?
    /// Окно рекордов показывает таблицу «за все игры».
    private let recordsTotal = true
    private var dialogTabs: [SKNode] = []
    private var reloadRows: (() -> Void)?
    /// Что сделать по «Да» в окне подтверждения.
    private var confirmAction: (() -> Void)?
    private lazy var dotTexture = Chalk.dotTexture()

    private func askRestart() {
        askConfirm(title: loc("Начать сначала?"),
                   lines: [loc("Вы уверены? Все уровни,"), loc("кроме первого, закроются.")],
                   yes: loc("Да")) { Progress.reset() }
    }

    private func askResetAll() {
        // на Mac Game Center нет — вторая строка не нужна
        askConfirm(title: loc("Сбросить всё?"),
                   lines: ChalkPlatform.isMac ? [loc("Закроются уровни, сотрутся рекорды.")]
                                              : ["Закроются уровни, сотрутся рекорды.", "В Game Center звёзды продолжат копиться."],
                   yes: loc("Сбросить")) {
            Progress.resetEverything()
            TitleScene.lastPage = 0
        }
    }

    private func askConfirm(title: String, lines: [String], yes yesText: String, action: @escaping () -> Void) {
        guard dialog == nil else { return }
        dialogKind = .restart
        confirmAction = action
        let W = size.width, H = size.height
        let root = SKNode()
        root.zPosition = 100

        let dim = SKSpriteNode(color: UIColor.black.withAlphaComponent(0.55), size: size)
        dim.anchorPoint = .zero
        root.addChild(dim)

        let pw = min(W - 40, 330), ph: CGFloat = 210
        dialogLines = [Chalk.roundedRectOutline(size: CGSize(width: pw, height: ph), radius: 18)]
        dialogTextDots = []
        let panel = SKNode()
        panel.position = CGPoint(x: W / 2, y: H / 2)
        let bg = SKSpriteNode(color: Chalk.board, size: CGSize(width: pw - 8, height: ph - 8))
        panel.addChild(bg)
        panel.addChild(SKSpriteNode(texture: Chalk.roundedRectTexture(size: CGSize(width: pw, height: ph), radius: 18, seed: 501)))

        func label(_ t: String, _ fs: CGFloat, y: CGFloat, alpha: CGFloat = 1) {
            let n = SKSpriteNode(texture: Chalk.textTexture(t, fontSize: fs))
            n.position = CGPoint(x: 0, y: y)
            n.alpha = alpha
            panel.addChild(n)
            dialogTextDots.append(Chalk.textDustPoints(t, fontSize: fs).map { CGPoint(x: $0.x, y: $0.y + y) })
        }
        label(title, 26, y: 58)
        label(lines[0], 17, y: 18, alpha: 0.8)
        if lines.count > 1 { label(lines[1], 17, y: -6, alpha: 0.8) }

        let bw: CGFloat = (pw - 60) / 2, bh: CGFloat = 46
        let no = makeDialogButton(loc("Отмена"), size: CGSize(width: bw, height: bh), seed: 502)
        no.position = CGPoint(x: -bw / 2 - 10, y: -62)
        panel.addChild(no)
        let yes = makeDialogButton(yesText, size: CGSize(width: bw, height: bh), seed: 503)
        yes.position = CGPoint(x: bw / 2 + 10, y: -62)
        panel.addChild(yes)
        for (b, t) in [(no, loc("Отмена")), (yes, yesText)] {
            dialogLines.append(Chalk.roundedRectOutline(size: CGSize(width: bw, height: bh), radius: bh / 2)
                .map { CGPoint(x: $0.x + b.position.x, y: $0.y + b.position.y) })
            dialogTextDots.append(Chalk.textDustPoints(t, fontSize: 20)
                .map { CGPoint(x: $0.x + b.position.x, y: $0.y + b.position.y) })
        }
        dialogPanel = panel
        root.addChild(panel)

        // появление
        dim.alpha = 0
        dim.run(.fadeIn(withDuration: 0.2))
        panel.setScale(0.85)
        panel.alpha = 0
        panel.run(.group([.fadeIn(withDuration: 0.2), .scale(to: 1, duration: 0.2)]))

        addChild(root)
        dialog = root
        dialogYes = yes
        dialogNo = no
    }

    // MARK: - Меловое окно «Рекорды»

    private func showRecords() {
        guard dialog == nil else { return }
        dialogKind = .records
        let W = size.width, H = size.height
        let root = SKNode()
        root.zPosition = 100
        let dim = SKSpriteNode(color: UIColor.black.withAlphaComponent(0.55), size: size)
        dim.anchorPoint = .zero
        root.addChild(dim)

        let pw = min(W - 32, 340), ph: CGFloat = 480
        dialogLines = [Chalk.roundedRectOutline(size: CGSize(width: pw, height: ph), radius: 18)]
        dialogTextDots = []
        let panel = SKNode()
        panel.position = CGPoint(x: W / 2, y: H / 2)
        panel.addChild(SKSpriteNode(color: Chalk.board, size: CGSize(width: pw - 8, height: ph - 8)))
        panel.addChild(SKSpriteNode(texture: Chalk.roundedRectTexture(size: CGSize(width: pw, height: ph), radius: 18, seed: 511)))

        func label(_ t: String, _ fs: CGFloat, y: CGFloat, alpha: CGFloat = 1, in parent: SKNode) {
            let n = SKSpriteNode(texture: Chalk.textTexture(t, fontSize: fs))
            n.position = CGPoint(x: 0, y: y)
            n.alpha = alpha
            parent.addChild(n)
            dialogTextDots.append(Chalk.textDustPoints(t, fontSize: fs).map { CGPoint(x: $0.x, y: $0.y + y) })
        }
        label(loc("Рекорды"), 26, y: 196, in: panel)
        let stars = Chalk.starRow(earned: 3, of: 3, radius: 9, spacing: 22, seed: 512)
        stars.position = CGPoint(x: 0, y: 162)
        panel.addChild(stars)
        label(loc("Звёзд:") + " \(Scores.totalStars) " + loc("из") + " \(Scores.maxTotalStars)", 21, y: 128, in: panel)
        label(loc("Уровней:") + " \(Scores.levelsPassed) " + loc("из") + " \(Levels.all.count) · " + loc("за все игры:") + " \(Scores.lifetimeStars)", 16, y: 100, alpha: 0.8, in: panel)

        let showGC = !ChalkPlatform.isMac          // на Mac Game Center нет: ни таблицы лучших, ни кнопки
        if showGC { label("Лучшие игроки за всё время", 18, y: 64, alpha: 0.9, in: panel) }
        dialogTabs = []
        let markTab = {}

        // строки таблицы — заполняются, когда придут данные из Game Center
        let rows = SKNode()
        panel.addChild(rows)
        let gc = GameCenter.shared
        if showGC && !gc.isAuthenticated { label("Game Center не подключён", 16, y: 22, alpha: 0.7, in: rows) }

        let bw: CGFloat = (pw - 60) / 2, bh: CGFloat = 46
        let gcButton = makeDialogButton("Game Center", size: CGSize(width: bw, height: bh), seed: 513)
        gcButton.position = CGPoint(x: -bw / 2 - 10, y: -160)
        if showGC { panel.addChild(gcButton) }
        let close = makeDialogButton(loc("Закрыть"), size: CGSize(width: bw, height: bh), seed: 514)
        close.position = CGPoint(x: showGC ? bw / 2 + 10 : 0, y: -160)
        panel.addChild(close)
        // «Сбросить всё» — во всю ширину под остальными кнопками, потусклее
        let resetSize = CGSize(width: pw - 40, height: 40)
        let reset = SKNode()
        reset.addChild(SKSpriteNode(texture: Chalk.buttonTexture(size: resetSize, seed: 515)))
        reset.addChild(SKSpriteNode(texture: Chalk.textTexture(loc("Сбросить все результаты"), fontSize: 17)))
        reset.alpha = 0.7
        reset.position = CGPoint(x: 0, y: -213)
        panel.addChild(reset)
        dialogLines.append(Chalk.roundedRectOutline(size: resetSize, radius: 20)
            .map { CGPoint(x: $0.x, y: $0.y + reset.position.y) })
        dialogTextDots.append(Chalk.textDustPoints(loc("Сбросить все результаты"), fontSize: 17)
            .map { CGPoint(x: $0.x, y: $0.y + reset.position.y) })
        for (b, t) in (showGC ? [(gcButton, "Game Center")] : []) + [(close, loc("Закрыть"))] {
            dialogLines.append(Chalk.roundedRectOutline(size: CGSize(width: bw, height: bh), radius: bh / 2)
                .map { CGPoint(x: $0.x + b.position.x, y: $0.y + b.position.y) })
            dialogTextDots.append(Chalk.textDustPoints(t, fontSize: 20)
                .map { CGPoint(x: $0.x + b.position.x, y: $0.y + b.position.y) })
        }
        dialogPanel = panel
        root.addChild(panel)
        dim.alpha = 0
        dim.run(.fadeIn(withDuration: 0.2))
        panel.setScale(0.85)
        panel.alpha = 0
        panel.run(.group([.fadeIn(withDuration: 0.2), .scale(to: 1, duration: 0.2)]))
        addChild(root)
        dialog = root
        dialogNo = close
        dialogGC = gcButton
        dialogReset = reset

        guard gc.isAuthenticated else { return }
        var request = 0
        reloadRows = { [weak self] in
            guard let self else { return }
            markTab()
            request += 1
            let mine = request, total = self.recordsTotal
            rows.removeAllChildren()
            label("Загрузка…", 16, y: 22, alpha: 0.7, in: rows)
            Task { @MainActor [weak self] in
            let result = await gc.loadTopStars(count: 5, total: total)
            guard let self, self.dialogPanel === panel, mine == request else { return }
            rows.removeAllChildren()
            guard let result, !result.top.isEmpty else {
                label("Пока нет результатов", 16, y: 22, alpha: 0.7, in: rows)
                return
            }
            func short(_ n: String) -> String { n.count > 16 ? String(n.prefix(15)) + "…" : n }
            var y: CGFloat = 26
            for r in result.top {
                label("\(r.rank). \(short(r.name)) — \(r.stars)", 16, y: y, alpha: r.isMe ? 1 : 0.75, in: rows)
                y -= 24
            }
            if let me = result.me, !result.top.contains(where: { $0.isMe }) {
                label("Вы: \(me.rank) место — \(me.stars)", 16, y: y - 10, in: rows)
            }
            }
        }
        reloadRows?()
    }

    // MARK: - Меловое окно «Иконка приложения»

    /// Иконки на выбор: первая — основная (AppIcon), остальные — альтернативные AppIcon2…AppIcon6
    /// из Assets.xcassets (в настройках сборки — ASSETCATALOG_COMPILER_ALTERNATE_APPICON_NAMES).
    /// Превью в окне — картинки IconChoice1…IconChoice6.
    private static let iconNames: [String?] = [nil, "AppIcon2", "AppIcon3", "AppIcon4", "AppIcon5", "AppIcon6"]
    private var dialogIcons: [(node: SKNode, index: Int)] = []
    private var dialogIconMark: SKNode?

    private func showIconPicker() {
        guard dialog == nil else { return }
        dialogKind = .icons
        let W = size.width, H = size.height
        let root = SKNode()
        root.zPosition = 100
        let dim = SKSpriteNode(color: UIColor.black.withAlphaComponent(0.55), size: size)
        dim.anchorPoint = .zero
        root.addChild(dim)

        let pw = min(W - 32, 340), ph: CGFloat = 400
        dialogLines = [Chalk.roundedRectOutline(size: CGSize(width: pw, height: ph), radius: 18)]
        dialogTextDots = []
        let panel = SKNode()
        panel.position = CGPoint(x: W / 2, y: H / 2)
        panel.addChild(SKSpriteNode(color: Chalk.board, size: CGSize(width: pw - 8, height: ph - 8)))
        panel.addChild(SKSpriteNode(texture: Chalk.roundedRectTexture(size: CGSize(width: pw, height: ph), radius: 18, seed: 520)))

        let titleText = "Иконка приложения"
        let t = SKSpriteNode(texture: Chalk.textTexture(titleText, fontSize: 24))
        t.position = CGPoint(x: 0, y: 160)
        panel.addChild(t)
        dialogTextDots.append(Chalk.textDustPoints(titleText, fontSize: 24).map { CGPoint(x: $0.x, y: $0.y + 160) })

        // 6 иконок: 2 ряда по 3
        let gap: CGFloat = 20
        let cell = min(84, (pw - 40 - 2 * gap) / 3)
        dialogIcons = []
        for i in 0..<Self.iconNames.count {
            let r = i / 3, c = i % 3
            let n = SKSpriteNode(texture: SKTexture(imageNamed: "IconChoice\(i + 1)"))
            n.size = CGSize(width: cell, height: cell)
            n.position = CGPoint(x: (CGFloat(c) - 1) * (cell + gap), y: 118 - cell / 2 - CGFloat(r) * (cell + gap))
            panel.addChild(n)
            dialogIcons.append((n, i))
        }
        // меловая рамка вокруг выбранной
        let mark = SKSpriteNode(texture: Chalk.roundedRectTexture(size: CGSize(width: cell + 14, height: cell + 14),
                                                                   radius: cell * 0.26, seed: 521))
        mark.zPosition = 1
        let current = Self.iconNames.firstIndex(of: Self.currentIconName) ?? 0
        mark.position = dialogIcons[current].node.position
        panel.addChild(mark)
        dialogIconMark = mark

        let bw: CGFloat = min(160, pw - 60), bh: CGFloat = 46
        let close = makeDialogButton("Закрыть", size: CGSize(width: bw, height: bh), seed: 522)
        close.position = CGPoint(x: 0, y: -152)
        panel.addChild(close)
        dialogLines.append(Chalk.roundedRectOutline(size: CGSize(width: bw, height: bh), radius: bh / 2)
            .map { CGPoint(x: $0.x, y: $0.y + close.position.y) })
        dialogTextDots.append(Chalk.textDustPoints("Закрыть", fontSize: 20)
            .map { CGPoint(x: $0.x, y: $0.y + close.position.y) })

        dialogPanel = panel
        root.addChild(panel)
        dim.alpha = 0
        dim.run(.fadeIn(withDuration: 0.2))
        panel.setScale(0.85)
        panel.alpha = 0
        panel.run(.group([.fadeIn(withDuration: 0.2), .scale(to: 1, duration: 0.2)]))
        addChild(root)
        dialog = root
        dialogNo = close
    }

    /// Поставить иконку i (0 — основная). Система сама покажет сообщение о смене иконки.
    private func chooseIcon(_ i: Int) {
        guard let mark = dialogIconMark, i < dialogIcons.count else { return }
        let name = Self.iconNames[i]
        guard name != Self.currentIconName else { return }
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        mark.removeAllActions()
        mark.run(.move(to: dialogIcons[i].node.position, duration: 0.2))
        #if os(iOS)
        UIApplication.shared.setAlternateIconName(name) { [weak self] error in
            guard error != nil else { return }
            DispatchQueue.main.async {        // не получилось — рамка возвращается на прежнюю иконку
                guard let self, let mark = self.dialogIconMark else { return }
                let back = Self.iconNames.firstIndex(of: Self.currentIconName) ?? 0
                mark.run(.move(to: self.dialogIcons[back].node.position, duration: 0.2))
            }
        }
        #endif
    }

    /// Можно ли менять иконку (на Mac — нет: шестерёнки там нет).
    private static var canChangeIcon: Bool {
        #if os(iOS)
        return UIApplication.shared.supportsAlternateIcons
        #else
        return false
        #endif
    }

    private static var currentIconName: String? {
        #if os(iOS)
        return UIApplication.shared.alternateIconName
        #else
        return nil
        #endif
    }

    private func makeDialogButton(_ text: String, size s: CGSize, seed: UInt64) -> SKNode {
        let n = SKNode()
        n.addChild(SKSpriteNode(texture: Chalk.buttonTexture(size: s, seed: seed)))
        n.addChild(SKSpriteNode(texture: Chalk.textTexture(text, fontSize: 20)))
        return n
    }

    private func dialogTouch(_ p: CGPoint) {
        guard let root = dialog else { return }
        func hit(_ n: SKNode?) -> Bool {
            guard let n, let parent = n.parent else { return false }
            return n.calculateAccumulatedFrame().insetBy(dx: -6, dy: -6).contains(root.convert(p, to: parent))
        }
        if dialogKind == .icons {
            if let t = dialogIcons.first(where: { hit($0.node) }) {
                chooseIcon(t.index)
            } else if hit(dialogNo) || !hit(dialogPanel) {
                closeDialog(thenRebuild: false)
            }
            return
        }
        if dialogKind == .records {
            if hit(dialogGC) {
                dialogGC?.run(.sequence([.scale(to: 0.95, duration: 0.08), .scale(to: 1, duration: 0.1)]))
                GameCenter.shared.showLeaderboards()
            } else if hit(dialogReset) {
                closeDialog(thenRebuild: false)          // окно рекордов осыпается — появляется подтверждение
                run(.sequence([.wait(forDuration: 0.35), .run { [weak self] in self?.askResetAll() }]))
            } else if hit(dialogNo) || !hit(dialogPanel) {
                closeDialog(thenRebuild: false)
            }
            return
        }
        if hit(dialogYes) {
            confirmAction?()
            confirmAction = nil
            closeDialog(thenRebuild: true)
        } else if hit(dialogNo) {
            confirmAction = nil
            closeDialog(thenRebuild: false)
        }
    }

    /// Окно рассыпается так же, как линии в игре: пыль бежит волной вдоль каждой линии и букв.
    private func closeDialog(thenRebuild: Bool) {
        guard let root = dialog, let panel = dialogPanel else { return }
        dialog = nil; dialogYes = nil; dialogNo = nil; dialogPanel = nil; dialogGC = nil; dialogReset = nil
        dialogTabs = []; reloadRows = nil
        dialogIcons = []; dialogIconMark = nil
        let toScene = { (p: CGPoint) in self.convert(p, from: panel) }
        for line in dialogLines { dustAlong(line.map(toScene), closed: true) }
        for dots in dialogTextDots { dust(points: dots.map(toScene)) }
        dialogLines = []; dialogTextDots = []
        root.run(.sequence([.fadeOut(withDuration: 0.2), .removeFromParent()]))
        if thenRebuild {
            run(.sequence([.wait(forDuration: 0.3), .run { [weak self] in self?.rebuild(force: true) }]))
        }
    }

    /// Пыль вдоль ломаной — как dissolve в GameScene.
    @discardableResult
    private func dustAlong(_ points: [CGPoint], closed: Bool) -> TimeInterval {
        guard points.count >= 2 else { return 0 }
        let seq = closed ? points + [points[0]] : points
        var samples: [CGPoint] = []
        var carry: CGFloat = 0
        for i in 1..<seq.count {
            let a = seq[i - 1], b = seq[i]
            let len = Geo.dist(a, b)
            var d = carry
            while d < len {
                let t = d / len
                samples.append(CGPoint(x: a.x + (b.x - a.x) * t, y: a.y + (b.y - a.y) * t))
                d += 4
            }
            carry = d - len
        }
        return dust(points: samples)
    }

    @discardableResult
    private func dust(points: [CGPoint]) -> TimeInterval {
        var end: TimeInterval = 0
        for (i, p) in points.enumerated() {
            let dot = SKSpriteNode(texture: dotTexture)
            dot.setScale(CGFloat.random(in: 0.45...1.0))
            dot.position = CGPoint(x: p.x + .random(in: -1.5...1.5), y: p.y + .random(in: -1.5...1.5))
            dot.alpha = .random(in: 0.5...0.9)
            dot.zPosition = 110
            addChild(dot)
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

    private func makeTile(level: Int, size s: CGFloat) -> SKNode {
        let node = SKNode()
        let frame = SKSpriteNode(texture: Chalk.tileTexture(size: s, seed: UInt64(200 + level)))
        node.addChild(frame)
        let label = SKLabelNode(fontNamed: "Chalkduster")
        label.text = "\(level)"
        label.fontSize = s * 0.4
        label.fontColor = UIColor.white.withAlphaComponent(0.9)
        label.verticalAlignmentMode = .center
        label.horizontalAlignmentMode = .center
        node.addChild(label)
        // пройденный уровень — внизу плитки звёзды за лучший результат
        let earned = Scores.stars(level: level)
        if Scores.isPassed(level: level) && level <= Levels.all.count {
            label.position.y = s * 0.1
            label.fontSize = s * 0.36
            let row = Chalk.starRow(earned: earned, of: Scores.maxStars, radius: s * 0.085, spacing: s * 0.23,
                                    seed: UInt64(300 + level * 3))
            row.position.y = -s * 0.28
            node.addChild(row)
        }
        return node
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard let p = touches.first?.location(in: self) else { return }
        if launching { return }
        if dialog != nil { dialogTouch(p); return }
        defer { dragStart = nil }
        if dragMoved, let start = dragStart {
            let dx = p.x - start.x
            var target = page
            if dx < -size.width * 0.2 || dragVelocity < -500 { target = page + 1 }
            if dx > size.width * 0.2 || dragVelocity > 500 { target = page - 1 }
            goTo(page: target)
            return
        }
        if let a = arrowNext, page < pageCount - 1, Geo.dist(p, a.position) < 30 { goTo(page: page + 1); return }
        if let a = arrowPrev, page > 0, Geo.dist(p, a.position) < 30 { goTo(page: page - 1); return }
        if let g = gearButton, Geo.dist(p, g.position) < 30 {
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            g.run(.rotate(byAngle: -.pi / 4, duration: 0.25))
            showIconPicker()
            return
        }
        if let b = recordsButton, b.calculateAccumulatedFrame().insetBy(dx: -6, dy: -6).contains(p) {
            b.run(.sequence([.scale(to: 0.95, duration: 0.08), .scale(to: 1, duration: 0.1)]))
            showRecords()
            return
        }
        if let b = restartButton, b.calculateAccumulatedFrame().insetBy(dx: -6, dy: -6).contains(p) {
            // «Редактор уровней»: плитки переходят в режим выбора уровня для редактирования
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            editMode.toggle()
            rebuild(force: true)
            return
        }
        let hit = tileSize / 2 + 4
        for t in tiles {
            guard let parent = t.node.parent else { continue }
            let q = convert(p, to: parent)
            guard abs(q.x - t.node.position.x) < hit && abs(q.y - t.node.position.y) < hit else { continue }
            if editMode && t.level <= Levels.all.count {
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                editMode = false
                launching = true
                Nav.showEditor(level: t.level, from: self)
            } else if t.level <= Progress.maxLevel && t.level <= Levels.all.count {
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                launch(tile: t.node, level: t.level)
            } else {
                t.node.run(.sequence([.moveBy(x: -5, y: 0, duration: 0.05), .moveBy(x: 10, y: 0, duration: 0.08),
                                      .moveBy(x: -5, y: 0, duration: 0.05)]))
            }
            return
        }
    }
}
