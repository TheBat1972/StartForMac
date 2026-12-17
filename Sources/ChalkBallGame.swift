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
            let size = NSSize(width: 420, height: 820)  // «экран телефона»: окно растягивается, игра остаётся по центру
            let v = ChalkBallMac.makeView(size: size)
            let w = NSWindow(contentRect: NSRect(origin: .zero, size: size),
                             styleMask: [.titled, .closable, .miniaturizable],
                             backing: .buffered, defer: false)
            w.isReleasedWhenClosed = false
            GameHost.install(w, v)
            w.delegate = self
            if !w.setFrameUsingName("ChalkBallWindow") { w.center() }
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

    // закрытое или свёрнутое окно не тратит процессор
    func windowWillClose(_ notification: Notification) { (game as? SKView)?.isPaused = true }
    func windowDidMiniaturize(_ notification: Notification) { (game as? SKView)?.isPaused = true }
    func windowDidDeminiaturize(_ notification: Notification) { (game as? SKView)?.isPaused = false }

    @objc private func languageChanged() {
        window?.title = T("Мелок")
        if let g = game { ChalkBallMac.languageChanged(g) }
    }
}
