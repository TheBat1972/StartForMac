// Служебное: пункт меню с действием.
import AppKit

final class ActionItem: NSMenuItem {
    private let run: () -> Void
    init(_ t: String, key: String = "", _ mask: NSEvent.ModifierFlags = .command, _ f: @escaping () -> Void) {
        run = f
        super.init(title: t, action: #selector(fire), keyEquivalent: key)
        keyEquivalentModifierMask = mask
        target = self
    }
    required init(coder: NSCoder) { fatalError() }
    @objc private func fire() { run() }
}
