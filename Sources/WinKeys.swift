import Cocoa

/// Привычные сочетания Windows во всём «Пуске» (и в отдельных приложениях из него): ⌃Insert — копировать, ⇧Insert — вставить.
/// Клавиша Insert на клавиатуре для PC у Мака приходит как «Help» (код 114). Действие уходит тому, кто сейчас в фокусе
/// (поле ввода, список, таблица…), как ⌘C и ⌘V; если копировать или вставлять там нечего, нажатие проходит дальше как было
enum WinKeys {
    /// Окна, у которых свои ⌃Insert и ⇧Insert (монтажный стол «Монтажа» копирует и вставляет клипы): там, где фокус не в поле ввода,
    /// нажатие отдаётся им
    static var skip: ((NSWindow) -> Bool)?
    private static var monitor: Any?
    /// Настройка «⌃Insert — копировать, ⇧Insert — вставить» (раздел «Клавиши Windows»), по умолчанию выключена; «Монтаж» её не слушает — у него свои
    static let key = "winInsertKeys"
    static var enabled: Bool { UserDefaults.standard.bool(forKey: key) }

    static func install() {
        guard monitor == nil else { return }
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { e in
            guard e.keyCode == 114, enabled else { return e }
            let f = e.modifierFlags.intersection(.deviceIndependentFlagsMask)
            if f.contains(.command) || f.contains(.option) { return e }
            let ctrl = f.contains(.control), shift = f.contains(.shift)
            guard ctrl != shift else { return e }
            if let w = NSApp.keyWindow, !(w.firstResponder is NSTextView), skip?(w) == true { return e }
            let sel = ctrl ? #selector(NSText.copy(_:)) : #selector(NSText.paste(_:))
            return NSApp.sendAction(sel, to: nil, from: nil) ? nil : e
        }
    }
}
