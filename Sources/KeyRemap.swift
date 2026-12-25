import Cocoa
import Carbon

/// Настройка «Раскладка» → «Точка и запятая на клавише /?»: только в русской раскладке клавиша «/ ?» и знаки «. ,» меняются
/// местами — клавиша «/ ?» печатает «.» и «,», а «/» и «?» набираются там, где были точка и запятая (⇧7 и ⇧6).
/// Латинские раскладки не трогаются. Меняется только печатаемый символ: сочетания с ⌘, ⌃ и ⌥ работают как раньше
final class KeyRemap {
    static let shared = KeyRemap()

    static var enabled: Bool {
        get { UserDefaults.standard.bool(forKey: "layout.dotkey") }
        set { UserDefaults.standard.set(newValue, forKey: "layout.dotkey") }
    }

    private var tap: CFMachPort?
    private var source: CFRunLoopSource?
    private var retry: Timer?

    /// Что печатает клавиша вместо родного символа раскладки; nil — ничего не меняется.
    /// `native` — родной символ клавиши без модификаторов: замена действует только в раскладках, где «/ ?» стоит на своём месте
    /// (в «Русской — ПК» точка и запятая уже там, где нужно)
    static func replacement(code: CGKeyCode, shift: Bool, russian: Bool, native: (CGKeyCode) -> String?) -> String? {
        guard enabled, russian, codes.contains(code), native(44) == "/" else { return nil }
        if code == 44 { return shift ? "," : "." }
        if shift && code == 26 { return "/" }            // ⇧7 — там была точка
        if shift && code == 22 { return "?" }            // ⇧6 — там была запятая
        return nil
    }

    private static let codes: Set<CGKeyCode> = [22, 26, 44]

    /// Применить текущую настройку (при запуске и при переключении)
    func apply() { KeyRemap.enabled ? startTap() : stopTap() }

    private func startTap() {
        guard tap == nil else { return }
        // чтобы менять нажатия, нужен доступ «Управление устройством и доступ к данным»
        guard AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary) else {
            retry?.invalidate()
            var tries = 0
            retry = Timer.scheduledTimer(withTimeInterval: 1.5, repeats: true) { [weak self] t in
                tries += 1
                if AXIsProcessTrusted() { t.invalidate(); self?.retry = nil; if KeyRemap.enabled { self?.startTap() } }
                else if tries > 200 { t.invalidate(); self?.retry = nil }
            }
            return
        }
        let mask = CGEventMask(1 << CGEventType.keyDown.rawValue)
        guard let t = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap,
                                        eventsOfInterest: mask,
                                        callback: { _, type, event, _ in KeyRemap.shared.handle(type, event) },
                                        userInfo: nil) else { return }
        tap = t
        source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, t, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: t, enable: true)
    }

    private func stopTap() {
        retry?.invalidate()
        retry = nil
        if let t = tap { CGEvent.tapEnable(tap: t, enable: false) }
        if let s = source { CFRunLoopRemoveSource(CFRunLoopGetMain(), s, .commonModes) }
        tap = nil
        source = nil
    }

    private func handle(_ type: CGEventType, _ event: CGEvent) -> Unmanaged<CGEvent>? {
        let pass = Unmanaged.passUnretained(event)
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            if let t = tap { CGEvent.tapEnable(tap: t, enable: true) }
            return pass
        }
        let code = CGKeyCode(event.getIntegerValueField(.keyboardEventKeycode))
        guard type == .keyDown, KeyRemap.codes.contains(code),
              event.flags.intersection([.maskCommand, .maskControl, .maskAlternate]).isEmpty,
              let src = TISCopyCurrentKeyboardLayoutInputSource()?.takeRetainedValue(),
              let ptr = TISGetInputSourceProperty(src, kTISPropertyUnicodeKeyLayoutData) else { return pass }
        let data = Unmanaged<CFData>.fromOpaque(ptr).takeUnretainedValue()
        var langs: [String] = []
        if let l = TISGetInputSourceProperty(src, kTISPropertyInputSourceLanguages) {
            langs = Unmanaged<CFArray>.fromOpaque(l).takeUnretainedValue() as? [String] ?? []
        }
        guard let s = KeyRemap.replacement(code: code, shift: event.flags.contains(.maskShift),
                                           russian: langs.first?.hasPrefix("ru") == true,
                                           native: { KeyRemap.character($0, data) }) else { return pass }
        let units = Array(s.utf16)
        event.keyboardSetUnicodeString(stringLength: units.count, unicodeString: units)
        return pass
    }

    private static func character(_ code: CGKeyCode, _ data: CFData) -> String? {
        guard let ptr = CFDataGetBytePtr(data) else { return nil }
        let kbd = UnsafeRawPointer(ptr).assumingMemoryBound(to: UCKeyboardLayout.self)
        var dead: UInt32 = 0
        var len = 0
        var chars = [UniChar](repeating: 0, count: 4)
        let r = UCKeyTranslate(kbd, UInt16(code), UInt16(kUCKeyActionDown), 0, UInt32(LMGetKbdType()),
                               OptionBits(kUCKeyTranslateNoDeadKeysMask), &dead, 4, &len, &chars)
        guard r == noErr, len > 0 else { return nil }
        return String(utf16CodeUnits: chars, count: len)
    }
}
