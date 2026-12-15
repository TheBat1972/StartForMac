import AppKit

/// Пункты «Конвертировать в «Пуске»» и «Разобрать ИИ в «Пуске»» в правом клике по файлам: службы macOS (NSServices в Info.plist).
/// Они показываются в контекстном меню Finder и в «Службах» и работают для любых видео, звука и картинок, где бы файл ни лежал.
/// Включаются переключателями в настройках: по умолчанию службы выключены.
final class FinderServices: NSObject {
    static let shared = FinderServices()

    private func urls(_ pboard: NSPasteboard) -> [URL] {
        (pboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? [])
            .filter { FileManager.default.fileExists(atPath: $0.path) }
    }

    @objc func convertFiles(_ pboard: NSPasteboard, userData: String, error: AutoreleasingUnsafeMutablePointer<NSString>) {
        let list = urls(pboard)
        guard !list.isEmpty else { error.pointee = "Не выбрано ни одного файла" as NSString; return }
        DispatchQueue.main.async { ConvertLauncher.open(list) }
    }

    @objc func reviewFiles(_ pboard: NSPasteboard, userData: String, error: AutoreleasingUnsafeMutablePointer<NSString>) {
        let list = urls(pboard)
        guard !list.isEmpty else { error.pointee = "Не выбрано ни одного файла" as NSString; return }
        DispatchQueue.main.async { Store.current?.beginReview(list) }
    }

    private static let items: [(key: String, on: () -> Bool)] = [
        ("ru.local.StartMenu - Конвертировать в «Пуске» - convertFiles", { FinderNew.convertEnabled }),
        ("ru.local.StartMenu - Разобрать ИИ в «Пуске» - reviewFiles", { FinderNew.reviewEnabled })
    ]

    /// Записывает в настройки служб (pbs), какие пункты включены; перечитывает список служб только если что-то изменилось
    static func apply() {
        guard Bundle.main.bundleIdentifier == "ru.local.StartMenu" else { return }
        let domain = "pbs" as CFString
        let key = "NSServicesStatus" as CFString
        var dict = (CFPreferencesCopyAppValue(key, domain) as? [String: Any]) ?? [:]
        var changed = false
        for it in items {
            let on = it.on()
            let cur = (dict[it.key] as? [String: Any])?["enabled_context_menu"] as? Bool
            if cur == on { continue }
            dict[it.key] = [
                "enabled_context_menu": on,
                "enabled_services_menu": on,
                "presentation_modes": ["ContextMenu": on, "FinderPreview": on, "ServicesMenu": on]
            ] as [String: Any]
            changed = true
        }
        guard changed else { return }
        CFPreferencesSetAppValue(key, dict as CFDictionary, domain)
        CFPreferencesAppSynchronize(domain)
        NSUpdateDynamicServices()
        DispatchQueue.global(qos: .utility).async {
            let p = Process()
            p.executableURL = URL(fileURLWithPath: "/System/Library/CoreServices/pbs")
            p.arguments = ["-update"]
            try? p.run()
            p.waitUntilExit()
        }
    }
}
