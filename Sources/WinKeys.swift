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

    // MARK: Finder
    // В Finder те же сочетания: пока Finder впереди, ⌃Insert превращается в ⌘C, ⇧Insert — в ⌘V (копировать и вставить файлы,
    // а в поле переименования — текст). Работает, пока запущен «Пуск»; нужен доступ «Управление устройством и доступ к данным»
    // (в ранних версиях macOS: «Универсальный доступ»), как для «Delete в Finder»
    private static var tap: CFMachPort?
    private static var source: CFRunLoopSource?
    private static let marker: Int64 = 0x5357494E          // метка своих событий

    /// Включить или выключить перехват в Finder по настройке (зовёт «Пуск» при запуске и при смене настройки)
    static func syncFinder() { enabled ? startFinder() : stopFinder() }

    private static func startFinder() {
        guard tap == nil else { return }
        guard AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary) else { return }
        let mask = CGEventMask(1 << CGEventType.keyDown.rawValue)
        guard let t = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap,
                                        eventsOfInterest: mask,
                                        callback: { _, type, event, _ in WinKeys.handleFinder(type, event) },
                                        userInfo: nil) else { return }
        tap = t
        source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, t, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: t, enable: true)
    }

    private static func stopFinder() {
        if let t = tap { CGEvent.tapEnable(tap: t, enable: false) }
        if let s = source { CFRunLoopRemoveSource(CFRunLoopGetMain(), s, .commonModes) }
        tap = nil
        source = nil
    }

    private static func handleFinder(_ type: CGEventType, _ event: CGEvent) -> Unmanaged<CGEvent>? {
        let pass = Unmanaged.passUnretained(event)
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            if let t = tap { CGEvent.tapEnable(tap: t, enable: true) }
            return pass
        }
        guard type == .keyDown, enabled, event.getIntegerValueField(.eventSourceUserData) != marker,
              event.getIntegerValueField(.keyboardEventKeycode) == 114 else { return pass }
        let mods = event.flags.intersection([.maskCommand, .maskShift, .maskAlternate, .maskControl])
        guard mods == .maskControl || mods == .maskShift else { return pass }
        guard let front = NSWorkspace.shared.frontmostApplication, front.bundleIdentifier == "com.apple.finder" else { return pass }
        let key: CGKeyCode = mods == .maskControl ? 8 : 9          // C или V
        let src = CGEventSource(stateID: .hidSystemState)
        for down in [true, false] {
            guard let e = CGEvent(keyboardEventSource: src, virtualKey: key, keyDown: down) else { continue }
            e.flags = .maskCommand
            e.setIntegerValueField(.eventSourceUserData, value: marker)
            e.post(tap: .cghidEventTap)
        }
        return nil
    }
}
