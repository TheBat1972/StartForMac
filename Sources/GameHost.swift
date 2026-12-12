// Общая «рама» для окон игр: игра остаётся в своём размере и стоит по центру, а окно можно растянуть и развернуть на весь экран.
import AppKit

final class GameHostView: NSView {
    let game: NSView
    private let fixedSize: NSSize

    init(game: NSView, size: NSSize) {
        self.game = game
        self.fixedSize = size
        super.init(frame: NSRect(origin: .zero, size: size))
        autoresizesSubviews = false
        game.autoresizingMask = []
        game.frame = NSRect(origin: .zero, size: size)
        addSubview(game)
    }
    required init?(coder: NSCoder) { fatalError() }

    override func layout() {
        super.layout()
        let x = max(0, ((bounds.width - fixedSize.width) / 2).rounded())
        let y = max(0, ((bounds.height - fixedSize.height) / 2).rounded())
        game.frame = NSRect(x: x, y: y, width: fixedSize.width, height: fixedSize.height)
    }

    override func draw(_ dirtyRect: NSRect) {
        NSGradient(colors: [NSColor(srgbRed: 0.20, green: 0.22, blue: 0.26, alpha: 1), NSColor(srgbRed: 0.05, green: 0.06, blue: 0.08, alpha: 1)])?
            .draw(in: bounds, angle: 90)
    }
}

enum GameHost {
    /// Ставит игру в окно: окно становится растягиваемым и получает полноэкранный режим; меньше размера игры окно не сжимается
    static func install(_ w: NSWindow, _ game: NSView) {
        let size = game.frame.size
        let host = GameHostView(game: game, size: size)
        w.styleMask.insert(.resizable)
        w.contentView = host
        w.contentMinSize = size
        w.collectionBehavior.insert(.fullScreenPrimary)
    }
}
