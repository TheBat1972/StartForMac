import Foundation

/// Уровни, изменённые в редакторе: хранятся на устройстве поверх встроенных (Levels.all).
/// Чтобы изменения попали в саму игру для всех, скопируйте код уровня в редакторе
/// («Скопировать код уровня») и вставьте его в Levels.swift вместо старого.
enum LevelOverrides {
    private static let key = "levelOverrides"
    static let changed = Notification.Name("ChalkBall.levelOverridesChanged")

    private static var all: [String: Data] {
        get { ChalkPlatform.defaults.dictionary(forKey: key) as? [String: Data] ?? [:] }
        set { ChalkPlatform.defaults.set(newValue, forKey: key) }
    }

    static func get(_ n: Int) -> Level? {
        guard let d = all[String(n)] else { return nil }
        return try? JSONDecoder().decode(Level.self, from: d)
    }

    /// Сохранить уровень. false — не получилось (тогда в хранилище ничего не меняется).
    @discardableResult
    static func set(_ n: Int, _ level: Level) -> Bool {
        guard let d = try? JSONEncoder().encode(level) else { return false }
        var a = all
        a[String(n)] = d
        all = a
        NotificationCenter.default.post(name: changed, object: nil)
        // проверяем, что сохранённое читается обратно
        return get(n) != nil
    }

    /// Сообщение для титульного экрана после выхода из редактора.
    static var pendingNotice: String?

    static func remove(_ n: Int) {
        var a = all
        a[String(n)] = nil
        all = a
        NotificationCenter.default.post(name: changed, object: nil)
    }

    static func has(_ n: Int) -> Bool { all[String(n)] != nil }
}
