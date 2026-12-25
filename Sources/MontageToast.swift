import SwiftUI
import AppKit

/// Короткое сообщение «Монтажа»: плашка поверх всех окон (и «Панели эффектов»), гаснет сама, щелчок убирает сразу.
/// Фокус не забирает и работе не мешает. Вопросы с выбором остаются обычными окнами.
final class MToast {
    static let shared = MToast()
    private var panel: NSPanel?
    private var timer: Timer?

    func show(_ text: String) {
        close()
        let view = NSHostingView(rootView: MToastView(text: text) { [weak self] in self?.close() })
        let size = view.fittingSize
        let p = NSPanel(contentRect: NSRect(origin: .zero, size: size), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = true
        p.level = NSWindow.Level(rawValue: NSWindow.Level.modalPanel.rawValue + 1)
        p.collectionBehavior = [.fullScreenAuxiliary, .moveToActiveSpace]
        p.hidesOnDeactivate = true          // поверх чужих программ не висит
        p.isReleasedWhenClosed = false
        p.contentView = view
        // внизу посередине окна, где идёт работа
        let base = (NSApp.mainWindow ?? NSApp.keyWindow)?.frame ?? NSScreen.main?.visibleFrame ?? .zero
        p.setFrameOrigin(NSPoint(x: base.midX - size.width / 2, y: base.minY + base.height * 0.22))
        p.orderFrontRegardless()
        panel = p
        // чем длиннее текст, тем дольше; пока программа не впереди, сообщение ждёт — иначе его можно не увидеть
        var left = min(9, max(2.5, Double(text.count) / 14))
        let t = Timer(timeInterval: 0.25, repeats: true) { [weak self] _ in
            guard NSApp.isActive else { return }
            left -= 0.25
            if left <= 0 { self?.close() }
        }
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    func close() {
        timer?.invalidate(); timer = nil
        panel?.orderOut(nil); panel = nil
    }
}

private struct MToastView: View {
    let text: String
    let onClick: () -> Void
    var body: some View {
        Text(text)
            .font(.system(size: 13, weight: .medium))
            .foregroundColor(.white)
            .multilineTextAlignment(.center)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: text.count > 48 ? 380 : nil)
            .padding(.horizontal, 18).padding(.vertical, 11)
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.black.opacity(0.85)))
            .fixedSize()
            .contentShape(Rectangle())
            .onTapGesture(perform: onClick)
    }
}
