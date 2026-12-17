import Foundation

// ════════════════════════════════════════════════════════════════════════════════
//  РЕКОРДЫ: сколько фигур понадобилось на уровне и сколько это звёзд
// ════════════════════════════════════════════════════════════════════════════════
//
//  Считаются фигуры, которые лежат на поле в момент, когда мячик засчитан в корзине.
//  Стёртые ластиком и убранные кнопкой «уровень заново» не считаются — перерисовывать можно сколько угодно.
//  Меньше фигур — лучше. Хранится лучший результат каждого уровня.

enum Scores {
    /// Звёзды за число фигур. Пороги можно менять здесь.
    ///   3 звезды — не больше threeStars фигур,
    ///   2 звезды — не больше twoStars,
    ///   1 звезда — не больше oneStar,
    ///   больше — уровень пройден, но без звёзд.
    static let threeStars = 2      // 1–2 фигуры (и 0) — 3 звезды
    static let twoStars = 3        // 3 фигуры — 2 звезды
    static let oneStar = 4         // 4 фигуры — 1 звезда; больше — пройден без звёзд
    static let maxStars = 3

    static func stars(forShapes n: Int) -> Int {
        if n <= threeStars { return 3 }
        if n <= twoStars { return 2 }
        if n <= oneStar { return 1 }
        return 0
    }

    static func isPassed(level: Int) -> Bool { best[level] != nil }

    private static let key = "bestShapes"
    static let changed = Notification.Name("ChalkBall.scoresChanged")

    /// Лучший результат по уровням: номер уровня → наименьшее число фигур.
    static var best: [Int: Int] {
        get {
            let raw = ChalkPlatform.defaults.dictionary(forKey: key) as? [String: Int] ?? [:]
            var out: [Int: Int] = [:]
            for (k, v) in raw { if let l = Int(k) { out[l] = v } }
            return out
        }
        set {
            ChalkPlatform.defaults.set(Dictionary(uniqueKeysWithValues: newValue.map { (String($0.key), $0.value) }), forKey: key)
            NotificationCenter.default.post(name: changed, object: nil)
        }
    }

    static func bestShapes(level: Int) -> Int? { best[level] }

    /// Звёзды уровня (0 — не пройден или пройден больше чем за oneStar фигур).
    static func stars(level: Int) -> Int { best[level].map { stars(forShapes: $0) } ?? 0 }

    static var totalStars: Int {
        best.filter { $0.key >= 1 && $0.key <= Levels.all.count }.values.reduce(0) { $0 + stars(forShapes: $1) }
    }

    static var maxTotalStars: Int { Levels.all.count * maxStars }
    static var levelsPassed: Int { best.keys.filter { $0 >= 1 && $0 <= Levels.all.count }.count }

    /// Записать прохождение. Возвращает true, если это новый рекорд уровня.
    @discardableResult
    static func record(level: Int, shapes: Int) -> Bool {
        var b = best
        if let old = b[level], old <= shapes { return false }
        b[level] = shapes
        best = b
        return true
    }

    private static let resetKey = "scoresResetAt"

    /// Метка последнего «Сбросить всё» (секунды с 1970 года, 0 — сброса не было).
    /// Уходит в Game Center вместе с каждым результатом (поле context), так что другие
    /// устройства игрока узнают о сбросе, а результаты до сброса не возвращаются.
    static var resetEpoch: Int { ChalkPlatform.defaults.integer(forKey: resetKey) }

    private static let carriedKey = "carriedStars"

    /// Звёзды, набранные в прошлых играх (до «Сбросить всё»). В Game Center уходит их сумма
    /// с текущими — новые звёзды прибавляются к старым.
    static var carriedStars: Int { ChalkPlatform.defaults.integer(forKey: carriedKey) }

    /// Звёзды за все игры — то, что видно в таблице Game Center.
    static var lifetimeStars: Int { carriedStars + totalStars }

    /// Стереть результаты на устройстве. Набранные звёзды переходят в carriedStars.
    static func resetAll(epoch: Int = Int(Date().timeIntervalSince1970), carried: Int? = nil) {
        let keep = carried ?? lifetimeStars
        ChalkPlatform.defaults.set(epoch, forKey: resetKey)
        ChalkPlatform.defaults.set(keep, forKey: carriedKey)
        best = [:]
    }

    /// Метка для поля context в Game Center: и время сброса, и звёзды прошлых игр.
    static var gameCenterContext: Int { resetEpoch * 100_000 + min(carriedStars, 99_999) }
    static func decodeContext(_ c: Int) -> (epoch: Int, carried: Int) { (c / 100_000, c % 100_000) }

    /// Слить результаты, пришедшие из Game Center (берётся лучший). Возвращает true, если что-то изменилось.
    @discardableResult
    static func merge(_ remote: [Int: Int]) -> Bool {
        var b = best
        var changedAny = false
        for (l, v) in remote where l >= 1 && l <= Levels.all.count && v >= 0 {
            if b[l].map({ v < $0 }) ?? true { b[l] = v; changedAny = true }
        }
        if changedAny { best = b }
        return changedAny
    }
}
