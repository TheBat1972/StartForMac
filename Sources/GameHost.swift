// Общая «рама» для окон игр: игра остаётся в своём размере и стоит по центру, а окно можно растянуть и развернуть на весь экран.
// С scales: true («Мелок») игра увеличивается и уменьшается вместе с окном, сохраняя пропорции.
import AppKit

final class GameHostView: NSView {
    let game: NSView
    private let fixedSize: NSSize
    private let scales: Bool

    init(game: NSView, size: NSSize, scales: Bool = false) {
        self.game = game
        self.fixedSize = size
        self.scales = scales
        super.init(frame: NSRect(origin: .zero, size: size))
        autoresizesSubviews = false
        game.autoresizingMask = []
        game.frame = NSRect(origin: .zero, size: size)
        addSubview(game)
    }
    required init?(coder: NSCoder) { fatalError() }

    override func layout() {
        super.layout()
        if scales {
            let k = min(bounds.width / fixedSize.width, bounds.height / fixedSize.height)
            var w = (fixedSize.width * k).rounded(), h = (fixedSize.height * k).rounded()
            // при округлении размера окна не оставляем по краю полоску в пару точек
            if bounds.width - w < 3 { w = bounds.width }
            if bounds.height - h < 3 { h = bounds.height }
            game.frame = NSRect(x: ((bounds.width - w) / 2).rounded(), y: ((bounds.height - h) / 2).rounded(), width: w, height: h)
            return
        }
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
    static func install(_ w: NSWindow, _ game: NSView, scales: Bool = false) {
        let size = game.frame.size
        let host = GameHostView(game: game, size: size, scales: scales)
        w.styleMask.insert(.resizable)
        w.contentView = host
        if scales {
            w.contentAspectRatio = size
            w.contentMinSize = NSSize(width: size.width / 2, height: size.height / 2)
        } else {
            w.contentMinSize = size
        }
        w.collectionBehavior.insert(.fullScreenPrimary)
    }
}
