import AppKit
import SwiftUI

// Каталог значков из «Монтажа» («Пуск», Sources/MontageIcons.swift): дорожные знаки, знаки безопасности, медицина, техника и другое.
// Имена те же, что в «Пуске»: когда «Презентация» войдёт в него, этот файл можно будет просто убрать.

enum MIconCat: String, CaseIterable, Identifiable {
    case road, warn, ban, must, safe, fire, med, hazard, home, office, sign, weather, travel, tech, life
    var id: String { rawValue }
    var title: String {
        switch self {
        case .road: return T("Дорожные знаки")
        case .warn: return T("Предупреждающие")
        case .ban: return T("Запрещающие")
        case .must: return T("Предписывающие")
        case .safe: return T("Эвакуация и помощь")
        case .fire: return T("Пожарная безопасность")
        case .med: return T("Медицина")
        case .hazard: return T("Опасность")
        case .home: return T("Дом и коммунальные службы")
        case .office: return T("Офис и финансы")
        case .sign: return T("Символы")
        case .weather: return T("Погода и природа")
        case .travel: return T("Транспорт и места")
        case .tech: return T("Связь и техника")
        case .life: return T("Люди и быт")
        }
    }
}

enum MIconShape { case circle, tri, triDown, oct, diamond, square, none }

/// Какая часть значка меняет цвет при перекраске
enum MIconRole { case fill, border, content }

enum MIconContent {
    case none
    case sym(String)
    case text(String)
    case bar
    case draw((NSRect, NSColor) -> Void)
}

struct MIcon: Identifiable {
    let id: String
    let name: String
    let en: String
    let words: String
    let cat: MIconCat
    let shape: MIconShape
    let fill: NSColor
    let border: NSColor?
    let content: MIconContent
    let contentColor: NSColor
    let slash: Bool
    let main: MIconRole

    var title: String { Loc.english ? en : name }
}

private extension NSColor {
    convenience init(hex: UInt32) {
        self.init(srgbRed: CGFloat((hex >> 16) & 255) / 255, green: CGFloat((hex >> 8) & 255) / 255, blue: CGFloat(hex & 255) / 255, alpha: 1)
    }
}

enum MIconPalette {
    static let red = NSColor(hex: 0xD32F2F), white = NSColor.white, black = NSColor(hex: 0x1A1A1A)
    static let blue = NSColor(hex: 0x0A5EB0), green = NSColor(hex: 0x1E8E4E), yellow = NSColor(hex: 0xFFC107)
    static let orange = NSColor(hex: 0xF57C00), grey = NSColor(hex: 0x607D8B), sky = NSColor(hex: 0x4FC3F7)
}

// MARK: - Каталог

enum MIcons {
    typealias P = MIconPalette

    private static func sign(_ id: String, _ name: String, _ en: String, _ words: String, _ cat: MIconCat, _ shape: MIconShape,
                             fill: NSColor, border: NSColor? = nil, _ content: MIconContent, color: NSColor = .white,
                             slash: Bool = false, main: MIconRole = .fill) -> MIcon {
        MIcon(id: id, name: name, en: en, words: words, cat: cat, shape: shape, fill: fill, border: border, content: content,
              contentColor: color, slash: slash, main: main)
    }

    /// Просто символ в цвете, к которому все привыкли
    private static func sym(_ id: String, _ name: String, _ en: String, _ words: String, _ cat: MIconCat, _ symbol: String, _ color: NSColor) -> MIcon {
        MIcon(id: id, name: name, en: en, words: words, cat: cat, shape: .none, fill: color, border: nil, content: .sym(symbol),
              contentColor: color, slash: false, main: .content)
    }

    private static func custom(_ id: String, _ name: String, _ en: String, _ words: String, _ cat: MIconCat, color: NSColor,
                               _ draw: @escaping (NSRect, NSColor) -> Void) -> MIcon {
        MIcon(id: id, name: name, en: en, words: words, cat: cat, shape: .none, fill: color, border: nil, content: .draw(draw),
              contentColor: color, slash: false, main: .content)
    }

    // знаки, у которых белое поле и красная кайма: красный — главный цвет
    private static func ring(_ id: String, _ name: String, _ en: String, _ words: String, _ cat: MIconCat, _ shape: MIconShape,
                             _ content: MIconContent, slash: Bool = false) -> MIcon {
        sign(id, name, en, words, cat, shape, fill: P.white, border: P.red, content, color: P.black, slash: slash, main: .border)
    }

    static let all: [MIcon] = {
        var a: [MIcon] = []

        // — Дорожные знаки —
        a.append(sign("stop", "Стоп", "Stop", "знак дорожный остановка stop sign", .road, .oct, fill: P.red, border: P.white, .text("STOP")))
        a.append(ring("yield", "Уступи дорогу", "Yield", "знак дорожный уступить give way yield", .road, .triDown, .none))
        a.append(sign("noentry", "Въезд запрещён", "No entry", "кирпич знак дорожный проезд запрещён no entry", .road, .circle, fill: P.red, .bar))
        a.append(ring("nomove", "Движение запрещено", "No vehicles", "знак дорожный запрещено движение", .road, .circle, .none))
        a.append(sign("nostop", "Остановка запрещена", "No stopping", "знак дорожный стоп остановка запрещена no stopping", .road, .circle, fill: P.blue, border: P.red, .draw({ r, c in
            c.setStroke(); let p = NSBezierPath(); p.lineWidth = r.width * 0.12; p.lineCapStyle = .butt
            p.move(to: NSPoint(x: r.minX + r.width * 0.12, y: r.minY + r.height * 0.12)); p.line(to: NSPoint(x: r.maxX - r.width * 0.12, y: r.maxY - r.height * 0.12))
            p.move(to: NSPoint(x: r.minX + r.width * 0.12, y: r.maxY - r.height * 0.12)); p.line(to: NSPoint(x: r.maxX - r.width * 0.12, y: r.minY + r.height * 0.12)); p.stroke() }),
            color: P.red, main: .border))
        a.append(sign("noparking", "Стоянка запрещена", "No parking", "знак дорожный парковка запрещена no parking", .road, .circle, fill: P.blue, border: P.red, .none, slash: true, main: .border))
        for v in [20, 30, 40, 50, 60, 70, 80, 90, 110] {
            a.append(ring("speed\(v)", "Ограничение скорости \(v)", "Speed limit \(v)", "знак дорожный скорость speed limit км/ч", .road, .circle, .text("\(v)")))
        }
        a.append(sign("parking", "Парковка", "Parking", "знак дорожный стоянка parking", .road, .square, fill: P.blue, .text("P")))
        a.append(sign("pedxing", "Пешеходный переход", "Pedestrian crossing", "знак дорожный зебра crossing", .road, .square, fill: P.blue, .draw({ r, c in
            P.white.setFill(); let t = NSBezierPath()
            t.move(to: NSPoint(x: r.midX, y: r.maxY)); t.line(to: NSPoint(x: r.minX, y: r.minY)); t.line(to: NSPoint(x: r.maxX, y: r.minY)); t.close(); t.fill()
            if let g = MIconRender.glyph("figure.walk", color: P.black, in: NSRect(x: r.minX + r.width * 0.25, y: r.minY + r.height * 0.06, width: r.width * 0.5, height: r.height * 0.55)) { g.draw(in: NSRect(x: r.minX + r.width * 0.25, y: r.minY + r.height * 0.06, width: r.width * 0.5, height: r.height * 0.55)) } }), color: P.white))
        a.append(sign("pedpath", "Пешеходная дорожка", "Pedestrian path", "знак дорожный пешеход walk", .road, .circle, fill: P.blue, .sym("figure.walk")))
        a.append(sign("bikepath", "Велосипедная дорожка", "Bicycle path", "знак дорожный велосипед bike", .road, .circle, fill: P.blue, .sym("bicycle")))
        a.append(sign("straight", "Движение прямо", "Straight ahead", "знак дорожный стрелка arrow", .road, .circle, fill: P.blue, .sym("arrow.up")))
        a.append(sign("right", "Движение направо", "Turn right", "знак дорожный стрелка arrow", .road, .circle, fill: P.blue, .sym("arrow.right")))
        a.append(sign("left", "Движение налево", "Turn left", "знак дорожный стрелка arrow", .road, .circle, fill: P.blue, .sym("arrow.left")))
        a.append(sign("roundabout", "Круговое движение", "Roundabout", "знак дорожный кольцо roundabout", .road, .circle, fill: P.blue, .sym("arrow.triangle.2.circlepath")))
        a.append(sign("oneway", "Одностороннее движение", "One way", "знак дорожный one way", .road, .square, fill: P.blue, .sym("arrow.up")))
        a.append(sign("hospitalr", "Больница", "Hospital", "знак дорожный больница hospital", .road, .square, fill: P.blue, .text("H")))
        a.append(sign("gas", "АЗС", "Gas station", "знак дорожный заправка бензин fuel", .road, .square, fill: P.blue, .sym("fuelpump.fill")))
        a.append(sign("food", "Пункт питания", "Food", "знак дорожный кафе еда restaurant", .road, .square, fill: P.blue, .sym("fork.knife")))
        a.append(sign("phoneroad", "Телефон", "Telephone", "знак дорожный связь phone", .road, .square, fill: P.blue, .sym("phone.fill")))
        a.append(sign("priority", "Главная дорога", "Priority road", "знак дорожный priority", .road, .diamond, fill: P.yellow, border: P.white, .none, main: .fill))
        a.append(sign("ped_warn", "Пешеходы", "Pedestrians", "знак дорожный предупреждение осторожно", .road, .tri, fill: P.white, border: P.red, .sym("figure.walk"), color: P.black, main: .border))
        a.append(sign("children", "Дети", "Children", "знак дорожный школа осторожно school", .road, .tri, fill: P.white, border: P.red, .sym("person.2.fill"), color: P.black, main: .border))
        a.append(sign("roadwork", "Дорожные работы", "Road works", "знак дорожный ремонт road works", .road, .tri, fill: P.white, border: P.red, .sym("wrench.fill"), color: P.black, main: .border))
        a.append(sign("animals", "Дикие животные", "Wild animals", "знак дорожный животные animals", .road, .tri, fill: P.white, border: P.red, .sym("pawprint.fill"), color: P.black, main: .border))
        a.append(sign("railway", "Железнодорожный переезд", "Level crossing", "знак дорожный поезд railway", .road, .tri, fill: P.white, border: P.red, .sym("tram.fill"), color: P.black, main: .border))
        a.append(sign("twoway", "Двустороннее движение", "Two-way traffic", "знак дорожный two-way", .road, .tri, fill: P.white, border: P.red, .sym("arrow.up.arrow.down"), color: P.black, main: .border))
        a.append(sign("roaddanger", "Прочие опасности", "Other danger", "знак дорожный опасность danger", .road, .tri, fill: P.white, border: P.red, .text("!"), color: P.black, main: .border))
        a.append(custom("trafficlight", "Светофор", "Traffic light", "знак дорожный светофор traffic light", .road, color: P.black) { r, c in
            c.setFill(); NSBezierPath(roundedRect: NSRect(x: r.minX + r.width * 0.3, y: r.minY + r.height * 0.04, width: r.width * 0.4, height: r.height * 0.92), xRadius: r.width * 0.1, yRadius: r.width * 0.1).fill()
            let cols = [P.red, P.yellow, P.green]
            for (i, col) in cols.enumerated() {
                col.setFill()
                let d = r.width * 0.24
                NSBezierPath(ovalIn: NSRect(x: r.midX - d / 2, y: r.minY + r.height * (0.70 - 0.27 * CGFloat(i)), width: d, height: d)).fill()
            }
        })

        // — Предупреждающие (ISO 7010, жёлтый треугольник) —
        func warn(_ id: String, _ name: String, _ en: String, _ words: String, _ content: MIconContent) {
            a.append(sign(id, name, en, words, .warn, .tri, fill: P.yellow, border: P.black, content, color: P.black))
        }
        warn("w_general", "Общая опасность", "General warning", "осторожно внимание warning caution", .text("!"))
        warn("w_electric", "Опасность поражения током", "Electric shock", "электричество напряжение electricity high voltage", .sym("bolt.fill"))
        warn("w_flame", "Пожароопасно", "Flammable", "огонь горючее flammable fire", .sym("flame.fill"))
        warn("w_acid", "Едкие вещества", "Corrosive", "кислота химия chemical acid", .sym("drop.fill"))
        warn("w_slip", "Скользкий пол", "Slippery floor", "осторожно мокрый пол wet floor slip", .sym("figure.walk"))
        warn("w_hot", "Горячая поверхность", "Hot surface", "ожог температура hot burn", .sym("thermometer"))
        warn("w_camera", "Ведётся видеонаблюдение", "CCTV in operation", "камера видео наблюдение camera surveillance", .sym("video.fill"))
        warn("w_pets", "Осторожно, животные", "Beware of animals", "собака животные dog animal", .sym("pawprint.fill"))
        warn("w_water", "Осторожно, вода", "Water hazard", "вода water", .sym("water.waves"))
        warn("w_cold", "Низкая температура", "Low temperature", "холод мороз cold ice", .sym("snowflake"))

        // — Запрещающие (белое поле, красная кайма и перечёркивание) —
        func ban(_ id: String, _ name: String, _ en: String, _ words: String, _ s: String) {
            a.append(ring(id, name, en, words, .ban, .circle, .sym(s), slash: true))
        }
        a.append(ring("b_smoke", "Курение запрещено", "No smoking", "не курить сигарета smoking cigarette", .ban, .circle, .draw({ r, c in
            P.black.setFill()
            let body = NSRect(x: r.minX + r.width * 0.05, y: r.midY - r.height * 0.09, width: r.width * 0.72, height: r.height * 0.18)
            NSBezierPath(roundedRect: body, xRadius: 2, yRadius: 2).fill()
            P.orange.setFill(); NSBezierPath(rect: NSRect(x: body.maxX - r.width * 0.2, y: body.minY, width: r.width * 0.2, height: body.height)).fill()
            P.black.setFill(); NSBezierPath(rect: NSRect(x: body.maxX + r.width * 0.06, y: body.minY, width: r.width * 0.1, height: body.height)).fill()
        }), slash: true))
        ban("b_fire", "Открытый огонь запрещён", "No open flame", "огонь зажигалка спички fire flame", "flame.fill")
        ban("b_photo", "Фотографировать запрещено", "No photography", "камера фото camera photo", "camera.fill")
        ban("b_phone", "Пользоваться телефоном запрещено", "No mobile phones", "мобильный телефон phone", "iphone")
        ban("b_enter", "Проход запрещён", "No entry for pedestrians", "пешеход проход pedestrian", "figure.walk")
        ban("b_touch", "Не трогать", "Do not touch", "руками hand touch", "hand.raised.fill")
        ban("b_pets", "С животными нельзя", "No animals", "собака pets dogs", "pawprint.fill")
        ban("b_water", "Не тушить водой", "Do not extinguish with water", "вода water", "drop.fill")
        ban("b_drink", "Пить запрещено", "No drinking", "вода питьё drink", "cup.and.saucer.fill")
        ban("b_food", "Еда запрещена", "No food", "кушать есть food eat", "fork.knife")
        ban("b_sound", "Не шуметь", "Silence", "тишина шум quiet noise", "speaker.wave.2.fill")
        ban("b_video", "Видеосъёмка запрещена", "No filming", "видео съёмка video filming", "video.fill")

        // — Предписывающие (синий круг) —
        func must(_ id: String, _ name: String, _ en: String, _ words: String, _ s: String) {
            a.append(sign(id, name, en, words, .must, .circle, fill: P.blue, .sym(s)))
        }
        must("m_eyes", "Защищайте глаза", "Wear eye protection", "очки защита eyes goggles", "eye.fill")
        must("m_ears", "Защищайте слух", "Wear ear protection", "наушники шум ears", "ear.fill")
        must("m_hands", "Мойте руки", "Wash your hands", "гигиена hands wash", "hands.sparkles.fill")
        must("m_read", "Прочтите инструкцию", "Read the instructions", "инструкция manual read", "book.fill")
        must("m_walk", "Обязательный проход", "Pedestrians only", "пешеход walk", "figure.walk")
        must("m_lock", "Закройте дверь", "Keep door closed", "замок lock", "lock.fill")
        must("m_tools", "Используйте инструмент", "Use tools", "инструмент tool", "wrench.fill")
        must("m_mask", "Наденьте маску", "Wear a mask", "маска mask", "facemask.fill")

        // — Эвакуация и помощь (зелёный квадрат) —
        func safe(_ id: String, _ name: String, _ en: String, _ words: String, _ s: String) {
            a.append(sign(id, name, en, words, .safe, .square, fill: P.green, .sym(s)))
        }
        safe("s_exit", "Выход", "Exit", "эвакуация выход evacuation exit door", "rectangle.portrait.and.arrow.right")
        safe("s_run", "Эвакуационный выход", "Emergency exit", "бегущий человек выход emergency", "figure.walk")
        safe("s_aid", "Аптечка первой помощи", "First aid kit", "аптечка first aid", "cross.case.fill")
        safe("s_cross", "Пункт медицинской помощи", "Medical help", "медпункт врач first aid cross", "cross.fill")
        safe("s_meet", "Место сбора", "Assembly point", "сбор эвакуация assembly meeting", "person.3.fill")
        safe("s_phone", "Телефон экстренной связи", "Emergency phone", "звонок связь emergency phone", "phone.fill")
        safe("s_shower", "Аварийный душ", "Emergency shower", "душ вода shower", "drop.fill")
        safe("s_eyewash", "Промывание глаз", "Eye wash", "глаза eye wash", "eye.fill")
        safe("s_aed", "Дефибриллятор", "Defibrillator", "сердце сердечный aed heart", "bolt.heart.fill")
        safe("s_arrow", "Направление к выходу", "Exit direction", "стрелка arrow", "arrow.right")

        // — Пожарная безопасность (красный квадрат) —
        a.append(sign("f_ext", "Огнетушитель", "Fire extinguisher", "тушение пожар fire extinguisher", .fire, .square, fill: P.red, .draw({ r, c in
            c.setFill()
            NSBezierPath(roundedRect: NSRect(x: r.minX + r.width * 0.2, y: r.minY, width: r.width * 0.5, height: r.height * 0.72), xRadius: r.width * 0.12, yRadius: r.width * 0.12).fill()
            NSBezierPath(rect: NSRect(x: r.minX + r.width * 0.34, y: r.minY + r.height * 0.7, width: r.width * 0.22, height: r.height * 0.12)).fill()
            NSBezierPath(rect: NSRect(x: r.minX + r.width * 0.34, y: r.minY + r.height * 0.8, width: r.width * 0.5, height: r.height * 0.1)).fill()
            let h = NSBezierPath(); h.lineWidth = r.width * 0.07; h.lineCapStyle = .round; c.setStroke()
            h.move(to: NSPoint(x: r.minX + r.width * 0.8, y: r.minY + r.height * 0.84)); h.curve(to: NSPoint(x: r.maxX, y: r.minY + r.height * 0.45), controlPoint1: NSPoint(x: r.maxX, y: r.minY + r.height * 0.84), controlPoint2: NSPoint(x: r.maxX, y: r.minY + r.height * 0.6)); h.stroke()
        })))
        a.append(sign("f_hydrant", "Пожарный кран", "Fire hose reel", "кран гидрант hose hydrant", .fire, .square, fill: P.red, .sym("drop.fill")))
        a.append(sign("f_phone", "Пожарный телефон", "Fire alarm phone", "телефон phone", .fire, .square, fill: P.red, .sym("phone.fill")))
        a.append(sign("f_bell", "Пожарная сигнализация", "Fire alarm", "звонок оповещение alarm bell", .fire, .square, fill: P.red, .sym("bell.fill")))
        a.append(sign("f_ladder", "Пожарная лестница", "Fire ladder", "лестница ladder", .fire, .square, fill: P.red, .sym("figure.climbing")))
        a.append(sign("f_flame", "Пожар", "Fire", "огонь пламя fire flame", .fire, .square, fill: P.red, .sym("flame.fill")))
        a.append(custom("f_smoke", "Пожарный датчик дыма", "Smoke detector", "датчик дыма извещатель smoke detector alarm sensor", .fire, color: NSColor(hex: 0xECEFF1)) { r, c in
            let d = r.insetBy(dx: r.width * 0.06, dy: r.height * 0.06)
            c.setFill(); NSBezierPath(ovalIn: d).fill()
            NSColor(hex: 0x90A4AE).setStroke()
            for k in 1...3 {
                let rr = d.insetBy(dx: d.width * 0.14 * CGFloat(k), dy: d.height * 0.14 * CGFloat(k))
                let p = NSBezierPath(ovalIn: rr); p.lineWidth = d.width * 0.025; p.stroke()
            }
            NSColor(hex: 0x78909C).setStroke()
            let rim = NSBezierPath(ovalIn: d); rim.lineWidth = d.width * 0.03; rim.stroke()
            P.red.setFill(); let l = d.width * 0.08
            NSBezierPath(ovalIn: NSRect(x: r.midX - l / 2, y: r.midY - l / 2, width: l, height: l)).fill()
        })
        a.append(custom("f_heat", "Тепловой датчик", "Heat detector", "датчик температура heat detector", .fire, color: NSColor(hex: 0xECEFF1)) { r, c in
            let d = r.insetBy(dx: r.width * 0.06, dy: r.height * 0.06)
            c.setFill(); NSBezierPath(ovalIn: d).fill()
            NSColor(hex: 0x78909C).setStroke(); let rim = NSBezierPath(ovalIn: d); rim.lineWidth = d.width * 0.03; rim.stroke()
            P.orange.setFill(); let l = d.width * 0.3
            NSBezierPath(ovalIn: NSRect(x: r.midX - l / 2, y: r.midY - l / 2, width: l, height: l)).fill()
        })

        // — Медицина —
        a.append(custom("med_asclepius", "Змея Асклепия", "Rod of Asclepius", "медицина змея посох врач аптека snake medicine doctor staff", .med, color: P.blue) { r, c in
            c.setFill(); c.setStroke()
            let rod = NSBezierPath(roundedRect: NSRect(x: r.midX - r.width * 0.035, y: r.minY + r.height * 0.04, width: r.width * 0.07, height: r.height * 0.92), xRadius: r.width * 0.035, yRadius: r.width * 0.035)
            rod.fill()
            let s = NSBezierPath(); s.lineWidth = r.width * 0.075; s.lineCapStyle = .round; s.lineJoinStyle = .round
            let cx = r.midX, w = r.width * 0.2
            s.move(to: NSPoint(x: cx + w, y: r.minY + r.height * 0.18))
            s.curve(to: NSPoint(x: cx - w, y: r.minY + r.height * 0.34), controlPoint1: NSPoint(x: cx + w, y: r.minY + r.height * 0.26), controlPoint2: NSPoint(x: cx - w, y: r.minY + r.height * 0.26))
            s.curve(to: NSPoint(x: cx + w, y: r.minY + r.height * 0.5), controlPoint1: NSPoint(x: cx - w, y: r.minY + r.height * 0.42), controlPoint2: NSPoint(x: cx + w, y: r.minY + r.height * 0.42))
            s.curve(to: NSPoint(x: cx - w, y: r.minY + r.height * 0.66), controlPoint1: NSPoint(x: cx + w, y: r.minY + r.height * 0.58), controlPoint2: NSPoint(x: cx - w, y: r.minY + r.height * 0.58))
            s.curve(to: NSPoint(x: cx + w * 0.4, y: r.minY + r.height * 0.8), controlPoint1: NSPoint(x: cx - w, y: r.minY + r.height * 0.74), controlPoint2: NSPoint(x: cx - w * 0.2, y: r.minY + r.height * 0.8))
            s.stroke()
            let head = NSBezierPath(ovalIn: NSRect(x: cx + w * 0.2, y: r.minY + r.height * 0.77, width: r.width * 0.15, height: r.width * 0.11)); head.fill()
        })
        a.append(sign("med_pharmacy", "Аптека", "Pharmacy", "зелёный крест аптека pharmacy green cross", .med, .none, fill: P.green, .draw({ r, c in
            c.setFill(); let t = r.width * 0.34
            NSBezierPath(rect: NSRect(x: r.midX - t / 2, y: r.minY, width: t, height: r.height)).fill()
            NSBezierPath(rect: NSRect(x: r.minX, y: r.midY - t / 2, width: r.width, height: t)).fill() }), color: P.green))
        a.append(sym("med_heart", "Сердце", "Heart", "кардиология сердце love heart cardio", .med, "heart.fill", P.red))
        a.append(sym("med_ecg", "Кардиограмма", "ECG", "пульс ecg pulse", .med, "waveform.path.ecg", P.red))
        a.append(sym("med_pill", "Таблетки", "Pills", "лекарство pills medicine drug", .med, "pills.fill", NSColor(hex: 0xE53935)))
        a.append(sym("med_syringe", "Шприц", "Syringe", "прививка укол vaccine syringe", .med, "syringe.fill", P.sky))
        a.append(sym("med_steth", "Стетоскоп", "Stethoscope", "врач doctor stethoscope", .med, "stethoscope", P.blue))
        a.append(sym("med_thermo", "Термометр", "Thermometer", "температура thermometer fever", .med, "thermometer", P.red))
        a.append(sym("med_bandage", "Пластырь", "Bandage", "перевязка bandage plaster", .med, "bandage.fill", NSColor(hex: 0xFFB74D)))
        a.append(sym("med_case", "Аптечка", "First aid case", "аптечка first aid kit", .med, "cross.case.fill", P.green))
        a.append(sym("med_brain", "Мозг", "Brain", "неврология brain", .med, "brain.head.profile", NSColor(hex: 0xEC407A)))
        a.append(sym("med_lungs", "Лёгкие", "Lungs", "дыхание lungs", .med, "lungs.fill", NSColor(hex: 0xEF9A9A)))
        a.append(sym("med_mask", "Маска", "Face mask", "маска mask", .med, "facemask.fill", P.sky))

        // — Опасность —
        a.append(custom("h_radiation", "Радиация", "Radiation", "ионизирующее излучение radiation nuclear", .hazard, color: P.black) { r, c in
            let ct = NSPoint(x: r.midX, y: r.midY), R = r.width * 0.48
            c.setFill()
            for k in 0..<3 {
                let s = CGFloat(90 + k * 120) - 30
                let p = NSBezierPath(); p.move(to: ct)
                p.appendArc(withCenter: ct, radius: R, startAngle: s, endAngle: s + 60); p.close(); p.fill()
            }
            NSColor(hex: 0xFFC107).setFill()
            let ir = R * 0.28; NSBezierPath(ovalIn: NSRect(x: ct.x - ir, y: ct.y - ir, width: ir * 2, height: ir * 2)).fill()
            c.setFill(); let cr = R * 0.18; NSBezierPath(ovalIn: NSRect(x: ct.x - cr, y: ct.y - cr, width: cr * 2, height: cr * 2)).fill()
        })
        a.append(sign("h_toxic", "Токсично", "Toxic", "яд ядовито poison toxic", .hazard, .diamond, fill: P.orange, border: P.black, .text("!"), color: P.black))
        a.append(sign("h_explosive", "Взрывоопасно", "Explosive", "взрыв explosion", .hazard, .diamond, fill: P.orange, border: P.black, .sym("burst.fill"), color: P.black))
        a.append(sign("h_voltage", "Высокое напряжение", "High voltage", "электричество voltage", .hazard, .tri, fill: P.yellow, border: P.black, .sym("bolt.fill"), color: P.black))
        a.append(sign("h_stop", "Опасная зона", "Danger zone", "стоп stop hand", .hazard, .oct, fill: P.red, border: P.white, .sym("hand.raised.fill")))
        a.append(sign("h_noentry", "Посторонним вход воспрещён", "Authorized only", "закрыто private lock", .hazard, .circle, fill: P.red, .sym("lock.fill")))

        // — Символы в привычных цветах —
        a.append(sym("y_check", "Галочка", "Check mark", "готово ок да ok yes done check", .sign, "checkmark.circle.fill", P.green))
        a.append(sym("y_cross", "Крестик", "Cross", "нет отмена no cancel", .sign, "xmark.circle.fill", P.red))
        a.append(sym("y_info", "Информация", "Information", "инфо i info", .sign, "info.circle.fill", P.blue))
        a.append(sym("y_ask", "Вопрос", "Question", "вопрос help question", .sign, "questionmark.circle.fill", P.blue))
        a.append(sym("y_warn", "Внимание", "Attention", "предупреждение warning", .sign, "exclamationmark.triangle.fill", P.orange))
        a.append(sym("y_excl", "Восклицательный знак", "Exclamation", "важно important", .sign, "exclamationmark.circle.fill", P.red))
        a.append(sym("y_heart", "Сердце", "Heart", "любовь like love", .sign, "heart.fill", P.red))
        a.append(sym("y_star", "Звезда", "Star", "рейтинг favorite star rating", .sign, "star.fill", P.yellow))
        a.append(sym("y_like", "Нравится", "Like", "палец вверх thumbs up", .sign, "hand.thumbsup.fill", P.blue))
        a.append(sym("y_dislike", "Не нравится", "Dislike", "палец вниз thumbs down", .sign, "hand.thumbsdown.fill", P.grey))
        a.append(sym("y_bell", "Уведомление", "Notification", "колокольчик bell", .sign, "bell.fill", P.yellow))
        a.append(sym("y_pin", "Метка на карте", "Map pin", "место локация location pin", .sign, "mappin.circle.fill", P.red))
        a.append(sym("y_flag", "Флаг", "Flag", "флажок flag", .sign, "flag.fill", P.red))
        a.append(sym("y_gift", "Подарок", "Gift", "подарок праздник gift", .sign, "gift.fill", P.red))
        a.append(sym("y_trophy", "Кубок", "Trophy", "победа награда trophy award win", .sign, "trophy.fill", P.yellow))
        a.append(sym("y_crown", "Корона", "Crown", "король crown king", .sign, "crown.fill", P.yellow))
        a.append(sym("y_bolt", "Молния", "Lightning", "энергия bolt energy", .sign, "bolt.fill", P.yellow))
        a.append(sym("y_play", "Воспроизведение", "Play", "видео плей play video", .sign, "play.circle.fill", P.red))
        a.append(sym("y_music", "Музыка", "Music", "нота music note", .sign, "music.note", P.blue))
        a.append(sym("y_new", "Новое", "New", "новинка new sparkle", .sign, "sparkles", P.yellow))
        a.append(sym("y_hand", "Стоп-рука", "Stop hand", "стоп stop", .sign, "hand.raised.fill", P.red))
        a.append(sym("y_eye", "Глаз", "Eye", "смотреть eye view", .sign, "eye.fill", P.blue))
        a.append(sym("y_search", "Поиск", "Search", "лупа search magnifier", .sign, "magnifyingglass", P.blue))
        a.append(sym("y_link", "Ссылка", "Link", "ссылка link", .sign, "link", P.blue))
        a.append(sym("y_pin2", "Закрепить", "Pin", "кнопка pin", .sign, "pin.fill", P.red))

        // — Погода и природа —
        a.append(sym("e_sun", "Солнце", "Sun", "солнечно sun sunny", .weather, "sun.max.fill", P.yellow))
        a.append(sym("e_moon", "Луна", "Moon", "ночь moon night", .weather, "moon.fill", NSColor(hex: 0xFFE082)))
        a.append(sym("e_cloud", "Облако", "Cloud", "облачно cloud cloudy", .weather, "cloud.fill", P.grey))
        a.append(sym("e_rain", "Дождь", "Rain", "осадки rain", .weather, "cloud.rain.fill", P.blue))
        a.append(sym("e_snow", "Снег", "Snow", "снежинка зима snow winter", .weather, "snowflake", P.sky))
        a.append(sym("e_storm", "Гроза", "Thunderstorm", "молния гроза storm thunder", .weather, "cloud.bolt.fill", NSColor(hex: 0x5C6BC0)))
        a.append(sym("e_wind", "Ветер", "Wind", "ветер wind", .weather, "wind", P.grey))
        a.append(sym("e_umbrella", "Зонт", "Umbrella", "зонтик umbrella", .weather, "umbrella.fill", P.blue))
        a.append(sym("e_drop", "Капля", "Drop", "вода water drop", .weather, "drop.fill", P.sky))
        a.append(sym("e_flame", "Огонь", "Fire", "пламя flame fire", .weather, "flame.fill", P.orange))
        a.append(sym("e_leaf", "Лист", "Leaf", "эко природа eco leaf", .weather, "leaf.fill", P.green))
        a.append(sym("e_tree", "Дерево", "Tree", "лес tree forest", .weather, "tree.fill", P.green))
        a.append(sym("e_recycle", "Переработка", "Recycle", "мусор экология recycle", .weather, "arrow.3.trianglepath", P.green))
        a.append(sym("e_paw", "Лапа", "Paw", "животные pet paw", .weather, "pawprint.fill", NSColor(hex: 0x8D6E63)))

        // — Транспорт и места —
        a.append(sym("t_car", "Автомобиль", "Car", "машина car", .travel, "car.fill", P.blue))
        a.append(sym("t_bus", "Автобус", "Bus", "bus автобус", .travel, "bus.fill", P.orange))
        a.append(sym("t_tram", "Поезд", "Train", "поезд метро train subway", .travel, "tram.fill", P.red))
        a.append(sym("t_plane", "Самолёт", "Airplane", "авиа самолёт airplane flight", .travel, "airplane", P.sky))
        a.append(sym("t_ship", "Паром", "Ferry", "корабль ship ferry", .travel, "ferry.fill", P.blue))
        a.append(sym("t_bike", "Велосипед", "Bicycle", "велик bike", .travel, "bicycle", P.green))
        a.append(sym("t_fuel", "Заправка", "Fuel", "бензин gas fuel", .travel, "fuelpump.fill", P.red))
        a.append(sym("t_park", "Парковка", "Parking", "стоянка parking", .travel, "parkingsign", P.blue))
        a.append(sym("t_home", "Дом", "Home", "дом home house", .travel, "house.fill", P.orange))
        a.append(sym("t_building", "Здание", "Building", "офис building office", .travel, "building.2.fill", P.grey))
        a.append(sym("t_cart", "Корзина покупок", "Shopping cart", "магазин покупки shop cart", .travel, "cart.fill", P.green))
        a.append(sym("t_bed", "Гостиница", "Hotel", "отель ночлег bed hotel", .travel, "bed.double.fill", P.blue))
        a.append(sym("t_globe", "Земной шар", "Globe", "мир globe world", .travel, "globe", P.blue))
        a.append(sym("t_map", "Карта", "Map", "карта map", .travel, "map.fill", P.green))

        // — Связь и техника —
        a.append(sym("c_wifi", "Wi-Fi", "Wi-Fi", "интернет wifi", .tech, "wifi", P.blue))
        a.append(sym("c_phone", "Телефон", "Phone", "звонок phone call", .tech, "phone.fill", P.green))
        a.append(sym("c_mail", "Почта", "Mail", "письмо email mail", .tech, "envelope.fill", P.blue))
        a.append(sym("c_chat", "Сообщение", "Message", "чат message chat", .tech, "message.fill", P.green))
        a.append(sym("c_camera", "Камера", "Camera", "фото camera photo", .tech, "camera.fill", P.grey))
        a.append(sym("c_video", "Видеокамера", "Video camera", "видео video", .tech, "video.fill", P.red))
        a.append(sym("c_mic", "Микрофон", "Microphone", "звук запись mic", .tech, "mic.fill", P.red))
        a.append(sym("c_speaker", "Динамик", "Speaker", "звук speaker volume", .tech, "speaker.wave.2.fill", P.blue))
        a.append(sym("c_battery", "Батарея", "Battery", "заряд battery", .tech, "battery.100", P.green))
        a.append(sym("c_lock", "Замок", "Lock", "защита lock secure", .tech, "lock.fill", P.grey))
        a.append(sym("c_key", "Ключ", "Key", "ключ key", .tech, "key.fill", P.yellow))
        a.append(sym("c_gear", "Настройки", "Settings", "шестерёнка gear settings", .tech, "gearshape.fill", P.grey))
        a.append(sym("c_tools", "Инструменты", "Tools", "ремонт tools hammer", .tech, "hammer.fill", P.grey))
        a.append(sym("c_trash", "Корзина", "Trash", "удалить trash delete", .tech, "trash.fill", P.red))
        a.append(sym("c_clock", "Часы", "Clock", "время clock time", .tech, "clock.fill", P.blue))
        a.append(sym("c_cloud", "Загрузка", "Download", "скачать download", .tech, "arrow.down.circle.fill", P.blue))

        // — Люди и быт —
        a.append(sym("l_person", "Человек", "Person", "человек person user", .life, "person.fill", P.blue))
        a.append(sym("l_people", "Люди", "People", "группа team people", .life, "person.2.fill", P.blue))
        a.append(sym("l_walk", "Пешеход", "Pedestrian", "ходьба walk", .life, "figure.walk", P.green))
        a.append(sym("l_edu", "Образование", "Education", "учёба выпускник graduation education", .life, "graduationcap.fill", P.blue))
        a.append(sym("l_book", "Книга", "Book", "книга book read", .life, "book.fill", P.orange))
        a.append(sym("l_food", "Еда", "Food", "кафе еда fork knife food", .life, "fork.knife", P.orange))
        a.append(sym("l_coffee", "Кофе", "Coffee", "чай кофе coffee tea cup", .life, "cup.and.saucer.fill", NSColor(hex: 0x795548)))
        a.append(sym("l_wine", "Напиток", "Drink", "вино бар drink wine", .life, "wineglass.fill", P.red))
        a.append(sym("l_pencil", "Карандаш", "Pencil", "писать edit pencil", .life, "pencil", P.yellow))
        a.append(sym("l_clip", "Скрепка", "Paperclip", "вложение paperclip attach", .life, "paperclip", P.grey))
        a.append(sym("l_film", "Кино", "Film", "кино film movie", .life, "film", P.grey))
        a.append(sym("l_dollar", "Деньги", "Money", "доллар деньги dollar money", .life, "dollarsign.circle.fill", P.green))
                // — Дом и коммунальные службы —
        a.append(sym("d_bulb", "Лампочка", "Light bulb", "свет электричество идея lamp bulb idea", .home, "lightbulb.fill", P.yellow))
        a.append(sym("d_plug", "Розетка", "Power plug", "электричество вилка plug socket", .home, "powerplug.fill", P.grey))
        a.append(sym("d_tap", "Водопроводный кран", "Water tap", "вода кран tap faucet water", .home, "spigot.fill", P.blue))
        a.append(sym("d_lift", "Лифт", "Elevator", "лифт elevator lift", .home, "arrow.up.arrow.down.square.fill", P.grey))
        a.append(sym("d_stairs", "Лестница", "Stairs", "ступени stairs", .home, "figure.stairs", P.grey))
        a.append(sym("d_bin", "Мусор", "Rubbish", "мусорное ведро мусор trash garbage bin", .home, "trash.fill", P.green))
        a.append(sym("d_cctv", "Камера наблюдения", "CCTV camera", "видеонаблюдение охрана cctv security camera", .home, "web.camera.fill", P.grey))
        a.append(sym("d_ac", "Кондиционер", "Air conditioner", "климат охлаждение ac air conditioner", .home, "air.conditioner.horizontal.fill", P.sky))
        a.append(sym("d_heat", "Отопление", "Heating", "батарея тепло heating radiator", .home, "heater.vertical.fill", P.orange))
        a.append(sym("d_fan", "Вентиляция", "Ventilation", "вентилятор fan ventilation", .home, "fan.fill", P.sky))
        a.append(sym("d_washer", "Стиральная машина", "Washing machine", "стирка washer laundry", .home, "washer.fill", P.blue))
        a.append(sym("d_door", "Дверь", "Door", "вход door", .home, "door.left.hand.closed", NSColor(hex: 0x8D6E63)))

        // — Офис и финансы —
        a.append(sym("o_case", "Портфель", "Briefcase", "работа бизнес briefcase work business", .office, "briefcase.fill", NSColor(hex: 0x8D6E63)))
        a.append(sym("o_doc", "Документ", "Document", "файл бумага document file", .office, "doc.text.fill", P.blue))
        a.append(sym("o_cal", "Календарь", "Calendar", "дата calendar date", .office, "calendar", P.red))
        a.append(sym("o_bank", "Банк", "Bank", "банк финансы bank finance", .office, "building.columns.fill", P.blue))
        a.append(sym("o_chart", "График роста", "Growth chart", "статистика рост chart graph growth", .office, "chart.line.uptrend.xyaxis", P.green))
        a.append(sym("o_bars", "Диаграмма", "Bar chart", "аналитика chart bars analytics", .office, "chart.bar.fill", P.blue))
        a.append(sym("o_calc", "Калькулятор", "Calculator", "счёт calculator", .office, "plus.forwardslash.minus", P.grey))
        a.append(sym("o_print", "Печать", "Printer", "принтер print printer", .office, "printer.fill", P.grey))
        a.append(sym("o_sign", "Подпись", "Signature", "договор signature sign", .office, "signature", P.blue))
        a.append(sym("o_card", "Оплата картой", "Card payment", "банковская карта pay credit card", .office, "creditcard.fill", P.blue))
        a.append(sym("o_box", "Доставка", "Delivery", "посылка груз delivery parcel box", .office, "shippingbox.fill", NSColor(hex: 0xA1887F)))
        a.append(sym("o_truck", "Грузовик", "Truck", "доставка перевозка truck delivery", .office, "box.truck.fill", P.orange))
        a.append(sym("o_stamp", "Печать документа", "Stamp", "штамп stamp seal", .office, "seal.fill", P.red))

        // — Ещё: связь, путешествия, спорт, люди, безопасность —
        a.append(sym("c_phones", "Наушники", "Headphones", "музыка headphones audio", .tech, "headphones", P.grey))
        a.append(sym("c_pc", "Компьютер", "Computer", "пк компьютер computer desktop", .tech, "desktopcomputer", P.grey))
        a.append(sym("c_laptop", "Ноутбук", "Laptop", "ноут laptop", .tech, "laptopcomputer", P.grey))
        a.append(sign("c_bt", "Bluetooth", "Bluetooth", "блютуз беспроводная bluetooth wireless", .tech, .circle, fill: P.blue, .draw({ r, c in
            c.setStroke(); let p = NSBezierPath(); p.lineWidth = r.width * 0.09; p.lineCapStyle = .round; p.lineJoinStyle = .round
            func pt(_ x: CGFloat, _ y: CGFloat) -> NSPoint { NSPoint(x: r.minX + r.width * x, y: r.minY + r.height * y) }
            p.move(to: pt(0.12, 0.7)); p.line(to: pt(0.88, 0.3)); p.line(to: pt(0.5, 0.02)); p.line(to: pt(0.5, 0.98)); p.line(to: pt(0.88, 0.7)); p.line(to: pt(0.12, 0.3)); p.stroke() })))
        a.append(sym("t_case", "Чемодан", "Suitcase", "поездка путешествие багаж suitcase luggage travel", .travel, "suitcase.fill", NSColor(hex: 0x8D6E63)))
        a.append(sym("l_game", "Геймпад", "Gamepad", "игра game controller", .life, "gamecontroller.fill", P.blue))
        a.append(sym("l_run", "Спорт", "Sport", "бег фитнес running sport fitness", .life, "figure.run", P.orange))
        a.append(sym("l_ball", "Футбол", "Football", "мяч soccer ball football", .life, "soccerball", P.grey))
        a.append(sym("l_family", "Семья", "Family", "родители дети family parents kids", .life, "figure.2.and.child.holdinghands", P.blue))
        a.append(sign("l_wc", "Туалет", "Toilet", "wc уборная restroom toilet", .life, .square, fill: P.blue, .sym("figure.stand.dress.line.vertical.figure.stand")))
        a.append(sign("l_access", "Доступная среда", "Accessibility", "инвалид коляска wheelchair accessible disabled", .life, .square, fill: P.blue, .sym("figure.roll")))
        a.append(sym("m_life", "Спасательный круг", "Life ring", "утопающий вода спасение lifebuoy life ring rescue", .safe, "lifepreserver.fill", P.red))
        a.append(sign("w_gas", "Горючий газ", "Flammable gas", "газ gas flammable", .warn, .tri, fill: P.yellow, border: P.black, .sym("flame.fill"), color: P.black))
        a.append(sym("f_beacon", "Сирена", "Siren", "сигнал тревога сирена siren beacon alarm", .fire, "light.beacon.max.fill", P.red))
        a.append(sym("f_smokecloud", "Дым", "Smoke", "задымление smoke", .fire, "smoke.fill", P.grey))
        a.append(custom("med_tooth", "Зуб", "Tooth", "стоматология дантист зубы dentist tooth dental", .med, color: NSColor(hex: 0xECEFF1)) { r, c in
            func pt(_ x: CGFloat, _ y: CGFloat) -> NSPoint { NSPoint(x: r.minX + r.width * x, y: r.minY + r.height * y) }
            let p = NSBezierPath()
            p.move(to: pt(0.5, 0.8))
            p.curve(to: pt(0.2, 0.9), controlPoint1: pt(0.42, 0.95), controlPoint2: pt(0.3, 0.98))
            p.curve(to: pt(0.12, 0.55), controlPoint1: pt(0.04, 0.84), controlPoint2: pt(0.02, 0.66))
            p.curve(to: pt(0.3, 0.3), controlPoint1: pt(0.2, 0.45), controlPoint2: pt(0.28, 0.4))
            p.curve(to: pt(0.34, 0.04), controlPoint1: pt(0.32, 0.2), controlPoint2: pt(0.28, 0.04))
            p.curve(to: pt(0.5, 0.2), controlPoint1: pt(0.42, 0.04), controlPoint2: pt(0.46, 0.18))
            p.curve(to: pt(0.66, 0.04), controlPoint1: pt(0.54, 0.18), controlPoint2: pt(0.58, 0.04))
            p.curve(to: pt(0.7, 0.3), controlPoint1: pt(0.72, 0.04), controlPoint2: pt(0.68, 0.2))
            p.curve(to: pt(0.88, 0.55), controlPoint1: pt(0.72, 0.4), controlPoint2: pt(0.8, 0.45))
            p.curve(to: pt(0.8, 0.9), controlPoint1: pt(0.98, 0.66), controlPoint2: pt(0.96, 0.84))
            p.curve(to: pt(0.5, 0.8), controlPoint1: pt(0.7, 0.98), controlPoint2: pt(0.58, 0.95))
            p.close()
            c.setFill(); p.fill()
            NSColor(hex: 0x90A4AE).setStroke(); p.lineWidth = r.width * 0.035; p.lineJoinStyle = .round; p.stroke()
        })
        a.append(custom("med_hygieia", "Чаша со змеёй", "Bowl of Hygieia", "аптека чаша змея pharmacy bowl snake hygieia", .med, color: P.green) { r, c in
            func pt(_ x: CGFloat, _ y: CGFloat) -> NSPoint { NSPoint(x: r.minX + r.width * x, y: r.minY + r.height * y) }
            c.setFill(); c.setStroke()
            let bowl = NSBezierPath()
            bowl.move(to: pt(0.12, 0.42)); bowl.line(to: pt(0.88, 0.42))
            bowl.curve(to: pt(0.5, 0.12), controlPoint1: pt(0.88, 0.2), controlPoint2: pt(0.7, 0.12))
            bowl.curve(to: pt(0.12, 0.42), controlPoint1: pt(0.3, 0.12), controlPoint2: pt(0.12, 0.2))
            bowl.close(); bowl.fill()
            NSBezierPath(rect: NSRect(x: r.minX + r.width * 0.44, y: r.minY, width: r.width * 0.12, height: r.height * 0.16)).fill()
            NSBezierPath(rect: NSRect(x: r.minX + r.width * 0.3, y: r.minY, width: r.width * 0.4, height: r.height * 0.05)).fill()
            let s = NSBezierPath(); s.lineWidth = r.width * 0.09; s.lineCapStyle = .round
            s.move(to: pt(0.3, 0.46)); s.curve(to: pt(0.5, 0.9), controlPoint1: pt(0.05, 0.7), controlPoint2: pt(0.3, 0.98))
            s.curve(to: pt(0.7, 0.62), controlPoint1: pt(0.66, 0.84), controlPoint2: pt(0.78, 0.72)); s.stroke()
        })

        return a
    }()

    static let byID: [String: MIcon] = Dictionary(uniqueKeysWithValues: all.map { ($0.id, $0) })
}

// MARK: - Рисование

enum MIconRender {
    private static var cache: [String: NSImage] = [:]
    private static let lock = NSLock()

    /// Значок, закрашенный в цвет; nil — такого символа нет в этой версии macOS
    static func glyph(_ name: String, color: NSColor, in box: NSRect) -> NSImage? {
        guard let base = NSImage(systemSymbolName: name, accessibilityDescription: nil) else { return nil }
        let cfg = NSImage.SymbolConfiguration(pointSize: 200, weight: .bold)
        let sym = base.withSymbolConfiguration(cfg) ?? base
        let sz = sym.size
        guard sz.width > 0, sz.height > 0 else { return nil }
        let k = min(box.width / sz.width, box.height / sz.height)
        let out = NSSize(width: sz.width * k, height: sz.height * k)
        return NSImage(size: out, flipped: false) { r in
            sym.draw(in: r)
            color.set()
            r.fill(using: .sourceAtop)
            return true
        }
    }

    private static func poly(_ pts: [NSPoint], _ r: NSRect, scale: CGFloat = 1, about c: NSPoint) -> NSBezierPath {
        let p = NSBezierPath()
        for (i, q) in pts.enumerated() {
            let x = c.x + (q.x - c.x) * scale, y = c.y + (q.y - c.y) * scale
            let pt = NSPoint(x: r.minX + x * r.width, y: r.minY + y * r.height)
            if i == 0 { p.move(to: pt) } else { p.line(to: pt) }
        }
        p.close()
        return p
    }

    /// Контур знака в единичном квадрате: точки, центр тяжести, область внутри для рисунка (центр и размер)
    private static func outline(_ s: MIconShape) -> (pts: [NSPoint], c: NSPoint, content: NSRect)? {
        switch s {
        case .tri: return ([NSPoint(x: 0.5, y: 0.94), NSPoint(x: 0.04, y: 0.14), NSPoint(x: 0.96, y: 0.14)], NSPoint(x: 0.5, y: 0.41), NSRect(x: 0.31, y: 0.2, width: 0.38, height: 0.38))
        case .triDown: return ([NSPoint(x: 0.5, y: 0.06), NSPoint(x: 0.04, y: 0.86), NSPoint(x: 0.96, y: 0.86)], NSPoint(x: 0.5, y: 0.59), NSRect(x: 0.31, y: 0.42, width: 0.38, height: 0.38))
        case .diamond: return ([NSPoint(x: 0.5, y: 0.98), NSPoint(x: 0.98, y: 0.5), NSPoint(x: 0.5, y: 0.02), NSPoint(x: 0.02, y: 0.5)], NSPoint(x: 0.5, y: 0.5), NSRect(x: 0.3, y: 0.3, width: 0.4, height: 0.4))
        case .oct:
            var pts: [NSPoint] = []
            for k in 0..<8 { let a = (22.5 + Double(k) * 45) * .pi / 180; pts.append(NSPoint(x: 0.5 + 0.5 * cos(a), y: 0.5 + 0.5 * sin(a))) }
            return (pts, NSPoint(x: 0.5, y: 0.5), NSRect(x: 0.14, y: 0.14, width: 0.72, height: 0.72))
        default: return nil
        }
    }

    static func image(_ ic: MIcon, size: CGFloat, color colorIn: NSColor?) -> NSImage? {
        let color = colorIn
        let key = "\(ic.id)|\(Int(size))|\(color?.usingColorSpace(.sRGB)?.hexString ?? "-")"
        lock.lock(); if let c = cache[key] { lock.unlock(); return c }; lock.unlock()
        let fill = ic.main == .fill ? (color ?? ic.fill) : ic.fill
        let border = ic.main == .border ? (color ?? ic.border) : ic.border
        let cc = ic.main == .content ? (color ?? ic.contentColor) : ic.contentColor
        // рисование ленивое: нужного символа в этой версии macOS может не быть — проверяем до рисования
        if case .sym(let n) = ic.content, NSImage(systemSymbolName: n, accessibilityDescription: nil) == nil { return nil }
        let img = NSImage(size: NSSize(width: size, height: size), flipped: false) { rect in
            let S = rect.width
            // 1. фон знака
            var inner = NSRect(x: S * 0.14, y: S * 0.14, width: S * 0.72, height: S * 0.72)
            switch ic.shape {
            case .none:
                inner = rect.insetBy(dx: S * 0.06, dy: S * 0.06)
            case .circle:
                let o = rect.insetBy(dx: S * 0.03, dy: S * 0.03)
                (border ?? fill).setFill(); NSBezierPath(ovalIn: o).fill()
                if border != nil {
                    fill.setFill(); NSBezierPath(ovalIn: o.insetBy(dx: S * 0.1, dy: S * 0.1)).fill()
                    inner = o.insetBy(dx: S * 0.2, dy: S * 0.2)
                } else { inner = o.insetBy(dx: S * 0.17, dy: S * 0.17) }
            case .square:
                let o = rect.insetBy(dx: S * 0.03, dy: S * 0.03)
                let rad = S * 0.12
                if let b = border { b.setFill(); NSBezierPath(roundedRect: o, xRadius: rad, yRadius: rad).fill()
                    fill.setFill(); NSBezierPath(roundedRect: o.insetBy(dx: S * 0.06, dy: S * 0.06), xRadius: rad * 0.6, yRadius: rad * 0.6).fill()
                } else { fill.setFill(); NSBezierPath(roundedRect: o, xRadius: rad, yRadius: rad).fill() }
                inner = o.insetBy(dx: S * 0.17, dy: S * 0.17)
            default:
                if let ol = outline(ic.shape) {
                    let round: CGFloat = S * 0.02
                    let outer = poly(ol.pts, rect, about: ol.c)
                    (border ?? fill).setFill(); (border ?? fill).setStroke()
                    outer.lineJoinStyle = .round; outer.lineWidth = round; outer.fill(); outer.stroke()
                    if border != nil {
                        let sc: CGFloat = ic.shape == .oct ? 0.9 : 0.76
                        let inn = poly(ol.pts, rect, scale: sc, about: ol.c)
                        fill.setFill(); fill.setStroke(); inn.lineJoinStyle = .round; inn.lineWidth = round; inn.fill(); inn.stroke()
                    }
                    inner = NSRect(x: rect.minX + ol.content.minX * S, y: rect.minY + ol.content.minY * S, width: ol.content.width * S, height: ol.content.height * S)
                }
            }
            // 2. рисунок внутри
            switch ic.content {
            case .none: break
            case .sym(let n):
                if let g = glyph(n, color: cc, in: inner) {
                    g.draw(in: NSRect(x: inner.midX - g.size.width / 2, y: inner.midY - g.size.height / 2, width: g.size.width, height: g.size.height))
                }
            case .text(let t):
                let fs = inner.height * (t.count > 2 ? 0.62 : (t.count == 2 ? 0.95 : 1.15)) * (ic.shape == .oct ? 0.75 : 1)
                let st = NSMutableParagraphStyle(); st.alignment = .center
                let at: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: fs, weight: .heavy), .foregroundColor: cc, .paragraphStyle: st]
                let sz = (t as NSString).size(withAttributes: at)
                (t as NSString).draw(in: NSRect(x: inner.minX - S * 0.1, y: inner.midY - sz.height / 2, width: inner.width + S * 0.2, height: sz.height), withAttributes: at)
            case .bar:
                cc.setFill()
                NSBezierPath(roundedRect: NSRect(x: inner.minX - inner.width * 0.12, y: inner.midY - inner.height * 0.12, width: inner.width * 1.24, height: inner.height * 0.24), xRadius: 1, yRadius: 1).fill()
            case .draw(let f):
                f(ic.shape == .none ? rect.insetBy(dx: S * 0.08, dy: S * 0.08) : inner, ic.main == .content ? cc : cc)
            }
            // 3. перечёркивание запрещающих знаков
            if ic.slash {
                (border ?? fill).setStroke()
                let o = rect.insetBy(dx: S * 0.03, dy: S * 0.03)
                let p = NSBezierPath(); p.lineWidth = S * 0.1; p.lineCapStyle = .butt
                let m = o.width * 0.5, d = m * 0.7071 * 0.93
                p.move(to: NSPoint(x: o.midX - d, y: o.midY + d)); p.line(to: NSPoint(x: o.midX + d, y: o.midY - d)); p.stroke()
            }
            return true
        }
        lock.lock(); cache[key] = img; lock.unlock()
        return img
    }

}

private extension NSColor {
    var hexString: String {
        let c = usingColorSpace(.sRGB) ?? self
        return String(format: "%02X%02X%02X", Int((c.redComponent * 255).rounded()), Int((c.greenComponent * 255).rounded()), Int((c.blueComponent * 255).rounded()))
    }
}

