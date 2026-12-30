// «Передохни»: «Мелок» — рисуешь мышью замкнутые фигуры, они падают и становятся предметами; задача — закинуть мячик в корзину.
// Сама игра — общий код с iPhone-версией (~/prog/ChalkBall): папка ChalkBall/ рядом с Sources, отдельный модуль ChalkBallKit
// (см. build.sh). Файлы игры в обоих проектах одинаковые, на Mac их подстраивает ChalkBall/Platform.swift; здесь — только окно.
import AppKit
import SpriteKit
import ChalkBallKit

final class ChalkBallWindowController: NSObject, NSWindowDelegate {
    static let shared = ChalkBallWindowController()
    private var window: NSWindow?
    private var game: NSView?

    func show() {
        if window == nil {
            ChalkBallMac.translate = { T($0) }          // язык интерфейса — как у «Пуска»
            let size = ChalkBallMac.sceneSize           // «экран телефона»: игра масштабируется вместе с окном
            let v = ChalkBallMac.makeView()
            let w = NSWindow(contentRect: NSRect(origin: .zero, size: size),
                             styleMask: [.titled, .closable, .miniaturizable],
                             backing: .buffered, defer: false)
            w.isReleasedWhenClosed = false
            GameHost.install(w, v, scales: true)
            w.delegate = self
            if !w.setFrameUsingName("ChalkBallWindow") { w.center() }
            fit(w)
            w.setFrameAutosaveName("ChalkBallWindow")
            window = w
            game = v
            NotificationCenter.default.addObserver(self, selector: #selector(languageChanged), name: .languageChanged, object: nil)
        }
        window?.title = T("Мелок")
        (game as? SKView)?.isPaused = false
        NSApp.windows.compactMap { $0 as? PopupWindow }.forEach { $0.orderOut(nil) }
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
        if let g = game { window?.makeFirstResponder(g) }
    }

    /// Приводит окно к пропорциям игры (сохранённое раньше могло быть любым) и следит, чтобы оно помещалось на экран
    private func fit(_ w: NSWindow) {
        let s = ChalkBallMac.sceneSize, now = w.contentRect(forFrameRect: w.frame).size
        var k = min(now.width / s.width, now.height / s.height)
        if let v = (w.screen ?? NSScreen.main)?.visibleFrame {
            let bar = w.frame.height - now.height
            k = min(k, (v.height - bar) / s.height, v.width / s.width)
        }
        k = max(0.5, k)
        let size = NSSize(width: (s.width * k).rounded(), height: (s.height * k).rounded())
        if abs(size.width - now.width) < 2 && abs(size.height - now.height) < 2 { return }
        let top = w.frame.maxY, mid = w.frame.midX
        w.setContentSize(size)
        w.setFrameTopLeftPoint(NSPoint(x: mid - w.frame.width / 2, y: top))
    }

    // во весь экран пропорции окна не держим: игра встаёт по центру во всю высоту
    func windowWillEnterFullScreen(_ notification: Notification) { window?.resizeIncrements = NSSize(width: 1, height: 1) }
    func windowDidExitFullScreen(_ notification: Notification) { window?.contentAspectRatio = ChalkBallMac.sceneSize }
    func windowDidFailToEnterFullScreen(_ window: NSWindow) { window.contentAspectRatio = ChalkBallMac.sceneSize }

    // закрытое или свёрнутое окно не тратит процессор
    func windowWillClose(_ notification: Notification) { (game as? SKView)?.isPaused = true }
    func windowDidMiniaturize(_ notification: Notification) { (game as? SKView)?.isPaused = true }
    func windowDidDeminiaturize(_ notification: Notification) { (game as? SKView)?.isPaused = false }

    @objc private func languageChanged() {
        window?.title = T("Мелок")
        if let g = game { ChalkBallMac.languageChanged(g) }
    }
}
