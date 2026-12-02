// «Монтаж»: библиотека художественных титров.
// Шаблон — это готовый набор обычных свойств титра (шрифт, цвет, размер, место, контур, плашка, ключевые кадры, появление и затухание).
// Из окна библиотеки шаблон перетаскивается на монтажный стол и становится обычными титрами, которые можно править как любые другие.

import Foundation
import AppKit
import SwiftUI

// MARK: - Данные шаблонов

enum MTitleCategory: String, CaseIterable, Identifiable {
    case cinema, modern, elegant, retro, art, broadcast, advanced, typo, atmos, design
    case lowerClassic, lowerCreative, ticker, info, social, motionBars, plates, mine
    var id: String { rawValue }
    var title: String {
        switch self {
        case .cinema: return T("Кинематографические")
        case .modern: return T("Современная графика")
        case .elegant: return T("Элегантные")
        case .retro: return T("Ретро и винтаж")
        case .art: return T("Художественные")
        case .broadcast: return T("Эфир и соцсети")
        case .advanced: return T("Продвинутое кино")
        case .typo: return T("Необычная типографика")
        case .atmos: return T("Атмосфера")
        case .design: return T("Дизайн и движение")
        case .lowerClassic: return T("Нижние подписи")
        case .lowerCreative: return T("Креативные подписи")
        case .ticker: return T("Бегущие строки")
        case .info: return T("Информационные плашки")
        case .social: return T("Для блогеров")
        case .motionBars: return T("Плашки с движением")
        case .plates: return T("Графические вставки")
        case .mine: return T("Мои титры")
        }
    }
}

/// Бесконечное движение текста: бегущая строка (dir −1 — влево, +1 — вправо; speed — во сколько раз быстрее обычной) и вертикальная прокрутка титров снизу вверх
enum MTitleScroll {
    case ticker(dir: Int, speed: Double)
    case credits
    case crawl                   // наклонная уходящая вдаль строка (перспектива); движение считает рендер
}

enum MTitleAnim { case none, zoomSlow, rise, slide, slideR, pop, pulse, glitch, swing, wobble, recede, elastic, sway, orbit, fly }

/// Один текстовый слой шаблона (заголовок или подзаголовок)
struct MTitleLayer {
    var text: String
    var fonts: [String]          // семейства по порядку предпочтения: берётся первое, которое есть на этом Mac
    var size: Double
    var color: String
    var fx: Double
    var fy: Double
    var bold: Bool
    var italic: Bool
    var align: Int
    var shadow: Bool
    var outline: Double          // толщина контура в долях размера текста (0 — без контура)
    var oc: String               // цвет контура
    var box: String?             // цвет плашки под текстом (например 0xC8102E@0.9)
    var angle: Double            // поворот текста, градусы по часовой стрелке (0 — без поворота)
}

func mtl(_ text: String, _ fonts: [String], _ size: Double, _ color: String = "white", bold: Bool = false, italic: Bool = false,
         fx: Double = 0.5, fy: Double = 0.5, align: Int = 1, shadow: Bool = true,
         outline: Double = 0, oc: String = "black", box: String? = nil, angle: Double = 0) -> MTitleLayer {
    MTitleLayer(text: text, fonts: fonts, size: size, color: color, fx: fx, fy: fy, bold: bold, italic: italic,
                align: align, shadow: shadow, outline: outline, oc: oc, box: box, angle: angle)
}

struct MTitleTemplate: Identifiable {
    let id: String
    let cat: MTitleCategory
    let name: String
    let blurb: String
    let main: MTitleLayer
    let sub: MTitleLayer?
    let subDelay: Double
    let dur: Double
    let fadeIn: Double
    let fadeOut: Double
    let anim: MTitleAnim
    let subAnim: MTitleAnim
    let scroll: MTitleScroll?
    let bg: [String]
    var extra: MTitleLayer? = nil      // третий текстовый слой (например, дата справа на подложке)
    var plate: MTitlePlate? = nil      // графическая подложка под текстом

    var mainKeys: [MKey]? { mtKeys(anim, dur: dur, fx: main.fx, fy: main.fy, size: main.size) }
    var subKeys: [MKey]? { sub.flatMap { mtKeys(subAnim, dur: max(0.5, dur - subDelay), fx: $0.fx, fy: $0.fy, size: $0.size) } }

    /// Клипы титра без места на столе: у каждого start — задержка от начала шаблона
    func makeClips(text: String?, sub subText: String?, frame: CGSize) -> [MClip] {
        func build(_ l: MTitleLayer, _ txt: String, delay: Double, keys: [MKey]?, fi: Double, linear: Bool = false) -> MClip {
            var c = MClip(kind: .title, track: 0)
            c.name = name
            c.text = txt
            c.start = delay
            c.outPoint = max(0.5, dur - delay)
            c.fadeIn = fi
            c.fadeOut = fadeOut
            c.fontName = MTitleFonts.resolve(l.fonts)
            c.bold = l.bold ? true : nil
            c.italic = l.italic ? true : nil
            c.textColor = l.color
            c.textSize = l.size
            c.tx = l.fx
            c.ty = l.fy
            let col = l.fx < 0.34 ? 0 : (l.fx > 0.66 ? 2 : 1)
            let row = l.fy < 0.34 ? 0 : (l.fy > 0.66 ? 2 : 1)
            c.textPos = row * 3 + col
            c.textAlign = l.align == 0 ? nil : l.align
            c.shadow = l.shadow ? nil : false
            if l.outline > 0 { c.outline = l.outline; c.outlineColor = l.oc }
            c.boxColor = l.box
            if let k = keys, !k.isEmpty { c.keys = k; c.keyEase = true; c.linearKeys = linear ? true : nil }
            c.angle = l.angle == 0 ? nil : l.angle
            return c
        }
        let mainText = mtExpand(text ?? T(main.text))
        var out: [MClip]
        if let sc = scroll, let plan = mtScrollPlan(sc, layer: main, text: mainText, frame: frame, dur: dur, margin: 24) {
            out = [build(main, plan.text, delay: 0, keys: plan.keys, fi: fadeIn, linear: true)]
            if case .crawl = sc { out[0].crawl = true }
        } else {
            out = [build(main, mainText, delay: 0, keys: mainKeys, fi: fadeIn)]
        }
        if let s = sub {
            // пустой текст подзаголовка в шаблоне — повтор заголовка (например, «отражение»)
            out.append(build(s, mtExpand(subText ?? (s.text.isEmpty ? mainText : T(s.text))), delay: subDelay, keys: subKeys, fi: max(0.4, fadeIn * 0.8)))
        }
        if let e = extra {
            out.append(build(e, mtExpand(T(e.text)), delay: subDelay, keys: nil, fi: max(0.4, fadeIn * 0.8)))
        }
        if let p = plate {
            // подложка идёт последней: ей достаётся самая нижняя из занятых дорожек, текст ложится сверху
            var c = MClip(kind: .title, track: 0)
            c.name = name
            c.text = " "
            c.start = 0
            c.outPoint = dur
            c.fadeIn = fadeIn
            c.fadeOut = fadeOut
            c.plate = p.style.rawValue
            c.plateW = p.w; c.plateH = p.h
            c.tx = p.cx; c.ty = p.cy
            out.append(c)
        }
        return out
    }
}

/// Шрифты шаблонов: берётся первое семейство из списка, которое можно отдать ffmpeg
enum MTitleFonts {
    static let available: Set<String> = Set(MFonts.families)
    static func resolve(_ list: [String]) -> String? { list.first { available.contains($0) } }
    static func nsFont(_ list: [String], bold: Bool, italic: Bool, px: CGFloat) -> NSFont {
        var tr: NSFontTraitMask = []
        if bold { tr.insert(.boldFontMask) }
        if italic { tr.insert(.italicFontMask) }
        let fam = resolve(list) ?? "Arial"
        return NSFontManager.shared.font(withFamily: fam, traits: tr, weight: 5, size: px) ?? NSFont.systemFont(ofSize: px)
    }
}

/// Ключевые кадры для готовых движений (время — от начала клипа, место — доли свободного места кадра)
func mtKeys(_ a: MTitleAnim, dur d: Double, fx: Double, fy: Double, size: Double) -> [MKey]? {
    func cl(_ v: Double) -> Double { min(1, max(0, v)) }
    func sz(_ v: Double) -> Double { min(0.25, max(0.03, v)) }
    func k(_ t: Double, _ x: Double, _ y: Double, _ s: Double? = nil, _ ang: Double? = nil) -> MKey {
        var key = MKey(t: min(max(0, t), d), x: cl(x), y: cl(y))
        if let s = s { key.tsize = sz(s) }
        key.ang = ang
        return key
    }
    switch a {
    case .none:
        return nil
    case .zoomSlow:
        return [k(0, fx, fy, size * 0.94), k(d, fx, fy, size * 1.05)]
    case .rise:
        return [k(0, fx, fy + 0.07), k(min(1.4, d / 3), fx, fy), k(d, fx, fy)]
    case .slide:
        return [k(0, fx - 0.3, fy), k(0.5, fx + 0.015, fy), k(0.75, fx, fy), k(d, fx, fy)]
    case .pop:
        return [k(0, fx, fy, size * 1.5), k(0.45, fx, fy, size * 0.97), k(0.65, fx, fy, size), k(d, fx, fy, size)]
    case .pulse:
        var ks: [MKey] = []
        var t = 0.0
        var up = false
        while t < d - 0.1 {
            ks.append(k(t, fx, fy, size * (up ? 1.06 : 1)))
            up.toggle()
            t += 0.5
        }
        ks.append(k(d, fx, fy, size))
        return ks
    case .glitch:
        var ks: [MKey] = []
        for b in (d > 3 ? [0.0, 2.0] : [0.0]) {
            if b > 0 { ks.append(k(b - 0.1, fx, fy, nil, 0)) }
            ks.append(k(b, fx - 0.02, fy, nil, 2))
            ks.append(k(b + 0.07, fx + 0.03, fy - 0.01, nil, -2))
            ks.append(k(b + 0.14, fx - 0.015, fy + 0.01, nil, 1))
            ks.append(k(b + 0.22, fx + 0.01, fy, nil, -1))
            ks.append(k(b + 0.3, fx, fy, nil, 0))
        }
        ks.append(k(d, fx, fy, nil, 0))
        return ks
    case .slideR:
        return [k(0, fx + 0.3, fy), k(0.5, fx - 0.015, fy), k(0.75, fx, fy), k(d, fx, fy)]
    case .swing:
        return [k(0, fx, fy + 0.03, nil, -8), k(0.8, fx, fy, nil, 0), k(d, fx, fy, nil, 0)]
    case .recede:
        return [k(0, fx, fy, size * 1.5), k(d, fx, fy, size * 0.75)]
    case .elastic:
        return [k(0, fx, fy, size * 0.6), k(0.25, fx, fy, size * 1.25), k(0.45, fx, fy, size * 0.9),
                k(0.6, fx, fy, size * 1.08), k(0.75, fx, fy, size), k(d, fx, fy, size)]
    case .sway:
        var ks: [MKey] = []
        var t = 0.0
        var sgn = 1.0
        while t < d - 0.1 {
            ks.append(k(t, fx, fy + 0.012 * sgn, nil, 1.5 * sgn))
            sgn = -sgn
            t += 1.0
        }
        ks.append(k(d, fx, fy, nil, 0))
        return ks
    case .orbit:
        var ks: [MKey] = []
        var t = 0.0
        while t < d - 0.1 {
            let a = t / 2.5 * 2 * Double.pi
            ks.append(k(t, fx + 0.03 * cos(a), fy + 0.05 * sin(a)))
            t += 0.5
        }
        ks.append(k(d, fx + 0.03 * cos(d / 2.5 * 2 * Double.pi), fy + 0.05 * sin(d / 2.5 * 2 * Double.pi)))
        return ks
    case .fly:
        return [k(0, fx, fy, size * 2.3), k(0.5, fx, fy, size), k(d, fx, fy, size)]
    case .wobble:
        return [k(0, fx, fy, size * 1.1, -5), k(0.35, fx, fy, size, 4), k(0.7, fx, fy, size * 1.05, -3),
                k(1.05, fx, fy, size, 2), k(1.4, fx, fy, size, 0), k(d, fx, fy, size, 0)]
    }
}

/// Подстановки в тексте шаблона: {date} — сегодняшняя дата, {weekday} — день недели, {time} — время (на языке программы)
func mtExpand(_ s: String) -> String {
    guard s.contains("{") else { return s }
    let loc = Locale(identifier: Loc.english ? "en_US" : "ru_RU")
    func fmt(_ template: String) -> String {
        let d = DateFormatter()
        d.locale = loc
        d.setLocalizedDateFormatFromTemplate(template)
        return d.string(from: Date())
    }
    return s.replacingOccurrences(of: "{date}", with: fmt("dMMMMyyyy"))
        .replacingOccurrences(of: "{weekday}", with: fmt("EEEE").uppercased(with: loc))
        .replacingOccurrences(of: "{time}", with: fmt("HHmm"))
}

/// Бесконечное движение: текст повторяется столько раз, чтобы хватило на всё время титра, и едет с постоянной скоростью.
/// frame — размер кадра (в пикселях проекта или карточки), margin — отступ от краёв (в рисовании титров 24 px при кадре высотой 1080)
func mtScrollPlan(_ sc: MTitleScroll, layer: MTitleLayer, text: String, frame: CGSize, dur: Double, margin: Double) -> (text: String, keys: [MKey])? {
    let W = Double(frame.width), H = Double(frame.height)
    let px = CGFloat(max(8, (H * layer.size).rounded(.down)))
    let f = MTitleFonts.nsFont(layer.fonts, bold: layer.bold, italic: layer.italic, px: px)
    func width(_ s: String) -> Double { Double((s as NSString).size(withAttributes: [.font: f]).width) }
    switch sc {
    case .ticker(let dir, let speed):
        let unit = text.replacingOccurrences(of: "\n", with: " ") + "     •     "
        let dist = W * 0.12 * speed * dur                    // сколько пикселей пройдёт текст за время титра
        let k = min(300, max(2, Int(((W + dist + 2 * margin) / max(1, width(unit))).rounded(.up)) + 1))
        let full = String(repeating: unit, count: k)
        let den = width(full) + 2 * margin - W
        guard den > 1 else { return nil }
        let end = min(1, dist / den)                         // доля свободного места: 0 — текст у левого края, end — прошёл dist влево
        let a = MKey(t: 0, x: dir < 0 ? 0 : end, y: layer.fy)
        let b = MKey(t: dur, x: dir < 0 ? end : 0, y: layer.fy)
        return (full, [a, b])
    case .crawl:
        return (text, [])
    case .credits:
        let lines = text.components(separatedBy: "\n")
        let h = Double(f.ascender - f.descender + f.leading) * Double(lines.count)
        var den = H - h - 2 * margin
        if abs(den) < 1 { den = den < 0 ? -1 : 1 }
        let a = MKey(t: 0, x: layer.fx, y: (H - margin) / den)        // текст целиком под кадром
        let b = MKey(t: dur, x: layer.fx, y: (-h - margin) / den)     // и целиком над кадром
        return (text, [a, b])
    }
}

/// Цвет вида «0xRRGGBB», «0xRRGGBB@0.5» или имя (white, black…) для окна просмотра шаблонов
func mtTitleColor(_ s: String) -> Color {
    let parts = s.split(separator: "@", maxSplits: 1).map(String.init)
    guard let first = parts.first else { return .white }
    var c = mtNamedColor(first)
    if parts.count > 1, let a = Double(parts[1]) { c = c.opacity(a) }
    return c
}

/// Цвет для строки фильтра ffmpeg: только буквы, цифры, «@» и «.»; всё остальное — белый (проект можно открыть из чужого файла)
func mtSafeFFColor(_ s: String) -> String {
    let ok = !s.isEmpty && s.unicodeScalars.allSatisfy { CharacterSet.alphanumerics.contains($0) || $0 == "@" || $0 == "." }
    return ok ? s : "white"
}

// MARK: - 30 шаблонов

enum MTitleTemplates {
    private static let serif = ["Baskerville", "Didot", "Bodoni 72", "Georgia", "Times New Roman"]
    private static let sans = ["Helvetica Neue", "Avenir Next", "Arial"]
    private static let heavy = ["Impact", "Arial Black", "Helvetica Neue"]
    private static let script = ["Snell Roundhand", "Zapfino", "Brush Script MT", "Apple Chancery"]
    private static let mono = ["American Typewriter", "Courier New", "Menlo"]

    // раскладка текста на подложках: положение задаётся от левого или правого края и верха строки в долях кадра
    private static func pfy(_ top: Double, _ size: Double) -> Double {
        let mg = 24.0 / 1080
        return min(1, max(0, (top - mg) / max(0.05, 1 - 2 * mg - size * 1.25)))
    }
    private static func pfx(left: Double, size: Double, chars: Int) -> Double {
        let mg = 24.0 / 1920
        let tw = size * 0.5 * Double(chars) * 9.0 / 16
        return min(1, max(0, (left - mg) / max(0.05, 1 - 2 * mg - tw)))
    }
    private static func pfr(right: Double, size: Double, chars: Int) -> Double {
        pfx(left: right - size * 0.5 * Double(chars) * 9.0 / 16, size: size, chars: chars)
    }
    private static let marker = ["Marker Felt", "Chalkboard SE", "Bradley Hand", "Helvetica Neue"]
    private static let plateBG = ["0x66727C", "0x1E2429"]

    /// Подложка по центру с заголовком и подписью, рассчитанными на её высоту
    private static func plateT(_ id: String, _ name: String, _ blurb: String, _ style: MPlateStyle, cx: Double = 0.5, cy: Double = 0.5, w: Double, h: Double,
                               mainColor: String, subColor: String, fonts: [String], bold: Bool = true, italic: Bool = false) -> MTitleTemplate {
        let ms = min(0.075, h * 0.36), ss = ms * 0.5
        let top = cy - (ms * 1.25 + ss * 1.45) / 2
        return t(id, .plates, name, blurb,
                 mtl("ЗАГОЛОВОК", fonts, ms, mainColor, bold: bold, italic: italic, fx: 0.5, fy: pfy(top, ms), shadow: false),
                 sub: mtl("Подзаголовок", fonts, ss, subColor, italic: italic, fx: 0.5, fy: pfy(top + ms * 1.3, ss), shadow: false),
                 delay: 0.3, dur: 6, fi: 0.5, fo: 0.5, plate: MTitlePlate(style: style, cx: cx, cy: cy, w: w, h: h), bg: plateBG)
    }

    private static func t(_ id: String, _ cat: MTitleCategory, _ name: String, _ blurb: String, _ main: MTitleLayer,
                          sub: MTitleLayer? = nil, delay: Double = 0.5, dur: Double = 5, fi: Double = 0.8, fo: Double = 0.8,
                          anim: MTitleAnim = .none, subAnim: MTitleAnim = .none, scroll: MTitleScroll? = nil, extra: MTitleLayer? = nil, plate: MTitlePlate? = nil, bg: [String]) -> MTitleTemplate {
        var tp = MTitleTemplate(id: id, cat: cat, name: name, blurb: blurb, main: main, sub: sub, subDelay: delay,
                       dur: dur, fadeIn: fi, fadeOut: fo, anim: anim, subAnim: subAnim, scroll: scroll, bg: bg)
        tp.extra = extra; tp.plate = plate
        return tp
    }

    static let all: [MTitleTemplate] = [
        // 1. Кинематографические
        t("golden-age", .cinema, "GOLDEN AGE", "Золотая антиква, медленное проявление и неспешный наезд",
          mtl("НАЗВАНИЕ ФИЛЬМА", serif, 0.09, "0xE6C468", fy: 0.46),
          sub: mtl("Режиссёр: Имя Фамилия", serif, 0.032, "0xBFA45A", fy: 0.6), delay: 1.0, dur: 6, fi: 1.4, fo: 1.2, anim: .zoomSlow,
          bg: ["0x2A1D0A", "0x050403"]),
        t("blockbuster", .cinema, "BLOCKBUSTER", "Крупные стальные буквы и удар масштаба",
          mtl("НАЗВАНИЕ ФИЛЬМА", heavy, 0.13, "0xC9D1D9", bold: true, outline: 0.04, oc: "0x1B2733"),
          sub: mtl("Скоро в кино", sans, 0.04, "white", fy: 0.68), delay: 0.9, dur: 5, fi: 0.3, fo: 0.8, anim: .pop,
          bg: ["0x1B2A3A", "0x05080C"]),
        t("pure-cinema", .cinema, "PURE CINEMA", "Белый минимализм, мягкое растворение",
          mtl("Тишина", sans, 0.06), dur: 5, fi: 1.5, fo: 1.5,
          bg: ["0x151515", "0x000000"]),
        t("dark-matter", .cinema, "DARK MATTER", "Появление из темноты и медленный подъём",
          mtl("Ночной город", ["Optima", "Futura", "Helvetica Neue"], 0.085, "0xD0D0D0", fy: 0.5), dur: 6, fi: 2.0, fo: 1.5, anim: .rise,
          bg: ["0x14181F", "0x000000"]),
        t("festival", .cinema, "FESTIVAL", "Авторское кино: курсивная антиква и тонкая строка",
          mtl("Моя история", serif, 0.07, "0xF2EAD3", italic: true, fy: 0.46),
          sub: mtl("ОФИЦИАЛЬНАЯ ПРОГРАММА", sans, 0.026, "0xCFC7B0", fy: 0.58), delay: 0.8, dur: 5, fi: 1.0, fo: 1.0,
          bg: ["0x23201A", "0x070605"]),

        // 2. Современная графика
        t("kinetic", .modern, "KINETIC", "Заезд сбоку с лёгким «пружинением»",
          mtl("Заголовок", heavy, 0.12, bold: true, shadow: false),
          sub: mtl("Подзаголовок", sans, 0.04, "0xFF3B6B", bold: true, fy: 0.62), delay: 0.5, dur: 4, fi: 0.2, fo: 0.4, anim: .slide,
          bg: ["0x2B0D22", "0x0A0510"]),
        t("neon-pulse", .modern, "NEON PULSE", "Бирюзовые буквы с розовым контуром, пульсация",
          mtl("Ночная смена", ["Futura", "Avenir Next", "Helvetica Neue"], 0.1, "0x39FFE5", bold: true, shadow: false, outline: 0.05, oc: "0xFF2BD6"),
          dur: 4, fi: 0.4, fo: 0.5, anim: .pulse,
          bg: ["0x0B1030", "0x020208"]),
        t("glitch", .modern, "GLITCH", "Дёрганье и наклоны как при сбое картинки",
          mtl("СИГНАЛ ПОТЕРЯН", ["Courier New", "Menlo", "Arial"], 0.09, bold: true, shadow: false, outline: 0.04, oc: "0xFF0040"),
          dur: 4, fi: 0.05, fo: 0.3, anim: .glitch,
          bg: ["0x101418", "0x000000"]),
        t("swiss-grid", .modern, "SWISS GRID", "Строгий жирный шрифт слева, акцентная строка",
          mtl("Заголовок", sans, 0.09, bold: true, fx: 0.06, fy: 0.5, align: 0, shadow: false),
          sub: mtl("Подзаголовок", sans, 0.035, "0xFF4D2E", fx: 0.06, fy: 0.62, align: 0, shadow: false), delay: 0.4, dur: 4, fi: 0.3, fo: 0.4, anim: .slide,
          bg: ["0x202020", "0x0B0B0B"]),
        t("liquid-3d", .modern, "LIQUID 3D", "Сочные буквы с контуром, выплывают с покачиванием",
          mtl("Мечта", ["Avenir Next", "Trebuchet MS", "Helvetica Neue"], 0.13, "0x7AA2FF", bold: true, outline: 0.05, oc: "0xB06BFF"),
          dur: 4, fi: 0.4, fo: 0.5, anim: .swing,
          bg: ["0x1A1040", "0x05030F"]),

        // 3. Элегантные
        t("editorial", .elegant, "EDITORIAL", "Журнальная антиква слева и строчка рубрики",
          mtl("Заголовок", ["Didot", "Bodoni 72", "Georgia", "Times New Roman"], 0.1, "0xF5F5F0", fx: 0.07, fy: 0.45, align: 0),
          sub: mtl("Журнал · Выпуск 12", sans, 0.03, "0xD8D8D0", fx: 0.07, fy: 0.6, align: 0), delay: 0.6, dur: 5, fi: 1.0, fo: 1.0,
          bg: ["0x2C2A28", "0x0C0B0A"]),
        t("signature", .elegant, "SIGNATURE", "Рукописный шрифт, плавное проявление",
          mtl("Моя история", script, 0.12, italic: true), dur: 5, fi: 1.6, fo: 1.2,
          bg: ["0x2A1F2F", "0x08050A"]),
        t("luxury", .elegant, "LUXURY", "Золотые буквы и спокойный медленный наезд",
          mtl("РОСКОШЬ", ["Optima", "Copperplate", "Baskerville", "Georgia"], 0.065, "0xD4B26A", fy: 0.46),
          sub: mtl("КОЛЛЕКЦИЯ", sans, 0.025, "white", fy: 0.57), delay: 0.8, dur: 5, fi: 1.2, fo: 1.0, anim: .zoomSlow,
          bg: ["0x1D1710", "0x050403"]),
        t("dreamscape", .elegant, "DREAMSCAPE", "Нежный тон, мягкая тень и подъём снизу",
          mtl("Мечты сбываются", ["Avenir Next", "Helvetica Neue", "Arial"], 0.075, "0xFFE9F3"), dur: 6, fi: 2.0, fo: 1.5, anim: .rise,
          bg: ["0x4A3A5C", "0x1A1426"]),
        t("horizon", .elegant, "HORIZON", "Тонкая строка по центру, линия-подпись",
          mtl("Горизонт", sans, 0.055, "white", fy: 0.46),
          sub: mtl("—————", sans, 0.04, "0xCFCFCF", fy: 0.56), delay: 0.5, dur: 5, fi: 1.0, fo: 1.0,
          bg: ["0x16334A", "0x050B12"]),

        // 4. Ретро и винтаж
        t("seventies", .retro, "SEVENTIES", "Тёплые буквы 70-х с коричневым контуром",
          mtl("Лето 1975", ["Rockwell", "American Typewriter", "Georgia"], 0.11, "0xF2A33A", bold: true, outline: 0.04, oc: "0x7A2E1B"),
          dur: 5, fi: 0.8, fo: 0.8, anim: .rise,
          bg: ["0x4A2A12", "0x140A04"]),
        t("synthwave", .retro, "SYNTHWAVE", "Розовый курсив с голубым контуром, медленный наезд",
          mtl("Ночная трасса", ["Futura", "Avenir Next", "Helvetica Neue"], 0.1, "0xFF5AD1", bold: true, italic: true, shadow: false, outline: 0.04, oc: "0x3DE0FF"),
          dur: 5, fi: 0.8, fo: 0.8, anim: .zoomSlow,
          bg: ["0x2B0B4A", "0x0A0218"]),
        t("typewriter", .retro, "TYPEWRITER", "Машинописный текст на тёмной плашке",
          mtl("Дорогой друг,\nпишу тебе из тихого города.", mono, 0.05, "0xEDE6D3", fx: 0.1, fy: 0.5, align: 0, shadow: false, box: "0x000000@0.55"),
          dur: 5, fi: 0.6, fo: 0.6,
          bg: ["0x2A261E", "0x0A0907"]),
        t("noir", .retro, "NOIR", "Чёрно-белая классика, строгая антиква",
          mtl("ТЕНЬ И СВЕТ", ["Copperplate", "Didot", "Georgia"], 0.09, "white", fy: 0.46),
          sub: mtl("Фильм-нуар", serif, 0.035, "0xB8B8B8", italic: true, fy: 0.6), delay: 0.8, dur: 5, fi: 1.5, fo: 1.2,
          bg: ["0x2A2A2A", "0x000000"]),
        t("vhs-memory", .retro, "VHS MEMORY", "Подпись в углу, как на старой кассете",
          mtl("PLAY", ["Courier New", "Menlo", "Arial"], 0.06, "white", bold: true, fx: 0.05, fy: 0.07, align: 0, shadow: false, outline: 0.03, oc: "0x0000C8"),
          sub: mtl("SP  0:00:12", ["Courier New", "Menlo", "Arial"], 0.04, "white", fx: 0.05, fy: 0.15, align: 0, shadow: false, outline: 0.03, oc: "0x0000C8"),
          delay: 0.2, dur: 5, fi: 0.1, fo: 0.2,
          bg: ["0x2B3A2B", "0x0A100A"]),

        // 5. Художественные
        t("ink-brush", .art, "INK BRUSH", "Кисточный шрифт, лёгкий наклон при появлении",
          mtl("Искусство", ["Brush Script MT", "Snell Roundhand", "Marker Felt", "Chalkduster"], 0.13, "0xF4F1E8"),
          dur: 5, fi: 1.0, fo: 1.0, anim: .swing,
          bg: ["0x3A3A38", "0x0C0C0B"]),
        t("paper-cut", .art, "PAPER CUT", "Бумажная плашка с резкой тенью",
          mtl("Заголовок", heavy, 0.085, "0xFFF3D6", bold: true, box: "0xD9402B@0.95"),
          dur: 4, fi: 0.4, fo: 0.4, anim: .rise,
          bg: ["0x2B3A4A", "0x0B1118"]),
        t("distortion", .art, "DISTORTION", "Раскачивание и пульсация размера",
          mtl("Движение", heavy, 0.13, "white", outline: 0.02, oc: "0x000000"),
          dur: 4, fi: 0.1, fo: 0.4, anim: .wobble,
          bg: ["0x1C2A28", "0x050A09"]),
        t("outline", .art, "OUTLINE", "Контурные буквы с чёрной заливкой",
          mtl("Свет", sans, 0.14, "black", bold: true, shadow: false, outline: 0.045, oc: "white"),
          dur: 4, fi: 0.5, fo: 0.5, anim: .zoomSlow,
          bg: ["0x5A6A7A", "0x1A2028"]),
        t("color-pop", .art, "COLOR POP", "Огромные яркие буквы с белым контуром",
          mtl("ЛЕТО", heavy, 0.2, "0xFF9F1C", bold: true, outline: 0.03, oc: "white"),
          dur: 4, fi: 0.3, fo: 0.4, anim: .pop,
          bg: ["0x0E4A5A", "0x03141A"]),

        // 6. Эфир и соцсети
        t("lower-third", .broadcast, "LOWER THIRD", "Плашка с именем и должностью, выезжает слева",
          mtl("Имя Фамилия", sans, 0.05, "white", bold: true, fx: 0.05, fy: 0.84, align: 0, shadow: false, box: "0x0B3D91@0.88"),
          sub: mtl("Должность", sans, 0.032, "white", fx: 0.05, fy: 0.915, align: 0, shadow: false, box: "0x000000@0.65"),
          delay: 0.3, dur: 5, fi: 0.3, fo: 0.4, anim: .slide,
          bg: ["0x3A4A5A", "0x10161C"]),
        t("news-flash", .broadcast, "NEWS FLASH", "Красная новостная полоса и строка под ней",
          mtl("ГЛАВНАЯ НОВОСТЬ", ["Arial Black", "Helvetica Neue", "Arial"], 0.06, "white", bold: true, fx: 0.5, fy: 0.82, shadow: false, box: "0xC8102E@0.95"),
          sub: mtl("Подробности в выпуске", sans, 0.034, "white", fx: 0.5, fy: 0.91, shadow: false, box: "0x111111@0.85"),
          delay: 0.3, dur: 5, fi: 0.25, fo: 0.4, anim: .rise,
          bg: ["0x2A3340", "0x0A0E14"]),
        t("sport-arena", .broadcast, "SPORT ARENA", "Жёлтые курсивные буквы, быстрый заезд",
          mtl("МАТЧ ДНЯ", heavy, 0.11, "0xFFE600", bold: true, italic: true, outline: 0.04, oc: "0x0A0A0A"),
          sub: mtl("Прямой эфир", sans, 0.04, "white", bold: true, fy: 0.64, outline: 0.03, oc: "0x0A0A0A"),
          delay: 0.4, dur: 4, fi: 0.2, fo: 0.3, anim: .slide,
          bg: ["0x0B3A1C", "0x020D06"]),
        t("creator", .broadcast, "CREATOR", "Крупное приветствие с ударом масштаба",
          mtl("Привет, друзья!", ["Arial Black", "Impact", "Helvetica Neue"], 0.11, "white", bold: true, outline: 0.05, oc: "0xFF2D55"),
          sub: mtl("Подписывайтесь на канал", sans, 0.04, "0xFFE600", bold: true, fy: 0.66),
          delay: 0.7, dur: 4, fi: 0.2, fo: 0.4, anim: .pop,
          bg: ["0x3A1030", "0x0F030C"]),
        t("chapter", .broadcast, "CHAPTER", "Номер главы и название раздела",
          mtl("ГЛАВА 1", ["Baskerville", "Georgia", "Times New Roman"], 0.04, "0xCCCCCC", fy: 0.45),
          sub: mtl("Название раздела", ["Baskerville", "Georgia", "Times New Roman"], 0.09, "white", fy: 0.56), delay: 0.6, dur: 5, fi: 1.0, fo: 1.0, anim: .rise,
          bg: ["0x1E2A33", "0x06090B"]),

        // 7. Продвинутое кино
        t("light-beam", .advanced, "LIGHT BEAM", "Тёплый светлый заголовок с заездом сбоку, как под лучом",
          mtl("Свет в конце", sans, 0.1, "0xFFF3C4", outline: 0.02, oc: "0xFFB347"), dur: 5, fi: 0.4, fo: 0.8, anim: .slide,
          bg: ["0x3A2A10", "0x050402"]),
        t("shatter", .advanced, "SHATTER", "Резкий удар и дрожь, как после разлома, ледяной контур",
          mtl("РАЗЛОМ", heavy, 0.13, "0xE8F4FF", bold: true, outline: 0.03, oc: "0x5AA9E6"), dur: 4, fi: 0.05, fo: 0.5, anim: .glitch,
          bg: ["0x14202C", "0x03060A"]),
        t("particle-dust", .advanced, "PARTICLE DUST", "Золотые буквы, медленно проявляются и приближаются",
          mtl("Золото времени", serif, 0.085, "0xF2D27A"), dur: 6, fi: 2.0, fo: 1.5, anim: .zoomSlow,
          bg: ["0x2A200A", "0x050402"]),
        t("liquid-reflection", .advanced, "LIQUID REFLECTION", "Заголовок и приглушённая копия под ним, как отражение",
          mtl("Озеро", serif, 0.1, "white", fy: 0.42),
          sub: mtl("", serif, 0.1, "0x4A6A8A", italic: true, fy: 0.58, shadow: false), delay: 0.6, dur: 5, fi: 1.2, fo: 1.0, anim: .rise,
          bg: ["0x10304A", "0x030A12"]),
        t("fire-storm", .advanced, "FIRE STORM", "Огненно-оранжевые буквы с тёмно-красным контуром и пульсацией",
          mtl("ОГОНЬ", heavy, 0.13, "0xFFB02E", bold: true, shadow: false, outline: 0.05, oc: "0xB3200F"), dur: 4, fi: 0.3, fo: 0.6, anim: .pulse,
          bg: ["0x3A0F05", "0x0A0200"]),

        // 8. Необычная типографика
        t("deep-space", .typo, "DEEP SPACE", "Крупные буквы уходят вдаль: размер плавно уменьшается",
          mtl("Далеко", sans, 0.12, "0xBFD8FF", bold: true), dur: 5, fi: 0.6, fo: 0.8, anim: .recede,
          bg: ["0x0A0F2A", "0x010208"]),
        t("split-type", .typo, "SPLIT TYPE", "Две половины титра заезжают навстречу друг другу",
          mtl("РАЗРЕЗ", heavy, 0.1, "white", bold: true, fy: 0.42, shadow: false),
          sub: mtl("", heavy, 0.1, "0xFF3B6B", bold: true, fy: 0.58, shadow: false), delay: 0.1, dur: 4, fi: 0.2, fo: 0.4, anim: .slide, subAnim: .slideR,
          bg: ["0x1C1C22", "0x050508"]),
        t("wireframe", .typo, "WIREFRAME", "Контурные буквы с яркой линией и тёмной заливкой",
          mtl("Каркас", sans, 0.13, "0x001018", bold: true, shadow: false, outline: 0.04, oc: "0x39FFE5"), dur: 4, fi: 0.5, fo: 0.5, anim: .zoomSlow,
          bg: ["0x04141C", "0x010305"]),
        t("elastic-type", .typo, "ELASTIC TYPE", "Упругое растяжение: размер пружинит и успокаивается",
          mtl("Резинка", heavy, 0.12, "0xFFD23F", bold: true, outline: 0.03, oc: "0x1A1A1A"), dur: 4, fi: 0.1, fo: 0.4, anim: .elastic,
          bg: ["0x2A1850", "0x0A0618"]),
        t("chrome-flow", .typo, "CHROME FLOW", "Серебристые буквы с тёмным контуром и неспешным наездом",
          mtl("ХРОМ", heavy, 0.14, "0xDDE3EA", bold: true, outline: 0.03, oc: "0x39424D"), dur: 5, fi: 0.8, fo: 0.8, anim: .zoomSlow,
          bg: ["0x2A3038", "0x06080A"]),

        // 9. Атмосфера
        t("mist", .atmos, "MIST", "Очень долгое мягкое появление и затухание, как из тумана",
          mtl("Утро", sans, 0.085, "0xE8EEF2", fy: 0.5), dur: 7, fi: 3.0, fo: 2.5, anim: .rise,
          bg: ["0x4A5A64", "0x141A1E"]),
        t("frozen", .atmos, "FROZEN", "Ледяные голубые буквы с белым контуром",
          mtl("Мороз", sans, 0.12, "0xCDEBFF", bold: true, shadow: false, outline: 0.03, oc: "white"), dur: 5, fi: 0.8, fo: 0.8, anim: .rise,
          bg: ["0x1A3A5A", "0x050E18"]),
        t("underwater", .atmos, "UNDERWATER", "Бирюзовые буквы, покачивание как на волне",
          mtl("Глубина", sans, 0.1, "0x7FFFE8", fy: 0.5), dur: 6, fi: 1.2, fo: 1.2, anim: .sway,
          bg: ["0x06405A", "0x01121A"]),
        t("sunset", .atmos, "SUNSET", "Тёплый закатный цвет, контур цвета заката и медленный наезд",
          mtl("Закат", ["Optima", "Georgia", "Times New Roman"], 0.12, "0xFFB36B", outline: 0.02, oc: "0xC4452B"),
          sub: mtl("Золотой час", sans, 0.035, "0xFFE2B8", fy: 0.64), delay: 0.8, dur: 6, fi: 1.4, fo: 1.2, anim: .zoomSlow,
          bg: ["0x7A2E1B", "0x1A0A08"]),
        t("rain-glass", .atmos, "RAIN GLASS", "Бледный текст на мягкой серо-голубой плашке, как за стеклом",
          mtl("Дождливый день", sans, 0.07, "white", shadow: false, box: "0x9DB4C4@0.25"), dur: 6, fi: 1.5, fo: 1.5,
          bg: ["0x2A3A44", "0x0A1014"]),

        // 10. Дизайн и движение
        t("orbit", .design, "ORBIT", "Заголовок плавно описывает небольшой круг около центра",
          mtl("Орбита", sans, 0.1, "white", bold: true), dur: 6, fi: 0.5, fo: 0.6, anim: .orbit,
          bg: ["0x1A1040", "0x05030F"]),
        t("panel-slide", .design, "PANEL SLIDE", "Титр на синей панели, которая выезжает слева",
          mtl("Заголовок", sans, 0.07, "white", bold: true, shadow: false, box: "0x1E3A8A@0.92"), dur: 4, fi: 0.2, fo: 0.4, anim: .slide,
          bg: ["0x2A3A4A", "0x0A1018"]),
        t("grid-reveal", .design, "GRID REVEAL", "Моноширинный текст на строгой плашке, мягкое проявление",
          mtl("СЕТКА 04 / 12", ["Menlo", "Courier New", "American Typewriter"], 0.05, "0xE8E8E8", shadow: false, box: "0x111111@0.85"),
          dur: 4, fi: 0.8, fo: 0.6,
          bg: ["0x303840", "0x0A0C0E"]),
        t("anamorphic", .design, "ANAMORPHIC", "Широкий светлый заголовок с голубым контуром и линией-бликом",
          mtl("Кинолента", sans, 0.09, "white", outline: 0.02, oc: "0x5AB8FF"),
          sub: mtl("————————————", sans, 0.04, "0x5AB8FF", fy: 0.56, shadow: false), delay: 0.5, dur: 5, fi: 0.8, fo: 0.8, anim: .zoomSlow,
          bg: ["0x0A2440", "0x02060C"]),
        t("hyper-zoom", .design, "HYPER ZOOM", "Резкий пролёт: огромные буквы быстро сжимаются до нормы",
          mtl("СТАРТ", heavy, 0.1, "white", bold: true, outline: 0.03, oc: "0xFF2D55"), dur: 3, fi: 0.1, fo: 0.4, anim: .fly,
          bg: ["0x2A0A14", "0x0A0204"]),

        // 11. Нижние подписи
        t("clean-name", .lowerClassic, "CLEAN NAME", "Имя крупно, под ним тонкая линия и должность, выезд сбоку",
          mtl("Имя Фамилия", sans, 0.055, "white", bold: true, fx: 0.05, fy: 0.83, align: 0),
          sub: mtl("———  Должность", sans, 0.032, "0xD8D8D8", fx: 0.05, fy: 0.91, align: 0), delay: 0.3, dur: 5, fi: 0.4, fo: 0.5, anim: .slide, subAnim: .slide,
          bg: ["0x3A4A5A", "0x10161C"]),
        t("blue-corporate", .lowerClassic, "BLUE CORPORATE", "Синяя плашка с именем и голубая с должностью",
          mtl("Имя Фамилия", sans, 0.05, "white", bold: true, fx: 0.05, fy: 0.83, align: 0, shadow: false, box: "0x0A3A7A@0.92"),
          sub: mtl("Должность", sans, 0.032, "white", fx: 0.05, fy: 0.91, align: 0, shadow: false, box: "0x2E7BE0@0.92"), delay: 0.3, dur: 5, fi: 0.3, fo: 0.5, anim: .slide, subAnim: .slide,
          bg: ["0x3A4A5A", "0x10161C"]),
        t("gold-signature", .lowerClassic, "GOLD SIGNATURE", "Золотая курсивная подпись, премиальная подача",
          mtl("Имя Фамилия", serif, 0.06, "0xE6C468", italic: true, fx: 0.05, fy: 0.83, align: 0),
          sub: mtl("———  Должность", serif, 0.03, "0xBFA45A", fx: 0.05, fy: 0.91, align: 0), delay: 0.5, dur: 5, fi: 0.9, fo: 0.8, anim: .rise,
          bg: ["0x2A1D0A", "0x050403"]),
        t("corner-frame", .lowerClassic, "CORNER FRAME", "Тёмная плашка с именем и жёлтый акцент для должности",
          mtl("Имя Фамилия", sans, 0.05, "white", bold: true, fx: 0.05, fy: 0.83, align: 0, shadow: false, box: "0x000000@0.5"),
          sub: mtl("Должность", sans, 0.032, "0x111111", bold: true, fx: 0.05, fy: 0.91, align: 0, shadow: false, box: "0xFFB000@0.95"), delay: 0.3, dur: 5, fi: 0.3, fo: 0.5, anim: .slide, subAnim: .slide,
          bg: ["0x2A3A2A", "0x0A100A"]),
        t("soft-card", .lowerClassic, "SOFT CARD", "Светлая карточка с тёмным текстом, плавный выезд",
          mtl("Имя Фамилия", sans, 0.05, "0x1A1A1A", bold: true, fx: 0.05, fy: 0.83, align: 0, shadow: false, box: "0xF4F4F4@0.95"),
          sub: mtl("Должность", sans, 0.032, "0x555555", fx: 0.05, fy: 0.91, align: 0, shadow: false, box: "0xF4F4F4@0.95"), delay: 0.3, dur: 5, fi: 0.4, fo: 0.5, anim: .slide, subAnim: .slide,
          bg: ["0x4A4A52", "0x14141A"]),
        t("editorial-name", .lowerClassic, "EDITORIAL NAME", "Журнальная подпись: тонкая антиква и строчка должности",
          mtl("Имя Фамилия", ["Didot", "Bodoni 72", "Georgia", "Times New Roman"], 0.06, "white", fx: 0.05, fy: 0.84, align: 0),
          sub: mtl("Должность", sans, 0.026, "0xCFCFCF", fx: 0.05, fy: 0.915, align: 0), delay: 0.4, dur: 5, fi: 0.8, fo: 0.8, anim: .rise,
          bg: ["0x2C2A28", "0x0C0B0A"]),

        // 12. Креативные подписи
        t("neon-bar", .lowerCreative, "NEON BAR", "Бирюзовое имя с розовым контуром, как неоновая вывеска",
          mtl("Имя Фамилия", ["Futura", "Avenir Next", "Helvetica Neue"], 0.055, "0x39FFE5", bold: true, fx: 0.05, fy: 0.85, align: 0, shadow: false, outline: 0.05, oc: "0xFF2BD6"),
          sub: mtl("Должность", sans, 0.03, "white", fx: 0.05, fy: 0.925, align: 0, shadow: false), delay: 0.3, dur: 5, fi: 0.3, fo: 0.5, anim: .slide,
          bg: ["0x0B1030", "0x020208"]),
        t("glass-panel", .lowerCreative, "GLASS PANEL", "Светлая полупрозрачная плашка (без размытия фона)",
          mtl("Имя Фамилия", sans, 0.05, "white", bold: true, fx: 0.05, fy: 0.83, align: 0, shadow: false, box: "0xFFFFFF@0.22"),
          sub: mtl("Должность", sans, 0.032, "white", fx: 0.05, fy: 0.91, align: 0, shadow: false, box: "0xFFFFFF@0.14"), delay: 0.3, dur: 5, fi: 0.6, fo: 0.6, anim: .rise, subAnim: .rise,
          bg: ["0x3A5A7A", "0x0C1620"]),
        t("hud-interface", .lowerCreative, "HUD INTERFACE", "Зелёный моноширинный текст на тёмной плашке, строка координат",
          mtl("Имя Фамилия", ["Menlo", "Courier New", "American Typewriter"], 0.045, "0x7CFF8A", fx: 0.05, fy: 0.84, align: 0, shadow: false, box: "0x001A0A@0.7"),
          sub: mtl("LAT 55.75  LON 37.61", ["Menlo", "Courier New", "American Typewriter"], 0.028, "0x7CFF8A", fx: 0.05, fy: 0.915, align: 0, shadow: false, box: "0x001A0A@0.7"), delay: 0.2, dur: 5, fi: 0.1, fo: 0.3, anim: .glitch,
          bg: ["0x06220E", "0x010603"]),
        t("dynamic-slash", .lowerCreative, "DYNAMIC SLASH", "Красная плашка и тёмная строка, резкий быстрый въезд",
          mtl("Имя Фамилия", heavy, 0.055, "white", bold: true, italic: true, fx: 0.05, fy: 0.83, align: 0, shadow: false, box: "0xE0102E@0.95"),
          sub: mtl("Должность", sans, 0.032, "white", bold: true, fx: 0.05, fy: 0.91, align: 0, shadow: false, box: "0x111111@0.9"), delay: 0.15, dur: 4, fi: 0.1, fo: 0.3, anim: .slide, subAnim: .slide,
          bg: ["0x2A0A14", "0x0A0204"]),
        t("color-wave", .lowerCreative, "COLOR WAVE", "Фиолетовая и розовая плашки, пара ярких цветов",
          mtl("Имя Фамилия", sans, 0.05, "white", bold: true, fx: 0.05, fy: 0.83, align: 0, shadow: false, box: "0x7B2FF7@0.92"),
          sub: mtl("Должность", sans, 0.032, "white", fx: 0.05, fy: 0.91, align: 0, shadow: false, box: "0xF107A3@0.92"), delay: 0.3, dur: 5, fi: 0.3, fo: 0.5, anim: .slide, subAnim: .slide,
          bg: ["0x2A1050", "0x0A0418"]),
        t("line-draw", .lowerCreative, "LINE DRAW", "Сначала выезжает линия, потом медленно проявляется имя",
          mtl("Имя Фамилия", sans, 0.055, "white", bold: true, fx: 0.05, fy: 0.9, align: 0),
          sub: mtl("———————————————", sans, 0.04, "0x39FFE5", fx: 0.05, fy: 0.83, align: 0, shadow: false), delay: 0.0, dur: 5, fi: 1.2, fo: 0.6, subAnim: .slide,
          bg: ["0x1A2A3A", "0x05080C"]),

        // 13. Бегущие строки (текст едет без остановки всё время титра; движение считается по ширине текста и кадра)
        t("news-ticker", .ticker, "NEWS TICKER", "Классическая бегущая строка на тёмной полосе с меткой",
          mtl("Главные новости дня  ·  Курс валют  ·  Погода на завтра", sans, 0.045, "white", fx: 0.5, fy: 0.935, shadow: false, box: "0x0A0A0A@0.88"),
          sub: mtl("НОВОСТИ", sans, 0.03, "white", bold: true, fx: 0.03, fy: 0.86, align: 0, shadow: false, box: "0xC8102E@0.95"), delay: 0.0, dur: 10, fi: 0.4, fo: 0.4,
          scroll: .ticker(dir: -1, speed: 1.0), bg: ["0x2A3340", "0x0A0E14"]),
        t("finance-scroll", .ticker, "FINANCE SCROLL", "Котировки зелёным моноширинным шрифтом на тёмной полосе",
          mtl("USD 91,20 +0,4%  |  EUR 99,80 -0,2%  |  BTC 97400 +1,1%", ["Menlo", "Courier New", "American Typewriter"], 0.04, "0x7CFF8A", fx: 0.5, fy: 0.935, shadow: false, box: "0x06140A@0.92"),
          sub: mtl("РЫНКИ", sans, 0.03, "0x06140A", bold: true, fx: 0.03, fy: 0.86, align: 0, shadow: false, box: "0x7CFF8A@0.95"), delay: 0.0, dur: 10, fi: 0.4, fo: 0.4,
          scroll: .ticker(dir: -1, speed: 1.1), bg: ["0x0A2A14", "0x010603"]),
        t("breaking-news", .ticker, "BREAKING NEWS", "Красная полоса с текстом и мигающая метка «срочно»",
          mtl("Срочное сообщение: подробности в ближайшем выпуске", sans, 0.045, "white", bold: true, fx: 0.5, fy: 0.935, shadow: false, box: "0xC8102E@0.95"),
          sub: mtl("СРОЧНО", sans, 0.032, "0xC8102E", bold: true, fx: 0.03, fy: 0.86, align: 0, shadow: false, box: "0xFFFFFF@0.95"), delay: 0.0, dur: 10, fi: 0.2, fo: 0.4, subAnim: .pulse,
          scroll: .ticker(dir: -1, speed: 1.2), bg: ["0x3A1018", "0x0A0204"]),
        t("minimal-scroll", .ticker, "MINIMAL SCROLL", "Тонкая строка белого текста без плашки",
          mtl("Тихая бегущая строка поверх изображения", sans, 0.04, "white", fx: 0.5, fy: 0.93),
          dur: 10, fi: 0.4, fo: 0.4, scroll: .ticker(dir: -1, speed: 0.8), bg: ["0x2A3A4A", "0x0A1018"]),
        t("sport-ticker", .ticker, "SPORT TICKER", "Счёт матчей жёлтым на зелёной полосе",
          mtl("Спартак 2:1 Зенит  ·  ЦСКА 0:0 Динамо  ·  Локомотив 1:3 Краснодар", heavy, 0.045, "0xFFE600", bold: true, fx: 0.5, fy: 0.935, shadow: false, box: "0x0B3A1C@0.92"),
          sub: mtl("СЧЁТ", sans, 0.03, "0x0B3A1C", bold: true, fx: 0.03, fy: 0.86, align: 0, shadow: false, box: "0xFFE600@0.95"), delay: 0.0, dur: 10, fi: 0.4, fo: 0.4,
          scroll: .ticker(dir: -1, speed: 1.2), bg: ["0x0B3A1C", "0x020D06"]),
        t("social-scroll", .ticker, "SOCIAL SCROLL", "Хэштеги и объявления на фиолетовой полосе",
          mtl("#монтаж  #видео  #подписывайтесь  ·  @канал", sans, 0.045, "white", bold: true, fx: 0.5, fy: 0.935, shadow: false, box: "0x7B2FF7@0.92"),
          dur: 10, fi: 0.4, fo: 0.4, scroll: .ticker(dir: -1, speed: 1.0), bg: ["0x2A1050", "0x0A0418"]),
        t("space-crawl", .ticker, "ДАВНЫМ-ДАВНО", "Наклонная строка, уходящая вдаль: жёлтый текст ползёт вверх в перспективе",
          mtl("Эпизод I\nНАЧАЛО ПУТИ\n\nВ далёкой галактике\nмонтажёр дописывал\nпоследний титр.\n\nСобытия шли своим\nходом, а текст всё\nуходил вдаль,\nпока не растаял\nсреди звёзд.", ["Franklin Gothic Medium", "Helvetica Neue", "Arial"], 0.06, "0xFFD84A", bold: true, shadow: false),
          dur: 24, fi: 0.5, fo: 0.5, scroll: .crawl, bg: ["0x000010", "0x000000"]),
        t("film-credits", .ticker, "FILM CREDITS", "Вертикальная прокрутка титров снизу вверх по центру",
          mtl("РЕЖИССЁР\nИмя Фамилия\n\nОПЕРАТОР\nИмя Фамилия\n\nМОНТАЖ\nИмя Фамилия\n\nМУЗЫКА\nИмя Фамилия", serif, 0.05, "white", fx: 0.5, fy: 0.5),
          dur: 12, fi: 0.01, fo: 0.01, scroll: .credits, bg: ["0x181818", "0x000000"]),
        t("infinite-marquee", .ticker, "INFINITE MARQUEE", "Крупная строка идёт слева направо без остановки",
          mtl("НОВОЕ ВИДЕО  ·  ПОДПИСЫВАЙСЯ", heavy, 0.09, "white", bold: true, fx: 0.5, fy: 0.5, outline: 0.03, oc: "0x1A1A1A"),
          dur: 10, fi: 0.3, fo: 0.3, scroll: .ticker(dir: 1, speed: 1.3), bg: ["0x1C2A28", "0x050A09"]),

        // 14. Информационные плашки
        t("location-tag", .info, "LOCATION TAG", "Город и страна в левом верхнем углу, под ними координаты",
          mtl("Москва, Россия", sans, 0.045, "white", bold: true, fx: 0.04, fy: 0.06, align: 0, shadow: false, box: "0x000000@0.6"),
          sub: mtl("55.7558 N, 37.6173 E", ["Menlo", "Courier New", "American Typewriter"], 0.028, "0xD0D0D0", fx: 0.04, fy: 0.135, align: 0, shadow: false, box: "0x000000@0.6"), delay: 0.3, dur: 5, fi: 0.5, fo: 0.5, anim: .slide, subAnim: .slide,
          bg: ["0x2A3A4A", "0x0A1018"]),
        t("date-time", .info, "DATE & TIME", "Сегодняшняя дата, день недели и время в правом верхнем углу",
          mtl("{date}", sans, 0.045, "white", bold: true, fx: 0.96, fy: 0.06, align: 2, shadow: false, box: "0x000000@0.6"),
          sub: mtl("{weekday} · {time}", sans, 0.03, "0xD0D0D0", fx: 0.96, fy: 0.135, align: 2, shadow: false, box: "0x000000@0.6"), delay: 0.3, dur: 5, fi: 0.5, fo: 0.5, anim: .slideR, subAnim: .slideR,
          bg: ["0x2A3340", "0x0A0E14"]),
        t("quote-bar", .info, "QUOTE BAR", "Цитата курсивом на тёмной плашке и строка автора",
          mtl("«Лучший способ предсказать будущее — создать его.»", serif, 0.05, "white", italic: true, fx: 0.5, fy: 0.84, shadow: false, box: "0x000000@0.55"),
          sub: mtl("— Автор цитаты", sans, 0.03, "0xD0D0D0", fx: 0.5, fy: 0.93, shadow: false), delay: 0.6, dur: 6, fi: 0.9, fo: 0.8, anim: .rise,
          bg: ["0x302A24", "0x0C0A08"]),
        t("fact-box", .info, "FACT BOX", "Крупная золотая цифра и пояснение под ней",
          mtl("73%", heavy, 0.14, "0xE6C468", bold: true, fx: 0.05, fy: 0.68, align: 0),
          sub: mtl("Краткое пояснение к цифре", sans, 0.036, "white", fx: 0.05, fy: 0.88, align: 0, shadow: false, box: "0x000000@0.6"), delay: 0.4, dur: 5, fi: 0.4, fo: 0.5, anim: .pop,
          bg: ["0x1D2A33", "0x06090B"]),
        t("progress-bar", .info, "PROGRESS BAR", "Шкала из символов и процент (статичная)",
          mtl("[#######---] 70%", ["Menlo", "Courier New", "American Typewriter"], 0.05, "0x7CFF8A", fx: 0.5, fy: 0.9, shadow: false, box: "0x001A0A@0.75"),
          dur: 5, fi: 0.4, fo: 0.5, anim: .rise,
          bg: ["0x0A2A14", "0x010603"]),
        t("price-tag", .info, "PRICE TAG", "Цена на красной плашке и название товара под ней",
          mtl("1 990 руб.", heavy, 0.09, "0xFFE600", bold: true, fx: 0.05, fy: 0.72, align: 0, shadow: false, box: "0xE0102E@0.95"),
          sub: mtl("Название товара", sans, 0.04, "white", fx: 0.05, fy: 0.88, align: 0, shadow: false, box: "0x111111@0.9"), delay: 0.3, dur: 5, fi: 0.2, fo: 0.4, anim: .pop,
          bg: ["0x3A1018", "0x0A0204"]),
        t("audio-id", .info, "AUDIO ID", "Название трека и исполнитель на тёмной плашке",
          mtl("Название трека\nИмя исполнителя", sans, 0.045, "white", bold: true, fx: 0.05, fy: 0.84, align: 0, shadow: false, box: "0x000000@0.6"),
          dur: 5, fi: 0.5, fo: 0.5, anim: .slide,
          bg: ["0x2A1850", "0x0A0618"]),
        t("documentary-id", .info, "DOCUMENTARY ID", "Архивная подпись: дата, место и источник моноширинным шрифтом",
          mtl("14 мая 1975 · Москва", ["Menlo", "Courier New", "American Typewriter"], 0.038, "white", fx: 0.04, fy: 0.9, align: 0, shadow: false, box: "0x000000@0.55"),
          sub: mtl("Архив, источник", ["Menlo", "Courier New", "American Typewriter"], 0.028, "0xB8B8B8", fx: 0.04, fy: 0.955, align: 0, shadow: false, box: "0x000000@0.55"), delay: 0.2, dur: 5, fi: 0.4, fo: 0.5,
          bg: ["0x3A3A34", "0x0C0C0A"]),

        // 15. Для блогеров
        t("subscribe", .social, "SUBSCRIBE", "Красная кнопка «подписаться» и строка под ней",
          mtl("ПОДПИСАТЬСЯ", heavy, 0.06, "white", bold: true, fx: 0.05, fy: 0.84, align: 0, shadow: false, box: "0xFF0000@0.95"),
          sub: mtl("Нажмите на колокольчик", sans, 0.032, "white", fx: 0.05, fy: 0.93, align: 0), delay: 0.5, dur: 5, fi: 0.2, fo: 0.4, anim: .pop,
          bg: ["0x3A1010", "0x0A0202"]),
        t("follow-me", .social, "FOLLOW ME", "Никнейм на яркой плашке в правом нижнем углу",
          mtl("@nickname", sans, 0.06, "white", bold: true, fx: 0.96, fy: 0.9, align: 2, shadow: false, box: "0x833AB4@0.92"),
          sub: mtl("Подписывайтесь", sans, 0.03, "white", fx: 0.96, fy: 0.82, align: 2), delay: 0.3, dur: 5, fi: 0.3, fo: 0.4, anim: .slideR,
          bg: ["0x3A1050", "0x0A0418"]),
        t("like-share", .social, "LIKE & SHARE", "Синяя полоса «лайк, комментарий, поделиться»",
          mtl("Лайк  ·  Комментарий  ·  Поделиться", sans, 0.045, "white", bold: true, fx: 0.5, fy: 0.9, shadow: false, box: "0x1E88E5@0.92"),
          dur: 5, fi: 0.3, fo: 0.4, anim: .rise,
          bg: ["0x10304A", "0x030A12"]),
        t("guest-intro", .social, "GUEST INTRO", "Имя гостя на тёмном и должность на бирюзовом (без аватара)",
          mtl("Имя Фамилия", sans, 0.055, "white", bold: true, fx: 0.05, fy: 0.83, align: 0, shadow: false, box: "0x111111@0.92"),
          sub: mtl("Должность гостя", sans, 0.032, "0x001018", bold: true, fx: 0.05, fy: 0.91, align: 0, shadow: false, box: "0x39FFE5@0.95"), delay: 0.3, dur: 5, fi: 0.3, fo: 0.5, anim: .slide, subAnim: .slide,
          bg: ["0x1A2A3A", "0x05080C"]),
        t("hashtag", .social, "HASHTAG", "Крупный жёлтый хэштег с чёрным контуром, удар масштаба",
          mtl("#хэштег", heavy, 0.1, "0xFFE600", bold: true, outline: 0.04, oc: "0x0A0A0A"), dur: 4, fi: 0.2, fo: 0.4, anim: .pop,
          bg: ["0x2A1850", "0x0A0618"]),
        t("notification", .social, "NOTIFICATION", "Светлое уведомление, выезжает справа сверху",
          mtl("Новое уведомление", sans, 0.04, "0x111111", bold: true, fx: 0.96, fy: 0.07, align: 2, shadow: false, box: "0xF2F2F2@0.95"),
          sub: mtl("Текст сообщения", sans, 0.03, "0x444444", fx: 0.96, fy: 0.135, align: 2, shadow: false, box: "0xF2F2F2@0.95"), delay: 0.15, dur: 5, fi: 0.2, fo: 0.4, anim: .slideR, subAnim: .slideR,
          bg: ["0x3A4A5A", "0x10161C"]),
        t("chat-bubble", .social, "CHAT BUBBLE", "Два «сообщения»: синее слева и серое справа (без аватара)",
          mtl("Привет! Как дела?", sans, 0.045, "white", bold: true, fx: 0.06, fy: 0.6, align: 0, shadow: false, box: "0x2B7FFF@0.95"),
          sub: mtl("Всё отлично!", sans, 0.045, "white", fx: 0.94, fy: 0.7, align: 2, shadow: false, box: "0x3A3A3C@0.95"), delay: 0.9, dur: 5, fi: 0.3, fo: 0.4, anim: .rise, subAnim: .rise,
          bg: ["0x1A2A3A", "0x05080C"]),
        t("donation-alert", .social, "DONATION ALERT", "Имя донатера и сумма, золотые буквы с тёмным контуром",
          mtl("Имя донатера", heavy, 0.065, "0xFFD23F", bold: true, fy: 0.78, outline: 0.03, oc: "0x1A1A1A"),
          sub: mtl("500 руб. · Спасибо за стрим!", sans, 0.04, "white", bold: true, fy: 0.88, outline: 0.03, oc: "0x1A1A1A"), delay: 0.5, dur: 5, fi: 0.2, fo: 0.4, anim: .pop,
          bg: ["0x2A1850", "0x0A0618"]),

        // 16. Плашки с движением
        t("light-streak", .motionBars, "LIGHT STREAK", "Светлое имя с тёплым контуром и яркая линия под ним",
          mtl("Имя Фамилия", sans, 0.055, "white", bold: true, fx: 0.05, fy: 0.83, align: 0, outline: 0.02, oc: "0xFFD27A"),
          sub: mtl("———————————————", sans, 0.04, "0xFFD27A", fx: 0.05, fy: 0.9, align: 0, shadow: false), delay: 0.0, dur: 5, fi: 0.5, fo: 0.5, anim: .slide, subAnim: .slide,
          bg: ["0x3A2A10", "0x050402"]),
        t("golden-line", .motionBars, "GOLDEN LINE", "Золотая антиква и тонкая золотая линия перед должностью",
          mtl("Имя Фамилия", serif, 0.055, "0xE6C468", fx: 0.05, fy: 0.84, align: 0),
          sub: mtl("———————  Должность", serif, 0.03, "0xE6C468", fx: 0.05, fy: 0.91, align: 0), delay: 0.4, dur: 5, fi: 0.9, fo: 0.8, anim: .rise,
          bg: ["0x2A1D0A", "0x050403"]),
        t("geometric-bar", .motionBars, "GEOMETRIC BAR", "Бирюзовая плашка с именем и тёмно-синяя с пояснением",
          mtl("Имя Фамилия", sans, 0.05, "white", bold: true, fx: 0.05, fy: 0.83, align: 0, shadow: false, box: "0x00A88F@0.95"),
          sub: mtl("Пояснение", sans, 0.032, "white", fx: 0.05, fy: 0.91, align: 0, shadow: false, box: "0x0B1F3A@0.95"), delay: 0.25, dur: 5, fi: 0.2, fo: 0.4, anim: .slide, subAnim: .slide,
          bg: ["0x0A3A44", "0x020C10"]),
        t("cinema-shade", .motionBars, "CINEMA SHADE", "Тёмная полоса под текстом и мягкое проявление",
          mtl("Подпись к кадру", serif, 0.05, "white", italic: true, fx: 0.5, fy: 0.9, shadow: false, box: "0x000000@0.6"),
          dur: 6, fi: 1.5, fo: 1.2,
          bg: ["0x2A2A2A", "0x000000"]),
        t("hologram-bar", .motionBars, "HOLOGRAM BAR", "Бирюзовый текст на полупрозрачной плашке, мерцание",
          mtl("Имя Фамилия", ["Menlo", "Courier New", "American Typewriter"], 0.05, "0x9EF9FF", fx: 0.05, fy: 0.84, align: 0, shadow: false, box: "0x0A4A5A@0.5"),
          sub: mtl("Должность", ["Menlo", "Courier New", "American Typewriter"], 0.03, "0x9EF9FF", fx: 0.05, fy: 0.915, align: 0, shadow: false, box: "0x0A4A5A@0.4"), delay: 0.3, dur: 5, fi: 0.1, fo: 0.3, anim: .glitch,
          bg: ["0x06303A", "0x01080A"]),
        t("nameplate-3d", .motionBars, "3D NAMEPLATE", "Тёмная плашка, текст с контуром и тенью (объёма нет)",
          mtl("Имя Фамилия", heavy, 0.06, "white", bold: true, fx: 0.05, fy: 0.85, align: 0, outline: 0.03, oc: "0x777777", box: "0x2A2A2E@0.95"),
          dur: 5, fi: 0.3, fo: 0.4, anim: .pop,
          bg: ["0x3A3A42", "0x0A0A0E"]),
        t("double-bar", .motionBars, "DOUBLE BAR", "Две независимые полосы: красная для заголовка и тёмная для пояснения",
          mtl("Заголовок", sans, 0.05, "white", bold: true, fx: 0.05, fy: 0.82, align: 0, shadow: false, box: "0xE0102E@0.95"),
          sub: mtl("Пояснение к заголовку", sans, 0.032, "white", fx: 0.05, fy: 0.9, align: 0, shadow: false, box: "0x111111@0.92"), delay: 0.3, dur: 5, fi: 0.2, fo: 0.4, anim: .slide, subAnim: .slide,
          bg: ["0x3A1018", "0x0A0204"]),
        t("wave-strip", .motionBars, "WAVE STRIP", "Фиолетовая и синяя полосы, заезжают с разных сторон",
          mtl("Заголовок", sans, 0.05, "white", bold: true, fx: 0.05, fy: 0.83, align: 0, shadow: false, box: "0x6A11CB@0.92"),
          sub: mtl("Пояснение", sans, 0.032, "white", fx: 0.95, fy: 0.91, align: 2, shadow: false, box: "0x2575FC@0.92"), delay: 0.3, dur: 5, fi: 0.2, fo: 0.4, anim: .slide, subAnim: .slideR,
          bg: ["0x2A1060", "0x0A0418"]),
        t("glow-underline", .motionBars, "GLOW UNDERLINE", "Белое имя и бирюзовая линия с контуром, как свечение",
          mtl("Имя Фамилия", sans, 0.06, "white", bold: true, fx: 0.05, fy: 0.84, align: 0),
          sub: mtl("———————————————", sans, 0.04, "0x39FFE5", fx: 0.05, fy: 0.915, align: 0, shadow: false, outline: 0.06, oc: "0x39FFE5"), delay: 0.2, dur: 5, fi: 0.4, fo: 0.5, anim: .slide, subAnim: .slide,
          bg: ["0x0B1030", "0x020208"]),
        t("side-label", .motionBars, "SIDE LABEL", "Вертикальная подпись у левого края (положение под короткий текст)",
          mtl("ЭКСКЛЮЗИВ", heavy, 0.05, "white", bold: true, fx: -0.06, fy: 0.5, shadow: false, box: "0xE0102E@0.95", angle: 270),
          dur: 5, fi: 0.3, fo: 0.4,
          bg: ["0x3A1018", "0x0A0204"]),
        t("corner-info", .motionBars, "CORNER INFO", "Компактная карточка в углу: заголовок и строка пояснения",
          mtl("Заголовок", sans, 0.04, "white", bold: true, fx: 0.96, fy: 0.07, align: 2, shadow: false, box: "0x000000@0.65"),
          sub: mtl("Пояснение", sans, 0.03, "0xD0D0D0", fx: 0.96, fy: 0.135, align: 2, shadow: false, box: "0x000000@0.65"), delay: 0.25, dur: 5, fi: 0.4, fo: 0.4, anim: .slideR, subAnim: .slideR,
          bg: ["0x2A3340", "0x0A0E14"]),
        t("cinema-strip", .motionBars, "CINEMA STRIP", "Золотая антиква по центру и тонкая золотая линия над ней",
          mtl("Название сцены", serif, 0.05, "0xE6C468", fx: 0.5, fy: 0.9, shadow: false, box: "0x000000@0.7"),
          sub: mtl("———————————————", serif, 0.04, "0xE6C468", fx: 0.5, fy: 0.83, shadow: false), delay: 0.0, dur: 5, fi: 0.9, fo: 0.8,
          bg: ["0x2A1D0A", "0x050403"]),
        t("audio-spectrum", .motionBars, "AUDIO SPECTRUM", "Название композиции и «пляшущие» штрихи как эквалайзер",
          mtl("Название композиции\nИсполнитель", sans, 0.045, "white", bold: true, fx: 0.05, fy: 0.82, align: 0, shadow: false, box: "0x000000@0.6"),
          sub: mtl("|| ||| | |||| || ||| | ||", ["Menlo", "Courier New", "American Typewriter"], 0.05, "0x39FFE5", fx: 0.05, fy: 0.93, align: 0, shadow: false), delay: 0.0, dur: 5, fi: 0.3, fo: 0.4, subAnim: .pulse,
          bg: ["0x1A1040", "0x05030F"]),
        t("logo-signature", .motionBars, "LOGO SIGNATURE", "Название компании по центру и короткая подпись (без логотипа)",
          mtl("НАЗВАНИЕ КОМПАНИИ", ["Optima", "Futura", "Helvetica Neue"], 0.06, "white", fy: 0.46),
          sub: mtl("Короткая подпись", sans, 0.03, "0xB8B8B8", fy: 0.56), delay: 0.6, dur: 5, fi: 1.2, fo: 1.0, anim: .zoomSlow,
          bg: ["0x1E2A33", "0x06090B"]),

        // 17. Графические вставки: подложка и готовая раскладка текста на ней (заголовок, подпись слева и справа)
        t("plate-paper", .plates, "РВАНАЯ БУМАГА", "Белая бумажная полоса: заголовок слева, подпись слева и дата справа",
          mtl("Название сюжета", heavy, 0.075, "0x4A4A4A", bold: true, fx: pfx(left: 0.075, size: 0.075, chars: 15), fy: pfy(0.70, 0.075), align: 0, shadow: false),
          sub: mtl("Подзаголовок", heavy, 0.045, "0xE2602F", fx: pfx(left: 0.075, size: 0.045, chars: 12), fy: pfy(0.815, 0.045), align: 0, shadow: false),
          delay: 0.3, dur: 6, fi: 0.5, fo: 0.5,
          extra: mtl("Съёмка 4 декабря 2015 г.", heavy, 0.045, "0xE2602F", fx: pfr(right: 0.93, size: 0.045, chars: 24), fy: pfy(0.815, 0.045), align: 2, shadow: false),
          plate: MTitlePlate(style: .paper, cx: 0.5, cy: 0.80, w: 0.92, h: 0.27), bg: plateBG),
        t("plate-kraft", .plates, "КРАФТОВЫЙ КАРТОН", "Коричневый картон по центру: заголовок и подпись под ним",
          mtl("ЗАГОЛОВОК", serif, 0.08, "0x3B2A1A", bold: true, fx: 0.5, fy: pfy(0.395, 0.08), shadow: false),
          sub: mtl("Подзаголовок", serif, 0.04, "0x6A3E18", italic: true, fx: 0.5, fy: pfy(0.54, 0.04), shadow: false),
          delay: 0.3, dur: 6, fi: 0.5, fo: 0.5,
          plate: MTitlePlate(style: .kraft, cx: 0.5, cy: 0.5, w: 0.66, h: 0.34), bg: plateBG),
        t("plate-grid", .plates, "ЛИСТОК В КЛЕТКУ", "Тетрадный листок внизу слева: рукописный заголовок и красная пометка",
          mtl("Заметка из поля", marker, 0.07, "0x1F3A8A", fx: pfx(left: 0.085, size: 0.07, chars: 15), fy: pfy(0.695, 0.07), align: 0, shadow: false),
          sub: mtl("Проверено на месте", marker, 0.042, "0xC0392B", fx: pfx(left: 0.085, size: 0.042, chars: 18), fy: pfy(0.82, 0.042), align: 0, shadow: false),
          delay: 0.3, dur: 6, fi: 0.5, fo: 0.5,
          plate: MTitlePlate(style: .grid, cx: 0.30, cy: 0.80, w: 0.50, h: 0.28), bg: plateBG),
        t("plate-tape", .plates, "МАЛЯРНАЯ ЛЕНТА", "Светлая лента с рваными концами и печатной строкой, как наклеенная надпись",
          mtl("МЕСТО СЪЁМКИ", mono, 0.055, "0x2F2F2F", bold: true, fx: 0.5, fy: pfy(0.445, 0.055), shadow: false),
          sub: mtl("Москва, 4 декабря", mono, 0.03, "0x5A5A5A", fx: 0.5, fy: pfy(0.545, 0.03), shadow: false),
          delay: 0.3, dur: 6, fi: 0.5, fo: 0.5,
          plate: MTitlePlate(style: .tape, cx: 0.5, cy: 0.5, w: 0.6, h: 0.20), bg: plateBG),
        t("plate-brush", .plates, "МАЗОК КИСТИ", "Чёрный мазок кистью с сухими краями, белый заголовок и жёлтая подпись",
          mtl("ЗАГОЛОВОК", heavy, 0.085, "white", bold: true, fx: 0.5, fy: pfy(0.415, 0.085), shadow: false),
          sub: mtl("Подзаголовок", sans, 0.04, "0xFFD84A", bold: true, fx: 0.5, fy: pfy(0.56, 0.04), shadow: false),
          delay: 0.3, dur: 6, fi: 0.5, fo: 0.5,
          plate: MTitlePlate(style: .brush, cx: 0.5, cy: 0.5, w: 0.88, h: 0.26), bg: plateBG),
        t("plate-marker", .plates, "МАРКЕР", "Жёлтое выделение маркером под одной строкой внизу слева",
          mtl("Важное место кадра", sans, 0.06, "0x111111", bold: true, fx: pfx(left: 0.085, size: 0.06, chars: 18), fy: pfy(0.822, 0.06), align: 0, shadow: false),
          dur: 5, fi: 0.4, fo: 0.4,
          plate: MTitlePlate(style: .marker, cx: 0.36, cy: 0.86, w: 0.62, h: 0.12), bg: plateBG),
        t("plate-glass", .plates, "СТЕКЛО", "Тёмная стеклянная плашка внизу слева: белый заголовок и серая строка",
          mtl("Имя Фамилия", sans, 0.06, "white", bold: true, fx: pfx(left: 0.075, size: 0.06, chars: 12), fy: pfy(0.75, 0.06), align: 0, shadow: false),
          sub: mtl("Должность, организация", sans, 0.034, "0xB8C4D0", fx: pfx(left: 0.075, size: 0.034, chars: 22), fy: pfy(0.85, 0.034), align: 0, shadow: false),
          delay: 0.3, dur: 6, fi: 0.5, fo: 0.5,
          plate: MTitlePlate(style: .glass, cx: 0.29, cy: 0.83, w: 0.50, h: 0.21), bg: plateBG),
        t("plate-news", .plates, "НОВОСТНАЯ ПЛАШКА", "Тёмная плашка с красным акцентом на всю ширину: заголовок, строка и время справа",
          mtl("Главная новость", sans, 0.055, "white", bold: true, fx: pfx(left: 0.085, size: 0.055, chars: 15), fy: pfy(0.815, 0.055), align: 0, shadow: false),
          sub: mtl("Подробности сюжета в одной строке", sans, 0.03, "0xB8C4D0", fx: pfx(left: 0.085, size: 0.03, chars: 33), fy: pfy(0.895, 0.03), align: 0, shadow: false),
          delay: 0.3, dur: 6, fi: 0.5, fo: 0.5,
          extra: mtl("21:00", sans, 0.055, "0xE63946", bold: true, fx: pfr(right: 0.94, size: 0.055, chars: 5), fy: pfy(0.815, 0.055), align: 2, shadow: false),
          plate: MTitlePlate(style: .accent, cx: 0.5, cy: 0.87, w: 0.94, h: 0.15), bg: plateBG),
        plateT("plate-whitebrush", "БЕЛЫЙ МАЗОК", "Широкий мазок белой краски с сухими краями, тёмный заголовок", .whitebrush, w: 0.88, h: 0.26, mainColor: "0x161616", subColor: "0xC8102E", fonts: heavy),
        plateT("plate-redstroke", "КРАСНЫЙ МАЗОК", "Красная экспрессивная полоса, белый заголовок", .redstroke, w: 0.88, h: 0.24, mainColor: "white", subColor: "0xFFE9E9", fonts: heavy),
        plateT("plate-vintage", "СТАРАЯ БУМАГА", "Состаренная бумага с пятнами и тёмными краями", .vintage, w: 0.66, h: 0.34, mainColor: "0x4A2E12", subColor: "0x7A4E1F", fonts: serif, bold: false, italic: true),
        plateT("plate-crumpled", "МЯТАЯ БУМАГА", "Мятая бумага со сгибами и объёмной фактурой", .crumpled, w: 0.70, h: 0.32, mainColor: "0x2A2A2A", subColor: "0x6B6B6B", fonts: sans),
        plateT("plate-newspaper", "ГАЗЕТНАЯ ВЫРЕЗКА", "Серая газетная бумага с мелким набором и рваными краями", .newspaper, w: 0.72, h: 0.34, mainColor: "0x1A1A1A", subColor: "0x555555", fonts: serif),
        plateT("plate-watercolor", "АКВАРЕЛЬ", "Полупрозрачная акварельная подложка с неровной заливкой", .watercolor, w: 0.80, h: 0.30, mainColor: "white", subColor: "0xEAF4FF", fonts: sans),
        plateT("plate-geometric", "ГЕОМЕТРИЯ", "Тёмная плашка со срезанными углами и светлой окантовкой", .geometric, w: 0.72, h: 0.28, mainColor: "white", subColor: "0x9CC3E6", fonts: sans),
        plateT("plate-diagonal", "ДИАГОНАЛЬНЫЙ СРЕЗ", "Наклонная тёмная плашка поверх красного слоя", .diagonal, w: 0.80, h: 0.26, mainColor: "white", subColor: "0xFFD84A", fonts: heavy),
        plateT("plate-outline", "КОНТУРНАЯ РАМКА", "Двойная контурная рамка без заливки: видео остаётся видно", .outline, w: 0.70, h: 0.36, mainColor: "white", subColor: "0xE0E0E0", fonts: sans),
        plateT("plate-strips", "СЛОИСТЫЕ ПОЛОСЫ", "Красная полоса с белой и тёмной полосками по краям", .strips, w: 0.84, h: 0.30, mainColor: "white", subColor: "0xFFE9E9", fonts: sans),
        plateT("plate-film", "КИНОПЛЁНКА", "Тёмная лента с перфорацией и светлой рамкой кадра", .film, w: 0.86, h: 0.26, mainColor: "white", subColor: "0xB8B8B8", fonts: sans),
        t("plate-custom", .plates, "СВОЯ КАРТИНКА", "Подложка из вашего PNG с прозрачным фоном: файл выбирается в панели свойств подложки",
          mtl("ЗАГОЛОВОК", sans, 0.075, "white", bold: true, fx: 0.5, fy: pfy(0.435, 0.075), shadow: true),
          sub: mtl("Подзаголовок", sans, 0.04, "white", fx: 0.5, fy: pfy(0.545, 0.04), shadow: true),
          delay: 0.3, dur: 6, fi: 0.5, fo: 0.5,
          plate: MTitlePlate(style: .custom, cx: 0.5, cy: 0.5, w: 0.7, h: 0.3), bg: plateBG),
    ]

    static let byID: [String: MTitleTemplate] = Dictionary(uniqueKeysWithValues: all.map { ($0.id, $0) })
}

// MARK: - Состояние окна библиотеки

final class MTitleLibraryState: ObservableObject {
    static let shared = MTitleLibraryState()
    @Published var cat: MTitleCategory? = nil
    @Published var text = ""        // свой текст вместо образца (необязательно)
    @Published var sub = ""
}

// MARK: - Окно библиотеки

final class MontageTitleLibraryController: NSObject, NSWindowDelegate {
    static let shared = MontageTitleLibraryController()
    private var window: NSWindow?

    func show() {
        if window == nil {
            // по умолчанию — узкое высокое окно, как «Цветокоррекция»: одна колонка карточек, справа у края экрана,
            // чтобы монтажный стол оставался на виду и титры можно было тащить на него
            let vf = (NSScreen.main ?? NSScreen.screens[0]).visibleFrame
            let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 370, height: min(752, vf.height - 60)),
                             styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
            w.isReleasedWhenClosed = false
            w.contentMinSize = NSSize(width: 320, height: 420)
            w.level = .floating           // остаётся над окнами «Монтажа», чтобы титр можно было дотащить до монтажного стола
            w.hidesOnDeactivate = false
            w.contentView = NSHostingView(rootView: LangRefresh { MontageTitleLibraryView(m: MontageModel.shared) })
            w.delegate = self
            if !w.setFrameUsingName("MontageTitleLibrary") {
                w.setFrameTopLeftPoint(NSPoint(x: vf.maxX - w.frame.width - 12, y: vf.maxY - 12))
            }
            w.setFrameAutosaveName("MontageTitleLibrary")
            window = w
            NotificationCenter.default.addObserver(self, selector: #selector(languageChanged), name: .languageChanged, object: nil)
            DispatchQueue.global(qos: .utility).async { _ = MTitleFonts.available }     // список шрифтов собирается заранее
        }
        window?.title = T("Библиотека титров")
        window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    @objc private func languageChanged() { window?.title = T("Библиотека титров") }
}

struct MontageTitleLibraryView: View {
    @ObservedObject var m: MontageModel
    @ObservedObject private var st = MTitleLibraryState.shared
    @ObservedObject private var mine = MyPlateStore.shared
    @State private var showCats = false

    private var list: [MTitleTemplate] { MTitleTemplates.all.filter { st.cat == nil || $0.cat == st.cat } }

    private func add(_ tpl: MTitleTemplate) {
        m.addTitleTemplate(tpl, text: st.text.isEmpty ? nil : st.text, sub: st.sub.isEmpty ? nil : st.sub)
    }

    var body: some View {
        VStack(spacing: 0) {
            VStack(spacing: 8) {
                // выбранный набор — одна кнопка; по щелчку раскрывается список наборов кнопками в две колонки
                Button { showCats.toggle() } label: {
                    HStack(spacing: 6) {
                        Text(T("Набор") + ": " + (st.cat?.title ?? T("Все"))).font(.system(size: 12, weight: .semibold)).lineLimit(1)
                        Text("\(list.count)").font(.system(size: 12)).foregroundColor(.secondary)
                        Spacer(minLength: 2)
                        Image(systemName: showCats ? "chevron.up" : "chevron.down").font(.system(size: 10, weight: .bold)).foregroundColor(.secondary)
                    }
                    .padding(.horizontal, 8).padding(.vertical, 6)
                    .frame(maxWidth: .infinity)
                    .background(RoundedRectangle(cornerRadius: 6).fill(Color.gray.opacity(0.15)))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                if showCats {
                    LazyVGrid(columns: [GridItem(.flexible(), spacing: 6), GridItem(.flexible(), spacing: 6)], spacing: 6) {
                        chip(T("Все"), nil, MTitleTemplates.all.count)
                        ForEach(MTitleCategory.allCases) { c in chip(c.title, c, c == .mine ? mine.items.count : MTitleTemplates.all.filter { $0.cat == c }.count) }
                    }
                }
                VStack(spacing: 6) {
                    TextField(T("Свой текст вместо образца (необязательно)"), text: $st.text).textFieldStyle(.roundedBorder)
                    TextField(T("Свой подзаголовок (необязательно)"), text: $st.sub).textFieldStyle(.roundedBorder)
                }
            }
            .padding(12)
            Divider()
            ScrollView {
                if st.cat == .mine {
                    if mine.items.isEmpty {
                        Text(T("Здесь будут ваши титры: выделите подложку на дорожке и нажмите «Сохранить в «Мои титры»…» в панели свойств."))
                            .font(.caption).foregroundColor(.secondary).padding(14).frame(maxWidth: .infinity, alignment: .leading)
                    } else {
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 200, maximum: 420), spacing: 14)], spacing: 14) {
                            ForEach(mine.items) { it in userCard(it) }
                        }
                        .padding(14)
                    }
                } else {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 200, maximum: 420), spacing: 14)], spacing: 14) {
                        ForEach(list) { tpl in card(tpl) }
                    }
                    .padding(14)
                }
            }
            Divider()
            Text(T("Перетащите титр на дорожку монтажного стола или щёлкните по нему дважды: он встанет на место указателя. Над карточкой можно навести мышь — титр оживёт."))
                .font(.caption).foregroundColor(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(10)
        }
    }

    private func chip(_ title: String, _ cat: MTitleCategory?, _ count: Int) -> some View {
        let on = st.cat == cat
        return Button { st.cat = cat; showCats = false } label: {
            HStack(spacing: 4) {
                Text(title).lineLimit(1).minimumScaleFactor(0.85)
                Spacer(minLength: 2)
                Text("\(count)").foregroundColor(on ? Color.white.opacity(0.8) : Color.secondary)
            }
            .font(.system(size: 12))
            .padding(.horizontal, 8).padding(.vertical, 5)
            .frame(maxWidth: .infinity)
            .background(RoundedRectangle(cornerRadius: 6).fill(on ? Color.accentColor : Color.gray.opacity(0.15)))
            .foregroundColor(on ? Color.white : Color.primary)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func userCard(_ it: MUserPlate) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            MUserPlateCard(item: it)
                .aspectRatio(16.0 / 9.0, contentMode: .fit)
                .clipShape(RoundedRectangle(cornerRadius: 6))
                .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color.gray.opacity(0.4)))
            HStack {
                Text(it.name).font(.system(size: 12, weight: .semibold)).lineLimit(1)
                Spacer(minLength: 4)
                Text(String(format: "%.0f ", it.dur) + T("с")).font(.caption).foregroundColor(.secondary)
                Button { if mtConfirmDelete(it.name) { mine.remove(it.id) } } label: {
                    Image(systemName: "trash").font(.system(size: 11)).foregroundColor(.secondary)
                }
                .buttonStyle(.plain)
                .help(T("Удалить из «Моих титров»"))
            }
        }
        .contentShape(Rectangle())
        .onDrag { NSItemProvider(object: ("mplate:" + it.id) as NSString) }
        .onTapGesture(count: 2) { m.addUserPlate(it) }
        .contextMenu {
            Button(T("Добавить на место указателя")) { m.addUserPlate(it) }
            Button(T("Переименовать…")) { if let n = mtAskName(T("Название титра"), it.name) { mine.rename(it.id, to: n) } }
            Button(T("Удалить из «Моих титров»")) { if mtConfirmDelete(it.name) { mine.remove(it.id) } }
        }
        .help(T("Перетащите на монтажный стол или щёлкните дважды"))
    }

    private func card(_ tpl: MTitleTemplate) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            MTitleCardPreview(tpl: tpl)
                .aspectRatio(16.0 / 9.0, contentMode: .fit)
                .clipShape(RoundedRectangle(cornerRadius: 6))
                .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color.gray.opacity(0.4)))
            HStack {
                Text(T(tpl.name)).font(.system(size: 12, weight: .semibold)).lineLimit(1)
                Spacer(minLength: 4)
                Text(String(format: "%.0f ", tpl.dur) + T("с")).font(.caption).foregroundColor(.secondary)
            }
            Text(T(tpl.blurb)).font(.caption).foregroundColor(.secondary).lineLimit(2).fixedSize(horizontal: false, vertical: true)
        }
        .contentShape(Rectangle())
        .onDrag { NSItemProvider(object: ("mtitle:" + tpl.id) as NSString) }
        .onTapGesture(count: 2) { add(tpl) }
        .contextMenu { Button(T("Добавить на место указателя")) { add(tpl) } }
        .help(T("Перетащите на монтажный стол или щёлкните дважды"))
    }
}

// MARK: - Превью шаблона

struct MTitleCardPreview: View {
    let tpl: MTitleTemplate
    @State private var hover = false

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 24, paused: !hover)) { ctx in
            let cyc = tpl.dur + 0.8
            let u = hover ? ctx.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: cyc) : tpl.dur * 0.5
            GeometryReader { g in
                ZStack {
                    LinearGradient(colors: tpl.bg.map { mtTitleColor($0) }, startPoint: .topLeading, endPoint: .bottomTrailing)
                    let plan = tpl.scroll.flatMap {
                        mtScrollPlan($0, layer: tpl.main, text: mtExpand(T(tpl.main.text)), frame: g.size, dur: tpl.dur, margin: Double(g.size.height) * 24 / 1080)
                    }
                    if let p = tpl.plate {
                        let fade = max(0, min(1, min(u / max(0.01, tpl.fadeIn), (tpl.dur - u) / max(0.01, tpl.fadeOut))))
                        if let img = MPlateCache.image(p.style, w: max(32, Int(g.size.width * p.w * 2)), h: max(32, Int(g.size.height * p.h * 2))) {
                            Image(nsImage: img).resizable()
                                .frame(width: g.size.width * p.w, height: g.size.height * p.h)
                                .position(x: g.size.width * p.cx, y: g.size.height * p.cy)
                                .opacity(fade)
                        }
                    }
                    MTitleLayerView(layer: tpl.main, text: plan?.text ?? mtExpand(T(tpl.main.text)), keys: plan?.keys ?? tpl.mainKeys, ease: plan == nil,
                                    u: u, delay: 0, dur: tpl.dur, fi: tpl.fadeIn, fo: tpl.fadeOut, size: g.size)
                    if let s = tpl.sub {
                        MTitleLayerView(layer: s, text: mtExpand(s.text.isEmpty ? T(tpl.main.text) : T(s.text)), keys: tpl.subKeys, ease: true, u: u, delay: tpl.subDelay,
                                        dur: tpl.dur, fi: max(0.4, tpl.fadeIn * 0.8), fo: tpl.fadeOut, size: g.size)
                    }
                    if let e = tpl.extra {
                        MTitleLayerView(layer: e, text: mtExpand(T(e.text)), keys: nil, ease: true, u: u, delay: tpl.subDelay,
                                        dur: tpl.dur, fi: max(0.4, tpl.fadeIn * 0.8), fo: tpl.fadeOut, size: g.size)
                    }
                }
            }
        }
        .onHover { hover = $0 }
    }
}

struct MTitleLayerView: View {
    let layer: MTitleLayer
    let text: String
    let keys: [MKey]?
    let ease: Bool
    let u: Double
    let delay: Double
    let dur: Double
    let fi: Double
    let fo: Double
    let size: CGSize

    private func state(_ lu: Double) -> (fx: Double, fy: Double, size: Double, ang: Double) {
        if let ks = keys, !ks.isEmpty {
            let t = max(0, lu)
            return (mkInterp(ks, t, ease: ease) { $0.x }, mkInterp(ks, t, ease: ease) { $0.y },
                    mkInterp(ks, t, ease: ease) { $0.tsize ?? layer.size }, mkInterp(ks, t, ease: ease) { $0.ang ?? 0 })
        }
        return (layer.fx, layer.fy, layer.size, 0)
    }

    var body: some View {
        let lu = u - delay
        let d = dur - delay
        let op = max(0, min(1, min(lu / max(0.01, fi), (d - lu) / max(0.01, fo))))
        let s = state(lu)
        let px = max(5, size.height * CGFloat(s.size))
        let f = MTitleFonts.nsFont(layer.fonts, bold: layer.bold, italic: layer.italic, px: px)
        let lines = text.components(separatedBy: "\n")
        let w = lines.map { ($0 as NSString).size(withAttributes: [.font: f]).width }.max() ?? px
        let h = (f.ascender - f.descender + f.leading) * CGFloat(lines.count)
        let mg = size.height * 24 / 1080
        let cx = mg + (size.width - 2 * mg - w) * CGFloat(s.fx) + w / 2
        let cy = mg + (size.height - 2 * mg - h) * CGFloat(s.fy) + h / 2
        label(px: px, f: f)
            .rotationEffect(.degrees(s.ang + layer.angle))
            .position(x: cx, y: cy)
            .opacity(op)
    }

    @ViewBuilder private func label(px: CGFloat, f: NSFont) -> some View {
        let base = Text(text).font(Font(f as CTFont))
            .multilineTextAlignment(layer.align == 0 ? .leading : (layer.align == 2 ? .trailing : .center))
            .fixedSize()
        ZStack {
            if layer.outline > 0 {
                ForEach(0..<8, id: \.self) { i in
                    base.foregroundColor(mtTitleColor(layer.oc))
                        .offset(x: CGFloat(cos(Double(i) * .pi / 4)) * px * CGFloat(layer.outline),
                                y: CGFloat(sin(Double(i) * .pi / 4)) * px * CGFloat(layer.outline))
                }
            }
            base.foregroundColor(mtTitleColor(layer.color))
        }
        .padding(layer.box == nil ? 0 : px * 0.25)
        .background(layer.box.map { mtTitleColor($0) } ?? Color.clear)
        .shadow(color: layer.shadow ? Color.black.opacity(0.7) : Color.clear, radius: 0, x: px * 0.04, y: px * 0.04)
    }
}
