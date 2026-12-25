// Показ. Управляет им один объект Show, а картинок может быть сколько угодно: экран зрителей, экран докладчика, ещё один проектор.
// Все они одинаковые и живые: щелчок, видео, указка и рисование работают на любом и сразу видны на остальных.
import AppKit
import CoreImage
import SwiftUI
import AVFoundation

final class ShowWindow: NSWindow {
    var keys: ((NSEvent) -> Bool)?
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }
    override func constrainFrameRect(_ r: NSRect, to s: NSScreen?) -> NSRect { r }
    /// Клавиши одинаково действуют, на каком бы экране ни щёлкнули последним
    override func sendEvent(_ ev: NSEvent) {
        if ev.type == .keyDown, !ev.modifierFlags.contains(.command), keys?(ev) == true { return }
        super.sendEvent(ev)
    }
}

/// Кнопки срабатывают с первого щелчка, даже если перед этим щёлкали на другом мониторе
final class LiveHost<V: View>: NSHostingView<V> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

enum ShowRole: String, CaseIterable {
    case presenter, show, off
    var name: String { self == .presenter ? "Докладчик" : (self == .show ? "Показ" : "Не занят") }
    var icon: String { self == .presenter ? "person.wave.2.fill" : (self == .show ? "play.rectangle.fill" : "display") }
    var tint: Color { self == .presenter ? Tint.orange : (self == .show ? Tint.green : Tint.gray) }
}

extension NSScreen {
    var number: CGDirectDisplayID { (deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value ?? 0 }
}

final class Show: NSObject, ObservableObject {
    static private(set) var current: Show?
    /// Открывать ли экран докладчика, когда мониторов два
    static var usesPresenter: Bool {
        get { !UserDefaults.standard.bool(forKey: "noPresenter") }
        set { UserDefaults.standard.set(!newValue, forKey: "noPresenter") }
    }
    enum Tool { case none, laser, pen }
    struct Clip { let film: Film, id: String, item: Item, renderer: Renderer, full: Bool; var across = 1 }
    struct Stroke { var color: NSColor, points: [CGPoint] }     // в пунктах слайда

    let e: Editor
    @Published private(set) var order: [Int]
    @Published private(set) var pos: Int
    @Published private(set) var black = false
    @Published private(set) var roles: [CGDirectDisplayID: ShowRole] = [:]
    @Published private(set) var focus: Film?            // видео, которым управляет пульт докладчика
    @Published private(set) var waiting = 0             // сколько щелчков ещё осталось на этом слайде
    @Published private(set) var waitingFilm = false
    private(set) var stage: AnimStage?                  // анимация слайда вместе с очередью видео
    @Published var tool = Tool.none { didSet { if tool != .laser { laser(nil) } } }
    @Published var ink = NSColor(srgbRed: 0.95, green: 0.15, blue: 0.15, alpha: 1)
    @Published var grid = false
    @Published var screens = false
    @Published private var spent = 0.0
    @Published private(set) var since: Date? = Date()

    let rec: Rec?                                       // показ записывается
    private(set) var lives: [(id: String, item: Item, renderer: Renderer)] = []     // места живой камеры
    private var ghosts = Set<String>(), cues: [DispatchWorkItem] = []               // что в показе не рисуется; щелчки из записи
    private(set) var clips: [Clip] = []
    private var carry: [(film: Film, key: String, left: Int)] = []      // звук, который смена слайда не прерывает
    private(set) var large: Film?                       // видео на весь экран
    private(set) var strokes: [String: [Stroke]] = [:]
    private(set) var image: CGImage?
    private var play: TransitPlay?, advance: DispatchWorkItem?      // переход, который идёт сейчас; смена слайда по времени
    private var hollow = Set<String>(), paused: [Film] = [], typed = ""
    private(set) var gifs: [(spot: Gif.Spot, frames: [CGImage], area: CGRect)] = []
    private var spots: [Spot]?, cameFrom: Int?, away: NSObjectProtocol?      // ссылки слайда; откуда по ним пришли; ждём возвращения из браузера
    private var windows: [NSWindow] = [], surfaces: [ShowSurface] = []
    private var options: NSApplication.PresentationOptions = [], awake: NSObjectProtocol?, watch: NSObjectProtocol?, layout = ""

    // MARK: Начало и конец

    /// presenter: nil — как решено в настройках; true — экран докладчика нужен даже на одном мониторе
    static func start(_ e: Editor, from: Int, presenter: Bool? = nil, rec: Rec? = nil) {
        current?.finish()
        e.canvas?.films.film?.pause()
        guard !NSScreen.screens.isEmpty else { return }
        let s = Show(e, from: from, rec)
        current = s
        if rec == nil, s.order.contains(where: { Cameo.on(e.deck.tree(e.slides[$0])) != nil }) { Cam.shared.want("show", camera: true) }
        e.canvas?.syncCam()          // в редакторе камера пока не нужна
        s.options = NSApp.presentationOptions
        NSApp.presentationOptions = [.hideDock, .hideMenuBar]
        s.awake = ProcessInfo.processInfo.beginActivity(options: [.idleDisplaySleepDisabled, .userInitiated], reason: "Slide show")     // экран не гаснет во время показа
        Quiet.begin()
        s.roles = Show.plan(presenter: presenter)
        s.layout = Show.map
        s.watch = NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak s] _ in s?.rewire() }
        s.load(entering: true)
        s.arrange()
        s.enter(nil, nil, first: true)
        rec?.open(s)
        NSCursor.setHiddenUntilMouseMoves(true)
    }

    private init(_ e: Editor, from: Int, _ rec: Rec?) {
        self.e = e; self.rec = rec
        let list = e.slides
        let o = list.indices.filter { !e.deck.isHidden(list[$0]) || $0 == from }
        order = o
        pos = o.firstIndex(where: { $0 >= from }) ?? 0
        super.init()
    }

    func finish() {
        guard Show.current === self else { return }
        Show.current = nil
        if let w = watch { NotificationCenter.default.removeObserver(w) }
        if let w = away { NotificationCenter.default.removeObserver(w); away = nil }
        if let a = awake { ProcessInfo.processInfo.endActivity(a) }
        Quiet.end()
        Cam.shared.want("show", camera: false)
        rec?.end(e)
        play?.stop(); play = nil
        advance?.cancel(); advance = nil
        unload()
        carry.forEach { $0.film.close() }; carry = []
        surfaces.forEach { $0.clear() }
        surfaces = []
        NSApp.presentationOptions = options
        if pos < order.count { e.go(order[pos]) }
        let old = windows
        windows = []
        old.forEach { $0.orderOut(nil) }
        DispatchQueue.main.async { old.forEach { $0.contentView = nil } }
        e.canvas?.syncCam()
        if let c = e.canvas, let w = c.window { w.makeKeyAndOrderFront(nil); w.makeFirstResponder(e.sorting ? e.grid : c) }
    }

    // MARK: Экраны

    private static var map: String { NSScreen.screens.map { "\($0.number) \($0.frame)" }.joined(separator: ";") }

    /// Главный монитор — докладчику, второй — зрителям
    private static func plan(presenter: Bool?) -> [CGDirectDisplayID: ShowRole] {
        let all = NSScreen.screens
        var r: [CGDirectDisplayID: ShowRole] = [:]
        for s in all { r[s.number] = .off }
        guard let main = all.first else { return r }
        if all.count == 1 { r[main.number] = presenter == true ? .presenter : .show; return r }
        r[all[1].number] = .show
        if presenter ?? usesPresenter { r[main.number] = .presenter }
        return r
    }

    /// Мониторы подключили, отключили или переставили во время показа
    private func rewire() {
        let now = Show.map
        guard now != layout else { return }
        layout = now
        let ids = NSScreen.screens.map { $0.number }
        let fresh = ids.contains { roles[$0] == nil }
        var r = roles.filter { ids.contains($0.key) }
        if fresh || !r.values.contains(where: { $0 != .off }) {
            let had = roles.values.contains(.presenter)
            r = Show.plan(presenter: had || (ids.count > 1 && Show.usesPresenter))
        }
        roles = r
        arrange()
    }

    var hasPresenter: Bool { roles.values.contains(.presenter) }

    func assign(_ id: CGDirectDisplayID, _ role: ShowRole) {
        guard let was = roles[id], was != role else { return }
        var r = roles
        // Докладчик один: прежний его экран получает роль этого
        if role == .presenter, let p = r.first(where: { $0.value == .presenter })?.key { r[p] = was }
        r[id] = role
        guard r.values.contains(where: { $0 != .off }) else { NSSound.beep(); return }
        roles = r
        arrange()
    }

    /// Одной кнопкой: докладчик и зрители меняются экранами, на единственном мониторе — один вид сменяет другой
    func swap() {
        let all = NSScreen.screens.map { $0.number }
        guard let main = all.first else { return }
        if all.count == 1 { assign(main, roles[main] == .presenter ? .show : .presenter); return }
        if let p = roles.first(where: { $0.value == .presenter })?.key {
            if let s = all.first(where: { roles[$0] == .show }) ?? all.first(where: { $0 != p }) { assign(s, .presenter) }
        } else { assign(all.first(where: { roles[$0] == .off }) ?? main, .presenter) }
    }

    /// Окна расставляются заново, а слайд и видео продолжаются с того же места
    private func arrange() {
        finishPlay()
        let old = windows, before = surfaces
        windows = []; surfaces = []
        if !hasPresenter { grid = false; screens = false }
        var first: NSWindow?
        for s in NSScreen.screens {
            guard let role = roles[s.number], role != .off else { continue }
            let w = ShowWindow(contentRect: s.frame, styleMask: .borderless, backing: .buffered, defer: false)
            w.isReleasedWhenClosed = false
            w.backgroundColor = .black; w.isOpaque = true
            w.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
            w.acceptsMouseMovedEvents = true
            w.keys = { [weak self] in self?.key($0) ?? false }
            if role == .show {
                w.level = .screenSaver
                let v = ShowSurface(self, audience: true, NSRect(origin: .zero, size: s.frame.size))
                w.contentView = v
                surfaces.append(v)
            } else {
                w.appearance = NSAppearance(named: .darkAqua)
                w.contentView = LiveHost(rootView: PresenterView(s: self))
                first = w
            }
            w.setFrame(s.frame, display: true)
            w.orderFrontRegardless()
            windows.append(w)
        }
        before.forEach { $0.clear() }
        old.forEach { $0.orderOut(nil) }
        DispatchQueue.main.async { old.forEach { $0.contentView = nil } }
        sharpen()
        surfaces.forEach { $0.reload() }
        (first ?? windows.first)?.makeKeyAndOrderFront(nil)
        if !hasPresenter, let v = surfaces.first { v.window?.makeFirstResponder(v) }
    }

    func add(_ v: ShowSurface) {
        guard Show.current === self, !surfaces.contains(where: { $0 === v }) else { return }
        surfaces.append(v)
        v.reload()
    }
    func remove(_ v: ShowSurface) { surfaces.removeAll { $0 === v } }

    // MARK: Слайд

    var part: String? { pos < order.count ? e.slides[order[pos]] : nil }
    var next: (part: String, number: Int)? { pos + 1 < order.count ? (e.slides[order[pos + 1]], order[pos + 1] + 1) : nil }
    var number: Int { pos < order.count ? order[pos] + 1 : e.slides.count }
    var notes: String { part.map { e.deck.notesText($0) } ?? "" }
    var isOver: Bool { pos >= order.count }

    /// Картинка слайда одна на все экраны, по самому крупному из них
    private func draw() {
        guard let p = part else { image = nil; return }
        let need = max(960, surfaces.map { $0.pixels }.max() ?? 0, NSScreen.screens.map { $0.frame.width * $0.backingScaleFactor }.max() ?? 0)
        let i = Renderer.image(e.deck, p, number: number, width: Double(min(need, 5120)), scale: 1, hollow: hollow)
        image = i?.cgImage(forProposedRect: nil, context: nil, hints: nil)
        if let s = stage, !s.isFlat { image = s.compose() ?? image }
    }
    private func sharpen() { if let i = image, let need = surfaces.map({ $0.pixels }).max(), need > CGFloat(i.width) * 1.1 { draw() } }

    /// from — слайд, с которого пришли; nil — без перехода
    private func load(from: TransitPlay.Page? = nil, entering: Bool = false, ended: Bool = false) {
        play?.stop(); play = nil
        advance?.cancel(); advance = nil
        var old = stage.flatMap { $0.isFlat ? nil : $0.compose() } ?? image
        // Вместо играющего видео в прежней картинке дыра: берём слайд с заставкой
        if let f = from, !hollow.isEmpty, stage?.isFlat != false { old = Renderer.image(e.deck, f.part, number: f.number, width: Double(old?.width ?? 1920), scale: 1, hollow: ghosts)?.cgImage(forProposedRect: nil, context: nil, hints: nil) }
        unload()
        if let p = part { cast(p) }
        draw()
        if let p = part { prepare(p) }
        rec?.turn(part)
        if ended { stage?.finish(); count() }                          // вернулись назад: всё, что появлялось, уже на месте
        if let s = stage, !s.isFlat { image = s.compose() ?? image }
        surfaces.forEach { $0.reload() }
        if !entering { enter(from, old) }
    }
    /// Слайд появляется: с переходом, если он есть. Первый слайд показа приходит из чёрного экрана
    private func enter(_ from: TransitPlay.Page?, _ old: CGImage?, first: Bool = false) {
        let t = transit
        guard first || from != nil, let p = part, let b = image, t.id != "none" else { settled(); return }
        guard let x = TransitPlay(t, e.deck, from: from, to: (part: p, number: number), a: old, b: b, absent: stage?.unseen ?? []) else { surfaces.forEach { $0.dissolve() }; settled(); return }
        play = x
        surfaces.forEach { $0.host(x) }
        x.start { [weak self] in self?.settled() }
    }
    private func unload() {
        // Музыка переходит на следующий слайд, остальное замолкает
        carry = carry.compactMap { c in
            if c.left > 1 { return (film: c.film, key: c.key, left: c.left - 1) }
            c.film.close()
            return nil
        }
        for c in clips {
            if c.across > 1, c.film.playing, Show.current === self { c.film.onShown = nil; carry.append((film: c.film, key: c.item.part + "#" + c.id, left: c.across - 1)) } else { c.film.close() }
        }
        stage?.stop(); stage = nil
        cues.forEach { $0.cancel() }; cues = []
        clips = []; lives = []; paused = []; hollow = []; ghosts = []; large = nil
        focus = nil; waiting = 0; waitingFilm = false
        spots = nil; gifs = []
    }

    /// GIF начинает двигаться, когда слайд уже на месте; его неподвижный кадр под ним больше не нужен
    private func wake() {
        guard gifs.isEmpty, let p = part, let w = image?.width else { return }
        let r = Renderer(Ctx(e.deck, p), number: number), scale = Double(w) / Double(max(1, e.deck.size.width))
        let l = Gif.on(r)
        guard !l.isEmpty else { return }
        gifs = l.compactMap { s in Gif.layer(s, r, scale: scale).map { (spot: s, frames: $0.frames, area: $0.area) } }
        for g in gifs { hollow.insert(g.spot.id) }
        if let s = stage, !s.isFlat { s.repaint(hollow: hollow) }
        draw()
        surfaces.forEach { $0.repaint(); $0.play() }
    }

    // MARK: Ссылки

    /// Ссылка под мышью. У объекта, которого анимация ещё не показала, её нет
    func link(at p: CGPoint) -> XNode? {
        guard let k = part, play == nil, !black, large == nil, !isOver else { return nil }
        if spots == nil { spots = Renderer(Ctx(e.deck, k), number: number).links() }
        return spots?.last { $0.contains(p) && stage?.hides($0.id) != true }?.node
    }
    func follow(_ h: XNode) {
        guard let p = part, let to = LinkTo.read(h, e.deck, p) else { return }
        func leap(_ i: Int) { let was = pos < order.count ? order[pos] : nil; jump(i); cameFrom = was }
        switch to {
        case .slide(let s): if let i = e.slides.firstIndex(of: s) { leap(i) } else { NSSound.beep() }
        case .step(let s):
            switch s {
            case "firstslide": leap(order.first ?? 0)
            case "lastslide": leap(order.last ?? 0)
            case "nextslide": if pos + 1 < order.count { leap(order[pos + 1]) } else { step(1) }
            case "previousslide": if pos > 0 { leap(order[pos - 1]) }
            case "lastslideviewed": if let i = cameFrom { leap(i) }
            case "endshow": finish()
            default: NSSound.beep()
            }
        default:
            // Окно показа лежит поверх всего: на время, пока открыт браузер, оно опускается
            windows.forEach { $0.level = .normal }
            if !LinkTo.open(to, e.document?.fileURL) { raise(); NSSound.beep(); return }
            if away == nil { away = NotificationCenter.default.addObserver(forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in self?.raise() } }
        }
    }
    private func raise() {
        if let w = away { NotificationCenter.default.removeObserver(w); away = nil }
        for w in windows where w.contentView is ShowSurface { w.level = .screenSaver; w.orderFrontRegardless() }
    }

    // MARK: Переход и смена слайда по времени

    private var transit: Transit { Transit.read(part.flatMap { e.deck.tree($0) }) }

    /// Переход закончился или его нет: запускаются видео и отсчёт до следующего слайда
    private func settled() {
        play = nil
        wake()
        stage?.start()
        guard rec == nil else { return }
        if let a = transit.after, !isOver { wait(a) }
        // Рассказ записан со щелчками: анимация идёт сама, в те же моменты
        cues = (Told.read(part.flatMap { e.deck.tree($0) })?.clicks ?? []).map { t in
            let w = DispatchWorkItem { [weak self] in if let s = self, Show.current === s, let g = s.stage, g.hasNext { g.next() } }
            DispatchQueue.main.asyncAfter(deadline: .now() + t, execute: w)
            return w
        }
    }
    private func wait(_ s: Double) {
        advance?.cancel()
        let w = DispatchWorkItem { [weak self] in
            guard let s = self, Show.current === s else { return }
            // Пока экран чёрный, рисуют или ещё идёт видео, слайд не уходит
            if s.black || s.grid || s.tool == .pen || s.stage?.busy == true || s.clips.contains(where: { $0.film.playing && !$0.film.loop && $0.across < 2 }) { s.wait(0.5) } else {
                let was = s.pos
                s.step(1)
                if Show.current === s, s.pos == was, !s.isOver { s.wait(1) }       // сыграл шаг анимации, а не смена слайда: время всё равно идёт
            }
        }
        advance = w
        DispatchQueue.main.asyncAfter(deadline: .now() + s, execute: w)
    }
    private func finishPlay() { guard let p = play else { return }; p.stop(); settled() }

    /// Щелчок мышью: у слайда он может быть выключен, тогда работают клавиши и время
    func click() { if play != nil || black || large != nil || isOver || stage?.hasNext == true || transit.click { step(1) } }

    /// Видео слайда; громкость, повтор, способ запуска и остальное — как задано в файле
    private func prepare(_ part: String) {
        let r = Renderer(Ctx(e.deck, part), number: number)
        var byID: [String: Film] = [:]
        let voices = Cameo.told(r.ctx.slide)
        for it in r.items() {
            if ghosts.contains(Cameo.id(it.node)), Cameo.isCameo(it.node) { continue }
            guard let v = VideoFile.source(e.deck, part, it.node), rec == nil || !voices.contains(v.id) else { continue }
            let plan = VideoFile.plan(r.ctx.slide, it.node), c = Film(v), q = VideoFile.sound(r.ctx.slide, v.id), cut = VideoFile.trim(it.node)
            c.loop = plan.end == .loop; c.rewind = plan.end == .rewind
            c.fades = (start: plan.fadeIn, end: plan.fadeOut); c.exact = true
            c.sound(q.volume, q.muted)
            c.span(cut.start, cut.end)
            c.dress(Look.read(it.node.at("blipFill/blip"), r.ctx))
            c.feathered = (it.node.at("spPr/effectLst/softEdge")?.dbl("rad") ?? 0) > 600
            if plan.full { c.onEnd = { [weak c] in if let c = c, !c.loop { c.stop() } } }      // слайд возвращается
            let id = v.id, full = plan.full
            c.onShown = { [weak self, weak c] in if let c = c { self?.changed(c, id, full) } }
            let many = c.isSound ? VideoFile.node(r.ctx.slide, id)?.int("numSld") ?? 1 : 1
            // Вернулись на слайд, откуда музыка: она начнётся заново, а не зазвучит вдвоём
            carry.removeAll { m in if m.key == part + "#" + id { m.film.close(); return true }; return false }
            clips.append(Clip(film: c, id: id, item: it, renderer: r, full: full, across: many))
            byID[id] = c
        }
        let l = Anims.list(r.ctx.slide)
        if !l.isEmpty {
            let s = AnimStage(e.deck, part, number: number, width: Double(image?.width ?? 1920), l, hollow: hollow)
            s.onMedia = { cmd, id in
                guard let f = byID[id] else { return }
                if cmd.hasPrefix("play") { f.play() } else if cmd == "togglePause" { f.toggle() } else if cmd == "pause" { f.pause() } else if cmd == "stop" { f.stop() }
            }
            s.onChange = { [weak self] in self?.count() }
            stage = s
        }
        count()
        focus = clips.first?.film
    }
    private func count() {
        waiting = stage.map { $0.hasNext ? $0.left : 0 } ?? 0
        waitingFilm = stage?.nextIsFilm ?? false
        surfaces.forEach { $0.revive() }
    }

    // MARK: Живая камера

    /// Где на слайде камера. При записи она есть на каждом слайде, а прежняя запись не мешает
    private func cast(_ part: String) {
        let r = Renderer(Ctx(e.deck, part), number: number), items = r.items()
        ghosts = Cameo.hush(r.ctx.slide)
        for it in items where Cameo.isCameo(it.node) {
            if rec == nil, Cameo.isTaken(it.node) { continue }
            let id = Cameo.id(it.node)
            ghosts.insert(id)
            if rec?.camera ?? true { lives.append((id: id, item: it, renderer: r)) }
            break
        }
        if let q = rec, q.camera, lives.isEmpty {
            let f = Cameo.place(e.deck.size), n = Cameo.node(id: 99999, poster: "", f)
            lives.append((id: "", item: Item(node: n, path: [], frame: f, outer: .identity, part: part), renderer: r))
        }
        if let l = lives.first { Cam.shared.setBack(Cameo.back(l.item.node)) }
        hollow = ghosts
    }
    /// Включили или выключили камеру перед записью
    func recast() {
        guard let p = part else { return }
        lives = []; ghosts = []
        cast(p)
        surfaces.forEach { $0.reload() }
    }
    /// Слайд с самого начала
    func restart() { load() }
    /// Кусок слайда под камео, растянутый на весь кадр камеры
    func backdrop() -> CIImage? {
        guard let l = lives.first, let i = image else { return nil }
        let f = l.item.frame, k = CGFloat(i.width) / e.deck.size.width, c = VideoFile.crop(l.item.node), W = Cam.size.width, H = Cam.size.height
        let w = CGFloat(f.w) / max(0.05, 1 - c.l - c.r), h = CGFloat(f.h) / max(0.05, 1 - c.t - c.b), x = CGFloat(f.x) - c.l * w, y = CGFloat(f.y) - c.t * h
        // У картинок Core Image ось y направлена вверх
        let low = CGFloat(i.height) - (y + h) * k
        return CIImage(cgImage: i, options: [.colorSpace: NSNull()]).transformed(by: CGAffineTransform(translationX: -x * k, y: -low)).transformed(by: CGAffineTransform(scaleX: W / (w * k), y: H / (h * k)))
            .composited(over: CIImage(color: .white)).cropped(to: CGRect(origin: .zero, size: Cam.size))
    }

    private func changed(_ c: Film, _ id: String, _ full: Bool) {
        if c.shown { focus = c }
        if full {
            if c.shown {
                if let o = large, o !== c { o.stop() }
                large = c
            } else if large === c { large = nil }
            surfaces.forEach { $0.enlarge() }
        } else if c.isClear {
            if c.shown { hollow.insert(id) } else { hollow.remove(id) }
            if let s = stage, !s.isFlat { s.repaint(hollow: hollow) }
            draw()
            surfaces.forEach { $0.repaint() }
        }
    }

    // MARK: Действия

    func step(_ d: Int) {
        if black { shade(false); return }
        if let f = large { f.stop(); return }                       // сначала закрывается видео на весь экран
        if d > 0, play != nil { finishPlay(); return }              // щелчок во время перехода сразу показывает слайд
        cues.forEach { $0.cancel() }; cues = []                      // дальше ведёт человек
        if d > 0, let s = stage, s.hasNext { rec?.click(); s.next(); return }
        if d < 0, let s = stage, s.canBack { s.back(); return }     // назад — сначала по шагам анимации
        if isOver, d > 0 { finish(); return }                       // после последнего слайда — чёрный экран, затем выход
        let n = min(pos + d, order.count)
        guard n >= 0 else { return }
        let was = part.map { (part: $0, number: number) }
        pos = n
        load(from: d > 0 ? was : nil, ended: d < 0)
    }

    /// К слайду с номером i (с нуля), даже скрытому
    func jump(_ i: Int) {
        guard i >= 0, i < e.slides.count else { return }
        if !order.contains(i) { order.append(i); order.sort() }
        pos = order.firstIndex(of: i) ?? pos
        grid = false
        shade(false)
        load()
    }

    /// Чёрный экран у зрителей. Видео встаёт на паузу и потом продолжается с того же места
    func shade(_ on: Bool) {
        guard on != black else { return }
        black = on
        if on {
            paused = (clips.map { $0.film } + carry.map { $0.film }).filter { $0.playing }
            paused.forEach { $0.pause() }
        } else { paused.forEach { $0.play() }; paused = [] }
        surfaces.forEach { $0.cover() }
    }

    func touch(_ f: Film) { if focus !== f { focus = f } }

    // Указка и рисование: точки в пунктах слайда, поэтому на всех экранах они в одном месте
    func laser(_ p: CGPoint?) { surfaces.forEach { $0.point(p) } }
    var drawn: [Stroke] { part.flatMap { strokes[$0] } ?? [] }
    func begin(_ p: CGPoint) { guard let k = part else { return }; strokes[k, default: []].append(Stroke(color: ink, points: [p])); surfaces.forEach { $0.sketch() } }
    func extend(_ p: CGPoint) {
        guard let k = part, let n = strokes[k]?.count, n > 0 else { return }
        strokes[k]?[n - 1].points.append(p)
        surfaces.forEach { $0.sketch() }
    }
    func erase() { guard let k = part else { return }; objectWillChange.send(); strokes[k] = nil; surfaces.forEach { $0.sketch() } }

    // Время выступления
    var elapsed: Double { spent + (since.map { Date().timeIntervalSince($0) } ?? 0) }
    func toggleTimer() { if since != nil { spent = elapsed; since = nil } else { since = Date() } }
    func resetTimer() { spent = 0; if since != nil { since = Date() } }

    /// true — клавиша обработана
    func key(_ ev: NSEvent) -> Bool {
        let shift = ev.modifierFlags.contains(.shift), film = large ?? clips.first(where: { $0.film.playing })?.film ?? carry.first?.film ?? focus
        // Удержание клавиши листает слайды, но не мигает чёрным экраном и не меняет мониторы туда-обратно
        if ev.isARepeat, ![123, 124, 125, 126, 116, 121].contains(ev.keyCode) { return true }
        switch ev.keyCode {
        case 53:
            if grid || screens { grid = false; screens = false } else if tool != .none { tool = .none } else if let f = large { f.stop() } else { finish() }
        case 35: film?.toggle()                                        // P — пуск и пауза видео
        case 123 where shift && film != nil: film?.skip(-5)
        case 124 where shift && film != nil: film?.skip(5)
        case 49, 124, 125, 121: step(1)
        case 123, 126, 116, 51: step(-1)
        case 115: jump(order.first ?? 0)
        case 119: jump(order.last ?? 0)
        case 36, 76:
            if let n = Int(typed) { jump(n - 1) } else { step(1) }
            typed = ""
        case 11, 47: shade(!black)                                     // B или точка — чёрный экран
        case 37: tool = tool == .laser ? .none : .laser                // L — указка
        case 15: tool = tool == .pen ? .none : .pen                    // R — рисовать
        case 14: erase()                                               // E — стереть
        case 7: swap()                                                 // X — поменять экраны
        case 5: if hasPresenter { grid.toggle() }                      // G — все слайды
        default:
            guard let d = ev.characters?.first, d.isNumber else { return false }
            typed.append(d)
        }
        return true
    }
}

// MARK: - Картинка показа

/// Живой слайд. У зрителей и у докладчика — один и тот же вид, отличается только размер
final class ShowSurface: NSView {
    private weak var s: Show?
    private let audience: Bool
    private let pic = CALayer(), dark = CALayer(), ink = CALayer(), dot = CALayer(), veil = CALayer(), words = CATextLayer()
    private var boxes: [(clip: Show.Clip, box: FilmBox)] = [], lives: [(id: String, item: Item, renderer: Renderer, box: FilmBox)] = []
    private var corner: NSView?, leave: DispatchWorkItem?      // выбор экранов в правом верхнем углу — только на экране показа
    private var bar: NSHostingView<FilmBar>?, held: Film?, hide: DispatchWorkItem?     // пульт поверх видео — только у зрителей, у докладчика он всегда под слайдом

    init(_ s: Show, audience: Bool, _ f: NSRect) {
        self.s = s; self.audience = audience
        super.init(frame: f)
        wantsLayer = true
        layer?.backgroundColor = NSColor.black.cgColor
        layer?.masksToBounds = true
        pic.contentsGravity = .resizeAspect
        pic.minificationFilter = .trilinear
        dark.backgroundColor = NSColor.black.cgColor; dark.zPosition = 4; dark.isHidden = true
        ink.zPosition = 7
        dot.zPosition = 8; dot.isHidden = true
        dot.backgroundColor = NSColor(srgbRed: 1, green: 0.12, blue: 0.10, alpha: 1).cgColor
        dot.shadowColor = NSColor.red.cgColor; dot.shadowOpacity = 1; dot.shadowOffset = .zero
        veil.backgroundColor = NSColor.black.cgColor; veil.zPosition = 9; veil.isHidden = true
        words.alignmentMode = .center; words.foregroundColor = NSColor.white.cgColor; words.isWrapped = true
        veil.addSublayer(words)
        for l in [pic, dark, ink, dot, veil] { layer?.addSublayer(l) }
    }
    required init?(coder: NSCoder) { fatalError() }
    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    // Картинка докладчика живёт внутри его окна и подключается к показу, когда попадает на экран
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        guard !audience else { return }
        if window == nil { s?.remove(self) } else { DispatchQueue.main.async { [weak self] in if let v = self, v.window != nil { v.s?.add(v) } } }
    }

    // Слайд вписан в вид: k — точек вида в пункте слайда
    private var fit: (k: CGFloat, x: CGFloat, y: CGFloat) {
        guard let z = s?.e.deck.size, z.width > 0, z.height > 0 else { return (1, 0, 0) }
        let k = max(0.001, min(bounds.width / z.width, bounds.height / z.height))
        return (k, (bounds.width - z.width * k) / 2, (bounds.height - z.height * k) / 2)
    }
    private func toView(_ p: CGPoint) -> CGPoint { let f = fit; return CGPoint(x: f.x + p.x * f.k, y: bounds.height - f.y - p.y * f.k) }
    private func toSlide(_ p: CGPoint) -> CGPoint { let f = fit; return CGPoint(x: (p.x - f.x) / f.k, y: (bounds.height - f.y - p.y) / f.k) }
    var pixels: CGFloat { (s?.e.deck.size.width ?? 0) * fit.k * (window?.backingScaleFactor ?? 2) }

    private func quiet(_ f: () -> Void) { CATransaction.begin(); CATransaction.setDisableActions(true); f(); CATransaction.commit() }

    override func setFrameSize(_ n: NSSize) {
        super.setFrameSize(n)
        quiet { pic.frame = bounds; dark.frame = bounds; veil.frame = bounds; ink.frame = bounds }
        // Пока тянут границу, тяжёлое не пересчитывается
        NSObject.cancelPreviousPerformRequests(withTarget: self, selector: #selector(settle), object: nil)
        perform(#selector(settle), with: nil, afterDelay: 0.05)
    }
    @objc private func settle() { guard s != nil else { return }; dropBar(); dropCorner(); act(); place(); enlarge(); sketch(); cover() }

    /// Переход идёт поверх слайда, но под чёрным экраном, рисунками и указкой
    func host(_ p: TransitPlay) {
        guard let l = layer, let z = s?.e.deck.size else { return }
        let f = fit
        p.add(l, CGRect(x: f.x, y: f.y, width: z.width * f.k, height: z.height * f.k), window?.backingScaleFactor ?? 2, z: 3)
    }

    /// Запасной вариант, если видеокарта переход не умеет: обычное затухание
    func dissolve() { let a = CATransition(); a.type = .fade; a.duration = 0.6; pic.add(a, forKey: "t") }

    func reload() {
        guard let s = s else { return }
        dropBar()
        boxes.forEach { $0.clip.film.drop($0.box) }
        boxes = s.clips.map { (clip: $0, box: $0.film.twin()) }
        lives.forEach { $0.box.removeFromSuperlayer() }
        lives = s.lives.map { (id: $0.id, item: $0.item, renderer: $0.renderer, box: FilmBox(live: Cam.shared)) }
        quiet {
            pic.frame = bounds
            pic.contents = s.image
            for (i, b) in boxes.enumerated() { b.box.zPosition = 1 + CGFloat(i) * 0.01; layer?.addSublayer(b.box) }
            for l in lives { l.box.zPosition = 2; layer?.addSublayer(l.box) }
        }
        play()
        revive()
        act()
        place(); enlarge(); sketch(); cover()
        point(nil)
    }
    /// Анимированные объекты лежат своими слоями поверх обычной картинки слайда
    private func act() {
        guard let st = s?.stage, let l = layer, let z = s?.e.deck.size else { return }
        let f = fit
        st.leave(l)
        st.add(l, CGRect(x: f.x, y: f.y, width: z.width * f.k, height: z.height * f.k), z: 0.5)
    }
    func repaint() { quiet { pic.contents = s?.image } }
    /// Живые картинки: слой с готовыми кадрами на своём месте
    func play() {
        let f = fit
        quiet {
            reels.forEach { $0.removeFromSuperlayer() }
            reels = (s?.gifs ?? []).enumerated().map { i, g in
                let l = CALayer(), a = toView(CGPoint(x: g.area.minX, y: g.area.maxY))
                l.frame = CGRect(x: a.x, y: a.y, width: g.area.width * f.k, height: g.area.height * f.k)
                l.zPosition = 0.8 + CGFloat(i) * 0.001
                l.contents = g.spot.gif.loops > 0 ? g.frames.last : g.frames.first
                let m = g.spot.gif.motion()
                m.values = g.frames
                l.add(m, forKey: "gif")
                layer?.addSublayer(l)
                return l
            }
        }
    }
    /// Камео с эффектом входа видно только после своего появления
    func revive() { quiet { for l in lives { l.box.isHidden = s?.stage?.hides(l.id) == true } } }

    private func place() {
        for (l, g) in zip(reels, s?.gifs ?? []) { let a = toView(CGPoint(x: g.area.minX, y: g.area.maxY)); quiet { l.frame = CGRect(x: a.x, y: a.y, width: g.area.width * fit.k, height: g.area.height * fit.k) } }
        guard bounds.width > 8, bounds.height > 8 else { return }
        let k = fit.k, sharp = Double(k * (window?.backingScaleFactor ?? 2))
        for l in lives { l.box.place(l.item, l.renderer, k: k, sharp: sharp) { self.toView($0) } }
        for b in boxes where b.clip.film !== s?.large { b.box.place(b.clip.item, b.clip.renderer, k: k, sharp: sharp) { self.toView($0) } }
    }
    func enlarge() {
        let big = s?.large
        dropBar()
        quiet {
            dark.isHidden = big == nil
            for (i, b) in boxes.enumerated() where b.clip.full {
                let on = b.clip.film === big
                b.box.zPosition = on ? 5 : 1 + CGFloat(i) * 0.01
                if on { b.box.full(bounds, b.clip.film.size) }
            }
        }
        if big == nil { place() }
    }

    /// Чёрный экран и конец показа. Докладчик видит слайд сквозь затемнение и подпись, что сейчас у зрителей
    func cover() {
        guard let s = s else { return }
        let on = s.black || s.isOver
        quiet {
            veil.frame = bounds
            veil.isHidden = !on
            veil.backgroundColor = NSColor.black.withAlphaComponent(audience || s.isOver ? 1 : 0.62).cgColor
            let size = max(13, bounds.height / 22)
            words.isHidden = audience
            words.contentsScale = window?.backingScaleFactor ?? 2
            words.font = NSFont.systemFont(ofSize: size, weight: .semibold); words.fontSize = size
            words.string = T(s.isOver ? "Конец показа. Ещё шаг — выход" : "У зрителей чёрный экран")
            words.frame = CGRect(x: 20, y: bounds.midY - size, width: max(1, bounds.width - 40), height: size * 2.6)
        }
    }

    func point(_ p: CGPoint?) {
        quiet {
            dot.isHidden = p == nil
            guard let p = p else { return }
            let r = max(4, bounds.width * 0.0065), c = toView(p)
            dot.frame = CGRect(x: c.x - r, y: c.y - r, width: 2 * r, height: 2 * r)
            dot.cornerRadius = r; dot.shadowRadius = r * 1.3
        }
    }

    func sketch() {
        guard let s = s else { return }
        quiet {
            ink.sublayers?.forEach { $0.removeFromSuperlayer() }
            for t in s.drawn {
                let l = CAShapeLayer(), path = CGMutablePath()
                guard let a = t.points.first else { continue }
                path.move(to: toView(a))
                if t.points.count == 1 { path.addLine(to: toView(a)) }
                for q in t.points.dropFirst() { path.addLine(to: toView(q)) }
                l.path = path
                l.strokeColor = t.color.cgColor; l.fillColor = nil
                l.lineWidth = max(1.5, s.e.deck.size.width * 0.0042 * fit.k); l.lineCap = .round; l.lineJoin = .round
                ink.addSublayer(l)
            }
        }
    }

    func clear() {
        NSObject.cancelPreviousPerformRequests(withTarget: self)
        dropBar(); dropCorner()
        if let l = layer { s?.stage?.leave(l) }
        boxes.forEach { $0.clip.film.drop($0.box) }
        boxes = []
        lives.forEach { $0.box.removeFromSuperlayer() }
        lives = []
        reels.forEach { $0.removeFromSuperlayer() }
        reels = []
        s = nil
    }

    // MARK: Мышь

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        for a in trackingAreas where a.owner === self { removeTrackingArea(a) }
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self, userInfo: nil))
    }
    private func film(at p: CGPoint) -> Film? { s?.large ?? boxes.last(where: { !$0.clip.film.isSound && $0.box.spot.contains(p) })?.clip.film }
    private func overBar(_ p: CGPoint) -> Bool { bar.map { $0.alphaValue > 0.5 && $0.frame.insetBy(dx: -4, dy: -4).contains(p) } ?? false }
    private func at(_ ev: NSEvent) -> CGPoint { convert(ev.locationInWindow, from: nil) }

    override func mouseMoved(with ev: NSEvent) {
        let p = at(ev)
        if audience, nearCorner(p) {
            if s?.tool == .laser { s?.laser(nil) }
            NSCursor.arrow.set(); hideBar(); showCorner()
            return
        }
        leaveCorner()
        if s?.tool == .laser { s?.laser(toSlide(p)); return }
        if s?.tool == .pen { NSCursor.crosshair.set(); return }
        if overBar(p) { later(); return }
        if s?.link(at: toSlide(p)) != nil { NSCursor.pointingHand.set(); hand = true; hideBar(); return }
        if hand { NSCursor.arrow.set(); hand = false }
        guard let f = film(at: p) else { hideBar(); return }
        s?.touch(f)
        if audience { showBar(f) }
    }
    override func mouseExited(with ev: NSEvent) { if s?.tool == .laser { s?.laser(nil) }; NSCursor.arrow.set(); hideBar(); leaveCorner() }
    override func mouseDown(with ev: NSEvent) {
        let p = at(ev)
        guard let s = s, !overBar(p), !overCorner(p) else { return }      // промах мимо кнопки не должен останавливать видео
        if s.tool == .pen, !s.black, !s.isOver { s.begin(toSlide(p)); return }
        if let h = s.link(at: toSlide(p)) { s.follow(h); return }
        if !s.black, let f = film(at: p) { s.touch(f); f.toggle(); if audience { showBar(f) } } else { s.click() }
    }
    override func mouseDragged(with ev: NSEvent) {
        if s?.tool == .pen { s?.extend(toSlide(at(ev))) } else if s?.tool == .laser { s?.laser(toSlide(at(ev))) }
    }
    override func rightMouseDown(with ev: NSEvent) { s?.step(-1) }
    private var hand = false
    private var reels: [CALayer] = []
    private var pager = WheelPager()
    override func scrollWheel(with ev: NSEvent) {
        let d = pager.turn(ev)
        guard d != 0, let s = s, !(d > 0 && s.isOver) else { return }      // колёсиком из показа случайно не выйти
        s.step(d)
    }

    // Выбор экранов: мышь в правом верхнем углу открывает его, мышь в стороне — закрывает
    private func overCorner(_ p: CGPoint) -> Bool { corner.map { $0.frame.insetBy(dx: -12, dy: -12).contains(p) } ?? false }
    private func nearCorner(_ p: CGPoint) -> Bool { overCorner(p) || (p.x > bounds.maxX - 130 && p.y > bounds.maxY - 90) }
    private func showCorner() {
        leave?.cancel(); leave = nil
        guard corner == nil, let s = s else { return }
        let v = LiveHost(rootView: CornerPanel(s: s)), z = v.fittingSize
        v.frame = NSRect(x: bounds.maxX - z.width - 16, y: bounds.maxY - z.height - 16, width: z.width, height: z.height)
        v.wantsLayer = true
        v.alphaValue = 0
        addSubview(v)
        v.layer?.zPosition = 11
        corner = v
        NSAnimationContext.runAnimationGroup { c in c.duration = 0.15; v.animator().alphaValue = 1 }
    }
    private func leaveCorner() {
        guard corner != nil, leave == nil else { return }
        let w = DispatchWorkItem { [weak self] in self?.dropCorner() }
        leave = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6, execute: w)
    }
    private func dropCorner() { leave?.cancel(); leave = nil; corner?.removeFromSuperview(); corner = nil }

    // Пульт появляется, когда мышь двигают над видео, и сам уходит. Без мыши видео играет на чистом экране
    private func showBar(_ f: Film) {
        if held !== f || bar == nil {
            dropBar()
            guard let r = f === s?.large ? bounds : boxes.first(where: { $0.clip.film === f })?.box.spot else { return }
            let b = LiveHost(rootView: FilmBar(m: f))
            let w = min(bounds.width - 32, min(680, max(460, r.width - 40)))
            let x = min(max(r.midX - w / 2, 16), bounds.width - w - 16)
            // У нижнего края видео, а если оно низкое — под ним
            let y = r.height > 150 ? r.minY + 18 : r.minY - FilmBar.height - 6
            b.frame = NSRect(x: x, y: max(16, y), width: w, height: FilmBar.height)
            b.wantsLayer = true
            b.alphaValue = 0
            addSubview(b)
            b.layer?.zPosition = 10
            bar = b; held = f
        }
        fade(1, 0.12)
        later()
    }
    private func later() {
        hide?.cancel()
        let w = DispatchWorkItem { [weak self] in
            guard let v = self, let win = v.window else { return }
            if v.held?.adjusting == true || v.overBar(v.convert(win.mouseLocationOutsideOfEventStream, from: nil)) { v.later(); return }   // пока пультом пользуются, он на месте
            v.hideBar()
            NSCursor.setHiddenUntilMouseMoves(true)
        }
        hide = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5, execute: w)
    }
    private func fade(_ a: CGFloat, _ t: Double) {
        guard let b = bar, b.alphaValue != a else { return }
        NSAnimationContext.runAnimationGroup { c in c.duration = t; b.animator().alphaValue = a }
    }
    private func hideBar() {
        guard held?.adjusting != true else { return }
        hide?.cancel(); hide = nil
        fade(0, 0.2)
    }
    private func dropBar() { hide?.cancel(); hide = nil; bar?.removeFromSuperview(); bar = nil; held = nil }
}
