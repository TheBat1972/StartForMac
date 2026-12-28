import Cocoa

// MARK: - Lode Runner: бонусы и события уровня
//
// На поле одновременно лежит не больше одного бонуса. Три рода:
//   время     — действует само несколько секунд;
//   запас     — тратится при копании пробелом (золотая кирка, двойная яма);
//   инструмент — лежит под полем, применяется клавишей E, выбирается Q.
// Плохие эффекты бывают только в загадочном сундуке. Всё, что меняет лабиринт, временное и возвращается на место.

enum LodeBonus: CaseIterable {
    // действуют по времени
    case bolt, snail, mult, magnet, freeze, acid, phantom, shield
    // тратятся при копании
    case pick, double
    // инструменты
    case dynamite, laser, drill, trap, lure, builder, ladder, rope, clone, time
    // срабатывают сразу
    case heart, swap, chest
    // плохое — только из сундука
    case skull, lock, heavyDig, demon, curse, load

    enum Rarity: CaseIterable {
        case common, uncommon, rare, epic, legendary
        var share: Int { switch self { case .common: return 40; case .uncommon: return 30; case .rare: return 20; case .epic: return 8; case .legendary: return 2 } }
        var color: LodeRGB {
            switch self {
            case .common: return LodeRGB(0.85, 0.85, 0.85)
            case .uncommon: return LodeRGB(0.35, 0.9, 0.45)
            case .rare: return LodeRGB(0.35, 0.65, 1)
            case .epic: return LodeRGB(0.8, 0.45, 1)
            case .legendary: return LodeRGB(1, 0.8, 0.2)
            }
        }
    }

    static let tools: [LodeBonus] = [.dynamite, .laser, .drill, .trap, .lure, .builder, .ladder, .rope, .clone, .time]
    static let bad: [LodeBonus] = [.skull, .lock, .heavyDig, .demon, .curse, .load]

    var isBad: Bool { return LodeBonus.bad.contains(self) }

    var rarity: Rarity {
        switch self {
        case .bolt, .pick, .snail, .mult: return .common
        case .double, .magnet, .trap, .dynamite, .builder, .ladder, .rope, .chest: return .uncommon
        case .shield, .freeze, .laser, .drill, .acid, .lure, .swap: return .rare
        case .clone, .phantom, .time: return .epic
        case .heart: return .legendary
        default: return .common
        }
    }
    var color: LodeRGB { return isBad ? LodeRGB(1, 0.25, 0.25) : rarity.color }

    /// Сколько действует, секунды; 0 — не по времени
    var seconds: Double {
        switch self {
        case .bolt, .snail, .magnet: return 10
        case .mult, .acid: return 20
        case .freeze: return 7
        case .phantom: return 5
        case .shield: return .infinity              // до первого столкновения
        case .skull, .lock: return 8
        case .heavyDig, .curse, .load: return 10
        default: return 0
        }
    }
    /// Сколько применений даёт; 0 — не запас
    var charges: Int {
        switch self {
        case .pick, .double: return 5
        case .dynamite, .laser, .drill, .builder: return 3
        case .trap: return 2
        case .lure, .ladder, .rope, .clone, .time: return 1
        default: return 0
        }
    }

    var icon: String {
        switch self {
        case .bolt: return "⚡️"
        case .snail: return "🐌"
        case .mult: return "✖️"
        case .magnet: return "🧲"
        case .freeze: return "❄️"
        case .acid: return "🧪"
        case .phantom: return "🌀"
        case .shield: return "🛡️"
        case .pick: return "⛏️"
        case .double: return "🕳️"
        case .dynamite: return "🧨"
        case .laser: return "🔫"
        case .drill: return "🔩"
        case .trap: return "🪤"
        case .lure: return "🍖"
        case .builder: return "🧱"
        case .ladder: return "🪜"
        case .rope: return "🪢"
        case .clone: return "👥"
        case .time: return "🕰️"
        case .heart: return "❤️"
        case .swap: return "🔄"
        case .chest: return "🎁"
        case .skull: return "☠️"
        case .lock: return "🔒"
        case .heavyDig: return "🪨"
        case .demon: return "👹"
        case .curse: return "😈"
        case .load: return "🎒"
        }
    }

    var text: String {
        switch self {
        case .bolt: return "Молния: бегун быстрее в полтора раза"
        case .snail: return "Улитка: охранники вдвое медленнее"
        case .mult: return "Множитель: за золото вдвое больше очков"
        case .magnet: return "Магнит: золото рядом летит к бегуну"
        case .freeze: return "Заморозка: охранники замерли и не опасны"
        case .acid: return "Кислота: новые ямы зарастают втрое дольше"
        case .phantom: return "Фантом: можно пройти сквозь кирпич, стрелка вниз — в пол"
        case .shield: return "Щит: спасёт от одного столкновения"
        case .pick: return "Золотая кирка: пять ям без задержки"
        case .double: return "Двойная яма: пять раз по два кирпича"
        case .dynamite: return "Динамит: ямы с двух сторон от бегуна"
        case .laser: return "Лазер: до пяти кирпичей впереди"
        case .drill: return "Бур: яма прямо под бегуном"
        case .trap: return "Капкан: держит охранника 15 секунд"
        case .lure: return "Приманка: охранники бегут к ней"
        case .builder: return "Строитель: временный мостик или преграда впереди"
        case .ladder: return "Лестница: временная, на этаж выше"
        case .rope: return "Канат: временный, над пустотой впереди"
        case .clone: return "Двойник: охранники гонятся за ним"
        case .time: return "Машина времени: 5 секунд назад, при гибели сработает сама"
        case .heart: return "Сердце: дополнительная жизнь"
        case .swap: return "Перестановка: охранники на стартовых местах"
        case .chest: return "Загадочный сундук"
        case .skull: return "Череп: бегун медленнее"
        case .lock: return "Замок: копать нельзя"
        case .heavyDig: return "Камень: ямы копаются дольше"
        case .demon: return "Демон: лишний охранник"
        case .curse: return "Проклятие: охранники злее и быстрее"
        case .load: return "Тяжёлый груз: по лестницам медленнее"
        }
    }

    /// Сначала редкость, потом любой бонус этой редкости
    static func random(chest: Bool = true) -> LodeBonus {
        var n = Int.random(in: 0..<100), r = Rarity.common
        for x in Rarity.allCases { r = x; if n < x.share { break }; n -= x.share }
        return allCases.filter { !$0.isBad && $0.rarity == r && (chest || $0 != .chest) }.randomElement() ?? .pick
    }
}

enum LodeEvent: CaseIterable {
    case rain, riot, collapse, hunt, flight, unstable
    var title: String {
        switch self {
        case .rain: return "Золотой дождь"
        case .riot: return "Восстание"
        case .collapse: return "Обрушение"
        case .hunt: return "Охота"
        case .flight: return "Побег"
        case .unstable: return "Нестабильные кирпичи"
        }
    }
    var text: String {
        switch self {
        case .rain: return "лишнее золото, пока не исчезло"
        case .riot: return "охранников на время больше"
        case .collapse: return "часть кирпичей провалилась"
        case .hunt: return "один охранник стал быстрым"
        case .flight: return "охранники убегают от вас"
        case .unstable: return "ямы зарастают когда попало"
        }
    }
}

/// Бонус на поле; последние три секунды мигает
struct LodeDrop {
    let x: Int, y: Int, bonus: LodeBonus
    var life: Double
    var visible: Bool { return life > 3 || Int(life * 6) % 2 == 0 }
}

/// Временная плитка: лестница, канат или блок; `orig` вернётся на место
struct LodeTemp {
    var orig: Character
    var left: Double
}
