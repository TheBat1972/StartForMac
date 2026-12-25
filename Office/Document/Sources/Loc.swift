// Язык и тема, как в «Пуске»: русский текст в коде служит ключом, для английского перевод берётся из словаря.
import AppKit
import SwiftUI

enum AppLanguage: String, CaseIterable { case system, ru, en }

/// Перерисовывает содержимое окна при смене языка
struct LangRefresh<Content: View>: View {
    @State private var tick = 0
    let content: () -> Content
    init(@ViewBuilder _ content: @escaping () -> Content) { self.content = content }
    var body: some View {
        content().id(tick).onReceive(NotificationCenter.default.publisher(for: .languageChanged)) { _ in tick += 1 }
    }
}

enum AppTheme: String, CaseIterable {
    case system, light, dark
    private static let key = "appTheme"
    static var setting: AppTheme {
        get { AppTheme(rawValue: UserDefaults.standard.string(forKey: key) ?? "") ?? .system }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: key) }
    }
    static func apply() {
        switch setting {
        case .system: NSApp.appearance = nil
        case .light: NSApp.appearance = NSAppearance(named: .aqua)
        case .dark: NSApp.appearance = NSAppearance(named: .darkAqua)
        }
    }
}

enum Loc {
    private static let key = "appLanguage"
    static var setting: AppLanguage {
        get { AppLanguage(rawValue: UserDefaults.standard.string(forKey: key) ?? "") ?? .system }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: key); english = resolve() }
    }
    private static func resolve() -> Bool {
        switch setting {
        case .ru: return false
        case .en: return true
        case .system: return !(Locale.preferredLanguages.first?.hasPrefix("ru") ?? false)
        }
    }
    static var english: Bool = resolve()
}

func T(_ s: String) -> String { Loc.english ? translations[s] ?? s : s }

/// Перевод с подстановками (%@)
func Tf(_ s: String, _ args: String...) -> String {
    var out = T(s)
    for a in args { if let r = out.range(of: "%@") { out.replaceSubrange(r, with: a) } }
    return out
}

