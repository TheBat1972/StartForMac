// Общий код «Мелка» для iPhone (проект ChalkBall) и Mac («Пуск» → «Передохни» → «Мелок»).
// Файлы игры (Chalk, ChalkGadgets, Geometry, ShapeRecognizer, Levels, LevelOverrides, Scores, Navigation,
// GameScene, TitleScene, LevelEditorScene и этот) в обоих проектах ОДИНАКОВЫЕ — правьте в одном и копируйте в другой.
// Разное в проектах: Debug.swift; на iPhone ещё ChalkBallApp, ContentView, GameCenter.
//
// На iPhone здесь почти ничего нет. На Mac этот файл подменяет то, чего в AppKit нет или что устроено иначе:
// касания (мышь → UITouch), вибрацию (ничего не делает), рисование картинок, шрифты, буфер обмена,
// хранение настроек (отдельный набор, чтобы ключи «level», «maxLevel» не пересекались с «Пуском»),
// перевод строк (берётся у «Пуска») и Game Center (на Mac его нет).
import SpriteKit
#if canImport(UIKit)
import UIKit
#else
import AppKit
#endif

/// Перевод строки интерфейса. На iPhone — как есть (игра русская); на Mac — через перевод «Пуска».
func loc(_ s: String) -> String {
    #if os(macOS)
    return ChalkBallMac.translate(s)
    #else
    return s
    #endif
}

enum ChalkPlatform {
    #if os(macOS)
    static let defaults = UserDefaults(suiteName: "StartForMac.ChalkBall") ?? .standard
    static let isMac = true
    #else
    static let defaults = UserDefaults.standard
    static let isMac = false
    #endif

    /// Размер сцены. На iPhone — весь экран; на Mac — всегда «экран телефона», а окно показывает его крупнее или мельче,
    /// поэтому при изменении размера окна уровень не перестраивается и физика не меняется.
    static func sceneSize(_ view: SKView) -> CGSize {
        #if os(macOS)
        return ChalkBallMac.sceneSize
        #else
        return view.bounds.size
        #endif
    }

    static var scaleMode: SKSceneScaleMode {
        #if os(macOS)
        return .aspectFill
        #else
        return .resizeFill
        #endif
    }

    /// Шрифт надписей: системный округлый, или шрифт по имени (если есть).
    static func font(size: CGFloat, name: String? = nil) -> UIFont {
        if let n = name, let f = UIFont(name: n, size: size) { return f }
        let base = UIFont.systemFont(ofSize: size, weight: .medium)
        if let d = base.fontDescriptor.withDesign(.rounded), let f = UIFont(descriptor: d, size: size) as UIFont? { return f }
        return base
    }

    /// Рисование в картинку размером size (точки), масштаб 2 (на Mac 3, чтобы в большом окне мел оставался чётким). Внутри draw система координат как в UIKit (y вниз);
    /// текст (NSString.draw) рисуется в этих же координатах.
    static func image(size: CGSize, opaque: Bool, _ draw: (CGContext) -> Void) -> UIImage {
        #if os(macOS)
        let scale: CGFloat = 3
        let w = max(1, Int(ceil(size.width * scale))), h = max(1, Int(ceil(size.height * scale)))
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return NSImage(size: size) }
        ctx.scaleBy(x: scale, y: scale)
        ctx.translateBy(x: 0, y: size.height)
        ctx.scaleBy(x: 1, y: -1)
        let old = NSGraphicsContext.current
        NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: true)
        draw(ctx)
        NSGraphicsContext.current = old
        guard let cg = ctx.makeImage() else { return NSImage(size: size) }
        return NSImage(cgImage: cg, size: size)
        #else
        let format = UIGraphicsImageRendererFormat()
        format.scale = 2
        format.opaque = opaque
        return UIGraphicsImageRenderer(size: size, format: format).image { draw($0.cgContext) }
        #endif
    }

    /// Сделать ctx текущим для рисования текста (NSString.draw). На входе ctx уже перевёрнут в y вниз.
    static func pushContext(_ ctx: CGContext) {
        #if os(macOS)
        savedContexts.append(NSGraphicsContext.current)
        NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: true)
        #else
        UIGraphicsPushContext(ctx)
        #endif
    }

    static func popContext() {
        #if os(macOS)
        NSGraphicsContext.current = savedContexts.popLast() ?? nil
        #else
        UIGraphicsPopContext()
        #endif
    }

    #if os(macOS)
    private static var savedContexts: [NSGraphicsContext?] = []
    #endif

    static func copyToPasteboard(_ s: String) {
        #if os(macOS)
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(s, forType: .string)
        #else
        UIPasteboard.general.string = s
        #endif
    }
}

#if os(macOS)

// MARK: - Mac: подмена типов UIKit

typealias UIColor = NSColor
typealias UIFont = NSFont
typealias UIImage = NSImage
typealias UIEvent = NSEvent

/// Касание на Mac — это мышь: одно «касание» живёт от нажатия кнопки до отпускания.
final class UITouch: NSObject {
    enum Phase { case began, moved, stationary, ended, cancelled }
    fileprivate(set) var phase: Phase = .began
    fileprivate(set) var timestamp: TimeInterval = 0
    fileprivate var point = CGPoint.zero          // в координатах сцены
    fileprivate var previous = CGPoint.zero
    fileprivate weak var scene: SKScene?

    func location(in node: SKNode) -> CGPoint {
        guard let s = scene, node !== s else { return point }
        return s.convert(point, to: node)
    }
    func previousLocation(in node: SKNode) -> CGPoint {
        guard let s = scene, node !== s else { return previous }
        return s.convert(previous, to: node)
    }
}

/// Методы касаний для сцен на Mac (на iPhone они есть у UIResponder). Сцены их переопределяют.
extension SKScene {
    @objc func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {}
    @objc func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {}
    @objc func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {}
    @objc func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {}
}

extension SKView {
    /// На Mac касание всегда одно (мышь).
    var isMultipleTouchEnabled: Bool { get { false } set {} }
}

/// Вибрация: на Mac её нет — ничего не делаем.
final class UIImpactFeedbackGenerator {
    enum FeedbackStyle { case light, medium, heavy, soft, rigid }
    init(style: FeedbackStyle = .medium) {}
    func prepare() {}
    func impactOccurred() {}
    func impactOccurred(intensity: CGFloat) {}
}

final class UINotificationFeedbackGenerator {
    enum FeedbackType { case success, warning, error }
    init() {}
    func prepare() {}
    func notificationOccurred(_ type: FeedbackType) {}
}

/// Game Center на Mac не используется: результаты хранятся только на этом компьютере.
final class GameCenter {
    static let shared = GameCenter()
    struct Row { let rank: Int; let name: String; let stars: Int; let isMe: Bool }
    let isAuthenticated = false
    func authenticate() {}
    func submit(level: Int, shapes: Int) {}
    func reportReset() {}
    func showLeaderboards() {}
    func loadTopStars(count: Int = 5, total: Bool = false, friends: Bool = false) async -> (top: [Row], me: Row?)? { nil }
}

// MARK: - Mac: окно игры

/// SKView, который превращает мышь в касания для сцен «Мелка».
final class ChalkSKView: SKView {
    private var touch: UITouch?

    private func send(_ e: NSEvent, _ phase: Int) {
        guard let s = scene else { return }
        let t: UITouch
        if phase == 0 || touch == nil {
            t = UITouch(); t.scene = s; touch = t
            t.point = e.location(in: s); t.previous = t.point
        } else {
            t = touch!
            t.previous = t.point
            t.point = e.location(in: s)
        }
        t.timestamp = e.timestamp
        t.phase = phase == 0 ? .began : phase == 1 ? .moved : .ended
        switch phase {
        case 0: s.touchesBegan([t], with: e)
        case 1: s.touchesMoved([t], with: e)
        default: s.touchesEnded([t], with: e); touch = nil
        }
    }

    override func mouseDown(with e: NSEvent) { send(e, 0) }
    override func mouseDragged(with e: NSEvent) { if touch != nil { send(e, 1) } }
    override func mouseUp(with e: NSEvent) { if touch != nil { send(e, 2) } }
    override func rightMouseDown(with e: NSEvent) {}
    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

/// Вход для «Пуска»: вид с игрой (титульный экран). Вид можно свободно масштабировать с сохранением пропорций.
public enum ChalkBallMac {
    /// Перевод строк интерфейса — задаёт «Пуск» (его язык интерфейса).
    public static var translate: (String) -> String = { $0 }

    /// Размер «экрана телефона», в котором идёт игра
    public static let sceneSize = CGSize(width: 420, height: 820)

    public static func makeView() -> NSView {
        let size = sceneSize
        let v = ChalkSKView(frame: NSRect(origin: .zero, size: size))
        v.ignoresSiblingOrder = true
        v.preferredFramesPerSecond = 60
        let t = TitleScene(size: size)
        t.scaleMode = ChalkPlatform.scaleMode
        v.presentScene(t)
        return v
    }

    /// Язык поменялся — перерисовать титульный экран (в игре надписи обновятся при следующем входе).
    public static func languageChanged(_ view: NSView) {
        guard let v = view as? SKView, let s = v.scene as? TitleScene else { return }
        let t = TitleScene(size: s.size)
        t.scaleMode = ChalkPlatform.scaleMode
        v.presentScene(t)
    }
}

#endif
